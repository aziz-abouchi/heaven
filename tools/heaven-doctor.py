#!/usr/bin/env python3
"""Environment diagnostics for the Heaven bootstrap and native toolchain."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

EXPECTED_ZIG = '0.15.2'

def command_version(name: str, args: list[str]) -> tuple[str | None, str | None]:
    executable = shutil.which(name)
    if executable is None:
        return None, None
    try:
        result = subprocess.run([executable, *args], capture_output=True, text=True, timeout=5, check=False)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return executable, str(exc)
    output = (result.stdout + result.stderr).strip().splitlines()
    return executable, output[0] if output and result.returncode == 0 else f'command failed (exit={result.returncode}): {output[0] if output else "no output"}'

def diagnose(root: Path) -> list[dict[str, str]]:
    checks: list[dict[str, str]] = []
    def add(name: str, status: str, detail: str) -> None:
        checks.append({'name': name, 'status': status, 'detail': detail})

    for relative in ('build.zig', 'build.zig.zon', 'build.sh', 'src', 'core/test_suite.hvn'):
        exists = (root / relative).exists()
        add(f'repository:{relative}', 'present' if exists else 'error', 'present' if exists else 'missing')

    zig_path, zig_version = command_version('zig', ['version'])
    if zig_path is None:
        add('zig', 'error', f'not found; expected {EXPECTED_ZIG}')
    elif zig_version != EXPECTED_ZIG:
        add('zig', 'error', f'found {zig_version!r}; expected {EXPECTED_ZIG} at {zig_path}')
    else:
        add('zig', 'ok', f'{zig_version} ({zig_path})')

    py_path, py_version = command_version('python3', ['--version'])
    add('python3', 'ok' if py_path else 'warning', py_version or 'not found; required for repository tooling')
    git_path, git_version = command_version('git', ['--version'])
    add('git', 'ok' if git_path else 'warning', git_version or 'not found; required by bootstrap')

    qbe = root / 'vendor' / 'qbe-1.3' / 'qbe'
    add('qbe', 'ok' if qbe.is_file() and os.access(qbe, os.X_OK) else 'warning',
        str(qbe) if qbe.is_file() and os.access(qbe, os.X_OK) else 'not built; build.sh provisions pinned QBE 1.3')
    for name in ('tree-sitter', 'tree-sitter-pie', 'tree-sitter-c', 'tree-sitter-zig', 'tcc'):
        present = (root / 'vendor' / name).is_dir()
        add(f'vendor:{name}', 'ok' if present else 'warning', 'present' if present else 'not bootstrapped; build.sh provisions pinned sources')
    return checks

def main() -> int:
    parser = argparse.ArgumentParser(description='Check the Heaven development environment without modifying it.')
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1], help='repository root')
    parser.add_argument('--json', action='store_true', help='emit machine-readable JSON')
    parser.add_argument('--strict', action='store_true', help='treat warnings (unbuilt optional tools) as errors')
    args = parser.parse_args()
    root = args.root.resolve()
    checks = diagnose(root)
    errors = sum(item['status'] == 'error' for item in checks)
    warnings = sum(item['status'] == 'warning' for item in checks)
    if args.json:
        print(json.dumps({'root': str(root), 'checks': checks, 'errors': errors, 'warnings': warnings}, indent=2))
    else:
        print(f'Heaven doctor | {root}')
        for item in checks:
            mark = {'ok': 'OK', 'present': 'INFO', 'warning': 'WARN', 'error': 'FAIL'}[item['status']]
            print('[{:<4}] {}: {}'.format(mark, item['name'], item['detail']))
        print(f'\n{errors} error(s), {warnings} warning(s).')
        if errors:
            print('Next step: install Zig 0.15.2 and run: bash build.sh')
        elif warnings:
            print('Next step: run bash build.sh to provision pinned native dependencies.')
    return 1 if errors or (args.strict and warnings) else 0

if __name__ == '__main__':
    raise SystemExit(main())
