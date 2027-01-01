#!/usr/bin/env python3
"""GREEN & FAST: fair native cross-language measurements (stdlib only)."""

import argparse
import csv
import errno
import hashlib
import json
import math
import os
import platform
import random
import re
import select
import statistics
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_MANIFEST = Path(__file__).with_name("manifest.json")

# Allocation counters are collected only in a separate, untimed diagnostic process.
# They are not mixed with the standard timing samples.
ALLOC_STATS_KEYS = (
    "allocation_count", "allocated_bytes", "live_bytes",
    "peak_live_bytes", "allocation_failures",
)
ALLOC_STATS_LINE = re.compile(r"^HEAVEN_ALLOC_STATS(?:\s+|$)")
UNAVAILABLE_METRIC_REASONS = {
    "allocation_count_reason": "not_collected: rerun with --allocation-diagnostics",
    "allocated_bytes_reason": "not_collected: rerun with --allocation-diagnostics",
    "copied_bytes_reason": "not_instrumented: semantic copy and move operations are not attributed",
}


def parse_allocation_stats(stderr):
    """Parse exactly one complete, trusted allocator summary line from stderr."""
    lines = [line.strip() for line in (stderr or "").splitlines()
             if ALLOC_STATS_LINE.match(line)]
    if len(lines) != 1:
        return {"status": "missing" if not lines else "ambiguous",
                "reason": "expected exactly one HEAVEN_ALLOC_STATS line"}
    fields = lines[0].split()
    if not fields or fields[0] != "HEAVEN_ALLOC_STATS":
        return {"status": "malformed", "reason": "invalid prefix"}
    values = {}
    for field in fields[1:]:
        if field.count("=") != 1:
            return {"status": "malformed", "reason": "invalid field syntax"}
        key, value = field.split("=", 1)
        if key in values or key not in (*ALLOC_STATS_KEYS, "copied_bytes"):
            return {"status": "malformed", "reason": "duplicate or unknown field"}
        values[key] = value
    if set(values) != {*ALLOC_STATS_KEYS, "copied_bytes"}:
        return {"status": "malformed", "reason": "missing required fields"}
    parsed = {}
    for key in ALLOC_STATS_KEYS:
        value = values[key]
        if not value.isascii() or not value.isdecimal() or len(value) > 20:
            return {"status": "malformed", "reason": f"invalid integer for {key}"}
        number = int(value)
        if number > 18446744073709551615:
            return {"status": "malformed", "reason": f"integer out of u64 range for {key}"}
        parsed[key] = number
    if values["copied_bytes"] != "unavailable":
        return {"status": "malformed", "reason": "copied_bytes must remain unavailable"}
    parsed.update({
        "status": "success",
        "copied_bytes": None,
        "copied_bytes_reason": "not_instrumented: semantic copy and move operations are not attributed",
        "source": "HEAVEN_ALLOC_STATS",
        "scope": "main_cli_allocator",
    })
    return parsed


def build_environment(implementation, enable_mir_constant_fold):
    """Return a deterministic build-only environment for the Heaven MIR pass."""
    if implementation.get("language") != "Heaven":
        return None
    environment = os.environ.copy()
    if enable_mir_constant_fold:
        environment["HEAVEN_MIR_CONST_FOLD"] = "1"
    else:
        # A caller's shell must not silently turn the baseline into the opt-in build.
        environment.pop("HEAVEN_MIR_CONST_FOLD", None)
    return environment


def allocation_diagnostic_command(row):
    """Return the compiler CLI command whose allocator is actually instrumented.

    The current counter is installed in the Heaven CLI process. A standalone
    QBE executable does not contain this wrapper, so runtime commands are never
    used for this compiler-phase diagnostic.
    """
    if row.get("language") != "Heaven" or row.get("compiler") != "heaven-qbe":
        return None
    command = row.get("compile_command")
    return list(command) if isinstance(command, list) and command else None


def git(*args):
    try:
        return subprocess.run(["git", *args], cwd=ROOT, text=True,
                              capture_output=True, check=True, timeout=3).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None


def git_status_snapshot(root=ROOT):
    """Return every tracked/untracked worktree change, or None if Git is unavailable."""
    try:
        proc = subprocess.run(
            ["git", "status", "--porcelain=v2", "--untracked-files=all"],
            cwd=root, text=True, capture_output=True, check=True, timeout=5,
        )
        return proc.stdout.splitlines()
    except (OSError, subprocess.SubprocessError):
        return None


def dirty_from_status(status):
    """Preserve unknown Git state as None; never mislabel it as clean."""
    return None if status is None else bool(status)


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
    """Return a wrap-aware delta only for the same identified RAPL domain.

    Counter values from different domains or ranges are incomparable.
    Missing/invalid wrap metadata must remain unavailable, never be guessed.
    """
    if before is None or after is None:
        return None
    domain = before.get("domain")
    if not isinstance(domain, str) or not domain.strip() or domain != after.get("domain"):
        return None
    before_max = before.get("max_uj")
    after_max = after.get("max_uj")
    if before_max != after_max:
        return None
    start = before.get("value_uj")
    end = after.get("value_uj")
    if (isinstance(start, bool) or not isinstance(start, int) or start < 0 or
            isinstance(end, bool) or not isinstance(end, int) or end < 0):
        return None
    if before_max is not None:
        if isinstance(before_max, bool) or not isinstance(before_max, int) or before_max <= 0:
            return None
        if start >= before_max or end >= before_max:
            return None
    if end >= start:
        return end - start
    if before_max is None:
        return None
    return (before_max - start) + end


def parse_version_output(stdout, stderr, returncode):
    """Return a real version line, not an error/usage diagnostic."""
    if returncode != 0:
        return None
    lines = (stdout or stderr or "").strip().splitlines()
    if not lines:
        return None
    first = lines[0].strip()
    lowered = first.lower()
    if lowered.startswith(("unknown option", "unrecognized option", "invalid option", "usage:", "error:")):
        return None
    return first or None


def command_version(command):
    """Run an explicit version command, or fall back to COMMAND --version."""
    argv = list(command) if isinstance(command, (list, tuple)) else [command, "--version"]
    if not argv:
        return None
    try:
        proc = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True, timeout=3)
        return parse_version_output(proc.stdout, proc.stderr, proc.returncode)
    except (OSError, subprocess.SubprocessError):
        return None


def command_output(command):
    """Return the first output line from an exact version/probe command."""
    try:
        proc = subprocess.run(command, cwd=ROOT, capture_output=True,
                              text=True, timeout=5)
        lines = (proc.stdout or proc.stderr).strip().splitlines()
        return lines[0] if proc.returncode == 0 and lines else None
    except (OSError, subprocess.SubprocessError):
        return None


def implementation_metadata(workload, implementation):
    """Preserve declared comparison context even when a tool is unavailable."""
    return {
        "profile": workload.get("profile", "unspecified"),
        "comparison_class": workload.get("comparison_class", "unspecified"),
        "numeric_representation": implementation.get("numeric_representation"),
        "memory_management": implementation.get("memory_management"),
        "access_semantics": implementation.get("access_semantics"),
        "implementation_strategy": implementation.get("implementation_strategy"),
        "runtime_engine": implementation.get("runtime_engine"),
    }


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


def wait4_retry(pid, options):
    """Retry wait4 after signal interruption without changing child ownership."""
    while True:
        try:
            return os.wait4(pid, options)
        except InterruptedError:
            continue


def run_measured(argv, timeout, extra_env=None):
    """Measure one direct child; use wait4 rusage where the OS exposes it."""
    child_env = os.environ.copy()
    if extra_env:
        child_env.update(extra_env)
    out_file = tempfile.TemporaryFile()
    err_file = tempfile.TemporaryFile()
    before_energy = rapl_counter()
    started = time.perf_counter()
    deadline = started + timeout
    if hasattr(os, "fork") and hasattr(os, "wait4"):
        try:
            pid = os.fork()
        except OSError as exc:
            out_file.close()
            err_file.close()
            return {"status": "unavailable", "error": f"fork failed: {exc}"}
        if pid == 0:
            try:
                os.chdir(ROOT)
                os.dup2(out_file.fileno(), 1)
                os.dup2(err_file.fileno(), 2)
                os.execvpe(argv[0], argv, child_env)
            except BaseException as exc:
                try:
                    os.write(2, (f"exec failed: {exc}\\n").encode("utf-8", "replace"))
                finally:
                    os._exit(127)
        timed_out = False
        status = None
        usage = None
        pidfd = None
        # Linux pidfds become readable on child exit. Waiting on one avoids
        # waking the parent every millisecond and adding scheduler jitter to
        # short benchmark samples. Keep the portable wait4 polling fallback.
        if hasattr(os, "pidfd_open"):
            try:
                pidfd = os.pidfd_open(pid, 0)
            except OSError:
                pidfd = None
        pidfd_poller = None
        if pidfd is not None and hasattr(select, "poll"):
            pidfd_poller = select.poll()
            pidfd_poller.register(pidfd, select.POLLIN)
        try:
            while status is None:
                try:
                    waited, child_status, child_usage = wait4_retry(pid, os.WNOHANG)
                except OSError as exc:
                    # Keep the child lifecycle owned by this parent even on a
                    # collection error. ECHILD means another reaper already won,
                    # so never signal a potentially reused PID in that case.
                    if exc.errno != errno.ECHILD:
                        try:
                            os.kill(pid, 9)
                        except ProcessLookupError:
                            pass
                        try:
                            wait4_retry(pid, 0)
                        except OSError:
                            pass
                    out_file.close()
                    err_file.close()
                    return {"status": "wait_failed", "error": str(exc)}
                if waited == pid:
                    status, usage = child_status, child_usage
                    break
                remaining = deadline - time.perf_counter()
                if remaining <= 0:
                    # Recheck once at the deadline before deciding to kill.
                    waited, child_status, child_usage = wait4_retry(pid, os.WNOHANG)
                    if waited == pid:
                        status, usage = child_status, child_usage
                        break
                    timed_out = True
                    try:
                        os.kill(pid, 9)
                    except ProcessLookupError:
                        pass
                    _, status, usage = wait4_retry(pid, 0)
                    break
                if pidfd_poller is not None:
                    try:
                        pidfd_poller.poll(max(1, math.ceil(remaining * 1000)))
                    except InterruptedError:
                        continue
                else:
                    time.sleep(min(0.001, remaining))
        finally:
            if pidfd is not None:
                os.close(pidfd)
        elapsed = time.perf_counter() - started
        after_energy = rapl_counter()
        out_file.seek(0)
        err_file.seek(0)
        stdout = out_file.read().decode("utf-8", "replace")
        stderr = err_file.read().decode("utf-8", "replace")
        out_file.close()
        err_file.close()
        returncode = os.waitstatus_to_exitcode(status)
        # ru_maxrss units are explicitly normalized only on known platforms.
        if sys.platform.startswith("linux"):
            rss_kib = usage.ru_maxrss
            rss_source = "wait4_ru_maxrss_direct_child_linux_kib"
        elif sys.platform == "darwin":
            rss_kib = usage.ru_maxrss / 1024
            rss_source = "wait4_ru_maxrss_direct_child_macos_bytes_to_kib"
        else:
            rss_kib = None
            rss_source = None
        return {
            "status": "timeout" if timed_out else ("success" if returncode == 0 else "failed"),
            "returncode": returncode,
            "wall_seconds": elapsed,
            "cpu_seconds": usage.ru_utime + usage.ru_stime,
            "rss_peak_kib": rss_kib,
            "cpu_source": "wait4_rusage_direct_child",
            "rss_source": rss_source,
            "energy_package_uj": energy_delta(before_energy, after_energy),
            "energy_domain": before_energy.get("domain") if before_energy else None,
            "stdout": stdout, "stderr": stderr,
        }

    # Portable fallback: retain wall-time and output validation, but do not
    # invent per-child CPU/RSS attribution when the platform lacks wait4.
    try:
        process = subprocess.Popen(argv, cwd=ROOT, stdout=out_file, stderr=err_file, env=child_env)
    except OSError as exc:
        out_file.close()
        err_file.close()
        return {"status": "unavailable", "error": str(exc)}
    timed_out = False
    try:
        remaining = max(0.0, deadline - time.perf_counter())
        process.wait(timeout=remaining)
    except subprocess.TimeoutExpired:
        timed_out = True
        process.kill()
        process.wait()
    elapsed = time.perf_counter() - started
    after_energy = rapl_counter()
    out_file.seek(0)
    err_file.seek(0)
    stdout = out_file.read().decode("utf-8", "replace")
    stderr = err_file.read().decode("utf-8", "replace")
    out_file.close()
    err_file.close()
    returncode = process.returncode
    return {
        "status": "timeout" if timed_out else ("success" if returncode == 0 else "failed"),
        "returncode": returncode, "wall_seconds": elapsed,
        "cpu_seconds": None, "rss_peak_kib": None,
        "cpu_source": None, "rss_source": None,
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


def counterbalanced_round_order(base_order, round_index):
    """Rotate a seeded base order; reverse direction every full cycle.

    Every implementation occupies every position once per len(base_order) rounds.
    The caller records the resulting order for audit and reproducibility.
    """
    if round_index < 0:
        raise ValueError("round_index must be non-negative")
    items = list(base_order)
    if not items:
        return []
    width = len(items)
    cycle, offset = divmod(round_index, width)
    if cycle % 2:
        items.reverse()
    return items[offset:] + items[:offset]


def median_absolute_deviation(values):
    clean = [v for v in values if isinstance(v, (int, float))]
    if not clean:
        return None
    center = statistics.median(clean)
    return statistics.median(abs(value - center) for value in clean)

def bootstrap_median_ci(values, iterations=4000, confidence=0.95, seed=0):
    """Deterministic percentile bootstrap CI for the median."""
    clean = [v for v in values if isinstance(v, (int, float))]
    if len(clean) < 2:
        return None
    if iterations < 100 or not 0 < confidence < 1:
        raise ValueError("bootstrap requires >=100 iterations and confidence in (0, 1)")
    rng = random.Random(seed)
    estimates = []
    size = len(clean)
    for _ in range(iterations):
        sample = [clean[rng.randrange(size)] for _ in range(size)]
        estimates.append(statistics.median(sample))
    estimates.sort()
    tail = (1.0 - confidence) / 2.0
    lower = max(0, min(iterations - 1, math.floor(tail * iterations)))
    upper = max(0, min(iterations - 1, math.ceil((1.0 - tail) * iterations) - 1))
    return {"confidence": confidence, "method": "percentile_bootstrap_median",
            "iterations": iterations, "lower": estimates[lower], "upper": estimates[upper]}

def paired_wall_comparison(left_runs, right_runs, bootstrap_iterations=4000, seed=0):
    """Compare two implementations within matched round blocks.

    A pair is admitted only when both fresh-process samples share a round index,
    both passed output validation, and both wall durations are finite and positive.
    The ratio is left_seconds / right_seconds (>1 means right is faster); the
    delta is left_seconds - right_seconds (>0 also means right is faster).
    """
    def valid_samples(samples):
        indexed = {}
        duplicates = set()
        for sample in samples:
            index = sample.get("index")
            wall = sample.get("wall_seconds")
            if (isinstance(index, int) and not isinstance(index, bool) and
                    sample.get("status") == "success" and
                    sample.get("output_matches") is True and
                    isinstance(wall, (int, float)) and not isinstance(wall, bool) and
                    math.isfinite(wall) and wall > 0):
                if index in indexed:
                    duplicates.add(index)
                else:
                    indexed[index] = float(wall)
        # Duplicate round IDs are ambiguous; discard the round instead of
        # silently making the last row win and biasing the paired estimate.
        for index in duplicates:
            indexed.pop(index, None)
        return indexed

    left = valid_samples(left_runs)
    right = valid_samples(right_runs)
    common = sorted(left.keys() & right.keys())
    ratios = [left[index] / right[index] for index in common]
    deltas = [left[index] - right[index] for index in common]
    minimum_pairs_for_ci = 101
    ci_eligible = len(common) >= minimum_pairs_for_ci
    return {
        "pair_count": len(common),
        "paired_round_indices": common,
        "left_over_right_wall_ratio_samples": ratios,
        "wall_delta_samples_seconds": deltas,
        "left_over_right_wall_ratio_median": median(ratios),
        "left_over_right_wall_ratio_median_bootstrap_ci95": (
            bootstrap_median_ci(ratios, bootstrap_iterations, 0.95, seed)
            if ci_eligible else None
        ),
        "wall_delta_median_seconds": median(deltas),
        "wall_delta_median_bootstrap_ci95_seconds": (
            bootstrap_median_ci(deltas, bootstrap_iterations, 0.95, seed + 1)
            if ci_eligible else None
        ),
        "bootstrap_minimum_pair_count": minimum_pairs_for_ci,
        "ci_eligibility": (
            "eligible" if ci_eligible else
            "no_valid_pairs" if not common else "insufficient_pairs"
        ),
        "interpretation": "ratio > 1 or delta > 0 means right implementation has lower wall time",
    }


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

def git_blob_sha1(data):
    """Return the canonical Git blob object ID for exact fixture bytes."""
    header = f"blob {len(data)}\0".encode("ascii")
    return hashlib.sha1(header + data).hexdigest()


def validate_workload(workload):
    """Validate declared work units and pinned source fixtures before builds."""
    if not isinstance(workload, dict):
        raise ValueError("each workload must be an object")
    name = workload.get("work_unit_name")
    count = workload.get("work_units_per_invocation")
    implementations = workload.get("implementations")
    expected_stdout = workload.get("expected_stdout")
    comparison_profile = workload.get("comparison_profile")
    algorithm_profile_id = workload.get("algorithm_profile_id")
    if comparison_profile not in ("idiomatic", "algorithmically_controlled"):
        raise ValueError("comparison_profile must be idiomatic or algorithmically_controlled")
    if comparison_profile == "algorithmically_controlled":
        if not isinstance(algorithm_profile_id, str) or not algorithm_profile_id.strip():
            raise ValueError("controlled workloads require a non-empty algorithm_profile_id")
    elif algorithm_profile_id is not None:
        raise ValueError("idiomatic workloads must not claim an algorithm_profile_id")
    if not isinstance(name, str) or not name.strip():
        raise ValueError("workload requires a non-empty work_unit_name")
    if isinstance(count, bool) or not isinstance(count, int) or count <= 0:
        raise ValueError("work_units_per_invocation must be a positive integer")
    if not isinstance(expected_stdout, str):
        raise ValueError("workload requires expected_stdout as a string")
    if not isinstance(implementations, list) or not implementations:
        raise ValueError("workload requires at least one implementation")
    seen_languages = set()
    strategies = set()
    for impl in implementations:
        if not isinstance(impl, dict):
            raise ValueError("each implementation must be an object")
        for field in ("language", "compiler", "source"):
            if not isinstance(impl.get(field), str) or not impl[field].strip():
                raise ValueError(f"each implementation requires a non-empty {field}")
        language_key = impl["language"].casefold()
        if language_key in seen_languages:
            raise ValueError("workload contains duplicate implementation languages")
        seen_languages.add(language_key)
        for field in ("compile", "run"):
            command = impl.get(field)
            if not isinstance(command, list) or not command or any(
                not isinstance(part, str) or not part for part in command
            ):
                raise ValueError(f"each implementation requires a non-empty {field} command")
        strategy = impl.get("algorithmic_strategy")
        if not isinstance(strategy, str) or not strategy.strip():
            raise ValueError("each implementation requires an algorithmic_strategy")
        strategies.add(strategy)
        expected = impl.get("source_git_blob_sha1")
        if not isinstance(expected, str) or len(expected) != 40 or any(
            char not in "0123456789abcdef" for char in expected
        ):
            raise ValueError("each implementation requires a lowercase Git blob SHA-1")
    if comparison_profile == "algorithmically_controlled" and len(strategies) != 1:
        raise ValueError("controlled workloads require one shared algorithmic_strategy")
    return name, count


def resolve_fixture_path(relative_path):
    """Resolve a manifest fixture without allowing absolute or escaping paths."""
    if not isinstance(relative_path, str) or not relative_path.strip():
        raise ValueError("fixture source path must be a non-empty string")
    candidate = Path(relative_path)
    if candidate.is_absolute():
        raise ValueError("fixture source path must be repository-relative")
    resolved = (ROOT / candidate).resolve()
    try:
        resolved.relative_to(ROOT.resolve())
    except ValueError as exc:
        raise ValueError("fixture source path escapes the repository root") from exc
    return resolved

def semantic_throughput(work_units, median_wall_seconds):
    """Return declared semantic work per second, or None without a valid duration."""
    if median_wall_seconds is None or median_wall_seconds <= 0:
        return None
    return work_units / median_wall_seconds

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST)
    parser.add_argument("--runs", type=int, default=101,
                        help="Valid fresh-process repetitions per implementation (campaign default: 101)")
    parser.add_argument("--warmups", type=int, default=3,
                        help="Warmup executions excluded from statistics (default: 3)")
    parser.add_argument("--seed", type=int, default=20261229,
                        help="Seed for reproducible implementation-order randomization and bootstrap")
    parser.add_argument("--bootstrap-iterations", type=int, default=4000,
                        help="Bootstrap resamples for the median confidence interval")
    parser.add_argument("--timeout", type=float, default=30)
    parser.add_argument("--language", action="append", help="Limit to a language (repeatable)")
    parser.add_argument("--mir-const-fold", action="store_true",
                        help="Enable the experimental certified block-local MIR constant-folding pass for Heaven builds only")
    parser.add_argument("--allocation-diagnostics", action="store_true",
                        help="Run one separate untimed HEAVEN_ALLOC_STATS diagnostic for each Heaven workload")
    parser.add_argument("--require-all", action="store_true",
                        help="Fail if any requested compiler/runtime is unavailable")
    parser.add_argument("--require-clean-tree", action="store_true",
                        help="Fail unless the repository worktree is clean before and after the campaign")
    parser.add_argument("--output", type=Path, help="JSON report path")
    args = parser.parse_args()
    if args.runs < 1 or args.warmups < 0 or args.timeout <= 0 or args.bootstrap_iterations < 100:
        parser.error("--runs must be positive, --warmups non-negative, --timeout positive, and --bootstrap-iterations >= 100")
    rng = random.Random(args.seed)
    status_before = git_status_snapshot()
    dirty_before = dirty_from_status(status_before)
    if args.require_clean_tree and dirty_before is not False:
        parser.error("clean-tree gate failed before campaign (dirty or Git status unavailable)")

    manifest_path = args.manifest.resolve()
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        parser.error(f"Cannot read manifest {manifest_path}: {exc}")
    if manifest.get("schema_version") != 1 or not isinstance(manifest.get("workloads"), list):
        parser.error("Unsupported manifest: expected schema_version=1 and workloads[]")
    try:
        for workload in manifest["workloads"]:
            validate_workload(workload)
    except ValueError as exc:
        parser.error(f"Invalid workload contract: {exc}")

    report = {
        "schema_version": 1,
        "suite": manifest.get("suite"),
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "environment": {
            "commit": git("rev-parse", "HEAD"), "tree_sha": git("rev-parse", "HEAD^{tree}"),
            "submodule_status": git("submodule", "status", "--recursive"),
            "manifest_sha256": hashlib.sha256(manifest_path.read_bytes()).hexdigest(),
            "dirty": dirty_before,
            "dirty_before": dirty_before, "dirty_after": None,
            "git_status_before": status_before,
            "git_status_after": None,
            "os": platform.platform(), "machine": platform.machine(),
            "processor": platform.processor(), "python": sys.version.split()[0],
            "cpu_count": os.cpu_count(), "energy_source": "Linux powercap package counter when readable",
            "cpu_source": "wait4 rusage for the exact direct child on POSIX; null where unavailable",
            "rss_source": "wait4 ru_maxrss for the exact direct child; normalized on Linux/macOS, otherwise null",
        },
        "method": {
            "build": "one optimized build per implementation; build wall time reported separately",
            "execution": "W warmups excluded, then N fresh-process runs; randomized implementation order, raw samples, robust dispersion and bootstrap median CI retained",
            "allocation_diagnostics": ("one additional untimed Heaven compile_qbe CLI invocation per workload; compiler allocator counters are not timing samples" if args.allocation_diagnostics else "disabled; use --allocation-diagnostics for separate Heaven allocator counters"),
            "mir_constant_folding": ("enabled for Heaven compilation only via HEAVEN_MIR_CONST_FOLD=1; runtime process does not inherit the flag" if args.mir_const_fold else "disabled; default compiler behavior"),
            "statistics": {"warmups": args.warmups, "runs_per_implementation": args.runs,
                           "seed": args.seed, "bootstrap_iterations": args.bootstrap_iterations,
                           "bootstrap_confidence": 0.95, "percentile_method": "nearest_rank"},
            "fairness": "same workload, input, expected output and target host; compiler flags are recorded",
            "limitations": "wait4 accounts for the direct child, not an untracked process tree; package energy includes system noise; allocation counters cover only the Heaven compiler CLI allocator during compile_qbe; standalone QBE runtime allocations remain uninstrumented; semantic copied bytes remain unavailable",
        },
        "workloads": [],
    }
    missing_tool = False
    hard_failure = False
    for workload in manifest["workloads"]:
        work_unit_name, work_units_per_invocation = validate_workload(workload)
        result = {"id": workload["id"], "unit": workload.get("unit"),
                  "comparison_profile": workload["comparison_profile"],
                  "algorithm_profile_id": workload.get("algorithm_profile_id"),
                  "work_unit_name": work_unit_name,
                  "work_units_per_invocation": work_units_per_invocation,
                  "description": workload.get("description"), "expected_stdout": workload["expected_stdout"],
                  "profile": workload.get("profile", "unspecified"),
                  "comparison_class": workload.get("comparison_class", "unspecified"),
                  "comparability_notes": workload.get("comparability_notes"),
                  "implementations": []}
        implementation_order = list(workload["implementations"])
        rng.shuffle(implementation_order)
        result["randomized_implementation_order"] = [impl["language"] for impl in implementation_order]
        temp_dirs = []
        for order_index, impl in enumerate(implementation_order):
            language = impl["language"]
            algorithmic_strategy = impl["algorithmic_strategy"]
            metadata = implementation_metadata(workload, impl)
            if args.language and language.lower() not in {x.lower() for x in args.language}:
                continue
            source = resolve_fixture_path(impl["source"])
            if not source.is_file():
                result["implementations"].append({"language": language, **metadata, "status": "missing_source"})
                hard_failure = True
                continue
            source_bytes = source.read_bytes()
            source_hash = hashlib.sha256(source_bytes).hexdigest()
            actual_blob = git_blob_sha1(source_bytes)
            expected_blob = impl["source_git_blob_sha1"]
            if actual_blob != expected_blob:
                result["implementations"].append({
                    "language": language, **metadata, "algorithmic_strategy": algorithmic_strategy, "status": "fixture_contract_mismatch",
                    "source_git_blob_sha1_expected": expected_blob,
                    "source_git_blob_sha1_actual": actual_blob,
                    "source_sha256": source_hash,
                })
                hard_failure = True
                continue
            temp_dir = tempfile.TemporaryDirectory(prefix="heaven-green-fast-")
            temp_dirs.append(temp_dir)
            temp = temp_dir.name
            binary = str(Path(temp) / ("program.exe" if os.name == "nt" else "program"))
            classes = Path(temp) / "classes"
            classes.mkdir()
            values = {"root": str(ROOT), "source": str(source), "binary": binary,
                      "classes": str(classes)}
            build_started = time.perf_counter()
            try:
                build = subprocess.run(expand(impl["compile"], values), cwd=ROOT,
                                        env=build_environment(impl, args.mir_const_fold),
                                        capture_output=True, text=True, timeout=args.timeout)
                build_time = time.perf_counter() - build_started
            except FileNotFoundError as exc:
                row = {"language": language, **metadata, "algorithmic_strategy": algorithmic_strategy, "status": "unavailable",
                       "error": str(exc), "source_sha256": source_hash}
                result["implementations"].append(row)
                missing_tool = True
                continue
            except subprocess.TimeoutExpired:
                row = {"language": language, **metadata, "algorithmic_strategy": algorithmic_strategy, "status": "build_timeout",
                       "build_seconds": time.perf_counter() - build_started,
                       "source_sha256": source_hash}
                result["implementations"].append(row)
                hard_failure = True
                continue
            row = {
                "language": language, **metadata, "implementation_order_index": order_index,
                "algorithmic_strategy": algorithmic_strategy, "compiler": impl.get("compiler"),
                "compile_kind": impl.get("compile_kind", "compile"),
                "mir_constant_folding": (args.mir_const_fold if language == "Heaven" else None),
                "runtime_version": command_version(impl["runtime"]) if impl.get("runtime") else None,
                "runtime_engine_version": command_output(impl["engine_version_command"]) if impl.get("engine_version_command") else None,
                "compile_command": expand(impl["compile"], values),
                "run_command": expand(impl["run"], values),
                "source_sha256": source_hash, "source_git_blob_sha1": actual_blob, "build_seconds": build_time,
                "build_returncode": build.returncode,
                "build_stderr": build.stderr[-4000:],
                "compiler_version": command_version(impl.get("version_command", impl["compile"][0])),
                "status": "build_failed" if build.returncode else "built",
                "runs": [],
            }
            if build.returncode:
                hard_failure = True
                result["implementations"].append(row)
                continue
            result["implementations"].append(row)
        # Build every implementation before measuring any of them. Then sample in
        # balanced cyclic rounds so thermal/frequency drift is not confounded with
        # one language being measured only at the beginning or end.
        built_rows = [row for row in result["implementations"] if row.get("status") == "built"]
        sampling_base_order = list(built_rows)
        result["sample_order_strategy"] = "balanced_cyclic_round_robin"
        result["sample_round_orders"] = []
        result["warmup_round_orders"] = []
        for warmup_index in range(args.warmups):
            order = counterbalanced_round_order(sampling_base_order, warmup_index)
            result["warmup_round_orders"].append([row["language"] for row in order])
            for position, row in enumerate(order):
                if row.get("status") != "built":
                    continue
                warmup = run_measured(row["run_command"], args.timeout)
                warmup["index"] = warmup_index
                warmup["round_order_index"] = position
                warmup["output_matches"] = (warmup["status"] == "success" and
                    observed_output(warmup) == normalize_output(workload["expected_stdout"]))
                row.setdefault("warmups", []).append(warmup)
                if not warmup["output_matches"]:
                    row["status"] = "wrong_output_or_runtime_failure"
                    hard_failure = True
        active_rows = [row for row in built_rows if row.get("status") == "built"]
        for round_index in range(args.runs):
            order = counterbalanced_round_order(sampling_base_order, round_index)
            result["sample_round_orders"].append([row["language"] for row in order])
            for position, row in enumerate(order):
                if row not in active_rows:
                    continue
                sample = run_measured(row["run_command"], args.timeout)
                sample["index"] = round_index
                sample["round_order_index"] = position
                actual = observed_output(sample)
                sample["output_matches"] = sample["status"] == "success" and actual == normalize_output(workload["expected_stdout"])
                if not sample["output_matches"]:
                    row["status"] = "invalid_result"
                    hard_failure = True
                row.setdefault("runs", []).append(sample)
        for row in built_rows:
            if row.get("status") not in ("built", "invalid_result"):
                continue
            allocation_diagnostic = None
            if args.allocation_diagnostics and row.get("language") == "Heaven":
                diagnostic_command = allocation_diagnostic_command(row)
                if diagnostic_command is None:
                    allocation_diagnostic = {
                        "status": "unsupported",
                        "reason": "no Heaven compiler CLI command is available for this implementation",
                    }
                else:
                    # HEAVEN_ALLOC_STATS wraps the CLI allocator in src/main.zig.
                    # Run the compiler command, not the standalone QBE executable:
                    # the latter does not contain the CLI's CountingAllocator.
                    diagnostic = run_measured(
                        diagnostic_command, args.timeout,
                        extra_env={"HEAVEN_ALLOC_STATS": "1"},
                    )
                    if diagnostic.get("status") != "success":
                        allocation_diagnostic = {
                            "status": "failed",
                            "reason": "compiler diagnostic invocation failed",
                            "process_status": diagnostic.get("status"),
                        }
                    else:
                        allocation_diagnostic = parse_allocation_stats(diagnostic.get("stderr"))
                    allocation_diagnostic["phase"] = "compile"
                    allocation_diagnostic["execution_target"] = "heaven_cli_compile_qbe"
                    allocation_diagnostic["timing_included"] = False
                    allocation_diagnostic["process_wall_seconds"] = diagnostic.get("wall_seconds")
                    if allocation_diagnostic.get("status") == "success":
                        verification = run_measured(row["run_command"], args.timeout)
                        allocation_diagnostic["post_compile_output_matches"] = (
                            verification.get("status") == "success" and
                            observed_output(verification) == normalize_output(workload["expected_stdout"])
                        )
                        if not allocation_diagnostic["post_compile_output_matches"]:
                            allocation_diagnostic["status"] = "failed"
                            allocation_diagnostic["reason"] = "compiler diagnostic rebuild failed output verification"
                    if allocation_diagnostic.get("status") != "success":
                        hard_failure = True
                row["allocation_diagnostics"] = allocation_diagnostic
            walls = [x.get("wall_seconds") for x in row.get("runs", []) if x.get("output_matches")]
            cpus = [x.get("cpu_seconds") for x in row.get("runs", []) if x.get("output_matches")]
            rss = [x.get("rss_peak_kib") for x in row.get("runs", []) if x.get("output_matches")]
            energy = [x.get("energy_package_uj") for x in row.get("runs", []) if x.get("output_matches")]
            row.update({
                "wall_median_seconds": median(walls),
                "invocations_per_second": (1.0 / median(walls)) if median(walls) else None,
                "throughput_units_per_second": semantic_throughput(work_units_per_invocation, median(walls)),
                "work_units_per_invocation": work_units_per_invocation,
                "work_unit_name": work_unit_name,
                "invocations_requested": args.runs,
                "invocations_effective": len(walls),
                "wall_min_seconds": min(walls) if walls else None,
                "wall_max_seconds": max(walls) if walls else None,
                "wall_mad_seconds": median_absolute_deviation(walls),
                "wall_p90_seconds": percentile(walls, 0.90),
                "wall_p95_seconds": percentile(walls, 0.95),
                "wall_p99_seconds": percentile(walls, 0.99),
                "wall_median_bootstrap_ci95_seconds": bootstrap_median_ci(
                    walls, args.bootstrap_iterations, 0.95, args.seed + row["implementation_order_index"]),
                "cpu_median_seconds": median(cpus), "rss_median_kib": median(rss),
                "energy_median_uj": median(energy),
                "cpu_available": any(v is not None for v in cpus),
                "rss_available": any(v is not None for v in rss),
                "energy_available": any(v is not None for v in energy),
                "status": row["status"] if row["status"] != "built" else "success",
                "allocation_count": (allocation_diagnostic or {}).get("allocation_count"),
                "allocated_bytes": (allocation_diagnostic or {}).get("allocated_bytes"),
                "allocation_live_bytes": (allocation_diagnostic or {}).get("live_bytes"),
                "allocation_peak_live_bytes": (allocation_diagnostic or {}).get("peak_live_bytes"),
                "allocation_failures": (allocation_diagnostic or {}).get("allocation_failures"),
                "copied_bytes": None,
                "allocation_count_reason": None if (allocation_diagnostic or {}).get("status") == "success" else (
                    UNAVAILABLE_METRIC_REASONS["allocation_count_reason"] if allocation_diagnostic is None else
                    f"diagnostic_{allocation_diagnostic.get('status')}: {allocation_diagnostic.get('reason', 'unknown')}"
                ),
                "allocated_bytes_reason": None if (allocation_diagnostic or {}).get("status") == "success" else (
                    UNAVAILABLE_METRIC_REASONS["allocated_bytes_reason"] if allocation_diagnostic is None else
                    f"diagnostic_{allocation_diagnostic.get('status')}: {allocation_diagnostic.get('reason', 'unknown')}"
                ),
                "copied_bytes_reason": UNAVAILABLE_METRIC_REASONS["copied_bytes_reason"],
            })
        for temp_dir in temp_dirs:
            temp_dir.cleanup()
        rows = result["implementations"]
        shared_axes = pareto_axes(rows)
        for row in rows:
            row["pareto_axes"] = shared_axes
            row["pareto_dominated"] = is_dominated(row, rows)
        result["paired_comparisons"] = []
        if workload["comparison_profile"] == "algorithmically_controlled":
            comparable_rows = [row for row in rows if row.get("status") in ("success", "invalid_result")]
            for left_index, left_row in enumerate(comparable_rows):
                for right_row in comparable_rows[left_index + 1:]:
                    comparison = paired_wall_comparison(
                        left_row.get("runs", []), right_row.get("runs", []),
                        args.bootstrap_iterations,
                        args.seed + left_row["implementation_order_index"] * 1009 +
                        right_row["implementation_order_index"],
                    )
                    result["paired_comparisons"].append({
                        "left_language": left_row["language"],
                        "right_language": right_row["language"],
                        **comparison,
                    })
        report["workloads"].append(result)

    status_after = git_status_snapshot()
    dirty_after = dirty_from_status(status_after)
    dirty_values = (dirty_before, dirty_after)
    aggregate_dirty = None if any(value is None for value in dirty_values) else any(dirty_values)
    report["environment"].update({
        "dirty": aggregate_dirty,
        "dirty_after": dirty_after,
        "git_status_after": status_after,
    })
    if args.require_clean_tree and aggregate_dirty is not False:
        hard_failure = True

    output = args.output or (ROOT / "bench" / "results" /
        f"green-fast-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}.json")
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    csv_output = output.with_suffix(".csv")
    columns = [
        "workload", "profile", "comparison_class", "comparison_profile", "algorithm_profile_id", "language", "algorithmic_strategy", "compiler", "compile_kind", "compiler_version", "runtime_version", "runtime_engine", "runtime_engine_version", "numeric_representation", "memory_management", "access_semantics", "implementation_strategy", "status",
        "build_seconds", "wall_min_seconds", "wall_median_seconds", "wall_mad_seconds",
        "wall_p90_seconds", "wall_p95_seconds", "wall_p99_seconds", "wall_max_seconds",
        "invocations_per_second", "work_units_per_invocation", "work_unit_name",
        "invocations_requested", "invocations_effective", "throughput_units_per_second",
        "cpu_median_seconds", "rss_median_kib", "energy_median_uj",
        "cpu_available", "rss_available", "energy_available",
        "allocation_count", "allocated_bytes", "allocation_live_bytes", "allocation_peak_live_bytes", "allocation_failures",
        "allocation_count_reason", "allocated_bytes_reason", "copied_bytes_reason",
        "pareto_axes", "pareto_dominated",
        "source_sha256", "source_git_blob_sha1", "platform", "accounting_scope",
        "cpu_accounting_sources", "rss_accounting_sources",
        "wall_samples_seconds", "cpu_samples_seconds", "rss_samples_kib",
        "wall_median_ci95_lower_seconds", "wall_median_ci95_upper_seconds",
    ]
    with csv_output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        for workload in report["workloads"]:
            for row in workload["implementations"]:
                samples = row.get("runs", [])
                sources = lambda key: sorted({
                    sample.get(key) for sample in samples if sample.get(key) is not None
                })
                writer.writerow({
                    "workload": workload["id"],
                    "profile": workload.get("profile"),
                    "comparison_class": workload.get("comparison_class"),
                    "comparison_profile": workload.get("comparison_profile"),
                    "algorithm_profile_id": workload.get("algorithm_profile_id"),
                    **{key: row.get(key) for key in columns if key not in ("workload", "profile", "comparison_class", "comparison_profile", "algorithm_profile_id")},
                    "platform": report["environment"].get("os"),
                    "accounting_scope": "direct_child_process" if samples else None,
                    "cpu_accounting_sources": ",".join(sources("cpu_source")),
                    "rss_accounting_sources": ",".join(sources("rss_source")),
                    "wall_samples_seconds": json.dumps([sample.get("wall_seconds") for sample in samples]),
                    "wall_median_ci95_lower_seconds": (row.get("wall_median_bootstrap_ci95_seconds") or {}).get("lower"),
                    "wall_median_ci95_upper_seconds": (row.get("wall_median_bootstrap_ci95_seconds") or {}).get("upper"),
                    "cpu_samples_seconds": json.dumps([sample.get("cpu_seconds") for sample in samples]),
                    "rss_samples_kib": json.dumps([sample.get("rss_peak_kib") for sample in samples]),
                })
    print(f"Rapport JSON : {output.relative_to(ROOT) if output.is_relative_to(ROOT) else output}")
    print(f"Table CSV    : {csv_output.relative_to(ROOT) if csv_output.is_relative_to(ROOT) else csv_output}")
    for workload in report["workloads"]:
        print(f"\n{workload['id']} — {workload.get('unit')}")
        print("Langage | build s | exécution médiane ms | invocations/s | "
              f"{workload['work_unit_name']}/s | CPU ms | RSS KiB | énergie µJ | statut")
        for row in workload["implementations"]:
            def fmt(key, scale=1):
                value = row.get(key)
                return "n/d" if value is None else f"{value * scale:.3f}"
            print(f"{row['language']} | {fmt('build_seconds')} | {fmt('wall_median_seconds',1000)} | "
                  f"{fmt('invocations_per_second')} | {fmt('throughput_units_per_second')} | "
                  f"{fmt('cpu_median_seconds',1000)} | {fmt('rss_median_kib')} | "
                  f"{fmt('energy_median_uj')} | {row['status']}")
    return 1 if hard_failure or (args.require_all and missing_tool) else 0


if __name__ == "__main__":
    sys.exit(main())
