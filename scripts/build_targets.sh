#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="${1:?usage: build_targets.sh REPOSITORY_ROOT}"
cd "$ROOT_DIR"

NATIVE_CACHE_DIR="$ROOT_DIR/.zig-cache/native-build"
WASM_CACHE_DIR="$ROOT_DIR/.zig-cache/wasm-build"
NATIVE_GLOBAL_CACHE_DIR="$ROOT_DIR/.zig-cache/global/native"
WASM_GLOBAL_CACHE_DIR="$ROOT_DIR/.zig-cache/global/wasm"
NATIVE_PREFIX="$ROOT_DIR/zig-out"
WASM_PREFIX="$ROOT_DIR/.zig-cache/wasm-out"

mkdir -p "$NATIVE_CACHE_DIR" "$WASM_CACHE_DIR" \
    "$NATIVE_GLOBAL_CACHE_DIR" "$WASM_GLOBAL_CACHE_DIR"

build_native() {
    echo "[FORGE:native] Compilation ReleaseFast..."
    zig build \
        --cache-dir "$NATIVE_CACHE_DIR" \
        --global-cache-dir "$NATIVE_GLOBAL_CACHE_DIR" \
        --prefix "$NATIVE_PREFIX" \
        -Doptimize=ReleaseFast
}

build_wasm() {
    echo "[FORGE:wasm] Compilation ReleaseSmall..."
    zig build \
        --cache-dir "$WASM_CACHE_DIR" \
        --global-cache-dir "$WASM_GLOBAL_CACHE_DIR" \
        --prefix "$WASM_PREFIX" \
        -Dtarget=wasm32-freestanding \
        -Doptimize=ReleaseSmall
}

should_parallelize() {
    local cpus=1 memory_bytes=0
    cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"

    if [[ -r /proc/meminfo ]]; then
        local available_kib
        available_kib="$(awk '/^MemAvailable:/ { print $2; exit }' /proc/meminfo)"
        if [[ "$available_kib" =~ ^[0-9]+$ ]]; then
            memory_bytes=$((available_kib * 1024))
        fi
    elif command -v sysctl >/dev/null 2>&1; then
        memory_bytes="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
    fi

    [[ "$cpus" =~ ^[0-9]+$ ]] || cpus=1
    [[ "$memory_bytes" =~ ^[0-9]+$ ]] || memory_bytes=0
    (( cpus >= 4 && memory_bytes >= 8 * 1024 * 1024 * 1024 ))
}

parallel_mode="${HEAVEN_PARALLEL_BUILDS:-auto}"
case "$parallel_mode" in
    1) parallel_enabled=1 ;;
    0) parallel_enabled=0 ;;
    auto)
        if should_parallelize; then parallel_enabled=1; else parallel_enabled=0; fi
        ;;
    *)
        echo "[FORGE] HEAVEN_PARALLEL_BUILDS must be auto, 0, or 1 (got '$parallel_mode')." >&2
        exit 2
        ;;
esac

wasm_enabled=1
if [[ "${HEAVEN_NO_WASM:-0}" == "1" ]]; then
    wasm_enabled=0
fi

if (( wasm_enabled )); then
    if (( parallel_enabled )); then
        echo "[FORGE] Native and WASM builds in parallel (isolated caches and prefixes)."
        (
            set -o pipefail
            build_wasm 2>&1 | sed 's/^/[wasm] /'
        ) &
        wasm_pid=$!
        (
            set -o pipefail
            build_native 2>&1 | sed 's/^/[native] /'
        ) &
        native_pid=$!

        set +e
        wait "$wasm_pid"
        wasm_status=$?
        wait "$native_pid"
        native_status=$?
        set -e

        if (( wasm_status != 0 || native_status != 0 )); then
            echo "[FORGE] Parallel build failed (wasm=$wasm_status native=$native_status)." >&2
            exit 1
        fi
    else
        echo "[FORGE] Sequential builds (resource budget or explicit setting)."
        build_wasm
        build_native
    fi

    wasm_artifact="$WASM_PREFIX/bin/heaven-freestanding.wasm"
    if [[ ! -s "$wasm_artifact" ]]; then
        echo "[FORGE] Missing or empty WASM artifact: $wasm_artifact" >&2
        exit 1
    fi
    # Preserve the long-standing ABI-check artifact path while keeping
    # the actual WASM build isolated from the native Zig prefix.
    mkdir -p "$NATIVE_PREFIX/bin"
    cp "$wasm_artifact" "$NATIVE_PREFIX/bin/heaven-freestanding.wasm"
    cp "$wasm_artifact" src/vessel/public/heaven.wasm
    mkdir -p site/repl
    cp "$wasm_artifact" site/repl/heaven.wasm
else
    echo "[FORGE] WASM disabled (HEAVEN_NO_WASM=1)."
    build_native
fi

echo "[FORGE] Tests..."
zig build test \
    --cache-dir "$NATIVE_CACHE_DIR" \
    --global-cache-dir "$NATIVE_GLOBAL_CACHE_DIR" \
    --prefix "$NATIVE_PREFIX"
