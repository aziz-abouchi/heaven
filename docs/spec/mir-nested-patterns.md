# Motifs constructeurs imbriqués dans le MIR

**Date :** 2026-11-30
**Statut :** Implémenté — Stable
**Version :** Langage Heaven v1.1

## Vue d'ensemble
Le MIR accepte des motifs constructeurs imbriqués sur plusieurs niveaux.

## Spécification
Profondeur maximale : `MAX_PATTERN_DEPTH = 8`
- Variable, littéral : tout niveau autorisé
- Sous-constructeur : jusqu'à 8 niveaux
- Au-delà : erreur `PatternTooDeep`

## Ordre d'évaluation
1. Test pointeur → 2. Test tag → 3. Liaison champs → 4. Récursion

## Limitation connue
Les clauses avec garde ne sont pas précompilées ; elles passent par l'interpréteur.

## Implémentation
Dans `naryCtorPatternAt`, passage de `false` à `true` en appel récursif.

## Tests
- `tests/diff/21-nested_deep.hvn` — profondeur d'arbre à 2 niveaux
