# Fondations des métadonnées MIR typées

**Date :** 2026-12-28  
**Statut :** vocabulaire de types et table sparse implémentés dans `src/core/mir/typed.zig`. `MirFunction` porte la table ; l'attachement explicite, le clonage, les wrappers SCC et les fusions SCC binaires/N-aires propagent les métadonnées dans les plages de registres correspondantes. Les autres transformations (notamment tout futur remappage SSA/closure non couvert par ces chemins) restent à auditer. Non validé par exécution locale Zig dans cette livraison.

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

Cet ajout est une fondation additive. Une table sparse autonome indexée par Reg est désormais disponible, avec des trous explicites et une primitive `copyRemappedRange` qui prend la taille réelle de la plage de registres, préserve les trous et refuse les chevauchements même dans les registres sans métadonnées. `MirFunction` possède cette table et la libère dans `deinit`. Il n'a pas encore :
- typé les définitions, paramètres de blocs, phi, appels ou instructions mémoire ;
- migré l'interpréteur, QBE ou WASM ;
- changé la sémantique du MIR historique.

Le lifting et la fusion SCC identifiés dans l'audit sont désormais couverts : les fusions copient les intervalles complets de chaque fonction membre, et les wrappers conservent les métadonnées de leurs registres paramètres. Il reste à auditer chaque transformation SSA et toute nouvelle copie de blocs. L'intégration doit échouer explicitement si une transformation oublie de copier ou remapper les métadonnées.

## Validation des métadonnées MIR\n\n`mir_validate.validateTypedMetadata` fournit un contrôle opt-in distinct du validateur structurel et du validateur SSA. Il vérifie que chaque entrée non vide référence un registre alloué et que son type logique est résolu. Il ne demande pas encore de représentation ni de layout, qui relèvent du lowering cible. Les erreurs de type logique ne sont pas confondues avec les erreurs de structure SSA. Trois tests couvrent les métadonnées sparse valides, les registres hors plage et les types logiques non résolus. Ce contrôle n'est pas encore automatiquement imposé par tous les points de validation du compilateur.\n\n## Tests ajoutés

Le module contient des tests couvrant :
- indépendance entre type logique et représentation ;
- conservation d'une référence de type dépendant ;
- rejet d'une représentation entière de largeur nulle ;
- alignement non puissance de deux et offsets hors objet ;
- trous explicites et remappage de plages de registres sans écrasement.

Ces tests sont présents dans le code. Leur exécution reste à confirmer par CI.

## Suite

1. Terminer l'audit des transformations qui créent, copient, décalent ou fusionnent des registres.
2. Ajouter des tests d'intégration de conservation des métadonnées à travers les fusions SCC binaires/N-aires et les wrappers, puis auditer les autres transformations de registres.
3. Propager les signatures Core complètes, y compris les résultats, vers les fonctions MIR.
4. Typer les constantes, résultats d'opérations et entrées phi ; ensuite seulement activer progressivement le lowering typé et la migration de l'interpréteur.


### Lambdas nommées

Les lambdas liées à un nom passent désormais par le même contrôle de signature Core que les fonctions utilisateur : la liaison nommée est résolue, l'arité et les noms de paramètres sont vérifiés, puis les contrats complets (type logique et quantité QTT) sont attachés aux registres de paramètres. Les lambdas anonymes ou les signatures absentes/incomplètes ne reçoivent pas de métadonnées inventées. Un test dédié couvre le cas d'une lambda nommée `identity` avec quantité `1` et type dépendant `Int`.

### Remappage de plage vide

`copyRemappedRange` traite désormais une plage de zéro registre comme un no-op : aucun agrandissement de la table sparse, aucune entrée de ledger et aucune allocation proportionnelle à un offset arbitrairement élevé. Un test couvre `maxInt(u32)` avec une source vide. Cette règle évite qu'un remappage vide transforme un offset en consommation mémoire inutile.

### Cas particulier : auto-remappage vide

Une plage de zéro registre est maintenant un no-op avant le contrôle d'alias source/destination. Un appel `copyRemappedRange(&table, &table, offset, 0)` ne crée aucune plage, n'alloue pas et ne modifie pas la table. Le contrôle de self-remapping reste strict pour toute plage non vide.
