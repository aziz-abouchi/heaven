#!/usr/bin/env bash
set -u

H=./zig-out/bin/heaven
QBE_OK=0; QBE_FAIL=0; QBE_SKIP=0
RUN_OK=0; RUN_FAIL=0
MIR_OK=0; MIR_FAIL=0
WASM_OK=0; WASM_FAIL=0; WASM_SKIP=0
BASE_FAIL=0

# QBE natif produit un executable ELF/Mach-O, pas du PE/COFF.
# SKIP_QBE=1 force le skip ; SKIP_QBE=0 force la tentative.
QBE_DISABLED=0
if [ "${SKIP_QBE:-auto}" = "1" ]; then QBE_DISABLED=1; fi
if [ "${SKIP_QBE:-auto}" = "auto" ]; then
    case "$(uname -s 2>/dev/null || echo unknown)" in
        MINGW*|MSYS*|CYGWIN*) QBE_DISABLED=1 ;;
    esac
fi

# Liste explicite des cas WASM volontairement exclus.
# 73-stdio-output, 76-raw-syscall3 : appels systeme (raw_syscall), pas de cible WASM.
WASM_UNSUPPORTED="73-stdio-output 76-raw-syscall3"

shopt -s nullglob
all_files=(tests/diff/*.hvn)
selected_files=()

if [ "$#" -eq 0 ]; then
    selected_files=("${all_files[@]}")
else
    for f in "${all_files[@]}"; do
        n=$(basename "$f" .hvn)
        for selector in "$@"; do
            if [[ "$n" == "$selector" || "$n" == "$selector"-* ]]; then
                selected_files+=("$f")
                break
            fi
        done
    done
    if [ "${#selected_files[@]}" -eq 0 ]; then
        echo "ERREUR: aucun test ne correspond à : $*" >&2
        exit 2
    fi
fi

filter_output() {
    printf '%s\n' "$1" | grep -vE "$2" || true
}

for f in "${selected_files[@]}"; do
    n=$(basename "$f" .hvn)

    # Reference AST privee : elle n'est plus exposee par la commande publique run.
    a_raw=$(HEAVEN_NO_LEAK_CHECK=1 timeout 10 "$H" --eval-file "$f" 2>&1)
    a_rc=$?
    a=$(filter_output "$a_raw" 'error.ArityMismatch|✓ clause enregistrée|error(gpa)|Unable to print|MEMORY LEAK|Memory clean|^()$|^$')
    a_norm=$(printf '%s\n' "$a" | sed 's/^true$/1/; s/^false$/0/')
    if [ "$a_rc" -ne 0 ]; then
        echo "FAIL $n: interpreteur AST oracle exit=$a_rc"
        BASE_FAIL=$((BASE_FAIL+1))
    fi

    # Commande publique : run doit utiliser le meme MIR que run-mir.
    run_raw=$(HEAVEN_NO_LEAK_CHECK=1 timeout 30 "$H" run "$f" 2>&1)
    run_rc=$?
    run_out=$(filter_output "$run_raw" '✓ clause enregistrée|Memory clean')
    run_norm=$(printf '%s\n' "$run_out" | sed '/^$/d; s/^true$/1/; s/^false$/0/')
    if [ "$run_rc" -eq 0 ] && [ "$a_norm" = "$run_norm" ]; then
        RUN_OK=$((RUN_OK+1))
    else
        echo "FAIL $n: run (MIR) exit=$run_rc ast='$a_norm' run='$run_norm'"
        RUN_FAIL=$((RUN_FAIL+1))
    fi

    rm -f "/tmp/$n.q" "/tmp/$n.wat"

    if [ "$QBE_DISABLED" = "1" ]; then
        echo "SKIP $n (qbe desactive)"
        QBE_SKIP=$((QBE_SKIP+1))
    else
        "$H" compile-qbe "$f" -o "/tmp/$n.q" >/dev/null 2>&1
        qbe_compile_rc=$?
        if [ "$qbe_compile_rc" -ne 0 ] || [ ! -x "/tmp/$n.q" ]; then
            b="QBE_COMPILE_FAIL(exit=$qbe_compile_rc)"
        else
            b_raw=$(timeout 5 "/tmp/$n.q" 2>/dev/null)
            b=$(filter_output "$b_raw" 'Memory clean|^\(\)$|^$')
        fi
        if [ "$a_norm" = "$b" ]; then
            echo "OK  $n"
            QBE_OK=$((QBE_OK+1))
        else
            echo "FAIL $n: i='$a' q='$b'"
            QBE_FAIL=$((QBE_FAIL+1))
        fi
    fi

    # Interpreteur MIR (E1).
    m_raw=$(timeout 30 "$H" run-mir "$f" 2>/dev/null)
    mir_rc=$?
    if [ "$mir_rc" -ne 0 ]; then
        m="MIR_EXIT_$mir_rc"
    else
        m=$(filter_output "$m_raw" '✓ clause enregistrée|Memory clean|^\(\)$|^$')
    fi
    if [ "$run_norm" = "$m" ] && [ "$mir_rc" -eq 0 ]; then
        echo "  OK run-mir alias"
        MIR_OK=$((MIR_OK+1))
    else
        echo "  FAIL run-mir alias: run='$run_norm' alias='$m'"
        MIR_FAIL=$((MIR_FAIL+1))
    fi

    # Backend WASM.
    if case " $WASM_UNSUPPORTED " in *" $n "*) true;; *) false;; esac; then
        echo "  SKIP wasm: $n declare non supporte"
        WASM_SKIP=$((WASM_SKIP+1))
    elif ! command -v wasmtime >/dev/null 2>&1; then
        if [ "${REQUIRE_WASM:-0}" = "1" ]; then
            echo "  FAIL wasm: wasmtime requis mais absent"
            WASM_FAIL=$((WASM_FAIL+1))
        else
            echo "  SKIP wasm: wasmtime absent"
            WASM_SKIP=$((WASM_SKIP+1))
        fi
    else
        "$H" compile-wasm "$f" -o "/tmp/$n.wat" >/dev/null 2>&1
        wasm_compile_rc=$?
        if [ "$wasm_compile_rc" -ne 0 ] || [ ! -f "/tmp/$n.wat" ]; then
            echo "  FAIL wasm: compilation echouee (exit=$wasm_compile_rc)"
            WASM_FAIL=$((WASM_FAIL+1))
        else
            c_raw=$(timeout 5 wasmtime --invoke main "/tmp/$n.wat" 2>/dev/null)
            wasm_rc=$?
            c=$(filter_output "$c_raw" '✓ clause enregistrée|Memory clean|^\(\)$|^$')
            c_norm=$(printf '%s\n' "$c" | sed 's/^true$/1/; s/^false$/0/')
            if [ "$wasm_rc" -eq 0 ] && [ "$a_norm" = "$c_norm" ]; then
                echo "  OK wasm"
                WASM_OK=$((WASM_OK+1))
            else
                echo "  FAIL wasm: i='$a' w='$c' (exit=$wasm_rc)"
                WASM_FAIL=$((WASM_FAIL+1))
            fi
        fi
    fi
done

echo ""
echo "RESULT:"
echo "  QBE : OK=$QBE_OK FAIL=$QBE_FAIL SKIP=$QBE_SKIP"
echo "  RUN : OK=$RUN_OK FAIL=$RUN_FAIL"
echo "  MIR alias: OK=$MIR_OK FAIL=$MIR_FAIL"
echo "  WASM: OK=$WASM_OK FAIL=$WASM_FAIL SKIP=$WASM_SKIP"
echo "  INTERPRETEUR: FAIL=$BASE_FAIL"

TOTAL_FAIL=$((QBE_FAIL + RUN_FAIL + MIR_FAIL + WASM_FAIL + BASE_FAIL))
echo "  TOTAL_FAIL=$TOTAL_FAIL"
exit "$TOTAL_FAIL"
)
    run_norm=$(printf '%s\\n' "$run_out" | sed 's/^true$/1/; s/^false$/0/')
    if [ "$run_rc" -eq 0 ] && [ "$a_norm" = "$run_norm" ]; then
        RUN_OK=$((RUN_OK+1))
    else
        echo "FAIL $n: run (MIR) exit=$run_rc ast='$a_norm' run='$run_norm'"
        RUN_FAIL=$((RUN_FAIL+1))
    fi

    rm -f "/tmp/$n.q" "/tmp/$n.wat"

    # QBE : le code de retour natif porte la valeur ; comparer stdout.
    if [ "$QBE_DISABLED" = "1" ]; then
        echo "SKIP $n (qbe desactive)"
        QBE_SKIP=$((QBE_SKIP+1))
    else
        "$H" compile-qbe "$f" -o "/tmp/$n.q" >/dev/null 2>&1
        qbe_compile_rc=$?
        if [ "$qbe_compile_rc" -ne 0 ] || [ ! -x "/tmp/$n.q" ]; then
            b="QBE_COMPILE_FAIL(exit=$qbe_compile_rc)"
        else
            b_raw=$(timeout 5 "/tmp/$n.q" 2>/dev/null)
            b=$(filter_output "$b_raw" 'Memory clean|^\(\)$|^$')
        fi
        if [ "$a_norm" = "$b" ]; then
            echo "OK  $n"
            QBE_OK=$((QBE_OK+1))
        else
            echo "FAIL $n: i='$a' q='$b'"
            QBE_FAIL=$((QBE_FAIL+1))
        fi
    fi

    # Interpreteur MIR (E1).
    m_raw=$(timeout 30 "$H" run-mir "$f" 2>/dev/null)
    mir_rc=$?
    if [ "$mir_rc" -ne 0 ]; then
        m="MIR_EXIT_$mir_rc"
    else
        m=$(filter_output "$m_raw" '✓ clause enregistrée|Memory clean|^\(\)$|^$')
    fi
    if [ "$a_norm" = "$m" ] && [ "$mir_rc" -eq 0 ]; then
        echo "  OK mir"
        MIR_OK=$((MIR_OK+1))
    else
        echo "  FAIL mir: i='$a' m='$m'"
        MIR_FAIL=$((MIR_FAIL+1))
    fi

    # Backend WASM.
    if case " $WASM_UNSUPPORTED " in *" $n "*) true;; *) false;; esac; then
        echo "  SKIP wasm: $n declare non supporte"
        WASM_SKIP=$((WASM_SKIP+1))
    elif ! command -v wasmtime >/dev/null 2>&1; then
        if [ "${REQUIRE_WASM:-0}" = "1" ]; then
            echo "  FAIL wasm: wasmtime requis mais absent"
            WASM_FAIL=$((WASM_FAIL+1))
        else
            echo "  SKIP wasm: wasmtime absent"
            WASM_SKIP=$((WASM_SKIP+1))
        fi
    else
        "$H" compile-wasm "$f" -o "/tmp/$n.wat" >/dev/null 2>&1
        wasm_compile_rc=$?
        if [ "$wasm_compile_rc" -ne 0 ] || [ ! -f "/tmp/$n.wat" ]; then
            echo "  FAIL wasm: compilation echouee (exit=$wasm_compile_rc)"
            WASM_FAIL=$((WASM_FAIL+1))
        else
            c_raw=$(timeout 5 wasmtime --invoke main "/tmp/$n.wat" 2>/dev/null)
            wasm_rc=$?
            c=$(filter_output "$c_raw" '✓ clause enregistrée|Memory clean|^\(\)$|^$')
            c_norm=$(printf '%s\n' "$c" | sed 's/^true$/1/; s/^false$/0/')
            if [ "$wasm_rc" -eq 0 ] && [ "$a_norm" = "$c_norm" ]; then
                echo "  OK wasm"
                WASM_OK=$((WASM_OK+1))
            else
                echo "  FAIL wasm: i='$a' w='$c' (exit=$wasm_rc)"
                WASM_FAIL=$((WASM_FAIL+1))
            fi
        fi
    fi
done

echo ""
echo "RESULT:"
echo "  QBE : OK=$QBE_OK FAIL=$QBE_FAIL SKIP=$QBE_SKIP"
echo "  RUN : OK=$RUN_OK FAIL=$RUN_FAIL"
echo "  MIR alias: OK=$MIR_OK FAIL=$MIR_FAIL"
echo "  WASM: OK=$WASM_OK FAIL=$WASM_FAIL SKIP=$WASM_SKIP"
echo "  INTERPRETEUR: FAIL=$BASE_FAIL"

TOTAL_FAIL=$((QBE_FAIL + RUN_FAIL + MIR_FAIL + WASM_FAIL + BASE_FAIL))
echo "  TOTAL_FAIL=$TOTAL_FAIL"
exit "$TOTAL_FAIL"
