#!/usr/bin/env bash
# E1 — différentiel AST / MIR sur les instructions de tests/*.hvn.
# Mesure seulement (n'échoue jamais sur un écart). Un fichier = un
# sous-processus : un crash est compté, il n'arrête pas la mesure.
# Usage : tests/diff-mir.sh [dossier=tests] [binaire=zig-out/bin/heaven]
D="${1:-tests}"; H="${2:-zig-out/bin/heaven}"
OUT=$(mktemp)
for f in "$D"/*.hvn; do
    HEAVEN_NO_LEAK_CHECK=1 timeout 60 "$H" --diff-mir-file "$f" 2>&1 | grep -o 'DIFF [A-Z][A-Za-z:._-]* |.*' >> "$OUT"
    rc=${PIPESTATUS[0]}
    [ "$rc" -ne 0 ] && echo "DIFF CRASH:rc=$rc | $(basename "$f") | -" >> "$OUT"
done
echo "== résumé par classe"
awk '{print $2}' "$OUT" | sed 's/:.*//' | sort | uniq -c | sort -rn
echo "== non-supporté MIR par raison"
grep '^DIFF UNSUP' "$OUT" | sed 's/^DIFF UNSUP:\([^|]*\)|.*/\1/' | sort | uniq -c | sort -rn | head -25
echo "== DIVERGE"
grep -E '^DIFF (DIVERGE|CRASH)' "$OUT"
[ -n "$DIFF_MIR_KEEP" ] && cp "$OUT" "$DIFF_MIR_KEEP"
rm -f "$OUT"
