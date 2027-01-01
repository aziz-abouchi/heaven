#!/usr/bin/env bash
# Bound compiler subprocesses and reject incomplete output artifacts.
: "${DIFF_COMPILE_TIMEOUT:=30}"

diff_compile_timeout_valid() {
    [[ "$DIFF_COMPILE_TIMEOUT" =~ ^[1-9][0-9]*$ ]] && command -v timeout >/dev/null 2>&1
}

# Usage: diff_compile_backend LABEL OUTPUT executable|file COMMAND [ARG...]
# Returns 0 on success, 124 on timeout, 1 on compiler failure, 2 on invalid
# configuration/usage, and 3 when the compiler exits successfully without output.
diff_compile_backend() {
    local label="$1" output="$2" kind="$3" rc
    shift 3
    if ! diff_compile_timeout_valid || [[ "$kind" != executable && "$kind" != file ]] || [[ "$#" -eq 0 ]]; then
        echo "DIFF $label: invalid timeout, artifact kind, or compiler command" >&2
        rm -f -- "$output"
        return 2
    fi
    rm -f -- "$output"
    timeout --signal=TERM --kill-after=2s "$DIFF_COMPILE_TIMEOUT" "$@" >/dev/null 2>&1
    rc=$?
    if [[ "$rc" -eq 124 || "$rc" -eq 137 ]]; then
        echo "DIFF $label: compilation timed out after ${DIFF_COMPILE_TIMEOUT}s" >&2
        rm -f -- "$output"
        return 124
    fi
    if [[ "$rc" -ne 0 ]]; then
        echo "DIFF $label: compiler failed (exit=$rc)" >&2
        rm -f -- "$output"
        return 1
    fi
    if [[ "$kind" == executable && ( ! -x "$output" || ! -s "$output" ) ]] || [[ "$kind" == file && ( ! -f "$output" || ! -s "$output" ) ]]; then
        echo "DIFF $label: compiler produced no usable $kind artifact" >&2
        rm -f -- "$output"
        return 3
    fi
    return 0
}

# Usage: diff_run_bounded SECONDS COMMAND [ARG...]
# Bound generated-program execution as well as compiler subprocesses. GNU
# timeout escalates TERM to KILL after a short grace period.
diff_run_bounded() {
    local budget="$1" rc
    shift
    if [[ ! "$budget" =~ ^[1-9][0-9]*$ ]] || [[ "$#" -eq 0 ]] || ! command -v timeout >/dev/null 2>&1; then
        echo "DIFF execution: invalid budget or command" >&2
        return 2
    fi
    timeout --signal=TERM --kill-after=2s "$budget" "$@"
    rc=$?
    if [[ "$rc" -eq 124 || "$rc" -eq 137 ]]; then
        return 124
    fi
    return "$rc"
}
