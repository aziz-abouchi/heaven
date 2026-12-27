# BCE V1 : planification atomique de capacités

**Statut :** première extension du planner déterministe, implémentée dans `src/backend/capability_equalization.zig`. Les tests sont enregistrés dans le module testé par le build. Cette tranche ne compose pas encore plusieurs providers pour une seule capacité.

## Problème

Un backend ne demande presque jamais une seule capacité. Une cible Hab peut exiger DOM, fetch, stockage, workers et crypto ; River peut demander acteurs, supervision, annulation et réseau. Résoudre chaque demande séparément et publier progressivement les choix peut laisser un build dans un état incohérent lorsqu'une exigence tardive est impossible.

## API

`planAll(allocator, providers, requests) -> Plan`

Le planner :

1. valide les identités des providers ;
2. rejette les demandes dupliquées pour une même paire cible/capacité ;
3. sélectionne chaque provider avec le classement déterministe de `select` ;
4. préserve l'ordre des demandes ;
5. ne retourne un Plan que si toutes les demandes sont satisfaites.

Le résultat emprunte les descripteurs et leurs chaînes d'identité au registre. Le registre doit donc rester vivant tant que le Plan est utilisé. Le Plan possède uniquement son tableau d'entrées et expose un `deinit` explicite.

## Sémantique du classement

Chaque demande est résolue par le même ordre de priorité : mode de fourniture, fidélité, coût déclaré, puis identifiant stable. Les contraintes de fidélité et de primitives disponibles sont des filtres d'admissibilité, pas des préférences.

Le coût est un score déclaratif, pas une mesure de benchmark. Le planner n'exécute aucun provider et ne prétend pas prouver que l'adaptateur préserve la sémantique.

## Atomicité et limites

L'atomicité signifie qu'aucun plan partiel n'est rendu à l'appelant. En cas d'identité invalide, de doublon ou de capacité manquante, les allocations temporaires sont libérées et une erreur explicite est renvoyée.

Cette version sélectionne un provider par demande. Elle ne sait pas encore :

- composer plusieurs providers pour satisfaire une capacité ;
- résoudre les dépendances entre providers ;
- détecter les cycles dans un graphe de dépendances ;
- vérifier les contrats sémantiques d'un adaptateur ;
- produire une preuve de préservation ou un certificat de coût.

Ces fonctionnalités nécessitent un graphe de capacités typé et versionné, pas une simple concaténation de descripteurs. Elles restent un chantier ultérieur.

## Green & Fast

Le planificateur travaille sur des descripteurs immuables et ne charge aucun code. La complexité actuelle de détection des demandes dupliquées est (O(R^2)), où (R) est le nombre de demandes. Pour les petits profils de build, ce choix reste simple à vérifier ; une table de hachage sera envisagée si les mesures montrent un coût significatif.

Le planner s'exécute à la configuration/compilation, jamais dans le chemin d'exécution des programmes.
