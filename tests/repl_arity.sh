#!/usr/bin/env bash
# End-to-end REPL definition arity contract: 9 and 16 accepted, 17 rejected.
set -euo pipefail

BIN="${HEAVEN_BIN:-zig-out/bin/heaven}"
if [[ ! -x "$BIN" ]]; then
  echo "missing Heaven binary: $BIN" >&2
  exit 2
fi

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

nine_params=$(printf 'p%s,' {0..8})
nine_params=${nine_params%,}
nine_args=$(printf '%s ' {1..9})
cat > "$T/accepted.hvn" <<EOF
fn nine($nine_params) = p8
(nine $nine_args)
EOF

sixteen_params=$(printf 'p%s,' {0..15})
sixteen_params=${sixteen_params%,}
sixteen_args=$(printf '%s ' {1..16})
cat >> "$T/accepted.hvn" <<EOF
fn sixteen($sixteen_params) = p15
(sixteen $sixteen_args)
EOF

out=$("$BIN" --eval-file "$T/accepted.hvn" 2>&1)
grep -Fxq '9' <<< "$out" || {
  echo "FAIL: nine-parameter REPL definition did not evaluate to 9" >&2
  printf '%s\n' "$out" | head -20
  exit 1
}
grep -Fxq '16' <<< "$out" || {
  echo "FAIL: sixteen-parameter REPL definition did not evaluate to 16" >&2
  printf '%s\n' "$out" | head -20
  exit 1
}

seventeen_params=$(printf 'p%s,' {0..16})
seventeen_params=${seventeen_params%,}
cat > "$T/rejected.hvn" <<EOF
fn seventeen($seventeen_params) = p16
EOF

if rejected=$("$BIN" --eval-file "$T/rejected.hvn" 2>&1); then
  :
fi
grep -Fq 'too many patterns' <<< "$rejected" || {
  echo "FAIL: seventeen-parameter definition was not rejected explicitly" >&2
  printf '%s\n' "$rejected" | head -20
  exit 1
}

echo "OK: REPL accepts arities 9 and 16, rejects 17"
