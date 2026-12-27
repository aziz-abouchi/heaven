# Incertitude bornée et arithmétique par intervalles

**Statut :** prototype Zig ; tests raccordés à `zig build test`. Ce module ne constitue ni un modèle probabiliste, ni un calcul certifié à arrondi dirigé.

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

Les unités affines, la calibration, les distributions, corrélations, méthodes Monte-Carlo, analyse dimensionnelle statique et intégration au langage Heaven restent hors périmètre.

## Tests

Les tests couvrent les conversions SI, l'addition, la soustraction, la multiplication, la division, les dimensions incompatibles, les bornes inversées, les incertitudes négatives et les dénominateurs contenant zéro.
