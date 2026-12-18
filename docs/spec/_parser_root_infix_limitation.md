# Limitation parseur — infixe dans arguments de formes speciales

**Date** : 2026-12-18
**Statut** : ouvert (contourne dans test 74)

Le parseur reconnait l'infixe (`*`, `+`) au niveau racine (`tests/diff/68-root-infix.hvn` OK),
mais pas dans un argument de forme speciale (`seq`, `block`). Test 74 contient un contournement.

## Repro

    (seq 0 ((eval_expr (Add (Num 6) (Num 7))) * 100 + 1))
    Attendu: 1301 — Obtenu: UnsupportedExpr

## Fix

Etendre le root-infix aux arguments des formes speciales imbriquees.

## Voir aussi

- `tests/diff/68-root-infix.hvn` — cas qui marche
- `tests/diff/69-seq-block.hvn` — seq/block sur une ligne
- `tests/diff/74-qualified-list-free-shadow.hvn` — contournement
