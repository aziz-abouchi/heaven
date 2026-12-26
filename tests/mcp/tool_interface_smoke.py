#!/usr/bin/env python3
"""Dedicated blocking MCP interface smoke tests for registry-validated tools."""
import json
import pathlib
import subprocess
import sys

binary = sys.argv[1] if len(sys.argv) > 1 else "./zig-out/bin/heaven"
fixture = pathlib.Path("src/core/test_data/age_check_python.json").read_text()

requests = [
    {"jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": {}},
    {"jsonrpc": "2.0", "id": 2, "method": "tools/call",
     "params": {"name": "echo", "arguments": {"text": "interface-smoke"}}},
    {"jsonrpc": "2.0", "id": 3, "method": "tools/call",
     "params": {"name": "mlcpd_equiv", "arguments": {"json1": fixture, "json2": fixture}}},
]
payload = "".join(json.dumps(item, separators=(",", ":")) + "\\n" for item in requests)
proc = subprocess.run([binary, "mcp"], input=payload, capture_output=True,
                      text=True, timeout=30)
if proc.returncode:
    raise SystemExit(f"MCP exited {proc.returncode}: {proc.stderr[-2000:]}")
lines = [line for line in proc.stdout.splitlines() if line.strip()]
if len(lines) != len(requests):
    raise SystemExit(f"expected {len(requests)} JSON-RPC frames, got {len(lines)}")
frames = [json.loads(line) for line in lines]
by_id = {frame.get("id"): frame for frame in frames}
listed = {tool["name"]: tool for tool in by_id[1]["result"]["tools"]}
for name, required in (("echo", ["text"]), ("mlcpd_equiv", ["json1", "json2"])):
    schema = listed[name].get("inputSchema", {})
    if schema.get("type") != "object" or sorted(schema.get("required", [])) != sorted(required):
        raise SystemExit(f"{name}: unexpected advertised input schema: {schema!r}")
for request_id, name in ((2, "echo"), (3, "mlcpd_equiv")):
    result = by_id[request_id].get("result", {})
    if result.get("isError") is not False:
        raise SystemExit(f"{name}: dedicated interface smoke failed: {result!r}")
echo_text = " ".join(part.get("text", "") for part in by_id[2]["result"].get("content", []))
if "interface-smoke" not in echo_text:
    raise SystemExit(f"echo: unexpected result: {echo_text!r}")
print("OK: dedicated MCP schema + dispatch smoke for echo and mlcpd_equiv")
