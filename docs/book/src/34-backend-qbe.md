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
        alloc, load_at, store_at,   -- région bump (2026-12-25)
        call_user, extern_call,
    }

## 6 builtins heap

    -- pair(a, b) = alloc(16) + store_at(0, a) + store_at(8, b)
    -- fst(p)     = load_at(p, 0)
    -- snd(p)     = load_at(p, 8)
    -- cons/head/tail = alias pair/fst/snd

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

## Région mémoire native — état (2026-12-25)

La PR #45 est fusionnée après CI verte. Le backend QBE remplace les
allocations d'objets individuelles par une région BSS statique de
16 MiB, alignée sur 16 octets. `$__bump` contrôle les tailles
négatives, les débordements et la capacité avant d'avancer le curseur.
`__raw_free` est un no-op ; la région vit jusqu'à la fin du processus.
En cas d'épuisement, le backend émet `hlt`, terminateur dépendant de
la cible, sans appeler `abort` ni `malloc/free`.

Cette région n'est pas encore sûre pour des allocations concurrentes
d'acteurs : son curseur est global au processus. Elle n'est pas remise
à zéro par fonction, tâche, continuation ou acteur. La limite de 16 MiB
est fixe. Les benchmarks mémoire doivent être refaits sur les programmes
qui allouent ; la CI valide la correction du chemin, pas ses performances.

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
