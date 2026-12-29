#!/usr/bin/env python3
"""GREEN & FAST: fair native cross-language measurements (stdlib only)."""

import argparse
import csv
import hashlib
import json
import math
import os
import platform
import statistics
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_MANIFEST = Path(__file__).with_name("manifest.json")
TICKS = os.sysconf("SC_CLK_TCK") if hasattr(os, "sysconf") else None


def git(*args):
    try:
        return subprocess.run(["git", *args], cwd=ROOT, text=True,
                              capture_output=True, check=True, timeout=3).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None


def read_proc(pid):
    """Return (cpu_seconds, resident_kib) for one Linux process, if available."""
    try:
        raw = Path(f"/proc/{pid}/stat").read_text()
        fields = raw[raw.rfind(")") + 2:].split()  # starts at proc field 3
        cpu = (int(fields[11]) + int(fields[12])) / TICKS if TICKS else None
        status = Path(f"/proc/{pid}/status").read_text()
        rss = None
        for line in status.splitlines():
            if line.startswith("VmHWM:"):
                rss = int(line.split()[1])
                break
        if rss is None:
            for line in status.splitlines():
                if line.startswith("VmRSS:"):
                    rss = int(line.split()[1])
                    break
        return cpu, rss
    except (OSError, ValueError, IndexError, ZeroDivisionError):
        return None, None


def rapl_counter():
    """Read package energy only; never substitute zero for an unavailable counter."""
    roots = (Path("/sys/class/powercap"), Path("/sys/devices/virtual/powercap"))
    for root in roots:
        if not root.exists():
            continue
        candidates = sorted(root.glob("*rapl:0/energy_uj"))
        for energy in candidates:
            try:
                value = int(energy.read_text().strip())
                maximum_file = energy.parent / "max_energy_range_uj"
                maximum = int(maximum_file.read_text().strip()) if maximum_file.exists() else None
                return {"value_uj": value, "max_uj": maximum,
                        "domain": (energy.parent / "name").read_text().strip()
                        if (energy.parent / "name").exists() else energy.parent.name}
            except (OSError, ValueError):
                continue
    return None


def energy_delta(before, after):
    if before is None or after is None:
        return None
    delta = after["value_uj"] - before["value_uj"]
    if delta < 0 and before.get("max_uj"):
        delta += before["max_uj"]
    return delta if delta >= 0 else None


def command_version(command):
    try:
        proc = subprocess.run([command, "--version"], cwd=ROOT, capture_output=True, text=True, timeout=3)
        lines = (proc.stdout or proc.stderr).strip().splitlines()
        return lines[0] if lines else None
    except (OSError, subprocess.SubprocessError):
        return None


def normalize_output(value):
    """Remove at most one terminal line ending; preserve all other bytes."""
    if value.endswith("\r\n"):
        return value[:-2]
    if value.endswith(("\n", "\r")):
        return value[:-1]
    return value


def observed_output(sample):
    # Only stdout is the program result. Stderr is diagnostic output and must
    # never make a program with missing stdout appear correct.
    return normalize_output(sample.get("stdout") or "")


def wait4_child(process, deadline):
    """Reap one direct child and return its exact wait4 rusage plus timeout state."""
    while True:
        try:
            waited_pid, status, usage = os.wait4(process.pid, os.WNOHANG)
        except InterruptedError:
            continue
        if waited_pid == process.pid:
            process.returncode = os.waitstatus_to_exitcode(status)
            # Apply the same absolute deadline to the observed reap. Otherwise
            # a child that exits just after the deadline can be reported as a
            # success merely because the next WNOHANG poll ran late.
            return usage, time.perf_counter() >= deadline
        if time.perf_counter() >= deadline:
            try:
                process.kill()
            except ProcessLookupError:
                # The child exited between WNOHANG and kill; wait4 below still
                # reaps it and returns its final resource usage.
                pass
            while True:
                try:
                    waited_pid, status, usage = os.wait4(process.pid, 0)
                    break
                except InterruptedError:
                    continue
            if waited_pid != process.pid:
                raise ChildProcessError("wait4 did not reap the benchmark child")
            process.returncode = os.waitstatus_to_exitcode(status)
            return usage, True
        time.sleep(0.001)


def run_measured(argv, timeout):
    """Measure one executable; prefer exact Linux wait4 accounting over procfs sampling."""
    out_file = tempfile.TemporaryFile()
    err_file = tempfile.TemporaryFile()
    before_energy = rapl_counter()
    started = time.perf_counter()
    try:
        process = subprocess.Popen(argv, cwd=ROOT, stdout=out_file, stderr=err_file)
    except OSError as exc:
        out_file.close()
        err_file.close()
        return {"status": "unavailable", "error": str(exc)}

    deadline = started + timeout
    timed_out = False
    cpu_seconds = None
    peak_rss = None
    cpu_accounting_reason = None
    rss_accounting_reason = None
    if sys.platform.startswith("linux") and hasattr(os, "wait4"):
        usage, timed_out = wait4_child(process, deadline)
        cpu_seconds = usage.ru_utime + usage.ru_stime
        # Linux reports ru_maxrss in KiB. wait4 attributes it to this child,
        # unlike RUSAGE_CHILDREN's cumulative high-water mark.
        peak_rss = usage.ru_maxrss
        cpu_accounting = "wait4_rusage"
        rss_accounting = "wait4_ru_maxrss"
    else:
        # Portable best-effort fallback. It is intentionally labelled sampled:
        # short-lived processes and peaks between samples can be missed.
        while process.poll() is None:
            cpu, rss = read_proc(process.pid)
            if cpu is not None:
                cpu_seconds = cpu
            if rss is not None:
                peak_rss = max(peak_rss or 0, rss)
            if time.perf_counter() >= deadline:
                timed_out = True
                process.kill()
                process.wait()
                break
            time.sleep(0.001)
        cpu, rss = read_proc(process.pid)
        if cpu is not None:
            cpu_seconds = cpu
        if rss is not None:
            peak_rss = max(peak_rss or 0, rss)
        cpu_accounting = "procfs_sampled" if cpu_seconds is not None else "unavailable"
        rss_accounting = "procfs_sampled" if peak_rss is not None else "unavailable"
        if cpu_seconds is None:
            cpu_accounting_reason = "wait4 unavailable and procfs CPU counters unavailable"
        if peak_rss is None:
            rss_accounting_reason = "wait4 unavailable and procfs RSS counters unavailable"

    elapsed = time.perf_counter() - started
    after_energy = rapl_counter()
    out_file.seek(0)
    err_file.seek(0)
    stdout = out_file.read().decode("utf-8", "replace")
    stderr = err_file.read().decode("utf-8", "replace")
    out_file.close()
    err_file.close()
    status = "timeout" if timed_out else (
        "success" if process.returncode == 0 else "failed"
    )
    return {
        "status": status, "returncode": process.returncode,
        "wall_seconds": elapsed, "cpu_seconds": cpu_seconds,
        "rss_peak_kib": peak_rss,
        "cpu_accounting": cpu_accounting,
        "rss_accounting": rss_accounting,
        "cpu_accounting_reason": cpu_accounting_reason,
        "rss_accounting_reason": rss_accounting_reason,
        "accounting_scope": "direct_child",
        "energy_package_uj": energy_delta(before_energy, after_energy),
        "energy_domain": before_energy.get("domain") if before_energy else None,
        "stdout": stdout, "stderr": stderr,
    }


def expand(argv, values):
    return [part.format(**values) for part in argv]


def median(values):
    clean = [v for v in values if isinstance(v, (int, float))]
    return statistics.median(clean) if clean else None


def percentile(values, fraction):
    """Nearest-rank percentile over non-empty numeric samples."""
    clean = sorted(v for v in values if isinstance(v, (int, float)))
    if not clean:
        return None
    rank = max(1, min(len(clean), math.ceil(fraction * len(clean))))
    return clean[rank - 1]


def pareto_axes(peers):
    """Use only metrics available for every successful implementation."""
    axes = ("wall_median_seconds", "rss_median_kib", "energy_median_uj")
    successful = [row for row in peers if row.get("status") == "success"]
    return [axis for axis in axes if successful and
            all(row.get(axis) is not None for row in successful)]


def is_dominated(row, peers):
    """Pareto dominance on shared measured axes; never impute a missing metric."""
    axes = pareto_axes(peers)
    if len(axes) < 2 or row.get("status") != "success":
        return None
    values = [row[axis] for axis in axes]
    for other in peers:
        if other is row or other.get("status") != "success":
            continue
        ov = [other[axis] for axis in axes]
        if all(a <= b for a, b in zip(ov, values)) and any(a < b for a, b in zip(ov, values)):
            return True
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST)
    parser.add_argument("--runs", type=int, default=7)
    parser.add_argument("--timeout", type=float, default=30)
    parser.add_argument("--language", action="append", help="Limit to a language (repeatable)")
    parser.add_argument("--require-all", action="store_true",
                        help="Fail if any requested compiler/runtime is unavailable")
    parser.add_argument("--output", type=Path, help="JSON report path")
    args = parser.parse_args()
    if args.runs < 1 or args.timeout <= 0:
        parser.error("--runs and --timeout must be positive")

    manifest_path = args.manifest.resolve()
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        parser.error(f"Cannot read manifest {manifest_path}: {exc}")
    if manifest.get("schema_version") != 1 or not isinstance(manifest.get("workloads"), list):
        parser.error("Unsupported manifest: expected schema_version=1 and workloads[]")

    report = {
        "schema_version": 1,
        "suite": manifest.get("suite"),
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "environment": {
            "commit": git("rev-parse", "HEAD"), "dirty": bool(git("status", "--porcelain")),
            "os": platform.platform(), "machine": platform.machine(),
            "processor": platform.processor(), "python": sys.version.split()[0],
            "cpu_count": os.cpu_count(), "energy_source": "Linux powercap package counter when readable",
            "rss_source": ("Linux wait4 ru_maxrss for the direct child"
                           if sys.platform.startswith("linux") and hasattr(os, "wait4")
                           else "/proc/<pid>/status VmHWM/VmRSS sampled at 1ms; may miss very short peaks"),
            "cpu_source": ("Linux wait4 rusage for the direct child"
                           if sys.platform.startswith("linux") and hasattr(os, "wait4")
                           else "/proc/<pid>/stat sampled at 1ms; may miss short-lived processes"),
        },
        "method": {
            "build": "one optimized build per implementation; build wall time reported separately",
            "execution": "one warmup excluded, then N fresh-process runs; median and raw samples retained",
            "fairness": "same workload, input, expected output and target host; compiler flags are recorded",
            "limitations": "Linux CPU and peak RSS use wait4 rusage for the direct child; descendants are excluded. Other platforms retain best-effort procfs sampling. Package energy includes system noise; unavailable metrics remain null; allocation counts and bytes copied are not inferred",
        },
        "workloads": [],
    }
    missing_tool = False
    hard_failure = False
    for workload in manifest["workloads"]:
        result = {"id": workload["id"], "unit": workload.get("unit"),
                  "description": workload.get("description"), "expected_stdout": workload["expected_stdout"],
                  "implementations": []}
        for impl in workload["implementations"]:
            language = impl["language"]
            if args.language and language.lower() not in {x.lower() for x in args.language}:
                continue
            source = (ROOT / impl["source"]).resolve()
            if not source.is_file():
                result["implementations"].append({"language": language, "status": "missing_source"})
                hard_failure = True
                continue
            source_hash = hashlib.sha256(source.read_bytes()).hexdigest()
            with tempfile.TemporaryDirectory(prefix="heaven-green-fast-") as temp:
                binary = str(Path(temp) / ("program.exe" if os.name == "nt" else "program"))
                values = {"root": str(ROOT), "source": str(source), "binary": binary}
                build_started = time.perf_counter()
                try:
                    build = subprocess.run(expand(impl["compile"], values), cwd=ROOT,
                                            capture_output=True, text=True, timeout=args.timeout)
                    build_time = time.perf_counter() - build_started
                except FileNotFoundError as exc:
                    row = {"language": language, "status": "unavailable",
                           "error": str(exc), "source_sha256": source_hash}
                    result["implementations"].append(row)
                    missing_tool = True
                    continue
                except subprocess.TimeoutExpired:
                    row = {"language": language, "status": "build_timeout",
                           "build_seconds": time.perf_counter() - build_started,
                           "source_sha256": source_hash}
                    result["implementations"].append(row)
                    hard_failure = True
                    continue
                row = {
                    "language": language, "compiler": impl.get("compiler"),
                    "compile_command": expand(impl["compile"], values),
                    "run_command": expand(impl["run"], values),
                    "source_sha256": source_hash, "build_seconds": build_time,
                    "build_returncode": build.returncode,
                    "build_stderr": build.stderr[-4000:],
                    "compiler_version": command_version(impl["compile"][0]),
                    "status": "build_failed" if build.returncode else "built",
                    "runs": [],
                }
                if build.returncode:
                    hard_failure = True
                    result["implementations"].append(row)
                    continue
                warmup = run_measured(row["run_command"], args.timeout)
                row["warmup_status"] = warmup["status"]
                row["warmup_stdout"] = observed_output(warmup)
                if warmup["status"] != "success" or row["warmup_stdout"] != normalize_output(workload["expected_stdout"]):
                    row["status"] = "wrong_output_or_runtime_failure"
                    row["warmup"] = warmup
                    hard_failure = True
                    result["implementations"].append(row)
                    continue
                for index in range(args.runs):
                    sample = run_measured(row["run_command"], args.timeout)
                    actual = observed_output(sample)
                    sample["output_matches"] = sample["status"] == "success" and actual == normalize_output(workload["expected_stdout"])
                    if not sample["output_matches"]:
                        row["status"] = "invalid_result"
                        hard_failure = True
                    row["runs"].append(sample)
                walls = [x.get("wall_seconds") for x in row["runs"] if x.get("output_matches")]
                cpus = [x.get("cpu_seconds") for x in row["runs"] if x.get("output_matches")]
                rss = [x.get("rss_peak_kib") for x in row["runs"] if x.get("output_matches")]
                energy = [x.get("energy_package_uj") for x in row["runs"] if x.get("output_matches")]
                row.update({
                    "wall_median_seconds": median(walls),
                    "throughput_units_per_second": (1.0 / median(walls)) if median(walls) else None,
                    "wall_p95_seconds": percentile(walls, 0.95),
                    "cpu_median_seconds": median(cpus), "rss_median_kib": median(rss),
                    "energy_median_uj": median(energy),
                    "cpu_available": any(v is not None for v in cpus),
                    "rss_available": any(v is not None for v in rss),
                    "energy_available": any(v is not None for v in energy),
                    "status": row["status"] if row["status"] != "built" else "success",
                    "allocation_count": None, "allocated_bytes": None,
                    "copied_bytes": None,
                })
                result["implementations"].append(row)
        rows = result["implementations"]
        shared_axes = pareto_axes(rows)
        for row in rows:
            row["pareto_axes"] = shared_axes
            row["pareto_dominated"] = is_dominated(row, rows)
        report["workloads"].append(result)

    output = args.output or (ROOT / "bench" / "results" /
        f"green-fast-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json")
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    csv_output = output.with_suffix(".csv")
    columns = [
        "workload", "language", "compiler", "compiler_version", "status",
        "build_seconds", "wall_median_seconds", "wall_p95_seconds", "throughput_units_per_second",
        "cpu_median_seconds", "rss_median_kib", "energy_median_uj",
        "cpu_available", "rss_available", "energy_available", "pareto_axes", "pareto_dominated",
        "source_sha256", "platform", "accounting_scope",
        "cpu_accounting_methods", "rss_accounting_methods",
        "cpu_accounting_reasons", "rss_accounting_reasons",
        "wall_samples_seconds", "cpu_samples_seconds", "rss_samples_kib",
    ]
    with csv_output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        for workload in report["workloads"]:
            for row in workload["implementations"]:
                samples = row.get("runs", [])
                unique_values = lambda key: sorted({
                    sample.get(key) for sample in samples if sample.get(key) is not None
                })
                writer.writerow({
                    "workload": workload["id"],
                    **{key: row.get(key) for key in columns if key != "workload"},
                    "platform": report["environment"].get("os"),
                    "accounting_scope": ",".join(unique_values("accounting_scope")),
                    "cpu_accounting_methods": ",".join(unique_values("cpu_accounting")),
                    "rss_accounting_methods": ",".join(unique_values("rss_accounting")),
                    "cpu_accounting_reasons": " | ".join(unique_values("cpu_accounting_reason")),
                    "rss_accounting_reasons": " | ".join(unique_values("rss_accounting_reason")),
                    "wall_samples_seconds": json.dumps([sample.get("wall_seconds") for sample in samples]),
                    "cpu_samples_seconds": json.dumps([sample.get("cpu_seconds") for sample in samples]),
                    "rss_samples_kib": json.dumps([sample.get("rss_peak_kib") for sample in samples]),
                })
    print(f"Rapport JSON : {output.relative_to(ROOT) if output.is_relative_to(ROOT) else output}")
    print(f"Table CSV    : {csv_output.relative_to(ROOT) if csv_output.is_relative_to(ROOT) else csv_output}")
    for workload in report["workloads"]:
        print(f"\n{workload['id']} — {workload.get('unit')}")
        print("Langage | build s | exécution médiane ms | unités/s | CPU ms | RSS KiB | énergie µJ | statut")
        for row in workload["implementations"]:
            def fmt(key, scale=1):
                value = row.get(key)
                return "n/d" if value is None else f"{value * scale:.3f}"
            print(f"{row['language']} | {fmt('build_seconds')} | {fmt('wall_median_seconds',1000)} | "
                  f"{fmt('throughput_units_per_second')} | {fmt('cpu_median_seconds',1000)} | {fmt('rss_median_kib')} | "
                  f"{fmt('energy_median_uj')} | {row['status']}")
    return 1 if hard_failure or (args.require_all and missing_tool) else 0


if __name__ == "__main__":
    sys.exit(main())
