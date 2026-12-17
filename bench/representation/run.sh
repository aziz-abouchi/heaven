#!/usr/bin/env bash
# Mesures de representation (chantier A0). Usage :
#   bash bench/representation/run.sh [chemin/vers/heaven] [etiquette-du-build]
# Pour des chiffres exploitables, utiliser un build optimise :
#   zig build -Dnetwork=false -Doptimize=ReleaseFast -p /tmp/heaven-rel
#   bash bench/representation/run.sh /tmp/heaven-rel/bin/heaven ReleaseFast
# Ecrit bench/representation/results.md et results.json. Toutes les mesures lancent
# heaven depuis la racine du depot (core/std est resolu relativement au repertoire courant).
set -euo pipefail
cd "$(dirname "$0")/../.."
H="${1:-zig-out/bin/heaven}"
LABEL="${2:-Debug}"
exec python3 bench/representation/measure.py --heaven "$H" --label "$LABEL"
