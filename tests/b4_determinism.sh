#!/usr/bin/env bash
# B4 : Test de déterminisme byte-for-byte après strip
# Vérifie que le compilateur Heaven produit du code exécutable déterministe

set -e

echo "=== Test B4 : Déterminisme des binaires QBE ==="

# Utiliser un fichier de test connu pour compiler correctement sur les 4 moteurs
TEST_FILE="tests/diff/02-fib.hvn"

# Compiler 3 fois
./zig-out/bin/heaven compile-qbe "$TEST_FILE" -o /tmp/b4_bin1 2>&1 | grep -v "Memory clean" | grep -v "compileExpr failed"
./zig-out/bin/heaven compile-qbe "$TEST_FILE" -o /tmp/b4_bin2 2>&1 | grep -v "Memory clean" | grep -v "compileExpr failed"
./zig-out/bin/heaven compile-qbe "$TEST_FILE" -o /tmp/b4_bin3 2>&1 | grep -v "Memory clean" | grep -v "compileExpr failed"

# Strip les binaires pour retirer les métadonnées non déterministes (timestamps GCC, debug symbols)
cp /tmp/b4_bin1 /tmp/b4_bin1_stripped
cp /tmp/b4_bin2 /tmp/b4_bin2_stripped
cp /tmp/b4_bin3 /tmp/b4_bin3_stripped
strip /tmp/b4_bin1_stripped /tmp/b4_bin2_stripped /tmp/b4_bin3_stripped 2>/dev/null

# Comparer byte-for-byte
if cmp -s /tmp/b4_bin1_stripped /tmp/b4_bin2_stripped && cmp -s /tmp/b4_bin2_stripped /tmp/b4_bin3_stripped; then
    echo "✅ B4 PASS : Binaires déterministes (après strip)"
    exit 0
else
    echo "❌ B4 FAIL : Binaires non déterministes"
    exit 1
fi
