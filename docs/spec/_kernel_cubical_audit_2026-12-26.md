# Audit initial du noyau en vue de HoTT cubique

**Date :** 2026-12-26  
**Périmètre consulté :** `src/kernel/ast.zig`, `typechecker.zig`, `conversion.zig`, `peano.zig`.  
**Statut :** audit statique du code source. Aucun test local n'a été exécuté dans cet audit et aucune propriété de soundness n'est revendiquée.

## 1. Conclusion

Le dépôt contient deux représentations et deux voies de vérification qui ne doivent pas être confondues :

1. un AST expérimental (`ast.zig`) et son typechecker/conversion, incomplets et impropres à la base de confiance actuelle ;
2. un noyau Peano à pool de termes, plus développé, mais limité à un fragment fermé autour de Π, λ, application, univers, références, Nat et égalité.

La décision de convergence reste : **un seul noyau canonique à terme cubique**, avec le noyau Peano utilisé comme corpus de comportements historiques et de tests de régression, pas comme second produit logique à étendre indépendamment.

## 2. AST expérimental : bloqueurs observés

### Représentation

`ast.zig` représente `Sort`, variables de De Bruijn, `Π`, lambda, application, quotients, classes, lift, `Eq` et `refl`. Il ne contient pas de représentation de dimensions, de contraintes de faces, de systèmes partiels, de chemins cubiques, de composition de Kan ou de Glue.

### Application dépendante incorrecte

Dans `typechecker.zig`, branche `.app` (vers la ligne 110) :

- le type de la fonction est inspecté pour obtenir un `Π` ;
- l'argument était inféré, mais son type n'était pas comparé au domaine du Π ;
- le codomaine était retourné directement, sans substitution de l'argument.

**Correction dans la tranche du 29 décembre :** l'application compare désormais le type inféré de l'argument au domaine par égalité structurelle conservatrice, puis substitue l'argument dans le codomaine selon les indices de De Bruijn. Les cas qui ne sont pas structurellement identiques restent rejetés ; la conversion définitionnelle β complète n'est pas encore branchée.

Le résultat ne réalisait donc pas la règle de typage de l'application dépendante. La correction rétablit le contrôle du domaine et la substitution sur ce prototype, mais ne rend pas à elle seule cette voie apte à servir de noyau de confiance.

### Univers incomplets

- `inferPi` construit un maximum de niveaux, mais `checkSortLeq` (vers la ligne 57) rabat les niveaux non concrets avec `orelse 0`. Un niveau symbolique ne peut pas être traité comme zéro.
- Le cas `max` de `infer(.sort)` retourne actuellement `Type(1)` comme approximation fixe.
- Les règles de cumulativity et la normalisation des niveaux ne sont pas définies de façon suffisante pour une hiérarchie d'univers fiable.

### Conversion et égalité

Dans `conversion.zig` :

- L'ancienne règle de proof irrelevance dans `areEqual` a été supprimée : l'égalité définitionnelle ne fusionne plus arbitrairement deux habitants de `Prop`. Un test négatif couvre deux variables distinctes, sans constituer une preuve générale de correction de la conversion.
- la fonction de comparaison nommée `alphaBetaEqual` ne réalise pas de réduction β générale ;
- elle ne traite pas l'ensemble des constructeurs de l'AST ;
- la réduction iota existante concerne un cas particulier de quotient/lift et ne constitue pas une conversion définitionnelle générale.

Cette implémentation ne peut pas être utilisée comme conversion du futur noyau HoTT. L'égalité d'identité ne doit pas être codée comme une égalité de toutes les preuves de `Prop`. Les constructions AST ajoutées dans `maxWith` et `reduceIota` disposent désormais de nettoyages partiels (`errdefer`) sur les chemins d'allocation échoués ; cela ne remplace pas encore un audit complet de propriété et de durée de vie des sous-termes.

## 3. Noyau Peano : capacités et limites

### Capacités observées

`peano.zig` possède :

- un pool de termes indexés, une représentation De Bruijn et des constructeurs contrôlés ;
- variables, applications, lambda, Π, univers, références, Nat, succ, Eq et refl ;
- substitution et shift traversant les constructeurs représentés ;
- réduction faible en tête avec β et quelques règles δ explicites pour add/mul ;
- vérification des applications : comparaison du type de l'argument au domaine et substitution dans le codomaine ;
- contrôle du fuel, de la profondeur et de la taille du pool ;
- vérification de certains proof terms sur le fragment Nat.

Ces capacités sont plus substantielles que celles du checker AST, mais elles ne font pas de ce noyau un CIC général ou un noyau HoTT.

### Axiomes et inductifs

`initNatAxioms` enregistre `nat_ind` et `eq_rect_nat` comme déclarations axiomatiques typées. Le code documente leurs signatures et les utilise pour construire des preuves arithmétiques. Ce mécanisme n'est pas un système général de déclarations inductives avec positivité, éliminateurs et règles de calcul dérivés.

`eq_rect_nat` est restreint à Nat. Il ne constitue pas une identité dépendante générale du noyau, et ne fournit pas les opérations Path/PathP d'un calcul cubique.

### Absence du calcul cubique

Les tags de termes actuels ne représentent ni variables de dimension, ni intervalle, ni contraintes de faces, ni termes partiels, ni `transp`, ni composition de Kan, ni `Glue`. Il n'existe donc pas encore de chemin d'exécution cubique natif dans ce noyau.

### Conversion

La conversion du noyau Peano réduit en forme faible puis compare récursivement les structures représentées. C'est un mécanisme utile pour ce fragment ; il ne spécifie pas encore une conversion cubique, ni les règles de chemins, Glue ou HIT.

## 4. Conséquences architecturales

1. Ne pas étendre le checker AST comme un deuxième noyau.
2. Ne pas promouvoir le noyau Peano en noyau cubique par ajout direct de tags isolés.
3. Définir une représentation canonique des termes et substitutions avant d'ajouter les dimensions.
4. Séparer explicitement univers, propositions, types d'identité et chemins ; le statut propositionnel ne doit pas rendre toutes les preuves interchangeables.
5. Conserver le corpus Peano comme référence de régression lors de la convergence, en requalifiant les axiomes comme hypothèses du profil historique.
6. Exiger un checker indépendant et une spécification mécanisée pour toute revendication de confiance.

## 5. Ordre technique recommandé

- **K0 :** inventaire exhaustif des constructeurs, signatures, axiomes, règles de réduction et fonctions publiques du noyau Peano ; tests positifs et négatifs.
- **K1 :** choisir une représentation canonique (termes, substitutions explicites, univers, environnements) et un seul propriétaire de la conversion.
- **K2 :** spécifier le calcul dépendant minimal et ses métathéorèmes avant d'ajouter le calcul cubique.
- **K3 :** comparer CCHM et Cartesian cubical sur un prototype indépendant des dimensions, faces, substitutions et opérations de Kan.
- **K4 :** intégrer Path/PathP, transport/composition, puis Glue ; les HIT suivent une fois leurs règles de calcul définies.
- **K5 :** intégrer QTT en préservant la distinction entre preuve effaçable, ressource computationnelle et variable de dimension.

## 6. Critères bloquants

- Aucun checker ne peut accepter une application sans vérifier le type de son argument et substituer dans le codomaine.
- Les niveaux d'univers symboliques ne sont jamais ramenés arbitrairement à zéro ou à un niveau constant.
- Conversion et égalité d'identité sont des relations distinctes.
- Aucune règle UIP/K n'est introduite implicitement par l'égalité de preuves.
- Chaque règle cubique a des tests de frontières, substitution, composition et conversion.
- L'état du code, les tests, les modèles formels et les preuves de soundness sont rapportés séparément.
