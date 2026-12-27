# Choix de sessions polarisés : tranche binaire

**Statut :** prototype de bibliothèque Heaven, isolé de l'algèbre MPST historique. Les tests de la PR doivent être exécutés sur le HEAD exact avant toute revendication de validation.

## Sémantique

L'algèbre historique `ST` ne distingue pas le rôle qui choisit une branche de celui qui reçoit ce choix. Le module `stdlib/mpst_polarized.hvn` introduit deux enveloppes :
- `STSelect left right` : choix interne, le rôle local sélectionne une branche ;
- `STOffer left right` : choix externe, le rôle local reçoit le choix.

La dualité échange `STSelect` et `STOffer` et dualise récursivement les sous-protocoles historiques des deux branches. L'algèbre `ST` existante reste inchangée pour compatibilité.

## Limites

- Les branches sont des sous-protocoles `ST` historiques : un choix polarisé ne peut pas encore être imbriqué dans une branche.
- `MTChoice` reste non polarisé. Une projection globale correcte requiert l'identité du rôle décideur et le merge des projections des autres rôles.
- Le checker valide une trace contre une branche possible ; il ne prouve ni progression, ni absence de blocage, ni cohérence globale multipartite.
- L'inventaire des labels et la projection directionnelle agrègent les branches ; ils ne constituent pas une trace exécutable.

## Tests attendus

Les tests couvrent les deux directions de dualité, l'involution, les traces de chaque branche, l'inventaire des labels, la projection directionnelle et la dualité des deux endpoints d'une interaction multipartite binaire.

## Suite

1. Autoriser des sous-protocoles polarisés récursifs dans chaque branche.
2. Introduire l'identité du rôle décideur dans `MTChoice`.
3. Définir et vérifier le merge des projections locales.
4. Ajouter des contre-exemples de choix non projectables et de rôles incohérents.
5. Séparer conformité de trace, progression, deadlock freedom et global coherence.
