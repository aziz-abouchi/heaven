#!/usr/bin/env bash
# End-to-end lifecycle contract for the authoritative MCP registry.
set -euo pipefail

HEAVEN="${1:-./zig-out/bin/heaven}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
[ -x "$HEAVEN" ] || { echo "FAIL: missing executable $HEAVEN"; exit 1; }

"$HEAVEN" test tests/mcp/registry_export.hvn


python3 - "$HEAVEN" "$REPO_ROOT" <<'PY'
import json
import pathlib
import subprocess
import sys

binary = str(pathlib.Path(sys.argv[1]).resolve())
repo_root = pathlib.Path(sys.argv[2]).resolve()
fixture_path = repo_root / "src/core/test_data/age_check_python.json"
if not fixture_path.is_file():
    raise SystemExit(f"MCP lifecycle fixture not found from binary root: {fixture_path}")
mlcpd = fixture_path.read_text()
# The server inherits this controlled cwd; use a repo-relative path for the
# platform filesystem API rather than relying on absolute-path behavior.
fixture_arg = fixture_path.relative_to(repo_root).as_posix()
tools = {
    "echo": ({"text": "hello"}, ["text"]),
    "time_now": ({}, []),
    "time_ms": ({}, []),
    "fs_read": ({"path": fixture_arg}, ["path"]),
    "count_chars": ({"text": "hello"}, ["text"]),
    "heaven_eval": ({"expression": "1 + 2"}, ["expression"]),
    "heaven_derive": ({"expression": "x^2", "variable": "x"}, ["expression"]),
    "heaven_integrate": ({"expression": "x^2", "variable": "x"}, ["expression"]),
    "heaven_solve": ({"expression": "x + 1 = 0", "variable": "x"}, ["expression"]),
    "heaven_simplify": ({"expression": "x + 0"}, ["expression"]),
    "heaven_theorems": ({}, []),
    "mlcpd_parse": ({"json": mlcpd}, ["json"]),
    "mlcpd_equiv": ({"json1": mlcpd, "json2": mlcpd}, ["json1", "json2"]),
    "heaven_prove": ({"statement": "1 == 1"}, ["statement"]),
}
requests = []
next_id = 1

def add(method, params):
    global next_id
    requests.append({"jsonrpc": "2.0", "id": next_id, "method": method, "params": params})
    current = next_id
    next_id += 1
    return current

list_id = add("tools/list", {})
list_string_id = "string-list-id"
requests.append({"jsonrpc": "2.0", "id": list_string_id, "method": "tools/list", "params": {}})
float_list_id = 2.5
requests.append({"jsonrpc": "2.0", "id": float_list_id, "method": "tools/list", "params": {}})
for name, (valid_args, required) in tools.items():
    add("tools/call", {"name": name, "arguments": valid_args})
    if required:
        add("tools/call", {"name": name, "arguments": {}})
        add("tools/call", {"name": name, "arguments": {key: 42 for key in required}})

# MCP permits omitted arguments for schemas with no required fields only.
omitted_empty_schema = add("tools/call", {"name": "time_now"})
omitted_required = add("tools/call", {"name": "heaven_eval"})

# Execution failures that must be returned as tool errors without killing the server.
failure_ids = {
    "fs_read": add("tools/call", {"name": "fs_read", "arguments": {"path": "/nonexistent_xyz_404"}}),
    "heaven_eval": add("tools/call", {"name": "heaven_eval", "arguments": {"expression": "("}}),
    "mlcpd_parse": add("tools/call", {"name": "mlcpd_parse", "arguments": {"json": "{not-json"}}),
    "mlcpd_equiv": add("tools/call", {"name": "mlcpd_equiv", "arguments": {"json1": "{not-json", "json2": "{}"}}),
    "heaven_prove": add("tools/call", {"name": "heaven_prove", "arguments": {"statement": "not a proof statement"}}),
}
disabled_expand = add("tools/call", {"name": "heaven_expand", "arguments": {"expression": "x"}})
disabled_egraph = add("tools/call", {"name": "egraph_query", "arguments": {"expr": "x"}})
unknown = add("tools/call", {"name": "not_a_tool", "arguments": {}})
malformed_params = add("tools/call", "not-an-object")
malformed_string_id = "bad-params-string-id"
requests.append({"jsonrpc": "2.0", "id": malformed_string_id, "method": "tools/call", "params": "not-an-object"})

payload = "".join(json.dumps(r, separators=(",", ":")) + "\n" for r in requests)
proc = subprocess.run([binary, "mcp"], input=payload, capture_output=True, text=True, timeout=90, cwd=repo_root)
if proc.returncode:
    raise SystemExit(f"MCP exited {proc.returncode}: {proc.stderr[-3000:]}")
lines = [line for line in proc.stdout.splitlines() if line.strip()]
if len(lines) != len(requests):
    raise SystemExit(f"expected {len(requests)} JSON-RPC frames, got {len(lines)}; stdout tail={proc.stdout[-2000:]!r}")
frames = [json.loads(line) for line in lines]
if any(frame.get("jsonrpc") != "2.0" for frame in frames):
    raise SystemExit("non-JSON-RPC frame on stdout")
by_id = {frame.get("id"): frame for frame in frames}
if by_id.get(list_string_id) is None:
    raise SystemExit("string JSON-RPC request id was not preserved")
listed = by_id[list_id]["result"]["tools"]
if by_id[list_string_id].get("result", {}).get("tools") != listed:
    raise SystemExit("string-id tools/list response differs from numeric-id response")
if by_id.get(float_list_id, {}).get("result", {}).get("tools") != listed:
    raise SystemExit("fractional numeric-id tools/list response was not preserved")
by_name = {tool["name"]: tool for tool in listed}
if set(by_name) != set(tools):
    raise SystemExit(f"advertised tools differ from the audited set: {sorted(by_name)}")
if len(listed) != 14:
    raise SystemExit(f"expected 14 exposed tools, got {len(listed)}")
fs_description = by_name["fs_read"].get("description", "").lower()
fs_path_description = by_name["fs_read"].get("inputSchema", {}).get("properties", {}).get("path", {}).get("description", "").lower()
if "trusted process only" not in fs_description or "not sandboxed" not in fs_path_description:
    raise SystemExit("fs_read must advertise its local trusted-process boundary")
for disabled in ("heaven_expand", "egraph_query"):
    if disabled in by_name:
        raise SystemExit(f"disabled tool {disabled} was advertised")

# Compare each advertised JSON Schema to the required argument names consumed by
# its actual Heaven/Zig handler. This is a test contract, not a second registry.
for name, (_, expected_required) in tools.items():
    schema = by_name[name].get("inputSchema")
    if not isinstance(schema, dict) or schema.get("type") != "object":
        raise SystemExit(f"{name}: inputSchema must be an object schema")
    properties = schema.get("properties")
    if not isinstance(properties, dict):
        raise SystemExit(f"{name}: inputSchema.properties missing")
    required = schema.get("required", [])
    if sorted(required) != sorted(expected_required):
        raise SystemExit(f"{name}: schema required={required}, parser contract={expected_required}")
    for key in expected_required:
        if key not in properties or properties[key].get("type") != "string":
            raise SystemExit(f"{name}: required parser argument {key!r} is not a string property")

meta_key = "io.heaven/tool-lifecycle"
for name, lifecycle in (("heaven_eval", "stable"), ("heaven_integrate", "experimental"),
                        ("heaven_prove", "experimental"), ("mlcpd_parse", "experimental")):
    meta = by_name[name].get("_meta", {}).get(meta_key, {})
    if meta.get("lifecycle") != lifecycle or meta.get("dispatchable") is not True:
        raise SystemExit(f"{name}: incorrect lifecycle/admission metadata: {meta!r}")
if by_name["heaven_prove"]["_meta"][meta_key]["validated"] is not True:
    raise SystemExit("heaven_prove must retain its blocking validation marker")
if by_name["heaven_integrate"]["_meta"][meta_key]["validated"] is not False:
    raise SystemExit("heaven_integrate must not claim validation")

# Calls are ordered: one valid invocation per advertised tool, followed by
# missing-required and malformed-type probes for every schema with required keys.
cursor = list_id + 1
for name, (_, required) in tools.items():
    success = by_id[cursor]["result"]
    if success.get("isError") is not False:
        raise SystemExit(f"{name}: valid invocation failed: {success!r}")
    if name == "fs_read":
        content = success.get("content", [])
        text = content[0].get("text", "") if content else ""
        if "source_hash" not in text:
            raise SystemExit(f"fs_read: expected fixture contents, got {success!r}")
    cursor += 1
    if required:
        missing = by_id[cursor]["result"]
        malformed = by_id[cursor + 1]["result"]
        if missing.get("isError") is not True:
            raise SystemExit(f"{name}: missing required args not rejected: {missing!r}")
        if malformed.get("isError") is not True:
            raise SystemExit(f"{name}: malformed argument types not rejected: {malformed!r}")
        cursor += 2

if by_id[omitted_empty_schema]["result"].get("isError") is not False:
    raise SystemExit("time_now must accept omitted arguments")
if by_id[omitted_required]["result"].get("isError") is not True:
    raise SystemExit("heaven_eval must reject omitted required arguments")

for name, request_id in failure_ids.items():
    result = by_id[request_id]["result"]
    if result.get("isError") is not True:
        raise SystemExit(f"{name}: execution failure not surfaced as isError: {result!r}")
for request_id in (disabled_expand, disabled_egraph, unknown):
    if by_id[request_id]["result"].get("isError") is not True:
        raise SystemExit(f"disabled/unknown tool was not rejected: {by_id[request_id]!r}")
invalid_params_frame = next((frame for frame in frames if frame.get("error", {}).get("code") == -32602), None)
if invalid_params_frame is None:
    raise SystemExit("malformed tools/call params must return JSON-RPC Invalid params")
if invalid_params_frame.get("id") != malformed_params:
    raise SystemExit(f"Invalid params response must preserve request id: {invalid_params_frame!r}")
invalid_string_id_frame = next((frame for frame in frames if frame.get("id") == malformed_string_id), None)
if invalid_string_id_frame is None or invalid_string_id_frame.get("error", {}).get("code") != -32602:
    raise SystemExit("string-id invalid params response must preserve its request id")

print("OK: 14 schemas, all valid calls, missing/type rejection, execution failures, lifecycle and JSON-RPC continuation")
PY
