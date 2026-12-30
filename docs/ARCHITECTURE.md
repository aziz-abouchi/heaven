# Architecture consolidée de Heaven

**Statut :** architecture cible consolidée et règles de convergence. Ce document organise les responsabilités et les interfaces ; il ne déclare pas les capacités prévues comme implémentées. Les contrats spécialisés et les états observés restent les références de détail.

## Chaîne de livraison et provenance

La provenance des sources, toolchains, composants runtime et artefacts est une frontière de confiance transversale, pas une simple annexe de release. L'inventaire préliminaire et ses limites sont suivis dans [SUPPLY_CHAIN_INVENTORY.md](architecture/SUPPLY_CHAIN_INVENTORY.md). Les contrats versioning/SBOM/provenance sont suivis par les issues [#740](https://github.com/aziz-abouchi/heaven/issues/740), [#790](https://github.com/aziz-abouchi/heaven/issues/790) et [#794](https://github.com/aziz-abouchi/heaven/issues/794). Aucun SBOM n'est considéré complet sans inspection de chaque artefact et validation des dépendances transitives.

## 1. Thèse : un système, plusieurs responsabilités

Heaven n'est ni une collection de douze produits indépendants, ni un monolithe où toutes les fonctions seraient fusionnées. C'est un système cohérent composé de couches aux frontières explicites.

> Une responsabilité sémantique = un propriétaire ; plusieurs consommateurs = des interfaces et contrats, pas des réimplémentations concurrentes.

On unifie les modèles, les formats, la gouvernance, les outils de validation et la provenance. On ne fusionne pas les concepts dont les garanties sont différentes.

Les objectifs directeurs restent : langage principalement infixe, Green & Fast, sémantique explicite, abstractions sans coût lorsqu'elles ne sont pas utilisées, gestion quantitative des ressources, vérification indépendante et trajectoire de self-hosting complet.

## 2. Architecture logique : six composants de premier rang

### 2.1 Heaven Language & Kernel

**Propriétaire :** sémantique du langage et validité des termes.

Regroupe :
- syntaxe de surface, parsing et élaboration ;
- système de types, univers, types dépendants, Π/Σ et inductifs ;
- QTT 0/1/ω et règles d'usage/effacement ;
- HKT et abstractions de kinds ;
- trajectoire Cubical HoTT : dimensions, chemins, composition, Glue/univalence et HIT ;
- effets et contrats de calcul.

Le kernel de confiance doit rester minimal. Les fonctionnalités de recherche, tactiques, solveurs et bibliothèques ne sont pas automatiquement dans le kernel.

**Séparation impérative :** CIC de base, QTT et Cubical HoTT sont des dimensions formelles articulées, pas des synonymes. La cible de recherche est Cubical HoTT avec HIT et QTT intégrés selon des règles calculatoires explicites. L'ajout d'une syntaxe ne constitue pas l'implémentation de sa sémantique.

### 2.2 Compiler & Semantic IR

**Propriétaire :** transformations de représentation et génération de code.

Regroupe :
- AST et élaboration vers Core ;
- Core canonique et typé ;
- MIR explicite, contrôle, effets et ressources ;
- passes, optimisations, analyses et backends ;
- interopérabilité et traduction bidirectionnelle.

Core et MIR ne sont pas deux langages concurrents : Core porte la structure sémantique de référence ; MIR expose les détails nécessaires à l'exécution et aux backends. Chaque transformation déclare préconditions, postconditions, provenance, informations préservées et pertes.

Les relations Heaven↔cible sont classées : exactes, réversibles modulo normalisation, partielles ou avec perte. Le retour cible→Heaven n'est pas artificiellement promis lorsqu'il n'existe pas d'inverse sémantique.

### 2.3 River Execution Platform

**Propriétaire :** exécution, ressources et cycle de vie des unités de calcul.

Regroupe :
- évaluation/exécution, continuations et handlers ;
- scheduler, tâches, mailboxes et streams ;
- ownership, mémoire et budgets QTT ;
- annulation, deadlines, backpressure et supervision de ressources ;
- primitives d'exécution locale et préparation au multi-worker.

River est le substrat d'exécution. Une continuation n'est transférable entre workers que si son état, ses ressources capturées et ses règles de reprise le permettent. Concurrence logique, préemption et parallélisme CPU sont trois propriétés distinctes.

### 2.4 OTP & Protocoles

**Propriétaire :** modèle de processus et correction des interactions.

OTP est le modèle de programmation de processus construit sur River :
- processus, GenServer/StateMachine, liens, moniteurs ;
- supervision, redémarrage, applications et registry ;
- distribution et cycle de vie des services.

MPST est le système transversal de protocoles :
- types globaux, locaux et endpoints ;
- projection, dualité, compatibilité, délégation et monitoring ;
- protocoles locaux et distribués, intégrés aux mailboxes River et aux processus OTP.

MPST n'est pas un deuxième scheduler ni un deuxième runtime. Il décrit et vérifie les interactions. Le typage d'une session ne prouve pas automatiquement terminaison distribuée, tolérance aux pannes ou récupération après partition. Ces propriétés ont des obligations séparées.

### 2.5 Hab & Developer Environment

**Propriétaire :** expérience de développement et framework applicatif.

Séparer trois éléments :
- **Hab** : framework web généraliste, utilisable pour des applications sans rapport avec Heaven ;
- **Heaven Web IDE / Studio** : application construite avec Hab ;
- **HDE** : ensemble d'outils et services de développement (REPL, LSP, debugger, profiler, process/resource managers, tests, diagnostics).

Le CLI, formatter, parser tooling, LSP, tests, outils de preuve, gestion de projets et outillage Hab sont des outils de l'écosystème Heaven. Leur implémentation doit migrer vers Heaven. Zig reste un bootstrap transitoire, jamais une dépendance architecturale permanente.

TDD, holes, métavariables, tactiques et feedback type-driven sont des capacités transversales de la boucle de développement, exposées par le langage, le REPL, le LSP et Hab. Ce ne sont pas des sous-systèmes de preuve concurrents.

### 2.6 Trust, Knowledge & Improvement

**Propriétaire :** statut épistémique, vérification indépendante et amélioration contrôlée.

Cette couche contient trois services distincts qui partagent les mêmes contrats de provenance :

1. **Proof System** : tactiques, recherche, CAS, SMT/SAT, e-graphs, synthèse et production de témoins.
2. **Proof Kernel / Trust Base** : checker petit et indépendant, validation des certificats et définition du TCB.
3. **Knowledge & Improvement** : ontologie, notations scientifiques typées, World Model, diagnostics, propositions de correction/optimisation et application transactionnelle autorisée.

Le Proof System propose ; le Proof Kernel décide. Le World Model collecte et relie des connaissances, mais ne modifie pas la sémantique du langage et ne transforme pas une hypothèse en théorème. Le moteur d'amélioration réutilise le même pipeline pour correction, optimisation et refactorisation, avec obligations distinctes.

Chaque changement conserve objectif, faits observés, inférences, hypothèses, alternatives, justification, risques, patch, validations et statut formel. Les mutations sont autorisées par origine et politique, atomiques, journalisées et réversibles.

## 3. Quatre programmes de livraison

Les six composants ci-dessus sont les frontières d'architecture. Pour le pilotage, ils se regroupent en quatre programmes. Les programmes ne créent pas de nouveaux runtimes ou formats concurrents.

| Programme | Composants principalement concernés | Résultat intégré |
|---|---|---|
| **A. Foundations** | Language & Kernel ; Compiler & Semantic IR | langage cohérent, Core/MIR, types, QTT, HoTT/HIT, compilation et interop |
| **B. Execution** | River ; OTP & Protocoles | exécution locale/distribuée, processus, supervision, MPST, ressources |
| **C. Trust & Intelligence** | Trust, Knowledge & Improvement | preuves, certificats, sécurité, ontologie, auto-correction et optimisation |
| **D. Product & Toolchain** | Hab & Developer Environment, avec contributions des trois autres | CLI, self-hosting, HDE, Hab, paquets, documentation et releases |

**GREEN & FAST traverse les quatre programmes.** Il ne constitue pas un cinquième produit ni un simple benchmark : il impose budgets, mesures, streaming, incrémentalité et absence de coût permanent pour les fonctionnalités non utilisées.

## 4. Concepts transversaux, sans duplication

| Concept | Placement unique | Consommateurs |
|---|---|---|
| HKT | Language & Kernel | stdlib, effets, composants, Hab |
| HIT | Language & Kernel / Proof System | protocoles, états, modèles scientifiques |
| QTT | Language & Kernel | Core/MIR, River, mémoire, sessions, budgets |
| MPST | OTP & Protocoles | River, fédération, Hab, bibliothèques |
| TDD / holes / tactiques | boucle Developer Environment, s'appuyant sur Proof System | CLI, REPL, LSP, tests |
| Auto-correction / optimisation | Knowledge & Improvement | compilateur, runtime, code généré et code soumis |
| World Model / ontologie | Knowledge & Improvement | sciences, CAS, recherche, documentation |
| Self-hosting | propriété de livraison de Product & Toolchain | tous les outils propres à Heaven |
| Fédération | extension distribuée de River + OTP + MPST | Hab, paquets, services et nœuds |
| Proof-carrying compilation | contrat Compiler ↔ Trust Base | toutes les passes et backends |
| Benchmarks / profiling | observabilité et qualité transversales | compilateur, runtime, outils et releases |

## 5. Garanties à ne jamais fusionner

La consolidation ne doit pas effacer les distinctions suivantes :

- égalité mathématique, équivalence, identité de processus et identité d'artefact ;
- typage, propriété QTT, sécurité mémoire et preuve de correction ;
- preuve HoTT d'une proposition et preuve de préservation d'une compilation ;
- correction du Core, correction du MIR, correction du backend et correction de l'exécution machine ;
- conformité MPST, progression, terminaison, tolérance aux pannes et reprise ;
- concurrence, préemption, parallélisme multi-cœur et distribution ;
- convergence CRDT, cohérence applicative et autorisation ;
- tests, fuzzing, validation différentielle, certificat et preuve formelle ;
- temps CPU, durée murale, mémoire RSS, énergie package et énergie par processus.

Une garantie est annoncée uniquement avec son objet, son périmètre, ses hypothèses, son vérificateur et son niveau de preuve.

## 6. Flux de données et chaîne de confiance

Source Heaven ou source étrangère → Frontend et élaboration → Language & Kernel → Core canonique → passes certifiables → MIR → River/HVM-HBC ou backends/FFI → exécution et observabilité.

En parallèle :
- Proof System produit des certificats/témoins ; Proof Kernel les vérifie indépendamment.
- World Model produit des connaissances/propositions avec provenance.
- Improvement produit un patch candidat, puis vérifie avant commit ou rollback.
- Hab/HDE fournit les interfaces de développement et d'exploitation.

Ce schéma est logique, pas une affirmation que tous les chemins sont actuellement implémentés. HVM/HBC reste une cible d'exécution/VM et ne remplace ni Core/MIR ni River. Les backends ne sont pas réputés corrects par simple présence d'un certificat sur une passe amont.

## 7. Modèle de coût : zéro coût lorsque non utilisé

- Les capacités optionnelles ne doivent pas imposer de coût runtime permanent lorsqu'elles ne sont pas utilisées.
- Les métadonnées de provenance et de preuve peuvent rester dans les artefacts de certification ou les sidecars, sans gonfler systématiquement l'IR d'exécution.
- Les moteurs de recherche et solveurs restent hors du chemin critique d'exécution.
- Les vérificateurs sont petits, déterministes, bornés et indépendants des producteurs.
- Les optimisations sont guidées par des profils reproductibles et doivent préserver les contrats sémantiques.
- Streaming et backpressure sont de bout en bout ; les files et buffers ont des limites et des métriques explicites.
- Le parallélisme de compilation et de validation est distinct du parallélisme du runtime.

## 8. Gouvernance et convergence des PR

Les anciens axes A–F de docs/spec/_workstreams.md sont conservés comme organisation de livraison détaillée, mais interprétés dans les quatre programmes et six composants ci-dessus. Les 12 chantiers documentaires #743–#754 sont des lots de travail, pas douze sous-systèmes de premier rang.

| PR | Rattachement consolidé |
|---|---|
| #743 | A — Language & Kernel |
| #744 | D — Developer Environment, avec Proof System |
| #745 | A — Compiler & Semantic IR |
| #746 | B — River |
| #747 | B — OTP & Protocoles |
| #748 | A — Language & Kernel, consommation par Hab/OTP |
| #749 | D — Product & Toolchain |
| #750 | C — Knowledge & Improvement |
| #751 | D — Hab |
| #752 | C — Trust Base |
| #753 | C — Knowledge & Improvement |
| #754 | B — extension fédérée de River/OTP/MPST |

Les PR spécialisées doivent rester petites et fusionnables, mais chaque changement architectural doit mettre à jour le contrat du composant propriétaire. Une PR ne crée pas un nouveau moteur si un moteur existant peut être étendu sans violation de ses invariants.

Avant fusion : CI requise réussie sur le HEAD exact, tests appropriés, documentation et état des garanties cohérents. Les dépendances sont explicites ; aucun merge ne transforme un prototype en capacité stable.

## 9. Séquence de consolidation

1. **Inventaire** : associer chaque module, fichier, API, store, test et contrat à un propriétaire unique ; identifier doublons et interfaces contradictoires.
2. **Contrats** : fixer les frontières Kernel/Core/MIR, Proof System/Proof Kernel, River/OTP/MPST et Hab/IDE/HDE.
3. **Réutilisation** : choisir un propriétaire pour chaque CAS, e-graph, KnowledgeStore, registre, cache et protocole ; interdire les secondes implémentations non justifiées.
4. **Intégration verticale** : livrer un parcours complet et vérifiable par composant, plutôt que multiplier les squelettes.
5. **Self-hosting** : migrer l'outillage en gardant un bootstrap reproductible et non circulaire.
6. **Mesure** : benchmarks contrôlés, profils de charge et budgets GREEN & FAST.
7. **Réduction de complexité** : supprimer les chemins morts et interfaces redondantes uniquement après preuve de non-usage et tests de migration.

## 10. Règle de changement architectural

Toute proposition de nouveau composant doit répondre à ces questions :
1. Quelle responsabilité existante ne peut pas le posséder ?
2. Quel invariant ou contrat exige une frontière séparée ?
3. Quelles données et API sont réutilisées ?
4. Quel coût permanent et quelles dépendances ajoute-t-il ?
5. Comment est-il testé, vérifié, observé et retiré ?

Sans réponse démontrée, le nouveau composant reste une bibliothèque, un module ou un lot de travail, pas une nouvelle couche d'architecture.
