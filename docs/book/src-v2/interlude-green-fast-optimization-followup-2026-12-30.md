# Interlude — mesurer avant d'optimiser

GREEN & FAST n'est pas un concours de chronomètre. C'est une méthode de conception : préserver le sens du programme, identifier le coût réel, transformer une cause précise, puis mesurer le résultat dans des conditions reproductibles.

## Lire les chiffres avec prudence

Les mesures historiques de Heaven montrent un écart avec C, C++ et Zig sur trois charges natives. Mais deux charges comparent des stratégies différentes : Heaven récursive contre références itératives. Fibonacci est plus proche d'une comparaison à algorithme identique. Un résultat de trois répétitions, sur un arbre signalé dirty, est un indice de diagnostic, pas une baseline scientifique définitive.

## Trois boucles d'amélioration

1. **Observer** : profil, code généré, allocations, copies, appels, latences et provenance.
2. **Transformer** : une passe ciblée, avec préconditions explicites et refus sûr.
3. **Vérifier** : tests négatifs, différentiel, témoins, mesures appariées, rollback si une obligation échoue.

## Chantiers illustratifs

- La récursion terminale peut devenir une boucle lorsque l'appel est direct, terminal et compatible avec les types et effets.
- Le calcul des composantes fortement connexes peut passer d'une fermeture dense cubique à un parcours de graphe clairsemé linéaire.
- Les coûts mémoire doivent être mesurés sur des variantes Heaven équivalentes avant de conclure à un problème de récursion ou d'allocation.
- Le constant folding reste opt-in tant que l'expérience activé/désactivé n'est pas appariée.

Une optimisation n'est adoptée que lorsque sa correction et son bénéfice sont établis au niveau annoncé. Un test réussi n'est pas un théorème ; une médiane plus basse n'est pas une causalité.
