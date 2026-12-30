# LinearChecker : refuser les usages sans déclaration

## Problème observé

`LinearChecker.use` enregistre tout nom rencontré, mais `check` ne parcourait
que les déclarations. Un nom utilisé sans déclaration n'était donc jamais
contrôlé et pouvait échapper au vérificateur de quantité.

## Correction

- Vérifier d'abord que chaque ressource observée possède une déclaration.
- Retourner `error.LinearViolation` pour tout usage non déclaré.
- Inclure les usages non déclarés dans `formatErrors`.
- Ajouter un test couvrant l'échec et le diagnostic.

## Alternatives

- Ignorer les usages non déclarés : rejeté, car cela laisse une voie de
  contournement du contrôle de quantité.
- Ajouter un nouveau code d'erreur : non retenu dans ce patch afin de
  préserver le contrat d'erreur existant `LinearViolation`.

## Limites

Ce contrôle ne prouve pas à lui seul la correction QTT globale. Il vérifie
uniquement la cohérence entre les usages enregistrés et les déclarations
présentes dans ce `LinearChecker`. La portée lexicale et l'intégration avec
le calcul des multiplicités doivent être établies séparément.

## Validation

Test de régression ajouté. La compilation et les tests complets doivent être
confirmés par la CI sur le HEAD exact.
