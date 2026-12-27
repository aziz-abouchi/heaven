# Arithmétique rationnelle exacte bornée

**Statut :** module implémenté dans `src/core/rational.zig`, tests enregistrés dans `zig build test` et dans l'étape ciblée `zig build test-rational`. Il est utilisé par `ExactQuantity` (`src/science/quantity.zig`) et `ExactBoundedQuantity` (`src/science/uncertainty.zig`). Il n'est pas encore branché au CAS ni au noyau de preuve.

## Représentation

Une valeur est stockée sous la forme `numerator / denominator` :

- numérateur signé `i64` ;
- dénominateur strictement positif `u64` ;
- forme réduite par PGCD ;
- zéro canonique `0/1`.

La représentation est exacte tant que les résultats intermédiaires et finaux restent dans les bornes. Toute opération qui dépasse ces bornes renvoie `error.Overflow`. Le module ne bascule jamais silencieusement vers `f64`.

## Opérations

Le module fournit construction, normalisation, comparaison exacte, addition, soustraction, multiplication, division, négation et conversion explicite vers `f64`.

Les multiplications et divisions annulent les facteurs communs avant de multiplier. Les additions/soustractions utilisent le PGCD des dénominateurs et réduisent les intermédiaires en `i128/u128` avant de vérifier la représentation finale. `WideRational` expose des produits et quotients intermédiaires exacts en `i128/u128`, compare les fractions sans multiplication croisée (algorithme des quotients continus), puis autorise une réduction vers `Rational` seulement après sélection des extrema.

## Intérêt architectural

Ce module peut devenir une brique commune pour :

- coefficients rationnels de calcul symbolique et de CAS ;
- exposants dimensionnels rationnels si le modèle d'unités l'exige ;
- constantes de temps et de fréquence ;
- normalisation et comparaison de coefficients dans des preuves algébriques.

Il ne crée pas un second moteur CAS ni un second système d'unités. Il fournit uniquement une primitive arithmétique réutilisable.

## Green & Fast

La représentation est compacte et sans allocation. Les opérations sont bornées et déterministes. Le PGCD utilise l'algorithme d'Euclide. Le coût dominant est le coût arithmétique des entiers machine, sans allocation ni GC.

## Limites

- Ce n'est pas une arithmétique de précision arbitraire.
- Les opérations exactes peuvent échouer si le résultat canonique final dépasse `i64/u64` ; `WideRational` reste borné à `i128/u128` et ne constitue pas un BigInt.
- La conversion vers `f64` est explicitement approximative.
- Les sérialisations canoniques, les rationnels multi-précision et les preuves mécanisées des lois algébriques sont hors de cette tranche.
- Les tests valident le comportement de l'implémentation, pas une preuve formelle de celle-ci.
