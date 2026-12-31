#!/usr/bin/env python3
"""Expose the live Heaven MCP registry as a compact agent capability manifest.

The manifest is derived from the running compiler's tools/list response. It
intentionally does not copy tool names, schemas, lifecycle labels or claims
into a second hand-maintained table.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from collections import Counter
from pathlib import Path
from typing import Any


def manifest_from_response(response: dict[str, Any]) -> dict[str, Any]:
    if response.get("jsonrpc") != "2.0":
        raise ValueError("MCP response is not JSON-RPC 2.0")
    result = response.get("result")
    if not isinstance(result, dict):
        raise ValueError("MCP tools/list response has no result object")
    tools = result.get("tools")
    if not isinstance(tools, list):
        raise ValueError("MCP tools/list response has no tools array")

    seen: set[str] = set()
    lifecycle_counts: Counter[str] = Counter()
    normalized: list[dict[str, Any]] = []
    lifecycle_key = "io.heaven/tool-lifecycle"

    for index, tool in enumerate(tools):
        if not isinstance(tool, dict):
            raise ValueError(f"tool at index {index} is not an object")
        name = tool.get("name")
        description = tool.get("description")
        schema = tool.get("inputSchema")
        if not isinstance(name, str) or not name:
            raise ValueError(f"tool at index {index} has no non-empty name")
        if name in seen:
            raise ValueError(f"duplicate tool name: {name}")
        seen.add(name)
        if not isinstance(description, str):
            raise ValueError(f"{name}: description is not a string")
        if not isinstance(schema, dict):
            raise ValueError(f"{name}: inputSchema is not an object")

        meta_root = tool.get("_meta", {})
        if not isinstance(meta_root, dict):
            raise ValueError(f"{name}: _meta is not an object")
        lifecycle_meta = meta_root.get(lifecycle_key, {})
        if not isinstance(lifecycle_meta, dict):
            raise ValueError(f"{name}: lifecycle metadata is not an object")
        lifecycle = lifecycle_meta.get("lifecycle", "unspecified")
        if lifecycle not in ("stable", "experimental", "disabled", "unspecified"):
            raise ValueError(f"{name}: unknown lifecycle {lifecycle!r}")
        dispatchable = lifecycle_meta.get("dispatchable")
        validated = lifecycle_meta.get("validated")
        if dispatchable is not None and not isinstance(dispatchable, bool):
            raise ValueError(f"{name}: dispatchable must be boolean")
        if validated is not None and not isinstance(validated, bool):
            raise ValueError(f"{name}: validated must be boolean")
        if lifecycle == "disabled":
            raise ValueError(f"{name}: disabled tool must not appear in tools/list")
        if dispatchable is False:
            raise ValueError(f"{name}: non-dispatchable tool must not appear in tools/list")

        lifecycle_counts[lifecycle] += 1
        normalized.append(tool)

    return {
        "schemaVersion": "1.0",
        "kind": "heaven-agent-capabilities",
        "source": {
            "protocol": "MCP",
            "method": "tools/list",
            "registry": "lib/tool_registry.hvn",
            "authority": "live compiler response",
        },
        "summary": {
            "toolCount": len(normalized),
            "lifecycleCounts": dict(sorted(lifecycle_counts.items())),
        },
        "tools": normalized,
    }


def collect_manifest(binary: str, timeout: float = 30.0) -> dict[str, Any]:
    request = {"jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": {}}
    try:
        process = subprocess.run(
            [binary, "mcp"],
            input=json.dumps(request, separators=(",", ":")) + "\n",
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise RuntimeError(f"cannot query Heaven MCP server: {exc}") from exc
    if process.returncode != 0:
        detail = process.stderr.strip()[-2000:]
        raise RuntimeError(
            f"Heaven MCP exited with status {process.returncode}"
            + (f": {detail}" if detail else "")
        )

    frames = [line for line in process.stdout.splitlines() if line.strip()]
    if len(frames) != 1:
        raise RuntimeError(f"expected one MCP response frame, received {len(frames)}")
    try:
        response = json.loads(frames[0])
    except json.JSONDecodeError as exc:
        raise RuntimeError(f"Heaven MCP returned invalid JSON: {exc}") from exc
    try:
        return manifest_from_response(response)
    except ValueError as exc:
        raise RuntimeError(f"invalid Heaven capability registry: {exc}") from exc


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Print a machine-readable manifest from the live Heaven MCP registry."
    )
    parser.add_argument(
        "heaven",
        nargs="?",
        default="./zig-out/bin/heaven",
        help="Heaven executable (default: ./zig-out/bin/heaven)",
    )
    parser.add_argument("--timeout", type=float, default=30.0)
    args = parser.parse_args()
    if args.timeout <= 0:
        parser.error("--timeout must be positive")
    try:
        manifest = collect_manifest(args.heaven, args.timeout)
    except RuntimeError as exc:
        print(f"agent-capabilities: {exc}", file=sys.stderr)
        return 1
    json.dump(manifest, sys.stdout, ensure_ascii=False, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
