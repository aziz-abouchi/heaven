#!/usr/bin/env python3
"""Fail-closed guardrails for every active GitHub Actions workflow."""
from pathlib import Path
import re
import sys

workflow_paths = sorted(Path(".github/workflows").glob("*.yml"))
if not Path(".github/dependabot.yml").exists():
    errors = ["GitHub Actions dependency updates must be scheduled"]
else:
    errors = []
if not workflow_paths:
    errors.append("no active workflow YAML files found")

expected_actions = {
    "actions/checkout": "08c6903cd8c0fde910a37f88322edcfb5dd907a8",
    "actions/cache": "668228422ae6a00e4ad889ee87cd7109ec5666a7",
    "actions/upload-pages-artifact": "56afc609e74202658d3ffba0e8f6dda462b719fa",
    "actions/deploy-pages": "d6db90164ac5ed86f2b6aed7e0febac5b3c0c03e",
    "mlugg/setup-zig": "d1434d08867e3ee9daa34448df10607b98908d29",
    "actions/upload-artifact": "ea165f8d65b6e75b540449e92b4886f43607fa02",
}

all_text = ""
for path in workflow_paths:
    text = path.read_text(encoding="utf-8")
    all_text += text + "\n"
    if not re.search(r"(?m)^permissions:\s*\n(?:.*\n){0,8}\s+contents:\s*read\s*$", text):
        errors.append(f"{path}: explicit contents: read permission required")
    if "pull_request_target:" in text:
        errors.append(f"{path}: pull_request_target is forbidden")
    if "runs-on: ubuntu-latest" in text:
        errors.append(f"{path}: runner image must be pinned to an explicit Ubuntu release")
    if not re.search(r"(?m)^concurrency:\s*$", text):
        errors.append(f"{path}: concurrency policy required")

    for line in text.splitlines():
        if "uses:" in line:
            reference = line.split("uses:", 1)[1].strip().split()[0]
            if "@" not in reference or not re.fullmatch(r"[0-9a-f]{40}", reference.rsplit("@", 1)[1]):
                errors.append(f"{path}: mutable or malformed action reference: {reference}")

    job_section = text.split("jobs:", 1)[1] if "jobs:" in text else ""
    jobs = re.findall(r"(?ms)^  ([A-Za-z0-9_-]+):\n(.*?)(?=^  [A-Za-z0-9_-]+:\n|\Z)", job_section)
    if not jobs:
        errors.append(f"{path}: no jobs found")
    for name, body in jobs:
        if not re.search(r"(?m)^    timeout-minutes:\s*[1-9][0-9]*\s*$", body):
            errors.append(f"{path}: job {name} has no bounded timeout")

for action, expected_sha in expected_actions.items():
    if action in all_text and f"{action}@{expected_sha}" not in all_text:
        errors.append(f"{action} must use its reviewed immutable commit")

ci = Path(".github/workflows/ci.yml").read_text(encoding="utf-8")
if "WASMTIME_VERSION: v52.0.1" not in ci:
    errors.append("CI: Wasmtime must be pinned to the reviewed v52.0.1 release")
if 'bash -s -- --version "$WASMTIME_VERSION"' not in ci:
    errors.append("CI: Wasmtime installer must receive the pinned version")
if 'wasmtime" --version | grep -F ' not in ci:
    errors.append("CI: Wasmtime installation must verify the installed version")
if any(pattern not in ci for pattern in ("build.sh", "vendor/manifest.lock", "lib/**/*.hvn", "tests/**/*.hvn")):
    errors.append("CI: Zig cache key must include build script, vendor pins, libraries and tests")
zig_sha = "02aa270f183da276e5b5920b1dac44a63f1a49e55050ebde3aecc9eb82f93239"
if zig_sha not in ci or "sha256sum --check -" not in ci:
    errors.append("CI: Zig toolchain archive must be SHA256-verified")
deploy = Path(".github/workflows/deploy.yml").read_text(encoding="utf-8")
if zig_sha not in deploy or "sha256sum --check -" not in deploy:
    errors.append("Deploy: Zig toolchain archive must be SHA256-verified")
if "9ef07fd288ba58ff3b99d1c94e6d414d431c9a61fdb20348e5beb74b823d546b" not in deploy:
    errors.append("Deploy: mdBook archive must be SHA256-pinned")
build = Path("build.sh").read_text(encoding="utf-8")
if "QBE_SHA256=\"d587905d620dc5e1d2bfa7c2cc642b9b837aa89a3188c6e37b53d756cf66e320\"" not in build:
    errors.append("Build: QBE 1.3 archive must have a pinned SHA256")
if "actual_qbe_sha=$(hash256 \"$QBE_TARBALL_CACHE\")" not in build:
    errors.append("Build: cached QBE archive must be SHA256-verified")
manifest = Path("vendor/manifest.lock").read_text(encoding="utf-8")
if "d587905d620dc5e1d2bfa7c2cc642b9b837aa89a3188c6e37b53d756cf66e320" not in manifest or zig_sha not in manifest:
    errors.append("Vendor manifest: QBE and Zig integrity pins must match build configuration")

if errors:
    for error in errors:
        print(f"SECURITY POLICY FAIL: {error}", file=sys.stderr)
    raise SystemExit(1)
print(f"CI security policy OK ({len(workflow_paths)} workflows)")
