# Quantités et unités SI (première tranche)

**Statut :** prototype Zig testé par la CI à l'issue de cette PR ; pas encore une fonctionnalité du langage Heaven ni un type checker statique.
**Implémentation :** `src/science/quantity.zig`.

## Contrat

Une `Dimension` est un vecteur de sept exposants entiers signés, dans l'ordre SI : longueur, masse, temps, courant électrique, température thermodynamique, quantité de matière et intensité lumineuse. Une opération sur les dimensions détecte les dépassements de `i8`.

Une `Unit` associe un symbole, une dimension et un facteur multiplicatif rationnel positif. Les unités affines (Celsius), les préfixes arbitraires et les unités composées déclaratives ne font pas partie de cette tranche.

Une `Quantity` stocke sa valeur canonique en unités SI. Ainsi, les conversions ne modifient pas la dimension et l'addition ne dépend pas du symbole d'unité : elle exige seulement des dimensions égales. La multiplication et la division composent les exposants.

## Exemple Zig

```zig
const q = @import("quantity.zig");
const distance = try q.Quantity.from(120, q.SI.metre);
const duration = try q.Quantity.from(10, q.SI.second);
const speed = try q.Quantity.div(distance, duration);
const metres_per_second = try speed.in(q.SI.metre_per_second);
```

## Garanties et limites

- Rejets testés : dimension incompatible, facteur nul, division par zéro, valeur non finie et dépassement d'exposant.
- Conversions de km, m et cm ; sept unités de base ; m/s et N comme unités dérivées d'exemple.
- Les facteurs sont stockés sous forme rationnelle, mais les valeurs mesurées sont des `f64` : le calcul des valeurs n'est donc pas exact en arithmétique réelle.
- Aucune incertitude, propagation statistique, calibration, parsing, sérialisation ni intégration au système de types Heaven n'est revendiquée.
- Les tests Zig établissent le comportement du prototype pour les cas couverts ; ils ne constituent pas une preuve formelle du module.

## Étapes suivantes

1. Représenter les facteurs d'échelle composés sans perte et définir les unités affines séparément.
2. Ajouter `Uncertainty` et les règles de propagation en conservant la provenance des mesures.
3. Définir un format sérialisé versionné et des adaptateurs UCUM/QUDT/OM.
4. Introduire une représentation typée de quantité dans l'élaboration Heaven, seulement après contrat de compatibilité et diagnostics.
5. Ajouter des tests de propriétés et des comparaisons de conversions contre une bibliothèque de référence.
