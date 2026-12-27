# Lawcheck — lois algébriques et dualité

**Statut :** première tranche implémentée en Heaven pur ; validation CI requise.

Lawcheck compose Quickcheck pour exprimer des lois comme des fonctions
Heaven ordinaires. Il ne contient pas de moteur de preuve : un résultat
positif signifie seulement que les échantillons de la campagne ont
satisfait la propriété.

## API initiale

- `check_unary law gen n` : propriété unaire.
- `check_binary law gen_a gen_b n` : propriété binaire.
- `check_commutative op gen n` : commutativité.
- `check_associative op gen n` : associativité.
- `check_involution f gen n` : `f(f(x)) = x`.
- `check_roundtrip left right gen_left gen_right n` : retourne un
  couple de résultats, un pour chaque sens du round-trip.

Les générateurs sont purs et déterministes. Les valeurs d'un échantillon
binaire ou ternaire proviennent d'états PRNG consécutifs.

## Dualité et bidirectionnalité

Un round-trip n'est pas réduit à un unique Bool. Lawcheck rapporte
séparément :

1. `right(left(x)) = x` sur les échantillons du domaine gauche ;
2. `left(right(y)) = y` sur les échantillons du domaine droit.

Cette distinction permet de détecter les transformations seulement
inversibles sur une partie de leur domaine. Elle prépare les tests de
round-trip pour les représentations source/IR, les sérialisations,
les projections de protocoles et les adaptateurs River/Hab.

## Limites

- Les campagnes sont finies : elles ne prouvent pas une loi universelle.
- Les générateurs déterminent la couverture ; les domaines et tailles
  d'échantillons doivent être documentés.
- Les lois nécessitant des domaines distincts doivent fournir deux
  générateurs adaptés.
- Les lois quantifiées sur des structures récursives nécessiteront des
  générateurs structurés et le shrinking de Quickcheck v2.
- Les preuves formelles restent du ressort du noyau de preuve et des
  obligations correspondantes, pas de Lawcheck.

## Tests

`tests/test_lawcheck.hvn` couvre identité, commutativité,
associativité, involution et les deux directions d'un round-trip.
