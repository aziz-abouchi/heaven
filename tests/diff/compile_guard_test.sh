#!/usr/bin/env bash
set -euo pipefail
source tests/diff/compile_guard.sh
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fake="$tmp/fake-compiler"
cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
out=""
while [[ "$#" -gt 0 ]]; do
    if [[ "$1" == "-o" ]]; then out="$2"; shift 2; else shift; fi
done
case "${FAKE_MODE:-valid}" in
    sleep) sleep 5 ;;
    partial_sleep) printf 'partial\n' > "$out"; sleep 5 ;;
    fail) exit 7 ;;
    missing) exit 0 ;;
    empty) : > "$out"; chmod +x "$out" ;;
    valid) printf 'artifact\n' > "$out"; chmod +x "$out" ;;
    *) exit 9 ;;
esac
FAKE
chmod +x "$fake"
export DIFF_COMPILE_TIMEOUT=1
export FAKE_MODE=valid
diff_compile_backend TEST "$tmp/out" executable "$fake" -o "$tmp/out"
[[ -x "$tmp/out" ]]
export FAKE_MODE=fail
if diff_compile_backend TEST "$tmp/out" executable "$fake" -o "$tmp/out"; then
    echo "FAIL: compiler error accepted" >&2; exit 1
else [[ "$?" -eq 1 ]]; fi
[[ ! -e "$tmp/out" ]]
export FAKE_MODE=missing
if diff_compile_backend TEST "$tmp/out" file "$fake" -o "$tmp/out"; then
    echo "FAIL: missing artifact accepted" >&2; exit 1
else [[ "$?" -eq 3 ]]; fi
export FAKE_MODE=empty
if diff_compile_backend TEST "$tmp/out" file "$fake" -o "$tmp/out"; then
    echo "FAIL: empty artifact accepted" >&2; exit 1
else [[ "$?" -eq 3 ]]; fi
[[ ! -e "$tmp/out" ]]
export FAKE_MODE=partial_sleep
if diff_compile_backend TEST "$tmp/out" file "$fake" -o "$tmp/out"; then
    echo "FAIL: hung compiler accepted" >&2; exit 1
else [[ "$?" -eq 124 ]]; fi
[[ ! -e "$tmp/out" ]]
DIFF_COMPILE_TIMEOUT=invalid
if diff_compile_timeout_valid; then
    echo "FAIL: invalid timeout accepted" >&2; exit 1
fi
echo "OK: bounded compiler success, failure, missing/empty artifacts, timeout, and invalid budget"
