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
    "actions/checkout": "3d3c42e5aac5ba805825da76410c181273ba90b1",
    "actions/cache": "55cc8345863c7cc4c66a329aec7e433d2d1c52a9",
    "actions/upload-pages-artifact": "184611a949513b20f61dfa428290541c8711cfdf",
    "actions/deploy-pages": "368f82528645a54fb793d4d04e342629a3f51346",
    "mlugg/setup-zig": "d1434d08867e3ee9daa34448df10607b98908d29",
    "actions/upload-artifact": "cf430e030ddbb5b0abf93d22962f4752f3646cd9",
}

def permission_policy_errors(path, source):
    errors = []
    for job_name, entries in permission_blocks(source):
        for scope, value in entries:
            if value in ("write", "write-all"):
                allowed = (
                    Path(path).name == "deploy.yml"
                    and job_name == "deploy"
                    and scope in ("pages", "id-token")
                )
                if not allowed:
                    errors.append(f"unexpected write permission {scope}: {value}")
            elif value not in ("read", "none", "read-all"):
                errors.append(f"unsupported permission value {scope}: {value}")
        if any(scope == "<inline>" for scope, _ in entries):
            errors.append("inline permissions are forbidden; use an auditable block")
    return errors


def permission_blocks(source):
    """Yield every workflow/job permissions block without a YAML dependency."""
    lines = source.splitlines()
    jobs_start = next((i for i, line in enumerate(lines) if line == "jobs:"), len(lines))
    for index, line in enumerate(lines):
        match = re.match(r"^( *)permissions:\s*(.*?)\s*$", line)
        if not match:
            continue
        indent = len(match.group(1))
        inline = match.group(2)
        if inline:
            yield None, [("<inline>", inline)]
            continue
        entries = []
        end = index + 1
        while end < len(lines):
            candidate = lines[end]
            if candidate.strip() and len(candidate) - len(candidate.lstrip(" ")) <= indent:
                break
            entry = re.match(r"^ +([A-Za-z0-9_-]+):\s*([A-Za-z_-]+)\s*$", candidate)
            if entry:
                entries.append((entry.group(1), entry.group(2)))
            end += 1
        job_name = None
        if index > jobs_start:
            for prior in range(index - 1, jobs_start, -1):
                job = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", lines[prior])
                if job:
                    job_name = job.group(1)
                    break
        yield job_name, entries


all_text = ""
for path in workflow_paths:
    text = path.read_text(encoding="utf-8")
    all_text += text + "\n"
    if not re.search(r"(?m)^permissions:\s*\n(?:.*\n){0,8}\s+contents:\s*read\s*$", text):
        errors.append(f"{path}: explicit contents: read permission required")
    errors.extend(f"{path}: {error}" for error in permission_policy_errors(path, text))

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
wasmtime_sha = "d9ba28a44c5eef07c6ca9290264433087895a601aef48ba7ea37d92922fdca9b"
if "WASMTIME_VERSION: v52.0.1" not in ci:
    errors.append("CI: Wasmtime must be pinned to the reviewed v52.0.1 release")
if f"WASMTIME_SHA256: {wasmtime_sha}" not in ci:
    errors.append("CI: Wasmtime release archive must use its reviewed SHA256")
if "https://github.com/bytecodealliance/wasmtime/releases/download/" not in ci:
    errors.append("CI: Wasmtime must be downloaded from the versioned official release")
if "sha256sum --check -" not in ci or "WASMTIME_SHA256" not in ci:
    errors.append("CI: Wasmtime archive must be SHA256-verified before extraction")
if "curl -fsSL https://wasmtime.dev/install.sh | bash" in ci:
    errors.append("CI: mutable remote Wasmtime installer scripts are forbidden")
if 'wasmtime --version | grep -F ' not in ci:
    errors.append("CI: Wasmtime installation must verify the installed version")
if any(pattern not in ci for pattern in ("build.sh", "vendor/manifest.lock", "lib/**/*.hvn", "tests/**/*.hvn")):
    errors.append("CI: Zig cache key must include build script, vendor pins, libraries and tests")
zig_sha = "02aa270f183da276e5b5920b1dac44a63f1a49e55050ebde3aecc9eb82f93239"
if zig_sha not in ci or "sha256sum --check -" not in ci:
    errors.append("CI: Zig toolchain archive must be SHA256-verified")
deploy = Path(".github/workflows/deploy.yml").read_text(encoding="utf-8")
deploy_global = deploy.split("jobs:", 1)[0]
if "pages: write" in deploy_global or "id-token: write" in deploy_global:
    errors.append("Deploy: Pages write and OIDC permissions must not be granted workflow-wide")
if not re.search(r"(?ms)^  build:\n(?:(?!^  deploy:).)*?^    permissions:\n      contents: read\n", deploy):
    errors.append("Deploy: build job must have an explicit read-only contents permission")
if not re.search(r"(?ms)^  deploy:\n(?:(?!^  [A-Za-z0-9_-]+:).)*?^    needs: build\n", deploy):
    errors.append("Deploy: privileged deployment job must depend on the build job")
deploy_job = deploy.split("  deploy:", 1)[1] if "  deploy:" in deploy else ""
if "pages: write" not in deploy_job or "id-token: write" not in deploy_job:
    errors.append("Deploy: only the isolated deployment job may receive Pages and OIDC write permissions")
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
