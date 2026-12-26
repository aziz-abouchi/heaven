# Frontière de bootstrap Zig et trajectoire Heaven-native

**Date** : 2026-12-26  
**Statut** : décision d'architecture. Ce document fixe une contrainte de conception ; il ne prétend pas que les composants listés sont déjà réimplémentés en Heaven.

## 1. Décision

Zig est un **langage de bootstrap transitoire**, pas le langage d'implémentation définitif de Heaven.

Le dépôt peut utiliser Zig pour amorcer le compilateur, le parser de surface, les backends et les adaptateurs hôtes tant que Heaven ne peut pas encore construire ces composants. En revanche, toute nouvelle brique Zig qui porte une sémantique Heaven doit être conçue avec :

1. un contrat indépendant du langage hôte, exprimé dans les spécifications Heaven ;
2. une frontière d'interface stable, sans types Zig qui fuient dans le contrat ;
3. une implémentation Heaven cible identifiée, ou une justification explicite si le composant doit rester un adaptateur machine ;
4. des tests différentiels qui permettent de comparer l'implémentation bootstrap et l'implémentation Heaven ;
5. un critère de retrait de l'implémentation Zig, ou une raison documentée de la conserver.

**Invariant directeur :** Zig peut héberger temporairement une capacité ; il ne doit pas en devenir la définition sémantique permanente.

## 2. Ce que « tout reprendre en Heaven » signifie

La reprise en Heaven concerne le code qui exprime les règles du langage et les politiques du runtime : analyse syntaxique, élaboration, Core, vérification, transformations MIR, sélection de clauses, gestion des continuations, ordonnanceur, acteurs, supervision, protocoles et outils.

Elle ne signifie pas réécrire en Heaven chaque instruction dépendante du système d'exploitation. Un système autonome a toujours besoin d'une frontière avec la machine : mémoire physique, horloge, threads, fichiers, sockets, appels système, ABI, chargement et primitives cryptographiques. Ces opérations doivent être exposées par une interface hôte minimale et explicite, puis appelées depuis Heaven.

La cible est donc un **noyau de sémantique et de politiques en Heaven**, adossé à un petit ensemble d'adaptateurs hôtes spécifiques à la plateforme. Zig ne doit pas rester une couche obligatoire entre chaque programme Heaven et ces adaptateurs.

## 3. Classification des composants

Chaque composant doit être classé dans l'une de ces catégories :

| Classe | Rôle | Trajectoire |
|---|---|---|
| Sémantique du langage | Parse, élaboration, types, Core, QTT, effets, règles d'évaluation | Implémentation Heaven ; Zig seulement comme bootstrap/oracle transitoire |
| Politique du runtime | Scheduling, files, acteurs, supervision, continuations, budgets, distribution | Contrats et politiques en Heaven ; primitives hôtes étroites |
| Infrastructure compilateur | MIR, optimisations, e-graph, vérification, émission QBE/WASM | Self-hosting progressif ; backend machine isolé |
| Adaptateur hôte | syscalls, horloge, threads, mémoire OS, sockets, FFI | Peut rester spécifique à la cible ; API stable consommable par Heaven |
| Outil de développement | LSP, CLI, debugger, profiler, observabilité, Hab | Logique et protocoles en Heaven lorsque possible ; UI/transport selon cible |
| Dépendance externe | QBE, linker, TLS, bibliothèques système, modèle IA externe | Dépendance déclarée, versionnée, remplaçable ; jamais confondue avec le cœur Heaven |

Une implémentation Zig ne devient pas « native Heaven » simplement parce qu'elle est appelée par le binaire Heaven ou qu'elle expose une API ressemblante. La logique qui décide du comportement doit être effectivement exécutée depuis du code Heaven.

## 4. Migration par étapes

### B0 — Contrats avant portage

- Décrire les types de données, transitions, erreurs, invariants d'ownership et effets dans les spécifications.
- Définir les formats d'échange qui ne contiennent ni pointeur Zig ni dépendance à un allocateur Zig.
- Établir des tests de conformité indépendants de l'implémentation.
- Étiqueter les composants : bootstrap-zig, heaven-native, host-adapter, external.

### B1 — Bootstrap fonctionnel

- Garder le bootstrap Zig aussi petit que possible et éviter d'y dupliquer les politiques.
- Faire produire à Heaven des artefacts exécutables via les backends existants.
- Pour chaque tranche, comparer les résultats, erreurs et effets observables des chemins Zig et Heaven.
- Ne pas supprimer l'ancien chemin tant que le nouveau n'a pas passé le corpus de conformité.

### B2 — Auto-hébergement du compilateur

- Migrer en priorité le Core, l'élaboration et les passes MIR vers Heaven.
- Migrer ensuite le parser de surface, les outils de modules et l'orchestration du build.
- Construire le compilateur Heaven avec une version bootstrap, puis reconstruire le compilateur avec lui-même.
- Comparer les artefacts et les sorties sémantiques entre étapes ; documenter les différences non déterministes.
- Maintenir un chemin de récupération bootstrap jusqu'à ce que le cycle soit reproductible.

### B3 — Runtime Heaven-native

- Définir en Heaven les contrats de tâches, processus, acteurs, supervision, continuations et effets.
- Implémenter les politiques de scheduler et de mailbox en Heaven, en s'appuyant sur les primitives hôtes minimales.
- Garder les opérations de synchronisation et de mémoire machine derrière une ABI étroite.
- Vérifier les propriétés de propriété et de durée de vie par QTT lorsqu'elles sont effectivement couvertes ; compléter par tests de fuite, stress et concurrence.
- Ne déclarer la préemption effective que lorsque le scheduler peut suspendre et reprendre un état exécutable possédé sans rejouer les effets.

### B4 — Réduction du bootstrap

- Mesurer les modules Zig encore nécessaires au démarrage.
- Remplacer chaque module sémantique Zig par son équivalent Heaven validé.
- Réduire Zig à un éventuel stage0 ou le retirer du chemin normal de construction.
- Conserver les adaptateurs hôtes spécifiques à la plateforme, même s'ils sont écrits en Zig, seulement si leur rôle est strictement machine et leur interface est indépendante.

### B5 — Bootstrap reproductible

- Un compilateur déjà construit par Heaven reconstruit le compilateur à partir des sources.
- Les différences entre stage0, stage1 et stage2 sont expliquées et bornées.
- Le build peut démarrer sans installation Zig dans le chemin utilisateur normal, si la cible et les artefacts bootstrap sont disponibles.
- Les sources, tests, spécifications et livres décrivent le même état réel.

## 5. Application immédiate aux chantiers en cours

| Chantier actuel | Usage Zig transitoire | Cible Heaven-native | Critère de migration |
|---|---|---|---|
| R1 R1StepMachine / R1Continuation | Prototype de machine de petits pas et transfert de frames | Machine d'évaluation et continuation possédée définies par le Core Heaven | Même trace de transitions, résultat, erreurs, effets et propriété ; aucun replay |
| Scheduler / CPU accounting | Structures de tâches, sélection et comptabilité dans le runtime hôte | Politique d'ordonnancement, budgets et états des tâches en Heaven | Horloge et primitives de préemption isolées ; tests d'équité et de reprise |
| Acteurs / mailboxes / OTP | Stockage, synchronisation et primitives OS | Sémantique des acteurs, protocoles de mailbox et supervision en Heaven | Contrat unique local/distribué, ownership des messages et tests de panne |
| Swarm | Transport UDP et buffers hôtes | Protocoles, admission, retry, ACK, déduplication et supervision en Heaven | Tests multi-nœuds, pertes, partitions et garanties explicitement bornées |
| Parser / Core / MIR | Bootstrap du compilateur | Parser, élaboration et transformations auto-hébergés | Égalité AST/Core/MIR sur corpus, puis build stage1/stage2 |
| Hab | Accès système et transport si nécessaire | Protocoles de monitoring, commandes, orchestration et logique de diagnostic en Heaven | Mesures réelles, API versionnée, aucune simulation présentée comme capacité |

Cette table est un plan de migration, pas un état de réalisation. Chaque ligne doit être mise à jour au fil des commits.

## 6. Règles pour les nouvelles contributions Zig

Une contribution Zig portant une capacité Heaven doit répondre dans sa PR aux questions suivantes :

- Quel contrat Heaven cette implémentation réalise-t-elle ?
- Quelle partie est de la sémantique/politique, et quelle partie est strictement hôte ?
- Quel est le type de données échangé à la frontière ? Est-il stable sans pointeurs ou types Zig ?
- Quelle implémentation Heaven la remplacera, et quelle tranche verticale la rend possible ?
- Quels tests différentiels ou tests de conformité empêchent une divergence ?
- Quelles mesures justifient le choix si Zig est conservé pour des raisons de performance ?

Refuser les nouvelles abstractions Zig génériques qui imposeraient ensuite à Heaven de reproduire le modèle de mémoire, les collections ou les conventions de Zig. Le contrat doit privilégier les invariants de Heaven : infixe en surface, sémantique explicite, ownership/QTT, effets explicites et coûts mesurables.

## 7. Conséquences pour Green & Fast

La migration n'est pas un objectif de réécriture à tout prix. Une version Heaven-native n'est préférable que si elle préserve la correction et n'introduit pas de coût ou de complexité disproportionné.

- Pas de GC implicite ajouté pour faciliter le portage.
- Pas de boxing, copie, allocation ou dispatch dynamique caché par une abstraction.
- Pas de duplication durable de deux runtimes concurrents.
- Mesurer taille du bootstrap, temps de build, temps de compilation, allocations, CPU, RSS et latence.
- Garder les adaptateurs hôtes petits, testables et remplaçables.
- Préserver une voie bootstrap minimale et reproductible jusqu'à ce que le self-hosting soit démontré.

## 8. Vocabulaire de maturité

- **Spécifié** : contrat écrit, pas nécessairement codé.
- **Prototype Zig** : preuve d'implémentation transitoire, pas une capacité Heaven-native.
- **Porté en Heaven** : logique correspondante écrite et exécutée par Heaven, tests de conformité passés.
- **Auto-hébergé** : le compilateur construit une version du compilateur à partir des sources Heaven.
- **Bootstrap réduit** : Zig n'est plus requis dans le chemin normal de build.
- **Bootstrap éliminé** : un stage0 alternatif ou un artefact reproductible permet de construire sans Zig.

Ces statuts ne sont pas interchangeables. En particulier, « porté en Heaven » ne signifie pas « auto-hébergé », et « auto-hébergé » ne signifie pas « bootstrap éliminé ».

## 9. Références de cohérence

- _selfhosting_roadmap.md : étapes existantes d'auto-hébergement, à réaligner sur cette frontière.
- _runtime_execution_audit.md : état réel du scheduler, des effets, des acteurs et de la distribution.
- _r1_eval_machine.md : contrat de la machine d'évaluation et de la continuation R1.
- _green_fast.md : arbitrages de coûts et d'allocations.
- _workstreams.md : gouvernance des chantiers parallèles.


## 10. Cas d'application : budget CPU par tâche

La comptabilisation CPU illustre la séparation entre mesure hôte et politique Heaven. Le prototype Zig courant ajoute `Task.cpu_consumed_ns` et `Scheduler.chargeCpu(index, elapsed_ns)`. Cette primitive cumule une durée fournie par l'appelant, détecte le débordement et classe le budget (`unbudgeted`, `within_budget`, `exhausted`). Elle ne mesure pas elle-même le CPU, n'applique aucun quota et ne préempte pas.

La migration cible doit séparer trois contrats :

1. **Provider hôte** : retourne une durée CPU attribuable à l'unité d'exécution concernée, ou `unavailable`. Une mesure `RUSAGE_SELF` du processus entier ne peut pas être attribuée à chaque tâche lorsque plusieurs tâches partagent le processus. Le temps mural n'est pas une mesure CPU.
2. **Comptabilité Heaven** : fonction déterministe qui reçoit une quantité mesurée et l'état de budget, calcule le nouvel état et retourne un résultat explicite. Elle définit les bornes, le traitement des entrées invalides et le débordement sans dépendre d'un type Zig ou d'un allocateur hôte.
3. **Politique Heaven** : décide quoi faire d'un budget épuisé (continuer, refuser une nouvelle tranche, demander une suspension ou annuler selon le contrat). Une décision de suspension n'est valide que si une continuation exécutable possédée a été capturée ; le compteur CPU ne peut pas fabriquer cet état.

Le provider peut rester un adaptateur par plateforme. Les règles de cumul, de budget et de transition de tâche doivent être portées en Heaven. Le même contrat doit s'appliquer aux backends natif et WASM ; si une cible ne peut pas fournir une mesure attribuable, elle publie explicitement cette indisponibilité au lieu de substituer une approximation silencieuse.

**Fixtures de conformité minimales** : cumul sous budget ; égalité exacte au budget ; dépassement ; budget nul ; absence de budget ; durée nulle ; entrée négative rejetée ; overflow transactionnel ; index de tâche invalide ; état de tâche inchangé par la seule comptabilité. Ces cas doivent être exécutés contre le prototype bootstrap et l'implémentation Heaven, avec comparaison des résultats et des erreurs.

**Statut au 2026-12-26** : prototype de comptabilité Zig présent et CI verte sur sa branche ; provider CPU par tâche absent ; politique d'application du budget absente ; implémentation Heaven-native absente. Ne pas annoncer une préemption CPU opérationnelle.
