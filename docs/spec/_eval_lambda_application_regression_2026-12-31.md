# Régressions Core/REPL corrigées après CI (2026-12-31)

## Contexte de validation

La CI du PR #969 pour le HEAD `92a2672192e0a8b6816c11a99edeeca7b2ae489f`
a échoué. Le job build-and-test a rapporté 1 133 tests réussis, 3 échoués
et 2 ignorés. Deux causes indépendantes ont été isolées.

## 1. Test de callee Core invalide

### Observation

Le test utilisait `Store.apply(999, &.{})` pour construire une
application malformée. En build debug, `Store.apply` remplace
volontairement un callee hors Store par l'ID 0 après avoir émis
`[apply BUG]`. Le test ne construisait donc pas le Core invalide
qu'il prétendait vérifier ; il déclenchait une autre voie de récupération
et finissait par un signal 11.

### Correction

Le test construit désormais directement un nœud `.apply` via
`Store.push`, avec `payload = 999` et un span vide.
Il exerce ainsi exactement la frontière défensive de `Infer.typeOf`,
qui doit retourner `InvalidExprId` avant tout accès indexé.

Cette correction modifie le test, pas le comportement de `Store.apply`.
Le fallback debug de `Store.apply` demeure un sujet séparé :
son contrat doit être clarifié avant de le remplacer par une erreur
propagée à tous les appelants.

## 2. Application directe d'une lambda anonyme

### Observation

Les tests de réduction bêta utilisaient les formes :

- `((\\x.x) 42)`
- `(\\x.x) 42`
- `(\\x. x + 1) 5`

`parseExpression` produit bien une application Core dont le callee
est un nœud lambda. Le routage REPL envoyait cependant toute S-expression
non reconnue comme `let`/`lambda` nommée directement à
`Engine.eval`. Ce moteur s'appuie sur les métadonnées d'arité des
fonctions nommées ; elles ne décrivent pas les lambdas anonymes, d'où les
erreurs d'arité observées.

### Correction

Après parsing, le routage détecte le cas précis où le nœud racine est
`.apply` et où son callee est un nœud `.lambda`.
Ce cas est envoyé à `interpForAssert`, qui possède déjà le chemin
d'application/substitution des lambdas Core. Les autres applications
continuent d'utiliser `Engine.eval`.

La correction est volontairement ciblée : elle ne modifie ni l'arité des
fonctions nommées, ni le traitement général des applications, ni les
règles de parsing.

## Alternatives

1. Étendre `Engine.eval` pour comprendre toutes les lambdas Core :
   architecture plus unifiée, mais périmètre plus large et risque de
   modifier les règles d'évaluation du runtime.
2. Réécrire le parser pour produire une fonction nommée : incorrect pour
   une lambda anonyme et perte de sémantique.
3. Router les applications dont le callee est une lambda vers
   `interpForAssert` : choix retenu, car ce chemin implémente déjà
   la substitution Core attendue.

## Effets attendus et risques

- Le test d'identifiant Core invalide doit tester le bon invariant sans
  passer par le fallback de `Store.apply`.
- Les trois tests bêta doivent emprunter le chemin d'interprétation Core.
- Risque : `interpForAssert` est historiquement un chemin de REPL
  et d'assertions. Il faut vérifier que ses règles de substitution et ses
  effets sont appropriés pour l'application anonyme générale.
- Aucun gain de performance n'est revendiqué ; aucun benchmark n'a été
  effectué.

## Validation

Les corrections sont présentes dans les commits :

- `50271d5e65ec12104103cff014ea7cbda493853e` : test Core malformé ;
- `d6b44e6cc18e29c0b1455143337b34a24a024ee7` : routage lambda anonyme.

La CI de ces nouveaux commits n'est pas encore terminée. Les tests bêta
ne sont donc pas déclarés réparés tant qu'un run sur le HEAD exact ne
les a pas exécutés avec succès.
