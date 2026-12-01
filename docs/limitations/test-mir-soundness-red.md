# `test_mir_soundness` : 2 tests rouges (2026-12-01)

**Date** : 2026-12-01
**Statut** : ouvert, indépendant de `main-build-red.md` (build réparé)
**Impact** : `zig build test` → exit 1 (2 tests sur 424)

## Tests rouges

1. `test.precompileUserFns — multi-clause entier + clause generale compilee`
   (`test_mir_soundness.zig:119`, `expect()`)
2. `test.evalFunction — gardes vraies et fausses (interpréteur)`
   (`test command failed`)

## Contexte

Trois commits récents interfèrent :

- `b2e6564` — `precompileUserFns` exclut les clauses gardées
  (soundness : ne pas compiler une clause gardée sans appliquer sa garde)
- `15ee66a` — « gardes multi-clauses combinées aux motifs
  (retire l'exclusion de 58c4fd7) »
- `4d54f5c` — `evalMir` utilise `mir_lower.compileRoot` (uniformise les
  chemins interp / QBE / WASM)

Les deux tests rouges portent sur `precompileUserFns` et `evalFunction`
— exactement les deux zones touchées par `15ee66a` et `4d54f5c`. Cause
probable : interaction entre l'exclusion retirée et `evalMir` qui passe
désormais par `mir_lower`.

## Non affecté

- `build.zig` (fixé par nous, commit séparé)
- Tous les commits docs 2026-12-01 (`e39a7d1`, `8031928`, …)
- `test-files` / `test-regression` (exit 0)
- Les magics `expand` / `integrate` / `solve`
- `run-mir` sur programmes sans clauses gardées

## Responsable

Session ayant poussé `15ee66a` / `4d54f5c`. Complexe : soundness MIR des
gardes multi-clauses. Pas à traiter côté docs.

## Lien

- `main-build-red.md` — build.zig (RÉSOLU par notre fix)
- `_mir_let_gap.md` — gap `let` (distinct)
