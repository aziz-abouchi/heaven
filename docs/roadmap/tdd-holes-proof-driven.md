# TDD, trous, métavariables et développement guidé par les types

## Objectif
Faire du développement par exemples exécutables, contrats, trous typés et preuves une boucle native du langage et de son outillage.

## Capacités
- Holes nommés, métavariables, contraintes suspendues et diagnostics de contexte.
- Refinement interactif : type attendu, variables disponibles, multiplicité QTT, effets et budget.
- Tests dérivés de signatures/contrats, propriétés génératives, shrinker reproductible et différentiel.
- Tactiques composables : intro, exact, apply, induction, eval, simplify, ring, field, discover.
- TDD pour le compilateur, les bibliothèques et le code utilisateur, sans confondre test réussi et preuve formelle.

## Étapes
1. Inventorier les tests existants et définir un format de cas reproductible.
2. Formaliser le cycle hole → contraintes → candidats → vérification → remplacement du trou.
3. Ajouter tests de propriétés sur substitution, typage, conversion et QTT (#469).
4. Exposer tactiques et traces dans CLI/LSP/Studio.
5. Générer des tests depuis types, invariants et protocoles MPST.
6. Relier chaque exemple du livre à un test exécutable (#631).

## Critères
Graine, commande, version, entrée, sortie, stderr et code de sortie archivés. Les contre-exemples sont minimisés et reproductibles. Les tactiques ne modifient pas silencieusement le contexte. Un hole non résolu bloque les profils de build qui exigent un programme complet.
