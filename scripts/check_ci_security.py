#!/usr/bin/env python3
"""Fail-closed guardrails for every active GitHub Actions workflow."""
from pathlib import Path
import re
import sys

from ci_permission_policy import action_reference_errors, permission_policy_errors

workflow_paths = sorted([*Path(".github/workflows").glob("*.yml"), *Path(".github/workflows").glob("*.yaml")])
if not Path(".github/dependabot.yml").exists():
    errors = ["GitHub Actions dependency updates must be scheduled"]
else:
    errors = []
if not workflow_paths:
    errors.append("no active workflow YAML files found")

# Every occurrence must use one of the explicitly reviewed immutable revisions.
# Multiple revisions are allowed only when the repository intentionally keeps
# different workflow generations; update this list as part of the review.
expected_actions = {
    "actions/checkout": {
        "3d3c42e5aac5ba805825da76410c181273ba90b1",  # v7.0.1
        "11bd71901bbe5b1630ceea73d27597364c9af683",  # v4
    },
    "actions/cache": {"55cc8345863c7cc4c66a329aec7e433d2d1c52a9"},  # v6.1.0
    "actions/upload-pages-artifact": {"184611a949513b20f61dfa428290541c8711cfdf"},  # v5.0.1
    "actions/deploy-pages": {"368f82528645a54fb793d4d04e342629a3f51346"},  # v5.0.1
    "mlugg/setup-zig": {"d1434d08867e3ee9daa34448df10607b98908d29"},  # v2
    "actions/upload-artifact": {
        "ea165f8d65b6e75b540449e92b4886f43607fa02",  # v4.6.2
        "cf430e030ddbb5b0abf93d22962f4752f3646cd9",  # v7.0.2
    },
    "actions/setup-java": {"d1374f8ac74474200d16ef8ecee22c7ae7a51880"},  # v6.3.0
    "actions/setup-node": {"8fccf151e3ba8038c300f83b40c8fd1e94f9c5ce"},  # v7.2.0
}

for path in workflow_paths:
    text = path.read_text(encoding="utf-8")
    errors.extend(action_reference_errors(path, text, expected_actions))
    if not re.search(r"(?m)^permissions:\s*\n(?:.*\n){0,8}\s+contents:\s*read\s*$", text):
        errors.append(f"{path}: explicit contents: read permission required")
    errors.extend(f"{path}: {error}" for error in permission_policy_errors(path, text))
    if "pull_request_target:" in text:
        errors.append(f"{path}: pull_request_target is forbidden")
    if "runs-on: ubuntu-latest" in text:
        errors.append(f"{path}: runner image must be pinned to an explicit Ubuntu release")
    if not re.search(r"(?m)^concurrency:\s*$", text):
        errors.append(f"{path}: concurrency policy required")

    job_section = text.split("jobs:", 1)[1] if "jobs:" in text else ""
    jobs = re.findall(r"(?ms)^  ([A-Za-z0-9_-]+):\n(.*?)(?=^  [A-Za-z0-9_-]+:\n|\Z)", job_section)
    if not jobs:
        errors.append(f"{path}: no jobs found")
    for name, body in jobs:
        if not re.search(r"(?m)^    timeout-minutes:\s*[1-9][0-9]*\s*$", body):
            errors.append(f"{path}: job {name} has no bounded timeout")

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
if not re.search(r"(?m)^\s*wasmtime --version \| grep -Fx?\s+", ci):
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
docs_toolchain = Path("scripts/install_docs_toolchain.sh").read_text(encoding="utf-8")
if 'MDBOOK_VERSION="0.5.0"' not in docs_toolchain:
    errors.append("Docs toolchain: mdBook must be pinned to the reviewed v0.5.0 protocol-compatible release")
if "4a00aa3fc44cee2721efb7b9b7b599877f28360967f8dfaa61ee2990f2736f77" not in docs_toolchain:
    errors.append("Docs toolchain: mdBook archive must use its reviewed SHA256")
if 'MERMAID_VERSION="0.17.1"' not in docs_toolchain:
    errors.append("Docs toolchain: mdBook Mermaid must be pinned to v0.17.1")
if "9afcfa5b8463afe606d48595a7ae338564302903e626ea5b6edb8007d29393a5" not in docs_toolchain:
    errors.append("Docs toolchain: Mermaid archive must use its reviewed SHA256")
if "sha256sum --check -" not in docs_toolchain or "mdbook-mermaid install docs/book" not in docs_toolchain:
    errors.append("Docs toolchain: downloads must be verified and Mermaid assets installed")
for workflow in (Path(".github/workflows/book-links.yml"), Path(".github/workflows/deploy.yml")):
    if "bash scripts/install_docs_toolchain.sh" not in workflow.read_text(encoding="utf-8"):
        errors.append(f"{workflow}: must use the shared pinned documentation toolchain")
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
