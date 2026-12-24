#!/usr/bin/env python3
"""Fail-closed guardrails for the repository's GitHub Actions workflow."""
from pathlib import Path
import re
import sys

text = Path(".github/workflows/ci.yml").read_text(encoding="utf-8")
errors: list[str] = []

if not re.search(r"(?m)^permissions:\s*\n\s+contents:\s*read\s*$", text):
    errors.append("workflow must grant only explicit contents: read by default")
if re.search(r"(?m)^\s+(?:contents|actions|checks|deployments|packages|pull-requests):\s*write\s*$", text):
    errors.append("workflow grants a write permission")
if "pull_request_target:" in text:
    errors.append("pull_request_target is forbidden for workflows that execute PR code")

expected_actions = {
    "actions/checkout": "08c6903cd8c0fde910a37f88322edcfb5dd907a8",
    "actions/cache": "668228422ae6a00e4ad889ee87cd7109ec5666a7",
}
for action, expected_sha in expected_actions.items():
    if f"{action}@{expected_sha}" not in text:
        errors.append(f"{action} must be pinned to its reviewed immutable commit")
for line in text.splitlines():
    if "uses:" in line:
        reference = line.split("uses:", 1)[1].strip().split()[0]
        if "@" not in reference or not re.fullmatch(r"[0-9a-f]{40}", reference.rsplit("@", 1)[1]):
            errors.append(f"mutable or malformed action reference: {reference}")

if "WASMTIME_VERSION: v52.0.1" not in text:
    errors.append("Wasmtime must be pinned to the reviewed v52.0.1 release")
if 'bash -s -- --version "$WASMTIME_VERSION"' not in text:
    errors.append("Wasmtime installer must receive the pinned version")
if 'wasmtime" --version | grep -F ' not in text:
    errors.append("Wasmtime installation must verify the installed version")
if not re.search(r"(?m)^concurrency:\s*\n(?:.*\n){0,3}\s+cancel-in-progress:\s*true\s*$", text):
    errors.append("workflow must cancel superseded runs")

job_section = text.split("jobs:", 1)[1] if "jobs:" in text else ""
jobs = re.findall(r"(?ms)^  ([A-Za-z0-9_-]+):\n(.*?)(?=^  [A-Za-z0-9_-]+:\n|\Z)", job_section)
if not jobs:
    errors.append("no jobs found")
for name, body in jobs:
    if not re.search(r"(?m)^    timeout-minutes:\s*[1-9][0-9]*\s*$", body):
        errors.append(f"job {name} has no bounded timeout")

if errors:
    for error in errors:
        print(f"SECURITY POLICY FAIL: {error}", file=sys.stderr)
    raise SystemExit(1)
print("CI security policy OK")
