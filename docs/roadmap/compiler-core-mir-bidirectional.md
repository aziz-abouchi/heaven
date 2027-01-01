# Compilateur, Core/MIR et interopérabilité bidirectionnelle

## Objectif
Un pipeline sémantique unique : surface infixe → Core typé → MIR explicite → backends, avec provenance et transformations vérifiables.

## Contrats
- Chaque passe déclare préconditions, postconditions, invariants préservés et coûts.
- Core est la représentation de référence ; MIR expose contrôle, ressources, effets et ownership.
- Toute cible a une projection Heaven→cible et, lorsque représentable, cible→Heaven.
- Classer chaque correspondance : exacte, partielle ou avec perte ; documenter les conditions de round-trip.
- Les informations non représentables sont conservées en annotations/provenance ou signalées explicitement.

## Étapes
1. Cartographier frontend, Core, MIR, QBE/WASM et les chemins de retour.
2. Définir le contrat de chaque passe et des identifiants de source stables.
3. Ajouter validateurs de forme et tests différentiels interpréteur/backend.
4. Définir une matrice par langage/ABI/WIT et diagnostics de perte.
5. Implémenter les transformations bidirectionnelles tranche par tranche.
6. Ajouter certificats de transformation vérifiables indépendamment.

## Dépendances
Kernel et QTT pour les types/ownership ; trust base pour certificats ; self-hosting pour migrer les passes vers Heaven. Voir l'architecture transverse #481 et les contrats composants #479.
