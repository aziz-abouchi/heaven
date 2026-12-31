# Spécifications et audits du langage Heaven

Index des documents descriptifs, historiques, des spécifications et des décisions d'architecture. Leur présence ne signifie pas que toutes les fonctionnalités décrites sont implémentées.

## Règles de lecture et sources courantes

- **État du code :** le code, les tests et la CI du SHA considéré font foi ; les pages de statut et les snapshots datés ne remplacent pas cette vérification.
- **Chantiers actifs et dépendances :** [`_workstreams.md`](./_workstreams.md), synchronisé avec les PR/CI observées le 2026-12-31 ; les états sont des instantanés du SHA indiqué dans `_workstreams.md`, pas des garanties transférables aux HEAD ultérieurs.
- **Traçabilité specs → code → tests → livres → illustrations :** [`_documentation_traceability.md`](./_documentation_traceability.md). Les contrôles automatisés restent partiels et ne certifient pas la vérité sémantique.
- **Statut généré :** [`../STATUS.md`](../STATUS.md) est un snapshot daté du 2026-12-25 ; ne pas le présenter comme une photographie du HEAD du 2026-12-31.
- **Livre actif :** `docs/book/src-v2/` ; `docs/book/src/` est conservé comme édition historique. Le sommaire de chaque édition est sa source de vérité pour l'ordre des chapitres.


## Chantiers transversaux

- [#989 — Registre de capacités et provenance des affirmations](https://github.com/aziz-abouchi/heaven/issues/989) — traçabilité automatisée specs/code/tests/CI/benchmarks.
- [#990 — Accessibilité et fidélité sémantique des SVG](https://github.com/aziz-abouchi/heaven/issues/990) — dette d'accessibilité, descriptions et contrôles ARIA.
- [#885 — Réduction de la latence CI](https://github.com/aziz-abouchi/heaven/issues/885) — optimisation du chemin critique sans réduire la couverture.

## Architecture et pilotage

- [`../ENVIRONMENT.md`](../ENVIRONMENT.md) — reference des variables d'environnement, valeurs par defaut, portees, risques et limites de portabilite.

- [`../ARCHITECTURE.md`](../ARCHITECTURE.md) — architecture consolidée : six composants propriétaires, quatre programmes, contrats transversaux et règles de non-duplication.
- [`_workstreams.md`](./_workstreams.md) — gouvernance des axes de livraison, rattachés à l'architecture consolidée.

- [`_lightweight_processes.md`](./_lightweight_processes.md) — contrat des processus légers Erlang-like, consolidation PID/mailbox/scheduler/continuations, objectifs mémoire et benchmarks de densité.

## Pilotage et pédagogie

- [`_learning_path_contract.md`](./_learning_path_contract.md) — contrat du parcours progressif, des exemples rejouables et de leur traçabilité.
- [`_theory_map_heaven.md`](./_theory_map_heaven.md) — cartographie de théories utiles : HoTT cubique, QTT, Iris, effets, MPST, CALM/CRDT, e-graphs, interprétation abstraite, SMT et dataflow différentiel ; recherche et propositions, pas implémentations revendiquées.

- [`_hcf_store.md`](./_hcf_store.md) — contrat d'admission atomique et bornée du futur ContentStore HCF.
- [`_p2p_package_store.md`](./_p2p_package_store.md) — RFC package manager/marketplace fédérée et distribution P2P par contenu vérifié ; CIDv1 livré, ContentStore/résolution/transports restant à implémenter.
- [`_hcf_cid.md`](./_hcf_cid.md) — contrat HCF-CID v1 : CIDv1/base32, codecs et multihash supportés, vérification de blocs et limites de la première tranche de code.


- [`_interop_codegen.md`](./_interop_codegen.md) : première tranche exécutable de contrats ABI neutres vers WIT et C ; générateur scalaire limité, sans prétendre produire un composant WASM.
- [`_foreign_source_translation.md`](./_foreign_source_translation.md) : contrat de traduction du code externe vers Heaven lorsque les gains FAST/GREEN sont mesurés ; FFI conservée en fallback sûr, plan/proposition non encore implémenté.
- [`_stdlib_core_additions.md`](./_stdlib_core_additions.md) — première tranche de référence collections/paths ; statut expérimental et couverture à compléter.
- [`../stdlib/INVENTORY.md`](../stdlib/INVENTORY.md) — inventaire vérifié des fichiers `stdlib/`, `core/std/` et `lib/std/` (56 modules au 2026-12-30), sans prétendre à une référence API complète.

- [`../PRODUCT_ROADMAP.md`](../PRODUCT_ROADMAP.md) — jalons produit Heaven / River et critères d'acceptation.
- [`_versioning_policy.md`](./_versioning_policy.md) — SemVer, versions indépendantes des composants et gates Correctness/GREEN/FAST.
- [`../LEARNING_GUIDE.md`](../LEARNING_GUIDE.md) — lignées pédagogiques et protocole de comparaison, dont Cubical Agda.

- [`_diagnostics_contract.md`](./_diagnostics_contract.md) — contrat des diagnostics structurés, codes stables, causes, aides, CLI/LSP/Hab et critères de qualité. Première tranche implémentée ; couverture complète à construire.
- [`_developer_experience.md`](./_developer_experience.md) — boucle de développement vérifiable, provenance, commandes autorisées, impact sémantique, recipes, capsules de panne et garde-fous ; spécification proposée, non implémentation complète.

- [`_qbe_loop_contract.md`](./_qbe_loop_contract.md) — contrat descriptif du wrapper QBE, compte effectif, stdout et code de sortie.

## Exécution et machine virtuelle

- [_heaven_vm_architecture.md](./_heaven_vm_architecture.md) : contrat proposé HVM/HBC, ISA SSA à registres, validation, sandbox de capacités, continuations et paliers d'exécution. Aucun moteur complet ni format stable revendiqué.

## Spec cœur

- `_audit.md` — inventaire descriptif du dispatch `eval` (Phase 1).
- `heaven.md` — spécification descriptive v1.1 du comportement de `Heaven.eval` (snapshot du 2026-09-25), pas une spécification normative complète de l'architecture actuelle.
- `grammar.ebnf` — snapshot EBNF manuel du 2026-09-25, explicitement non synchronisé avec le parser ; référence historique, pas grammaire normative.
- `errors.md` — catalogue des erreurs (Phase 2, à venir).
- `_magics.md` — magics d'algebre symbolique (expand/integrate/solve). Livre `b615f69`.

## Conventions et style

- [`_green_fast.md`](./_green_fast.md) — principes GREEN (sobriété ressources) et FAST (durée d'exécution), avec limites de mesure.
- [`_green_fast_bidirectional_proof_contract.md`](./_green_fast_bidirectional_proof_contract.md) — contrat Green & Fast de bidirectionnalité, dualité, certificats incrémentaux et preuves de préservation ; architecture normative proposée, non chaîne complète implémentée.
- [`_performance_charter.md`](./_performance_charter.md) — protocole reproductible, corpus et budgets pour les comparaisons de performance ; objectifs, pas résultats établis.
- [`_bench.md`](./_bench.md) — benchmarks Heaven et harness natif inter-langages.
- `_style_infix.md` — politique infixe par défaut (opérateurs,
  branches d'`if`). Formes préfixes proscrites (`(== a b)`, etc.).
- `_h1_qualified_sym.md` — Sym qualifié (`module.Sym`), comparaison
  structurelle (N1 résolu, N2 ouvert).
- `_sicp_lineage.md` — table de correspondance SICP ch. 1-5 → modules
  Heaven (ce que Heaven ajoute / perd).

## Logique et connaissances

- [`_logic.md`](./_logic.md) — état réel des moteurs miniKanren Store-based et Prolog, limites, pont RDF commun et sûreté de l'unification.

## Sciences et ingénierie

- [`_exact_rational_arithmetic.md`](./_exact_rational_arithmetic.md) — rationnels exacts bornés pour conversions et calculs scientifiques sans arrondi.

- [`_cross_disciplinary_foundations.md`](./_cross_disciplinary_foundations.md) — programme de représentations sémantiques multidisciplinaires et de méthodes scientifiques.
- [`../science/quantity.md`](../science/quantity.md) — prototype de quantités dimensionnées et unités SI.
- [`../science/uncertainty.md`](../science/uncertainty.md) — prototypes d'intervalles bornés `f64` et rationnels exacts bornés, sans revendication probabiliste ni garantie d'arrondi dirigé.

## Convergence des talents

- [`_talent_convergence.md`](./_talent_convergence.md) — architecture d'interopérabilité entre langage humain, CAS, e-graphs, connaissances, ontologies, preuves, types et runtime ; lots K0-K7.
- [`talent-registry.json`](./talent-registry.json) — registre initial des composants, maturités et écarts. Inventaire de travail, non preuve d'intégration.

## Profiling et optimisation

- [`_green_fast_optimization_followup.md`](./_green_fast_optimization_followup.md) — contrat de provenance, préconditions de passes, niveaux de validation et publication des résultats.
- [`../benchmarks/green-fast-followup-2026-12-30.md`](../benchmarks/green-fast-followup-2026-12-30.md) — audit de suivi, données historiques, limites et chantiers TCO/SCC.

- [`_optimization_decisions_2026-12-30.md`](./_optimization_decisions_2026-12-30.md) — décisions et priorités d'optimisation fondées sur la revue GREEN & FAST du 2026-12-30 ; propositions non livrées distinguées des mesures et validations.

- [`_native_observability.md`](./_native_observability.md) — contrat cible d'observabilité, de profiling et d'optimisation natifs Heaven ; architecture et trajectoire, non implémentation complète.

- [`_profiling_toolchain.md`](./_profiling_toolchain.md) — couches de profiling, outil Linux perf stat, scopes, interprétation des compteurs et protocole d'optimisation ; première tranche outillage diagnostic, intégration CI en attente.

## Outils de validation

- [`_quickcheck.md`](./_quickcheck.md) — contrat QuickCheck : générateurs déterministes, seeds, rapports d'échec et shrinking borné.

## Bugs signalés dans des audits historiques — à revalider

> Cette liste contient des constats datés, dont certains peuvent avoir été corrigés depuis. Elle n'est pas un registre fiable des bugs actifs au HEAD courant. Vérifier issues, code et CI avant de présenter un élément comme encore ouvert.
- `_check_validator_bug.md` — `heaven check` / `parse` (tree-sitter)
  faux positifs sur fichiers valides. Contournement : `--run-test`.
- `_module_value_ref_bug.md` — référence qualifiée à une valeur de
  module (`TR.registry_builtin`) ne se résout pas cross-module.
  Contournement : exposer comme fonction zéro-arg.
- `_heaven_prove_kernel_bug.md` — `Heaven.evalProve` retourne
  `Ok("Usage: …")` sur input invalide, panic sur tactics block.
  Contournement : `heaven_prove` limité à `a == b`.
- `_mir_let_gap.md` — `let x = v in body` non normalisé par compile-qbe, run OK (2026-11-30).
- `_tool_audit_2026-11-09.md` — audit des 16 outils MCP : 6 stables,
  3 faux, 1 crash, 1 suspect, 5 invisibles via `heaven mcp`.
  `egraph_query` et `heaven_expand` désactivés (`3f878fc`).

## Problèmes résolus conservés comme historique

- `_if_qualified_bug.md` — noms qualifiés dans les branches d'un `if`, corrigé le 2026-11-09 (commit `55430bf`).
- `_integrate_bug.md` — ancien défaut de `Heaven.integrate`, résolu le 2026-11-26 (commit `b615f69`).
- `_sexpr_escape_bug.md` — ancien défaut de `parseSExpr`, corrigé (commit `66b8b25`).

## Intégrité philosophique et scientifique

- [`_epistemic_integrity.md`](./_epistemic_integrity.md) — contrat épistémique transversal : Claims, assertions, preuves formelles, observations, incertitude, contradictions, révisions et frontière de confiance. Spécification proposée, non implémentation.
- [`_conversational_development.md`](./_conversational_development.md) — cible du développement conversationnel avec le philosophe : dialogue, formalisation, artefacts vérifiables, intégration Hab/River et critères D0-D8. Proposition, non implémentation.

## Formalisation et interopérabilité

- [`_bidirectional_duality.md`](./_bidirectional_duality.md) — distingue transformation aller-retour et dualité sémantique de rôles ; contrats de fidélité, provenance, pertes et garanties.

- [`_mir_local_fold_certificate_v1.md`](./_mir_local_fold_certificate_v1.md) — vérificateur indépendant d'un témoin local de constant folding i64 ; liaison au pipeline à construire.

- [`_formal_specification.md`](./_formal_specification.md) — contrat et trajectoire de spécification auto-hébergée de Heaven ; non implémenté comme chaîne complète.
- [`_peano_kernel_semantics.md`](./_peano_kernel_semantics.md) — inventaire descriptif du noyau Peano actif, de ses garanties et de ses limites.
- [`_actor_interop_otp_pony.md`](./_actor_interop_otp_pony.md) — contrats d'interopérabilité River avec Erlang/OTP et Pony ; passerelles et mobilité non implémentées.

## Fondements du noyau et HoTT

- [`_cubical_foundations_roadmap.md`](./_cubical_foundations_roadmap.md) — fondation cible HoTT cubique computationnelle, univalence computationnelle, HITs et intégration QTT ; prototype cubique et mécanisation non implémentés.
- [`_heaven_otp_hkt_hit.md`](./_heaven_otp_hkt_hit.md) — comportements Heaven OTP, HKT, HIT, supervision, protocoles et intégration Hab/River. Décision d'architecture proposée, non implémentée.
- [`_core_syntax.md`](./_core_syntax.md) — draft descriptif de la syntaxe du noyau ; les écarts et points à vérifier sont explicitement signalés.
- [`_hott.md`](./_hott.md) — analyse historique des voies axiomatique et cubique.

## Bootstrap et auto-hébergement

- [`_zig_bootstrap_boundary.md`](./_zig_bootstrap_boundary.md) — décision : Zig est un bootstrap transitoire ; contrats, catégories de composants et trajectoire de migration Heaven-native.
- [`_selfhosting_roadmap.md`](./_selfhosting_roadmap.md) — étapes historiques et état du self-hosting ; à lire avec la frontière Zig/Heaven-native.

- [`_target_ir_host_profiles.md`](./_target_ir_host_profiles.md) — séparation entre MIR typée commune, IR de lowering par cible (JSIR/WasmIR/JVMIR/BEAMIR), backends et profils d'hôte (JS standalone/browser, WASM freestanding/WASI, JVM/OTP). Décision d'architecture ; lowerings complets à réaliser.

- [`_wasm_host_abi.md`](./_wasm_host_abi.md) — inventaire versionné de l'ABI hôte wasm32-freestanding, dérive des imports, capabilities, sécurité mémoire et retrait des fallbacks Proxy.
- [`_mpst_plan.md`](./_mpst_plan.md) — algèbre MPST historique, choix binaires polarisés `STSelect` / `STOffer`, dualité et limites de projection.

- [`_mir_ssa_v1.md`](./_mir_ssa_v1.md) — validateur SSA V1 : dominance, disponibilité des registres et entrées phi, avec coûts et limites explicites.
- [`_mir_typed_m0_audit.md`](./_mir_typed_m0_audit.md) — audit M0 de la préservation des signatures, quantités QTT et projection vers les registres de paramètres MIR ; premier incrément implémenté, typage des résultats et validation SSA encore à réaliser.

## Interopérabilité et backends

- [`_javascript_backend_plan.md`](./_javascript_backend_plan.md) — contrat et audit du futur backend MIR vers JavaScript ; génération depuis les expressions existante distincte d'un backend MIR, non implémenté.
- [`_jvm_beam_backends.md`](./_jvm_beam_backends.md) — contrats des backends JVM et BEAM, lowering dédié, runtime et interopérabilité ; architecture prospective, non implémentée.

- [`_bce_host_profiles_v1.md`](./_bce_host_profiles_v1.md) — matching strict des profils JavaScript/WASM distincts des familles de backend.
- [`_bce_batch_planning_v1.md`](./_bce_batch_planning_v1.md) — résolution atomique et déterministe d'un ensemble d'exigences de capacités.

- [`_target_native_compilation.md`](./_target_native_compilation.md) — contrat Target-Native First, sélection Reuse/Adapt/Lower/Implement, profils versionnés et compilation bidirectionnelle ; JVM/BEAM prospectifs.
- [`_jvm_beam_capability_research.md`](./_jvm_beam_capability_research.md) — recherche des capacités JVM/JDK 25 et BEAM/OTP 29 ; aucune toolchain ni backend opérationnel revendiqué.

- [`_backend_interoperability.md`](./_backend_interoperability.md) — principe Target-Native First, sélection `Reuse/Adapt/Lower/Implement`, contrats de capacités, fidélité et interopérabilité multi-cibles. Décision d'architecture, moteur générique non implémenté.
- [`_backend_capability_equalization.md`](./_backend_capability_equalization.md) — planner déterministe BCE, exigences de capacités, fidélité et sélection déclarative d'un provider ; première tranche pure à provider unique.

## WebAssembly et interopérabilité WASI

- [`_wasi_component_model.md`](./_wasi_component_model.md) — intégration de WASI 0.3.3 comme backend WebAssembly optionnel, mappings async/streams/futures, capabilities, bidirectionnalité et jalons d'intégration. Décision d'architecture ; backend Component Model non encore implémenté.
- [`_wasi_gap.md`](./_wasi_gap.md) — état vérifié du module WASI Preview 1 et écarts vers le Component Model.
- [`_wasm_targets.md`](./_wasm_targets.md) — séparation WASM freestanding, module WASI Preview 1 et composant WASI 0.3.3.

- [`_packages_deployment_node_lifecycle.md`](./_packages_deployment_node_lifecycle.md) — contrat cible pour packages, registre, lockfile, supply chain, déploiements versionnés, hot reload, rollback et cycle de vie/drainage des nœuds ; architecture proposée, non implémentée.

## Runtime, continuations et mémoire

- [`_runtime_telemetry.md`](./_runtime_telemetry.md) — métriques bornées Engine/Store, buffer WASM sans allocation et contrat de publication HDE ; les valeurs de mémoire processus restent des estimations, pas du RSS.
- [`_distributed_resource_scheduling.md`](./_distributed_resource_scheduling.md) — télémétrie native typée, snapshots de capacité des nœuds, placement adaptatif, anti-oscillation, sécurité et migration sous invariants QTT ; contrat cible, équilibrage distribué non encore implémenté.

- [`_resource_aware_streams.md`](./_resource_aware_streams.md) — contrat cible unifié pour streams, backpressure, async, réactivité, budgets CPU/mémoire et observabilité Hab ; non implémenté intégralement.
- [`_swarm_delivery.md`](./_swarm_delivery.md) — contrat de livraison des résultats Swarm, file de retry bornée et limites UDP. Retry local, pas de garantie durable.


- [`_r1_eval_machine.md`](./_r1_eval_machine.md) — contrat de machine d'évaluation explicite : frames, slot de résultat, reprise sans replay, migration R1 et tests bloquants. Décision d'architecture ; implémentation en cours.
- [`_runtime_execution_audit.md`](./_runtime_execution_audit.md) — audit transversal faisant foi pour l'état réel et la convergence effets/continuations/scheduler/acteurs/OTP/QTT/distribution ; séquencement R0-R8.
- [`_preemptive_continuations_qtt.md`](./_preemptive_continuations_qtt.md) — cible de multitâche préemptif aux safepoints, reprise par continuation one-shot et transfert de propriété QTT. Décision d'architecture et plan, non implémentés de bout en bout.
- [`_continuations.md`](./_continuations.md) — historique du prototype prompts/continuations ; lire avec la nouvelle spécification pour distinguer les prototypes partiels de la préemption effective.
- [`_memory.md`](./_memory.md) — état de la couche mémoire, QTT et Perceus/FBIP ; la vérification dépendante complète reste à implémenter.
- [`_memory_regions.md`](./_memory_regions.md) — contrat commun des régions mémoire pour l'interpréteur, QBE et WASM ; niveaux de garantie et séquencement QTT/ownership.
- [`_http_debug_crash.md`](./_http_debug_crash.md) — historique du panic DebugAllocator, expérience `retain_metadata=false`, contrôle GPA et reproducer `compile-qbe`.

- [`_benchmark_accounting.md`](./_benchmark_accounting.md) — attribution CPU/RSS/énergie du runner, portée des mesures, unités de travail et limites des compteurs.

## Sécurité

- [`../security/SECURITY_MODEL.md`](../security/SECURITY_MODEL.md) — modèle de menace, défense en profondeur, CI/supply chain, sandbox, gestion des vulnérabilités et résilience zero-day. Cadre proposé ; les contrôles sont explicitement distingués de l'état implémenté.

## Architecture convergente

- [`_converged_kernel_protocol_runtime_architecture.md`](./_converged_kernel_protocol_runtime_architecture.md) — convergence HoTT/Cubical, QTT, MPST, River, OTP et Hab ; contrats de frontière, statut des preuves et trajectoire WASI auto-hébergée. Architecture proposée, non implémentation complète.

## Base de confiance et garanties

- [`_trust_base.md`](./_trust_base.md) : périmètre réel du noyau Peano,
  hypothèses axiomatiques, statuts de preuve, limites G1-G4 et contrôles CI.
  `tests/trust_check.sh` vérifie la cohérence structurelle, pas la soundness
  mathématique.

- [`_proof_driven_development.md`](./_proof_driven_development.md) — programmation pilotée par les types, les preuves et la sémantique : état réel des holes/cases, invariants, synthèse guidée, certificats MIR/e-graph et vérification distribuée.

## Raisonnement et assistance au développement

- [`_mathlib_index_interop.md`](./_mathlib_index_interop.md) — contrat d'indexation des déclarations Lean/Mathlib avec provenance immuable ; les énoncés importés restent externes et les proof terms exigent une vérification locale par ProofCore.

- [`_smtlib_interoperability.md`](./_smtlib_interoperability.md) — contrat d'émission SMT-LIB bornée, d'oracles Z3/cvc5 et de certification indépendante par ProofCore ; émetteur et adaptateurs non implémentés.

- [`_reasoning_evidence.md`](./_reasoning_evidence.md) — contrat commun des résultats miniKanren/Prolog/ontologie, provenance et frontières de confiance, consommé par l'orchestrateur natif.
- [`_reasoning_orchestrator.md`](./_reasoning_orchestrator.md) — registre borné d’adaptateurs, sélection par capacités, adaptateurs RDFS, Prolog et miniKanren natifs, collecte des résultats et frontières de confiance ; connecteurs externes encore à construire.

## Compilation certifiée

- [`_proof_carrying_compilation.md`](./_proof_carrying_compilation.md) — architecture proposée de validation indépendante Core → MIR → backend, certificats locaux, profils sémantiques et limites du TCB. Non implémentée.

## Modèle de valeurs et MIR typé

- [`_representation_model.md`](./_representation_model.md) — distinction type logique / classe de représentation / layout et audit du modèle actuel.
- [`_mir_typed_values.md`](./_mir_typed_values.md) — décision retenue pour un MIR SSA typé, inspiré de Lys mais indépendant des backends ; implémentation à réaliser.
- [`_mir_ssa_validation_v1.md`](./_mir_ssa_validation_v1.md) — contrat proposé pour dominance SSA, usages de registres, entrées de phi et validation progressive ; V1 non implémenté.

## Motifs et sélection de clauses

- [`mir-nested-patterns.md`](./mir-nested-patterns.md) — contrat réel du sous-ensemble de motifs MIR, profondeur, gardes et ordre des tests.
- [`pattern-dispatch.md`](./pattern-dispatch.md) — décision d'architecture pour un dispatch partagé préservant first-match ; cible non implémentée.

## Applications natives et Hab

- [`_hab_web_backend.md`](./_hab_web_backend.md) — contrat du Hab Web Target, manifeste versionné, runtime navigateur et garanties de déploiement ; cible distincte du framework Hab généraliste.

- [`_hab_frp.md`](./_hab_frp.md) — sémantique cible FRP Event/Behavior, propagation transactionnelle sans glitches et intégration River ; proposition, non implémentée intégralement.
- [`_hab_production_readiness.md`](./_hab_production_readiness.md) — audit de livrabilité Hab, inventaire des briques présentes et critères de qualification production ; audit documentaire, pas certification.

- [`_hab_framework_roadmap.md`](./_hab_framework_roadmap.md) — feuille de route indépendante du framework web généraliste Hab : runtime réactif, composants, plateforme navigateur, accessibilité, sécurité, performance et migration Heaven-native.

- [`_hab_behavior_event_v1.md`](./_hab_behavior_event_v1.md) — prototype Behavior/Event sur Cells, Derived et transactions, avec sémantique de commit explicite.

- [`_heaven_web_ide.md`](./_heaven_web_ide.md) — feuille de route H0–H4 de l'application Heaven Web IDE construite avec Hab ; Hab reste un framework web généraliste indépendant.
- [`_hde_control_plane.md`](./_hde_control_plane.md) — contrat commun HDE pour identités, événements, métriques, commandes, capacités, permissions et isolation ; architecture proposée, pas un service unifié déjà implémenté.
- [`_repl_type_driven_development.md`](./_repl_type_driven_development.md) — REPL de première classe du Web IDE, développement piloté par les types, holes, contraintes, preuves et séparation exploration/vérification/exécution ; spécification cible, pas une implémentation complète.
- [`_heaven_development_environment.md`](./_heaven_development_environment.md) — architecture de la suite d'outils distincts : Debugger, Process Manager, Resources Manager, Profiler, Quality & Verification, E-Graph Studio et REPL.
- [`_hab_reactive_engine.md`](./_hab_reactive_engine.md) — runtime réactif Hab : cellules versionnées, scopes, transactions et scheduling borné ; prototype JS bootstrap.
- [`_reactive_cells_propagators.md`](./_reactive_cells_propagators.md) — sémantique des cellules, propagateurs, monotonie, conflits et limites.
- [`_reactive_compiler_lowering.md`](./_reactive_compiler_lowering.md) — contrat de lowering des graphes réactifs depuis Heaven vers les runtimes.
- [`_river_reactive_scheduling.md`](./_river_reactive_scheduling.md) — frontière Heaven/River/Hab et scheduling réactif.

- [`_hab_workbench.md`](./_hab_workbench.md) — ancien document de cadrage du Workbench, conservé comme pointeur historique ; son périmètre produit est remplacé par les documents HDE et Heaven Web IDE ci-dessus.
- [`_integration_contracts.md`](./_integration_contracts.md) — convergence Heaven/River/Hab, Artifact comme enveloppe commune, permissions et premier parcours conversationnel vérifiable.

## Plans et chantiers

- `_check_v2_plan.md` — détection des variables non définies.
  Fondation `Bridge.roots` en place (`7430b15`), walker à implémenter.

Méthodologie : voir `_audit.md`, section « TODO Phase 2 ».

## Session 48 — documents (2026-11-10)

- `_qtt_fn_design.md` — décision QTT fn : `linear` nu (4ccf1bf).
- `_qtt_bindings_bugs.md` — 3 bugs pipeline `let linear`.
- `_selfhosting_roadmap.md` — roadmap auto-hébergement (Phase A+B, Session 49).
- `_registry_autoritaire_plan.md` — plan B1-B7 MCP, dont cycle de vie, admission et tests de protocole.
- `_unbound_walker_gaps.md` — limites walker unbound (269→266 sur lib/).

## Documents récents (2026-11-30)

- `_leibniz_mir_plan.md` — décision d'architecture MIR (chemin d'exécution unique, phases P1→P6) et carte stratégique Leibniz.


## Documents récents (2026-12-28)

- [River continuation leases v1](./_river_continuation_leases_v1.md)
- [Sécurité Vessel et WebRTC](./_network_transport.md) — limites des files, validation des trames et séparation des ABI PeerId historiques/natives.
- [`_qtt_usage_analysis.md`](./_qtt_usage_analysis.md): conservative, path-sensitive usage intervals and the current QTT soundness boundary.


## Pédagogie et mesure

- [Parcours d'apprentissage](./_learning_experience.md) : progression, exemples, exercices, illustrations et vérification éditoriale.
- [Charte de performance](./_performance_charter.md) : règles Green & Fast.
- [Benchmark](./_bench.md) : contrat historique du banc de mesure.
- [Matrice de benchmarks GREEN & FAST](./_benchmark_matrix.md) : registre, profils, workloads et limites de comparaison.

- [`_learning_example_coverage.md`](./_learning_example_coverage.md) — séparation entre syntaxe recommandée du langage et couverture effective des moteurs AST/MIR/QBE dans les exemples pédagogiques.


## Gouvernance documentaire

- [`_documentation_traceability.md`](./_documentation_traceability.md) — contrat de traçabilité entre specs, code, tests, livre et illustrations ; statuts épistémiques, validation reproductible et contrôles progressifs.
