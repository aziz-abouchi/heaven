#!/usr/bin/env bash
set -euo pipefail

BIN="${HEAVEN_BIN:-zig-out/bin/heaven}"
if [[ ! -x "$BIN" ]]; then
  echo "dump-sexpr CLI test: executable not found: $BIN" >&2
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

expect_output() {
  local name="$1" source="$2" expected="$3"
  printf '%s\n' "$source" > "$TMP/$name.hvn"
  local actual
  actual="$("$BIN" dump-sexpr "$TMP/$name.hvn")"
  if [[ "$actual" != "$expected" ]]; then
    printf 'FAIL %s: expected <%s>, got <%s>\n' "$name" "$expected" "$actual" >&2
    exit 1
  fi
  printf 'OK %s\n' "$name"
}

expect_failure() {
  local name="$1" source="$2"
  printf '%s\n' "$source" > "$TMP/$name.hvn"
  if "$BIN" dump-sexpr "$TMP/$name.hvn" >"$TMP/$name.out" 2>"$TMP/$name.err"; then
    echo "FAIL $name: expected command failure" >&2
    exit 1
  fi
  if [[ -s "$TMP/$name.out" ]]; then
    echo "FAIL $name: command emitted partial canonical output" >&2
    cat "$TMP/$name.out" >&2
    exit 1
  fi
  printf 'OK rejects %s\n' "$name"
}

expect_output literal '42' '42'
expect_output application '(+ 1 2)' '(+ 1 2)'
expect_output lambda '(λx.x)' '(lambda x x)'
expect_output bind '(let x 1 x)' '(let x 1 x)'
expect_output wildcard '_' '_'
expect_output string '"a\\b"' '"a\\b"'

expect_failure malformed '('
expect_failure unmatched-closer ')'
expect_failure unsupported-declaration 'fn not_core x = x'

printf '42\n(\n' > "$TMP/partial.hvn"
if "$BIN" dump-sexpr "$TMP/partial.hvn" >"$TMP/partial.out" 2>"$TMP/partial.err"; then
  echo "FAIL partial: expected command failure" >&2
  exit 1
fi
if [[ -s "$TMP/partial.out" ]]; then
  echo "FAIL partial: partial output escaped before rejection" >&2
  cat "$TMP/partial.out" >&2
  exit 1
fi
echo 'OK no partial output on parse rejection'

printf '42\n' > "$TMP/diag.hvn"
if "$BIN" dump-sexpr --diag "$TMP/diag.hvn" >"$TMP/diag.out" 2>"$TMP/diag.err"; then
  echo "FAIL --diag: unsupported diagnostic mode was accepted" >&2
  exit 1
fi
echo 'OK --diag explicitly rejected'

echo 'dump-sexpr CLI: all checks passed'
