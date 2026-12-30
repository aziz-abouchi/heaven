# Typer: invalidation du cache contextuel

## Problème observé

`Typer.infer` mémorisait le résultat sous la seule clé `expr.Id`. Or
`inferUncached` consulte des états mutables appartenant au `Typer`, notamment
`type_env` et `fn_arity`. Le résultat n'est donc pas une fonction du nœud
seul.

Un même nœud `.sym` peut être réutilisé après une modification de
`type_env`. Le cache précédent pouvait alors restituer un type calculé dans
un environnement différent.

## Décision

Supprimer le cache indexé uniquement par identifiant de nœud. L'inférence
recalcule le résultat à partir de l'environnement courant.

Alternatives considérées :

- **Conserver le cache** : rejeté, car la clé ne représente pas le contexte.
- **Vider le cache à chaque mutation** : insuffisant tant que les mutations
  d'environnement ne sont pas centralisées et que les substitutions ne
  possèdent pas de version explicite.
- **Clé composite (nœud, contexte)** : solution potentiellement plus rapide,
  mais nécessite une identité/version stable du contexte et une politique
  d'invalidation vérifiable. À réévaluer après stabilisation du modèle de
  typage.

## Effets et limites

- Le résultat d'un même nœud reflète désormais les changements de
  `type_env`.
- Le coût d'inférence peut augmenter, car aucun résultat n'est réutilisé par
  identifiant de nœud.
- Cette correction ne rend pas `Typer` sound : les branches d'inférence
  approximatives, les variables fraîches non contraintes et le décalage entre
  `Type = expr.Id` et l'ancienne API de substitution/unification restent
  hors périmètre.
- Aucun gain de performance n'est revendiqué.

## Validation

Un test de régression réutilise le même nœud symbole, modifie son binding dans
`type_env`, puis vérifie que la seconde inférence renvoie le nouveau type.
La validation de compilation et l'ensemble des tests sont délégués à la CI
sur le HEAD exact de la branche.
