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
from typing import Any


def _response_result(response: Any, request_id: int, method: str) -> dict[str, Any]:
    if not isinstance(response, dict) or response.get("jsonrpc") != "2.0":
        raise ValueError(f"{method}: response is not JSON-RPC 2.0")
    if response.get("id") != request_id:
        raise ValueError(f"{method}: response id does not match request")
    if "error" in response:
        raise ValueError(f"{method}: server returned {response['error']!r}")
    result = response.get("result")
    if not isinstance(result, dict):
        raise ValueError(f"{method}: response has no result object")
    return result


def manifest_from_responses(initialize: Any, listing: Any) -> dict[str, Any]:
    init_result = _response_result(initialize, 1, "initialize")
    protocol_version = init_result.get("protocolVersion")
    server_info = init_result.get("serverInfo")
    if not isinstance(protocol_version, str) or not protocol_version:
        raise ValueError("initialize: protocolVersion is missing")
    if not isinstance(server_info, dict):
        raise ValueError("initialize: serverInfo is missing")
    server_name = server_info.get("name")
    server_version = server_info.get("version")
    if not isinstance(server_name, str) or not isinstance(server_version, str):
        raise ValueError("initialize: serverInfo name/version are required")

    result = _response_result(listing, 2, "tools/list")
    tools = result.get("tools")
    if not isinstance(tools, list):
        raise ValueError("tools/list: tools is not an array")

    seen: set[str] = set()
    lifecycle_counts: Counter[str] = Counter()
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
        lifecycle_meta = meta_root.get("io.heaven/tool-lifecycle", {})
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

    return {
        "schemaVersion": "1.0",
        "kind": "heaven-agent-capabilities",
        "server": {
            "name": server_name,
            "version": server_version,
            "protocolVersion": protocol_version,
        },
        "source": {
            "protocol": "MCP",
            "method": "tools/list",
            "registry": "lib/tool_registry.hvn",
            "authority": "live compiler response",
        },
        "summary": {
            "toolCount": len(tools),
            "lifecycleCounts": dict(sorted(lifecycle_counts.items())),
        },
        "tools": tools,
    }


def collect_manifest(binary: str, timeout: float = 30.0) -> dict[str, Any]:
    requests = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize",
         "params": {"protocolVersion": "2024-11-05", "capabilities": {},
                    "clientInfo": {"name": "heaven-agent-capabilities", "version": "1.0"}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
    ]
    payload = "".join(json.dumps(request, separators=(",", ":")) + "\n"
                      for request in requests)
    try:
        process = subprocess.run(
            [binary, "mcp"],
            input=payload,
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
    if len(frames) != 2:
        raise RuntimeError(f"expected initialize and tools/list responses, received {len(frames)}")
    try:
        initialize, listing = (json.loads(frame) for frame in frames)
    except json.JSONDecodeError as exc:
        raise RuntimeError(f"Heaven MCP returned invalid JSON: {exc}") from exc
    try:
        return manifest_from_responses(initialize, listing)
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
