# Design — closures échappantes et thunks (`delay`/`force`) en MIR

Statut : **C1 implémentée** (2026-12-08, closures échappantes, 4 moteurs) ; C2 (thunks) et C3 restent à faire. Proposition initiale du 2026-12-03. Suite de A2a v0 (closures statiques, PARTIEL).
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

## 4. Thunks (`delay e` / `force t`)

`delay e` = closure à 0 argument **plus** état mémoïsé :
`[TAG_THUNK, state, fidx_or_value, ncaps, caps…]`, `state ∈ {0 pending, 1 forced, 2 forcing}`.
`force` : state 1 → renvoie la valeur ; state 0 → state := 2, évalue, stocke, state := 1 ;
state 2 (re-entrance) → `@abort` (trou noir, échec bruyant ; l'interpréteur divergerait).

**Point dur — `force` d'une non-thunk.** L'interpréteur AST fait `force x = x` si `x` n'est pas un
thunk (`engine_expr.zig:2068`). En MIR les valeurs sont des i64 non typés : décider « thunk ou
entier ≥ 4096 ? » exige le même test de pointeur que `is_str` (unsound). Proposition :
**MIR n'accepte `force` que si l'argument est statiquement un thunk** (résultat direct de `delay`, ou
paramètre/champ dont tous les sites d'écriture sont des `delay`). Sinon `UnsupportedExpr`. Hypothèse **non vérifiée** : les 15
fonctions concernées (`core/stream.hvn`, …) respectent cette discipline (`rest` toujours issu d'un `delay`) ;
à confirmer par une analyse des sites d'écriture avant C2.
Divergence assumée et documentée : `force` d'une valeur non-thunk reste réservé à l'interpréteur AST.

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
