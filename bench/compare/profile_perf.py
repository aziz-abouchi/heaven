#!/usr/bin/env python3
"""Optional Linux perf-stat diagnostics for one command; not a benchmark score."""

import argparse
import csv
import io
import json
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
    """Preserve perf's CSV fields; do not coerce unsupported/scaled values."""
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
    """Run in an isolated process group so a timeout cannot orphan the target."""
    started = time.perf_counter()
    try:
        process = subprocess.Popen(
            command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, errors="replace", start_new_session=True,
        )
        try:
            stdout, stderr = process.communicate(timeout=timeout)
            return {
                "status": "success" if process.returncode == 0 else "failed",
                "returncode": process.returncode,
                "wall_seconds": time.perf_counter() - started,
                "stdout": stdout, "stderr": stderr,
            }
        except subprocess.TimeoutExpired:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            stdout, stderr = process.communicate()
            return {
                "status": "timeout", "returncode": process.returncode,
                "wall_seconds": time.perf_counter() - started,
                "stdout": stdout, "stderr": stderr,
            }
    except OSError as exc:
        return {
            "status": "unavailable", "returncode": None,
            "wall_seconds": time.perf_counter() - started,
            "stdout": "", "stderr": str(exc),
        }
