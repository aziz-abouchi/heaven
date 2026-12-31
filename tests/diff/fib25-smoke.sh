#!/usr/bin/env bash
set -euo pipefail

H=./zig-out/bin/heaven
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

run_value=$(HEAVEN_NO_LEAK_CHECK=1 timeout 30 "$H" run examples/fib.hvn 2>&1 | grep -E '^[0-9]+$' | tail -n 1)
if [ "$run_value" != "75025" ]; then
    echo "FAIL: heaven run fib(25) expected 75025, got '$run_value'" >&2
    exit 1
fi

alias_value=$(HEAVEN_NO_LEAK_CHECK=1 timeout 30 "$H" run-mir examples/fib.hvn 2>&1 | grep -E '^[0-9]+$' | tail -n 1)
if [ "$alias_value" != "$run_value" ]; then
    echo "FAIL: run-mir compatibility alias differs from run: '$alias_value' != '$run_value'" >&2
    exit 1
fi

"$H" compile-qbe examples/fib.hvn -o "$tmp_dir/fib" >/dev/null
qbe_value=$(timeout 10 "$tmp_dir/fib" 2>&1 | grep -E '^[0-9]+$' | tail -n 1)
if [ "$qbe_value" != "$run_value" ]; then
    echo "FAIL: QBE fib(25) expected '$run_value', got '$qbe_value'" >&2
    exit 1
fi

echo "PASS: run, run-mir alias and QBE fib(25) = $run_value"
