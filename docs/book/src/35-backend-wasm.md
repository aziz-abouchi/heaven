# Backend WASM — État partiel

> `compile-wasm` émet du `.wat`, converti via `wat2wasm`, exécuté
> via `wasmtime`.

## Pipeline

    Source.hvn → parse → Core AST
      → lowerRec → MIR → compileExpr
      → mir_wat.emitWat → .wat
      → wat2wasm → .wasm
      → wasmtime → exécution

## État vérifié (2026-12-03)

Le corpus `tests/diff` passe intégralement avec Wasmtime :
**48/48 cas**, comparés à l'interpréteur et à l'interpréteur MIR.
Cela couvre notamment arithmétique, closures, motifs, gardes,
multi-clauses, chaînes et opérations mémoire.

Le backend `mir_wat.zig` prend actuellement en charge :
- arithmétique, comparaisons, conditions et appels utilisateur précompilés ;
- `alloc`, `load_at`, `store_at` et croissance de mémoire (`memory.grow`) ;
- plusieurs primitives chaînes/mémoire : `strcmp`, `strlen`,
  `__streq`, `__strcat`, `__int_to_string`, `__peek_byte`,
  `__poke_byte`, `__peek_int64`, `__poke_int64`, `__memset`.

## Limites actuelles

- Un `call_user` absent de `fn_defs` est rejeté avec
  `error.UnsupportedCall` : aucun stub silencieux.
- Les externes non implémentés dans le backend émettent `unreachable`
  et provoquent un trap à l'exécution. Les E/S WASI ne sont pas
  branchées par ce chemin.
- Les multi-clauses et motifs ne sont pris en charge que dans le
  sous-ensemble accepté par `precompileUserFns` et `desugarClauses`.
- Les 48 tests différentiels ne constituent pas une preuve de
  couverture complète du langage.

## Travaux restants

1. Étendre et documenter précisément le sous-ensemble de fonctions,
   motifs et gardes compilables en MIR.
2. Brancher les appels d'E/S sur une interface WASI explicite.
3. Étendre les tests différentiels aux constructions non couvertes.
4. Distinguer le chemin `compile-wasm` (module WASM exécuté par
   Wasmtime) du binaire autonome WASI et de son point d'entrée `_start`.

## Mise à jour 2026-10-30 — WASI build débloqué

Tag `wasm-wasi-v1`. Stub `armPreemptTimer` ajouté dans
`src/platform/wasm32_wasi.zig` :

    pub fn armPreemptTimer(_: ?*const fn (i32) callconv(.c) void) void {}

Résultat : `zig build -Dtarget=wasm32-wasi` passe (binaire produit).
Reste à valider côté runtime (wasmtime, WASI preview1).

Cette validation du build WASI ne valide pas le runtime WASI. Elle est distincte des 48 tests de `compile-wasm` exécutés avec Wasmtime.

Voir aussi [ch. 39 selfhosting](39-selfhosting.md) pour l'état du self-hosting.
