# Limitations connues — Gardes et Récursivité

**Date :** 2026-12-01
**Statut :** Documenté

## Gardes et signature de type
Les gardes fonctionnent parfaitement sans signature explicite :

classify n | n > 0 = 10
classify n = 30

Avec signature explicite + garde sur paramètre simple, l'ordre de liaison
ne permet pas encore à la garde de voir le paramètre. Contour : utiliser
un 'if' dans le corps de la fonction.

## Récursivité multi-clauses avec garde
Une fonction récursive multi-clauses sans garde est compilée en un bloc
de tests optimisé. Avec garde, elle prend le chemin générique (chaîne
de 'if'), qui reste correct mais moins performant.

## Fonctions récursives multi-clauses avec signature explicite
Une fonction multi-clauses avec signature de type explicite et paramètres
nommés dans les motifs ne voit pas encore ses paramètres liés dans le bloc
optimisé. Contour : omettre la signature explicite — l'inférence la
déduira, et la fonction prendra le chemin générique qui lie correctement
toutes les variables.
