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


### Compléments de l'audit #38, chemins récursifs (2026-12-26)

La tranche de correction reprend les chemins supplémentaires suivants :

| Chemin | Risque | Protection |
|---|---|---|
| Réduction bêta directe | L'évaluation de l'argument peut réallouer le pool avant la lecture du corps lambda. | Snapshot du corps avant l'argument ; test de croissance forcée. |
| bind, letrec, relation dans Engine.evaluate | Une évaluation récursive peut déplacer les enfants encore empruntés. | Snapshot de tous les enfants avant la première évaluation. |
| Lambdas liées dans evalMagic | L'argument peut déplacer le corps lambda. | Snapshot du corps avant l'évaluation de l'argument. |
| Expansion de macros | La récursion peut ajouter des spans pendant le parcours des enfants et paramètres. | Snapshots des paramètres et enfants. |
| Math.foldConstants | Le pliage du premier enfant peut invalider le second. | Snapshot des IDs ; test de croissance forcée. |
| Heaven.holesToEvars | La conversion récursive peut invalider les frères. | Snapshot complet avant la conversion du premier enfant ; test de croissance forcée. |

Ces tests vérifient les chemins ciblés, pas l'ensemble des emprunts transitifs du Store. L'issue #38 reste ouverte jusqu'à audit des autres consommateurs de slices et des callees qu'ils invoquent.


### Complément de l'audit #38 — substituteurs et reconstruction E-graph (2026-12-26)

- `pattern.substitutePattern(.apply)` snapshotte maintenant le span du parent dès l'entrée dans la branche, avant toute récursion sur le callee. La relecture a confirmé que l'ordre précédent relisait le pool courant après la récursion ; aucun UAF n'était démontré. Ce snapshot anticipé rend néanmoins l'invariant explicite et résistant à une future réorganisation.
- `Rewriter.substitute(.apply)` applique le même snapshot précoce. Lors de la reconstruction, il exclut `span_a[0]` lorsque cet élément est le callee : `Store.apply` le préfixe déjà. L'ancien code le retransmettait comme argument et dupliquait la fonction.
- Tests : croissance forcée du pool pendant la substitution du callee, vérification des arguments du sous-arbre et du parent, et vérification de l'arité reconstruite.

Cette tranche ne clôt pas l'audit S0. Les emprunts restants et leurs effets transitifs doivent encore être classés.


### Complément de l'audit #38 — TypeChecker dépendant (2026-12-26)

Le `TypeChecker` de `elab.zig` peut construire des nœuds pendant la substitution et la réduction WHNF ; ses vues du pool ne sont donc pas implicitement stables.

| Chemin | Risque | Protection / preuve |
|---|---|---|
| `TypeChecker.substituteVariable` — `apply` / `bind` / `lambda` | La substitution d'un enfant peut pousser un span avant la lecture des frères. | Snapshot des arguments/enfants avant le premier appel récursif. |
| `TypeChecker.substVar` — `apply` / `bind` / `lambda` | Même risque ; le chemin `apply` doit effectivement itérer sur la copie, pas relire `applyArgs(node)`. | Snapshot avant substitution du callee et utilisation exclusive de la copie. |
| `TypeChecker.typesEqual` — `apply` / `Pi` | La comparaison d'un enfant `Pi` peut appeler `substVar` et réallouer le pool avant la lecture des arguments frères ou du codomaine. | Snapshot des arguments ; codomaines copiés en IDs scalaires avant substitution. |

Tests avec `pool.shrinkAndFree` couvrent les arguments frères d'une application, les deux enfants d'un bind et la comparaison alpha-équivalente de types dépendants sous une application parent.


### Cohérence du callee après `lowerRec`

Un `.apply` normalisé stocke le callee à la fois dans `Node.payload` et dans `span_a[0]`. Si l'abaissement récursif transforme ce callee, le nouveau nœud doit reporter le même ID dans les deux emplacements. `Store.lowerRec` synchronise maintenant `payload` avec le premier enfant abaissé ; un test couvre un callee `.tuple` abaissé en application primitive.


### Bêta-réduction des lambdas de premier ordre

Le chemin où l'opérateur d'une application s'évalue lui-même en lambda doit
snapshotter le corps (lambda.span_a) **avant** l'évaluation de l'argument.
L'évaluation de cet argument peut reconstruire une application liée dans
l'environnement et réallouer Store.pool. Le paramètre (payload) est un
scalaire et peut être copié directement.

Le test "first-class lambda snapshots body across argument evaluation growth"
construit une lambda de premier ordre dont l'argument déclenche une seconde
application de cette même fonction. Il réduit la capacité du pool, vérifie
qu'une croissance a bien lieu et contrôle le résultat calculé. Cette
régression complète le test des lambdas liées à l'environnement ; elle ne
clôt pas l'audit S0 #38.


### Mathématiques symboliques : intégration et simplification

`Math.integrateExpr` et `Math.simplifyMath` ne conservent plus les slices
issues de `Store.pool` pendant la récursion. Les IDs frères sont copiés
avant de descendre dans les sous-expressions, car chaque branche peut
ajouter des spans et déplacer le pool. Deux tests réduisent explicitement
la capacité du pool et vérifient sa croissance pendant ces transformations.


### TypeChecker : codomain de flèche après vérification d'argument

Dans `TypeChecker.inferApply`, le chemin des types de fonction `A -> B`
copie maintenant l'argument, le domaine et le codomaine avant `checkType`.
Cette vérification peut appeler `inferType` et construire des univers dans
le Store, donc déplacer `pool.items`. Une régression force cette croissance
et vérifie que le type retourné reste exactement le codomaine déclaré.


### HM inference — borrowed Store spans across recursive type operations (2026-12-28)

L'inférence HM de `src/core/types.zig` conserve un `*const Store`, mais plusieurs chemins reconstruisent des applications via `@constCast(self.store).apply` ou créent des variables/types frais. La constance de la référence ne garantit donc pas la stabilité des slices.

| Chemin | Risque | Protection |
|---|---|---|
| `Infer.resolveDeep` | La résolution récursive d'un premier argument reconstruit une application et peut déplacer le pool avant la lecture des frères. | Snapshot de tous les arguments avant la récursion sur le callee et les enfants. |
| `Infer.substituteSchemeType` | La substitution du callee ou d'un argument peut reconstruire des applications dans le même Store. | Snapshot des arguments avant toute substitution récursive. |
| `Infer.substInType` | La substitution récursive du callee pouvait réallouer les nœuds avant la lecture des arguments ; la substitution d'un enfant pouvait invalider le pointeur du bind avant sa reconstruction. | Copie du callee, snapshot des arguments et copie du symbole de bind avant toute récursion ; test de croissance de `Store.pool` et `Store.nodes`. |
| `Infer.inferApply` | `typeOf` et l'unification créent des variables/flèches ; l'inférence d'un premier argument peut déplacer le pool avant les arguments suivants. | Snapshot des arguments avant même l'inférence du callee. |
| `Infer.typeOf(.apply)` arithmétique | La création du type `Int` et l'inférence récursive des opérandes peuvent déplacer le pool. | Copie des deux IDs d'opérandes en scalaires avant la première mutation. |
| `Infer.typeOf(.bind)` | L'inférence/généralisation de la valeur peut déplacer `Store.pool` et `Store.nodes` avant la lecture du corps ou du symbole de liaison. | Copie des IDs valeur/corps et du symbole du bind avant la récursion ; test forçant la croissance des deux tableaux. |

Tests de croissance forcée : résolution profonde et substitution de schéma sur applications imbriquées, application d'ordre supérieur multi-arguments, opérateurs arithmétiques imbriqués et bind dont la valeur est une lambda. Cette tranche réduit le risque identifié ; l'audit S0 #38 reste ouvert pour les autres consommateurs et effets transitifs.


### Audit complémentaire — consommateurs de slices classés (2026-12-28)

Une revue ciblée des consommateurs de pool.items / span_a.slice a classé les chemins suivants à partir de leurs signatures et de leurs effets transitifs observés. Cette classification ne clôt pas l'inventaire global.

| Chemin | Classification | Justification |
|---|---|---|
| canon.compareExpr | Lecture seule | *const Store, comparaison récursive uniquement ; aucun ajout de nœud/span. |
| pattern.exprStructuralEq | Lecture seule | *const Store, comparaison récursive sans reconstruction. |
| Rule.fromNode | Lecture seule | Extrait des IDs scalaires d'une relation et retourne sans mutation. |
| proof.isPeanoTerm | Lecture seule | Parcours récursif et lecture de littéraux/symboles uniquement. |
| proof.rewritePeano | Lecture jusqu'au retour | Vérifie les spans et retourne un ID scalaire ; aucune mutation pendant la durée de la slice. |
| AstDiff.diffChildren | Lecture seule | Parcours récursif qui écrit uniquement dans le writer de sortie. |
| commands.format.writeAst | Lecture seule du Store | La récursion fait croître le buffer de formatage, pas le Store. |
| Transform.isArithmeticNode / exprEqual / findFirstSymbol | Lecture seule | Parcours du graphe sans création de nœuds. |
| Transform.rewriteBottomUp | Snapshot + IDs scalaires | Snapshot des enfants avant la descente ; pour les règles, lhs et rhs sont copiés en scalaires avant substitutePattern, qui peut muter le Store. |
| SimplifyEngine.isFullyNumeric | Lecture seule | Récursion sans mutation. |
| SimplifyEngine.simplifyOnePass | IDs scalaires avant récursion | Copie les deux IDs d'arguments avant les appels récursifs susceptibles de reconstruire le Store. |
| SimplifyEngine.simplifyRec | Snapshot | Copie les enfants avant toute réécriture récursive. |

Les cas « lecture seule » sont valables pour les implémentations revues sur cette tête : toute modification future du graphe d'appels doit refaire cette classification. Une fonction appelée depuis un parcours peut invalider l'emprunt même si la fonction locale ne modifie pas directement le Store.
