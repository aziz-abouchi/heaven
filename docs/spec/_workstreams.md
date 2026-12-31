# Pilotage des chantiers Heaven — six axes parallèles

> **Référence d'architecture :** [docs/ARCHITECTURE.md](../ARCHITECTURE.md) définit désormais les six composants propriétaires et les quatre programmes de convergence. Les axes A–F ci-dessous restent une vue de pilotage et de livraison, pas six architectures concurrentes. Les PR #743–#754 sont des lots rattachés à ces composants, pas douze sous-systèmes.


**Revue d'architecture :** 2026-12-28.  
**Synchronisation :** 2026-12-31 ; `main` observé à `12bad348bfc7baecb69e629aa09fda968054b697` (#981). PR documentaire #962 : HEAD en évolution sur `docs/freshness-order-2026-12-30`, base antérieure à `main`, donc resynchronisation requise. Les validations des anciens HEAD ne sont pas transférables.
**Base :** branche `main` au moment de la création de cette révision.  
**Règle :** faire avancer les axes indépendamment, sans interrompre les travaux déjà engagés. Coordonner leurs contrats, dépendances, tests et livrables à chaque intégration.

Ce document est la gouvernance active. Les anciens tableaux de PR et les états datés ne doivent pas être interprétés comme l'état courant du dépôt ; GitHub, les SHA et les runs CI exacts font foi.

## Nouveaux chantiers transversaux

- [#989 — Registre des capacités et provenance des affirmations](https://github.com/aziz-abouchi/heaven/issues/989) : générer les statuts depuis des preuves versionnées (code, tests, CI, benchmarks) ; distinguer présence d'un test, réussite sur un SHA et garantie démontrée.
- [#990 — Dette d'accessibilité et revue sémantique SVG](https://github.com/aziz-abouchi/heaven/issues/990) : inventaire déterministe, descriptions utiles, validation ARIA/XML et budget CI décroissant.
- [#885 — Latence CI](https://github.com/aziz-abouchi/heaven/issues/885) : optimiser le chemin critique sans affaiblir les gates.

## Axes de développement

| Axe | Périmètre | Critères de sortie |
|---|---|---|
| **A — Compilateur et fondations** | Core, AST, MIR typée, SSA, QBE/WASM/natif, BCE, interop, compilation vérifiée et bootstrap | invariants MIR/SSA validés ; backends différentiels ; rejets explicites des formes non supportées ; ABI contrôlée |
| **B — Langage et types** | syntaxe, élaboration, inférence, types dépendants, HKT, QTT, effets, stdlib, preuves et noyau | règles explicites ; substitutions/conversion testées ; diagnostics actionnables ; usage QTT vérifié avant toute garantie de propriété |
| **C — Runtime et concurrence** | évaluation, ownership, continuations, scheduler, tâches, acteurs, supervision, processus, annulation et transport | reprise sans replay ; absence de lost wakeup ; durées de vie bornées ; tests de concurrence, charge et arrêt propre |
| **D — Hab framework** | framework web généraliste : runtime réactif, composants, DOM, Web Components, routing, forms, accessibilité et adaptateurs navigateur | contrats publics stables ; tests navigateur réels ; applications indépendantes ; sécurité DOM/CSP et budgets de ressources |
| **E — Suite Web et HDE** | application Web IDE construite sur Hab, REPL, projets, édition, compilation, tests, Git, Debugger, Process Manager, Resources Manager, Profiler et outils qualité | parcours interactif de bout en bout ; REPL type-driven ; outils séparés et interopérables ; données et commandes HDE sourcées et autorisées |
| **F — Recherche et formalisation** | HoTT cubique, univalence, HIT, logique de séparation, e-graphs, SMT/CAS, ontologies, sémantique et mécanisation | prototypes isolés ; hypothèses et TCB explicites ; aucune promotion dans le chemin de confiance sans règles, preuves et tests |

### Frontières d'architecture

- **Heaven** est le langage, le compilateur, le système de types, les représentations sémantiques et les mécanismes de preuve.
- **Hab** est un framework web généraliste. Il doit pouvoir servir des applications sans rapport avec le développement de Heaven. Il n'est ni l'IDE, ni le HDE, ni un simple outil de diagnostic.
- **Heaven Web IDE / suite Web** est une application distincte construite avec Hab. Elle regroupe l'édition, le REPL, les projets et les workflows de développement.
- **REPL** est une capacité de première classe de la suite Web et du développement interactif Heaven. Il permet le type-driven development : exploration de types/valeurs, feedback de typage, holes, contraintes et preuves, sans confondre suggestion, vérification et exécution.
- **HDE** désigne l'écosystème d'outils de développement. Debugger, Process Manager, Resources Manager, Profiler et outils de qualité restent des applications/services distincts, coordonnés par des contrats communs ; ils ne sont pas absorbés dans Hab.
- **River** reste un composant distinct. Ses responsabilités exactes, interfaces et garanties doivent être établies à partir de ses spécifications et de son implémentation ; aucune responsabilité ne doit être extrapolée par simple convention.
- **Zig** est un bootstrap/adaptateur transitoire. L'objectif final est un chemin de construction Heaven-native sans Zig, sans prétendre que cet état est déjà atteint.
- Les magasins et moteurs existants restent propriétaires de leurs données : pas de deuxième CAS, e-graph, KnowledgeStore ou registre d'artefacts sans décision architecturale motivée.

## Contrats transversaux obligatoires

### Correctness et sécurité

Chaque lot doit intégrer ses tests au bon niveau : unitaires, propriétés, différentiel, adversariaux, fuzzing, charge, navigateur et tests d'intégration selon le risque. Les entrées non fiables, plugins, dépendances, WASM, réseau, interop et code généré par IA sont traités comme des frontières de sécurité.

Exigences minimales : threat modeling, moindre privilège, validation des entrées, ownership et nettoyage sûrs, budgets CPU/mémoire/temps, cryptographie éprouvée, isolation, provenance des dépendances, auditabilité et divulgation/correction responsable. Les moteurs de recherche et solveurs externes proposent des candidats ; le vérificateur de confiance décide.

Les diagnostics doivent indiquer la cause, l'emplacement, la règle violée et une correction concrète. Une fonctionnalité non supportée doit être refusée explicitement, jamais acceptée silencieusement.

### GREEN & FAST

- **GREEN** mesure séparément énergie, CPU, RSS pic/stable, allocations/octets alloués, copies, I/O et trafic réseau.
- **FAST** mesure durée d'exécution, démarrage, latences p50/p95/p99 et débit. Le temps de compilation reste un indicateur séparé.
- Comparer des workloads et résultats équivalents, avec mêmes garanties, machine, versions, options et cibles ; publier répétitions, variance et états froid/chaud.
- Comparer C, Rust et Zig sur des workloads reproductibles. Ne revendiquer aucun gain non mesuré.
- Afficher les compromis et le front de Pareto ; aucun score composite ne masque un coût supplémentaire.
- Une optimisation ne compense jamais un échec de correction ou de sûreté.

### Bidirectionnalité et preuves

Toute traduction déclare sa fidélité (Exact, Normalized, Partial ou Lossy), sa provenance, ses pertes et ses lois de round-trip. Le chemin Heaven → cible et le chemin cible → Heaven sont spécifiés ensemble. Les tests de round-trip ne sont pas des preuves universelles.

Les statuts `planned`, `prototype`, `partial`, `implemented`, `tested`, `demonstrated` et `formally_proven` sont distincts. Une CI verte, des tests, du fuzzing ou un hash ne suffisent jamais à déclarer une propriété formellement prouvée.

## Cadence parallèle et intégration

1. Maintenir plusieurs lots actifs en parallèle, avec au plus deux lots réellement actifs par axe ; ne pas bloquer les autres axes lorsqu'une dépendance est en attente.
2. Chaque lot modifie ensemble le code, les tests, les spécifications et, lorsque pertinent, les livres et illustrations.
3. Déclarer les dépendances et contrats avant de relier deux chantiers ; préférer des PR petites et indépendantes.
4. Chaque validation est attachée au SHA exact du HEAD. Une CI en cours, annulée ou issue d'un ancien HEAD ne vaut pas validation.
5. Avant fusion : PR non draft, mergeable, CI requise réussie sur le HEAD exact et SHA inchangé au moment du merge.
6. Après fusion : resynchroniser les branches dépendantes et relancer leurs contrôles.
7. Ne jamais annoncer une opération comme réalisée avant confirmation de son résultat. Ne pas revendiquer de travail en arrière-plan.
8. Ne pas interrompre un chantier stable pour un chantier nouveau ; avancer par tranches verticales et maintenir les autres axes actifs.

## État de coordination — instantané du 2026-12-28

| PR | Sujet | État observé à cette synchronisation |
|---|---|---|
| #303 | Séparation Web IDE / Hab | fusionnée |
| #299 | Garde-fous ownership/projection MPST et intervalles exacts | fusionnée après CI verte sur le HEAD exact |
| #301 | Application dépendante, substitution, Sigma et transport QTT | fusionnée après CI verte sur le HEAD exact |
| #304 | Roadmap du framework Hab indépendant | CI en cours au dernier contrôle |
| #305 | Préservation de l'erreur primaire pendant le cleanup Hab | CI en cours au dernier contrôle |
| #306 | Contrats transversaux HDE | CI en cours au dernier contrôle |
| #307 | REPL type-driven de première classe | CI en cours au dernier contrôle |
| #245 | Runtime réactif Hab | branche à resynchroniser ; non mergeable et sans CI sur son HEAD observé |

Cet instantané est historique dès qu'un HEAD ou un run change. Il doit être rafraîchi lors de la prochaine synchronisation, sans présenter les états précédents comme actuels.

## Synchronisation réelle — 2026-12-30

Cette photographie porte sur les SHA indiqués, pas sur l'état futur des PR.
Les PR encore en draft, les branches basées sur un ancien `main`, les runs
annulés ou les checks en échec ne sont pas intégrables.

| Domaine | PR / preuve de travail | État observé au 2026-12-30 | Ce que cela ne signifie pas |
|---|---|---|---|
| CIC / HoTT | #955, docs du noyau | CI verte sur `64ea5af`, draft, base ancienne | Aucun CIC complet ni HoTT cubique livré par cette PR documentaire |
| OTP / acteurs | #959, admission et cycle de vie | CI verte sur `fa259f6`, draft | Pas de mailbox MPSC/MPMC, de scheduler multi-worker ni d'OTP complet |
| CLI / MIR canonique | #967 | CI en échec sur `72d0e46`, draft | La migration `run` → MIR n'est pas intégrée ; l'évaluateur AST n'est pas supprimé |
| Studio / éditeur | #956 | CI en échec sur `64df012` | L'IDE reste un éditeur visuel partiel ; Open/Save/Build/Test/Run ne sont pas livrés |
| CLI version | #960 | CI verte sur `a193325`, non fusionnée | Pas encore disponible sur `main` |
| QBE / performance | #961 | checks verts sur `42f72e4`, draft, base ancienne | Un gain ciblé ne prouve pas une supériorité globale FAST/GREEN |
| Bibliothèque standard | #927 | checks verts sur `1caa0d3`, draft, base ancienne | L'inventaire/référence API complète reste suivi par #935 |
| Documentation / livres | #962 | Branche resynchronisée sur `main` (`ae6325f`, aucun retard) ; liens et build des deux livres verts sur le contenu documentaire courant ; CI générale en cours sur le HEAD courant ; draft | La CI générale doit réussir sur le HEAD exact avant de quitter le draft |

### Corrections intégrées à main pendant cette synchronisation

| PR | Changement confirmé | Portée réelle |
|---|---|---|
| #968 | Suppression du cache d'inférence indexé uniquement par ID de nœud (commit `ae6325f`, fusionné le 2026-12-30) | Évite de réutiliser un type calculé sous un autre `type_env` mutable ; ne rend pas le Typer complet ni sound à lui seul |

### État des chantiers sans livraison de bout en bout démontrée

| Chantier | État à annoncer sans ambiguïté | Suite d'implémentation |
|---|---|---|
| CIC / HoTT cubique | Peano spécialisé et prototype CIC incomplet ; aucun noyau cubique natif | Substitution, conversion, ownership, TCB, puis Path/PathP avant Glue/HIT/univalence |
| QTT / mémoire | Contrôles locaux et métadonnées partielles ; pas d'ownership global ni Perceus | Contextes, substitutions, usages 0/1/ω, transport à travers effets/continuations, puis drop-reuse |
| Multitâche / scheduler | Concurrence logique partielle ; scheduler mono-coordinateur et scans O(N) | mailbox ownership, réveils sans perte, fairness, continuations reprenables, puis workers bornés |
| OTP / supervision | Patterns de bibliothèque et primitives partielles | cycle de vie atomique, monitors, restart budgets, backoff, tests de panne/charge |
| Distribution P2P | Transport/signaling et identifiants ne constituent pas une identité distribuée de confiance | identité crypto, sessions authentifiées, autorisation capability-scoped, réplication, placement et reprise |
| Hot upgrades / migration | Contrats et roadmaps ; pas de migration atomique de processus ni rollback démontré | compatibilité de state/schema, quiescence, migration transactionnelle, health gate et rollback |
| Capacités / sécurité | Contrats et contrôles ciblés ; pas de confinement général du code natif non fiable | authority model unique, scopes, révocation, audit, fuzzing et tests adversariaux de toutes les frontières |
| LSP / MCP | Modules et serveurs partiels, avec tests de protocole ; intégration éditeur/outils incomplète | registry autoritaire, lifecycle à la demande, diagnostics et permissions par capability |
| Hab / River | Hab framework généraliste en développement ; River reste un composant distinct dont les frontières doivent être prouvées | applications indépendantes Hab, contrats runtime River, services supervisés et E2E navigateur |
| Auto-optimisation | Passes et campagnes locales ; aucune boucle récursive générale auto-mesure/auto-optimise/auto-valide | pass manager, cost model, preuve/trace, rollback, garde sécurité, benchmark FAST/GREEN |
| FAST / GREEN | Harness de benchmark disponible ; aucune supériorité générale sur C/Rust/Zig démontrée | corpus équivalent, énergie/RSS/allocations/latence, variance, profils froid/chaud et publication des raw data |
| Auto-hébergement | Composants Heaven présents, compilateur principal encore orchestré en Zig | frontend partagé, runner MIR, compilation du compilateur et bootstrap répété |

Les chantiers de cette table restent des axes parallèles : les dépendances
fondationnelles déterminent quand une fonctionnalité peut être activée ou
revendiquée, pas si sa conception, ses tests isolés, son outillage et sa
réduction de dette peuvent avancer en parallèle.

## Objectif de convergence

Le parcours cible doit permettre de créer une application Heaven, explorer ses types dans le REPL, éditer et compiler dans le Web IDE, exécuter et observer ses tâches, tester ses propriétés et ses limites adversariales, profiler ses ressources et ses latences, puis produire des artefacts reproductibles pour les cibles natives et Web. Chaque étape doit fonctionner avec des garanties explicites et une trajectoire vers une construction Heaven-native sans Zig.


## Synchronisation GitHub — 2026-12-31

Instantané de contrôle, à remplacer au prochain changement de HEAD. Les résultats CI ne valent que pour les SHA indiqués par GitHub.

| PR | Axe | HEAD contrôlé | CI observée | Décision |
|---|---|---|---|---|
| #962 | Documentation, livres et illustrations | `1abeecae4b2e78d6244e25ce77f39e03fb2ae5ba` | CI pending ; Book link integrity en cours | 4 commits derrière main au dernier compare ; nouveau HEAD déclenché, validations non terminées ; resynchroniser puis relancer les deux workflows avant toute fusion. |
| #967 | Exécution MIR canonique | `eb1978fe270712d846e55a4b59928c92b5ded430` | CI échouée | Le classement diff-fuzz a été corrigé sur ce HEAD ; smoke native toujours bloqué : `file_present` rejeté par MIR (`UnsupportedOp`), puis `UndefinedFunction`. |
| #959 | Admission/lifecycle acteurs | `fa259f6d1f98b1dabe2b065e648e17858b897a38` | CI réussie | Tranche partielle ; ne vaut pas OTP complet ni mailbox MPMC/scheduler multiworker. |
| #956 | Éditeur Studio | `64df01214479f38120fd4931c2b8fd4e87a4a694` | CI échouée | Browser smoke : couche de surbrillance désynchronisée du scroll (0 attendu 870). |
| #960 | Version CLI | `a193325aa20c8def9554c4fdc952dc679c322dff` | CI réussie | Fonctionnalité ciblée validée ; version encore à centraliser si ce n'est pas déjà fait. |
| #927 | Stdlib List/Path | `1caa0d3aa5e5907939122e3dd8ec60e5400401b3` | CI et liens du livre réussis | Branche à resynchroniser et revalider avant intégration. |
| #955 | Statut CIC/HoTT | `64ea5af86e9ef50d44a3534e4c989bc8656e9afe` | CI réussie | Documentation seulement ; ne constitue pas une implémentation du noyau cubique. |
| #961 | Optimisation QBE | `42f72e4e763b0c311debc80733b86b10d634e5a5` | PR fermée, non fusionnée | Ne pas compter comme livraison intégrée. |

La table ci-dessus est un instantané GitHub, pas un statut permanent. Avant toute fusion, rafraîchir le HEAD, la base, les reviews et les checks requis ; aucune réussite issue d'un ancien HEAD ne peut être réutilisée.


## État mainline — 2026-12-31

Dernier commit observé : `12bad348bfc7baecb69e629aa09fda968054b697` (#981). La CI générale du push est encore en cours au moment de cette photographie ; les jobs `vfs-manifest` et `static-contracts` sont réussis, `build-and-test` est en cours. Les contrôles de liens/livres et le déploiement du livre sont réussis sur ce commit.

Évolutions récentes fusionnées sur `main` :
- #968 : correction du cache d'inférence indexé uniquement par nœud ; ne pas en déduire la soundness complète du typechecker.
- #958 : campagne GREEN & FAST auditée ; les mesures et leurs limites doivent être reprises depuis les rapports associés.
- #977 : les métriques d'allocations/copies indisponibles sont maintenant expliquées, et ne doivent pas être interprétées comme zéro.
- #979 : réduction de locals TCO WASM et test du chemin `return_call`.
- #980 : attente par pidfd pour réduire le jitter d'échantillonnage des benchmarks.
- #981 : compteurs d'allocations du processus opt-in, avec distinction compteurs/gauges et couverture des allocations concurrentes/échouées.

Les anciennes lignes PR de la section suivante sont des instantanés historiques du 2026-12-28/30. Les statuts courants doivent être lus depuis GitHub et contrôlés sur le HEAD exact. En particulier, #962 n'est pas encore intégrée ; #967 et #956 gardent les échecs CI consignés dans les commentaires de PR.
