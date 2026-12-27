# Pilotage des chantiers Heaven — cinq rails

**Date de synchronisation :** 2026-12-27
**Baseline :** `main` resynchronisée sur le commit `d8e03e2` (2026-12-27).
**Règle :** avancer en parallèle avec des lots indépendants, des contrats stables et des niveaux de garantie explicites.

## Rails

| Rail | Périmètre | Critère de passage |
|---|---|---|
| **A — Fondation** | Core, MIR, représentations typées, backends, différentiel, compilation vérifiée et noyau cubique | CI de référence verte ; chaque forme MIR est testée ou explicitement rejetée ; noyau limité et auditable |
| **B — Langage** | syntaxe infixe, clauses équationnelles, élaboration, HKT, QTT, stdlib, preuves et HIT | règles de formation/élaboration explicites ; exemples exécutables ou rejets précis ; spécialisation et exhaustivité testées |
| **C — River / Hab** | continuations, effets, scheduler, acteurs, Heaven OTP, supervision, préemption, distribution, observabilité et Workbench | parcours local de bout en bout avec ownership, annulation, budgets, traces et mesures fidèles |
| **D — Recherche fondamentale** | HoTT cubique, CAT, mécanisation, sémantique, calcul différentiel et preuves | spécification ou prototype isolé ; aucune modification implicite du chemin stable |
| **E — Sciences et ingénierie** | métrologie, unités, incertitude, causalité, provenance, modèles disciplinaires, simulation et validation empirique | objets sémantiques typés, hypothèses et limites explicites, corpus reproductibles, provenance et mesures ; aucune prétention de preuve sans mécanisation |

## Convergence

- **Heaven** porte la syntaxe, les types, les effets, les invariants de propriété, les représentations sémantiques et les preuves.
- **River** porte l'exécution : tâches, continuations, ordonnanceur, acteurs, supervision, ressources et transport.
- **Hab** porte l'atelier : édition, dialogue, projets, compilation, tests, revue, visualisation et observabilité.
- **Artifact** (`src/core/artifact.zig`) est l'enveloppe d'échange versionnée. Pas de second registre d'artefacts.
- **KnowledgeStore** et les moteurs existants restent propriétaires de leurs données. Pas de second CAS, e-graph, ontologie ou magasin conversationnel.
- **Zig** est un bootstrap/adaptateur transitoire. Chaque composant Zig doit avoir une trajectoire Heaven-native ou une justification de primitive hôte.
- Les événements et mesures Hab sont versionnés, horodatés, sourcés et marquent leur disponibilité/précision. Une donnée absente n'est jamais un zéro.
- Le philosophe/agent propose ; il ne modifie pas seul le dépôt, ne fusionne pas, ne déploie pas et ne change jamais la base de confiance.

Voir `_integration_contracts.md`, `_runtime_execution_audit.md`, `_heaven_otp_hkt_hit.md` et [`_cross_disciplinary_foundations.md`](./_cross_disciplinary_foundations.md) pour les contrats détaillés.

## Chantiers parallèles actifs

Le rail E est piloté par douze chantiers SCI-01 à SCI-12. La première vague est SCI-01 (ontologie des objets scientifiques), SCI-02 (quantités et unités), SCI-04 (provenance) et SCI-09 (validation reproductible). Le programme est détaillé dans [les fondations scientifiques](./_cross_disciplinary_foundations.md). SCI-02 dispose d'un prototype Zig autonome de quantités SI et SCI-03 d'un prototype d'intervalles bornés ; les deux sont branchés à `zig build test` et documentés dans [`docs/science/quantity.md`](../science/quantity.md) et [`docs/science/uncertainty.md`](../science/uncertainty.md). Aucun n'est encore intégré au système de types Heaven, et l'arithmétique d'intervalles ne garantit pas encore l'arrondi dirigé.

| Chantier | Rail | État vérifié au 2026-12-26 | Prochaine sortie |
|---|---|---|---|
| Noyau cubique | A/D | cible HoTT cubique computationnelle décidée ; PR #112 fusionnée ; implémentation cubique non revendiquée | audit unique des représentations, substitutions, conversion et chemins de vérification |
| HKT | B | architecture décrite dans `_heaven_otp_hkt_hit.md` ; implémentation non vérifiée | kind system minimal, polymorphisme de constructeurs et tests négatifs |
| HIT | A/B/D | cible alignée sur le calcul cubique ; HIT natifs non implémentés | schémas admissibles, éliminateurs et règles de calcul mécanisés |
| Heaven OTP | B/C | architecture proposée ; composants River existants partiels | contrat Service/StateMachine local puis supervision |
| River | C | mailbox et continuations partielles ; préemption complète non établie | scheduler relié à une machine d'exécution reprenable |
| Hab | C | IDE/REPL/dashboard fragmentés ; renderer et debugger incomplets | Type/Protocol/Supervisor Studio sur événements réels versionnés |
| Bootstrap | A/C | frontière Zig/Heaven-native documentée | inventaire de migration par composant, Core/MIR/QBE en Heaven |
| Target-Native First | A | contrat Reuse/Adapt/Lower/Implement, profils JVM/BEAM documentés ; aucun backend JVM/BEAM implémenté | établir une vertical slice minimale après audit des sémantiques natives |
| Pattern dispatch | B | cascade ordonnée actuelle ; préservation de l'ordre documentée | tests exhaustivité, clauses inaccessibles, gardes et effets |
| QTT / mémoire | A/B/C | signatures et prototypes existants ; enforcement complet non établi | multiplicités MIR, ownership et régions de bout en bout |

## État des PR synchronisées

| PR | État vérifié au 2026-12-26 | Suite |
|---|---|---|
| #102 — charte Green & Fast / streams resource-aware | fusionnée, CI verte sur le HEAD fusionné | appliquer les budgets aux implémentations réelles |
| #103 — harness de benchmark | fusionnée, CI verte sur le HEAD testé | étendre corpus et baselines externes |
| #104 — dequeue FIFO amorti | fusionnée, optimisation algorithmique locale | mesurer coût, copies et allocations |
| #105 — intégrité épistémique / développement conversationnel | fusionnée (`d846107`), CI verte sur le HEAD exact | intégrer les contrats sans systèmes parallèles |
| #107 — contrats Heaven/River/Hab | fusionnée (`6eb7d55`) | appliquer les contrats au parcours vertical |
| #110 — transfert owned de mailbox | fusionnée (`4351842`) ; CI verte sur HEAD exact `92f36b4` | mesurer les coûts de bout en bout ; ne pas généraliser à toute la chaîne de messages |
| #111 — formalisation Heaven / interop Pony | fermée, remplacée par PR #117 | suivre la PR #117 |
| #112 — fondation HoTT cubique computationnelle | fusionnée (`dd99aa0`), CI verte sur le HEAD exact | prototyper les règles cubiques et comparer CCHM / Cartesian |
| #113 — Heaven OTP, HKT et HIT | fusionnée (`15f58b2`) ; CI verte sur le HEAD exact `1dbf825` | intégrer les comportements dans River/Hab et mécaniser HKT/HIT |
| #114 — audit du noyau cubique | fusionnée (`6d3c83e`) ; CI verte sur le HEAD exact `8c4c929` | corriger application, conversion et règles cubiques avant extension du noyau |
| #115 — Target-Native First JVM/BEAM | fermée, remplacée par PR #124 | suivre la PR #124 |
| #117 — formalisation Heaven / interop Pony | fusionnée (`63f6d92`) ; CI verte sur le HEAD exact `27dde925` | poursuivre la mécanisation cubique et l'interop par tranches vérifiées |
| #118 — Target-Native First JVM/BEAM | fermée, remplacée par PR #124 après resynchronisation du main | suivre la PR #124 |
| #120 — contrat de validation SSA V1 | fermée, remplacée par PR #125 sur la base `63f6d92` | valider la revue et la CI du contrat SSA V1 |
| #124 — Target-Native First + bidirectionnel | ouverte ; HEAD `edc4ae0` ; CI en cours | valider la CI puis prototyper profils et vertical slices JVM/BEAM |
| #125 — contrat de validation SSA V1 | reconstruction sur le `main` courant ; CI à lancer | préciser les invariants d'entrée/CFG puis implémenter V1a |
| #205 — Hab cellules / propagateurs | branche historique, remplacée pour resynchronisation par PR #254 | ne pas fusionner la branche obsolète ; conserver comme provenance |
| #231 — MIR typée M0 | branche historique, remplacée pour resynchronisation par PR #256 | ne pas fusionner la branche obsolète ; conserver comme provenance |
| #238 — MPST dualité polarisée | branche historique, remplacée pour resynchronisation par PR #252 | ne pas fusionner la branche obsolète ; conserver comme provenance |
| #246 — programme scientifique + prototypes SI / incertitude | ouverte, draft ; branche à jour sur `main`, mergeable ; CI en cours sur le HEAD actuel | revue SCI-02/03, résultat CI puis validation des prototypes avant changement de statut |
| #252 — choix MPST binaires polarisés | ouverte, draft ; 5 commits en avance, à jour sur `main`, mergeable ; CI en cours | vérifier dualité, traces, tests multipartites et limites de projection |
| #254 — Hab cellules / propagateurs | ouverte, draft ; 16 commits en avance, à jour sur `main`, mergeable ; CI en cours | vérifier runtime, contrats Web Components, miroirs et tests de domaine Knowledge |
| #256 — liaison signatures/QTT MIR M0 | ouverte, draft ; 10 commits en avance, à jour sur `main`, mergeable ; CI en cours | valider la conservation des signatures et des quantités, puis poursuivre M1 par valeur SSA |


Les SHA et runs GitHub sont l'autorité en cas de divergence. Une CI verte ne prouve pas la correction sémantique ; un test différentiel n'est pas un théorème.

## Règles anti-interférence

1. La baseline Core/MIR/différentielle est bloquante pour toute fusion qui la touche.
2. Chaque lot modifie ensemble le code, les tests et la documentation de son niveau.
3. Une capacité est marquée `planned`, `prototype`, `partial`, `implemented`, `tested`, `demonstrated` ou `formally_proven`. Une spécification ne vaut pas implémentation.
4. Le rail D ne modifie pas le comportement par défaut du compilateur/runtime sans preuve, tests et décision explicite.
5. Les prototypes River progressent indépendamment, mais leur intégration passe par les contrats de tâches, effets, propriété et ressources.
6. Les benchmarks distinguent les mesures, calculs et estimations. Une amélioration algorithmique n'est pas un gain mesuré.
7. Après une fusion, les branches dépendantes sont resynchronisées et leurs contrôles CI relancés.
8. Ne pas annoncer de travail en arrière-plan : une opération n'est faite qu'après confirmation de son résultat.

## Politique de travail

- Garder au plus deux lots réellement actifs par rail ; le backlog reste libre.
- Préférer des PR indépendantes, de taille cohérente, avec HEAD et CI identifiables.
- Ne pas merger une PR draft avant revue, CI verte sur le HEAD exact et vérification de la mergeabilité.
- Après une fusion, resynchroniser les branches dépendantes et vérifier les changements de base.
- Ne pas prétendre à du travail en arrière-plan : une opération n'est annoncée comme faite qu'après confirmation du résultat.

## Exigence transversale : compilation/transpilation bidirectionnelle

Toute intégration cible doit spécifier le chemin Heaven → cible et le chemin cible → Heaven. Les transformations ne sont pas présumées inverses : chaque paire déclare sa fidélité (Exact, Normalized, Partial, Lossy), ses lois de round-trip, sa provenance, ses métadonnées résiduelles, ses pertes et ses tests sémantiques. Le contrat normatif est `docs/spec/_target_native_compilation.md`. Cette exigence s'applique à toutes les cibles et tous les formats, y compris QBE et WASM.

