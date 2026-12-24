#!/usr/bin/env bash
# Le détecteur de fuites (actif par défaut) ne doit rien signaler sur les
# définitions `fn` redéfinies. Régression : evalFnDef dupliquait le nom à chaque redéfinition.
set -u
BIN="${HEAVEN_BIN:-zig-out/bin/heaven}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
printf 'fn f(x) = x + 1\nfn f(x) = x + 2\nfn f(x) = x + 3\n(f 1)\n' > "$T/a.hvn"
out=$(env -u HEAVEN_NO_LEAK_CHECK "$BIN" --eval-file "$T/a.hvn" 2>&1)
if echo "$out" | grep -q 'leaked'; then echo "FAIL leak_guard"; echo "$out" | head -5; exit 1; fi
echo "$out" | grep -q '^4$' || { echo "FAIL leak_guard: valeur attendue 4"; echo "$out" | head -3; exit 1; }
# Explicit zero must re-enable the GPA leak check, not disable it merely
# because the environment variable exists.
out_zero=$(HEAVEN_NO_LEAK_CHECK=0 "$BIN" --eval-file "$T/a.hvn" 2>&1)
echo "$out_zero" | grep -q 'Memory clean: No leaks detected.' || {
  echo "FAIL leak_guard: value 0 did not re-enable the GPA"; echo "$out_zero" | head -8; exit 1;
}
# A truthy value retains the documented fast allocator mode.
out_one=$(HEAVEN_NO_LEAK_CHECK=1 "$BIN" --eval-file "$T/a.hvn" 2>&1)
if echo "$out_one" | grep -q 'Memory clean: No leaks detected.'; then
  echo "FAIL leak_guard: value 1 unexpectedly ran the GPA leak check"; echo "$out_one" | head -8; exit 1;
fi
# Reproduce the historical DebugAllocator crash path (compile-qbe / 02-fib).
# retain_metadata=false is expected to make this stable while keeping GPA checks.
for i in $(seq 1 20); do
  out_qbe=$(HEAVEN_NO_LEAK_CHECK=0 "$BIN" compile-qbe tests/diff/02-fib.hvn -o "$T/fib-$i" 2>&1) || {
    echo "FAIL leak_guard: compile-qbe run $i failed"; echo "$out_qbe" | tail -12; exit 1;
  }
  if echo "$out_qbe" | grep -q 'MEMORY LEAK DETECTED'; then
    echo "FAIL leak_guard: leak reported on compile-qbe run $i"; echo "$out_qbe" | tail -12; exit 1;
  fi
done
echo "leak_guard OK"
