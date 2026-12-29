# Contrat du parcours pédagogique initial

## Objectif

Le premier parcours doit permettre à un lecteur de produire un résultat observable rapidement, puis d'élargir progressivement son modèle mental du langage. Il ne doit pas exiger de connaître l'architecture interne avant d'écrire un premier programme.

## Progression canonique

1. **Expression** : écrire une expression infixe et l'évaluer avec `heaven run`.
2. **Définition** : définir une fonction simple par équation et l'appeler.
3. **Équations et motifs** : introduire plusieurs clauses, leur ordre et les cas non couverts.
4. **Données** : construire une valeur algébrique, puis la décomposer par pattern matching.
5. **Exécution** : comparer les chemins AST, MIR et QBE uniquement sur des exemples dont la couverture est explicitement connue.
6. **Abstraction** : introduire composition, fonctions d'ordre supérieur et modules.
7. **Systèmes** : n'aborder effets, acteurs, supervision, continuations, streaming et distribution qu'en distinguant les capacités livrées des prototypes et objectifs.

## Règles d'enseignement

- Présenter la syntaxe infixe et les équations ordonnées comme forme de référence.
- Introduire un seul concept nouveau par exercice, puis le réutiliser dans un exercice cumulatif.
- Donner une commande exécutable, son résultat attendu et le moteur concerné.
- Ne pas présenter un exemple comme exécutable sur AST, MIR et QBE sans validation distincte pour chacun.
- Distinguer une sortie observée d'une sortie attendue non encore vérifiée.
- Éviter les exemples qui dépendent d'un comportement non spécifié ou d'une fonctionnalité seulement planifiée.
- Introduire les erreurs par des contre-exemples minimaux, avec explication de la cause et de la correction.
- Préférer des exercices courts, progressifs et réutilisant les mêmes noms et données avant d'élargir le vocabulaire.
- Garder les détails d'implémentation dans des encadrés « sous le capot » facultatifs.
- Chaque chapitre doit indiquer les prérequis, objectifs, statut des fonctionnalités, exercices, solutions ou critères de vérification, et liens vers les spécifications.

## Contrat des exemples exécutables

Un exemple destiné à être rejoué doit, à terme, porter les métadonnées suivantes :

- identifiant stable ;
- chemin source et hash ;
- moteur / commande ;
- version ou commit de Heaven ;
- entrée standard, si applicable ;
- sortie standard attendue ;
- sortie d'erreur attendue ;
- code de sortie attendu ;
- statut de validation et date / run de validation.

Les blocs pédagogiques qui ne sont pas exécutables doivent être marqués comme pseudo-code ou notation explicative. Les tests de documentation doivent comparer les sorties et codes de sortie, pas seulement vérifier que le processus se termine.

## Traçabilité

La couverture doit relier chaque notion à :
- sa spécification ;
- son chapitre ;
- au moins un exemple ;
- un test ou doctest ;
- son statut réel (disponible, partiel, expérimental, prévu).

Le contrôle des liens ne constitue pas une preuve d'exécution. Un test réussi n'est pas une preuve formelle du langage.

## État initial

Cette spécification formalise une trajectoire éditoriale. Elle ne prétend pas que tous les niveaux de la progression sont déjà couverts par des tests exécutables. La matrice de couverture et les doctests doivent être étendus progressivement, en priorité sur les premiers chapitres.
