# Audit de consolidation du périmètre Heaven

**Date de l'audit :** 2026-12-30  
**Base observée :** `main` à `3eca10ccff744e6a4f5c328dfdcd8533ce0554b1`  
**Nature :** inventaire statique ciblé du dépôt, pas une validation d'exécution.  
**Règle :** les constats ci-dessous décrivent les fichiers lus sur cette révision. Ils ne transforment ni les prototypes en fonctionnalités complètes, ni les tests en preuves formelles.

> **Fraîcheur :** cet audit est un instantané statique de la révision `3eca10ccff744e6a4f5c328dfdcd8533ce0554b1`, et non un audit du `main` courant. `main` a depuis avancé jusqu'à `d3c72bf9f21a1d76a166731d07517bb65b8811a6` (2026-12-30), notamment avec le contrat et le chapitre Developer Experience. Les constats restent utiles pour cette base précise, mais doivent être revalidés avant d'être cités comme état courant.

## 1. Résumé exécutif

Le dépôt possède déjà une surface fonctionnelle étendue : frontend, Core, MIR, backends QBE/WASM, noyau Peano vérifiable, prototypes CIC, preuves symboliques, e-graphs, base de connaissances, acteurs, scheduler, OTP/MPST, Hab, self-hosting partiel et instrumentation.

Le problème principal n'est donc pas l'absence de domaines. C'est la **dispersion des responsabilités et des niveaux de garantie** :
- plusieurs modèles de preuve et d'équivalence coexistent ;
- plusieurs structures de graphe/e-graph et de réécriture coexistent ;
- les responsabilités du Core, du kernel, du moteur de preuve et de la connaissance se recouvrent par endroits ;
- le scheduler, les continuations et les acteurs ne forment pas encore une chaîne d'exécution préemptive reprenable et multi-worker ;
- le bootstrap Zig reste central, tandis que des artefacts Heaven self-hostés existent sans remplacer le compilateur principal ;
- l'entrée principale importe encore des modules historiques et des modules plus récents côte à côte.

**Décision de consolidation :** ne pas supprimer ces capacités. Définir les propriétaires canoniques, les contrats d'interopérabilité et les étapes de migration ; ne retirer un chemin que lorsqu'une preuve d'usage, un remplacement et des tests de migration existent.

## 2. Périmètre effectivement observé

L'arbre Git à la base auditée contient 2 010 entrées, dont 334 fichiers sous `src/`. Le code est principalement Zig, avec des sources Heaven, C, C++ et JavaScript autour des backends, de Hab et de l'outillage.

| Domaine | Points d'entrée observés | Constat factuel |
|---|---|---|
| Surface et compilation | `src/syntax/`, `src/compiler/`, `src/commands/`, `src/commands/mir_lower.zig` | Le lowering racine AST→MIR est partagé par les chemins QBE/WASM/run-mir. Le validateur MIR et les métadonnées SSA typées sont appelés avant consommation. |
| Core | `src/core/expr.zig`, `src/core/lowering.zig`, `src/core/canon.zig`, `src/core/mir/` | Le Store Core expose six primitives canoniques, avec de nombreux tags d'extension/legacy qui doivent être abaissés. |
| Kernel | `src/kernel/peano.zig`, `src/kernel/ast.zig`, `src/kernel/typechecker.zig`, `src/kernel/conversion.zig`, `src/kernel/kernel.zig` | La façade exporte le vérificateur Peano. Les modules CIC sont explicitement qualifiés d'expérimentaux dans `kernel.zig`; aucun pipeline complet surface→terme→certificat n'est revendiqué par ce fichier. |
| Preuves | `src/core/proof.zig`, `proof_core.zig`, `proof_status.zig`, `src/kernel/` | Le système de preuve Core et le kernel Peano sont deux mécanismes distincts. Seul `kernel_certified` est considéré comme prouvé/certifié par `proof_status.zig`. |
| E-graphs / recherche | `src/inference/eqsat/egraph.zig`, `src/core/egraph_rewriter.zig`, `src/logic/egraph_rewrite.zig`, `src/logic/saturation.zig` | Plusieurs chemins de graphe, réécriture et saturation existent. Leur équivalence, leur partage de stockage et leur autorité de preuve ne sont pas établis par leur seule présence. |
| Connaissance | `src/knowledge/store.zig`, `triple_store.zig`, `assertion.zig`, `rdf_bridge.zig`, `src/core/ontology.zig` | Il existe plusieurs stores/bridges liés à la connaissance. Le propriétaire canonique des assertions, triples, provenance et index doit être explicité. |
| Continuations | `src/core/continuation.zig` | Le fichier décrit un prototype de prompts/capture symbolique ; son en-tête exclut explicitement l'évaluation réelle et l'intégration scheduler. |
| Scheduler | `src/runtime/scheduler/{scheduler,task,policy,budget}.zig` | Le scheduler sélectionne et comptabilise des tâches. Le champ `continuation_id` est un handle opaque dont le scheduler ne possède ni ne sérialise l'état. L'épuisement CPU n'est pas assimilé à une préemption reprenable. |
| Acteurs / OTP | `src/runtime/actor/`, tests `tests/otp*.hvn` | Acteurs, cycle de vie, mailboxes et tests OTP sont présents. L'intégration complète avec continuations transférables et exécution multi-worker reste une obligation distincte. |
| MPST | `src/core/mpst.zig` | Projection de session typée présente. Elle ne démontre pas à elle seule terminaison distribuée, tolérance aux partitions ou reprise après panne. |
| Self-hosting | `src/selfhost/`, tests `tests/selfhost_*.sh`, `build.zig` | Des composants et parcours Heaven existent, mais le build principal est encore piloté par Zig et `build.zig` impose Zig 0.15.x. |
| Hab / outils | `src/vessel/`, `hab/`, `src/lsp/`, `src/commands/`, `tools/` | Les frontières entre framework Hab, IDE/Studio, HDE, CLI et outils auxiliaires doivent être rendues explicites. |
| Observabilité / Green & Fast | `src/core/profiler.zig`, `src/platform/profiler_*.zig`, `bench/`, `docs/spec/_green_fast.md` | Le contrat distingue les métriques indisponibles des zéros et exige mesures reproductibles. Les objectifs ne sont pas des garanties globales. |

## 3. Propriétaires canoniques proposés

| Responsabilité | Propriétaire unique | Consommateurs autorisés | À ne pas fusionner |
|---|---|---|---|
| Syntaxe, parsing et élaboration | Frontend Heaven | CLI, LSP, Hab, compilateur | AST de surface et Core typé |
| Sémantique canonique | Core + Store | MIR, interpréteurs, backends, outils | Core et MIR |
| Vérification des types/proofs | Proof Kernel indépendant | Proof System, compilateur, TDD | Recherche de preuve et vérification |
| Recherche, tactiques, CAS, e-graphs | Proof System | Kernel, IDE, World Model | preuve candidate et certificat accepté |
| Connaissances/provenance | Knowledge Service | World Model, sciences, assistant, Hab | assertions, hypothèses, sources et théorèmes |
| Exécution locale, continuation, mémoire | River | OTP, streams, Hab, HVM/HBC | continuation et identifiant de tâche |
| Processus, supervision, distribution | OTP | applications Heaven, Hab, fédération | processus et session MPST |
| Contrats de protocole | MPST | OTP, River, fédération, bibliothèques | progression et terminaison distribuée |
| Applications et écosystème | Hab | HDE, Web IDE/Studio, packages | framework, produit IDE et outils développeur |
| Modification vérifiée | Improvement Engine | Heaven self, code généré, code soumis | diagnostic, autorisation et preuve |

Ces propriétaires sont des décisions d'architecture cible. Ils ne signifient pas que chaque service est déjà extrait en module autonome.

## 4. Points de consolidation prioritaires

### P0 — Contrats et inventaire (bloquant)

1. Cartographier chaque module, API publique, Store, cache, test et consommateur.
2. Construire un graphe d'import et d'appels pour distinguer doublons réels, façades et implémentations alternatives.
3. Définir le format d'identité/provenance partagé : source snapshot, Core ID, digest, version, transformation et reçu.
4. Étiqueter chaque garantie : observée, testée, validée différentiellement, kernel-certifiée, supposée ou roadmap.
5. Mettre à jour les statuts historiques périmés seulement après vérification des chemins actuels.

### P1 — Frontend, Core, MIR et backends

- Garder `src/commands/mir_lower.zig` comme point de lowering racine partagé jusqu'à migration vérifiée.
- Définir un contrat versionné AST→Core→MIR avec invariants, provenance et rejets explicites.
- Vérifier les passes MIR individuellement et composer les certificats ; ne pas déduire la correction QBE/WASM de la seule validation MIR.
- Formaliser les correspondances bidirectionnelles Heaven↔cible : exactes, partielles ou avec perte, et les conditions de round-trip.
- Éviter de dupliquer parsing, lowering ou normalisation dans les backends.

### P2 — Kernel, preuves, TDD, HKT/HIT et QTT

- Conserver le kernel Peano comme base vérifiable actuelle, sans le présenter comme Cubical HoTT.
- Stabiliser l'AST dépendant, les univers, substitution, conversion et typechecking avant d'ajouter les règles cubiques.
- Traiter QTT comme une discipline quantitative intégrée au typage, Core/MIR, mémoire et protocoles, pas comme un simple coût heuristique.
- Séparer strictement Proof System et Proof Kernel ; les tactiques, SMT, SAT, CAS et e-graphs produisent des candidats/certificats à vérifier.
- Intégrer holes, métavariables, TDD et tactiques dans CLI/LSP/Hab et les workflows quotidiens.
- Faire des HKT/HIT des abstractions utilisées par les bibliothèques, effets, protocoles et composants, pas seulement des prototypes de noyau.

### P3 — River, OTP, MPST et parallélisme

- Spécifier une continuation reprenable de bout en bout : état d'évaluateur, frames, environnement, ressources QTT, effets, prompt, cancellation et reprise.
- Garantir ownership, one-shot, génération, rollback et absence de replay avant transfert entre workers.
- Séparer le scheduler de tâches du worker pool OS ; mesurer la concurrence, la préemption et le parallélisme multicœur séparément.
- Faire dépendre OTP de River sans réimplémenter son scheduler ; MPST reste un système de contrats de session.
- Ajouter des tests de progression, annulation, crash/restart, charge saturée, backpressure et transfert inter-worker avant de revendiquer une distribution robuste.

### P4 — Stores, e-graphs, World Model et auto-correction

- Auditer les stores `knowledge`, `triple_store`, `ontology` et les graphes e-graph avant de choisir une représentation canonique.
- Ne pas fusionner des stores qui portent des invariants distincts ; fournir des adaptateurs explicites et une provenance commune.
- Le World Model peut produire des hypothèses et des candidats, jamais des théorèmes par simple confiance statistique.
- L'Improvement Engine unifie correction, optimisation et refactorisation, avec objectifs et reçus distincts.
- Les modifications doivent être atomiques, réversibles, autorisées, journalisées et vérifiées sur le même snapshot et digest candidat. Un état `authorized` n'est pas une application effective.

### P5 — Self-hosting, Hab et outillage

- Migrer en priorité les outils qui réduisent le coût de développement : formatter, commandes de diagnostic, test runner, inspection Core/MIR et génération de statuts.
- Maintenir un bootstrap reproductible et non circulaire jusqu'à ce que le compilateur Heaven puisse reconstruire les outils sans dépendance permanente à Zig.
- Distinguer framework Hab, Web IDE/Studio, HDE, CLI et services de distribution.
- Ne garder les outils Python/JS/Zig que comme adaptateurs transitoires ou outils externes explicitement assumés.

### P6 — Green & Fast

- Conserver les profils idiomatiques et contrôlés séparés.
- Comparer les 15 langages sur workloads et toolchains identifiés, sans mélanger interprétation, JIT et natif.
- Mesurer compile, load, execution, CPU, RSS, allocations/copies, latences, débit, énergie et réseau avec disponibilité explicite.
- Optimiser d'abord les hot paths démontrés par profil ; éviter les optimisations globales spéculatives.
- Ajouter des budgets de régression et des campagnes reproductibles à la CI, sans faire d'un microbenchmark un verdict universel.

## 5. Risques immédiats observés

1. **Continuation ≠ préemption effective.** Le scheduler sait comptabiliser un budget CPU, mais son commentaire interdit explicitement de transformer l'épuisement du budget en continuation reprenable. Le module continuation documente une capture symbolique sans intégration évaluateur/scheduler.
2. **Kernel ≠ Cubical HoTT complet.** La façade kernel identifie Peano comme surface vérifiée et CIC comme expérimental. C'est une frontière saine à conserver, mais le roadmap doit éviter toute ambiguïté.
3. **Plusieurs e-graph/réécriture.** Les chemins `src/inference/eqsat`, `src/core/egraph_rewriter` et `src/logic` doivent être comparés avant toute consolidation.
4. **Stores de connaissance multiples.** `knowledge.Store`, `triple_store` et `core.ontology` ne doivent pas évoluer comme autorités concurrentes sans contrat.
5. **Bootstrap Zig.** Le build principal exige encore Zig 0.15.x ; le self-hosting reste une trajectoire, pas une propriété globale.
6. **Entrée principale hybride.** `src/main.zig` importe des modules du nouveau Core et plusieurs modules historiques. C'est une dette de migration à cartographier, pas une raison suffisante pour supprimer ces chemins.
7. **Statuts documentaires.** `docs/STATUS.md` est daté du 25 décembre et contient des entrées historiques ; les statuts doivent être rafraîchis depuis les commandes/tests et la CI du HEAD exact.

## 6. Ordre d'exécution parallèle sans conflit

Les chantiers peuvent avancer en parallèle après attribution de propriétaires et de fichiers :

- **A. Kernel / types / preuves** : inventaire CIC, dépendances, univers, conversion, statut du checker.
- **B. Core / MIR / backends** : contrats de transformation, provenance, validateurs et différentiels.
- **C. River / OTP / MPST** : continuation reprenable, ownership, cancellation, scheduler et workers.
- **D. Knowledge / e-graphs / World Model** : stores canoniques, adaptateurs, provenance et recherche.
- **E. Improvement Engine / TDD** : snapshot/digest, reçus, applicateur transactionnel et rollback.
- **F. Hab / self-hosting / tooling** : outils prioritaires, bootstrap et trajectoire de migration.
- **G. Green & Fast** : campagnes comparatives, profils, instrumentation et budgets de régression.
- **H. Intégration** : contrats transversaux, CI, tests différentiels, sécurité et documentation.

Chaque chantier doit publier ses fichiers possédés, API, dépendances, tests, critères d'acceptation et risques de conflit avant d'ouvrir une implémentation concurrente. Les branches documentaires #743–#754 restent des lots de cadrage ; elles ne doivent pas être confondues avec des implémentations livrées.

## 7. Gates de sortie

Une tranche n'est intégrable que si elle fournit :

- un problème ou objectif reproductible ;
- une propriété/invariant explicitement possédé ;
- un patch limité aux fichiers attribués ;
- des tests ciblés et régressions pertinentes ;
- des tests différentiels lorsque plusieurs chemins exécutent la même sémantique ;
- des benchmarks comparables pour une optimisation ;
- une validation indépendante lorsque la confiance ou une preuve est revendiquée ;
- une description des risques, limites, alternatives et rollback ;
- CI verte sur le HEAD exact.

Les libellés restent distincts : **implémenté**, **testé**, **validé différentiellement**, **mesuré**, **kernel-certifié**. Aucun de ces statuts ne doit être inféré d'un autre.

## 8. Limites de cet audit

Cet audit est un instantané statique ciblé, pas une analyse exhaustive de toutes les 334 sources Zig. Il n'a pas exécuté le build, les tests, les benchmarks, les tests de sécurité ni les preuves. Les duplications citées sont des **zones de recouvrement à auditer**, pas des duplications sémantiques démontrées. Les décisions de suppression ou de fusion de modules attendent le graphe d'import/appels, les usages et les tests de migration.
