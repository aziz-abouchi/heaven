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
- Les fonctions utilisateur ne sont compilables que dans le
  sous-ensemble accepté par la précompilation des fonctions atteignables
  et par `desugarClauses`. Les motifs de constructeurs sont traités
  récursivement jusqu'à une profondeur maximale de 8 niveaux.
- Les 70 tests différentiels valident le corpus actuel ; ils ne
  constituent pas une preuve de couverture complète du langage.

## Région mémoire WASM — mise à jour (2026-12-25)

Le backend possédait déjà un bump allocator dans sa mémoire linéaire.
La PR #46 ne crée donc pas un second allocateur : elle centralise
désormais toutes les réservations dynamiques MIR dans `$__bump`,
avec curseur `$region_top`.

- alignement de 8 octets et normalisation des allocations de taille zéro ;
- calculs de taille, d'adresse et de pages en i64 avant réduction en wasm32 ;
- rejet des tailles négatives, débordements et adresses hors espace wasm32 ;
- croissance par le nombre exact de pages nécessaires ;
- trap explicite si `memory.grow` échoue ;
- `__raw_free` reste un no-op : région monotone à durée de vie de l'instance.

Un test Wasmtime franchit la première page mémoire (allocation de 70 000
octets) et vérifie aussi l'allocation de taille zéro. La CI valide
également les gardes de négativité, débordement et échec de croissance.

Il n'existe pas de plafond fixe de 16 MiB côté WASM : la limite est
l'espace d'adressage wasm32 et les limites de l'embedder. Cette région
n'est pas réinitialisée par fonction, tâche, acteur ou continuation.
Elle n'est pas encore une preuve de propriété/escape analysis.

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
