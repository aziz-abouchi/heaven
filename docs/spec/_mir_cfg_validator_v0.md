# MIR-CFG V0 : validateur structurel Heaven-native

**Statut :** prototype Heaven ajouté dans
`src/selfhost/compiler/mir_cfg_validate_v0.hvn`. Il n'est pas encore
connecté à `MirFunction`, au lowering de production ou aux backends.
Les huit tests d'intégration sont dans
`tests/test_mir_cfg_validate_v0.hvn` et sont destinés au runner
`test-files`. Leur exécution sur le SHA courant reste à confirmer par CI.

## Périmètre exact

V0 représente un petit graphe de contrôle avec :
- un identifiant numérique de bloc d'entrée (`BlockId`) ;
- une liste de blocs nommés ;
- des terminators `Return`, `Jump` et `Branch`.

Il vérifie :
1. que le bloc d'entrée existe ;
2. que les labels sont uniques ;
3. que chaque cible de saut ou de branche existe.

Le validateur rejette les graphes qui violent ces trois propriétés.

## Limites explicites

V0 ne vérifie pas :
- les identifiants de registres ni les bornes ;
- les définitions uniques ou l'ordre des instructions ;
- les phi-nodes et leur couverture des prédécesseurs ;
- l'accessibilité de tous les blocs ;
- la dominance SSA ou la disponibilité des valeurs ;
- les types, QTT, effets, capacités, ABI ou la sûreté mémoire ;
- la correction sémantique du MIR.

Il ne remplace donc ni V0 ni V1 du validateur Zig existant décrit dans
`_mir_ssa_v1.md`. Il constitue une première brique de code Heaven à
faire évoluer vers une représentation MIR partagée.

## Complexité et frugalité

Avec la représentation en listes chaînées, `has_block` compare des `BlockId` numériques, est linéaire et
est appelée pour chaque terminator et pour chaque label. Le coût total est
quadratique dans le nombre de blocs au pire. Cette version privilégie la
simplicité d'audit et la portabilité du bootstrap, pas la performance.

Avant toute généralisation, remplacer les recherches répétées par un index
de labels compact et borné, puis mesurer :
- temps de validation ;
- mémoire et allocations ;
- nombre de comparaisons de labels ;
- comportement sur graphes petits, moyens et adversariaux.

Aucun gain de performance ou de frugalité n'est revendiqué.

## Suite nécessaire pour l'intégration

1. Faire passer les huit tests `tests/test_mir_cfg_validate_v0.hvn` dans
   `test-files`, puis compiler le module via le pipeline réel.
2. Ajouter un adaptateur typé et versionné depuis la représentation MIR
   de production, sans parsing de texte non fiable.
3. Étendre le validateur aux IDs de blocs, registres, instructions,
   terminators et phi-nodes.
4. Comparer les décisions accept/reject avec le validateur Zig sur le même
   corpus, en conservant les contre-exemples comme régressions.
5. Connecter le validateur Heaven au chemin de production en mode audit,
   puis en précondition fail-closed seulement après équivalence établie.
6. Retirer le validateur Zig uniquement après preuve de couverture et
   validation différentielle.

**Qualification actuelle :** code ajouté, comportement attendu spécifié,
exécution CI non encore observée. Ni « testé », ni « prouvé » à ce stade.
