# Pilotage des chantiers Heaven — cinq rails

**Date de synchronisation :** 2026-12-27
**Baseline :** `main` après fusion du socle scientifique, du validateur SSA V1 et du runtime réactif Hab, commit `68329909301a00437063c779218f706fff715830` (2026-12-27).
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

Voir `_integration_contracts.md`, `_runtime_execution_audit.md` et `_heaven_otp_hkt_hit.md` pour les contrats détaillés.

## Contrat transversal Green & Fast / dualité / preuves

Le contrat détaillé est dans `_green_fast_bidirectional_proof_contract.md`. Il s'applique aux cinq rails sans créer un sixième compilateur ni un second magasin d'artefacts.

- Le chemin d'exécution reste compact et ne lance pas de recherche de preuve.
- Le chemin de certification vérifie des certificats locaux, versionnés et liés aux profils sémantiques.
- Le chemin de recherche (SMT, SAT, CAS, e-graphs, induction) produit des témoins, jamais une certification par autorité propre.
- Les traductions déclarent leur classe : exacte, modulo normalisation, partielle ou avec perte.
- Les dualités déclarent leurs objets, morphismes, lois, domaines et preuves.
- Le mode rapide ne peut pas produire un statut `[PROVED]`. Les artefacts de production soumis à une exigence formelle doivent passer le mode certifié.

**Critère commun :** aucun composant ne peut être promu `formally_proven` sur la seule base de tests, de fuzzing, de hashes ou d'une CI verte.

## Chantiers parallèles actifs

| Chantier | Rail | État vérifié au 2026-12-26 | Prochaine sortie |
|---|---|---|---|
| Noyau cubique | A/D | cible HoTT cubique computationnelle décidée ; PR #112 fusionnée ; implémentation cubique non revendiquée | audit unique des représentations, substitutions, conversion et chemins de vérification |
| HKT | B | architecture décrite dans `_heaven_otp_hkt_hit.md` ; implémentation non vérifiée | kind system minimal, polymorphisme de constructeurs et tests négatifs |
| HIT | A/B/D | cible alignée sur le calcul cubique ; HIT natifs non implémentés | schémas admissibles, éliminateurs et règles de calcul mécanisés |
| Heaven OTP | B/C | architecture proposée ; composants River existants partiels | contrat Service/StateMachine local puis supervision |
| River | C | mailbox et continuations partielles ; préemption complète non établie | scheduler relié à une machine d'exécution reprenable |
| Hab | C | IDE/REPL/dashboard fragmentés ; renderer et debugger incomplets | Type/Protocol/Supervisor Studio sur événements réels versionnés |
| Bootstrap | A/C | frontière Zig/Heaven-native documentée | inventaire de migration par composant, Core/MIR/QBE en Heaven |
| BCE / providers | A/E | contrat BCE spécifié ; planner pur à provider unique ajouté dans `src/backend/capability_equalization.zig`, tests enregistrés dans `build.zig` ; registre dynamique, composition et exécution non implémentés | connecter les exigences de capacités au MIR/backend, puis ajouter manifests versionnés et matching contractuel |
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

## Typed MIR M0 — état au 2026-12-27

| PR | Rail | État vérifié | Prochaine sortie |
|---|---|---|---|
| #256 — Typed MIR M0 sur main courant | A/B | index stable des signatures Core, liaison vérifiée à `FnDef`, projection `signatureParameter(store, index)` vers le registre canonique avec quantité QTT et type-expression Core ; tests de conservation CoreLowerer et intégration ajoutés ; CI du HEAD à suivre | table `Reg -> ValueInfo` pour résultats d'instructions, appels et phi ; propagation dans les transformations ; validation SSA typée |

Cette tranche ne revendique pas une MIR entièrement typée : seuls les paramètres de fonctions utilisateur ayant une signature déclarée sont projetables. Les valeurs de résultat et les jonctions de contrôle restent à couvrir. Le contrat d'architecture est décrit dans `_mir_typed_values.md` et l'audit d'implémentation dans `_mir_typed_m0_audit.md`.




## Versionnement de l'écosystème — 2026-12-27

La convention publique est SemVer 2.0.0. Les versions candidates de la roadmap sont des objectifs de release, jamais des tags ou déclarations de stabilité automatiques. La politique normative est `_versioning_policy.md`.

Heaven, River, Hab, la stdlib, les ABI, les formats d'artefacts et les protocoles possèdent des versions indépendantes. Un bundle distribué doit déclarer sa matrice de compatibilité. Les incréments techniques M*/R*/H*/P*/I*/BCE sont des identifiants de lots, pas des versions publiques.

**Baseline de cette mise à jour :** main après fusion du socle scientifique, commit `201946c848d25b4ec13fe34512cc84bb05229e23`. Les branches de travail doivent être resynchronisées après chaque fusion ; les SHA et runs CI sur le HEAD exact sont l'autorité.
