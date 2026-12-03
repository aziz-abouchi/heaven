# `origin/main` rouge : `runtime.zig` importe `mir_lower` sans dep module

**Date** : 2026-12-01
**Statut** : RÉSOLU (build.zig patché localement, commit séparé)
**Impact** : build cassé → build OK, `test-mir-soundness-resolved.md` aussi résolu (voir ce fichier)

## Symptôme

    $ zig build test
    src/core/commands/runtime.zig:9:27: error:
      no module named 'mir_lower' available within module 'runtime_ops'

## Commit coupable

`4d54f5c` — « MIR — Utiliser mir_lower dans evalMir pour uniformiser les
chemins » (2026-12-01 19:09).

A ajouté `const mir_lower = @import("mir_lower");` dans
`src/core/commands/runtime.zig` (+25/-17) **sans** ajouter `mir_lower`
aux dépendances du module `runtime_ops` dans `build.zig`.

## Fix appliqué

`build.zig` : création de `mir_lower_mod` (root `src/commands/mir_lower.zig`)
+ `.imports` de `runtime_ops` étendus avec
`.{ .name = "mir_lower", .module = mir_lower_mod }`.

Commit : `fix(build): mir_lower_mod + import runtime_ops` (local, à pousser).

## Ce qui reste rouge

`test_mir_soundness` — 2 tests, cf. `test-mir-soundness-red.md`.
Indépendant du build.zig (soundness MIR gardes multi-clauses).

## Ce qui n'est PAS affecté

Tous les commits docs 2026-12-01 (`e39a7d1`, `8031928`, `9a11c77`,
`778cecc`, `a8b1753`) — aucun n'est en cause.
