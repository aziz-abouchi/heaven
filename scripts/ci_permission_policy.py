"""Fail-closed parsing and policy checks for GitHub Actions permissions.

This deliberately accepts only the small block-mapping subset used by the
repository workflows. Unknown/empty forms fail closed; this is not a YAML parser.
"""
from pathlib import Path
import re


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
            if not candidate.strip() or candidate.lstrip().startswith("#"):
                end += 1
                continue
            entry = re.match(
                rf"^ {{{indent + 2}}}([A-Za-z0-9_-]+):[ \t]+([A-Za-z_-]+)[ \t]*$",
                candidate,
            )
            if entry:
                entries.append((entry.group(1), entry.group(2)))
            else:
                # Any non-comment content outside the accepted scalar mapping
                # is rejected instead of being silently skipped.
                entries.append(("<unsupported>", candidate.strip()))
            end += 1
        job_name = None
        if index > jobs_start:
            for prior in range(index - 1, jobs_start, -1):
                job = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", lines[prior])
                if job:
                    job_name = job.group(1)
                    break
        yield job_name, entries


def permission_policy_errors(path, source):
    errors = []
    seen_blocks = set()
    for job_name, entries in permission_blocks(source):
        if job_name in seen_blocks:
            errors.append(f"duplicate permissions block: {job_name or 'workflow'}")
        seen_blocks.add(job_name)
        if not entries:
            errors.append("empty or unsupported permissions block")
        seen_scopes = set()
        for scope, value in entries:
            if scope not in ("<unsupported>", "<inline>"):
                if scope in seen_scopes:
                    errors.append(f"duplicate permission scope: {scope}")
                seen_scopes.add(scope)
            if value == "write":
                allowed = (
                    Path(path).name == "deploy.yml"
                    and job_name == "deploy"
                    and scope in ("pages", "id-token")
                )
                if not allowed:
                    errors.append(f"unexpected write permission {scope}: {value}")
            elif value == "write-all":
                errors.append(f"unexpected write permission {scope}: {value}")
            elif value not in ("read", "none"):
                errors.append(f"unsupported permission value {scope}: {value}")
        if any(scope == "<inline>" for scope, _ in entries):
            errors.append("inline permissions are forbidden; use an auditable block")
    return errors


def action_reference_errors(path, source, approved_actions):
    """Validate every external GitHub Action/reusable-workflow reference."""
    errors = []
    for line_number, line in enumerate(source.splitlines(), start=1):
        match = re.match(r"^\s*(?:-\s*)?uses:\s*(\S+)", line)
        if not match:
            continue
        reference = match.group(1)
        if reference.startswith("./"):
            continue
        if reference.startswith("docker://"):
            if not re.search(r"@sha256:[0-9a-f]{64}$", reference):
                errors.append(
                    f"{path}:{line_number}: Docker action must be pinned by sha256 digest: {reference}"
                )
            continue
        action, separator, revision = reference.rpartition("@")
        if not separator or not re.fullmatch(r"[0-9a-f]{40}", revision):
            errors.append(
                f"{path}:{line_number}: mutable or malformed action reference: {reference}"
            )
            continue
        approved = approved_actions.get(action)
        if approved is None:
            errors.append(
                f"{path}:{line_number}: action reference is not in the reviewed allowlist: {action}"
            )
        elif revision not in approved:
            errors.append(
                f"{path}:{line_number}: unapproved action revision: {reference}"
            )
    return errors


def requires_zig_toolchain_verification(workflow_source):
    """Only workflows that compile Zig/WASM must pin and verify the Zig archive."""
    return bool(re.search(r"(?m)^\\s*(?:zig\\s+build|[^\\n]*Build WASM)", workflow_source))
