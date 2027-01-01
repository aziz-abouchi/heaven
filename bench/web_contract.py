#!/usr/bin/env python3
"""Normalize GREEN & FAST runner output for the Heaven Web read-only API."""

from __future__ import annotations

import hashlib
import json
import math
from typing import Any


def _validate_finite_number(value: Any, field: str) -> None:
    if value is None:
        return
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ValueError(f"{field} must be a finite number or null")
    if isinstance(value, float) and not math.isfinite(value):
        raise ValueError(f"{field} must be finite")


def _validate_json_numbers(value: Any, path: str = "$") -> None:
    if isinstance(value, float) and not math.isfinite(value):
        raise ValueError(f"{path} must contain only finite numbers")
    if isinstance(value, dict):
        for key, nested in value.items():
            _validate_json_numbers(nested, f"{path}.{key}")
    elif isinstance(value, list):
        for index, nested in enumerate(value):
            _validate_json_numbers(nested, f"{path}[{index}]")


def _metric(
    value: Any,
    unit: str,
    scope: str | None,
    source: str | None,
    method: str,
    available: bool | None = None,
    unavailable_reason: str | None = None,
) -> dict[str, Any]:
    _validate_finite_number(value, "metric")
    if value is not None:
        status = "measured"
    elif unavailable_reason:
        # Distinguish an existing counter that this campaign did not collect
        # from a metric for which no semantic instrumentation exists.
        status = "not_collected" if unavailable_reason.startswith("not_collected:") else "not_instrumented"
    elif available is False:
        status = "unavailable"
    else:
        # A null aggregate without an explicit negative availability probe is
        # missing evidence, not proof that the underlying sensor is absent.
        status = "not_reported"
    return {
        "value": value,
        "unit": unit,
        "scope": scope,
        "source": source,
        "method": method,
        "precision": "runner-reported",
        "status": status,
        "reason": unavailable_reason,
    }


def _sample_sources(samples: list[dict[str, Any]], field: str) -> str | None:
    values = sorted({
        sample[field]
        for sample in samples
        if isinstance(sample.get(field), str) and sample[field]
    })
    return ", ".join(values) if values else None


def _scope_from_source(source: str | None) -> str | None:
    if not source:
        return None
    items = source.split(", ")
    if all("direct_child" in item for item in items):
        return "direct_child_process"
    return None


def _validate_samples(samples: Any) -> list[dict[str, Any]]:
    if not isinstance(samples, list):
        raise ValueError("implementation runs must be an array")
    numeric_fields = ("wall_seconds", "cpu_seconds", "rss_peak_kib", "energy_package_uj")
    validated: list[dict[str, Any]] = []
    for index, sample in enumerate(samples):
        if not isinstance(sample, dict):
            raise ValueError(f"run sample {index} must be an object")
        for field in numeric_fields:
            if field in sample:
                _validate_finite_number(sample[field], f"runs[{index}].{field}")
        status = sample.get("status")
        if status is not None and not isinstance(status, str):
            raise ValueError(f"runs[{index}].status must be a string")
        validated.append(sample)
    return validated


def _pick(mapping: dict[str, Any], keys: tuple[str, ...]) -> dict[str, Any]:
    return {key: mapping[key] for key in keys if key in mapping}


def normalize_report(report: dict[str, Any]) -> dict[str, Any]:
    """Return a versioned, JSON-safe envelope without imputing missing metrics."""
    if not isinstance(report, dict) or type(report.get("schema_version")) is not int or report["schema_version"] != 1:
        raise ValueError("expected GREEN & FAST report schema_version=1")
    workloads = report.get("workloads")
    if not isinstance(workloads, list):
        raise ValueError("expected workloads[]")
    environment = report.get("environment")
    if not isinstance(environment, dict):
        raise ValueError("expected environment metadata")

    commit = environment.get("commit")
    created = report.get("created_utc")
    _validate_json_numbers(report)
    try:
        identity = json.dumps(
            report, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False
        )
    except ValueError as exc:
        raise ValueError(f"benchmark report contains non-finite values: {exc}") from exc
    run_id = hashlib.sha256(identity.encode("utf-8")).hexdigest()

    records = []
    for workload in workloads:
        if not isinstance(workload, dict) or not isinstance(workload.get("implementations"), list):
            raise ValueError("each workload must contain implementations[]")
        for impl in workload["implementations"]:
            if not isinstance(impl, dict):
                raise ValueError("implementation entries must be objects")
            samples = _validate_samples(impl.get("runs", []))
            for field in (
                "wall_median_seconds", "wall_p95_seconds", "throughput_units_per_second",
                "cpu_median_seconds", "rss_median_kib", "energy_median_uj",
                "allocation_count", "allocated_bytes",
            ):
                if field in impl:
                    _validate_finite_number(impl[field], field)

            cpu_source = impl.get("cpu_source") or _sample_sources(samples, "cpu_source") or environment.get("cpu_source")
            rss_source = impl.get("rss_source") or _sample_sources(samples, "rss_source") or environment.get("rss_source")
            energy_source = impl.get("energy_source") or _sample_sources(samples, "energy_source") or environment.get("energy_source")
            availability = _pick(impl, ("cpu_available", "rss_available", "energy_available"))
            records.append({
                "workload_id": workload.get("id"),
                "language": impl.get("language"),
                "compiler": impl.get("compiler"),
                "status": impl.get("status", "unknown"),
                "source_sha256": impl.get("source_sha256"),
                "toolchain": _pick(impl, ("compiler_version", "compiler", "runtime_version")),
                "build": _pick(impl, ("build_seconds", "build_returncode", "build_stderr", "compile_command", "run_command")),
                "warmup": _pick(impl, ("warmup_status", "warmup_stdout", "warmup")),
                "availability": availability,
                "pareto": _pick(impl, ("pareto_axes", "pareto_dominated")),
                "copied_bytes": impl.get("copied_bytes"),
                "metrics": {
                    "wall_median": _metric(impl.get("wall_median_seconds"), "s", "process", "monotonic_clock", "median"),
                    "wall_p95": _metric(impl.get("wall_p95_seconds"), "s", "process", "monotonic_clock", "nearest_rank_p95"),
                    "throughput": _metric(impl.get("throughput_units_per_second"), "workload/s", "process", "derived_from_wall_median", "reciprocal_median"),
                    "cpu_median": _metric(impl.get("cpu_median_seconds"), "s", impl.get("cpu_scope") or _scope_from_source(cpu_source), cpu_source, "median", impl.get("cpu_available")),
                    "rss_median": _metric(impl.get("rss_median_kib"), "KiB", impl.get("rss_scope") or _scope_from_source(rss_source), rss_source, "median", impl.get("rss_available")),
                    "energy_median": _metric(impl.get("energy_median_uj"), "uJ", impl.get("energy_scope") or "package", energy_source, "median", impl.get("energy_available")),
                    "allocation_count": _metric(impl.get("allocation_count"), "allocations", impl.get("allocation_scope"), impl.get("allocation_source"), "count", unavailable_reason=impl.get("allocation_count_reason")),
                    "allocated_bytes": _metric(impl.get("allocated_bytes"), "bytes", impl.get("allocation_scope"), impl.get("allocation_source"), "sum", unavailable_reason=impl.get("allocated_bytes_reason")),
                    "copied_bytes": _metric(impl.get("copied_bytes"), "bytes", impl.get("copy_scope"), impl.get("copy_source"), "sum", unavailable_reason=impl.get("copied_bytes_reason")),
                },
                "samples": samples,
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


def _reject_json_constant(value: str) -> None:
    raise ValueError(f"non-finite JSON number is not permitted: {value}")


def normalize_json(source: str) -> str:
    """Parse and normalize a runner JSON document into canonical JSON text."""
    try:
        report = json.loads(source, parse_constant=_reject_json_constant)
    except (json.JSONDecodeError, ValueError) as exc:
        raise ValueError(f"invalid benchmark JSON: {exc}") from exc
    return json.dumps(
        normalize_report(report), indent=2, ensure_ascii=False, allow_nan=False
    ) + "\n"
