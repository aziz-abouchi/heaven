# TypeEnv.infer : échec explicite tant que l'inférence dépendante est absente

## Constat

`core/types.zig::TypeEnv.infer` ignorait son environnement, son Store et
l'identifiant d'expression, puis retournait systématiquement la chaîne
`"Int"`. Ce résultat n'était relié à aucune analyse syntaxique ni à aucune
preuve de typage.

## Décision

Remplacer le résultat arbitraire par `error.ExtensionNotLowered`. La méthode
signale ainsi que le service n'est pas implémenté, au lieu de produire une
réponse pouvant être interprétée comme un type établi.

## Alternatives

- Conserver `"Int"` : rejeté, car c'est une affirmation fausse pour toute
  expression non entière et une source de faux positifs.
- Retourner `"Unknown"` : rejeté, car une chaîne de type inconnue masque
  l'absence d'implémentation et ne permet pas de distinguer inconnu légitime
  et fonctionnalité indisponible.
- Échec typé explicite : retenu, en réutilisant `TypeError.ExtensionNotLowered`.

## Effets et limites

- Aucun résultat de typage dépendant n'est désormais affirmé par cette API.
- Les appelants éventuels doivent traiter l'erreur explicitement.
- Cette modification ne constitue pas une implémentation du typage dépendant,
  de Pi/Sigma, des vecteurs indexés ou de la vérification de preuves.
- Aucun gain de performance n'est revendiqué.

## Validation

Un test vérifie que l'appel échoue avec `ExtensionNotLowered`. La CI sur le
HEAD exact reste nécessaire pour confirmer compilation et absence de
régression.
