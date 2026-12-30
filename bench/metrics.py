#!/usr/bin/env python3
"""Collecte comparative des benchmarks Heaven : interpréteur, QBE et WASM."""

import argparse
import csv
import hashlib
import json
import os
import platform
import re
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HEAVEN = ROOT / "zig-out" / "bin" / "heaven"
RESULTS = ROOT / "bench" / "results"
BACKENDS = ("interp", "qbe", "wasm")
DECIMAL = r"(?:\d+(?:\.\d*)?|\.\d+)"
SIGNED_DECIMAL = rf"-?{DECIMAL}"


def command_version(command):
    """Return a version only when the probe exits successfully."""
    try:
        p = subprocess.run(
            command, cwd=ROOT, capture_output=True, text=True, timeout=5
        )
        if p.returncode != 0:
            return None
        lines = (p.stdout or p.stderr).strip().splitlines()
        return lines[0] if lines else None
    except (OSError, subprocess.SubprocessError, IndexError):
        return None


def git_dirty_value(status):
    """Preserve unknown Git state instead of reporting it as a clean tree."""
    return None if status is None else bool(status)


def git_value(*args):
    try:
        p = subprocess.run(
            ["git", *args], cwd=ROOT, capture_output=True,
            text=True, timeout=5, check=True
        )
        return p.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None


def parse_stats(output, kind):
    match = re.search(
        rf"\({kind},\s*\d+\s+runs\)(.*?)(?=\n\[BENCH-|\Z)",
        output, re.S
    )
    if not match:
        return {}

    section = match.group(1)
    result = {}
    for key in ("min", "median", "mean", "max"):
        found = re.search(
            rf"^\s*{key}\s*:\s*({DECIMAL})\s*ms\s*$",
            section, re.M
        )
        if found:
            result[f"{key}_ms"] = float(found.group(1))
    return result


def parse_extra_stats(output, record):
    """Parse optional physical-resource fields without inventing measurements."""
    rss = re.search(r"rss pic\s*:\s*(\d+)\s*KB", output, re.I)
    if rss:
        record["rss_peak_kb"] = int(rss.group(1))

    energy = re.search(
        rf"energy total\s*:\s*({DECIMAL})\s*uJ\s*\(({DECIMAL})\s*uJ/run\)",
        output, re.I
    )
    if energy:
        record["energy_available"] = True
        record["energy_total_uj"] = float(energy.group(1))
        record["energy_per_run_uj"] = float(energy.group(2))
    elif re.search(r"energy\s*:\s*indisponible", output, re.I):
        record["energy_available"] = False

    temp_start = re.search(rf"temp debut\s*:\s*({SIGNED_DECIMAL})\s*C", output, re.I)
    temp_end = re.search(
        rf"temp fin\s*:\s*({SIGNED_DECIMAL})\s*C\s*\(delta\s*({SIGNED_DECIMAL})\s*C\)",
        output, re.I
    )
    if temp_start and temp_end:
        start = float(temp_start.group(1))
        end = float(temp_end.group(1))
        delta = float(temp_end.group(2))
        record["temperature_available"] = True
        record["temp_start_c"] = start
        record["temp_end_c"] = end
        record["temp_delta_c"] = delta
    elif re.search(r"temp\s*:\s*indisponible", output, re.I):
        record["temperature_available"] = False


def run_backend(backend, program, runs, loop, timeout):
    command = [
        str(HEAVEN), f"bench-{backend}", str(program),
        str(runs), "--loop", str(loop)
    ]
    record = {
        "backend": backend,
        "command": command,
        "compile_included": False,
        "status": "not_started",
        "returncode": None,
        "wall": {},
        "cpu": {},
        "energy_available": None,
        "temperature_available": None,
        "warnings": [],
        "output": "",
    }

    try:
        process = subprocess.run(
            command, cwd=ROOT, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, errors="replace",
            timeout=timeout
        )
        output = process.stdout or ""
        record["returncode"] = process.returncode
        record["status"] = "success" if process.returncode == 0 else "failed"
    except subprocess.TimeoutExpired as exc:
        raw = exc.stdout or ""
        output = raw.decode(errors="replace") if isinstance(raw, bytes) else raw
        record["status"] = "timeout"
    except OSError as exc:
        output = str(exc)
        record["status"] = "failed"

    record["output"] = output
    record["wall"] = parse_stats(output, "wall")
    record["cpu"] = parse_stats(output, "cpu")

    if "[MIR precompile]" in output:
        record["warnings"].append("MIR precompile warnings")
    if record["status"] == "success" and record["warnings"]:
        record["status"] = "success_with_warnings"

    parse_extra_stats(output, record)

    return record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("program", nargs="?", help="Fichier .hvn à mesurer")
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--loop", type=int, default=1)
    parser.add_argument("--timeout", type=int, default=30)
    args = parser.parse_args()

    if args.runs < 1 or args.loop < 1 or args.timeout < 1:
        parser.error("--runs, --loop et --timeout doivent être positifs")

    if not HEAVEN.is_file():
        parser.error(f"Binaire absent : {HEAVEN} (construire avec zig build)")

    temporary = None
    if args.program:
        program = Path(args.program).expanduser()
        if not program.is_absolute():
            program = ROOT / program
        program = program.resolve()
        program_label = str(program)
        if not program.is_file():
            parser.error(f"Programme introuvable : {program}")
    else:
        temporary = tempfile.NamedTemporaryFile(
            mode="w", suffix=".hvn", prefix="heaven-metrics-",
            encoding="utf-8", delete=False
        )
        temporary.write("1 + 2\n")
        temporary.close()
        program = Path(temporary.name)
        program_label = "<generated smoke: 1 + 2>"

    try:
        source_hash = hashlib.sha256(program.read_bytes()).hexdigest()
        timestamp = datetime.now(timezone.utc).isoformat()
        metadata = {
            "timestamp_utc": timestamp,
            "git_commit": git_value("rev-parse", "HEAD"),
            "git_dirty": git_dirty_value(git_value("status", "--porcelain")),
            "python": sys.version.split()[0],
            "zig": command_version(["zig", "version"]),
            "wasmtime": command_version(["wasmtime", "--version"]),
            "os": platform.platform(),
            "machine": platform.machine(),
            "processor": platform.processor(),
            "cpu_count": os.cpu_count(),
            "heaven_binary": str(HEAVEN),
            "program": program_label,
            "program_is_temporary": temporary is not None,
            "program_sha256": source_hash,
        }
        config = {
            "runs": args.runs,
            "loop": args.loop,
            "timeout_seconds": args.timeout,
            "backends": list(BACKENDS),
            "compilation_included": False,
            "note": (
                "QBE et WASM compilent avant les mesures d'exécution. "
                "L'interpréteur mesure l'évaluation directe."
            ),
        }

        records = []
        for backend in BACKENDS:
            print(f"\n===== {backend.upper()} =====", flush=True)
            record = run_backend(
                backend, program, args.runs, args.loop, args.timeout
            )
            records.append(record)
            print(
                f"Statut : {record['status']} "
                f"(code={record['returncode']})"
            )
            if record["wall"]:
                print(f"Wall : {record['wall']}")
            if record["cpu"]:
                print(f"CPU  : {record['cpu']}")
            for warning in record["warnings"]:
                print(f"AVERTISSEMENT : {warning}")
            required_wall = {
                "min_ms", "median_ms", "mean_ms", "max_ms"
            }
            missing_wall = required_wall - record["wall"].keys()
            if missing_wall and record["status"] in ("success", "success_with_warnings"):
                record["status"] = "invalid_metrics"
                print(
                    "ERREUR : statistiques murales absentes ou incomplètes : "
                    + ", ".join(sorted(missing_wall))
                )

        RESULTS.mkdir(parents=True, exist_ok=True)
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ")
        stem = f"metrics-{stamp}-{os.getpid()}"
        json_path = RESULTS / f"{stem}.json"
        csv_path = RESULTS / f"{stem}.csv"

        report = {
            "metadata": metadata,
            "config": config,
            "results": records,
        }
        json_path.write_text(
            json.dumps(report, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8"
        )

        columns = [
            "timestamp_utc", "git_commit", "program", "program_sha256",
            "runs", "loop", "timeout_seconds", "backend", "status",
            "returncode", "compile_included",
            "wall_min_ms", "wall_median_ms", "wall_mean_ms", "wall_max_ms",
            "cpu_min_ms", "cpu_median_ms", "cpu_mean_ms", "cpu_max_ms",
            "energy_available", "energy_total_uj", "energy_per_run_uj",
            "temperature_available", "temp_start_c", "temp_end_c", "temp_delta_c",
            "rss_peak_kb", "warnings", "output",
        ]
        with csv_path.open("w", newline="", encoding="utf-8") as handle:
            writer = csv.DictWriter(handle, fieldnames=columns)
            writer.writeheader()
            for record in records:
                row = {
                    "timestamp_utc": timestamp,
                    "git_commit": metadata["git_commit"],
                    "program": program_label,
                    "program_sha256": source_hash,
                    "runs": args.runs,
                    "loop": args.loop,
                    "timeout_seconds": args.timeout,
                    "backend": record["backend"],
                    "status": record["status"],
                    "returncode": record["returncode"],
                    "compile_included": record["compile_included"],
                    "rss_peak_kb": record.get("rss_peak_kb"),
                    "energy_available": record.get("energy_available"),
                    "energy_total_uj": record.get("energy_total_uj"),
                    "energy_per_run_uj": record.get("energy_per_run_uj"),
                    "temperature_available": record.get("temperature_available"),
                    "temp_start_c": record.get("temp_start_c"),
                    "temp_end_c": record.get("temp_end_c"),
                    "temp_delta_c": record.get("temp_delta_c"),
                    "warnings": "; ".join(record["warnings"]),
                    "output": record["output"],
                }
                for kind in ("wall", "cpu"):
                    for key, value in record[kind].items():
                        row[f"{kind}_{key}"] = value
                writer.writerow(row)

        print("\n===== FICHIERS PRODUITS =====")
        print(json_path.relative_to(ROOT))
        print(csv_path.relative_to(ROOT))

        failures = [
            r for r in records
            if r["status"] in ("failed", "timeout", "invalid_metrics")
        ]
        return 1 if failures else 0
    finally:
        if temporary is not None:
            Path(temporary.name).unlink(missing_ok=True)


if __name__ == "__main__":
    sys.exit(main())
