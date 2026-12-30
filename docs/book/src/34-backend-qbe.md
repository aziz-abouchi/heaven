# Backend QBE — Compilation native

> Du MIR à QBE IL, puis binaire natif via qbe-1.2.

## Pipeline

    Source.hvn → parse → Core AST
      → lowerRec → MIR (Instr)
      → precompileUserFns (fns user en fn_defs)
      → compileExpr (body) → MirFunction
      → mir_qbe.emitQbe → SSA QBE (prog.ssa)
      → qbe-1.2/prog.ssa → prog.s → cc → binaire natif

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


## Intrinsics mémoire i64 : appels helpers et abaissement inline

Le chemin MIR représente historiquement `peek_int64` et `poke_int64` par `.extern_call`. L'émetteur QBE peut traiter ces deux symboles connus comme des intrinsics :

- `peek_int64(p, i)` : `i * 8`, adresse `p + offset`, puis `loadl` ;
- `poke_int64(p, i, v)` : même calcul, puis `storel`, avec résultat unité `0`.

L'ordre d'évaluation des arguments est déjà matérialisé par les registres MIR. L'abaissement inline n'ajoute ni contrôle de borne ni validation de pointeur ; il doit préserver exactement le contrat mémoire existant. Les appels externes génériques ne sont pas concernés et les helpers restent disponibles pour les autres usages.

![Abaissement des intrinsics mémoire i64](images/45-qbe-inline-memory.svg)

Le prototype est suivi dans [#946](https://github.com/aziz-abouchi/heaven/issues/946) et [PR #950](https://github.com/aziz-abouchi/heaven/pull/950). Son statut reste expérimental jusqu'à réussite des tests différentiels, de la CI et d'une campagne appariée. Le fait de supprimer un appel helper dans l'IL n'implique pas automatiquement un gain mesuré dans le binaire final.


Les artefacts GREEN & FAST associés au prototype comprennent l'IL QBE, l'assembleur QBE, le binaire natif et son désassemblage, avec empreintes SHA-256. Cette capture est exécutée hors des mesures chronométrées. Elle permet de vérifier que le chemin helper a bien disparu du code produit, mais ne mesure pas à elle seule le coût dynamique ni l'effet sur la latence.


## Résultat de capture #62

La capture du prototype montre que les fonctions chaudes memory_touch effectuent directement le calcul index × 8 et les opérations load/store. Les callsites ne contiennent plus d'appels aux helpers __peek_int64 et __poke_int64, même si les définitions de ces helpers restent dans le module. Dans l'assembleur natif, les accès utilisent une adresse indexée à échelle 8. Cette observation valide le lowering attendu ; elle ne prouve pas une accélération. Le benchmark #62 n'est pas apparié à #52 et le temps Heaven mémoire est de 6,7952 ms contre 6,7181 ms sur un hôte différent. Voir [rapport #62](../../benchmarks/green-fast-2026-12-30-campaign-62-qbe-prototype.md).


## Conditions booléennes : prolongement de F6

La capture native #62 confirme le constat F6 de `docs/spec/_representation_model.md` : une comparaison peut être matérialisée en booléen 32 bits, étendue à 64 bits, puis retestée avant le branchement. Le même motif apparaît dans Fibonacci et dans les boucles memory_touch.

Une optimisation candidate consiste à émettre directement une comparaison suivie d'un branchement lorsque l'analyse SSA établit que le résultat n'est consommé que par le terminator conditionnel. Si le booléen est stocké, retourné, transmis ou réutilisé comme valeur, le chemin actuel doit être conservé. Cette distinction évite de changer le comportement des usages mixtes.

![Hypothèse de branchement direct QBE](images/46-qbe-direct-branch.svg)

Cette piste est suivie dans [#899](https://github.com/aziz-abouchi/heaven/issues/899). Elle n'est pas encore implémentée. Les tests devront couvrir les comparaisons signées et non signées, les cas limites, les inversions et les usages SSA mixtes, puis établir un résultat apparié sur Fibonacci et memory_touch.


## Limite indépendante : le Typer n'est pas un oracle de correction

Le lowering QBE et les mesures de performance ne valident pas la sûreté du typage. L'audit du Typer legacy relève des règles placeholders et une incohérence entre l'alias de type publié par `core/types.zig` et les opérations de substitution de `compiler/typer.zig`. Les garanties de typage doivent être établies par le checker Core et ses tests, pas déduites de la réussite d'une compilation QBE. Voir la décision OPT-016 et les issues #840, #889 et #907.


## Campagne GREEN & FAST #86 — lecture du code et des mesures

![Médianes de la campagne GREEN & FAST #86](images/47-green-fast-campaign-86.svg)

La campagne #86 est la dernière campagne complète vérifiée dans ce cycle. Elle utilise QBE 1.3 (binaire `vendor/qbe-1.3/qbe`, SHA-256 `157625e36262bbc5f185e8bab131a034f2779460e298e170b8a99c1fdc58f971`). L'en-tête du pipeline historique ci-dessus décrit la version utilisée à la date de sa rédaction ; la version effective d'une campagne doit toujours être lue dans son `toolchain.txt`.

| Charge | Heaven | C | Zig |
|---|---:|---:|---:|
| Somme | 3,5408 ms | 2,4698 ms | 1,4033 ms |
| Mémoire | 5,8158 ms | 5,5943 ms | 4,5759 ms |
| Fibonacci | 7,8023 ms | 3,5210 ms | 3,5349 ms |

La capture SSA vérifiée contient les calculs d'adresse et les opérations `mul`, `add`, `loadl`, `storel` attendus. Aucun callsite vers `__peek_int64` ou `__poke_int64` n'est présent dans `memory_touch.ssa`. Les définitions génériques des helpers peuvent subsister dans le module. Les huit captures de codegen et `toolchain.txt` passent `sha256sum -c SHA256SUMS`.

Cette campagne a 101 mesures effectives, 3 warmups exclus et 4 000 rééchantillonnages bootstrap. Elle confirme le résultat structurel du lowering et sa provenance, pas son gain causal. Le protocole est fresh-process et non apparié baseline/candidate. La comparaison de stratégies diffère également selon les workloads : Heaven est récursif terminal pour la somme, récursif deux passes pour la mémoire, et non terminal récursif pour Fibonacci, alors que C/Zig emploient des boucles.

Le détail complet, les intervalles de confiance, les versions et les limites sont dans le [rapport de campagne #86](../../benchmarks/green-fast-2026-12-30-campaign-86-qbe-provenance.md).