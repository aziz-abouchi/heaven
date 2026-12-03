# `test_mir_soundness` : RÉSOLU (2026-12-03)

**Date** : 2026-12-01 (ouverture) → 2026-12-03 (résolution)
**Statut** : ✅ RÉSOLU par `fe89e8f` (revert thunks/call_indirect + restauration `canDesugarClauses`)
**Impact** : `zig build test` exit 1 (2 tests / 424) → exit 0

## Vérification (2026-12-03)

    $ zig build test
    exit=0

Aucun `error` / `FAIL`, uniquement des sorties attendues sur stderr :

- `[QBE] UnsupportedCall: caller=<root>, missing=<synthetic>` — test dédié, attendu
- `[TCO] before fusion: even(10) = 1` / `[TCO] after fusion: even(10) = 1` — test TCO, attendu
- `[FAC] fac(5) = 120` — test TCO, attendu
- `--> ArityMismatch: attendu 1, reçu 2` — test de gestion d'erreur, attendu

## Cause racine

Les deux tests rouges (`test.precompileUserFns`, `test.evalFunction`) venaient
de l'interaction entre `15ee66a` (gardes multi-clauses) et `4d54f5c`
(`evalMir` → `mir_lower`). Le commit `fe89e8f` a reverti le code
`thunk/call_indirect` introduit en `c5b5c90` et restauré `canDesugarClauses`,
ce qui débloque les deux tests.

## Voir aussi

- `main-build-resolved.md` — build.zig (RÉSOLU)
- `_mir_let_gap.md` — gap `let` (distinct, toujours ouvert)
