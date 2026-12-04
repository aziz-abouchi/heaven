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
        alloc, load_at, store_at,   -- heap (2026-10-30)
        call_user, extern_call,
    }

## 6 builtins heap

    -- pair(a, b) = alloc(16) + store_at(0, a) + store_at(8, b)
    -- fst(p)     = load_at(p, 0)
    -- snd(p)     = load_at(p, 8)
    -- cons/head/tail = alias pair/fst/snd

## État vérifié (2026-12-03)

Le corpus `tests/diff` passe intégralement avec QBE :
**48/48 cas**, comparés à l'interpréteur. Le même corpus passe
également avec l'interpréteur MIR et le backend WASM.

Il couvre notamment arithmétique, closures, motifs, gardes,
multi-clauses, chaînes et opérations mémoire.

## Limites actuelles

- Le support des fonctions multi-clauses et des motifs reste limité
  au sous-ensemble accepté par `precompileUserFns` et `desugarClauses`.
- Les fonctions externes dépendent des symboles disponibles au
  linkage natif.
- Les 48 tests différentiels ne prouvent pas la couverture complète
  du langage ni celle de toutes les bibliothèques standard.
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
