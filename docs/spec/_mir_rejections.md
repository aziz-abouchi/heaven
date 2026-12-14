# MIR — pourquoi des fonctions sont refusées (classification)

**Date** : 2026-12-14
**Base** : `main` à `91ea572`.
**Méthode** : instrumentation temporaire (non livrée) de `reachableEligible`, de
`compileReachableUserFn` et de `pruneOrphanCallers`, puis `--diff-mir-file` sur
tous les `tests/*.hvn`. Chaque événement `UndefinedFunction` (un appel exécuté vers une
fonction absente de `fn_defs`) est rattaché à la fonction **racine** du rejet : celle qui a
été refusée en premier, et non celles retirées ensuite par `pruneOrphanCallers`.

## Résultat

172 événements `UndefinedFunction` (352 au commit `c2db012`, avant les motifs imbriqués).

| Part | Cause racine | Fonctions principales |
|---|---|---|
| 66 % (113) | motif `cons` / `pair` | `trace_from_parts`, `cell_val`, `pick_task`, `L.incr_used`, `cata` |
| 14 % (24) | échec de `compileExpr` | `run_strat_once`, `T.now_sec`, `T.now_ms`, `R.rand_os_linux`, `p1` |
| 8 % (13) | motif symbole nu non variable (`A`, `B`) | `bdivmod_bl`, `bmul_l` |
| 6 % (10) | motif `BPos` avec sous-motif inéligible | `badd_signed` |
| 4 % (7) | fonction absente du moteur ou jamais tentée | `lens_snd`, `lens_fst` |
| 2 % (3) | motif `some` avec sous-motif inéligible | `ana_step` |
| 2 % (2) | `Add`, `MkKernelQ` | `run_eval`, `K.kernel_q_current` |

Les rejets par motif `BPos`, `some`, `Add`, `MkKernelQ` viennent, d'après le diagnostic
(`ctor-ok-arity-but-sub-bad`), d'un sous-motif inéligible ; la nature exacte du sous-motif n'a
pas été relevée pour chaque cas (le plus fréquent est un `cons` imbriqué).

## Cause dominante : `cons` et `pair`

`isBuiltinHeapCtor("cons" | "pair")` (`src/core/mir/types.zig`) garde ces deux noms sur la
disposition builtin **sans tag** (champs aux offsets 0 et 8), pour éviter la régression
`c880598` (`head (cons 42 …)` lisait le tag). La construction suit cette disposition, mais le
filtrage la refuse : `naryCtorPatternAt` renvoie `null` pour ces noms. Toute fonction de la
bibliothèque standard qui filtre sur `cons` (`head`, `tail`, `length`, `null`, `last`,
`uncons`, …) est donc refusée, puis ses appelants en cascade (`pruneOrphanCallers`).

Pistes (décision de conception, non implémentées) :

1. **Filtrage sans tag** pour `cons` et `pair` : test `valeur >= 4096` (pointeur) puis champs
   aux offsets 0 et 8 ; `nil` reste testé comme constructeur d'arité 0. Cohérent avec la
   construction actuelle ; demande de vérifier la représentation de `nil`.
2. **Unifier la disposition** : `cons` et `pair` deviennent des constructeurs ADT avec tag, et
   `head`, `tail`, `fst`, `snd` lisent aux offsets 8 et 16. Plus uniforme, mais touche les
   trois backends et la régression `c880598`.

## Autres constats

- **Divergences : 11** (3 au commit `c2db012`). Toutes du même type, `mir 0` contre `ast 1` :
  l'égalité `=` sur des valeurs du tas compare des adresses (`eq_cons`, `eq_mk_self`,
  `check_A`…). C'est la même cause que les 3 divergences précédentes, rendue visible par les
  fonctions nouvellement compilées. À traiter avant d'élargir encore le MIR.
- **Plantage 1 (corrigé)** : `fn f(a, b) = a` faisait paniquer l'interpréteur MIR
  (`index out of bounds`) : la trame était dimensionnée d'après les seuls registres référencés
  par des instructions, pas d'après les paramètres. Corrigé par `pushFrameMin`, test
  `tests/diff/64-unused-param.hvn` et test unitaire.
- **Plantage 2 (non corrigé)** : `tests/test_lsp.hvn`, exception de protection générale dans
  `cstr` (`interp.zig`) : une valeur entière non nulle supérieure à 4096 est prise pour un
  pointeur de chaîne. `ptrOf` ne peut rejeter que les valeurs < 4096 ; sans typage des valeurs
  MIR, la détection complète n'est pas possible.
- **TCO de l'interpréteur** : l'appel terminal n'est reconnu que si l'appel est la dernière
  instruction d'un bloc dont le terminateur est `ret` de ce même registre. Un appel terminal
  placé sous un `if` (fusion par `phi`) n'est pas reconnu : `count 100000` atteint une
  profondeur de pile de 100 002 dans l'interpréteur MIR. La spec de benchmark indique que
  QBE et WASM transforment ces auto-appels terminaux en boucle : les profondeurs de pile ne
  sont donc pas comparables entre l'interpréteur et les backends sur cette forme.
