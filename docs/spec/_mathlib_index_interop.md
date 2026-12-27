# Indexation de Lean/Mathlib : contrat de métadonnées et frontière de preuve

> Statut : contrat d'architecture pour une première tranche d'indexation.
> Aucun connecteur Lean/Mathlib ni importeur de proof terms n'est revendiqué
> comme implémenté par ce document.

## Objectif

Rendre les connaissances mathématiques de Lean/Mathlib consultables depuis
Heaven sans confondre trois opérations indépendantes :

1. **Indexer** des déclarations et leurs métadonnées pour la recherche.
2. **Importer** des énoncés typés comme candidats à la réutilisation.
3. **Vérifier** un terme de preuve traduit dans le noyau Heaven.

La première tranche doit réaliser uniquement l'indexation et la consultation
de métadonnées. Elle ne modifie ni le système de types Heaven ni le statut
de confiance de ses preuves.

## 1. Identité immuable de la source

Chaque snapshot d'index doit enregistrer :
- le dépôt et le commit Git exact de Lean/Mathlib ;
- la version Lean et la version du format d'export ;
- les options d'environnement pertinentes ;
- l'identifiant du module et le hash du contenu exporté ;
- la date de génération comme métadonnée informative, jamais comme identité.

Une entrée provenant d'un autre commit est une autre version, même si son nom
qualifié est identique. Les résultats doivent pouvoir être reproduits à partir
du commit et du format d'export.

## 2. Modèle minimal d'une déclaration

Une entrée indexée conserve au minimum :
- nom pleinement qualifié et module d'origine ;
- catégorie exacte : theorem, opaque, definition, axiom, inductive,
  constructor, recursor ou quotient ;
- représentation structurée du type Lean (Expr sérialisée), sans la
  remplacer par son pretty-print ;
- univers et paramètres implicites/explicites ;
- liste des dépendances directes et fermeture transitive calculable ;
- axiomes utilisés, y compris les dépendances transitives ;
- marqueurs sorryAx, déclaration unsafe et autres éléments qui
  affectent la confiance ;
- docstring, attributs utiles, emplacement source si disponible ;
- hash stable du type et de la déclaration exportés.

Le pretty-print sert à l'affichage seulement. Il n'est jamais une entrée
sémantique suffisante pour construire un terme Heaven.

## 3. Requêtes et provenance

Les requêtes initiales portent sur le nom qualifié, le module, la catégorie,
les dépendances, les axiomes, les attributs et le texte documentaire.
La recherche textuelle peut proposer des candidats ; toute réponse conserve
le commit source, le module, le nom qualifié et le hash de déclaration.

Un résultat Mathlib est étiqueté externally_claimed / untrusted dans
l'orchestrateur Heaven. La provenance indique où l'énoncé a été trouvé ;
elle ne démontre ni sa correction ni sa compatibilité sémantique avec Heaven.

L'index ne doit jamais émettre kernel_checked, locally_verified ou une
preuve Heaven. Les champs de provenance sont des données descriptives,
pas des attestations cryptographiques.

## 4. Import d'énoncés : étape distincte

Un futur importeur d'énoncés devra convertir le Lean Expr structuré vers
un AST intermédiaire versionné, puis vers le langage des types et le noyau
Heaven. Il devra refuser explicitement toute construction non représentée,
notamment lorsque les univers, paramètres, inductifs, quotients, coercions,
notations ou réductions ne peuvent être préservés.

Chaque import conserve le terme source, son hash, ses dépendances et la
correspondance des constantes. Une chaîne imprimée ou un nom de théorème
ne suffit jamais à fabriquer une déclaration Heaven.

## 5. Import de preuves : vérification locale obligatoire

La traduction d'un proof term Lean est un chantier ultérieur, distinct de
l'indexation. Elle devra :
1. traduire le terme et son type, pas seulement la preuve affichée ;
2. préserver univers, dépendances, paramètres et hypothèses ;
3. inventorier les axiomes transitifs, y compris sorryAx ;
4. rejeter les constructions non prises en charge au lieu de les approximer ;
5. vérifier le terme traduit par ProofCore/Kernel Heaven ;
6. n'élever la confiance qu'après cette vérification locale réussie.

Un théorème validé par le noyau Lean ne devient pas automatiquement un
théorème validé par Heaven. Le noyau Lean et les bibliothèques d'axiomes
restent dans la base de confiance de la source, pas dans celle du noyau
Heaven.

## 6. Incrémentalité et sécurité

- Indexer par module et hash, avec invalidation de la fermeture des
  dépendances lorsqu'un module change.
- Borner taille des exports, nombre de déclarations, profondeur des types,
  dépendances et durée de traitement.
- Traiter les docstrings et métadonnées comme des données non fiables ;
  elles ne sont jamais exécutées comme du code Heaven.
- Ne pas charger de plugins/macros arbitraires dans le processus Heaven.
  L'extraction Lean doit être isolée comme outil externe et produire un
  format d'échange versionné.
- Garder le snapshot read-only et rendre les imports traçables et réversibles.

## 7. Tranches d'implémentation

1. **Exporter** depuis un environnement Lean/Mathlib épinglé un manifeste
   versionné des déclarations et dépendances.
2. **Valider et indexer** ce manifeste côté Heaven, avec hash, provenance,
   catégories et axiomes.
3. **Exposer** la recherche via l'orchestrateur comme adaptateur Lean/Mathlib
   non fiable, borné et read-only.
4. **Importer des énoncés** vers un AST intermédiaire, avec refus strict des
   formes non supportées.
5. **Étudier la traduction de preuves** uniquement après couverture du
   noyau, des univers et des dépendances ; vérifier tout résultat dans
   ProofCore.

Les tranches 1 à 3 n'autorisent aucune preuve externe à devenir une preuve
Heaven. L'indexation peut être utile sans import sémantique ni transfert
de confiance.