# Quickchecker — design

**Date** : 2026-10-27
**Statut** : v1 livrée ; v2 implémentée dans la PR #272, validation CI sur le HEAD courant en attente.

## V1 — Property-based testing minimaliste

`core/std/quickcheck.hvn` fournit :

- `next seed` : PRNG pur (Lehmer MINSTD, a=16807, m=2^31-1).
- `gen_int seed` : entier dans [0, 2^31-2].
- `gen_bool seed` : Bool.
- `gen_range lo hi seed` : entier dans [lo, hi].
- `check prop gen n` : exécute `prop` sur `n` valeurs générées.

Aucune ligne Zig. Déterministe (seed initial = 1). Reproductible.

## Exemple

    test "x + 0 = x":
      (check (lambda x -> (= (+ x 0) x)) (lambda s -> (gen_int s)) 100) == true

## Limites v1

- Pas de shrinking : en cas d'échec, `check` retourne `false`, sans
  dire quelle valeur a échoué.
- Seed non configurable : `check` démarre toujours à 1.
- Pas d'intégration avec les lois (`tests/test_laws.hvn`).
- PRNG Lehmer : suffisant pour du test, pas pour la crypto.

## V2 — livrée dans la PR #272

- `check_seed` permet de fixer explicitement la seed ; les seeds valides sont dans `[1, 2^31-2]`.
- `check_report` retourne `(success, Option((index, (seed, contre_exemple))))`.
- Le shrinking est piloté par un shrinker pur fourni par l'utilisateur et un budget global de candidats.
- La réduction est locale à l'ordre des candidats et au budget : elle ne garantit pas un minimum global.
- Le PRNG Lehmer reste réservé aux tests et ne doit pas servir à la cryptographie.

## Lien avec Smocker

Même philosophie : 100% Heaven, minimal, honnête sur les limites,
v2 planifiée comme chantier séparé. Voir `docs/spec/_smocker.md`.
