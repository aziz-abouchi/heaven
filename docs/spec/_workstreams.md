# Pilotage des chantiers Heaven — cinq rails coordonnés

**Date de synchronisation :** 2026-12-27  
**Baseline vérifiée :** `main` à `a2f799053ecfb32d662220c141df5fb6a332b390`.  
**Règle :** avancer en parallèle avec des lots indépendants, des contrats stables, des dépendances explicites et des niveaux de garantie vérifiables. Les lignes de l'ancien tableau PR ci-dessous sont un historique du 2026-12-26, pas un état courant.

## Rails

| Rail | Périmètre | Critère de passage |
|---|---|---|
| **A — Fondation** | Core, MIR, représentations typées, backends, différentiel, compilation vérifiée et noyau cubique | CI de référence verte ; chaque forme MIR est testée ou explicitement rejetée ; noyau limité et auditable |
| **B — Langage** | syntaxe infixe, clauses équationnelles, élaboration, HKT, QTT, stdlib, preuves et HIT | règles de formation/élaboration explicites ; exemples exécutables ou rejets précis ; spécialisation et exhaustivité testées |
| **C — River / Hab** | continuations, effets, scheduler, acteurs, Heaven OTP, supervision, préemption, distribution, observabilité et Workbench | parcours local de bout en bout avec ownership, annulation, budgets, traces et mesures fidèles |
| **D — Recherche** | HoTT cubique, CAT, ontologies, notations disciplinaires, Leibniz-MIR, essaim et mécanisation | spécification ou prototype isolé ; aucune modification implicite du chemin stable |\n| **E — Interop / BCE** | profils sémantiques, imports/exports bidirectionnels, providers, WASI Component Model, ABI, acquisition et projection de capacités | round-trip et pertes explicites ; planner déterministe ; priorité aux capacités natives ; aucune équivalence non démontrée |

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
| Pattern dispatch | B | cascade ordonnée actuelle ; préservation de l'ordre documentée | tests exhaustivité, clauses inaccessibles, gardes et effets |
| QTT / mémoire | A/B/C | signatures et prototypes existants ; enforcement complet non établi | multiplicités MIR, ownership et régions de bout en bout |\n| BCE / providers | A/E | contrat BCE spécifié ; planner pur à provider unique ajouté dans `src/backend/capability_equalization.zig`, tests enregistrés dans `build.zig` ; registre de providers, composition et exécution non implémentés | connecter les exigences de capacités au MIR/backend, puis ajouter manifests versionnés et matching contractuel |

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


## Synchronisation GitHub — 2026-12-27

Baseline courante vérifiée : `main` = `a2f799053ecfb32d662220c141df5fb6a332b390`. Les PR suivantes sont ouvertes d'après la recherche GitHub effectuée pendant cette synchronisation ; leur statut CI doit être vérifié sur leur HEAD exact avant toute fusion :

| PR | Sujet | État observé | Relation entre chantiers |
|---|---|---|---|
| #199 | BCE : contrat, premier planner et tests | ouverte, draft | A/E ; tranche BCE sans runtime de providers |
| #198 / #182 / #126 | validation des schémas MCP | ouvertes | D ; sécuriser les contrats d'outils et leurs arguments |
| #197 | extraction JSON native pour MCP | ouverte | D ; parsing sans hypothèse fragile |
| #196 | propriétés réactives Hab Web Components | ouverte | C ; propriétés réactives et contrat DOM |
| #195 / #124 | Target-Native First et compilation bidirectionnelle | ouvertes | A/E ; profils et provenance |
| #194 / #193 / #173 | durcissement réseau et capabilities TCP/TLS | ouvertes | C/E ; scopes, timeouts et handles |

### Règle de synchronisation continue

- Chaque changement de contrat doit mettre à jour le document propriétaire et l'index si nécessaire dans le même lot.
- Les tests du planner BCE sont des tests unitaires locaux ; ils ne prouvent ni l'équivalence sémantique d'un provider ni la conformité d'un backend.
- Les contrats WASI 0.3.3, River continuations/QTT et Hab Web Components restent des rails autonomes : BCE les référence, mais ne les absorbe pas.
- Toute dépendance nouvelle doit être inscrite dans le graphe des chantiers avant d'être introduite dans le build.
- Une PR de documentation ne doit pas être présentée comme une implémentation ; une implémentation non testée doit garder un statut explicite.
