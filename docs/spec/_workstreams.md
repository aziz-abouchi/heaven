# Pilotage des chantiers Heaven — six rails

**Date de synchronisation :** 2026-12-27 (mise à jour de la tranche de travail)  
**Baseline :** `main` observé au démarrage de cette synchronisation ; SHA exact à lire dans les métadonnées de branche GitHub.  
**Règle :** avancer en parallèle avec des lots indépendants, des contrats stables et des niveaux de garantie explicites.

## Rails

| Rail | Périmètre | Critère de passage |
|---|---|---|
| **A — Fondation** | Core, MIR, représentations typées, backends, différentiel, compilation vérifiée et noyau cubique | CI de référence verte ; chaque forme MIR est testée ou explicitement rejetée ; noyau limité et auditable |
| **B — Langage** | syntaxe infixe, clauses équationnelles, élaboration, HKT, QTT, stdlib, preuves, HIT et socle Cells/Derived/Propagators, Event/Behavior | règles de formation/élaboration explicites ; exemples exécutables ou rejets précis ; spécialisation et exhaustivité testées |
| **C — River / Hab** | continuations, effets, scheduler, acteurs, Heaven OTP, supervision, préemption, distribution, observabilité, Workbench et moteur réactif Hab, bindings DOM et adaptateurs FRP | parcours local de bout en bout avec ownership, annulation, budgets, traces et mesures fidèles |
| **D — Recherche** | HoTT cubique, CAT, ontologies, notations disciplinaires, Leibniz-MIR, essaim et mécanisation | spécification ou prototype isolé ; aucune modification implicite du chemin stable |
| **E — Interop / BCE** | Target-Native First, contrats de capacités, providers, imports/exports bidirectionnels, WASI/WIT/ABI et fidélité des mappings | sélection déterministe explicable ; versions/provenance verrouillées ; aucun affaiblissement sémantique ou d'autorité |
| **F — Productisation web** | Hab comme suite web livrable : build, runtime navigateur, routing, formulaires, sécurité, SSR optionnel, accessibilité, tests E2E, observabilité et déploiement | application exemple reproductible ; tests multi-navigateurs ; sécurité vérifiée ; budgets et rollback exercés |

## Convergence

Le rail F est transverse au rail C : il ne redéfinit pas la sémantique Hab/River, mais transforme les composants existants en une suite web testable et exploitable. Voir [`_hab_production_readiness.md`](./_hab_production_readiness.md) pour l'audit et les critères d'acceptation. La couche FRP est suivie dans [PR #204](https://github.com/aziz-abouchi/heaven/pull/204) et sa spécification `_hab_frp.md` : elle appartient à l'API temporelle de Hab, repose sur les types et le substrat réactif de Heaven, et s'exécute avec les services d'ordonnancement/annulation de River.

- **Heaven** porte la syntaxe, les types, les effets, les invariants de propriété, les représentations sémantiques et les preuves.
- **River** porte l'exécution : tâches, continuations, ordonnanceur, acteurs, supervision, ressources et transport.
- **Hab** porte le framework et la suite web : Web Components, composition UI, routing, formulaires, runtime navigateur, intégration WASM, build/packaging et outillage de développement.
- **Artifact** (`src/core/artifact.zig`) est l'enveloppe d'échange versionnée. Pas de second registre d'artefacts.
- **KnowledgeStore** et les moteurs existants restent propriétaires de leurs données. Pas de second CAS, e-graph, ontologie ou magasin conversationnel.
- **Zig** est un bootstrap/adaptateur transitoire. Chaque composant Zig doit avoir une trajectoire Heaven-native ou une justification de primitive hôte.
- Les événements et mesures Hab sont versionnés, horodatés, sourcés et marquent leur disponibilité/précision. Une donnée absente n'est jamais un zéro.
- Le philosophe/agent propose ; il ne modifie pas seul le dépôt, ne fusionne pas, ne déploie pas et ne change jamais la base de confiance.

Voir `_integration_contracts.md`, `_runtime_execution_audit.md` et `_heaven_otp_hkt_hit.md` pour les contrats détaillés.

## Chantiers parallèles actifs

| Chantier | Rail | État vérifié au 2026-12-27 | Prochaine sortie |
|---|---|---|---|
| Noyau cubique | A/D | cible HoTT cubique computationnelle décidée ; PR #112 fusionnée ; implémentation cubique non revendiquée | audit unique des représentations, substitutions, conversion et chemins de vérification |
| HKT | B | architecture décrite dans `_heaven_otp_hkt_hit.md` ; implémentation non vérifiée | kind system minimal, polymorphisme de constructeurs et tests négatifs |
| HIT | A/B/D | cible alignée sur le calcul cubique ; HIT natifs non implémentés | schémas admissibles, éliminateurs et règles de calcul mécanisés |
| Heaven OTP | B/C | architecture proposée ; composants River existants partiels | contrat Service/StateMachine local puis supervision |
| River | C | mailbox et continuations partielles ; préemption complète non établie | scheduler relié à une machine d'exécution reprenable |
| Hab | C/F | framework web en construction : MVU, renderer, routeur, adaptateur Web Components, pont runtime WASM et réactivité prototype ; non production-ready | bindings réactifs compilés, routing/forms, build reproductible, tests multi-navigateurs et intégration des effets River |
| Bootstrap | A/C | frontière Zig/Heaven-native documentée | inventaire de migration par composant, Core/MIR/QBE en Heaven |
| Pattern dispatch | B | cascade ordonnée actuelle ; préservation de l'ordre documentée | tests exhaustivité, clauses inaccessibles, gardes et effets |
| Réactivité / propagateurs | B/C | bibliothèque monotone V0/V1.2 existante ; prototype Hab cells/derived/transactions/scopes dans PR #205 ; validation CI sur HEAD en cours | KnowledgeCell, provenance/rétractation, typage Heaven-native, extraction MIR, ordonnanceur River et bindings DOM navigateur |
| QTT / mémoire | A/B/C | signatures et prototypes existants ; enforcement complet non établi | multiplicités MIR, ownership et régions de bout en bout |
| Backend JavaScript MIR | A/E | PR #207 : contrat backend + profils `standalone`, `browser`, `node`, `deno`, `bun` ; aucun émetteur MIR JS ; MIR SSA pleinement typée non encore réalisée | M0-M2 MIR typée, puis JS-0/JS-1 et conformité par profil |
| Hab Web Target | C/E/F | architecture et manifeste v1 documentés dans PR #206 ; smoke test CI, pas encore de backend MIR JS réutilisable | émetteur JS générique, packaging déterministe, validation réelle des artefacts et tests navigateur |
| Production web | C/F | audit de maturité PR #203 ; application expérimentale, non production-ready | build reproductible, sécurité CSP, routing/forms, E2E Chromium/Firefox/WebKit, accessibilité et rollback |
| Réactivité Hab | B/C | prototype JS cells/derived/propagators/scopes ; ajout d'un test de graphe derived multi-niveau sur transactions atomiques ; CI du nouveau HEAD à confirmer | epochs/transactions formelles, erreurs récupérables, cycles, QTT scopes, instrumentation et tests property-based |
| FRP Hab | B/C | couche temporelle Event/Behavior spécifiée dans PR #204 ; substrat réactif JS prototype dans #205 ; pas d'implémentation FRP complète | horloges virtuelles, événements typés, sample/snapshot, intégration MVU/Web Components, propagation transactionnelle sans glitches et tests des invariants |
| Sécurité des capacités | A/C/E/F | séparation capability sémantique / support backend / permission hôte spécifiée, enforcement transversal incomplet | capability manifests, policy tests, CSP, imports minimaux, révocation et audit de provenance |
| ABI hôte WASM | C/E/F | 22 déclarations externes cataloguées ; CI initiale a révélé un test d'artefact en CommonJS lancé comme ES module ; correction ESM poussée, nouveau run en cours ; fallbacks Proxy encore présents | valider l'introspection réelle du WASM construit, puis registre d'adaptateurs versionné, refus fermé, validation mémoire et tests de permissions |
| Interopérabilité bidirectionnelle | A/E | contrats Target-Native First et fidélité documentés ; round-trip non généralisé | registre de mappings, provenance, tests round-trip et pertes explicitement diagnostiquées |


## État des PR synchronisées

| PR | État vérifié au 2026-12-27 | Suite |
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
| #196 — propriétés réactives Hab | ouverte ; adapter Web Components et propriétés typées | intégrer les scopes réactifs et vérifier le rendu ciblé |
| #199 — BCE provider planner | ouverte ; planner déterministe partiel | registre versionné, provenance et raccordement backend |
| #200 — ownership continuations River | ouverte ; audit snapshot/restore | choix one-shot ou multi-shot QTT avant scheduler |
| #201 — conformance WASI | ouverte ; niveaux WIT/bindings/émission/exécution séparés | composant réellement émis et exécuté |
| #203 — productisation Hab | ouverte ; audit de maturité | gates E2E, sécurité et livraison |
| #204 — Hab FRP | ouverte ; spécification renommée `_hab_frp.md`, sémantique Event/Behavior proposée pour Hab | implémenter la couche temporelle Hab sur le socle Cells/Transactions Heaven |
| #205 — reactive cells / Hab | ouverte ; 21 tests ciblés avaient passé sur `db20666` ; test additionnel de graphe derived multi-niveau ajouté sur le nouveau HEAD, CI à confirmer | sémantique Heaven-native, propagateurs de contraintes, ownership QTT et intégration compilateur/River |
| #206 — Hab Web Target | ouverte ; contrat framework/backend séparé, schéma manifeste et smoke test | implémenter l'émetteur JS MIR générique puis brancher packaging web |
| #207 — backend JavaScript MIR | ouverte ; audit JS-0 documenté ; prérequis MIR SSA typée M0-M2 explicité ; aucun émetteur implémenté | migrer les types logiques/représentations jusqu'à MIR avant JS-1 |
| #208 — ABI hôte WASM | ouverte ; 25 imports catalogués sur trois sources ; test d'artefact ESM ; imports `js_ollama_query` et `send_proof_response` découverts puis catalogués ; XHR local protégé par opt-in hôte ; `send_proof_response` stub dans REPL-frame et `send_work_steal_response` sans adaptateur ; source inventory et introspection réelle du WASM vertes sur HEAD `26464ac` ; CI complète encore en cours | confirmer l'introspection de l'artefact, étendre le refus fermé aux runtimes Proxy et documenter les permissions effectives |
| #210 — backends JVM/BEAM | A/E | contrats de lowering local, interop Java/OTP, QTT, BCE, provenance et vérification ; documentation uniquement | audit et prototypes bloqués par Typed MIR M0-M2 |
| #221 — Typed MIR M0 | A/B/E | index stable des signatures déclarées, statut de correspondance par fonction et tests de conservation CoreLowerer ; CI en cours | mapping explicite des paramètres MIR vers la signature, puis ValueInfo par registre |
| #221 — Typed MIR M0 signature preservation | A/B | audit M0, test CoreLowerer des cinq quantités et premier raccordement `FnDef.signature` avec index stable et états `absent/arity_mismatch/parameter_mismatch/attached` ; CI en cours | valider CI, puis matérialiser le mapping par registre et propager à SSA/closures/SCC |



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


## Lots parallèles observés au 2026-12-27

| PR | Rail | Contenu | État observé |
|---|---|---|---|
| #196 | C | Propriétés réactives Hab sur Web Components natifs ; synchronisation du runtime embarqué et diagnostics typés | ouverte ; CI verte sur le HEAD `79ab234` ; tests JS/DOM simulé, pas de validation multi-navigateurs |
| #199 | E/A | Fondation du planner BCE déterministe à provider unique ; priorité Native/Adapted/Synthesized/Emulated, fidélité, coût et ID stable | ouverte ; CI verte sur le HEAD `82445f1` |
| #200 | C | Audit documentaire des continuations symboliques, propriété QTT et prérequis à la préemption | ouverte ; CI verte sur le HEAD `8de8e9f` |
| #201 | E | Niveaux de preuve distincts entre parsing WIT, génération de bindings, émission de composant, exécution et tests de sémantique de frontière | ouverte ; CI verte sur le HEAD `2e3d380` ; documentation uniquement |
| #202 | A-F | synchronisation des six rails, index documentaire et critères de gouvernance | ouverte ; documentation |
| #203 | C/F | audit de maturité et plan de production Hab | ouverte ; documentation |
| #204 | B/C | sémantique FRP Event/Behavior | ouverte ; CI en cours lors de la dernière lecture |
| #205 | B/C | moteur réactif Hab : cellules, propagateurs, scopes, récupération d'erreurs et quiescence | ouverte ; contrôle réactif ciblé passé, CI complète en cours |
| #206 | C/E/F | architecture Hab framework + Hab Web Target, manifeste v1 et smoke test | ouverte ; CI verte sur le HEAD `c67180c` ; smoke test manifeste, pas de build MIR→JS |
| #207 | A/E | contrat du backend JavaScript depuis MIR, inventaire d'opcodes et jalons JS-0..JS-5 | ouverte ; documentation uniquement |
| #208 | C/E/F | inventaire de l'ABI hôte WASM, test de dérive et plan de durcissement des adaptateurs | ouverte ; CI à valider |


Ces états sont des instantanés, pas des garanties permanentes. Les HEAD, checks et conflits GitHub font foi. Les PR drafts ne sont pas prêtes à fusionner par défaut.
