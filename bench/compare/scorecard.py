#!/usr/bin/env python3
"""Counterbalanced cross-language scorecard; stdlib only."""

import argparse
import csv
import hashlib
import json
import os
import platform
import random
import subprocess
try:
    import resource
except ImportError:  # pragma: no cover - non-POSIX host
    resource = None
import statistics
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).parent))
from run import expand, observed_output, percentile, rapl_counter


def bootstrap_median_ci(values, seed, samples=2000):
    """Deterministic percentile bootstrap CI; descriptive, not a significance test."""
    clean = [float(value) for value in values if isinstance(value, (int, float))]
    if len(clean) < 5:
        return None
    rng = random.Random(seed)
    estimates = []
    for _ in range(samples):
        estimates.append(statistics.median(rng.choices(clean, k=len(clean))))
    estimates.sort()
    return {"lower_95": estimates[int(0.025 * (samples - 1))],
            "upper_95": estimates[int(0.975 * (samples - 1))],
            "method": "percentile bootstrap of the median",
            "resamples": samples}


def shuffled_rounds(identifiers, rounds, seed):
    """Return one deterministic randomized order per round."""
    rng = random.Random(seed)
    result = []
    for _ in range(rounds):
        order = list(identifiers)
        rng.shuffle(order)
        result.append(order)
    return result


def compiler_version(command):
    """Use each toolchain's actual version subcommand."""
    import subprocess
    argv = [command, "version"] if Path(command).name == "go" else [command, "--version"]
    try:
        proc = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=5)
        output = (proc.stdout or proc.stderr).strip().splitlines()
        return output[0] if output else None
    except (OSError, subprocess.SubprocessError):
        return None


def checked_energy_delta(before, after):
    """Return a package-counter delta only when domain and range provenance agree."""
    if before is None or after is None:
        return None, "unsupported"
    domain = before.get("domain")
    if not domain or domain != after.get("domain"):
        return None, "invalid"
    maximum = before.get("max_uj")
    if maximum != after.get("max_uj"):
        return None, "invalid"
    first, last = before.get("value_uj"), after.get("value_uj")
    if not isinstance(first, int) or not isinstance(last, int) or first < 0 or last < 0:
        return None, "invalid"
    if maximum is not None and (not isinstance(maximum, int) or maximum <= 0 or first >= maximum or last >= maximum):
        return None, "invalid"
    if last >= first:
        return last - first, "measured"
    if maximum is None:
        return None, "invalid"
    return maximum - first + last, "measured"


def run_scorecard_sample(argv, timeout):
    """Measure with blocking wait; avoid 1ms procfs polling quantization."""
    energy_before = rapl_counter()
    before = None
    if resource is not None:
        try:
            before = resource.getrusage(resource.RUSAGE_CHILDREN)
        except (OSError, ValueError):
            before = None
    started = time.perf_counter()
    try:
        proc = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
        elapsed = time.perf_counter() - started
        sample = {
            "status": "success" if proc.returncode == 0 else "failed",
            "returncode": proc.returncode, "wall_seconds": elapsed,
            "stdout": proc.stdout, "stderr": proc.stderr,
            "rss_peak_kib": None,
            "rss_method": "unsupported in blocking-wait sampler; no polling approximation",
        }
    except subprocess.TimeoutExpired as exc:
        elapsed = time.perf_counter() - started
        stdout = exc.stdout.decode("utf-8", "replace") if isinstance(exc.stdout, bytes) else (exc.stdout or "")
        stderr = exc.stderr.decode("utf-8", "replace") if isinstance(exc.stderr, bytes) else (exc.stderr or "")
        sample = {"status": "timeout", "returncode": None, "wall_seconds": elapsed,
                  "stdout": stdout, "stderr": stderr, "rss_peak_kib": None}
    except OSError as exc:
        sample = {"status": "unavailable", "returncode": None, "wall_seconds": None,
                  "stdout": "", "stderr": str(exc), "rss_peak_kib": None}
    after = None
    if resource is not None:
        try:
            after = resource.getrusage(resource.RUSAGE_CHILDREN)
        except (OSError, ValueError):
            after = None
    energy_after = rapl_counter()
    energy_delta, energy_availability = checked_energy_delta(energy_before, energy_after)
    sample["energy_package_uj"] = energy_delta
    sample["energy_domain"] = energy_before.get("domain") if energy_availability == "measured" else None
    sample["energy_availability"] = energy_availability
    sample["energy_method"] = "validated Linux powercap package counter delta"
    sample["energy_scope"] = "hardware package domain; includes unrelated system activity"
    if before is not None and after is not None:
        cpu = (after.ru_utime - before.ru_utime) + (after.ru_stime - before.ru_stime)
        sample["cpu_seconds"] = max(0.0, cpu)
        sample["cpu_method"] = "getrusage(RUSAGE_CHILDREN) before/after delta"
        sample["cpu_scope"] = "child_process_and_waited_descendants"
    else:
        sample["cpu_seconds"] = None
        sample["cpu_method"] = "unsupported"
        sample["cpu_scope"] = None
    return sample

def resolve_source_path(root, source):
    """Resolve a manifest source and reject symlink-based repository escapes."""
    if not isinstance(source, str) or not source or Path(source).is_absolute():
        raise ValueError("source must be a non-empty repository-relative path")
    root = Path(root).resolve()
    resolved = (root / source).resolve()
    try:
        resolved.relative_to(root)
    except ValueError as exc:
        raise ValueError("source resolves outside the repository root") from exc
    return resolved


def validate_manifest(manifest):
    """Reject ambiguous workload and implementation identities before compiling."""
    errors = []
    if not isinstance(manifest, dict):
        return ["manifest root must be an object"]
    suite = manifest.get("suite")
    workloads = manifest.get("workloads")
    if (manifest.get("schema_version") != 1 or not isinstance(suite, str)
            or not suite.strip() or not isinstance(workloads, list) or not workloads):
        return ["expected schema_version=1 and a non-empty workloads list"]
    workload_ids = set()
    for workload in workloads:
        if not isinstance(workload, dict):
            errors.append("workload entries must be objects")
            continue
        identifier = workload.get("id")
        if not isinstance(identifier, str) or not identifier or identifier in workload_ids:
            errors.append("workload ids must be non-empty and unique")
        if isinstance(identifier, str):
            workload_ids.add(identifier)
        if not isinstance(workload.get("expected_stdout"), str):
            errors.append(str(identifier) + ": expected_stdout must be a string")
        implementations = workload.get("implementations")
        if not isinstance(implementations, list) or not implementations:
            errors.append(str(identifier) + ": implementations must be a non-empty list")
            continue
        languages = set()
        for impl in implementations:
            if not isinstance(impl, dict):
                errors.append(str(identifier) + ": implementation entries must be objects")
                continue
            language = impl.get("language")
            if not isinstance(language, str) or not language or language in languages:
                errors.append(str(identifier) + ": implementation languages must be non-empty and unique")
            if isinstance(language, str):
                languages.add(language)
            source = impl.get("source")
            if (not isinstance(source, str) or not source.strip()
                    or Path(source).is_absolute() or ".." in Path(source).parts):
                errors.append(str(identifier) + "/" + str(language) + ": source must be a repository-relative path")
            for field in ("compile", "run"):
                command = impl.get(field)
                if not isinstance(command, list) or not command or not all(isinstance(x, str) and x for x in command):
                    errors.append(str(identifier) + "/" + str(language) + ": " + field + " must be a non-empty string array")
    return errors


def host_profile():
    """Capture host limits that materially affect cross-language measurements."""
    profile = {
        "kernel": platform.release(),
        "loadavg_1_5_15": None,
        "cpu_model": None,
        "cpu_governor": None,
        "cgroup_cpu_max": None,
        "cgroup_memory_max": None,
        "cgroup_cpuset": None,
    }
    try:
        profile["loadavg_1_5_15"] = list(os.getloadavg())
    except (AttributeError, OSError):
        pass
    try:
        for line in Path("/proc/cpuinfo").read_text(encoding="utf-8", errors="replace").splitlines():
            if line.lower().startswith(("model name", "hardware")) and ":" in line:
                profile["cpu_model"] = line.split(":", 1)[1].strip()
                break
    except OSError:
        pass
    for key, path in (
        ("cpu_governor", "/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor"),
        ("cgroup_cpu_max", "/sys/fs/cgroup/cpu.max"),
        ("cgroup_memory_max", "/sys/fs/cgroup/memory.max"),
        ("cgroup_cpuset", "/sys/fs/cgroup/cpuset.cpus.effective"),
    ):
        try:
            value = Path(path).read_text(encoding="utf-8").strip()
            profile[key] = value or None
        except OSError:
            pass
    return profile


def build_one(impl, timeout):
    try:
        source = resolve_source_path(ROOT, impl["source"])
    except (OSError, ValueError) as exc:
        return {"language": impl["language"], "status": "invalid_source",
                "error": str(exc)}
    if not source.is_file():
        return {"language": impl["language"], "status": "missing_source"}
    source_hash = hashlib.sha256(source.read_bytes()).hexdigest()
    temp = tempfile.TemporaryDirectory(prefix="heaven-scorecard-v2-")
    binary = str(Path(temp.name) / ("program.exe" if sys.platform == "win32" else "program"))
    values = {"root": str(ROOT), "source": str(source), "binary": binary}
    command = expand(impl["compile"], values)
    started = time.perf_counter()
    import subprocess
    try:
        proc = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    except FileNotFoundError as exc:
        temp.cleanup()
        return {"language": impl["language"], "status": "unavailable", "error": str(exc)}
    except subprocess.TimeoutExpired:
        temp.cleanup()
        return {"language": impl["language"], "status": "build_timeout",
                "build_seconds": time.perf_counter() - started}
    elapsed = time.perf_counter() - started
    if proc.returncode:
        temp.cleanup()
        return {"language": impl["language"], "status": "build_failed",
                "build_seconds": elapsed, "build_returncode": proc.returncode,
                "build_stderr": proc.stderr[-4000:]}
    return {
        "language": impl["language"], "compiler": impl.get("compiler"),
        "compiler_version": compiler_version(impl["compile"][0]),
        "source_sha256": source_hash, "compile_command": command,
        "run_command": expand(impl["run"], values),
        "build_seconds": elapsed, "build_returncode": proc.returncode,
        "binary_size_bytes": Path(binary).stat().st_size,
        "status": "built", "_temp": temp,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path,
                        default=Path(__file__).with_name("manifest.scorecard-v2.json"))
    parser.add_argument("--runs", type=int, default=15)
    parser.add_argument("--timeout", type=float, default=60)
    parser.add_argument("--seed", type=int, default=20261229)
    parser.add_argument("--require-all", action="store_true")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.runs < 5 or args.timeout <= 0:
        parser.error("--runs must be at least 5 and --timeout must be positive")

    manifest = json.loads(args.manifest.resolve().read_text(encoding="utf-8"))
    errors = validate_manifest(manifest)
    if errors:
        parser.error("invalid scorecard manifest: " + "; ".join(errors))
    report = {
        "schema_version": 2, "suite": manifest["suite"],
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "environment": {
            "commit": __import__("subprocess").run(["git", "rev-parse", "HEAD"], cwd=ROOT,
                capture_output=True, text=True).stdout.strip() or None,
            "os": platform.platform(), "machine": platform.machine(),
            "processor": platform.processor(), "python": platform.python_version(),
            "cpu_count": os.cpu_count(),
            "host_profile": host_profile(),
        },
        "protocol": {
            "runs": args.runs, "seed": args.seed, "warmups_per_implementation": 1,
            "order": "build order randomized; warmups randomized; each measured round independently shuffled",
            "timing": "fresh process wall time; includes process startup, execution, output capture and exit",
            "cpu": "resource.getrusage(RUSAGE_CHILDREN) before/after delta; child plus waited descendants; null when unsupported",
            "rss": "unavailable in blocking-wait sampler; no 1ms polling approximation is used",
            "statistics": "median, nearest-rank p95, deterministic 95% percentile bootstrap interval for median",
            "correctness": "exact stdout match required for warmup and every measured sample",
            "limits": [
                "Only workloads present in the manifest are compared.",
                "One compilation per implementation; build time is exploratory and affected by compiler cache state.",
                "RSS is intentionally unavailable in this low-overhead sampler; package energy may be unavailable or noisy.",
                "Package energy is system-domain energy, not process-attributed energy.",
                "The scorecard does not establish universal language performance or semantic equivalence beyond each fixture."
            ]
        },
        "workloads": []
    }
    missing = False
    failed = False
    for workload_index, workload in enumerate(manifest["workloads"]):
        expected = workload["expected_stdout"].rstrip("\r\n")
        implementations = workload["implementations"]
        rng = random.Random(args.seed + workload_index)
        build_order = list(range(len(implementations)))
        rng.shuffle(build_order)
        rows = [None] * len(implementations)
        for index in build_order:
            row = build_one(implementations[index], args.timeout)
            rows[index] = row
            if row["status"] == "unavailable":
                missing = True
            elif row["status"] != "built":
                failed = True

        ready = [row for row in rows if row["status"] == "built"]
        if args.require_all and len(ready) != len(implementations):
            failed = True

        warmup_order = shuffled_rounds([row["language"] for row in ready], 1,
                                       args.seed + 1000 + workload_index)[0]
        by_language = {row["language"]: row for row in ready}
        for language in warmup_order:
            row = by_language[language]
            sample = run_scorecard_sample(row["run_command"], args.timeout)
            if sample["status"] != "success" or observed_output(sample) != expected:
                row["status"] = "invalid_warmup"
                row["warmup"] = sample
                failed = True
            else:
                row["warmup_status"] = "success"
                row["warmup_wall_seconds"] = sample.get("wall_seconds")
                row["warmup_cpu_seconds"] = sample.get("cpu_seconds")

        rounds = shuffled_rounds([row["language"] for row in ready], args.runs,
                                 args.seed + 2000 + workload_index)
        order_log = []
        for round_index, order in enumerate(rounds):
            order_log.append({"round": round_index + 1, "order": order})
            for language in order:
                row = by_language[language]
                if row["status"] != "built":
                    continue
                sample = run_scorecard_sample(row["run_command"], args.timeout)
                actual = observed_output(sample)
                sample["output_matches"] = sample["status"] == "success" and actual == expected
                if not sample["output_matches"]:
                    row["status"] = "invalid_result"
                    failed = True
                row.setdefault("runs", []).append(sample)

        for row in rows:
            if row["status"] == "built":
                valid = [sample for sample in row.get("runs", []) if sample.get("output_matches")]
                walls = [sample["wall_seconds"] for sample in valid]
                row.update({
                    "status": "success" if len(valid) == args.runs else "invalid_result",
                    "valid_samples": len(valid),
                    "wall_median_seconds": statistics.median(walls) if walls else None,
                    "wall_p95_seconds": percentile(walls, 0.95),
                    "wall_median_ci95": bootstrap_median_ci(walls, args.seed + len(row["language"])),
                    "cpu_median_seconds": statistics.median([s["cpu_seconds"] for s in valid
                        if s.get("cpu_seconds") is not None]) if any(s.get("cpu_seconds") is not None for s in valid) else None,
                    "rss_median_kib": statistics.median([s["rss_peak_kib"] for s in valid
                        if s.get("rss_peak_kib") is not None]) if any(s.get("rss_peak_kib") is not None for s in valid) else None,
                    "energy_package_median_uj": statistics.median([s["energy_package_uj"] for s in valid
                        if s.get("energy_package_uj") is not None]) if any(s.get("energy_package_uj") is not None for s in valid) else None,
                    "energy_valid_samples": sum(s.get("energy_package_uj") is not None for s in valid),
                    "energy_availability": ("measured" if any(s.get("energy_availability") == "measured" for s in valid)
                        else "invalid" if any(s.get("energy_availability") == "invalid" for s in valid)
                        else "unsupported"),
                })
            temp = row.pop("_temp", None)
            if temp is not None:
                temp.cleanup()
        report["workloads"].append({
            "id": workload["id"], "unit": workload.get("unit"),
            "description": workload.get("description"), "expected_stdout": expected,
            "build_order": [implementations[i]["language"] for i in build_order],
            "measured_order": order_log, "implementations": rows,
        })

    output = args.output or ROOT / "bench/results" / (
        "scorecard-v2-" + datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ") + ".json")
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    csv_path = output.with_suffix(".csv")
    fields = ["workload", "language", "compiler", "compiler_version", "status",
              "build_seconds", "binary_size_bytes", "warmup_wall_seconds",
              "wall_median_seconds", "wall_p95_seconds", "cpu_median_seconds",
              "rss_median_kib", "energy_package_median_uj", "energy_valid_samples", "energy_availability", "valid_samples",
              "source_sha256"]
    with csv_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields)
        writer.writeheader()
        for workload in report["workloads"]:
            for row in workload["implementations"]:
                writer.writerow({"workload": workload["id"],
                    **{field: row.get(field) for field in fields if field != "workload"}})
    print(f"JSON: {output}")
    print(f"CSV:  {csv_path}")
    for workload in report["workloads"]:
        print(f"\n{workload['id']} ({workload.get('unit')})")
        for row in workload["implementations"]:
            value = row.get("wall_median_seconds")
            print(f"{row['language']:>8}  {value * 1000:.3f} ms" if value is not None
                  else f"{row['language']:>8}  {row['status']}")
    return 1 if failed or (args.require_all and missing) else 0


if __name__ == "__main__":
    sys.exit(main())
