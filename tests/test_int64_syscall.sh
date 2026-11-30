#!/usr/bin/env bash
# peek_int64 / poke_int64 / raw_syscall6 hors suite diff : interp = run-mir = QBE.
# Complete tests/diff/37-int64-heap.hvn pour la jambe MIR et raw_syscall6,
# qui n'a pas d'equivalent WASM (pas de syscall freestanding) : en WASM le
# prelude reste un trap honnete (mir_wat n'emet pas __raw_syscall6).
# Filtres stderr calques sur tests/diff/run.sh (les traces [MIR precompile]
# des fonctions du prelude vont sur stderr et ne participent pas au diff).
set -u
BIN="${HEAVEN_BIN:-zig-out/bin/heaven}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0

norm() { grep -vE 'error\(gpa\)|Unable to print|MEMORY LEAK|Memory clean|^\(\)$|^$'; }

check() { # nom source-une-ligne
  n="$1"; src="$2"
  printf '%s\n' "$src" > "$T/$n.hvn"
  i=$(HEAVEN_NO_LEAK_CHECK=1 timeout 10 "$BIN" run "$T/$n.hvn" 2>&1 | norm | tail -1)
  m=$(timeout 10 "$BIN" run-mir "$T/$n.hvn" 2>/dev/null | norm | tail -1)
  q="rejet"
  if timeout 10 "$BIN" compile-qbe "$T/$n.hvn" -o "$T/$n.bin" >/dev/null 2>&1; then
    q=$(timeout 5 "$T/$n.bin" 2>/dev/null | norm | tail -1)
  fi
  if [ "$i" = "$m" ] && [ "$i" = "$q" ]; then echo "OK   $n = $i"; else echo "FAIL $n interp=$i mir=$m qbe=$q"; fail=1; fi
}

# ENOSYS (-38) : syscall inexistant — chemin complet des 7 arguments, et
# contrat noyau (-errno brut) identique sur les trois jambes.
check enosys '(raw_syscall6 999999 0 0 0 0 0 0)'
# write(1, buf, 0) -> 0 : un vrai pointeur (raw_alloc) traverse l'appel, sans
# rien ecrire sur stdout.
check write0 '(raw_syscall6 1 1 (raw_alloc 8) 0 0 0 0)'
# Roundtrip memoire 64 bits (poke_int64 puis peek_int64), toutes les jambes
# y compris WASM cette fois.
printf '%s\n' 'set64 v =
  let p = (raw_alloc 32) in
  let _ = (poke_int64 p 2 v) in
  (peek_int64 p 2)
(+ (set64 4294967296) (set64 (- 0 1)))' > "$T/heap.hvn"
i=$(HEAVEN_NO_LEAK_CHECK=1 timeout 10 "$BIN" run "$T/heap.hvn" 2>&1 | norm | tail -1)
m=$(timeout 10 "$BIN" run-mir "$T/heap.hvn" 2>/dev/null | norm | tail -1)
w="absent (wasmtime introuvable)"
if command -v wasmtime >/dev/null 2>&1; then
  if timeout 10 "$BIN" compile-wasm "$T/heap.hvn" -o "$T/heap.wat" >/dev/null 2>&1 && [ -f "$T/heap.wat" ]; then
    w=$(timeout 5 wasmtime --invoke main "$T/heap.wat" 2>/dev/null | norm | tail -1)
  else
    w="rejet"
  fi
fi
if [ "$i" = "$m" ] && [ "$i" = "$w" ]; then echo "OK   int64-heap = $i (wasm inclus)"; else echo "FAIL int64-heap interp=$i mir=$m wasm=$w"; fail=1; fi

[ $fail = 0 ] && echo "test_int64_syscall OK"; exit $fail
