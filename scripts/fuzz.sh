#!/usr/bin/env bash
set -euo pipefail

echo "[fuzzez] Build du compilateur Heaven..."
zig build

echo "[fuzzez] Lancement du fuzzer..."
./zig-out/bin/fuzzez --duration=3600 --seed=auto
