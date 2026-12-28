# Incertitude bornée et arithmétique par intervalles

**Statut :** prototype Zig ; `BoundedQuantity` en `f64` et `ExactBoundedQuantity` en rationnels bornés ; tests raccordés à `zig build test`. Aucun des deux ne constitue un modèle probabiliste. Seule la variante rationnelle évite les erreurs d'arrondi flottant, dans les limites de `Rational`.

## Sémantique

`BoundedQuantity` représente un ensemble de valeurs réelles supposées appartenir à un intervalle fermé `[lower, upper]`, avec une dimension SI. Les bornes sont stockées en unités SI canoniques. `around(value, radius, unit)` construit un intervalle symétrique, tandis que `fromBounds` accepte des bornes explicites.

Les opérations suivent l'arithmétique d'intervalles :
- addition : `[a-, a+] + [b-, b+] = [a- + b-, a+ + b+]` ;
- soustraction : `[a-, a+] - [b-, b+] = [a- - b+, a+ - b-]` ;
- multiplication : minimum et maximum des quatre produits d'extrémités ;
- division : minimum et maximum des quatre quotients, uniquement si le dénominateur n'inclut pas zéro.

La dimension est vérifiée à l'addition/soustraction et composée à la multiplication/division.

## Limites épistémiques et numériques

Un intervalle borné n'est pas une distribution de probabilité, un écart-type, une covariance ni un intervalle de confiance. Il ne contient pas non plus de modèle de dépendance entre mesures. Les calculs utilisent `f64` et vérifient les valeurs non finies, mais ne garantissent pas l'inclusion mathématique par arrondi dirigé vers l'extérieur. Les résultats sont donc un prototype de propagation d'intervalles en virgule flottante, pas un calcul numérique certifié.

`ExactBoundedQuantity` conserve les deux bornes comme rationnels réduits. Pour la multiplication et la division, les quatre candidats sont d'abord calculés dans `WideRational` (`i128/u128`) et comparés par fractions continues, sans produit croisé susceptible de déborder ; seules les deux bornes extrêmes sont ensuite réduites et vérifiées dans `i64/u64`. Un dépassement d'une borne finale reste une erreur explicite. Cette représentation intermédiaire n'est pas une précision arbitraire et n'est pas encore intégrée au typage statique de Heaven. Les unités affines, la calibration, les distributions, corrélations, méthodes Monte-Carlo et analyse dimensionnelle statique restent hors périmètre.

## Tests

Les tests couvrent les deux représentations : conversions SI, addition, soustraction, multiplication, division, dimensions incompatibles, bornes inversées, incertitudes négatives et dénominateurs contenant zéro. La variante exacte teste aussi des bornes négatives et les extrema rationnels.


## Appartenance avec unités explicites

`contains` attend une valeur déjà convertie en unités SI canoniques. Pour éviter une comparaison accidentelle entre une valeur en kilomètres et des bornes stockées en mètres, `containsIn(value, unit)` convertit exactement la valeur et vérifie sa dimension avant le test inclusif. Une dimension incompatible est une erreur, pas un résultat faux.
