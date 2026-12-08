# Design — closures échappantes et thunks (`delay`/`force`) en MIR

Statut : **C1 (closures échappantes) et C2 (thunks) implémentées** (2026-12-08, 4 moteurs). C3 = mesure : 19 → 3 fonctions stdlib refusées, toutes par décision (`spawn`, `tell`, `is_str`). Proposition initiale du 2026-12-03. Suite de A2a v0 (closures statiques, PARTIEL).
Règle d'architecture inchangée : MIR reste l'unique chemin d'exécution ; pas d'évaluateur parallèle.
Règle de soundness : jamais de valeur inventée — non supporté → rejet explicite ou échec bruyant.

## 1. Pourquoi (mesuré)

19 fonctions stdlib sont refusées par MIR : 15 closures échappantes / thunks, 3 concurrence
(`tell`/`strat`/`spawn`), 1 `is_str` (rejet explicite, validé). Exemples : `until p f x`
(`f` paramètre appelé), `stream_map f (Cons x rest) = Cons (f x) (delay …)`.

## 2. Ce qui a échoué en `c5b5c90` (à ne pas refaire)

1. L'id de symbole servait de pointeur de fonction → saut vers une adresse arbitraire (QBE : segfault rc 139).
2. L'environnement du thunk était aliasé, pas copié → valeurs changeantes après coup.
3. WAT : `call_indirect => UnsupportedCall` cassait `compile-wasm` pour tout programme.
4. `emitThunkForce` fuyait (allocation sans libération).
5. Aucune fixture multi-backend ; les 4 moteurs n'étaient pas d'accord.

## 3. Représentation unique (identique dans les 4 moteurs)

**Fonction first-class** = indice dans une table globale de fonctions `ftab` (ordre déterministe des
`fn_defs`), pas une adresse : même valeur en interp MIR, QBE et WASM.

**Closure** = bloc tas `[fidx, arity, ncaps, cap0, cap1, …]` (mots de 8 octets). Captures copiées
(immuables, comme A2a). Une fonction top-level utilisée comme valeur = closure à 0 capture.

**Convention d'appel closure-convertie** : la fonction lifted prend `(env, params…)` ; les captures
sont lues par `load_at env, 24 + 8*i`. Les closures statiques de A2a (captures en paramètres
supplémentaires) restent sur leur chemin direct `call_user` (optimisation, comportement identique).

**Appel indirect** `call_indirect dest, closure, args` : lire `arity`, **trap si `arity ≠ nargs`**
(jamais d'appel mal formé), lire `fidx`, appeler `ftab[fidx](closure, args…)`.

| Moteur | Réalisation |
|---|---|
| run-mir | `ftab` = tableau d'index → `MirFunction` ; même contrôle d'arité |
| QBE | `data $__ftab = { l $f12, l $f13, … }`, `loadl` puis `call %p(l env, …)` |
| WAT | `(table N funcref)` + `(elem …)`, un type `$sigK` par arité, `call_indirect (type $sigK)` |

Invariant pointeur : bloc tas ⇒ valeur ≥ 4096 (cohérent avec les ADT natifs).

## 4. Thunks (`delay`/`force`) — **implémentés (C2, 2026-12-08)**

`delay e` = closure à 0 paramètre dans un bloc tas `[état, valeur, fidx, arité=0, ncaps, caps…]`.
La **référence** de thunk est `adresse | (0x5A5A << 48)`. `force v` teste `v >> 48 == 0x5A5A` **sans lire
la mémoire** : sinon c'est l'identité (comme `force x = x` de l'interpréteur AST, `engine_expr.zig`).
État : 0 en attente, 1 forcé (valeur en +8, mémoïsée), 2 en cours ; ré-entrance (trou noir) ⇒ `@abort`.

**Pourquoi ce choix (deux propositions abandonnées, mesurées) :**
1. « `force` seulement sur un argument statiquement thunk » : irréalisable. `rest` est un champ de
   `Cons` ; sans types, aucune analyse ne prouve que tous ses sites d'écriture sont des `delay`
   (`stream_take_step` construit un `Cons` à queue stricte).
2. « thunk reconnu par un mot magique lu en mémoire » : planterait sur `force` d'un entier ≥ 4096.
   Or `core/std/loadtest.hvn` fait `(force (fn state))` sur des **résultats entiers**.

**Risque résiduel assumé :** un entier dont les 16 bits hauts valent 0x5A5A (fenêtre ≈ 2,8e14 à
partir de 6,5e18) serait pris pour un thunk et déréférencé (échec bruyant la plupart du temps, valeur
fausse en théorie). Hypothèse : adresses utilisateur < 2^48. Un thunk comme résultat final du
programme est rejeté (`UnsupportedExpr`).

## 5. Mémoire

Pas de GC. Closures/thunks sont alloués via `raw_alloc` et **fuient** en v1 (WAT : `raw_free` est
déjà un no-op ; QBE : malloc sans free, comme les ADT). `leak_guard.sh` mesure l'allocateur du
compilateur, pas le programme compilé. À documenter dans `_claims_vs_reality.md`, à traiter avec la
politique mémoire globale (hors périmètre).

## 6. Plan en tranches (chacune verte avant la suivante)

- **C1** `call_indirect` + `ftab` dans types/interp/QBE/WAT ; closure comme valeur (lambda échappante
  et fonction top-level comme valeur) ; contrôle d'arité. Fixtures diff : `until` (paramètre fonction
  appelé), `compose`, closure renvoyée, closure dans une paire ; reject : arité fausse (trap), closure
  comparée par `=`.
- **C2** thunks `delay`/`force` avec mémoïsation ; fixtures : mémoïsation observable (compteur via
  heap), `stream_take` de `stream_iterate`, trou noir → mort bruyante.
- **C3** débloquer les 15 fonctions stdlib ; mesurer le nombre refusé avant/après (estimation non mesurée : 19 → 4).
- Critère de sortie de chaque tranche : tests/diff 4 moteurs, `reject.sh`, selfhost lexer/parser,
  depth/leak guards, `zig build test`, `test-regression`, `test-files`.

## 7. Décisions à valider

1. Indice de table (proposé) plutôt qu'adresse de fonction : valeur identique entre moteurs.
2. `force` restreint aux arguments statiquement thunks (proposé) vs. tag de type global (change la
   représentation générale des valeurs — refusé jusqu'ici).
3. Fuite mémoire acceptée en v1.
4. Arité fausse = trap (proposé) plutôt qu'application partielle.

Hors périmètre : concurrence (`tell`/`strat`/`spawn`), application partielle/curryfication dynamique,
closures mutables.
