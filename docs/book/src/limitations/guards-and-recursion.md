# Limitations connues - Gardes et Recursivite

**Date :** 2026-12-25
**Statut :** garde sur clause unique ajoutée au chemin MIR ; CI à confirmer

## Gardes et parametres nommes

Paramètres nommés accessibles dans les gardes, avec ou sans signature, y compris en multi-clauses et sur une clause unique :

    classify : Int -> Int
    classify n | n > 0 = 10
    classify n = 30

Test : tests/diff/64-guards-sig-named.hvn

## Compilation MIR des gardes

Les fonctions multi-clauses de même arité et les fonctions à clause unique gardée passent par `multiClauseEligible` puis `desugarClauses`. La garde est abaissée comme condition de la clause ; elle n'est jamais ignorée.

Les clauses restent ordonnées. Le désucrage actuel produit une chaîne de conditions Core (`if`) plutôt qu'un arbre de décision partagé. C'est correct pour préserver la priorité des clauses, mais ce n'est pas encore l'optimisation finale du pattern matching.

Régression ajoutée : `tests/diff/82-single-guard.hvn`. Son exécution différentielle doit être confirmée par CI.

## Patterns imbriques

Supportés jusqu'à profondeur 8 dans `desugarClauses` (`patternEligible`).

Test : tests/diff/65-deep-nested-pattern.hvn
