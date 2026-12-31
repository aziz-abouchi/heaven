# MCP tools — dispatch Heaven paresseux

## Problème observé

Le dispatcher de `lib/mcp/tools.hvn` utilisait `precalc + pick`.
Les cinq handlers étaient évalués avant que le nom de l'outil soit examiné.
Le handler `fs_read` pouvait donc être exécuté pendant une requête qui
demandait un autre outil. Cela introduisait des effets de bord inutiles,
une dépendance à des capacités filesystem sans rapport avec la requête et
un coût d'exécution superflu.

## Correction

`run_tool` extrait d'abord le nom, puis sélectionne un seul handler par
une chaîne de branches. Les wrappers locaux sont conservés pour contourner
le défaut connu des appels qualifiés dans les branches conditionnelles.

## Alternatives

- Conserver `precalc + pick` : rejeté, car il évalue les handlers non choisis.
- Appeler directement les fonctions qualifiées dans chaque branche : différé,
  car le défaut de dispatch qualifié documenté n'est pas encore corrigé.
- Dispatch local par nom avec wrappers : retenu comme changement minimal.

## Validation et limites

Les tests Heaven couvrent le dispatch echo, count_chars et le rejet d'un nom
inconnu. Le test existant de lecture filesystem reste présent. Ces tests
doivent être exécutés par le binaire du commit exact avant toute fusion.

Le code évite structurellement d'appeler les handlers non sélectionnés, sous
réserve de la sémantique d'évaluation conditionnelle du compilateur Heaven.
Aucune mesure de performance ou d'énergie n'est revendiquée. Le test ne
constitue pas encore une preuve formelle d'absence d'effets de bord.
