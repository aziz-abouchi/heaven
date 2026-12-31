#!/usr/bin/env bash
set -euo pipefail

if [[ -n "${HEAVEN_STUDIO_TEST_PORT:-}" ]]; then
  port="$HEAVEN_STUDIO_TEST_PORT"
else
  port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
fi
base="http://127.0.0.1:${port}"
log="$(mktemp)"
server_pid=""

cleanup() {
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -f "$log"
}
trap cleanup EXIT

if [[ ! -x ./zig-out/bin/heaven ]]; then
  echo "Missing ./zig-out/bin/heaven; build the native binary first" >&2
  exit 1
fi

HEAVEN_NO_LEAK_CHECK=1 ./zig-out/bin/heaven --http-serve "$port" >"$log" 2>&1 &
server_pid=$!

ready=0
for _ in $(seq 1 60); do
  if curl --silent --show-error --fail "$base/hab" -o /dev/null 2>/dev/null; then
    ready=1
    break
  fi
  if ! kill -0 "$server_pid" 2>/dev/null; then
    cat "$log" >&2
    echo "Heaven HTTP server exited before becoming ready" >&2
    exit 1
  fi
  sleep 1
done
if [[ "$ready" != 1 ]]; then
  cat "$log" >&2
  echo "Heaven HTTP server did not become ready" >&2
  exit 1
fi

check_page() {
  local path="$1"
  local expected="$2"
  local body
  body="$(curl --silent --show-error --fail "$base$path")"
  if [[ "$body" != *"$expected"* ]]; then
    echo "Unexpected response for $path; expected marker: $expected" >&2
    printf '%s\n' "$body" >&2
    exit 1
  fi
  printf 'HTTP OK %s\n' "$path"
}

check_page /hab "HEAVEN VISION (Hab)"
check_page /hab/ide "HEAVEN STUDIO"
check_page /hab/repl "Heaven REPL"
check_page /hab/dashboard "Heaven Dashboard"
check_page /hab/docs "HEAVEN DOCS"

check_page /hab/ide?cache=studio-e2e "HEAVEN STUDIO"

missing_body="$(mktemp)"
missing_status="$(curl --silent --show-error -o "$missing_body" -w '%{http_code}' "$base/hab/not-a-route")"
if [[ "$missing_status" != "404" || "$(cat "$missing_body")" != "not found" ]]; then
  echo "Unknown Hab route must return HTTP 404, got $missing_status" >&2
  cat "$missing_body" >&2
  rm -f "$missing_body"
  exit 1
fi
rm -f "$missing_body"
printf 'HTTP OK unknown Hab route (404)\n'

headers="$(curl --silent --show-error --fail -D - "$base/common.css" -o /dev/null)"
if [[ "$headers" != *"200"* || "$headers" != *"text/css"* ]]; then
  echo "Static CSS response has an unexpected status or content type" >&2
  printf '%s\n' "$headers" >&2
  exit 1
fi
printf 'HTTP OK /common.css (text/css)\n'

for path in '/..%2f..%2fetc%2fpasswd' '/%2e%2e/%2e%2e/etc/passwd' '/../etc/passwd' '/hab/../common.css' '/common.css/../../src/main.zig' '/build.zig'; do
  traversal_body="$(mktemp)"
  traversal_status="$(curl --silent --show-error --path-as-is -o "$traversal_body" -w '%{http_code}' "$base$path")"
  if [[ "$traversal_status" != "404" || "$(cat "$traversal_body")" != "not found" ]]; then
    echo "Non-allowlisted path must return HTTP 404: $path (got $traversal_status)" >&2
    cat "$traversal_body" >&2
    rm -f "$traversal_body"
    exit 1
  fi
  rm -f "$traversal_body"
done
printf 'HTTP OK static path traversal and non-allowlisted path rejection\\n'

api_get="$(curl --silent --show-error --fail "$base/api/test")"
if [[ -n "$api_get" ]]; then
  echo "Unexpected /api/test GET response body: $api_get" >&2
  exit 1
fi
printf 'HTTP OK /api/test GET (empty body)\n'

api_post="$(curl --silent --show-error --fail -X POST --data 'studio-e2e-payload' "$base/api/test")"
if [[ "$api_post" != "studio-e2e-payload" ]]; then
  echo "Unexpected /api/test POST response: $api_post" >&2
  exit 1
fi
printf 'HTTP OK /api/test POST body echo\n'

HEAVEN_STUDIO_BASE_URL="$base" node tests/web/studio_browser_smoke.mjs
