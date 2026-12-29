# Parcours d'apprentissage et contrat éditorial

**Statut :** guide pédagogique et contrat de documentation. Ce document ne spécifie pas de nouvelles capacités du langage.

## Objectif

Apprendre Heaven doit suivre une progression naturelle : écrire une expression, comprendre son résultat, construire une fonction, décrire les cas par motifs, organiser les types, puis introduire effets, ressources, preuves et systèmes concurrents. Le lecteur ne doit pas avoir à comprendre l'architecture du compilateur avant de pouvoir écrire son premier programme.

## Parcours canonique

1. **Découvrir** : installer, exécuter un exemple, utiliser le REPL, lire un diagnostic.
2. **Exprimer** : valeurs, fonctions infixes, équations, motifs, gardes, types algébriques.
3. **Composer** : récursion, fonctions d'ordre supérieur, modules, collections et transformations.
4. **Contrôler les calculs** : pureté, paresse explicite, effets et handlers.
5. **Contrôler les ressources** : ownership, QTT, durées de vie, erreurs de ressources.
6. **Raisonner** : types dépendants, trous, contrats, preuves et noyau.
7. **Construire des systèmes** : acteurs, supervision, protocoles, continuations, réseau et Hab.
8. **Comprendre l'implémentation** : AST, Core, MIR, backends, runtime, compilation et self-hosting.
9. **Explorer les fondements** : HKT/HIT, HoTT, Cubical Agda et interopérabilité, avec statut explicite.

Ce parcours est un ordre pédagogique, pas une affirmation que toutes les fonctionnalités sont déjà livrées. Chaque étape doit afficher le statut des constructions utilisées et proposer une alternative exécutable lorsqu'un sujet est encore en prototype ou en recherche. Chaque étape pointe vers une leçon suivante unique et propose des liens latéraux pour approfondir sans imposer une lecture encyclopédique.

## Gabarit de chapitre

Un chapitre pédagogique suit autant que possible cet ordre :

1. Question concrète ou petit problème.
2. Intuition et modèle mental, avec illustration si elle clarifie réellement le concept.
3. Exemple Heaven minimal et complet.
4. Lecture de la syntaxe et des types, ligne par ligne.
5. Trace d'exécution ou transformation visible.
6. Erreur fréquente et diagnostic attendu.
7. Exercice gradué.
8. Solution ou test de validation.
9. État de disponibilité : **implémenté**, **partiel**, **prototype**, **spécifié**, **recherche** ou **absent**.
10. Liens vers la spécification normative et le code/test qui justifient l'état.

Les chapitres avancés peuvent remplacer l'exemple exécutable par un artefact formel ou un prototype, mais doivent l'indiquer avant l'exercice.

## Règles de vérité et d'exécutabilité

- Un exemple annoncé comme exécutable doit être lancé par CI avec la version de Heaven annoncée.
- Un extrait non exécutable doit être étiqueté « pseudocode », « syntaxe proposée » ou « fragment de recherche ».
- Les exemples doivent privilégier les équations et le pattern matching lorsque la construction est prise en charge ; ne pas enseigner une syntaxe future comme si elle était déjà disponible.
- Les résultats de commande doivent distinguer sortie attendue, sortie observée et environnement de validation.
- Une validation par tests n'est pas une preuve formelle. Une preuve locale n'établit pas automatiquement la soundness du compilateur complet.
- Les liens de spécification doivent pointer vers les contrats pertinents, pas vers une roadmap seule.

## Navigation

- README : choix du premier chemin et vue d'ensemble honnête.
- GETTING_STARTED : installation et premier cycle exécutable.
- LEARNING_GUIDE : comparaison des lignées et progression approfondie.
- Livre v2 : cours linéaire et exercices.
- docs/spec : contrats précis, invariants et limites.
- examples/tests : source de vérité pour les fragments exécutables.

## Illustrations

Les diagrammes sont des fichiers SVG versionnés, lisibles à l'écran et accompagnés d'un texte alternatif/caption. Ils expliquent une seule idée à la fois. Une illustration ne remplace ni le texte ni une preuve. Les couleurs ne doivent pas être le seul moyen de distinguer les états.

## Qualité continue

Ajouter des contrôles automatisés pour :
- liens internes et ancres ;
- présence des fichiers ciblés dans les sommaires ;
- exemples exécutables et fixtures ;
- cohérence entre le statut publié, les tests et les spécifications ;
- existence des illustrations et présence d'un texte alternatif ;
- fraîcheur des nombres générés, sans modifier manuellement les blocs DOCGEN.

Les changements pédagogiques doivent être évalués avec des lecteurs novices : temps jusqu'au premier programme, taux de réussite des exercices, erreurs récurrentes et capacité à expliquer les concepts sans consulter l'architecture interne.
