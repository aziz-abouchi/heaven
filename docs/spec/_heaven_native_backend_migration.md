# Migration des backends MIR vers Heaven

Statut : plan d'implémentation vérifiable, pas une déclaration de migration achevée.
Référence de départ : `src/backend/mir_qbe.zig` et `src/backend/mir_wat.zig`.
Objectif : remplacer progressivement les émetteurs Zig par des émetteurs Heaven
connectés au chemin de compilation de production, sans changer la sémantique MIR.

## Invariants

1. Un seul contrat MIR partagé par l'interpréteur, QBE, WASM et les futurs backends.
2. Les émetteurs sont des fonctions pures du point de vue observable :
   entrée MIR validée, sortie déterministe ou erreur explicite ; aucun effet
   réseau, accès arbitraire au système de fichiers ou exécution d'outil.
3. Validation complète avant émission : un MIR invalide ou une instruction non
   prise en charge ne produit aucun artefact partiel.
4. Les symboles issus du programme source ne deviennent jamais directement des
   identifiants de backend. Les noms émis sont générés et leur provenance reste
   traçable.
5. Les limites de taille, de blocs, d'instructions, de chaînes et de sortie sont
   explicites et contrôlées avant allocation ou émission.
6. La migration ne supprime pas l'oracle Zig avant comparaison différentielle
   et couverture des cas limites.
7. Toute optimisation conserve une version de référence sémantiquement
   équivalente et est mesurée séparément du coût de lancement des outils.

## Décomposition observée de l'émetteur QBE

| Responsabilité | Point d'entrée / fonction Zig | Contrat à porter |
|---|---|---|
| Validation des appels | `checkCallUsers`, `collectUnresolvedCalls` | Rejeter les références et appels non résolus |
| Validation du CFG | `checkBlocks` et validation des terminators | IDs de blocs valides, terminators cohérents, aucun fallthrough implicite |
| Table des fonctions | `collectFtab`, `fn_defs` | Ordre déterministe et index stable des références |
| Globals | `collectGlobals` | Ensemble déterministe, aucune collision de symbole |
| TCO | `detectTailPairs`, `hasTailCall`, `emitBody` | Transformation uniquement lorsque le motif CFG est prouvé |
| Instructions | `emitInstr` | Correspondance exhaustive MIR → QBE, erreurs explicites |
| Terminators | `emitTerm` | Branches, sauts et retours sans chemin implicite |
| Wrapper | `emitQbeLoop` | Compte effectif documenté, résultat i64 non tronqué |
| Externes | branche `extern_call` de `emitInstr` | Liste blanche, arité et convention d'appel contrôlées |

Le fichier Zig est la référence comportementale actuelle, non une spécification
automatique. Chaque règle portée doit être reliée à `docs/MIR_CONTRACT.md`,
aux tests et au comportement de l'interpréteur.

## Tranches d'implémentation

### QBE-0 : contrat de données

Définir en Heaven les vues immuables des fonctions, blocs, instructions,
terminators, registres, tables de fonctions, pools de chaînes et globals.
Aucune duplication de MIR n'est autorisée : si les structures Zig restent
propriétaires pendant le bootstrap, établir une interface de sérialisation
typée et versionnée, avec validation stricte des longueurs et tags.

### QBE-1 : validation fail-closed

Porter d'abord la validation des blocs, appels, références de fonction,
terminators, indices et budgets. Le résultat doit être un type distinguant
`Valid(MirFunction)` et `Invalid(Diagnostic)`. L'émetteur n'accepte que le
premier cas. Tester l'absence de sortie sur chaque rejet.

### QBE-2 : instructions pures

Porter les instructions sans effet de contrôle : constantes, arithmétique,
comparaisons, opérations bit à bit, conversions et accès mémoire. Utiliser une
correspondance exhaustive. Toute nouvelle variante MIR doit faire échouer la
compilation ou un test de couverture tant que son émission n'est pas définie.

### QBE-3 : contrôle de flux

Porter les blocs, phi-nodes, branches, retours et transferts de phi sur arêtes.
Vérifier la dominance et la cohérence des prédécesseurs selon le contrat MIR.
Ne pas assimiler un bloc vide à un retour implicite.

### QBE-4 : fonctions, appels et optimisation

Porter les appels directs, références indirectes, externes explicitement
autorisés, puis la TCO. La TCO reste désactivée par défaut jusqu'à ce que les
conditions de transformation soient validées par différentiel. Ne pas importer
la table globale thread-local du prototype Zig dans Heaven : le contexte
d'émission doit être explicite et local à l'appel.

### QBE-5 : intégration production

Ajouter un backend Heaven sélectionnable par le registre, puis le connecter
à la commande de compilation. Comparer les sorties normalisées et les résultats
d'exécution. Retirer le chemin Zig seulement après validation des corpus,
fuzzing, tests de rejet, tests de ressources et vérification de provenance.

## Portage WASM

Appliquer la même architecture, avec des étapes séparées pour :
- layout des chaînes et calcul de la région mémoire ;
- limites de pages et dépassements arithmétiques ;
- segments data et échappement octet par octet ;
- types de fonctions et signatures indirectes ;
- instructions et terminators ;
- heap, accès mémoire et croissance ;
- wrapper exporté et résultat i64.

Les calculs d'adresses doivent être vérifiés avant conversion en u32. Les
tailles et additions sont contrôlées contre les limites de mémoire WASM avant
toute allocation ou émission.

## Sécurité et ressources

- Rejeter les tags MIR inconnus et les références hors bornes.
- Échapper les chaînes en octets, sans interpolation de source dans la syntaxe
  du backend.
- Borner la sortie totale, les pools, les fonctions, les blocs et les instructions.
- Éviter les allocations intermédiaires non nécessaires ; pré-calculer la taille
  uniquement si la passe de comptage est exacte et testée.
- Garder le contexte d'émission réentrant : pas de variable globale ou thread-local
  mutable partagée entre compilations.
- Produire des diagnostics stables avec code, position MIR et provenance.
- Exécuter QBE, Wasmtime et les compilateurs externes dans des processus isolés,
  avec arguments structurés, limites de temps et limites de ressources.

## Validation différentielle

Pour chaque corpus MIR :
1. Exécuter l'interpréteur MIR.
2. Émettre QBE depuis Zig et Heaven, compiler et exécuter les deux.
3. Comparer les résultats i64 exacts, les sorties et les codes d'erreur.
4. Répéter pour WAT/WASM avec Wasmtime.
5. Tester séparément les rejets : aucun backend ne doit accepter un MIR refusé
   par le validateur commun.
6. Fuzzer les MIR valides et invalides, réduire les contre-exemples et conserver
   chaque cas réduit comme régression.

Les comparaisons d'artefacts ignorent uniquement les différences de noms
temporaires explicitement normalisées. Elles ne doivent pas ignorer l'ordre
des effets, les constantes, les branches, les accès mémoire ou les conventions
d'appel.

## Mesures Green & Fast

Publier les mesures par commit, machine, versions d'outils et options :
- temps de validation, d'émission et de compilation externe ;
- temps d'exécution séparé du coût fork/exec ;
- RSS maximal, octets alloués, nombre d'allocations et octets copiés ;
- taille WAT/QBE, taille binaire et nombre d'instructions ;
- énergie uniquement si un compteur matériel fiable est disponible.

Comparer Zig et Heaven sur le même MIR, le même hôte et les mêmes options.
Ne pas agréger la compilation et l'exécution. Ne pas revendiquer de gain avant
plusieurs répétitions et publication de la dispersion.

## Critère de retrait de Zig

Un composant Zig n'est retiré que lorsque :
- l'implémentation Heaven est reliée au chemin de production ;
- les tests unitaires et de rejet passent ;
- la validation différentielle est verte sur le corpus complet ;
- le fuzzing n'a pas de divergence non expliquée ;
- les limites de ressources et les garanties de sécurité sont documentées ;
- les benchmarks reproductibles sont publiés ;
- un retour arrière vers le commit précédent est possible.

Une tranche portée mais non branchée en production est marquée « prototype »,
jamais « migrée ».
