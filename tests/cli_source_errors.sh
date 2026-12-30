#!/usr/bin/env bash
set -euo pipefail

BIN="${HEAVEN_BIN:-zig-out/bin/heaven}"
if [[ ! -x "$BIN" ]]; then
  echo "CLI source error test: executable not found: $BIN" >&2
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
missing="$TMP/does-not-exist.hvn"

for command in parse check fmt doc transpile; do
  if "$BIN" "$command" "$missing" >"$TMP/$command.out" 2>"$TMP/$command.err"; then
    echo "FAIL $command: missing source file returned success" >&2
    exit 1
  fi
  if ! grep -F "$missing" "$TMP/$command.err" >/dev/null; then
    echo "FAIL $command: diagnostic does not identify missing path" >&2
    cat "$TMP/$command.err" >&2
    exit 1
  fi
  if [[ -s "$TMP/$command.out" ]]; then
    echo "FAIL $command: failed command emitted success output" >&2
    cat "$TMP/$command.out" >&2
    exit 1
  fi
  echo "OK $command rejects missing source"
done

printf '(\n' > "$TMP/malformed.hvn"
cp "$TMP/malformed.hvn" "$TMP/malformed.before"
if "$BIN" fmt "$TMP/malformed.hvn" >/dev/null 2>"$TMP/fmt-malformed.err"; then
  echo "FAIL fmt: malformed source was accepted" >&2
  exit 1
fi
if ! grep -F "source contains syntax errors" "$TMP/fmt-malformed.err" >/dev/null; then
  echo "FAIL fmt: syntax diagnostic is missing" >&2
  cat "$TMP/fmt-malformed.err" >&2
  exit 1
fi
if ! cmp -s "$TMP/malformed.before" "$TMP/malformed.hvn"; then
  echo "FAIL fmt: malformed source was modified" >&2
  exit 1
fi
echo "OK fmt leaves malformed source untouched"

for command in parse check doc transpile; do
  if "$BIN" "$command" "$TMP/malformed.hvn" >"$TMP/$command-malformed.out" 2>"$TMP/$command-malformed.err"; then
    echo "FAIL $command: malformed source returned success" >&2
    exit 1
  fi
done
echo "OK parse/check/doc/transpile reject malformed source"

echo "CLI source errors: all checks passed"
