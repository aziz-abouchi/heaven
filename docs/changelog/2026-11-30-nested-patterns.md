# 2026-11-30 — Motifs constructeurs à imbrication profonde

## Résumé
Le MIR supporte maintenant les constructeurs imbriqués sur plusieurs niveaux.

## Nouveautés
- `Node (Leaf 1) (Node (Leaf 2) (Leaf 3))` compilé avec succès
- `MAX_PATTERN_DEPTH = 8`
- Test : `21-nested_deep.hvn`

## Changement
`src/core/mir.zig` ligne 670 : `false` → `true` dans appel récursif

## Limitation
Fonctions multi-clauses avec gardes : non précompilées pour l'instant.

## Commit
b1ae874
