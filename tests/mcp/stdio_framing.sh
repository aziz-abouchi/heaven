#!/usr/bin/env bash
set -euo pipefail

HEAVEN="${1:-./zig-out/bin/heaven}"
[ -x "$HEAVEN" ] || { echo "FAIL: missing executable $HEAVEN"; exit 1; }

python3 - "$HEAVEN" <<'PY'
import json
import subprocess
import sys
import time

binary = sys.argv[1]
MAX_FRAME = 1024 * 1024

def run_chunks(chunks):
    proc = subprocess.Popen([binary, "mcp"], stdin=subprocess.PIPE,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        for chunk in chunks:
            proc.stdin.write(chunk)
            proc.stdin.flush()
            time.sleep(0.03)
    except BrokenPipeError:
        pass
    finally:
        if proc.stdin and not proc.stdin.closed:
            try:
                proc.stdin.close()
            except BrokenPipeError:
                pass
    code = proc.wait(timeout=30)
    stdout = proc.stdout.read()
    stderr = proc.stderr.read()
    return code, stdout, stderr

# Split one JSON-RPC frame over several writes; the server must retain suffixes.
request = b'{"jsonrpc":"2.0","id":91,"method":"initialize","params":{}}\n'
code, stdout, stderr = run_chunks([request[:7], request[7:23], request[23:]])
if code != 0:
    raise SystemExit(f"fragmented frame failed ({code}): {stderr[-2000:]!r}")
frames = [json.loads(line) for line in stdout.splitlines() if line.strip()]
if len(frames) != 1 or frames[0].get("id") != 91:
    raise SystemExit(f"fragmented frame was lost or corrupted: {stdout!r}")

# Several complete frames in one read must produce one response per request.
batch = b"".join(
    (json.dumps({"jsonrpc": "2.0", "id": n, "method": "initialize", "params": {}},
                separators=(",", ":")) + "\n").encode()
    for n in (92, 93)
) + b'{"jsonrpc":"2.0","method":"notifications/unknown"}\\n'
code, stdout, stderr = run_chunks([batch])
if code != 0:
    raise SystemExit(f"multi-frame batch failed ({code}): {stderr[-2000:]!r}")
frames = [json.loads(line) for line in stdout.splitlines() if line.strip()]
if [frame.get("id") for frame in frames] != [92, 93]:
    raise SystemExit(f"multi-frame batch order/count mismatch: {stdout!r}")

# EOF in the middle of a frame is a transport error, not a silently dropped request.
code, stdout, stderr = run_chunks([b'{"jsonrpc":"2.0","id":94'])
if code == 0:
    raise SystemExit("truncated final frame was silently accepted")

# A single frame above the documented budget is rejected before unbounded growth.
code, stdout, stderr = run_chunks([b"x" * (MAX_FRAME + 1)])
if code == 0:
    raise SystemExit("oversized frame was silently accepted")

print("OK: MCP fragmented frames, batched frames, truncated EOF and frame budget")
PY
