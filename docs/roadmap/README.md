# Roadmap générale de Heaven

**État de ce document :** cadrage et découpage des chantiers. Les documents liés définissent les objectifs et gates ; ils ne prouvent pas que les fonctionnalités sont implémentées.

## Vision

Heaven est un langage principalement infixe, Green & Fast, à sémantique explicite, fondé sur un kernel dépendant évoluant vers Cubical HoTT, QTT, compilation vérifiable, runtime distribué de type Erlang et outillage auto-hébergé. Les abstractions doivent être utilisables dans le langage et l'écosystème, et non rester confinées au noyau.

## Programmes coordonnés

### A. Fondations du langage et du compilateur
1. [Kernel dépendant, QTT et Cubical HoTT](kernel-cubical-hott.md) : noyau canonique, chemins, univalence, HIT, interaction QTT.
2. [TDD, trous et développement guidé par les types](tdd-holes-proof-driven.md) : holes, métavariables, tactiques, tests générés et propriétés.
3. [Compiler Core/MIR et interopérabilité bidirectionnelle](compiler-core-mir-bidirectional.md) : passes vérifiables, provenance, round-trip exact/partiel/avec perte.
4. [HKT/HIT dans l'écosystème](hkt-hit-ecosystem.md) : kinds, abstractions composables, protocoles et bibliothèques.

### B. Exécution et distribution
5. [River](river-continuations-preemption.md) : continuations reprenables, préemption, scheduler, mailbox, streams et worker pool.
6. [Heaven OTP et MPST](otp-mpst-protocols.md) : sessions typées, processus, supervision, distribution et monitoring.
7. [Fédération et paquets](federation-packages.md) : identité, capabilities, protocoles, paquets signés et jobs distants.

### C. Confiance, intelligence et amélioration
8. [Base de confiance et proof-carrying code](trust-proof-carrying.md) : checker indépendant, certificats, provenance et sécurité.
9. [Auto-correction et optimisation transactionnelles](auto-correction-transactional.md) : diagnostics explicables, patches atomiques, validation indépendante et rollback.
10. [World Model, ontologie et science](world-model-ontology-science.md) : notations typées, CAS, e-graphs, raisonnement et provenance épistémique.

### D. Outillage et industrialisation
11. [Self-hosting et sortie progressive de Zig](self-hosting-heaven-toolchain.md) : migration de tous les outils propres à Heaven.
12. [Hab](hab-ecosystem.md) : projets, paquets, LSP, studios, workflows, déploiement et exploitation.

GREEN & FAST traverse les quatre programmes : benchmarks stratifiés, profiling, mesures de ressources, compilation/chargement/exécution et optimisation guidée par preuves. Les chantiers de mesure déjà ouverts restent suivis séparément : #500, #638, #719, #731, #732, #734 et #739.

## Dépendances et ordre des gates

- Le kernel et les contrats de types conditionnent QTT, HKT/HIT, MPST et les certificats.
- La sûreté des continuations et l'ownership conditionnent le transfert inter-workers ; ne pas lancer de parallélisme multi-cœur avant cette gate.
- Le Core/MIR et la provenance conditionnent compilation bidirectionnelle, self-hosting et proof-carrying code.
- La base de confiance conditionne l'auto-modification, les paquets signés et la fédération.
- Hab assemble les outils et bibliothèques mais ne doit pas devenir une autorité implicite sur les ressources de l'hôte.
- Le World Model/assistant reste séparé du kernel : les hypothèses ou sorties probabilistes ne changent jamais la sémantique du langage.

Les chantiers sont parallélisables au niveau des spécifications, contrats, tests et prototypes isolés. Les intégrations qui violent ces dépendances sont bloquées par gates explicites.

## Issues existantes à relier

- Architecture transverse : #481.
- Kernel / substitution / propriété : #469, #493.
- QTT et MIR : #681.
- MPST et runtime : #547, #666, #726, #467.
- Optimisation vérifiable et bootstrap : #407, #412, #638.
- Trust et sécurité distribuée : #706, #708, #713, #716, #709.
- Hab / Studio / VCS : #677, #701, #704.
- Ontologie et raisonnement : #703, #702.
- Build reproductible et composants : #476, #479, #477.
- Documentation et tests du parcours : #623, #631.

Ces liens sont des points d'entrée existants, pas une affirmation que chaque issue couvre la totalité du chantier correspondant.

## Discipline de preuve et d'explicabilité

Tout patch doit documenter :
- problème ou objectif ;
- faits observés, inférences et hypothèses ;
- alternatives et justification ;
- effets attendus et risques ;
- tests, mesures et résultats réellement obtenus ;
- garanties formelles et preuve correspondante, si elle existe.

États distincts : spécifié, prototypé, implémenté, testé, validé par différentiel, mesuré, vérifié par kernel, prouvé. Aucune promotion implicite d'un état vers un autre.

## Périmètre de cette première matérialisation

Douze branches dédiées ont été créées depuis le commit main observé `3eca10ccff744e6a4f5c328dfdcd8533ce0554b1`. Chaque branche contient un document de cadrage dédié. Ce sont des commits documentaires initiaux, pas encore des implémentations fonctionnelles. Les PR et gates CI doivent être ajoutées/validées avant intégration.
