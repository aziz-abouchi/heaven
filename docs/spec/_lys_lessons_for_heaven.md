# Lys : enseignements retenus pour Heaven

**Date de l'analyse** : 2027-01-01  
**Statut** : analyse documentaire et décisions d'architecture ; aucune performance de Lys n'est mesurée ici.  
**Source principale** : [lys-lang/lys](https://github.com/lys-lang/lys), branche `master`, README et arborescence du dépôt.  
**Contexte** : [article de conception de Lys (2019)](https://menduz.com/posts/2019.02.22).

## Synthèse

Lys est un petit langage compilé vers WebAssembly. Son apport le plus utile à Heaven n'est pas son backend, mais sa stratégie de réduction du noyau : le compilateur sait principalement émettre des fonctions et résoudre les noms, tandis que les types, opérateurs, conversions et abstractions de haut niveau sont en grande partie définis dans le langage lui-même.

Cette approche réduit le nombre de cas spéciaux du compilateur et rend le langage plus facile à bootstrapper. Elle n'implique pas que les détails de représentation ou les primitives de backend doivent devenir la sémantique du langage.

## Enseignements positifs

### 1. Réduire le noyau, augmenter l'expressivité du langage

Lys définit des opérateurs et des implémentations de types au niveau du langage (`impl`), et décrit les ADT comme du sucre syntaxique au-dessus de types, structures et fonctions. Les opérateurs `is` et `as` sont eux aussi présentés comme des fonctions résolues dans les implémentations appropriées.

**Décision Heaven** :
- privilégier des primitives Core petites, explicites et stables ;
- implémenter les abstractions, opérateurs, conversions et bibliothèques de types dans Heaven dès que leur sémantique peut être exprimée dans le Core ;
- conserver des tests séparés pour syntaxe de surface, élaboration/désucrage et comportement exécuté ;
- mesurer le coût d'abstraction au lieu de supposer qu'une abstraction est gratuite.

### 2. Séparer type logique, représentation native et layout

Le type `%stack` de Lys associe une représentation WebAssembly (ex. `i32`) à une taille mémoire. Cette idée rend visible une information que Heaven ne doit pas perdre : la nature d'une valeur détermine comment elle peut être représentée et manipulée.

**Décision Heaven déjà retenue** : le MIR évolue vers une SSA typée qui distingue trois couches :
1. type logique, qui porte le sens et les contraintes de typage ;
2. classe de représentation, choisie selon le type et le profil de cible ;
3. layout, qui définit taille, alignement, offsets, tags et ABI.

Un registre SSA n'est donc pas implicitement un `i64`. Les types logiques et les quantités QTT doivent être préservés de HIR à Core puis MIR. Les conversions propres à une cible restent aux frontières du backend.

Référence interne : [MIR typé](./_mir_typed_values.md).

### 3. Faire du sucre syntaxique une transformation vérifiable

Les exemples de Lys explicitent comment les enums, structures, constructeurs et propriétés peuvent être ramenés à des briques plus simples. Cette transparence est utile pour déboguer le compilateur et enseigner la sémantique.

**Décision Heaven** :
- chaque désucrage significatif doit avoir des tests de surface, d'AST/Core produit et de comportement ;
- conserver provenance et spans source à travers les transformations ;
- documenter les transformations avec perte et les informations qui doivent être conservées pour les diagnostics, le round-trip et les preuves ;
- ne pas confondre une expansion testée avec une équivalence formellement démontrée.

### 4. Concevoir le bootstrap autour de la simplicité

L'article de Lys énonce explicitement la bootstrappabilité comme critère de conception : le compilateur doit rester assez simple pour pouvoir être réécrit dans le langage. C'est cohérent avec l'objectif d'autonomie de Heaven.

**Décision Heaven** : toute dépendance Zig, Python, C ou shell utilisée par les outils Heaven doit être classée comme bootstrap, dépendance externe ou interface hôte, puis recevoir une trajectoire de remplacement. Une réécriture n'est promue qu'après comparaison différentielle et validation de parité.

## Ce qu'il ne faut pas copier

### 1. Intrinsics textuelles propres à WebAssembly

Lys expose `%wasm { ... }`, qui injecte directement du WAST dans le corps d'une fonction. Cela simplifie l'accès aux instructions, mais lie le code source à une cible et rend plus difficile la portabilité, l'analyse uniforme et la preuve des transformations.

**Décision Heaven** : pas de WAT/QBE/LLVM brut dans le Core ou dans la sémantique ordinaire du langage. Les intrinsics doivent être typées, identifiées, soumises à une capacité explicite, validées par le backend et accompagnées d'un contrat de comportement. Une extension propre à une cible doit rester isolée et signalée comme non portable.

### 2. Mélanger tag, pointeur et valeur dans un mot machine

Le README de Lys montre un discriminant combiné à une adresse dans un entier `i64` pour représenter certaines références de structures. C'est une technique compacte dans un contexte donné, mais elle couple layout, largeur du mot, adressage et représentation des valeurs.

**Décision Heaven** :
- ne pas réintroduire un `i64` universel pour booléens, chaînes, références, ADT et entiers ;
- ne pas encoder un pointeur en entier sans contrat de provenance, bornes, alignement et validation ;
- laisser la représentation des ADT au lowering/layout, avec vérification des invariants et tests différentiels ;
- mesurer toute représentation compacte contre une représentation explicite, en incluant allocations, copies, taille et coût de décodage.

### 3. Ne pas confondre taille mémoire et sémantique du type

Une taille fixe dans une déclaration de type ne suffit pas à définir l'ownership, la durée de vie, les règles de mutation, la linéarité ou le transfert entre tâches. Ces propriétés doivent rester explicites dans Heaven, notamment avec QTT et les capacités.

## Conséquences mesurables pour Heaven

| Domaine | Changement ou garde-fou | Validation exigée |
|---|---|---|
| Core/MIR | Type logique, classe de représentation et layout distincts | vérificateur MIR, tests négatifs, préservation HIR/Core/MIR |
| QTT | Quantités préservées indépendamment de la représentation | tests d'usage linéaire/affine et de transferts |
| Backends | Pas de primitive cible opaque dans le Core | tests QBE/WASM/interpréteur et refus explicites |
| Frugalité | Noyau réduit, moins de cas spéciaux et de duplications | taille du compilateur, dépendances, allocations et temps de bootstrap |
| Performance | Types et layouts spécialisés uniquement quand sûrs | benchmarks appariés, mêmes entrées et mêmes garanties |
| Sécurité | Pas de pointeur entier implicite ni d'intrinsic non contrôlée | vérification de provenance, capacités, bornes et fuzzing |
| Autonomie | Abstractions et outillage réécrits progressivement en Heaven | différentiel ancien/nouveau, parité des sorties et suppression graduelle des doublons |

## Toolchain observée et comparabilité

Le dépôt consulté expose une distribution npm `lys` en version déclarée `0.1.11-beta.0`, avec un point d'entrée CLI `dist/bin.js`. Son `tsconfig.json` cible ES2022 avec `module` et `moduleResolution` en `NodeNext`, et inclut `src/**/*`. Le `package.json` déclare notamment TypeScript, ts-node, wabt, Binaryen et les bibliothèques `@webassemblyjs`.

Conséquences pour un benchmark :
- Lys ne doit pas être comparé à Heaven comme si les deux compilateurs avaient le même coût de bootstrap : il faut séparer installation/build du compilateur, compilation du programme, démarrage du runtime et exécution WASM.
- Le runtime de référence est l'environnement Node.js qui lance la CLI et les outils de build ; la version exacte de Node doit être fixée et enregistrée.
- Il faut figer le commit Lys, le lockfile, la version npm, Node, les versions des outils WebAssembly et les flags de compilation.
- Il faut comparer les binaires WASM et leur hôte d'exécution dans un profil distinct du natif QBE de Heaven, puis comparer les résultats utiles avec des workloads et contrats sémantiquement alignés.
- Tant que ces conditions ne sont pas satisfaites, Lys reste dans la matrice de recherche, mais aucun ratio de performance n'est publiable.

## État épistémique

- **Observé dans les sources** : le dépôt consulté déclare Lys 0.1.11-beta.0, une CLI npm, une configuration TypeScript ES2022/NodeNext et une chaîne d'outils WebAssembly ; Lys est présenté comme un langage vers WebAssembly ; son README montre `impl`, opérateurs définis dans le langage, ADT, `%wasm` et `%stack`. Son article présente la simplicité du compilateur et le bootstrap comme objectifs.
- **Décision d'architecture Heaven** : reprendre la réduction du noyau et la visibilité des représentations, mais conserver un Core indépendant des backends.
- **Non établi** : aucun benchmark comparable Heaven/Lys, aucune mesure d'énergie, d'allocations ou de mémoire, aucune preuve formelle de sûreté ou d'équivalence tirée de cette lecture.
- **À faire** : figer le commit et les versions Node/npm/WABT/Binaryen, puis construire une fixture de benchmark WASM dédiée avant toute comparaison. Comparer les mêmes workloads et documenter les différences de modèle d'exécution.

## Références

- [Dépôt Lys](https://github.com/lys-lang/lys)
- [Article : Lys, A language that compiles to WebAssembly](https://menduz.com/posts/2019.02.22)
- [Décision Heaven : MIR typé](./_mir_typed_values.md)
- [Décisions GREEN & FAST](./_optimization_decisions_2026-12-30.md)
