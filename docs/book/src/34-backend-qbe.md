# Backend QBE — Compilation native

> Du MIR à QBE IL, puis binaire natif via qbe-1.3.

## Pipeline

    Source.hvn → parse → Core AST
      → lowerRec → MIR (Instr)
      → precompileUserFns (fns user en fn_defs)
      → compileExpr (body) → MirFunction
      → mir_qbe.emitQbe → SSA QBE (prog.ssa)
      → qbe-1.3/prog.ssa → prog.s → cc → binaire natif

## Émetteur QBE écrit en Heaven — Thin Bridge en cours

La PR [#1068](https://github.com/aziz-abouchi/heaven/pull/1068) vise à déplacer
la logique d'émission QBE dans `src/selfhost/compiler/mir_extended_v4.hvn`.
Le module Zig `mir_to_heaven.zig` sert d'adaptateur : il construit les valeurs
ADT Heaven correspondant au MIR, puis l'évaluation appelle `emit_fn`.

Ce découpage est volontairement transitoire : Zig peut encore fournir
l'amorçage et l'adaptation des données, mais la logique de traduction doit
appartenir à Heaven. Les arités ADT et la fidélité structurelle sont des
invariants stricts ; une valeur incorrecte doit être rejetée avec un diagnostic
précis, jamais réparée silencieusement.

**État de la PR au 2026-12-31 :** le test E2E a révélé
`error.ArityMismatch`. L'inspection a identifié `mkMirFn), qui construisait
l'ADT `MirFn` avec un seul argument au lieu de ses trois champs et encodait
certains champs `String` comme symboles. Le commit `eb817da3` corrige ces
constructions et utilise l'égalité structurelle ; son résultat reste à vérifier.
Le run CI observé sur `1661eca` échoue avant les tests pendant la compilation
WASM freestanding. Les correctifs `b12d77d` et `eb817da3` n'ont pas encore
de validation CI sur le HEAD actuel. Le pont n'est donc pas déclaré
fonctionnel ou fusionnable.

Contrat détaillé : [Thin Bridge MIR → Heaven → QBE](../../spec/_thin_bridge_mir_qbe.md).

## Opcodes MIR

    Instr = union(enum) {
        const_int, add, sub, mul, div,
        cmp_lt, cmp_eq,
        jump, branch, ret, phi,
        load, store,
        alloc, load_at, store_at,   -- région bump BSS (2026-12-25)
        call_user, extern_call,
    }

## Allocation mémoire — région bump (2026-12-25)

Le backend émet une région BSS statique de 16 MiB (`$__heaven_data`) et un curseur global (`$__heaven_data_top`). `__bump` :

- normalise une taille nulle à un octet ;
- rejette les tailles négatives ;
- aligne chaque réservation sur 16 octets ;
- contrôle le débordement arithmétique et la capacité avant d'avancer le curseur ;
- termine explicitement en cas d'épuisement (`hlt` dans l'IL QBE émis).

`__raw_alloc` passe par cette région et `__raw_free` est un no-op : la récupération se fait par durée de vie de région, pas par libération individuelle. La région est globale au processus, fixe et non thread-safe ; elle n'est pas encore partitionnée par acteur/tâche.

    -- pair(a, b) = alloc(16) + store_at(0, a) + store_at(8, b)
    -- fst(p)     = load_at(p, 0)
    -- snd(p)     = load_at(p, 8)
    -- cons/head/tail = alias pair/fst/snd

Voir aussi `docs/spec/_memory_regions.md` pour le contrat commun aux backends.

## État vérifié (2026-12-11)

Le corpus `tests/diff` passe intégralement avec QBE :
**70/70 fixtures**, sans skip. Les mêmes 70 fixtures passent avec
l'interpréteur MIR et le backend WASM/Wasmtime. L'interpréteur AST
de référence ne présente aucun échec.

Le corpus couvre notamment arithmétique, closures, thunks, motifs
de constructeurs imbriqués, gardes, multi-clauses, chaînes et
opérations mémoire. La fixture `65-deep-nested-pattern` vérifie
notamment une fonction à une seule clause avec un motif de
constructeurs imbriqué sur trois niveaux.

## Limites actuelles

- Les fonctions utilisateur ne sont compilables que dans le
  sous-ensemble accepté par la précompilation des fonctions atteignables
  et par `desugarClauses`. Les motifs de constructeurs sont traités
  récursivement jusqu'à une profondeur maximale de 8 niveaux.
- Les fonctions externes dépendent des symboles disponibles au
  linkage natif.
- Les 70 tests différentiels valident le corpus actuel ; ils ne prouvent
  ni la couverture complète du langage ni celle de toutes les
  bibliothèques standard.
- `range` et les benchmarks qui en dépendent doivent être vérifiés
  séparément.

## Référence

`docs/spec/_runtime_gaps.md` § compile-qbe.

## Mises à jour 2026-10-30 (soir) — selfhost

Voir [ch. 39 selfhosting](39-selfhosting.md). Résumé :

- `main = EXPR` compilé (avant : expression nue seulement)
- `const_str` : strings littérales émises via `data $str_N`
- `@puts`, `@printf`, `@getenv`, `@strcmp` (extern_call glibc)
- `@argv N` natif, wrapper `l $main(l argc, l argv)` (ABI SysV)
- Wrapper `ret %r` : exit code = valeur de dispatch
- `bin/heaven.hvn` V0.6 : dispatch CLI via `@strcmp` + `if`

Pièges connus (non résolus) : [G.25](G-pieges.md) multi-clauses,
[G.33](G-pieges.md) `@argv` fn user, [G.34](G-pieges.md)
`@strcmp` fn user.


## Campagne GREEN & FAST #96 (2026-12-30)

La campagne #96 mesure le tree `10a91b52a6d7ea1bcd6229de2ad68d5b82018bbd` (merge commit synthétique `80da8985...`, PR #950), sur Azure Linux 7.0.0-1020-azure, 4 CPU visibles. QBE 1.3 est identifié par SHA-256 dans l'artefact. 101 échantillons effectifs par implémentation, 3 warmups exclus, 4 000 bootstrap resamples. Les sorties sont conformes et le manifeste de checksums est valide.

| Charge | Heaven | C | Zig |
|---|---:|---:|---:|
| Somme des carrés | 4,7170 ms | 2,6298 ms | 2,6826 ms |
| Accès mémoire | 8,1281 ms | 7,0481 ms | 5,9538 ms |
| Fibonacci | 7,9957 ms | 4,7907 ms | 4,8071 ms |

![GREEN & FAST campaign 96](images/49-green-fast-campaign-96.svg)

L'IL SSA confirme les accès mémoire inline sans callsites `__peek_int64`/`__poke_int64` dans `memory_touch`. Cela établit la transformation structurelle, pas son gain causal. La campagne #96 n'est pas appariée à #86 (hôtes différents) et ne doit pas servir à inférer une progression. Voir le [rapport complet](../../benchmarks/green-fast-2026-12-30-campaign-96.md) pour les intervalles, métriques, provenance et limites.
