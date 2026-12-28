#!/usr/bin/env python3
"""
docgen.py — met à jour les valeurs factuelles dans la documentation.

Usage :
    python3 scripts/docgen.py            # met à jour
    python3 scripts/docgen.py --check    # vérifie, exit 1 si divergence

Marqueurs dans les .md :
    <!-- DOCGEN:key -->valeur<!-- /DOCGEN -->
"""
import argparse
import os
import re
import subprocess
import sys
from datetime import date
from pathlib import Path

DOCS = [Path("README.md")]
EXIT_CODES = {}


def command_timeout():
    raw = os.environ.get("HEAVEN_DOCGEN_COMMAND_TIMEOUT", "900")
    try:
        value = int(raw)
    except ValueError as exc:
        raise ValueError("HEAVEN_DOCGEN_COMMAND_TIMEOUT must be a positive integer") from exc
    if value <= 0:
        raise ValueError("HEAVEN_DOCGEN_COMMAND_TIMEOUT must be a positive integer")
    return value


def sh(*cmd):
    label = " ".join(cmd)
    try:
        result = subprocess.run(
            list(cmd), capture_output=True, text=True, timeout=command_timeout()
        )
    except subprocess.TimeoutExpired as exc:
        EXIT_CODES[label] = 124
        stdout = exc.stdout or ""
        stderr = exc.stderr or ""
        if isinstance(stdout, bytes):
            stdout = stdout.decode("utf-8", errors="replace")
        if isinstance(stderr, bytes):
            stderr = stderr.decode("utf-8", errors="replace")
        return stdout + stderr + f"\nDOCGEN ERROR: command timed out after {command_timeout()}s\n"
    except OSError as exc:
        EXIT_CODES[label] = 127
        return f"DOCGEN ERROR: could not execute command: {exc}\n"
    EXIT_CODES[label] = result.returncode
    return result.stdout + result.stderr


def parse_zig_test_summary(output):
    match = re.search(r"(\d+)/(\d+) tests passed", output)
    if not match:
        return None
    passed, total = map(int, match.groups())
    return (passed, total) if total > 0 and passed <= total else None


def parse_heaven_test_totals(output):
    matches = re.findall(r"Total: (\d+) / (\d+)", output)
    if not matches:
        return None
    totals = [(int(passed), int(total)) for passed, total in matches]
    if any(passed > total for passed, total in totals):
        return None
    passed_total = sum(passed for passed, _ in totals)
    test_total = sum(total for _, total in totals)
    return (passed_total, test_total) if test_total > 0 else None


def load_test_evidence(directory):
    directory = Path(directory)
    required = (
        ("zig-test", "zig-test.log"),
        ("test-regression", "test-regression.log"),
        ("test-files", "test-files.log"),
    )
    if not (directory / "complete").is_file():
        raise ValueError("test evidence is not marked complete")
    for marker, _ in required:
        if not (directory / f"{marker}.ok").is_file():
            raise ValueError(f"missing successful-command marker: {marker}.ok")

    commit_path = directory / "commit"
    if not commit_path.is_file():
        raise ValueError("test evidence has no commit identity")
    expected_commit = commit_path.read_text(encoding="utf-8").strip()
    try:
        current = subprocess.run(
            ["git", "rev-parse", "HEAD"], capture_output=True, text=True,
            check=True, timeout=3
        ).stdout.strip()
    except (OSError, subprocess.SubprocessError) as exc:
        raise ValueError(f"cannot verify current Git commit: {exc}") from exc
    if not expected_commit or expected_commit != current:
        raise ValueError("test evidence belongs to a different commit")

    outputs = {}
    for key, filename in required:
        path = directory / filename
        if not path.is_file():
            raise ValueError(f"missing test log: {filename}")
        outputs[key] = path.read_text(encoding="utf-8", errors="replace")
    return outputs


def extract_facts(test_results_dir=None):
    EXIT_CODES.clear()
    f = {}
    red = []

    if test_results_dir is None:
        # Standalone/local mode: execute the suites and inspect their output.
        zig_out = sh("zig", "build", "test", "--summary", "all")
        regression_out = sh("zig", "build", "-Dnetwork=false", "test-regression")
        files_out = sh("zig", "build", "-Dnetwork=false", "test-files")
    else:
        # CI mode: reuse logs from suites that already completed successfully.
        # The complete marker is written only after every command succeeds.
        try:
            evidence = load_test_evidence(test_results_dir)
        except (OSError, ValueError) as exc:
            red.append(f"test evidence invalid: {exc}")
            evidence = {}
        zig_out = evidence.get("zig-test", "")
        regression_out = evidence.get("test-regression", "")
        files_out = evidence.get("test-files", "")

    zig_totals = parse_zig_test_summary(zig_out)
    if zig_totals is None:
        red.append("zig build test : résumé absent ou invalide")
        f["tests_zig"] = f["tests_zig_total"] = "?"
    else:
        f["tests_zig"], f["tests_zig_total"] = map(str, zig_totals)

    regression_totals = parse_heaven_test_totals(regression_out)
    n_reg_leaks = regression_out.count("MEMORY LEAK DETECTED")
    if regression_totals is None:
        red.append("test-regression : résumé Total absent ou invalide")
        n_reg, n_reg_total = 0, 0
    else:
        n_reg, n_reg_total = regression_totals

    files_totals = parse_heaven_test_totals(files_out)
    n_files_leaks = files_out.count("MEMORY LEAK DETECTED")
    if files_totals is None:
        red.append("test-files : résumé Total absent ou invalide")
        n_files, n_files_total = 0, 0
    else:
        n_files, n_files_total = files_totals

    f["tests_heaven"] = str(n_reg + n_files)
    f["tests_heaven_regression"] = str(n_reg)
    f["tests_heaven_files"] = str(n_files)
    f["date"] = date.today().isoformat()
    f["test_regression"] = f"{n_reg}/{n_reg_total}" if n_reg_total else "?"
    f["test_files"] = f"{n_files}/{n_files_total}" if n_files_total else "?"
    f["test_files_count"] = str(len(list(Path("tests").glob("*.hvn"))))

    for cmd, rc in EXIT_CODES.items():
        if rc != 0:
            red.append(f"{cmd} -> exit {rc}")
    if n_reg_leaks:
        red.append(f"test-regression : {n_reg_leaks} fuite(s)")
    if n_files_leaks:
        red.append(f"test-files : {n_files_leaks} fuite(s)")
    f["_red"] = red
    return f


MARKER_RE = re.compile(
    r"<!-- DOCGEN:(\w+) -->.*?<!-- /DOCGEN -->", re.DOTALL
)


def apply_markers(text, facts):
    def repl(m):
        key = m.group(1)
        if key in facts:
            return f"<!-- DOCGEN:{key} -->{facts[key]}<!-- /DOCGEN -->"
        return m.group(0)

    return MARKER_RE.sub(repl, text)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true",
                    help="Ne pas écrire, échouer si divergence")
    ap.add_argument("--test-results-dir", type=Path,
                    help="Réutiliser les journaux des suites déjà validées")
    args = ap.parse_args()

    print("Extraction des faits...")
    facts = extract_facts(args.test_results_dir)
    for k, v in sorted(facts.items()):
        print(f"  {k} = {v}")

    red = facts.pop("_red", [])
    if red:
        print("\n✗ SUITE ROUGE — publication des chiffres refusee :", file=sys.stderr)
        for r in red:
            print(f"    {r}", file=sys.stderr)
        sys.exit(1)

    any_change = False
    for doc in DOCS:
        if not doc.exists():
            continue
        original = doc.read_text()
        updated = apply_markers(original, facts)
        if updated != original:
            any_change = True
            if args.check:
                print(f"✗ {doc} : valeurs périmées (run sans --check pour corriger)",
                      file=sys.stderr)
            else:
                doc.write_text(updated)
                print(f"✓ {doc} mis à jour")
        else:
            print(f"✓ {doc} : à jour")

    if args.check and any_change:
        sys.exit(1)
    print("OK")


if __name__ == "__main__":
    main()
