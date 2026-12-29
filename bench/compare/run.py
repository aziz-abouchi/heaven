#!/usr/bin/env python3
"""GREEN & FAST: fair cross-language runtime measurements (stdlib only)."""

import argparse
import csv
import hashlib
import json
import math
import os
import platform
import random
import shutil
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


def read_text_optional(path):
    try:
        return Path(path).read_text(encoding="utf-8").strip() or None
    except OSError:
        return None


def cpu_model():
    raw = read_text_optional("/proc/cpuinfo")
    if raw:
        for line in raw.splitlines():
            if line.lower().startswith(("model name", "hardware")) and ":" in line:
                return line.split(":", 1)[1].strip()
    return platform.processor() or None


def total_memory_kib():
    try:
        return os.sysconf("SC_PHYS_PAGES") * os.sysconf("SC_PAGE_SIZE") // 1024
    except (AttributeError, OSError, ValueError):
        return None


def host_state_snapshot(proc_root=Path("/proc"), sys_root=Path("/sys")):
    """Capture host-wide context; these values are not process-attributed."""
    loadavg = read_text_optional(proc_root / "loadavg")
    loads = None
    if loadavg:
        try:
            parts = loadavg.split()
            loads = {"1m": float(parts[0]), "5m": float(parts[1]),
                     "15m": float(parts[2]), "runnable_total": parts[3]}
        except (ValueError, IndexError):
            loads = None

    frequency = {}
    freq_root = sys_root / "devices/system/cpu/cpu0/cpufreq"
    for key, filename in (("current_khz", "scaling_cur_freq"),
                          ("min_khz", "scaling_min_freq"),
                          ("max_khz", "scaling_max_freq"),
                          ("governor", "scaling_governor")):
        raw = read_text_optional(freq_root / filename)
        if raw is not None:
            try:
                frequency[key] = int(raw) if key.endswith("_khz") else raw
            except ValueError:
                frequency[key] = None

    thermal = []
    thermal_root = sys_root / "class/thermal"
    try:
        zones = sorted(thermal_root.glob("thermal_zone*"))[:32]
    except OSError:
        zones = []
    for zone in zones:
        raw_temp = read_text_optional(zone / "temp")
        if raw_temp is None:
            continue
        try:
            temp_millic = int(raw_temp)
        except ValueError:
            continue
        thermal.append({"zone": zone.name,
                        "type": read_text_optional(zone / "type"),
                        "temp_millic": temp_millic})

    return {"load_average": loads, "cpu0_frequency": frequency or None,
            "thermal_zones": thermal or None}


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


def run_measured(argv, timeout):
    """Measure one executable. Procfs/RAPL are optional and explicitly nullable."""
    out_file = tempfile.TemporaryFile()
    err_file = tempfile.TemporaryFile()
    host_before = host_state_snapshot()
    before_energy = rapl_counter()
    started = time.perf_counter()
    try:
        process = subprocess.Popen(argv, cwd=ROOT, stdout=out_file, stderr=err_file)
    except OSError as exc:
        out_file.close()
        err_file.close()
        return {"status": "unavailable", "error": str(exc)}
    peak_rss = None
    cpu_seconds = None
    deadline = started + timeout
    timed_out = False
    while process.poll() is None:
        cpu, rss = read_proc(process.pid)
        if cpu is not None:
            cpu_seconds = cpu
        if rss is not None:
            peak_rss = max(peak_rss or 0, rss)
        if time.perf_counter() > deadline:
            timed_out = True
            process.kill()
            process.wait()
            break
        time.sleep(0.001)
    # A final sample catches workloads that outlive the first polling interval.
    cpu, rss = read_proc(process.pid)
    if cpu is not None:
        cpu_seconds = cpu
    if rss is not None:
        peak_rss = max(peak_rss or 0, rss)
    elapsed = time.perf_counter() - started
    after_energy = rapl_counter()
    host_after = host_state_snapshot()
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
        "energy_package_uj": energy_delta(before_energy, after_energy),
        "energy_domain": before_energy.get("domain") if before_energy else None,
        "host_state_before": host_before, "host_state_after": host_after,
        "stdout": stdout, "stderr": stderr,
    }


def expand(argv, values):
    return [part.format(**values) for part in argv]


def randomized_order(items, seed):
    """Return a reproducible randomized copy; never mutate manifest order."""
    ordered = list(items)
    random.Random(seed).shuffle(ordered)
    return ordered


def interleaved_rounds(items, runs, seed):
    """Create reproducible rounds with each implementation exactly once per round."""
    rng = random.Random(seed)
    return [randomized_order(items, rng.randrange(0, 2**63)) for _ in range(runs)]


def median(values):
    clean = [v for v in values if isinstance(v, (int, float))]
    return statistics.median(clean) if clean else None


def percentile(values, fraction):
    """Nearest-rank percentile; suppress tails without enough observations.

    p95 needs at least 20 samples and p99 at least 100. Below that threshold,
    returning the sample maximum as a tail estimate is misleading.
    """
    if not 0 < fraction < 1:
        raise ValueError("fraction must be between 0 and 1")
    clean = sorted(v for v in values if isinstance(v, (int, float)))
    minimum_samples = math.ceil(1 / (1 - fraction))
    if len(clean) < minimum_samples:
        return None
    rank = max(1, min(len(clean), math.ceil(fraction * len(clean))))
    return clean[rank - 1]


def pareto_axes(peers):
    """Use only metrics available for every successful implementation."""
    # Package RAPL includes unrelated host activity; it is context, not a
    # per-implementation metric. RSS is process-scoped but remains sampled.
    axes = ("wall_median_seconds", "rss_median_kib")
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
    parser.add_argument("--seed", type=int, help="Reproducible seed for implementation measurement order")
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

    seed = args.seed if args.seed is not None else random.SystemRandom().randrange(0, 2**63)
    rng = random.Random(seed)
    report = {
        "schema_version": 1,
        "measurement_seed": seed,
        "suite": manifest.get("suite"),
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "environment": {
            "commit": git("rev-parse", "HEAD"), "dirty": bool(git("status", "--porcelain")),
            "manifest_sha256": hashlib.sha256(manifest_path.read_bytes()).hexdigest(),
            "os": platform.platform(), "kernel": platform.release(), "machine": platform.machine(),
            "processor": cpu_model(), "cpu_count": os.cpu_count(),
            "memory_total_kib": total_memory_kib(),
            "cpu_governor": read_text_optional("/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor"),
            "python": sys.version.split()[0], "energy_source": "Linux powercap package counter when readable",
            "rss_source": "/proc/<pid>/status VmHWM/VmRSS sampled at 1ms; may miss very short peaks",
            "host_context_source": "per-sample host load average, cpu0 cpufreq and thermal zones when exposed; host-wide context, not process attribution",
        },
        "method": {
            "build": "one optimized build per implementation; build wall time reported separately",
            "execution": "one warmup per implementation, then N fresh-process rounds; each round randomizes and interleaves one sample from every available implementation; round order is persisted",
            "fairness": "same workload, input, expected output and target host; compiler flags are recorded",
            "limitations": "package energy includes system noise; thermal/load/frequency are host-wide snapshots and do not establish process causality; CPU/RSS/energy may be null when unsupported; allocation counts and bytes copied are not inferred",
        },
        "workloads": [],
    }
    missing_tool = False
    hard_failure = False
    for workload in manifest["workloads"]:
        result = {"id": workload["id"], "unit": workload.get("unit"),
                  "description": workload.get("description"), "expected_stdout": workload["expected_stdout"],
                  "implementations": []}
        selected = [impl for impl in workload["implementations"]
                    if not args.language or impl["language"].lower() in {x.lower() for x in args.language}]
        selected = randomized_order(selected, rng.randrange(0, 2**63))
        prepared = []
        temp_dirs = []
        result["build_order"] = [impl["language"] for impl in selected]
        try:
            for impl in selected:
                language = impl["language"]
                source = (ROOT / impl["source"]).resolve()
                if not source.is_file():
                    result["implementations"].append({"language": language, "status": "missing_source"})
                    hard_failure = True
                    continue
                source_hash = hashlib.sha256(source.read_bytes()).hexdigest()
                temp = tempfile.mkdtemp(prefix="heaven-green-fast-")
                temp_dirs.append(temp)
                binary = str(Path(temp) / ("program.exe" if os.name == "nt" else "program"))
                classes = Path(temp) / "classes"
                classes.mkdir()
                values = {"root": str(ROOT), "source": str(source), "binary": binary,
                          "classes": str(classes)}
                build_started = time.perf_counter()
                try:
                    build = subprocess.run(expand(impl["compile"], values), cwd=ROOT,
                                            capture_output=True, text=True, timeout=args.timeout)
                    build_time = time.perf_counter() - build_started
                except FileNotFoundError as exc:
                    result["implementations"].append({"language": language, "status": "unavailable",
                        "error": str(exc), "source_sha256": source_hash})
                    missing_tool = True
                    continue
                except subprocess.TimeoutExpired:
                    result["implementations"].append({"language": language, "status": "build_timeout",
                        "build_seconds": time.perf_counter() - build_started,
                        "source_sha256": source_hash})
                    hard_failure = True
                    continue
                row = {
                    "language": language, "compiler": impl.get("compiler"),
                    "compile_kind": impl.get("compile_kind", "compile"),
                    "runtime_version": command_version(impl["runtime"]) if impl.get("runtime") else None,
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
                if warmup["status"] == "unavailable":
                    # Preserve a missing runtime/tool as an availability issue;
                    # do not collapse it into a wrong-output or program failure.
                    row["status"] = "unavailable"
                    row["runtime_error"] = warmup.get("error")
                    row["warmup"] = warmup
                    missing_tool = True
                    result["implementations"].append(row)
                    continue
                if warmup["status"] != "success" or row["warmup_stdout"] != normalize_output(workload["expected_stdout"]):
                    row["status"] = "wrong_output_or_runtime_failure"
                    row["warmup"] = warmup
                    hard_failure = True
                    result["implementations"].append(row)
                    continue
                prepared.append({"row": row, "language": language})

            measurement_rounds = []
            rounds = interleaved_rounds(prepared, args.runs, rng.randrange(0, 2**63))
            for round_index, round_items in enumerate(rounds):
                measurement_rounds.append([item["language"] for item in round_items])
                for position, item in enumerate(round_items):
                    row = item["row"]
                    sample = run_measured(row["run_command"], args.timeout)
                    actual = observed_output(sample)
                    sample["output_matches"] = sample["status"] == "success" and actual == normalize_output(workload["expected_stdout"])
                    sample["round"] = round_index
                    sample["position_in_round"] = position
                    if sample["status"] == "unavailable":
                        row["status"] = "unavailable"
                        row["runtime_error"] = sample.get("error")
                        missing_tool = True
                    elif not sample["output_matches"]:
                        row["status"] = "invalid_result"
                        hard_failure = True
                    row["runs"].append(sample)

            result["measurement_rounds"] = measurement_rounds
            for item in prepared:
                row = item["row"]
                complete_success = (
                    row["status"] == "built"
                    and len(row["runs"]) == args.runs
                    and all(sample.get("output_matches") for sample in row["runs"])
                )
                # Never publish partial medians as a valid implementation result.
                walls = [x.get("wall_seconds") for x in row["runs"] if x.get("output_matches")] if complete_success else []
                cpus = [x.get("cpu_seconds") for x in row["runs"] if x.get("output_matches")] if complete_success else []
                rss = [x.get("rss_peak_kib") for x in row["runs"] if x.get("output_matches")] if complete_success else []
                energy = [x.get("energy_package_uj") for x in row["runs"] if x.get("output_matches")] if complete_success else []
                row.update({
                    "wall_median_seconds": median(walls),
                    "throughput_units_per_second": (1.0 / median(walls)) if median(walls) else None,
                    "wall_p95_seconds": percentile(walls, 0.95),
                    "wall_p99_seconds": percentile(walls, 0.99),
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
        finally:
            for temp in temp_dirs:
                shutil.rmtree(temp, ignore_errors=True)
        rows = result["implementations"]
        # Keep a stable nullable metric schema for every status, including
        # missing source/compiler/runtime and failed or incomplete runs.
        for row in rows:
            for field in (
                "wall_median_seconds", "throughput_units_per_second",
                "wall_p95_seconds", "wall_p99_seconds", "cpu_median_seconds",
                "rss_median_kib", "energy_median_uj", "allocation_count",
                "allocated_bytes", "copied_bytes",
            ):
                row.setdefault(field, None)
            for field in ("cpu_available", "rss_available", "energy_available"):
                row.setdefault(field, False)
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
        "workload", "language", "compiler", "compile_kind", "compiler_version", "runtime_version", "status",
        "build_seconds", "wall_median_seconds", "wall_p95_seconds", "wall_p99_seconds", "throughput_units_per_second",
        "cpu_median_seconds", "rss_median_kib", "energy_median_uj",
        "cpu_available", "rss_available", "energy_available", "pareto_axes", "pareto_dominated",
        "source_sha256", "measurement_seed",
    ]
    with csv_output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        for workload in report["workloads"]:
            for row in workload["implementations"]:
                writer.writerow({"workload": workload["id"], "measurement_seed": seed, **{
                    key: row.get(key) for key in columns if key not in {"workload", "measurement_seed"}
                }})
    print(f"Rapport JSON : {output.relative_to(ROOT) if output.is_relative_to(ROOT) else output}")
    print(f"Table CSV    : {csv_output.relative_to(ROOT) if csv_output.is_relative_to(ROOT) else csv_output}")
    for workload in report["workloads"]:
        print(f"\n{workload['id']} — {workload.get('unit')}")
        print("Langage | build s | médiane ms | p95 ms | p99 ms | unités/s | CPU ms | RSS KiB | énergie µJ | statut")
        for row in workload["implementations"]:
            def fmt(key, scale=1):
                value = row.get(key)
                return "n/d" if value is None else f"{value * scale:.3f}"
            print(f"{row['language']} | {fmt('build_seconds')} | {fmt('wall_median_seconds',1000)} | "
                  f"{fmt('wall_p95_seconds',1000)} | {fmt('wall_p99_seconds',1000)} | "
                  f"{fmt('throughput_units_per_second')} | {fmt('cpu_median_seconds',1000)} | {fmt('rss_median_kib')} | "
                  f"{fmt('energy_median_uj')} | {row['status']}")
    return 1 if hard_failure or (args.require_all and missing_tool) else 0


if __name__ == "__main__":
    sys.exit(main())
