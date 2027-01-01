#!/usr/bin/env python3
"""Subprocess-level MCP stdio framing and JSON-RPC correlation regression.

The writes are deliberately separated by short delays: the child receives an
incomplete first frame and must wait for the remaining bytes before parsing.
This is an integration test, not a substitute for the in-memory frame tests.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import time
from pathlib import Path


def main() -> int:
    binary = os.environ.get("HEAVEN_BIN", "zig-out/bin/heaven")
    if not Path(binary).is_file():
        print(f"MCP integration test: binary not found: {binary}", file=sys.stderr)
        return 2

    child = subprocess.Popen(
        [binary, "mcp"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=False,
        bufsize=0,
    )
    assert child.stdin is not None

    # The first JSON-RPC frame is split across writes, with a pause while the
    # server has only a syntactically incomplete prefix in its input buffer.
    fragments = (
        b'{"jsonrpc":"2.0","id":"init",',
        b'"method":"initialize","params":',
        b'{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"stdio-test","version":"1"}}}\\n',
    )
    try:
        for fragment in fragments:
            child.stdin.write(
            b'{"jsonrpc":"2.0","method":"notifications/initialized"}\\n'
            b'{"jsonrpc":"2.0","id":1,"method":"tools/list"}\\n'
            b'{"jsonrpc":"2.0","id":"second","method":"tools/list"}\\n'
            b'{"jsonrpc":"2.0","id":"unknown-3","method":"unknown/method"}\\n'
            b'{"jsonrpc":"1.0","id":"bad-version","method":"tools/list"}\\n'
            b'{"jsonrpc":\\n'
        )
        child.stdin.flush()
            time.sleep(0.03)

        # A second frame in the same process, followed by a notification that
        # must not produce a response and a request that must preserve its ID.
        child.stdin.write(
            b'{"jsonrpc":"2.0","id":"second","method":"tools/list"}\n'
            b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n'
            b'{"jsonrpc":"2.0","id":"unknown-3","method":"unknown/method"}\n'
            b'{"jsonrpc":"1.0","id":"bad-version","method":"tools/list"}\n'
            b'{"jsonrpc":\n'
        )
        child.stdin.flush()
        child.stdin.close()
        child.stdin = None
        stdout, stderr = child.communicate(timeout=15)
    except Exception:
        child.kill()
        child.wait(timeout=5)
        raise

    if child.returncode != 0:
        print(stderr.decode("utf-8", "replace"), file=sys.stderr)
        raise AssertionError(f"heaven mcp exited with status {child.returncode}")

    lines = [line for line in stdout.splitlines() if line]
    responses = [json.loads(line) for line in lines]
    if len(responses) != 6:
        raise AssertionError(f"expected 6 responses (notification excluded), got {len(responses)}: {lines!r}")

    ids = [response.get("id") for response in responses]
    expected_ids = ["init", 1, "second", "unknown-3", "bad-version", None]
    if ids != expected_ids:
        raise AssertionError(f"response IDs mismatch: expected {expected_ids!r}, got {ids!r}")

    if responses[0].get("result", {}).get("protocolVersion") != "2024-11-05":
        raise AssertionError(f"initialize response is invalid: {responses[0]!r}")
    if "result" not in responses[1] or "result" not in responses[2]:
        raise AssertionError("tools/list requests did not return results")
    if responses[3].get("error", {}).get("code") != -32601:
        raise AssertionError(f"unknown method did not return -32601: {responses[3]!r}")
    if responses[4].get("error", {}).get("code") != -32600:
        raise AssertionError(f"invalid JSON-RPC version did not return -32600: {responses[4]!r}")
    if responses[5].get("error", {}).get("code") != -32700:
        raise AssertionError(f"malformed JSON did not return -32700: {responses[5]!r}")

    print("OK: MCP subprocess fragmented stdin, multiple frames, notification suppression, and JSON-RPC error correlation")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
