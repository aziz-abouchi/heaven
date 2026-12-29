# HKT/HIT dans le langage et l'écosystème

## Objectif
Rendre HKT et HIT utilisables dans le développement quotidien, les bibliothèques et les outils Hab, pas seulement dans le kernel.

## HKT
- Abstractions composables de types-conteneurs, effets, ressources et composants.
- Contraintes de kinds explicites, inférence bornée et diagnostics lisibles.
- Bibliothèques de base : Functor/Applicative/Monad et alternatives d'effets sans imposer un unique modèle.

## HIT
- Types d'états/protocoles et invariants construits par leurs chemins/identifications.
- Intégration avec MPST, supervision, ressources et transitions d'état.
- Ne pas réduire HIT à un alias de types algébriques ordinaires.

## Livraison
1. Définir kinds, formation, élimination et règles de conversion.
2. Tester interaction avec QTT, univers et Cubical HoTT.
3. Concevoir API de bibliothèques et exemples.
4. Exposer studios Hab : Type, Protocol, Supervisor, Proof & Cost.
5. Ajouter exemples exécutables, tests et documentation versionnée.

## Dépendances
Kernel Cubical/QTT, MPST, Core/MIR. Les bibliothèques restent utilisables progressivement avant l'achèvement de toutes les preuves avancées.
