#!/usr/bin/env python3
"""Optional Linux perf-stat diagnostics for one command; not a benchmark score."""

import argparse
import csv
import io
import json
import math
import os
import platform
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

DEFAULT_EVENTS = (
    "task-clock", "cycles", "instructions", "branches", "branch-misses",
    "cache-references", "cache-misses", "context-switches",
    "cpu-migrations", "page-faults",
)


def parse_counter_output(raw):
    """Preserve perf CSV fields; do not coerce unsupported/scaled values."""
    rows = []
    for row in csv.reader(io.StringIO(raw)):
        if not row or all(not field.strip() for field in row):
            continue
        if row[0].lstrip().startswith("#"):
            continue
        rows.append({"fields": row})
    return rows


def build_perf_command(perf, events, output_path, command):
    return [
        perf, "stat", "-x,", "--no-big-num", "-e", ",".join(events),
        "-o", str(output_path), "--", *command,
    ]


def run_command(command, timeout):
    """Run in an isolated process group so timeout cannot orphan the target."""
    started = time.perf_counter()
    try:
        process = subprocess.Popen(
            command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, errors="replace", start_new_session=True,
        )
        try:
            stdout, stderr = process.communicate(timeout=timeout)
            status = "success" if process.returncode == 0 else "failed"
        except subprocess.TimeoutExpired:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            stdout, stderr = process.communicate()
            status = "timeout"
        return {
            "status": status, "returncode": process.returncode,
            "wall_seconds": time.perf_counter() - started,
            "stdout": stdout, "stderr": stderr,
        }
    except OSError as exc:
        return {
            "status": "unavailable", "returncode": None,
            "wall_seconds": time.perf_counter() - started,
            "stdout": "", "stderr": str(exc),
        }


def perf_access_unavailable(stderr):
    """Recognize host policy that prevents perf counters without hiding target failures."""
    message = (stderr or "").lower()
    markers = (
        "no supported events found",
        "access to performance monitoring and observability operations is limited",
        "perf_event_paranoid setting",
        "permission to enable",
        "operation not permitted",
    )
    return any(marker in message for marker in markers)


def cpu_model():
    if not sys.platform.startswith("linux"):
        return None
    try:
        for line in Path("/proc/cpuinfo").read_text(errors="replace").splitlines():
            if line.lower().startswith(("model name", "hardware")):
                return line.split(":", 1)[-1].strip()
    except OSError:
        pass
    return None


def validate_options(runs, warmups, timeout, events):
    """Reject invalid or unbounded diagnostic runs before starting a child."""
    if runs < 1 or runs > 1000 or warmups < 0 or warmups > 100:
        raise ValueError("--runs must be 1..1000 and --warmups 0..100")
    if not math.isfinite(timeout) or timeout <= 0:
        raise ValueError("--timeout must be finite and positive")
    if not events or any(
        not event or "," in event or any(ch.isspace() for ch in event)
        for event in events
    ):
        raise ValueError("event names must be non-empty and contain no commas or whitespace")
    if len(set(events)) != len(events):
        raise ValueError("event names must be unique")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--warmups", type=int, default=1)
    parser.add_argument("--timeout", type=float, default=60.0)
    parser.add_argument("--event", action="append", dest="events",
                        help="perf event (repeatable); defaults to a diagnostic set")
    parser.add_argument("--expect-stdout", help="Exact expected stdout, including line endings")
    parser.add_argument("--expected-exit", type=int, default=0)
    parser.add_argument("--output", type=Path, help="JSON report path; stdout if omitted")
    parser.add_argument("command", nargs=argparse.REMAINDER,
                        help="command to profile, after --")
    args = parser.parse_args(argv)
    if not sys.platform.startswith("linux"):
        parser.error("Linux perf diagnostics are only available on Linux")
    command = args.command
    if command and command[0] == "--":
        command = command[1:]
    if not command:
        parser.error("provide a command after --")
    events = tuple(args.events or DEFAULT_EVENTS)
    try:
        validate_options(args.runs, args.warmups, args.timeout, events)
    except ValueError as exc:
        parser.error(str(exc))

    perf = shutil.which("perf")
    report = {
        "schema_version": 1,
        "tool": "linux-perf-stat-diagnostics",
        "created_utc": datetime.now(timezone.utc).isoformat(),
        "status": "unavailable" if perf is None else "pending",
        "environment": {
            "os": platform.platform(), "machine": platform.machine(),
            "cpu_model": cpu_model(), "python": sys.version.split()[0],
            "perf_version": None,
        },
        "method": {
            "warmups": args.warmups, "runs": args.runs,
            "events_requested": list(events),
            "counter_output": "raw perf stat CSV fields retained; unsupported or multiplexed values are not normalized",
            "scope": "perf stat command scope; exact inheritance and event availability depend on Linux perf/kernel/permissions",
            "wall_time": "includes perf wrapper startup, target startup, execution and teardown",
            "limitations": [
                "diagnostic counters are not a cross-language score",
                "perf event access may be restricted by kernel policy",
                "unsupported events and multiplexing metadata remain in raw counter output",
                "perf stat does not replace wait4 resource accounting or package-energy measurement",
                "do not compare samples from different event sets, CPUs, kernels or perf versions",
            ],
        },
        "command": command,
        "warmup_samples": [],
        "samples": [],
    }
    if perf is None:
        report["error"] = "perf executable not found"
    else:
        version = run_command([perf, "--version"], 5)
        report["environment"]["perf_version"] = (
            version["stdout"].strip() or version["stderr"].strip() or None
        )
        report["status"] = "success"
        for index in range(args.warmups):
            warmup = run_command(command, args.timeout)
            report["warmup_samples"].append({
                "index": index + 1, "status": warmup["status"],
                "returncode": warmup["returncode"],
                "wall_seconds_unprofiled": warmup["wall_seconds"],
                "stdout": warmup["stdout"], "stderr": warmup["stderr"],
            })
            if warmup["status"] != "success" or warmup["returncode"] != args.expected_exit:
                report["status"] = "warmup_failed"
                report["error"] = f"warmup {index + 1} failed"
                break
            if args.expect_stdout is not None and warmup["stdout"] != args.expect_stdout:
                report["status"] = "warmup_output_mismatch"
                report["error"] = f"warmup {index + 1} stdout mismatch"
                break
        if report["status"] == "success":
            for index in range(args.runs):
                with tempfile.TemporaryDirectory(prefix="heaven-perf-stat-") as temp:
                    counter_path = Path(temp) / "perf.csv"
                    measured = run_command(
                        build_perf_command(perf, events, counter_path, command),
                        args.timeout,
                    )
                    raw = counter_path.read_text(errors="replace") if counter_path.exists() else ""
                sample_status = measured["status"]
                if sample_status == "success" and measured["returncode"] != args.expected_exit:
                    sample_status = "unexpected_exit"
                if sample_status == "success" and args.expect_stdout is not None and measured["stdout"] != args.expect_stdout:
                    sample_status = "output_mismatch"
                if sample_status == "failed" and perf_access_unavailable(measured["stderr"]):
                    sample_status = "unavailable"
                report["samples"].append({
                    "index": index + 1, "status": sample_status,
                    "returncode": measured["returncode"],
                    "wall_seconds_including_perf": measured["wall_seconds"],
                    "stdout": measured["stdout"], "stderr": measured["stderr"],
                    "perf_counter_rows": parse_counter_output(raw),
                    "perf_counter_raw": raw,
                })
                if sample_status == "unavailable":
                    report["status"] = "unavailable"
                    report["error"] = "perf counters unavailable under host kernel policy"
                    break
                if sample_status != "success":
                    report["status"] = "sample_failed"
    encoded = json.dumps(report, indent=2, sort_keys=True) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(encoded, encoding="utf-8")
    else:
        sys.stdout.write(encoded)
    return 0 if report["status"] in ("success", "unavailable") else 2


if __name__ == "__main__":
    raise SystemExit(main())
