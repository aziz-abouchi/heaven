# Store — invariant span_a[0] = func

Pour tout .apply, span_a = [func_id, arg0, arg1, ...] où
func_id == node.payload. Toute itération sur les arguments
doit skip [0].

store.apply(func, args) re-préfixe lui-même le func :
passer [arg0, arg1], pas [func, arg0, arg1].

## Sites corrigés (audit 2026-09-28)

| Fichier | Fonction | Bug |
|---|---|---|
| core/proof_core.zig | substituteVar | func itéré + snapshot pool |
| core/commands/cas.zig | simplifyRec | len==2 jamais matché |
| core/proof_helpers.zig | copyIdBetweenStores | func dupliqué |
| core/egraph_rewriter.zig | validTree | func validé 2x |
| core/simplify_engine.zig | nodeCountCost | func compté 2x |
| codegen/expr_latex.zig | emitExpr | head émis 2x |
| core/diff.zig | printTree | func imprimé 2x |
| core/kernel_bridge.zig | test | apply(plus, [plus, ...]) |

## Sites OK (vérifiés)

- proof_core.zig:112 — branche bind/lambda/relation
- egraph_rewriter.zig:393 — branche relation
- format.zig:113 — branche source_file/block
- elab.zig:1251 — branche lambda/bind

## Legacy (non touché)

src/legacy/codegen/forge_latex.zig:204, 213

## Helper proposé

    pub fn applyArgs(store: *const Store, node: Node) []const Id {
        const all = node.span_a.slice(store.pool.items);
        return if (all.len > 0 and all[0] == node.payload) all[1..] else all;
    }

188 sites utilisent span_a.slice. Migration progressive.

## Effet

5 bugs réels corrigés en une session (même classe). Un helper ou
une assertion dans store.apply éviterait la récidive.

## Invariant mémoire — arguments de Store.apply

`Store.apply(func, args)` doit préserver les arguments avant d'appeler
`reserveSpan`. En effet, `args` peut désigner une slice de `pool.items`,
et `reserveSpan` peut réallouer ce buffer.

Règles d'implémentation :

- En mode debug : snapshot systématique (pile jusqu'à 8 arguments,
  heap au-delà), avec validation des IDs sur une copie mutable.
- En ReleaseFast : détection du chevauchement entre `args` et la mémoire
  utilisée de `pool.items`, quelle que soit l'arité.
- Si les plages ne se chevauchent pas : aucun snapshot intermédiaire ;
  `reserveSpan` est suivi d'une copie directe depuis la slice externe.
- Si les plages se chevauchent : snapshot sur pile jusqu'à 8 arguments,
  heap au-delà, avant toute réservation susceptible de réallouer le pool.

Le chemin ReleaseFast courant ne copie donc pas les petites slices externes
sur la pile par défaut. La copie de protection est conditionnelle à un alias
réel du pool ; les invariants de sûreté restent identiques.

Les snapshots doivent préserver les données sans modifier la slice
fournie par l'appelant.

Tests associés dans `src/core/expr.zig` :

- arguments provenant directement du pool, avec réallocation forcée ;
- application avec plus de huit arguments, vérifiant le chemin heap.

Cette protection évite une lecture après réallocation et conserve un
chemin rapide pour les grandes slices externes.


## Chemin rapide ReleaseFast — 2026-12-25

La détection d'alias est désormais commune à toutes les arités. Les slices
externes sont copiées directement après réservation, sans snapshot préalable.
Les slices qui chevauchent `pool.items` restent protégées avant la réservation.
Cela retire le memcpy systématique des applications courtes et préserve le
comportement sûr lorsque le pool grandit. Le mode debug conserve son snapshot
systématique pour les diagnostics.

## Audit de durée de vie des slices — première tranche (2026-12-25)

Issue de suivi : [#38](https://github.com/aziz-abouchi/heaven/issues/38).

Une slice renvoyée par `spanSliceConst` ou `applyArgs` est une vue
empruntée sur `pool.items`. Elle ne peut pas traverser un appel qui
peut ajouter des spans, évaluer récursivement ou abaisser des enfants.
Les `Id` copiés restent valides tant que le Store vit ; c'est le
pointeur de la slice qui devient invalide lors d'une croissance.

| Chemin | Risque | Protection / preuve |
|---|---|---|
| `Engine.evalApply` — lambda liée à l'environnement | Le corps de la lambda est emprunté dans `pool.items`, puis l'évaluation de l'argument peut construire un tuple et réallouer le pool avant la lecture du corps. | Copier l'Id du corps dans un scalaire avant d'évaluer l'argument. Test avec `pool.shrinkAndFree` et croissance forcée par tuple. |
| `Heaven.interpForAssert` | `evaluateExpr`, `parseExpression`, `Store.apply` et la récursion peuvent déplacer le pool. | Snapshot des spans du nœud courant et des lambdas/closures consultées. Test de croissance forcée + boucle de 10 000 évaluations. |
| `Math.deriveExpr` | La dérivation récursive ajoute des nœuds et des spans dans le même Store. | Snapshot des arguments avant la première dérivation récursive. Test avec croissance forcée. |
| `lowerHpToStore` | L'abaissement récursif ajoute des nœuds et des spans dans le Store source. | Snapshot des enfants de `bind` et des arguments de `apply`. Tests de croissance forcée sur les deux tags. |
| `TypeChecker.inferSortOrNull / inferPiSortOrNull / inferApply` | Parcours récursif des sorts, mais sans mutation pendant `inferSortOrNull`; `inferApply` lit les deux arguments avant `getUniverse` et copie les enfants du binder après `inferType`. | Emprunts conservés : le graphe d'appels ne traverse pas de mutation du Store avec une slice vivante. |
| `CAS.simplifyRec / SimplifyEngine.simplifyRec` | Les passes récursives parcourent les arguments après les appels récursifs, qui peuvent reconstruire des applications. | Snapshot des spans avant la descente. Tests de croissance forcée dans les deux moteurs. |
| `CAS.simplifyOnePass / SimplifyEngine.simplifyOnePass` | Les slices restent empruntées, mais les deux IDs sont copiés dans des scalaires avant les appels récursifs. | Aucun snapshot nécessaire : aucune lecture de la slice après la récursion. Tests de croissance forcée vérifiant cette propriété. |
| `copyIdBetweenStores` | Si source et destination aliasent, la copie récursive ajoute des spans dans le pool qu'elle parcourt. | Snapshot des arguments et des enfants de `bind`. Test same-Store avec croissance forcée. |
| `unify_proof.unify` | La comparaison récursive peut appeler `canonicalizeAC`, qui reconstruit des applications dans le même Store. | Snapshot des spans des deux applications avant la récursion. Test AC avec croissance forcée. |
| `pattern.substitutePattern` | La substitution d'un enfant `bind` peut reconstruire des applications et déplacer le pool avant la lecture du corps. | Snapshot des deux enfants du bind avant substitution. Test avec croissance forcée. |
| `Infer.substInType` | La substitution récursive de types reconstruit des applications/binds dans le Store source. | Snapshot des arguments et enfants avant la récursion. Test avec croissance forcée sur les deux tags. |
| `Transform.rewriteBottomUp` | La réécriture bottom-up peut reconstruire les applications du Store pendant la descente. | Snapshot des enfants avant la récursion. Test de croissance forcée. |
| `Lowering.lowerNode` | Les tags `source_file`, `block`, `call` et `binary` abaissent récursivement et ajoutent des spans au Store source. | Snapshot des enfants/arguments sur chaque branche récursive. Test de croissance forcée pour les quatre tags. |
| `ProofCore.normalizeNatNames` | La normalisation récursive peut reconstruire une fonction curried avant de parcourir les arguments du parent. | Snapshot du span parent avant de normaliser la fonction. Test de croissance forcée. |
| `Typer.infer` | La récursion parcourt aussi les arguments, mais le Typer ne peut pas muter le Store. | Emprunt conservé : `Typer.store` est `*const Store`, et les appels récursifs ne peuvent pas réallouer `pool`. |

### Initialisation et capacité

`Store.init` n'effectue plus de réservation best-effort : il construit
un Store vide sans allocation cachée. Les append/réservations ultérieurs
restent fallibles et propagent `OutOfMemory`.

Les Stores qui ont besoin d'une réserve initiale utilisent
`Store.initWithCapacity(allocator, nodes, pool, lits) !Store`. Cette
API réserve les trois buffers avec `try` et détruit les réservations
partielles si l'une échoue. Le runtime long-lived `Heaven.init` utilise
explicitement cette API et propage l'échec au démarrage ; il réserve
200 000 nœuds / 50 000 IDs / 100 000 littéraux sur les cibles natives,
et 16 384 / 4 096 / 8 192 sur wasm32. Le point d'entrée natif
`main` utilise les capacités natives. Il n'existe plus de `catch {}`
qui masque une réserve échouée.

Le test de régression de `interpForAssert` force une croissance après
avoir réduit la capacité, puis répète 10 000 évaluations d'une
application imbriquée. Les tests de dérivation, lowering `apply`/`bind`
et copie same-Store forcent eux aussi la croissance.

Cette tranche ne clôt pas l'audit S0 : les autres emprunts issus de
`spanSlice`, `spanSliceConst`, `applyArgs`, `pool.items`,
`nodes.items` et `lits.items` doivent encore être classés selon
les effets transitifs de leurs callees. Les réservations initiales ne
sont jamais considérées comme une garantie de stabilité d'adresse.


### Compléments de l'audit #38 — 2026-12-26

Cette tranche étend les snapshots aux chemins suivants, qui n'étaient pas
explicitement couverts par la première tranche :

| Chemin | Risque | Protection / preuve |
|---|---|---|
| `Engine.evaluate` bêta-réduction directe | L'évaluation de l'argument peut réallouer le pool avant la lecture du corps lambda. | Snapshot du corps avant l'évaluation de l'argument ; test de croissance forcée. |
| `Engine.evalMagic` lambdas liées | L'argument peut déplacer le pool avant la lecture du corps. | Snapshot du corps avant l'évaluation de l'argument. |
| `Engine.evalMagic` `bind`, `letrec`, `relation` | Les évaluations récursives peuvent déplacer le pool avant la lecture des autres enfants. | Snapshot de tous les enfants avant la première évaluation. |
| Expansion de macros | L'expansion récursive peut ajouter des spans pendant le parcours des arguments. | Snapshot des paramètres et enfants avant expansion. |
| `Math.foldConstants` | Le pliage récursif du premier enfant peut déplacer le pool avant la lecture du second. | Snapshot des arguments ; test de croissance forcée. |
| `Heaven.holesToEvars` | La conversion récursive peut reconstruire un sous-arbre avant la lecture des frères. | Snapshot de tous les enfants ; test de croissance forcée. |

Ces tests vérifient les chemins ciblés et ne remplacent pas l'audit
transitif des autres emprunts. La canonicalisation de chemins et les
invariants de capacité sont hors du périmètre de cette dette mémoire.


### Complément de l'audit #38 — substitution du callee (2026-12-26)

Deux chemins de substitution d'applications doivent snapshotter le span parent
avant de descendre dans le callee :

| Chemin | Risque | Protection / preuve |
|---|---|---|
| `pattern.substitutePattern(.apply)` | La substitution du callee peut reconstruire une application et réallouer `pool.items` avant la copie des arguments du parent. | Snapshot de `span_a` avant la récursion sur `node.payload`; test imbriqué avec capacité réduite et croissance forcée. |
| `Rewriter.substitute(.apply)` | Même séquence dans la bêta-substitution de l'E-graph ; le span contient aussi le callee, que `Store.apply` préfixe déjà. | Snapshot avant la récursion sur le callee ; exclusion de `span_a[0]` avant de reconstruire les arguments ; test imbriqué avec croissance forcée et arité conservée. |

Règle générale : dans une branche récursive, capturer/coller tous les spans
nécessaires au nœud courant avant le premier appel récursif, y compris celui
du callee. Le fait de snapshotter les arguments « avant la récursion des
arguments » est insuffisant si le callee est lui-même reconstruit.
