# Backend QBE — Compilation native

> Du MIR à QBE IL, puis binaire natif via qbe-1.3.

## Pipeline

    Source.hvn → parse → Core AST
      → lowerRec → MIR (Instr)
      → precompileUserFns (fns user en fn_defs)
      → compileExpr (body) → MirFunction
      → mir_qbe.emitQbe → SSA QBE (prog.ssa)
      → qbe-1.3/prog.ssa → prog.s → cc → binaire natif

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


## Reprise du lowering mémoire indexé (PR #961)
Le workflow GREEN & FAST est également déclenché par les modifications du backend QBE et des modules MIR concernés. Cette règle évite qu'un changement de code généré échappe à la campagne statistique faute de modification du harness. La campagne #97 est terminée sur le commit `ed086453cb3e437eb6099070f6832c54ed184e27` : Heaven/C = 1,368× sur la somme, 1,181× sur la mémoire et 1,861× sur Fibonacci. Le run #98, déclenché sur le HEAD PR actualisé, reste en cours. Ces mesures ne démontrent aucun gain causal du lowering inline.


Le prototype d'abaissement direct de __peek_int64 et __poke_int64 a été repris sur le main courant dans une branche isolée. La lecture émet un calcul index * 8, une addition à la base puis loadl. L'écriture émet le même calcul, storel, puis matérialise le résultat unité 0. Les appels externes qui ne correspondent pas exactement au nom et à l'arité attendus restent sur le chemin générique.

Cette transformation supprime une indirection d'appel dans l'IL QBE, mais ne constitue pas en soi un gain de performance mesuré. Elle ne renforce pas les garanties de bornage, d'alignement ou de validité des pointeurs. La validation attendue combine tests de génération, différentiel sémantique et benchmark A/B apparié sur le même hôte. Voir PR #961 et le protocole de l'issue #946.


![Abaissement direct des accès mémoire i64 indexés vers QBE](images/50-qbe-indexed-i64-resync.svg)


## Campagne GREEN & FAST #97

| Charge | Heaven | C | C++ | Rust | Zig |
|---|---:|---:|---:|---:|---:|
| Somme des carrés | 3,6930 ms | 2,7000 ms | 2,6364 ms | 2,6684 ms | 2,6930 ms |
| Accès mémoire | 6,9151 ms | 5,8572 ms | 6,8919 ms | 7,0009 ms | 5,9062 ms |
| Fibonacci | 6,8471 ms | 3,6789 ms | 3,6746 ms | 4,7387 ms | 3,6807 ms |

![GREEN & FAST campaign 97](images/51-green-fast-campaign-97.svg)

101 exécutions par implémentation, 3 warmups exclus, ordre randomisé. L'arbre du commit mesuré est propre avant/après. La somme et la mémoire utilisent des stratégies de contrôle différentes ; Fibonacci est la comparaison la plus proche. Voir le [rapport complet](../../benchmarks/green-fast-2026-12-30-campaign-97.md). Aucun gain causal du prototype QBE n'est revendiqué.


## Campagne GREEN & FAST #100

| Charge | Heaven | C | C++ | Rust | Zig |
|---|---:|---:|---:|---:|---:|
| Somme des carrés | 4,8446 ms | 3,8376 ms | 2,8115 ms | 2,7100 ms | 2,8163 ms |
| Accès mémoire | 8,2336 ms | 7,0154 ms | 8,1203 ms | 8,0882 ms | 6,9897 ms |
| Fibonacci | 9,0715 ms | 4,8138 ms | 4,8233 ms | 5,8875 ms | 4,8147 ms |

La campagne #100 a mesuré le commit synthétique `5c89accce11951fffbb8a9d210d74c4758cbc943`, sur AMD EPYC 7763 (4 CPU visibles), avec 101 échantillons, 3 warmups exclus et 4 000 bootstrap resamples. L'arbre était propre avant/après et les sorties conformes. La CI associée est verte. Les campagnes #96/#97 utilisent d'autres hôtes : aucune comparaison temporelle directe n'est valide.

Le résultat ne démontre pas de gain du lowering inline. L'artefact audité ne contient pas de captures SSA/assembleur/désassemblage ; le workflow doit rétablir cette capture avant toute conclusion sur les instructions générées. Voir le [rapport complet](../../benchmarks/green-fast-2026-12-30-campaign-100.md).

![GREEN & FAST campaign 100](images/52-green-fast-campaign-100.svg)


### Preuve du code généré : restauration en cours

Après la lacune constatée sur l'artefact #100, PR #961 réintroduit la capture SSA QBE, assembleur, binaire natif et désassemblage pour Fibonacci et l'accès mémoire, avec empreintes et manifeste vérifié. Un test statique protège la présence de l'étape. Le correctif attend encore une campagne complète sur le HEAD exact ; les captures ne constituent pas une preuve de gain en elles-mêmes.


### Campagne #108 : captures vérifiées

La campagne #108 a confirmé la présence des captures SSA, assembleur QBE, binaire et désassemblage dans l'artefact. Le SSA de `memory_touch` ne contient pas de callsite `__peek_int64` ou `__poke_int64` ; il montre les opérations d'adressage et de chargement/stockage inline. Cette inspection confirme la transformation structurelle, pas un gain causal. Les médianes Heaven/C sont 1,426× pour la somme, 1,232× pour la mémoire et 2,194× pour Fibonacci. Les stratégies de somme et de mémoire diffèrent entre Heaven et les références. L'A/B apparié #946 reste obligatoire. Voir le [rapport complet de la campagne #108](../../benchmarks/green-fast-2026-12-30-campaign-108.md) pour la provenance, les intervalles et les limites.
