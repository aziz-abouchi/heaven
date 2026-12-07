# Limitations connues — Gardes et Récursivité

**Date :** 2026-12-07
**Statut :** Documenté

## Gardes et paramètres nommés ✅ RÉSOLU
Les paramètres nommés sont maintenant directement accessibles dans les gardes :

even n | n < 0 = false
even n = odd (n - 1)

Plus besoin de contour avec un `if` dans le corps — la liaison est établie pour chaque clause avant l'évaluation de la garde.

## Récursivité multi-clauses avec garde
Une fonction récursive multi-clauses sans garde est compilée en un bloc de tests optimisé. Avec garde, elle emprunte encore le chemin générique (chaîne de `if`), qui reste correct mais moins performant.
