#!/usr/bin/env bash
set -euo pipefail

HEAVEN_BIN="${HEAVEN_BIN:-zig-out/bin/heaven}"
CONTRACT="examples/interop/calculator.contract.json"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

"$HEAVEN_BIN" interop validate "$CONTRACT"
"$HEAVEN_BIN" interop emit-wit "$CONTRACT" -o "$TMP/calculator.wit"
"$HEAVEN_BIN" interop import-wit "$TMP/calculator.wit" -o "$TMP/imported.json"
python3 - "$CONTRACT" "$TMP/imported.json" <<PY
import json, pathlib, sys
original = json.loads(pathlib.Path(sys.argv[1]).read_text())
imported = json.loads(pathlib.Path(sys.argv[2]).read_text())
if imported != original:
    raise SystemExit(f"WIT round-trip changed the neutral contract: {imported!r}")
PY
"$HEAVEN_BIN" interop emit-c "$CONTRACT" -o "$TMP/calculator.h"

cmp "$TMP/calculator.wit" examples/interop/calculator.wit
cmp "$TMP/calculator.h" examples/interop/calculator.h

cc -std=c11 -Wall -Wextra -Werror -fsyntax-only -Iexamples/interop examples/interop/calculator.c

echo "[interop] WIT import/export round-trip and C projection match the shared contract"
