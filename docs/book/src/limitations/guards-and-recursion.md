# Limitations connues - Gardes et Recursivite

**Date :** 2026-12-14
**Statut :** A jour (chantiers 1 et 3)

## Gardes et parametres nommes

Parametres nommes accessibles dans les gardes, avec ou sans signature, y compris en multi-clauses :

    classify : Int -> Int
    classify n | n > 0 = 10
    classify n = 30

Test : tests/diff/64-guards-sig-named.hvn

## Recursivite multi-clauses avec garde

Sans garde : bloc de tests optimise (multiClauseEligible).
Avec garde : chemin generique (cascade de if), correct, moins performant.

## Patterns imbriques

Supportes jusqu a profondeur 8 dans desugarClauses (patternEligible).

Test : tests/diff/65-deep-nested-pattern.hvn
