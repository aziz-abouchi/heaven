#!/usr/bin/env python3
"""GREEN & FAST: fair native cross-language measurements (stdlib only)."""

import argparse
import csv
import hashlib
import json
import math
import os
import platform
import re
try:
    import resource
except ImportError:  # Windows
    resource = None
import statistics
import signal
import subprocess
import sys
import tempfile
import time
from resource_probe import ResourceSampler
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_MANIFEST = Path(__file__).with_name("manifest.json")
def git(*args):
    try:
        return subprocess.run(["git", *args], cwd=ROOT, text=True,
                              capture_output=True, check=True, timeout=3).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None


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


def run_measured(argv, timeout, sample_interval_ms=25):
    """Measure a fresh child without a polling loop that perturbs short runs."""
    before_usage = resource.getrusage(resource.RUSAGE_CHILDREN) if resource else None
    before_energy = rapl_counter()
    time_tool = "/usr/bin/time" if sys.platform.startswith("linux") and Path("/usr/bin/time").is_file() else None
    marker = "HEAVEN_BENCH_RESOURCE "
    command = ([time_tool, "-f", marker + "%U %S %M", *argv]
               if time_tool else argv)
    started = time.perf_counter()
    try:
        process = subprocess.Popen(
            command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, start_new_session=(os.name == "posix"),
        )
    except OSError as exc:
        return {"status": "unavailable", "error": str(exc)}
    sampler = ResourceSampler(process.pid, sample_interval_ms)
    sampler.start()
    timed_out = False
    try:
        stdout, stderr = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
        if os.name == "posix":
            os.killpg(process.pid, signal.SIGKILL)
        else:
            process.kill()
        stdout, stderr = process.communicate()
    elapsed = time.perf_counter() - started
    sampled = sampler.stop()
    after_usage = resource.getrusage(resource.RUSAGE_CHILDREN) if resource else None
    after_energy = rapl_counter()
    cpu_seconds = (((after_usage.ru_utime - before_usage.ru_utime) +
                    (after_usage.ru_stime - before_usage.ru_stime))
                   if before_usage and after_usage else None)
    rss_peak_kib = None
    if time_tool:
        retained = []
        for line in stderr.splitlines():
            if line.startswith(marker):
                try:
                    user_cpu, system_cpu, peak_rss = map(float, line[len(marker):].split())
                    cpu_seconds = user_cpu + system_cpu
                    rss_peak_kib = int(peak_rss)
                except (ValueError, TypeError):
                    retained.append(line)
            else:
                retained.append(line)
        stderr = "\n".join(retained)
    status = "timeout" if timed_out else (
        "success" if process.returncode == 0 else "failed"
    )
    return {
        "status": status, "returncode": process.returncode,
        "wall_seconds": elapsed, "cpu_seconds": cpu_seconds,
        "rss_peak_kib": rss_peak_kib,
        "energy_package_uj": energy_delta(before_energy, after_energy),
        "energy_domain": before_energy.get("domain") if before_energy else None,
        **sampled,
        "stdout": stdout, "stderr": stderr,
    }


def parse_compile_profile(stderr):
    phases = {}
    for name, value in re.findall(r"\[COMPILE-QBE-PROFILE\] ([a-z-]+)=(\d+)us", stderr or ""):
        phases[name] = int(value)
    return phases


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
    axes = ("wall_median_seconds", "cpu_median_seconds", "rss_median_kib", "energy_median_uj", "peak_threads_sampled", "process_tree_rss_peak_sampled_kib", "process_tree_io_read_bytes", "process_tree_io_write_bytes")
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
    parser.add_argument("--build-runs", type=int, default=3, help="Compiler invocations per implementation")
    parser.add_argument("--timeout", type=float, default=30)
    parser.add_argument("--sample-interval-ms", type=float, default=25)
    parser.add_argument("--language", action="append", help="Limit to a language (repeatable)")
    parser.add_argument("--require-all", action="store_true",
                        help="Fail if any requested compiler/runtime is unavailable")
    parser.add_argument("--output", type=Path, help="JSON report path")
    args = parser.parse_args()
    if args.runs < 1 or args.build_runs < 1 or args.timeout <= 0 or args.sample_interval_ms < 5:
        parser.error("runs/build-runs/timeout must be positive and sample interval >= 5 ms")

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
            "rss_source": "GNU time %M per child when available; null otherwise",
        },
        "method": {
            "build": "N independent optimized compiler invocations; median, p95 and raw samples reported",
            "execution": "one warmup excluded, then N fresh-process runs; median and raw samples retained",
            "fairness": "same workload, input, expected output and target host; compiler flags are recorded",
            "limitations": "RAPL package energy is host/package scoped; network and thermal counters are host-wide; procfs process-tree counters are sampled and may miss short-lived peaks; allocation counts and copied bytes are not inferred",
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
                build_samples = []
                build_profile_samples = []
                build_resource_samples = []
                build = None
                build_stdout = build_stderr = ""
                build_returncode = None
                build_error = None
                for build_index in range(args.build_runs):
                    build_started = time.perf_counter()
                    build_energy_before = rapl_counter()
                    try:
                        build = subprocess.Popen(expand(impl["compile"], values), cwd=ROOT,
                                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                                                 start_new_session=(os.name == "posix"))
                    except FileNotFoundError as exc:
                        build_error = ("unavailable", str(exc))
                        break
                    build_sampler = ResourceSampler(build.pid, args.sample_interval_ms)
                    build_sampler.start()
                    try:
                        build_stdout, build_stderr = build.communicate(timeout=args.timeout)
                    except subprocess.TimeoutExpired:
                        if os.name == "posix": os.killpg(build.pid, signal.SIGKILL)
                        else: build.kill()
                        build_stdout, build_stderr = build.communicate()
                        build_resource = build_sampler.stop()
                        build_energy_after = rapl_counter()
                        build_resource["energy_package_uj"] = energy_delta(build_energy_before, build_energy_after)
                        build_resource_samples.append(build_resource)
                        build_samples.append(time.perf_counter() - build_started)
                        build_error = ("build_timeout", "compiler invocation timed out")
                        break
                    build_resource = build_sampler.stop()
                    build_energy_after = rapl_counter()
                    build_resource["energy_package_uj"] = energy_delta(build_energy_before, build_energy_after)
                    build_resource_samples.append(build_resource)
                    build_samples.append(time.perf_counter() - build_started)
                    build_profile_samples.append(parse_compile_profile(build_stderr))
                    build_returncode = build.returncode
                    if build_returncode:
                        build_error = ("build_failed", f"compiler exit {build_returncode}")
                        break
                if build_error:
                    status, error = build_error
                    row = {
                        "language": language, "compiler": impl.get("compiler"),
                        "compile_command": expand(impl["compile"], values),
                        "source_sha256": source_hash, "build_seconds": median(build_samples),
                        "build_cold_seconds": build_samples[0] if build_samples else None,
                        "build_warm_median_seconds": median(build_samples[1:]),
                        "build_samples_seconds": build_samples,
                        "compile_phase_samples_us": build_profile_samples, "error": error,
                        "build_stdout": build_stdout[-4000:],
                        "build_stderr": build_stderr[-4000:],
                        "build_resource_samples": build_resource_samples,
                        "compiler_version": command_version(impl["compile"][0]),
                        "status": status, "runs": [],
                    }
                    result["implementations"].append(row)
                    if status == "unavailable":
                        missing_tool = True
                    else:
                        hard_failure = True
                    continue
                row = {
                    "language": language, "compiler": impl.get("compiler"),
                    "compile_command": expand(impl["compile"], values),
                    "run_command": expand(impl["run"], values),
                    "source_sha256": source_hash, "build_seconds": median(build_samples),
                    "build_cold_seconds": build_samples[0] if build_samples else None,
                    "build_warm_median_seconds": median(build_samples[1:]),
                    "build_p95_seconds": percentile(build_samples, 0.95),
                    "build_samples_seconds": build_samples,
                    "compile_phase_samples_us": build_profile_samples,
                    "compile_phase_medians_us": {
                        phase: median([sample[phase] for sample in build_profile_samples if phase in sample])
                        for phase in sorted({phase for sample in build_profile_samples for phase in sample})
                    },
                    "build_returncode": build_returncode,
                    "build_stdout": build_stdout[-4000:],
                    "build_stderr": build_stderr[-4000:],
                    "build_resource_samples": build_resource_samples,
                    "build_resource_medians": {k: median([x.get(k) for x in build_resource_samples]) for k in ("peak_threads_sampled", "process_tree_rss_peak_sampled_kib", "process_tree_io_read_bytes", "process_tree_io_write_bytes", "host_network_rx_bytes_delta", "host_network_tx_bytes_delta", "thermal_peak_millic", "process_tree_cpu_sampled_seconds", "energy_package_uj")},
                    "compiler_version": command_version(impl["compile"][0]),
                    "status": "built", "runs": [],
                }
                if build_returncode:
                    hard_failure = True
                    result["implementations"].append(row)
                    continue
                warmup = run_measured(row["run_command"], args.timeout, args.sample_interval_ms)
                row["warmup_status"] = warmup["status"]
                row["execution_cold_start_seconds"] = warmup.get("wall_seconds")
                row["execution_cold_start_resources"] = {k: warmup.get(k) for k in ("cpu_seconds", "rss_peak_kib", "peak_threads_sampled", "process_tree_rss_peak_sampled_kib", "process_tree_io_read_bytes", "process_tree_io_write_bytes", "energy_package_uj", "thermal_peak_millic", "host_network_rx_bytes_delta", "host_network_tx_bytes_delta")}
                row["warmup_stdout"] = observed_output(warmup)
                if warmup["status"] != "success" or row["warmup_stdout"] != normalize_output(workload["expected_stdout"]):
                    row["status"] = "wrong_output_or_runtime_failure"
                    row["warmup"] = warmup
                    hard_failure = True
                    result["implementations"].append(row)
                    continue
                for index in range(args.runs):
                    sample = run_measured(row["run_command"], args.timeout, args.sample_interval_ms)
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
                    "cpu_utilization_percent": (median(cpus) / median(walls) * 100.0) if median(walls) else None,
                    "resource_medians": {k: median([x.get(k) for x in row["runs"] if x.get("output_matches")]) for k in ("peak_threads_sampled", "process_tree_rss_peak_sampled_kib", "process_tree_io_read_bytes", "process_tree_io_write_bytes", "host_network_rx_bytes_delta", "host_network_tx_bytes_delta", "thermal_peak_millic", "process_tree_cpu_sampled_seconds")},
                    "cpu_available": any(v is not None for v in cpus),
                    "rss_available": any(v is not None for v in rss),
                    "energy_available": any(v is not None for v in energy),
                    "status": row["status"] if row["status"] != "built" else "success",
                    "allocation_count": None, "allocated_bytes": None,
                    "copied_bytes": None,
                })
                row.update(row["resource_medians"])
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
        "build_seconds", "build_cold_seconds", "build_warm_median_seconds", "build_p95_seconds", "execution_cold_start_seconds", "wall_median_seconds", "wall_p95_seconds", "throughput_units_per_second",
        "cpu_median_seconds", "cpu_utilization_percent", "rss_median_kib", "energy_median_uj", "peak_threads_sampled", "process_tree_rss_peak_sampled_kib", "process_tree_io_read_bytes", "process_tree_io_write_bytes", "host_network_rx_bytes_delta", "host_network_tx_bytes_delta", "thermal_peak_millic",
        "cpu_available", "rss_available", "energy_available", "pareto_axes", "pareto_dominated",
        "build_process_tree_cpu_sampled_seconds", "build_peak_threads_sampled", "build_process_tree_rss_peak_sampled_kib",
        "build_process_tree_io_read_bytes", "build_process_tree_io_write_bytes",
        "build_host_network_rx_bytes_delta", "build_host_network_tx_bytes_delta",
        "build_thermal_peak_millic", "build_energy_package_uj",
        "source_sha256",
    ]
    with csv_output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        for workload in report["workloads"]:
            for row in workload["implementations"]:
                flat = dict(row); flat.update(row.get("resource_medians") or {})
                flat.update({"build_" + k: v for k, v in (row.get("build_resource_medians") or {}).items()})
                writer.writerow({"workload": workload["id"], **{key: flat.get(key) for key in columns if key != "workload"}})
    print(f"Rapport JSON : {output.relative_to(ROOT) if output.is_relative_to(ROOT) else output}")
    print(f"Table CSV    : {csv_output.relative_to(ROOT) if csv_output.is_relative_to(ROOT) else csv_output}")
    for workload in report["workloads"]:
        print(f"\n{workload['id']} — {workload.get('unit')}")
        print("Langage | compilation médiane s | exécution médiane ms | unités/s | CPU ms | RSS KiB | énergie µJ | statut")
        for row in workload["implementations"]:
            def fmt(key, scale=1):
                value = row.get(key)
                return "n/d" if value is None else f"{value * scale:.3f}"
            print(f"{row['language']} | {fmt('build_seconds')} | {fmt('wall_median_seconds',1000)} | "
                  f"{fmt('throughput_units_per_second')} | {fmt('cpu_median_seconds',1000)} | {fmt('rss_median_kib')} | "
                  f"{fmt('energy_median_uj')} | {row['status']}")
            phases = row.get("compile_phase_medians_us") or {}
            if phases:
                phase_text = ", ".join(f"{name}={value:.0f}" for name, value in phases.items())
                print("  Heaven compile phases (median µs): " + phase_text)
            if row.get("status") == "build_failed":
                print("  build stdout:\n" + (row.get("build_stdout") or "(empty)"))
                print("  build stderr:\n" + (row.get("build_stderr") or "(empty)"))
    return 1 if hard_failure or (args.require_all and missing_tool) else 0


if __name__ == "__main__":
    sys.exit(main())
