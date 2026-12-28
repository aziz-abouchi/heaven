# Fondations des métadonnées MIR typées

**Date :** 2026-12-28  
**Statut :** premier incrément de vocabulaire de types et de validation implémenté dans `src/core/mir/typed.zig`. Non intégré encore à chaque registre/instruction MIR. Non validé par exécution locale Zig dans cette livraison.

## Décision

Le MIR ne doit pas faire de `i64` son modèle universel de valeurs. Cette fondation formalise quatre couches distinctes :

1. identité du type logique ;
2. quantité QTT ;
3. classe de représentation ;
4. layout physique cible.

Aucune couche ne peut être déduite silencieusement d'une autre. En particulier, une classe `integer(bits=64)` n'est pas le type logique `Int`, et un pointeur n'est pas un entier source.

## API initiale

`src/core/mir/typed.zig` expose :

- `LogicalTypeRef` : type interné, expression dépendante, variable d'inférence ou absence explicite ;
- `Quantity` : zéro, un, oméga, linéaire et effacé ;
- `RepresentationClass` : booléen, entier signé/non signé de largeur explicite, flottant, pointeur, référence, agrégat, fonction, opaque ou unité ;
- `Layout` : taille, alignement, offsets de champs et taille du tag, sans identité de type logique ;
- `ValueMetadata` : assemblage de ces informations avec provenance facultative.

Les références dépendantes sont conservées comme identités d'expressions. Elles ne sont pas aplaties dans un type machine. Les variables d'inférence non résolues sont rejetées avant lowering.

## Contrats de validation

- `validateLogical` exige une identité logique résolue, mais n'exige aucune représentation ni aucun layout.
- `validateForLowering` exige en plus une classe de représentation et vérifie les largeurs entières ainsi que le layout lorsqu'il est fourni.
- Le layout reste facultatif tant que la passe de cible n'a pas à le matérialiser.
- Les erreurs sont explicites ; aucun fallback vers i64, pointeur ou type inconnu n'est autorisé.

## Portée réelle de cet incrément

Cet ajout est une fondation additive. Une table sparse autonome indexée par Reg est désormais disponible, avec des trous explicites et une primitive de copie/remappage qui refuse les plages qui se chevauchent. Elle n'est pas encore portée par `MirFunction`. Il n'a pas encore :
- ajouté une table `Reg -> ValueMetadata` à `MirFunction` ;
- typé les définitions, paramètres de blocs, phi, appels ou instructions mémoire ;
- migré l'interpréteur, QBE ou WASM ;
- changé la sémantique du MIR historique.

Ces opérations doivent être faites dans des incréments séparés, après audit des constructeurs, destructeurs, copies et chemins de lifting/fusion de `MirFunction`. Le remappage devra couvrir le lifting de closures, la fusion SCC, les transformations SSA et toute copie de blocs. L'intégration doit échouer explicitement si une transformation oublie de copier ou remapper les métadonnées.

## Tests ajoutés

Le module contient des tests couvrant :
- indépendance entre type logique et représentation ;
- conservation d'une référence de type dépendant ;
- rejet d'une représentation entière de largeur nulle ;
- alignement non puissance de deux et offsets hors objet ;
- trous explicites et remappage de plages de registres sans écrasement.

Ces tests sont présents dans le code. Leur exécution reste à confirmer par CI.

## Suite

1. Auditer le cycle de vie de `MirFunction` et chaque transformation qui crée, copie, décale ou fusionne des registres.
2. Intégrer la table sparse à `MirFunction` avec ownership/deinit explicites, sans modifier encore la sémantique d'exécution.
3. Ajouter des opérations transactionnelles de remappage pour les copies, le lifting et les fusions MIR, avec tests de conservation.
4. Propager les signatures Core complètes, y compris les résultats, vers les fonctions MIR.
5. Typer les constantes, résultats d'opérations et entrées phi ; ensuite seulement activer progressivement le lowering typé et la migration de l'interpréteur.
