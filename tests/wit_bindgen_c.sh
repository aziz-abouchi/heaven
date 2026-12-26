#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WIT_BINDGEN="${WIT_BINDGEN:-wit-bindgen}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

command -v "$WIT_BINDGEN" >/dev/null 2>&1 || {
  echo "[wit-bindgen] missing CLI: install wit-bindgen-cli ${WIT_BINDGEN_VERSION:-0.64.1}" >&2
  exit 1
}

version="$("$WIT_BINDGEN" --version)"
case "$version" in
  *"${WIT_BINDGEN_VERSION:-0.64.1}"*) ;;
  *)
    echo "[wit-bindgen] expected ${WIT_BINDGEN_VERSION:-0.64.1}, got: $version" >&2
    exit 1
    ;;
esac

(
  cd "$TMP"
  "$WIT_BINDGEN" c "$REPO_ROOT/examples/interop"
)

test -s "$TMP/calculator.h"
test -s "$TMP/calculator.c"
test -s "$TMP/calculator_component_type.o"

# Syntax-check generated C independently of the WASI SDK. This step does not
# claim to emit or execute a Component Model binary.
cc -std=c11 -fsyntax-only -I"$TMP" "$TMP/calculator.c"

echo "[wit-bindgen] WIT parsed; C bindings and Component Model world metadata generated"
