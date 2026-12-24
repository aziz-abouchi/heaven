#!/bin/bash
# tests.sh — lance tous les tests/*.hvn + smoke des backends.
#
# Mode rapide par défaut pour la suite complète. Le GPA est toujours
# testé explicitement par tests/leak_guard.sh ; retain_metadata=false
# a supprimé le panic DebugAllocator historique.
# Pour exécuter toute la suite avec le GPA :
#     HEAVEN_NO_LEAK_CHECK=0 bash tests.sh
NO_LEAK="${HEAVEN_NO_LEAK_CHECK:-1}"
export HEAVEN_NO_LEAK_CHECK="$NO_LEAK"
if [ "$NO_LEAK" = "1" ]; then
    echo "[tests.sh] leak check desactive (HEAVEN_NO_LEAK_CHECK=1)"
fi

rm -fr zig-out .zig-cache
zig build || exit 1

echo ""
echo "===== core/test_suite.hvn ====="
zig-out/bin/heaven --run-test core/test_suite.hvn 2>&1 | tail -8

echo ""
echo "===== tests/*.hvn ====="
for f in tests/*.hvn; do
  echo "===== $f ====="
  zig-out/bin/heaven --run-test "$f" 2>&1 | grep -E "Total: [0-9]+ / [0-9]+" | tail -1
done

echo ""
echo "===== scripts/smoke.sh (backends QBE + WASM) ====="
bash scripts/smoke.sh

exit $?
