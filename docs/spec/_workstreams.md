# Pilotage des chantiers Heaven — six axes parallèles

> **Référence d'architecture :** [docs/ARCHITECTURE.md](../ARCHITECTURE.md) définit désormais les six composants propriétaires et les quatre programmes de convergence. Les axes A–F ci-dessous restent une vue de pilotage et de livraison, pas six architectures concurrentes. Les PR #743–#754 sont des lots rattachés à ces composants, pas douze sous-systèmes.


**Synchronisation :** 2026-12-31 (snapshot main `ea09b72edbc3051b9b36916aab6c371d2f2b9234`).  
**Base :** branche `main` au moment de la création de cette révision.  
**Règle :** faire avancer les axes indépendamment, sans interrompre les travaux déjà engagés. Coordonner leurs contrats, dépendances, tests et livrables à chaque intégration.

Ce document est la gouvernance active. Les anciens tableaux de PR et les états datés ne doivent pas être interprétés comme l'état courant du dépôt ; GitHub, les SHA et les runs CI exacts font foi.

## Priorité et état de preuve — 2026-12-31

Depuis le snapshot précédent, #1050 a durci le décodage/encodage Unicode JSON (validation des octets UTF-8, rejet des scalaires invalides). #1052, #1054, #1057, #1059, #1062, #1064 et #1067 sont fusionnées sur le main contrôlé `ea09b72e`.

- **P0 Zig (#992)** : toujours requis par la CI ; le scanner Z0 (#1054/#1062/#1067) compte 286 fichiers, 1 227 imports, 121 alias, 256 sources atteignables, 29 non atteignables et 10 imports non résolus (tous dans les 29 non atteignables). Les 29 ne sont pas du code mort ; revue humaine requise. CI/build/test utilise toujours Zig ; aucun jalon Z3/Z4 démontré.
- **FAST/GREEN (#638, #926, #946, #1011, #1012)** : la campagne #128 (101 exécutions par implémentation/workload, outputs 101/101) fournit 101 paires Fibonacci : Heaven/Zig 1,8532×, IC95 % [1,8483× ; 1,8564×], sur un commit d'intégration PR #982 et non sur `main`. Somme des carrés et mémoire sont des comparaisons non appariées. Énergie, allocations et copies non mesurées ; aucun gain global n'est revendiqué. CI main `53014753744` encore en cours au relevé ; déploiement Book/WASM REPL `53014753721` et Developer tooling `53014753699` réussis.
- **Forge (#1022)** : les poids internes ne sont pas des scores de performance ; correction Sparsemax et validation des variantes requises.
- **MIR (#1013)** : `run` n'utilise pas encore MIR par défaut.
- **VESSEL (#1019)** : migration en cours ; le contrôle CI de sécurité postMessage est encore présent et doit être remplacé avant suppression.
- **Docs/illustrations (#1020, #986, #990)** : 66 liens locaux v1 et 50 v2 vérifiés, aucun cassé ; 171 SVG dans les livres, 172 au total. Lot ARIA de trois diagrammes v2 fusionné (#1052) ; l'artefact post-#1064 compte 44 SVG nommés, 127 à revoir et 0 XML invalide ; CI bloque désormais XML invalide et références `aria-labelledby` cassées. L'audit feature-par-feature et la revue sémantique restent incomplets.

Cette section donne les priorités actives ; les instantanés plus anciens plus bas restent historiques et ne constituent pas le statut du HEAD courant.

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

## Objectif de convergence

Le parcours cible doit permettre de créer une application Heaven, explorer ses types dans le REPL, éditer et compiler dans le Web IDE, exécuter et observer ses tâches, tester ses propriétés et ses limites adversariales, profiler ses ressources et ses latences, puis produire des artefacts reproductibles pour les cibles natives et Web. Chaque étape doit fonctionner avec des garanties explicites et une trajectoire vers une construction Heaven-native sans Zig.
