#!/usr/bin/env python3
"""Normalize GREEN & FAST runner output for the Heaven Web read-only API."""

from __future__ import annotations

import hashlib
import json
from typing import Any


def _metric(value: Any, unit: str, scope: str, source: str, method: str) -> dict[str, Any]:
    measured = isinstance(value, (int, float)) and not isinstance(value, bool)
    return {
        "value": value if measured else None,
        "unit": unit,
        "scope": scope,
        "source": source if measured else None,
        "method": method,
        "precision": "runner-reported",
        "status": "measured" if measured else "unavailable",
    }


def normalize_report(report: dict[str, Any]) -> dict[str, Any]:
    """Return a versioned, JSON-safe envelope without imputing missing metrics."""
    if not isinstance(report, dict) or report.get("schema_version") != 1:
        raise ValueError("expected GREEN & FAST report schema_version=1")
    workloads = report.get("workloads")
    if not isinstance(workloads, list):
        raise ValueError("expected workloads[]")

    environment = report.get("environment")
    if not isinstance(environment, dict):
        raise ValueError("expected environment metadata")
    commit = environment.get("commit")
    created = report.get("created_utc")
    identity = json.dumps(report, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    run_id = hashlib.sha256(identity.encode("utf-8")).hexdigest()

    records = []
    for workload in workloads:
        if not isinstance(workload, dict) or not isinstance(workload.get("implementations"), list):
            raise ValueError("each workload must contain implementations[]")
        for impl in workload["implementations"]:
            if not isinstance(impl, dict):
                raise ValueError("implementation entries must be objects")
            records.append({
                "workload_id": workload.get("id"),
                "language": impl.get("language"),
                "compiler": impl.get("compiler"),
                "status": impl.get("status", "unknown"),
                "source_sha256": impl.get("source_sha256"),
                "metrics": {
                    "wall_median": _metric(impl.get("wall_median_seconds"), "s", "process", "monotonic_clock", "median"),
                    "wall_p95": _metric(impl.get("wall_p95_seconds"), "s", "process", "monotonic_clock", "nearest_rank_p95"),
                    "throughput": _metric(impl.get("throughput_units_per_second"), "workload/s", "process", "derived_from_wall_median", "reciprocal_median"),
                    "cpu_median": _metric(impl.get("cpu_median_seconds"), "s", "process", "procfs_or_platform", "median"),
                    "rss_median": _metric(impl.get("rss_median_kib"), "KiB", "process", "procfs", "median"),
                    "energy_median": _metric(impl.get("energy_median_uj"), "uJ", "package", "powercap_rapl", "median"),
                    "allocation_count": _metric(impl.get("allocation_count"), "allocations", "process", "allocator", "count"),
                    "allocated_bytes": _metric(impl.get("allocated_bytes"), "bytes", "process", "allocator", "sum"),
                },
                "samples": impl.get("runs", []),
            })

    return {
        "schema_version": 1,
        "run_id": run_id,
        "created_utc": created,
        "repository": report.get("repository"),
        "commit": commit,
        "environment": environment,
        "method": report.get("method"),
        "suite": report.get("suite"),
        "records": records,
    }


def normalize_json(source: str) -> str:
    """Parse and normalize a runner JSON document into canonical JSON text."""
    try:
        report = json.loads(source)
    except json.JSONDecodeError as exc:
        raise ValueError(f"invalid benchmark JSON: {exc}") from exc
    return json.dumps(normalize_report(report), indent=2, ensure_ascii=False) + "\n"
