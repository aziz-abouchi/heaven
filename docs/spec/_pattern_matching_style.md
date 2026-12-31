# Pattern matching comme forme de dispatch privilégiée

**Statut :** règle de conception et de style proposée pour adoption progressive ; ne décrit pas une conversion déjà achevée du dépôt. Suivi : [issue #991](https://github.com/aziz-abouchi/heaven/issues/991).

## Décision

Lorsque plusieurs branches représentent des formes structurelles, des constructeurs, des variantes d'un type algébrique, des états d'un protocole ou des résultats d'une opération, préférer le pattern matching aux cascades de tests conditionnels.

Le pattern matching doit rendre visibles :
- la forme discriminante et les données extraites ;
- l'exhaustivité des cas ;
- les cas impossibles ou explicitement rejetés ;
- les gardes éventuelles, sans les confondre avec la décomposition structurelle.

## Cas à migrer en priorité

- chaînes de if qui comparent répétitivement un tag, un constructeur ou un état ;
- dispatch CLI ou protocolaire par tests successifs sur une même valeur ;
- tests de forme suivis de projections/accès qui devraient être liés au pattern ;
- tests qui dupliquent des contrôles de présence ou des discriminants d'union ;
- exemples pédagogiques qui enseignent une cascade alors qu'un pattern exhaustif est disponible.

## Cas où if reste approprié

Cette règle n'interdit pas les conditions booléennes ordinaires. Conserver if pour :
- une décision binaire simple sur un prédicat ;
- une garde locale quand elle améliore la lisibilité ;
- un early return ou une condition de boucle ;
- une condition numérique ou logique qui ne décompose pas une valeur par sa structure ;
- une condition dont la conversion imposerait un pattern artificiel ou moins clair.

Ne pas remplacer mécaniquement chaque if par un match. L'objectif est la clarté sémantique et l'exhaustivité, pas une préférence syntaxique aveugle.

## Exigences du langage et du compilateur

- Les patterns doivent être vérifiés avant lowering ; un backend ne doit pas décider seul de leur sens.
- Les diagnostics d'inexhaustivité, de branche inaccessible, de constructeur inconnu et de liaison invalide doivent indiquer le lieu, la cause et la correction attendue.
- Les gardes doivent rester des expressions booléennes explicites et ne doivent pas masquer l'analyse d'exhaustivité.
- Le lowering MIR doit préserver l'ordre observable, les effets, les captures et les sémantiques de propriété.
- Les optimisations de dispatch doivent préserver le comportement sur les entrées invalides et les patterns qui se recouvrent.

## Performance

Un match n'est pas présumé plus rapide qu'une cascade if. Comparer les formes équivalentes sur les mêmes entrées et backends, en vérifiant le résultat, le code généré, le nombre de branches, le temps, les allocations et la mémoire. Toute affirmation FAST/GREEN doit suivre le protocole de benchmarking contrôlé.

## Migration et gouvernance

1. Inventorier les candidats dans le code Heaven, les exemples, les specs et les deux livres.
2. Classer chaque occurrence : structurelle (à migrer), prédicat/guard (à conserver), ou ambiguë (à examiner).
3. Migrer par tranches avec tests différentiels et diagnostics.
4. Mettre à jour les livres et illustrations lorsque le flux de contrôle représenté change.
5. Introduire un lint ciblé seulement après mesure du bruit et définition des exceptions.

Cette règle ne change pas rétroactivement la validité des exemples historiques : ils doivent être datés et accompagnés de la forme recommandée actuelle.
