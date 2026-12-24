#!/usr/bin/env bash
# End-to-end lifecycle contract for the authoritative MCP registry.
set -euo pipefail

HEAVEN="${1:-./zig-out/bin/heaven}"
[ -x "$HEAVEN" ] || { echo "FAIL: missing executable $HEAVEN"; exit 1; }

"$HEAVEN" test tests/mcp/registry_export.hvn

python3 - "$HEAVEN" <<'PY'
import json
import subprocess
import sys

binary = sys.argv[1]
requests = [
    {"jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": {}},
    {"jsonrpc": "2.0", "id": 2, "method": "tools/call",
     "params": {"name": "heaven_expand", "arguments": {"expression": "x"}}},
    {"jsonrpc": "2.0", "id": 3, "method": "tools/call",
     "params": {"name": "egraph_query", "arguments": {"expr": "x"}}},
    {"jsonrpc": "2.0", "id": 4, "method": "tools/call",
     "params": {"name": "not_a_tool", "arguments": {}}},
    {"jsonrpc": "2.0", "id": 5, "method": "tools/call",
     "params": {"name": "heaven_eval", "arguments": {}}},
    {"jsonrpc": "2.0", "id": 6, "method": "tools/call",
     "params": {"name": "heaven_eval", "arguments": {"expression": "1 + 2"}}},
]
payload = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in requests)
proc = subprocess.run([binary, "mcp"], input=payload, capture_output=True,
                      text=True, timeout=30)
if proc.returncode:
    raise SystemExit(f"MCP exited {proc.returncode}: {proc.stderr[-2000:]}")
lines = [line for line in proc.stdout.splitlines() if line.strip()]
if len(lines) != len(requests):
    raise SystemExit(f"expected {len(requests)} JSON-RPC frames, got {len(lines)}; stdout={proc.stdout!r}")
frames = [json.loads(line) for line in lines]
if any(frame.get("jsonrpc") != "2.0" for frame in frames):
    raise SystemExit("non-JSON-RPC frame on stdout")
listed = frames[0]["result"]["tools"]
by_name = {tool["name"]: tool for tool in listed}
for disabled in ("heaven_expand", "egraph_query"):
    if disabled in by_name:
        raise SystemExit(f"disabled tool {disabled} was advertised")
for name in ("heaven_eval", "heaven_integrate", "heaven_prove"):
    if name not in by_name:
        raise SystemExit(f"expected callable tool {name} missing from tools/list")
meta_key = "io.heaven/tool-lifecycle"
for name, lifecycle in (("heaven_eval", "stable"),
                        ("heaven_integrate", "experimental"),
                        ("heaven_prove", "experimental")):
    meta = by_name[name].get("_meta", {}).get(meta_key, {})
    if meta.get("lifecycle") != lifecycle:
        raise SystemExit(f"{name}: expected lifecycle {lifecycle}, got {meta!r}")
    if meta.get("dispatchable") is not True:
        raise SystemExit(f"{name}: listed tool is not marked dispatchable")
if by_name["heaven_integrate"]["_meta"][meta_key]["validated"] is not False:
    raise SystemExit("experimental integration tool must not claim validation")

for frame in frames[1:5]:
    result = frame.get("result", {})
    if result.get("isError") is not True:
        raise SystemExit(f"expected isError=true for id={frame.get('id')}: {frame!r}")
if frames[5].get("result", {}).get("isError") is not False:
    raise SystemExit(f"valid call unexpectedly failed: {frames[5]!r}")
if frames[5]["result"]["content"][0]["text"] not in ("3", "3.0"):
    raise SystemExit(f"unexpected heaven_eval result: {frames[5]!r}")
print("OK: registry lifecycle, admission, isError and server continuation")
PY
