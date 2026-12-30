# TypeEnv.infer : délégation au moteur HM

## Problème observé

`TypeEnv.infer` ignorait son environnement, son Store et l'identifiant
d'expression, puis retournait systématiquement `"Int"`. Le résultat n'était
relié à aucune analyse.

## Implémentation

L'API délègue maintenant à `Infer`, le moteur HM déjà présent dans
`core/types.zig` :

1. Crée un moteur HM pour le Store et l'allocateur du TypeEnv.
2. Importe les bindings existants comme types monomorphes.
3. Infère l'expression avec `Infer.typeOf`.
4. Résout et formate le type avec `Infer.typeStr`.

Les constructions `let` rencontrées dans l'expression continuent d'utiliser
la généralisation et l'instanciation HM de `Infer`.

## Contrat et limites

- Le résultat est une chaîne allouée par l'allocateur du TypeEnv. L'appelant
  en possède la mémoire et doit la libérer.
- Les bindings importés sont monomorphes : cette API ne transporte pas de
  schémas polymorphes depuis un TypeEnv externe.
- Les variables de type fraîches évitent désormais les noms déjà internés dans
  le Store. Sans cette vérification, un moteur recréé avec un compteur local
  réinitialisé à zéro pouvait confondre sa première variable `_t0` avec une
  variable libre importée depuis le TypeEnv, imposant une égalité de types
  qui n'était pas justifiée.
- Le compteur des variables fraîches est borné : avant un débordement de
  `u32`, l'inférence renvoie `TypeVariableExhausted` plutôt que de recycler
  un identifiant de variable. Un test force cette frontière.
- Les expressions Core non prises en charge par `Infer` continuent de
  retourner une erreur explicite.
- Un identifiant Core invalide, y compris `expr.NULL`, renvoie
  `InvalidExprId`. Il n'est plus assimilé à un trou de type inconnu :
  l'absence de nœud est une erreur structurelle, pas une incertitude
  d'inférence. Un test couvre `expr.NULL` et un ID hors bornes.
- Un identifiant non résolu renvoie `UnboundVariable`. Il ne doit pas être
  confondu avec un trou ou une evar explicitement inconnue, qui conservent
  leur type exploratoire `?`. Le comportement permissif précédent masquait
  les fautes de nommage et pouvait faire passer une expression invalide.
- Cette délégation implémente l'inférence HM prise en charge par le moteur,
  pas le typage dépendant, Pi/Sigma ni les vecteurs indexés.
- Aucun gain de performance n'est revendiqué : le moteur est créé par appel.
  Une réutilisation persistante nécessiterait un contrat d'invalidation et
  de propriété du Store.

## Représentation canonique des variables HM

Les noms internes `_tN` reflètent l'historique de création des variables dans
un moteur `Infer`. Ils ne constituent pas une identité sémantique et ne doivent
pas rendre le résultat observable dépendant des inférences antérieures.
`Infer.typeStr` renumérote donc les variables libres par première occurrence
dans le type rendu. Deux types alpha-équivalents ont ainsi une représentation
textuelle stable, par exemple `_t2 -> _t2` devient `_t0 -> _t0`.

Un test infère deux fois la même lambda identité dans un même moteur et vérifie
que les deux rendus sont identiques. Le test des variables libres importées
vérifie séparément que la variable du paramètre et celle de l'environnement
restent distinctes après canonicalisation.

## Validation

Tests ajoutés pour un littéral entier, un binding monomorphe et la propagation
d'un désaccord de types arithmétiques. La CI sur le HEAD exact reste requise.

## Déclarations de module

`Infer.registerTopLevelBinding` complète le contrat lexical de `typeOf`.
Un nœud `.bind` de module est un conteneur de déclaration dont le
corps par défaut vaut `Unit` ; l'inférer comme un `let` lexical
retournerait donc le type du corps et non celui de la valeur déclarée.

La nouvelle API extrait la valeur, l'infère, généralise son type par rapport
à l'environnement HM courant, puis enregistre le schéma sous le nom de la
déclaration. Les déclarations suivantes peuvent ainsi instancier le schéma
indépendamment. Deux tests couvrent l'identité utilisée successivement à
`Int` et `Bool`, ainsi que le rejet d'un appel incohérent
à une fonction top-level `Int -> Int`.

Les déclarations doivent être enregistrées dans l'ordre source pour que les
références aux définitions précédentes soient disponibles. La récursion
top-level n'est pas couverte par cette API : elle nécessite une déclaration
récursive explicite et une stratégie de point fixe, plutôt qu'une généralisation
prématurée. Aucun branchement automatique de `Typer` ou de
`heaven check` n'est revendiqué par ce changement.

## Frontière d'erreurs du rendu

L'ajout de variantes à l'ensemble d'erreurs HM a révélé une frontière trop étroite
dans `Heaven.evalTypeExpr` : `Infer.typeStr` pouvait propager
des erreurs que `HeavenError` ne déclarait pas. Le rendu est maintenant
encapsulé comme diagnostic textuel `type error: ...`, selon le même
contrat que les erreurs renvoyées par `Infer.typeOf`. L'erreur
d'allocation reste propagée par le formatage.

Cette correction concerne la compilation WASM freestanding, qui échouait
explicitement à `src/core/heaven_expr.zig:4600` sur l'incompatibilité
des ensembles d'erreurs. La nouvelle exécution CI du HEAD exact doit confirmer
la correction.
