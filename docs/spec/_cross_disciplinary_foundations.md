# Programme scientifique transversal de Heaven

**Statut :** proposition d'architecture et programme de recherche, non implémenté par sa seule publication.
**Date :** 2026-12-27.
**Principe :** faire de Heaven un substrat pour représenter, transformer, vérifier et exécuter des modèles issus de disciplines différentes, sans transformer le noyau du langage en encyclopédie ni en framework monolithique.

## 1. Thèse architecturale

Heaven doit pouvoir traiter une connaissance comme un objet sémantique typé : structure, unités, hypothèses, provenance, domaine de validité, incertitude, dépendances, règles de transformation et niveau de justification. Le texte, les graphiques et les fichiers ne sont que des projections ou des supports d'échange ; ils ne remplacent pas la représentation.

La séparation fondamentale est :

1. **Noyau stable** : syntaxe, calcul, types, effets, ressources, mémoire, preuves et sémantique.
2. **IR sémantiques** : représentations typées de domaines et de notations, avec contrats explicites.
3. **Moteurs spécialisés** : CAS, SMT, solveurs numériques, moteurs de contraintes, graphes, simulation, statistiques, ML et bases de connaissances.
4. **Adaptateurs** : import/export, formats, protocoles et backends, avec provenance et fidélité déclarées.
5. **Applications Hab/River** : interfaces, orchestration, distribution, visualisation et exploitation.

Un moteur existant doit être réutilisé quand il satisfait le contrat. Heaven ne réimplémente pas un solveur, un CAS ou un moteur de simulation sans avantage démontré.

## 2. Principes transversaux à intégrer

| Principe | Origine scientifique / technique | Traduction dans Heaven |
|---|---|---|
| Dimensions et unités | Analyse dimensionnelle, métrologie | Quantités dimensionnées, conversions explicites, rejet des opérations incohérentes |
| Incertitude | Statistiques, métrologie, logique épistémique | Valeur + modèle d'incertitude + domaine de validité ; ne pas réduire l'incertain à un booléen |
| Provenance | Science ouverte, bases de données, lignage de données | Graphe de provenance des données, hypothèses, transformations, preuves et versions |
| Causalité | Inférence causale, systèmes dynamiques | Distinguer corrélation, intervention, mécanisme et causalité supposée |
| Temps | Systèmes temps réel, physique, bases temporelles | Temps logique/physique, horloges, événements, intervalles, ordre partiel et incertitude temporelle |
| Espace | Géométrie, SIG, robotique | Référentiels, coordonnées, unités, transformations et précision |
| Conservation | Physique, chimie, comptabilité | Invariants quantitatifs vérifiables pour masse, énergie, charge, quantité ou ressources |
| Contraintes | Recherche opérationnelle, SAT/SMT, programmation logique | Contraintes déclaratives, solveurs sélectionnés par capacités et certificats |
| Réversibilité | Algèbre, optique, transformations de données | Mappings bidirectionnels avec pertes et conditions de round-trip explicites |
| Contrôle | Automatique, théorie des systèmes | Boucles de feedback, stabilité, observabilité, contrôle et budgets |
| Résilience | Systèmes distribués, biologie | Détection, isolation, reprise, supervision et dégradation contrôlée |
| Complexité | Algorithmique, théorie de l'information | Coûts asymptotiques et budgets concrets CPU, mémoire, énergie, réseau et latence |

## 3. Représentations sémantiques communes

Étudier un petit ensemble de primitives composables plutôt qu'une IR géante :

- **Quantity** : grandeur, unité, dimension, précision et conversion.
- **Measure** : observation, méthode, instrument, calibration, incertitude et horodatage.
- **Distribution** : variable aléatoire, loi, paramètres et hypothèses.
- **Relation** : relation typée, contraintes, cardinalités et domaine.
- **Temporal** : instant, durée, intervalle, horloge et ordre causal.
- **Spatial** : référentiel, géométrie, transformation et précision.
- **Model** : variables, paramètres, hypothèses, équations, domaine et conditions initiales.
- **Evidence** : source, auteur déclaré, date, méthode, reproductibilité et niveau de confiance.
- **Claim** : énoncé, portée, hypothèses, contre-exemples et liens vers preuves.
- **Transformation** : entrée/sortie, préconditions, postconditions, coût, pertes et provenance.
- **Constraint** : proposition à satisfaire, solveur, résultat et certificat éventuel.
- **Resource** : budget, consommation mesurée, attribution et politique.

Ces objets ne sont pas tous des types primitifs. La plupart doivent être des bibliothèques et dialectes sémantiques versionnés, construits au-dessus du noyau.

## 4. Cartographie disciplinaire

| Domaine | Objets et notations à représenter | Méthodes / moteurs à connecter |
|---|---|---|
| Mathématiques | ensembles, fonctions, espaces, structures algébriques, preuves, tenseurs | CAS, SMT, SAT, algèbre linéaire, calcul formel, théorie des catégories |
| Physique | dimensions, champs, états, équations différentielles, symétries, invariants | solveurs ODE/PDE, calcul numérique, simulation, analyse dimensionnelle |
| Chimie | molécules, graphes, stœchiométrie, réactions, cinétique, thermodynamique | graphes moléculaires, solveurs de réactions, optimisation et simulation |
| Biologie | séquences, arbres phylogénétiques, réseaux, populations, voies de signalisation | analyse de graphes, statistiques, modèles dynamiques, bio-informatique |
| Médecine et santé publique | mesures, cohortes, protocoles, critères, temporalité | statistiques, survie, causalité ; gouvernance stricte des données sensibles |
| Informatique | AST, CFG, SSA, types, protocoles, automates, traces | compilateurs, model checking, fuzzing, interprétation abstraite |
| Électronique et ingénierie | circuits, signaux, unités, tolérances, systèmes hybrides | SPICE, HDL, contrôle, simulation, analyse de fiabilité |
| Automatique et robotique | états, capteurs, actionneurs, trajectoires, contraintes | estimation, contrôle, planification, SLAM et simulation |
| Géosciences et climat | séries spatio-temporelles, maillages, scénarios, incertitudes | SIG, assimilation de données, modèles numériques |
| Économie et gestion | flux, stocks, agents, mécanismes, contraintes | optimisation, théorie des jeux, simulation multi-agents |
| Sciences humaines et sociales | corpus, catégories, enquêtes, réseaux, méthodes | statistiques, analyse qualitative assistée, graphes ; interprétation humaine conservée |
| Linguistique | phonologie, morphologie, syntaxe, sémantique, pragmatique | grammaires, transducteurs, corpus et analyse de dépendances |
| Musique et acoustique | hauteurs, durées, rythmes, spectres, formes et partitions | DSP, analyse spectrale, notation et génération symbolique |
| Écologie | populations, habitats, flux, interactions et échelles | réseaux, dynamique des populations, simulation et optimisation |

La liste est extensible. Chaque domaine doit définir un périmètre, un mainteneur, une ontologie/version, des jeux de tests, des sources de référence et les limites de ses modèles.

## 5. Convergence avec les fondations Heaven

### Types, QTT et mémoire

- Les unités et dimensions doivent être vérifiables statiquement lorsque les informations sont connues.
- QTT doit pouvoir exprimer les usages linéaires/affins des ressources, buffers, handles, capteurs et preuves.
- Les régions et capacités doivent borner la durée de vie et les droits d'accès aux données.
- Une donnée sensible doit transporter une politique d'accès et de rétention ; les garanties dépendent aussi de l'hôte et ne doivent pas être prétendues par le seul type.

### Effets, River et concurrence

- Modéliser acquisition de mesure, horloge, réseau, stockage, simulation et actionnement comme effets explicites.
- Employer acteurs, supervision et continuations pour les systèmes réactifs et distribués.
- Distinguer déterminisme logique, ordre causal et ordre d'exécution.
- Les boucles de contrôle et tâches temps réel déclarent leurs échéances, budgets et comportements en cas de dépassement.

### Cells, propagateurs, FRP et Hab

- Relier chaque valeur dérivée à ses dépendances et à sa provenance.
- Séparer propagation de contraintes, recomputation incrémentale, événements et comportements temporels.
- Prévoir invalidation, rétractation, cycles, convergence, budgets et sémantique des erreurs.
- Pour les données scientifiques, conserver les versions des hypothèses et des observations ; une nouvelle mesure ne doit pas réécrire silencieusement l'histoire.
- Les visualisations Hab sont des vues des modèles typés, jamais leur source de vérité.

### Compilation et interopérabilité

- Chaque dialecte définit son élaboration vers une représentation commune et ses éventuels lowerings spécialisés.
- Les optimisations doivent préserver les invariants sémantiques pertinents : unités, effets, provenance, précision et preuves.
- Les imports/exports annoncent fidélité exacte, partielle ou avec perte ; les conditions de round-trip sont testées.
- Les backends spécialisés sont choisis selon leurs capacités réelles, pas selon le nom d'une cible.

## 6. Méthodes scientifiques et procédés d'ingénierie

Adopter un cycle commun pour chaque fonctionnalité ou domaine :

1. **Question** : formuler le problème, les utilisateurs, les hypothèses et les critères de réfutation.
2. **Modèle** : définir objets, dimensions, unités, variables, invariants et limites.
3. **Spécification** : écrire sémantique, préconditions, postconditions, effets et erreurs.
4. **Prototype isolé** : tester une tranche étroite sans fragiliser le chemin stable.
5. **Vérification** : preuves lorsque possibles, tests différentiels, propriétés, fuzzing et model checking.
6. **Validation empirique** : jeux de données indépendants, baselines, reproductibilité et analyse d'erreurs.
7. **Mesure** : temps, mémoire, allocations, énergie, latence, précision et coût de maintenance.
8. **Convergence** : intégrer uniquement si les contrats, diagnostics, documentation et CI sont satisfaits.
9. **Surveillance** : détecter les régressions, dérives de données, changements d'environnement et hypothèses invalidées.

Méthodes à rendre disponibles : TDD, property-based testing, fuzzing avec réduction, tests différentiels, mutation testing, tests métamorphiques, analyse statique, interprétation abstraite, model checking, preuve interactive, synthèse de programmes, expérimentation reproductible, analyse dimensionnelle, plans d'expérience, analyse de sensibilité, optimisation multiobjectif, AMDEC/FMEA et post-mortems sans blâme.

## 7. Incertitude et statut épistémique

Ne jamais fusionner les statuts suivants :

- **Observed** : mesure ou observation avec provenance.
- **Reported** : affirmation issue d'une source.
- **Inferred** : conclusion calculée sous hypothèses.
- **Hypothesis** : proposition à tester.
- **Model-dependent** : résultat conditionné par un modèle.
- **Tested** : comportement testé dans un périmètre défini.
- **Differentially validated** : concordance avec une référence indépendante donnée.
- **Verified** : propriété démontrée dans un système formel et sous hypothèses déclarées.
- **Proved** : théorème démontré dans le noyau de confiance déclaré.

Une confiance probabiliste n'est pas une preuve logique. Une preuve formelle ne valide pas automatiquement l'adéquation du modèle au monde réel.

## 8. Optimisation multiobjectif Green & Fast

Les optimisations doivent mesurer plusieurs dimensions, sans agréger arbitrairement leurs unités :

- latence et débit ;
- CPU et parallélisme ;
- mémoire maximale et allocations ;
- énergie estimée ou mesurée, avec précision de mesure ;
- trafic réseau et stockage ;
- précision numérique et stabilité ;
- coût de compilation et taille des artefacts ;
- complexité de vérification et surface de confiance.

Utiliser des frontières de Pareto et des profils de charge reproductibles. Ne pas annoncer une amélioration énergétique à partir du seul nombre d'instructions ou du temps CPU.

## 9. Sécurité, éthique et gouvernance des modèles

- Provenance et licences pour données, corpus, modèles et dépendances.
- Minimisation des données, contrôle d'accès, chiffrement et rétention.
- Séparation entre connaissance descriptive, recommandation normative et action.
- Explicitation des biais, populations couvertes et domaines de validité.
- Validation humaine pour les décisions à conséquences médicales, juridiques, financières ou physiques.
- Sandboxing des solveurs et adaptateurs ; limites de ressources et arrêt sûr.
- Aucune connaissance apprise ne modifie implicitement la sémantique du compilateur ou sa base de confiance.

## 10. Chantiers proposés

| ID | Chantier | Premier livrable | Dépendances |
|---|---|---|---|
| SCI-01 | Ontologie des objets scientifiques | vocabulaire minimal et schéma Evidence/Claim/Measure | Core, KnowledgeStore |
| SCI-02 | Quantités et unités | prototype Quantity/Dimension avec tests dimensionnels | types, elaborator |
| SCI-03 | Incertitude | types Distribution/Uncertainty et propagation documentée | stdlib, numérique |
| SCI-04 | Provenance et lignage | graphe de provenance versionné | Artifact, KnowledgeStore |
| SCI-05 | Temps et causalité | modèle horloges/événements/ordre causal | River, FRP |
| SCI-06 | Modèles dynamiques | dialecte Model/State/Transition et adaptateur ODE | MIR, effets |
| SCI-07 | Contraintes hybrides | interface SAT/SMT/CAS/optimisation par capacités | BCE, solver APIs |
| SCI-08 | Notations disciplinaires | pipeline parse → AST typée → validation → rendu | parser, LSP, Hab |
| SCI-09 | Validation scientifique | corpus reproductibles, tests métamorphiques et benchmarks | CI, Artifact |
| SCI-10 | Ressources et durabilité | profils CPU/mémoire/énergie/latence et attribution | River, observabilité |
| SCI-11 | Sécurité des données | politiques de provenance, accès et rétention | capabilities, hôtes |
| SCI-12 | Compilation sémantique | certificats de préservation des invariants par lowering | MIR, preuves |

## 11. Ordre de réalisation

**Vague 1 — socle transversal :** SCI-01, SCI-02, SCI-04 et SCI-09. Ces travaux fournissent les structures de connaissance, la métrologie, la provenance et la reproductibilité.

**Vague 2 — dynamique et incertitude :** SCI-03, SCI-05, SCI-06 et SCI-10. Connecter les modèles à River et à la réactivité Hab.

**Vague 3 — domaines et moteurs :** SCI-07, SCI-08 et SCI-11. Ajouter les dialectes disciplinaires et les adaptateurs sûrs.

**Vague 4 — préservation sémantique :** SCI-12. Certifier progressivement les transformations et les backends.

Ces vagues ordonnent les dépendances ; elles n'interdisent pas les prototypes parallèles. Chaque chantier reste isolé jusqu'à satisfaire ses critères.

## 12. Critères d'acceptation

Un domaine ne rejoint pas le chemin stable tant qu'il ne fournit pas :

- une grammaire ou un format d'entrée défini ;
- une représentation sémantique typée ;
- les unités, hypothèses, incertitudes et limites pertinentes ;
- une provenance traçable ;
- des exemples positifs et négatifs ;
- des tests de propriétés et jeux de référence ;
- une comparaison avec au moins un outil ou procédé reconnu lorsque cela est pertinent ;
- des mesures de performance et de ressources ;
- une documentation de l'état réel : spécifié, prototypé, testé, validé ou prouvé.

## 13. Références de recherche initiales

- Kumar, Pacak, Erdweg, *Incremental Computing by Differential Execution*, ECOOP 2025 : sémantique différentielle et propagation vérifiée des changements. https://doi.org/10.4230/LIPIcs.ECOOP.2025.20
- Díaz et al., *Incremental Certified Programming*, OOPSLA 2025 : raffinement incrémental et preuves compatibles avec les états incomplets. https://doi.org/10.1145/3763068
- Erdweg, Xu, Bitar, *Differential Execution with Lexical Tracing*, OOPSLA 2026 : traçage lexical, cache et correction formalisée des calculs incrémentaux. https://doi.org/10.1145/3798261
- *First-Class Verification Dialects for MLIR*, PLDI 2025 : sémantique et vérification comme éléments de première classe des IR extensibles.
- *Brack: A Verified Compiler for Scheme via CakeML*, CPP 2026 : compilation CPS et continuations avec correction formalisée.
- *Let It Flow*, PLDI 2026 : compilation vérifiée de graphes dataflow asynchrones, déterminisme et capacités.

Ces références inspirent des axes de recherche ; elles ne constituent ni des dépendances obligatoires ni des preuves concernant Heaven.


## 11. État de réalisation initial

Cette section suit les capacités réellement présentes dans le dépôt. Elle ne transforme pas les objectifs du programme en garanties implicites.

| Chantier | État au 2026-12-27 | Preuve dans le dépôt / limite |
|---|---|---|
| SCI-01 Ontologie scientifique | infrastructure existante, intégration disciplinaire à concevoir | `KnowledgeStore`, RDF/RDFS et ontologie existent ; pas de modèle scientifique commun complet |
| SCI-02 Quantités et unités | **prototype** | `src/science/quantity.zig`, tests rattachés à `zig build test`, contrat dans `docs/science/quantity.md` ; intégration au type checker Heaven absente |
| SCI-03 Incertitude | **prototype** | `src/science/uncertainty.zig` : intervalles bornés et opérations dimensionnelles, sans probabilités ni arrondi dirigé ; contrat dans `docs/science/uncertainty.md` |
| SCI-04 Provenance | infrastructure partielle existante | `Artifact` et provenance des assertions existent ; lignage interopérable de bout en bout non établi |
| SCI-05 Temps et causalité | planifié | timestamps et traces existent dans certains sous-systèmes ; sémantique unifiée absente |
| SCI-06 Modèles dynamiques | planifié | aucun environnement général ODE/PDE ou modèle hybride revendiqué |
| SCI-07 Solveurs et contraintes | infrastructure spécialisée existante | SMT/logic/e-graph existent par domaines ; orchestration certifiée générale absente |
| SCI-08 Notations disciplinaires | partiel | parseurs et formats ciblés existent ; couverture multidisciplinaire non établie |
| SCI-09 Validation reproductible | infrastructure de tests existante | tests, fuzzing et différentiel existent ; corpus scientifiques de référence à créer |
| SCI-10 Ressources et durabilité | partiel | télémétrie et budgets sont en cours de structuration ; attribution énergie/thermique portable non établie |
| SCI-11 Sécurité des données scientifiques | planifié | doit réutiliser les capacités et frontières de confiance existantes |
| SCI-12 Préservation sémantique | partiel | contrats d'interopérabilité et de round-trip existent ; couverture de toutes les cibles non établie |

### SCI-02 : périmètre exécutable actuel

Le prototype fournit des dimensions SI à sept exposants, des facteurs d'échelle rationnels, une valeur canonique SI et les opérations dimensionnelles élémentaires. Les conversions et opérations incompatibles disposent de tests négatifs. Les valeurs sont des `f64`, donc leur arithmétique n'est pas exacte. Les unités affines, parsing, sérialisation, intégration au langage et preuve formelle restent hors périmètre.

SCI-03 ajoute un intervalle fermé de valeurs possibles et les opérations d'arithmétique d'intervalles, avec rejet d'un diviseur contenant zéro. Ce modèle est distinct d'une distribution, d'un écart-type et d'un intervalle de confiance. Les calculs flottants ne garantissent pas encore l'inclusion par arrondi dirigé vers l'extérieur.

La CI du commit de cette PR doit être observée avant de passer le statut de SCI-02 de `prototype` à `tested`. Un run absent ou en attente ne vaut pas validation.

### Politique de progression

Chaque chantier doit passer explicitement par `specified`, `prototype`, `tested`, `differentially_validated`, `formally_verified` lorsque ces étapes s'appliquent. Un statut ultérieur ne peut être attribué que sur un artefact vérifiable : tests exécutés, corpus versionné, résultats comparatifs ou preuve contrôlée.
