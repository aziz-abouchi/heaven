# Heaven Development Environment — contrat du plan de contrôle et d'observabilité

**Statut :** contrat d'architecture proposé. Il définit les frontières entre les outils et le runtime ; il ne prétend pas qu'un service HDE unifié ou un protocole de contrôle est déjà implémenté.

## 1. Objectif et périmètre

Le Heaven Development Environment (HDE) regroupe des outils autonomes et composables : Heaven Web IDE, Debugger, Process Manager, Resources Manager, Profiler, Quality & Verification, E-Graph Studio et autres applications futures.

Ces outils partagent des identités, événements et descriptions de ressources, mais conservent leurs responsabilités propres. Hab est le framework web généraliste utilisé par les interfaces qui en ont besoin ; il ne devient ni le plan de contrôle ni le propriétaire de la logique métier des outils.

Le runtime Heaven demeure l'autorité sur l'exécution. Un client HDE ne doit pas simuler une pause, une terminaison ou une limite de ressources si le runtime/hôte ne sait pas réellement l'appliquer.

## 2. Invariants architecturaux

1. **Services autonomes :** chaque outil peut fonctionner sans le Web IDE et possède son API, ses tests et son cycle de vie.
2. **Contrats partagés minimaux :** identité, événements, diagnostics, métriques, capacités et permissions sont communs ; les vues et workflows restent propres à chaque outil.
3. **Pas de fausse unification :** une tâche scheduler, un processus Core, un acteur runtime, un processus OS et une session de debug sont des entités différentes. Leurs identifiants ne sont pas interchangeables.
4. **Runtime autoritaire :** les commandes sont acceptées, refusées ou confirmées par le composant qui possède effectivement la ressource.
5. **Observabilité honnête :** une métrique absente est unavailable, jamais zéro ; chaque valeur indique sa portée, unité, source et précision.
6. **Contrôle distinct de l'observation :** pouvoir lire une métrique n'autorise pas à modifier le processus correspondant.
7. **Budgets bornés :** tailles de messages, files, sessions, événements retenus, durées et opérations sont limitées.
8. **Versionnement :** les schémas sont versionnés et les clients doivent négocier les capacités au lieu de supposer leur présence.
9. **Sécurité par défaut :** aucune commande de contrôle ne découle d'une simple connexion ou d'un identifiant deviné.
10. **GREEN & FAST :** les mesures de ressources et de durée restent séparées ; le coût de l'instrumentation est mesuré.

## 3. Modèle d'identité

Les identifiants ci-dessous sont des espaces de noms conceptuels distincts. Les encodages concrets seront définis dans les contrats d'implémentation.

| Identité | Propriétaire | Rôle |
|---|---|---|
| WorkspaceId + RevisionId | Workspace service | Projet et révision exacte des sources |
| BuildId | Build service | Une tentative de compilation/test |
| RunId | Runtime host | Une exécution lancée depuis un build ou un artefact |
| ProcessId | Process/runtime service | Processus logique, avec génération |
| TaskId | Scheduler | Unité de travail planifiée |
| ActorId | Actor runtime | Acteur et sa mailbox |
| OsProcessId | OS adapter | Processus système observé ou lancé |
| DebugSessionId | Debugger | Session de contrôle et d'inspection |
| TraceId + SpanId | Trace service | Corrélation causale des événements |
| SnapshotId | Resource service | Échantillon immuable de métriques |

Règles :

- expr.Id, les handles de processus, les IDs d'acteurs et les PID OS ne doivent jamais être convertis les uns dans les autres par simple cast.
- Les identités réutilisables comportent une génération ou une incarnation afin d'empêcher qu'un ancien événement soit attribué à une nouvelle instance.
- Toute relation entre deux entités est explicite et porte sa provenance : par exemple un RunId peut lancer plusieurs OsProcessId, ou héberger plusieurs ActorId.
- Une entité terminée reste consultable selon une politique de rétention bornée ; son identité n'est pas réutilisée dans la même génération.

## 4. Enveloppe commune des messages

Tout message de contrôle ou d'observation transporte conceptuellement :

- protocol : nom et version majeure/mineure du contrat ;
- message_id : identifiant unique dans la session ;
- session_id : session authentifiée ;
- request_id : corrélation requête/réponse, facultative pour les événements ;
- subject : type et identité de l'entité concernée ;
- sequence : compteur monotone dans le flux source ;
- timestamp : horodatage monotone local, avec domaine d'horloge ;
- producer : composant et version qui émettent le message ;
- payload : structure typée propre à l'événement ou à la commande.

Les timestamps provenant de machines ou d'horloges différentes ne constituent pas à eux seuls un ordre causal. Les consommateurs utilisent sequence, TraceId et les relations causales disponibles.

Les données non reconnues sont rejetées ou ignorées selon la version et la classe de message ; elles ne sont jamais interprétées comme une commande par défaut.

## 5. Familles d'événements

Les événements décrivent des faits déjà survenus. Ils ne constituent pas des commandes.

### 5.1 Cycle de vie

- WorkspaceOpened, WorkspaceRevisionChanged
- BuildQueued, BuildStarted, BuildFinished, BuildFailed
- RunStarted, RunReady, RunExited, RunCrashed
- ProcessCreated, ProcessStateChanged, ProcessExited
- TaskStateChanged, ActorStarted, ActorStopped, ActorCrashed
- DebugSessionStarted, DebugSessionEnded

Chaque événement de cycle de vie comporte l'identité, la génération, l'état antérieur/nouveau lorsque connu, la cause disponible et la provenance.

### 5.2 Exécution et debug

- SafepointReached
- BreakpointMatched
- ExecutionSuspended
- ExecutionResumed
- FrameSnapshotAvailable
- VariableSnapshotAvailable
- RuntimeDiagnosticRaised

Un événement de suspension précise le mécanisme réel : breakpoint, safepoint, attente I/O, budget, exception ou arrêt externe. L'épuisement d'un budget qui annule un calcul n'est pas présenté comme une suspension reprenable.

### 5.3 Ressources

- ResourceSnapshot
- ResourceBudgetConfigured
- ResourceBudgetExceeded
- ResourcePressureChanged
- ResourceLimitEnforced
- ResourceLimitRejected

Observation, comptabilisation, admission, enforcement et adaptation sont des capacités distinctes. Un événement ResourceBudgetExceeded n'implique pas que le runtime ait effectivement arrêté ou limité l'entité.

### 5.4 Traces et profilage

- SpanStarted, SpanEnded
- ProfileSample
- AllocationSample (si attribuable)
- IoSample (si attribuable)

Les échantillons indiquent s'ils sont exacts, agrégés ou échantillonnés, leur période, leur source et leur coût estimé. Un profiler ne doit pas attribuer à une tâche des compteurs globaux du processus.

## 6. Ressource et métriques

Une métrique est une valeur accompagnée de :

- name, value, unit ;
- scope : run, processus, tâche, acteur, hôte ou domaine matériel ;
- availability : available, unsupported, permission_denied, temporarily_unavailable, collection_failed ;
- source et version du collecteur ;
- precision et méthode : exact, compteur, estimation, échantillonnage ;
- fenêtre temporelle et horloge ;
- éventuelle relation avec une limite ou un budget.

Dimensions cibles :

- wall time, CPU time, reductions et latence ;
- mémoire courante, pic RSS, mémoire vivante si réellement mesurée ;
- nombre et volume d'allocations si attribuables ;
- octets copiés, I/O et réseau ;
- profondeur des files, nombre de wakeups et changements de contexte ;
- énergie et température uniquement lorsque la source matérielle est disponible.

Le contrat reprend l'exigence de ResourceMetrics : null ou état d'indisponibilité n'est jamais transformé en zéro. Les métriques de package RAPL, RSS du processus et compteurs CPU globaux ne sont pas attribués à une tâche individuelle sans mécanisme d'attribution valide.

## 7. Commandes de contrôle et résultats

Les commandes sont distinctes des événements et exigent une permission dédiée.

Commandes conceptuelles :

- StartRun, TerminateRun
- StartProcess, TerminateProcess, SendSignal
- PauseExecution, ResumeExecution, StepInto, StepOver, StepOut
- SetBreakpoint, RemoveBreakpoint
- SetResourceBudget, RemoveResourceBudget
- StartProfile, StopProfile
- CancelTask, CancelActor lorsque le runtime expose réellement ces opérations

Chaque réponse indique l'un des états suivants :

- accepted : la commande a été validée et prise en charge, sans garantir l'effet final ;
- rejected : refus explicite avec code et motif ;
- completed : effet confirmé par le propriétaire de la ressource ;
- failed : opération prise en charge mais échouée ;
- unsupported : capacité absente sur cette cible/version.

Une commande de pause n'est completed que lorsque l'exécuteur confirme l'arrêt à un point sûr. Un signal OS envoyé n'est pas une confirmation de terminaison. Un budget configuré n'est pas une preuve d'enforcement.

Les commandes sont idempotentes lorsque possible ; sinon elles portent un nonce d'opération et détectent les répétitions. Les timeouts ne conduisent jamais à inventer un résultat : le client interroge l'état ou marque le résultat inconnu.

## 8. Capacités, permissions et isolation

Avant une opération, le client découvre les capacités du fournisseur :

- observation des processus et tâches ;
- contrôle du cycle de vie ;
- inspection des frames/variables ;
- pause/reprise et stepping ;
- instrumentation et profilage ;
- lecture des métriques ;
- configuration et enforcement des budgets ;
- accès fichiers, réseau et environnement d'exécution.

Les permissions sont séparées par action et portée : workspace, build, run, processus, hôte. Les droits de lecture, de contrôle, de configuration et d'administration sont indépendants.

Mesures obligatoires :

- authentification et autorisation sur chaque commande ;
- sessions à durée limitée, révocation et audit ;
- exécution isolée avec filesystem, réseau, CPU, mémoire et temps bornés ;
- validation stricte des entrées et tailles de payload ;
- secrets absents des traces et snapshots par défaut ;
- séparation entre données de projet non fiables et service de contrôle privilégié ;
- protection contre replay, confusion d'identité et événements d'une génération précédente ;
- aucune élévation de privilège via les plugins, le debugger ou les tâches générées par IA.

## 9. Responsabilités des outils

| Outil | Autorité / responsabilité | Ne doit pas devenir |
|---|---|---|
| Web IDE | workspace, édition, orchestration de workflows | propriétaire du runtime |
| Debugger | inspection et contrôle d'une session autorisée | moteur d'exécution alternatif |
| Process Manager | cycle de vie des processus et groupes | simple dashboard de PID |
| Resources Manager | collecte, budgets, admission et enforcement exposé | visualisation seule présentée comme contrôle |
| Profiler | collecte et analyse de mesures | source de vérité pour le scheduler |
| Quality & Verification | exécution des campagnes et conservation des preuves | autorité qui transforme un test en preuve formelle |
| Hab | framework web des interfaces | plan de contrôle ou suite de développement |

Les services peuvent être hébergés dans un même binaire au début, mais leurs contrats, permissions, tests et responsabilités restent séparés.

## 10. Stratégie d'implémentation

### C0 — Inventaire et adaptateurs en lecture seule

- Cartographier les identités actuelles de Core, scheduler, acteurs, processus OS et profiler.
- Définir les adaptateurs sans modifier les sémantiques d'exécution.
- Exposer les événements et métriques existants avec leur portée et leurs limites.
- Tester générations, événements tardifs, perte de collecte et champs indisponibles.

**Sortie :** inventaire vérifiable et flux d'observation read-only ; aucune promesse de contrôle.

### C1 — Enveloppes et événements versionnés

- Implémenter les enveloppes, séquences, corrélations et erreurs de protocole.
- Définir le transport local et les limites de files/messages.
- Ajouter replay tests, fuzzing et compatibilité de versions.

**Sortie :** plusieurs clients peuvent consommer le même flux sans dépendre de l'IDE.

### C2 — Process Manager

- Distinguer Run, Process, Task, Actor et OsProcess.
- Ajouter start/stop/join, états confirmés, signaux et arrêt gracieux via leurs propriétaires respectifs.
- Tester races de terminaison, PID réutilisés, génération obsolète et arrêt forcé.

**Sortie :** gestion effective de cycle de vie, avec statut confirmé.

### C3 — Debugger

- Définir safepoints et protocole d'inspection de frames.
- Connecter breakpoints à la correspondance source/MIR.
- Implémenter pause/reprise/step uniquement sur les mécanismes runtime disponibles.
- Tester l'absence de replay d'effets et l'intégrité des ressources lors de suspension/reprise.

**Sortie :** debugger utilisable sur un sous-ensemble déclaré du langage et des backends.

### C4 — Resources Manager et Profiler

- Compléter l'attribution et la disponibilité des métriques.
- Séparer collecte, accounting, admission et enforcement.
- Ajouter snapshots, budgets et historique borné.
- Mesurer l'overhead et fournir GREEN & FAST avec provenance.

**Sortie :** mesures fiables et limites réellement appliquées lorsque la cible le permet.

### C5 — Composition Hab et Web IDE

- Construire les interfaces comme clients des contrats publics.
- Permettre l'ouverture des outils dans des applications séparées.
- Tester perte de connexion, reprise, permissions, multi-workspace et multi-run.

**Sortie :** expérience intégrée sans couplage des outils au cœur Hab.

### C6 — Heaven-native

- Remplacer les adaptateurs Zig/bootstrap lorsque les capacités Heaven-native sont validées.
- Préserver les contrats externes et les tests différentiels.
- Vérifier le build reproductible sans Zig pour les composants migrés.

**Sortie :** migration mesurée, composant par composant, sans big bang.

## 11. Matrice de maturité initiale

| Élément | Base existante | Écart principal |
|---|---|---|
| Diagnostics structurés | première tranche CLI/LSP | champs liés, fixes structurés, couverture domaines |
| Profiler natif | wall/CPU, pic RSS, énergie/thermique optionnels | attribution fine, allocations/copies et transport |
| Scheduler | tâches et états | continuation réellement reprenable, poller et wakeup sans perte |
| Acteurs | runtime mailbox et cycle de vie | convergence avec processus Core/scheduler |
| Hab réactif | prototype JS et tests contractuels | runtime navigateur de production et API publiques |
| Debugger | pas de session de contrôle complète vérifiée | safepoints, frames, source/MIR et protocole |
| Process Manager | primitives runtime/OS dispersées | service de cycle de vie et identité/génération unifiées |
| Resources Manager | mesures partielles | collecte par scope, budgets et enforcement |
| Web IDE | feuille de route documentaire | application et parcours E2E |

Cette matrice est un état initial à revalider sur le commit qui implémentera chaque adaptateur. Elle n'est pas une déclaration de disponibilité produit.

## 12. Validation et critères de confiance

- Tests de contrat pour chaque message et transition d'état.
- Tests différentiels des adaptateurs et sources d'événements.
- Fuzzing des décodeurs, identifiants, payloads, séquences et transitions.
- Tests de concurrence : événements retardés, doublons, ordre, reconnexion, annulation et génération obsolète.
- Tests de sécurité : permissions, replay, injection, limites de taille, isolation et révocation.
- Tests de charge sur files et sessions avec bornes mémoire explicites.
- Benchmarks overhead du profiling, du tracing et des snapshots.
- Traces et snapshots ne sont pas des preuves formelles ; les preuves formelles restent attachées au noyau/proof checker et à leurs hypothèses.

Une livraison est annoncée avec commit exact, cible, capacités négociées, tests exécutés, mesures et limites. Documentation, prototype, test passing, disponibilité opérationnelle et preuve formelle restent des statuts différents.
