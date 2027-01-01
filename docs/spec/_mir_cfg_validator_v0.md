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


## Contrat Zig de production observé (référence de portage)

L'inspection de `src/core/mir/validate.zig` sur la branche principale confirme que le validateur existant dépasse largement V0. Il expose plusieurs passes distinctes :

- `validate` : registre dans les bornes, définitions uniques, terminators absents des listes d'instructions, phi avant les instructions ordinaires, arêtes de phi issues de vrais prédécesseurs, absence de prédécesseur phi dupliqué et aucun fallthrough non résolu ;
- `validateSsa` : reachability de tous les blocs, paramètres d'entrée explicites, disponibilité des valeurs, ordre des définitions dans un bloc, dominance inter-blocs et couverture exacte des prédécesseurs par les phi ;
- `validateTypedMetadata` et `validateTypedSsaMetadata` : bornes et résolution des métadonnées logiques, cohérence des contrats phi et QTT ;
- `validateTypedCallResults` : vérification partielle des arguments et résultats des appels directs à partir des signatures disponibles.

Ces passes ne prouvent pas à elles seules la sûreté mémoire, la correction sémantique des transformations, les effets/capacités, ni la préservation QTT globale. Le port Heaven doit conserver ces frontières et ne pas fusionner les statuts de validation.

### Point de performance à traiter avant remplacement

La passe SSA actuelle alloue une matrice dense de taille B × B, puis itère jusqu'au point fixe en parcourant les prédécesseurs potentiels. Le coût mémoire est donc quadratique en nombre de blocs, et le coût de calcul peut atteindre un ordre cubique dans les graphes denses ou les cas de convergence défavorables. La recherche d'arêtes balaie aussi les blocs, car le CFG ne possède pas ici d'index de prédécesseurs dédié.

Ce constat est une propriété du code observé, pas une mesure de temps. Avant optimisation, établir un benchmark de validation seul, par tailles et formes de CFG. Comparer au minimum :

1. la matrice booléenne actuelle (oracle de comportement) ;
2. une représentation bitset compacte avec prédécesseurs préconstruits ;
3. un algorithme de dominance à complexité mieux bornée si les tailles mesurées le justifient.

Le port Heaven devra éviter de reproduire automatiquement le coût de la structure Zig. L'interface de validation reste pure et explicite, mais l'indexation interne peut être compacte et bornée. Aucun algorithme alternatif ne sera déclaré plus rapide sans mesures reproductibles.

### Ordre de portage Heaven

1. Port exact de `validate` et de ses diagnostics, avec fixtures MIR sérialisées de façon typée et versionnée.
2. Port de la reachability et des paramètres explicites.
3. Port de dominance et des usages ordinaires / phi sur arêtes.
4. Port séparé des métadonnées QTT et des contrats d'appels.
5. Oracle différentiel Zig/Heaven sur MIR valides et invalides, puis fuzzing.
6. Mode audit dans le compilateur avant toute bascule fail-closed.

La représentation CFG V0 actuelle ne couvre que le premier fragment de la première étape. Elle n'est pas équivalente à `validate` Zig.


## Admission bornée (extension V0)

Une extension Heaven ajoute `mir_cfg_valid_bounded max_blocks fn`. Elle
refuse le graphe avant validation complète lorsque le nombre de blocs dépasse
la limite. Le parcours de comptage consomme au plus `max_blocks + 1`
étapes et la limite borne donc la profondeur des parcours récursifs ultérieurs.
Une limite nulle ou négative refuse tout graphe non vide ; le graphe vide
reste invalide car il ne possède pas de bloc d'entrée.

Quatre tests supplémentaires couvrent la capacité exacte, la capacité nulle,
le dépassement et le graphe vide. Cette mesure protège contre les entrées
disproportionnées dans ce prototype, mais ne change pas sa complexité
quadratique dans la limite admise. Elle ne constitue pas encore un budget
global en octets, en temps CPU ou en profondeur de pile. La limite est fournie
par l'appelant et n'est pas encore reliée à la politique de ressources du
compilateur.

**Statut :** code et tests ajoutés sur la branche de la PR ; exécution CI du
nouveau HEAD à confirmer. Ce contrôle n'est pas encore intégré au validateur
MIR de production.
