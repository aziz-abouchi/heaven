#!/bin/bash
for f in tests/*.hvn; do
    echo "=== Running $f ==="
    zig build run -- --run-test "$f"
done
