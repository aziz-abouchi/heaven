# DependentChecker : échec explicite des opérations non implémentées

## Problème observé

Les constructeurs `vecType`, `piType`, `sigmaType` et
`checkVecAppend` retournaient tous l'identifiant factice `0`. La commande
shell pouvait donc poursuivre comme si une construction dépendante avait
été calculée. `formatJudgment` affichait un marqueur de stub, mais l'API
renvoyait malgré tout un succès.

## Décision

Les cinq opérations retournent maintenant `error.ExtensionNotLowered`.
Les commandes `:dep` affichent une erreur explicite au lieu d'abandonner
silencieusement.

## Alternatives

- Conserver le sentinelle `0` et le texte `[STUB]` : rejeté, car un appelant
  peut oublier de contrôler le texte et interpréter le résultat comme un ID.
- Introduire immédiatement une représentation dépendante : reporté, car le
  format des termes, les règles de réduction et le jugement de typage ne sont
  pas encore spécifiés/implémentés.

## Portée et limites

Ce patch ne fournit aucun typage dépendant. Il supprime uniquement les faux
succès de l'API et rend l'absence de fonctionnalité observable. La conception
du noyau dépendant, notamment Pi/Sigma/Vec et leurs règles de conversion,
reste à implémenter.

## Validation

Un test vérifie le rejet explicite de chaque opération. La CI sur le HEAD
exact est requise avant toute fusion.
