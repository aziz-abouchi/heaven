#!/usr/bin/env bash
set -u
H=./zig-out/bin/heaven
P=0; F=0

# Liste des tests WASM connus non supportés
WASM_UNSUPPORTED=""

# Si un argument est fourni, exécute seulement ce test
if [ $# -eq 1 ]; then
  SINGLE="$1"
  if [ -f "tests/diff/$SINGLE.hvn" ]; then
    for f in "tests/diff/$SINGLE.hvn"; do
      n=$(basename "$f" .hvn)
      echo "=== Test : $n ==="
      a=$(HEAVEN_NO_LEAK_CHECK=1 timeout 10 "$H" run "$f" 2>&1 | grep -vE 'error\(gpa\)|Unable to print|MEMORY LEAK|Memory clean|✓ clause enregistrée|^$')
      echo "$a"
      echo "---"
    done
    exit 0
  else
    echo "Fichier introuvable : tests/diff/$SINGLE.hvn"
    exit 1
  fi
fi

# Sinon, exécute TOUS les tests (comme avant)
for f in tests/diff/*.hvn; do
  n=$(basename "$f" .hvn)
  printf '%s' "$n: "
  
  a=$(HEAVEN_NO_LEAK_CHECK=1 timeout 10 "$H" run "$f" 2>&1 | grep -vE 'error\(gpa\)|Unable to print|MEMORY LEAK|Memory clean|✓ clause enregistrée|^$')
  if [ ! -f "tests/diff/$n.hvn.expected" ]; then
    echo "SKIP (pas de .expected)"
    continue
  fi
  exp=$(cat "tests/diff/$n.hvn.expected")
  if [ "$a" = "$exp" ]; then
    echo "OK"
    P=$((P+1))
  else
    echo "FAIL"
    echo ">>> Obtenu :"
    echo "$a"
    echo ">>> Attendu :"
    echo "$exp"
    F=$((F+1))
  fi
done

echo -e "\nRésultat : Passé=$P Échoué=$F"
