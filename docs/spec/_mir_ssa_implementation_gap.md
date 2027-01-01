# Audit d'écart : validation SSA MIR actuelle et cible Heaven-native

**Date :** 2027-01-02  
**Statut :** audit du code source et décision de migration. Ce document ne déclare aucun portage SSA Heaven-native terminé.

## 1. Constat vérifiable

Le fichier `src/core/mir/validate.zig` contient plusieurs passes distinctes :

- `validate` : invariants structurels, registres, définitions uniques, placement des phi, provenance des prédécesseurs et terminators ;
- `validateSsa` : accessibilité, paramètres explicites, usages avant définition et dominance ;
- `validateTypedMetadata`, `validateTypedSsaMetadata` et `validateTypedCallResults` : contrôles partiels de métadonnées logiques, QTT et contrats d'appels.

Ces fonctions ne constituent pas une unique preuve de correction du MIR. Les responsabilités et leurs appels effectifs doivent être inventoriés séparément avant toute bascule.

## 2. Écart algorithmique

L'implémentation SSA actuelle alloue une matrice booléenne de dimension B × B pour les dominatrices, avec B le nombre de blocs. Elle alloue aussi des tableaux de reachability, de file, de scratch, de définitions et de positions.

La matrice entraîne un coût mémoire en Θ(B²) bits/éléments booléens selon la représentation effective de l'allocateur. La phase de calcul parcourt les prédécesseurs et les candidats dominants lors des itérations. Le coût total dépend donc du graphe et du nombre d'itérations ; il ne faut pas le résumer à une seule complexité sans hypothèses supplémentaires.

La spécification `_mir_ssa_validation_v1.md` recommande déjà Cooper-Harvey-Kennedy (CHK) en ordre RPO, avec stockage des liens de dominatrices. Le code Zig observé utilise encore une matrice. Il existe donc un écart entre la conception documentée et l'implémentation actuelle.

## 3. Cible Heaven-native

Porter le contrat par étapes, sans reproduire automatiquement la matrice :

1. Construire un CFG validé, avec successeurs et prédécesseurs dédupliqués.
2. Calculer reachability et RPO en mémoire bornée.
3. Implémenter CHK avec `idom`, en gardant les rangs RPO explicites.
4. Collecter les définitions de registres et leurs positions.
5. Vérifier les usages ordinaires au point d'instruction et les usages phi sur l'arête prédécesseur.
6. Porter séparément les contrats de métadonnées et QTT.
7. Exécuter en mode rapport sur le corpus réel avant toute activation bloquante.

Le prototype CFG Heaven existant n'implémente pas encore les étapes 2 à 7. Il ne doit pas être présenté comme un validateur SSA.

## 4. Sécurité et ressources

Le validateur doit être fail-closed sur les indices, tailles et arêtes. Les calculs de capacité et de taille doivent détecter les débordements avant allocation. Les budgets de blocs, arêtes, registres, instructions et mémoire doivent être explicites. Une entrée dépassant les budgets doit produire un diagnostic déterministe, pas une allocation non bornée.

Les données d'entrée sont non fiables, même si elles proviennent normalement du compilateur : les fichiers, plugins et futurs adaptateurs de backends peuvent fournir des graphes malformés.

La validation doit être pure vis-à-vis du MIR : aucune mutation de la fonction validée, aucun effet réseau ou fichier, et aucune émission de backend avant succès du contrôle requis.

## 5. Plan de comparaison et critères de bascule

Comparer au minimum :

- matrice booléenne actuelle ;
- CHK avec liens `idom` ;
- CHK avec intervalles DFS de l'arbre des dominatrices pour accélérer les requêtes, uniquement si les mesures justifient le coût de prétraitement.

Corpus : CFG linéaires, arbres, diamants, boucles naturelles, boucles imbriquées, graphes denses, graphes à forte convergence, fonctions réelles du projet et entrées adversariales bornées.

Mesures obligatoires : temps médian et dispersion, mémoire maximale, octets alloués, nombre d'allocations, blocs, arêtes, registres, instructions et nombre d'itérations. Séparer le coût de construction du CFG, de dominance et de vérification des usages. L'énergie est rapportée uniquement si un compteur fiable est disponible.

La bascule Zig → Heaven exige :
- mêmes résultats acceptés/rejetés sur le corpus de référence ;
- mêmes catégories d'erreurs ou correspondance documentée ;
- tests négatifs adversariaux ;
- fuzzing différentiel sans divergence inexpliquée ;
- mesures reproductibles et absence de régression au-delà des seuils convenus ;
- activation graduelle sur des producteurs MIR identifiés.

Une CI verte valide les tests exécutés, pas la correction universelle ni une preuve mathématique de l'algorithme.

## 6. Frontières de garantie

Même après portage SSA, il restera à établir séparément la correction des types, des signatures, des effets, de QTT, des accès mémoire, de la sémantique des instructions et de la préservation des transformations vers QBE/WASM. Le validateur SSA ne doit pas être présenté comme une preuve de sûreté mémoire ou de compilation certifiée.

## 7. Sources internes

- `src/core/mir/validate.zig` : implémentation structurelle, SSA et métadonnées observée.
- `docs/spec/_mir_ssa_validation_v1.md` : contrat V1 et recommandation CHK/RPO.
- `src/selfhost/compiler/mir_cfg_validate_v0.hvn` : prototype Heaven-native limité au CFG.
- `docs/spec/_heaven_native_backend_migration.md` : trajectoire générale de migration des backends.
