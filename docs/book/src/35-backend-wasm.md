# Backend WASM — État partiel

> `compile-wasm` émet du `.wat`, converti via `wat2wasm`, exécuté
> via `wasmtime`.

## Pipeline

    Source.hvn → parse → Core AST
      → lowerRec → MIR → compileExpr
      → mir_wat.emitWat → .wat
      → wat2wasm → .wasm
      → wasmtime → exécution

## État vérifié (2026-12-11)

Le corpus `tests/diff` passe intégralement avec Wasmtime :
**70/70 fixtures**, sans skip. Les mêmes 70 fixtures passent sur
l'interpréteur MIR et QBE ; l'interpréteur AST de référence ne
présente aucun échec.

Cela couvre notamment arithmétique, closures, thunks, motifs de
constructeurs imbriqués, gardes, multi-clauses, chaînes et opérations
mémoire. La fixture `65-deep-nested-pattern` vérifie une fonction
à une seule clause avec un motif de constructeurs sur trois niveaux.

Le backend `mir_wat.zig` prend actuellement en charge :
- arithmétique, comparaisons, conditions et appels utilisateur précompilés ;
- `alloc`, `load_at`, `store_at` ; région bump globale à l'instance, avec `__bump`/`__raw_alloc`, alignement 8 octets et croissance par pages via `memory.grow` ; `__raw_free` est un no-op ;
- plusieurs primitives chaînes/mémoire : `strcmp`, `strlen`,
  `__streq`, `__strcat`, `__int_to_string`, `__peek_byte`,
  `__poke_byte`, `__peek_int64`, `__poke_int64`, `__memset`.

## Modèle mémoire actuel

Le backend WASM possédait déjà ce bump allocator avant les migrations récentes de QBE et de l'interpréteur MIR. Il utilise la mémoire linéaire comme région d'objets, avec un sommet global `$region_top`. Les allocations ne sont pas libérées individuellement et il n'existe pas encore de rewind/reset par portée, tâche ou acteur. `memory.grow` étend la capacité physique de la mémoire linéaire ; il ne constitue pas un mécanisme de reclamation.

Ce modèle évite un allocateur d'objets généraliste et tout GC, mais ne doit pas être présenté comme un modèle d'ownership complet. Les régions isolées, transferts et preuves de non-échappement restent à construire.

## Limites actuelles

- Un `call_user` absent de `fn_defs` est rejeté avec
  `error.UnsupportedCall` : aucun stub silencieux.
- Les externes non implémentés dans le backend émettent `unreachable`
  et provoquent un trap à l'exécution. Les E/S WASI ne sont pas
  branchées par ce chemin.
- Les fonctions utilisateur ne sont compilables que dans le
  sous-ensemble accepté par la précompilation des fonctions atteignables
  et par `desugarClauses`. Les motifs de constructeurs sont traités
  récursivement jusqu'à une profondeur maximale de 8 niveaux.
- Les 70 tests différentiels valident le corpus actuel ; ils ne
  constituent pas une preuve de couverture complète du langage.

## Travaux restants

1. Étendre les tests et documenter les constructions qui restent
   hors du sous-ensemble de fonctions, motifs et gardes compilables en MIR.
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
