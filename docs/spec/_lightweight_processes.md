# Processus légers Heaven — contrat d'architecture et de performance

**Statut :** contrat cible et plan de convergence. Ce document ne prétend pas que les garanties cibles sont déjà implémentées.

## 1. Objectif

Heaven doit fournir des processus légers de type Erlang : des unités d'exécution isolées, identifiées par PID, communiquant par messages, supervisables et distribuables, avec un coût par processus suffisamment faible pour permettre des dizaines ou centaines de milliers de processus sur une machine adaptée.

« Léger » ne signifie pas seulement « pas de thread OS par processus ». Cela implique aussi :

- création et terminaison peu coûteuses ;
- mémoire résidente par processus mesurée et bornée ;
- aucun stack OS réservé par processus ;
- ordonnanceur à coût prévisible, sans scan global O(N) à chaque réveil ;
- mailboxes bornées, backpressure explicite et admission contrôlée ;
- isolation de l'état mutable et ownership des messages explicite ;
- aucun coût de runtime pour les capacités non utilisées ;
- préemption seulement lorsque l'état d'exécution est réellement reprenable.

Les objectifs de capacité sont des objectifs de benchmark, pas des garanties universelles indépendantes de la charge, du matériel et de la taille des messages.

## 2. État observé sur le dépôt audité

Les mécanismes existants doivent être conservés et converger, pas être remplacés par une seconde pile :

1. `src/core/engine_expr.zig` contient `Process` dans le moteur d'évaluation : mailbox de `expr.Id`, trace MPST, handler/state, liens, trap-exit et état vivant. Les processus sont stockés dans `Engine.processes`, une `AutoHashMapUnmanaged(u32, Process)`.
2. `src/runtime/actor/` contient un second modèle : `Actor`, `Lifecycle`, `Mailbox` et `ActorRegistry`.
3. `src/runtime/scheduler/` contient les tâches, la sélection, les budgets, les attentes et les identités de continuation.
4. `core/std/otp/` contient des prototypes Heaven de GenServer et de supervision.

L'audit `_runtime_execution_audit.md` relève explicitement que les deux modèles de processus/mailbox ne sont pas unifiés, que la continuation d'évaluateur n'est pas encore reprise de bout en bout et que la préemption générale n'est donc pas acquise.

**Conséquence :** ne pas créer un troisième type de processus, un deuxième registre PID, une deuxième mailbox ou un second scheduler. La prochaine étape est un inventaire de correspondance et une migration vers un propriétaire canonique.

## 3. Modèle logique canonique

Un processus est une identité logique durable pendant sa vie, distincte de son worker, de sa tâche momentanée et de son emplacement mémoire.

- **PID** : identité stable et non réutilisée sans génération vérifiable.
- **ProcessControlBlock (PCB)** : état minimal du processus, références vers les ressources froides et compteurs nécessaires.
- **Mailbox** : file de messages du processus, avec admission, limites et ownership explicites.
- **Continuation** : état exécutable de reprise, détenu par le runtime et associé à une génération.
- **Scheduler task** : unité temporaire d'ordonnancement. Un processus bloqué n'occupe pas un worker.
- **Worker** : thread OS ou cœur qui exécute momentanément une tâche ; jamais l'identité du processus.
- **Supervisor** : propriétaire de la politique de redémarrage, pas un deuxième scheduler.
- **Session MPST** : contrat de communication typé, distinct du PID et de l'identité du processus.

La relation cible est un processus logique pour au plus une exécution active à la fois, mais une continuation peut être suspendue et déplacée entre workers si l'ownership, les ressources et la sérialisation l'autorisent.

## 4. Invariants de fonctionnement

1. **Pas de thread par processus.** Les processus prêts sont exécutés par un pool de workers borné ; les processus bloqués ne consomment pas de worker.
2. **Pas de pile native par processus.** Les piles/continuations sont représentées par des structures runtime bornées ou des transformations CPS/état, et ne sont allouées que si nécessaire.
3. **Un seul propriétaire mutable.** À un instant donné, un processus est détenu par un worker ou par une structure de suspension identifiée ; aucune exécution concurrente de son état mutable.
4. **Mailbox par processus.** Ordre FIFO garanti par défaut pour les messages d'un même expéditeur, et ordre global d'arrivée documenté selon le protocole de transport. Ne pas promettre un ordre causal global non implémenté.
5. **Backpressure.** Limites configurables en nombre de messages, octets et coût éventuel ; refus, attente ou stratégie de débordement explicitement typés. Pas de croissance silencieuse non bornée.
6. **Wakeup sans lost wakeup.** Enregistrement d'attente et test de mailbox doivent être atomiques du point de vue du coordinateur ; chaque attente a une génération et une seule résolution gagnante.
7. **Fairness.** Les politiques doivent éviter starvation et scans complets à chaque événement. Mesurer coût d'enqueue/dequeue, sélection et réveil à 1k/10k/100k processus.
8. **Crash isolation.** Un crash termine un processus et produit un signal de sortie selon les liens/monitors ; la politique de redémarrage appartient au supervisor.
9. **QTT/ownership.** Le transfert de message consomme ou emprunte explicitement la ressource ; les buffers ne sont jamais libérés deux fois ni utilisés après transfert.
10. **Distribution explicite.** PID local et PID global ne sont pas confondus. Routage, incarnation, partitions, détection de nœud et sémantique de livraison doivent être spécifiés séparément.

## 5. Conception mémoire : hot/cold split

Ne pas optimiser sur intuition. Mesurer d'abord `@sizeOf`, allocations et RSS sous charge contrôlée. Puis séparer :

- **Hot PCB** : PID/génération, état, priorité, pointeurs/indices vers mailbox et continuation, bits de scheduling.
- **Cold state** : nom, métadonnées de supervision, traces MPST, diagnostics, compteurs rarement lus.
- **Mailbox storage** : allocation paresseuse, segments ou ring buffers bornés ; éviter un buffer préalloué complet par processus inactif.
- **Continuation storage** : alloué à la suspension effective, libéré à la terminaison ou après reprise réussie.
- **Registry** : stockage dense/segmented avec index PID, éviter un pointeur alloué séparément par processus si un slab stable peut suffire.

Les structures ne doivent pas être séparées si le coût d'indirection et le cache-miss dépasse le gain mémoire. Le choix hot/cold, slab, arena ou ring buffer sera décidé par mesures et non par préférence esthétique.

## 6. Ordonnancement et parallélisme

Concurrence, préemption et parallélisme multicœur sont trois propriétés différentes.

- Le scheduler choisit les processus prêts selon une politique mesurable : FIFO, priorité avec aging, EDF lorsque pertinent.
- Le pool de workers exécute plusieurs processus simultanément sur plusieurs cœurs.
- Un processus ne peut être présent que dans une file d'exécution à la fois.
- Le transfert worker-to-worker exige une continuation reprenable, un lease one-shot, une génération et un protocole d'ownership.
- Une interruption par fuel ou timer n'est pas une préemption reprenable si la continuation n'est pas capturée.
- Les tâches bloquées sur mailbox, timer, I/O ou session MPST sont retirées des queues actives jusqu'à résolution.

## 7. Contrat OTP

Les abstractions OTP sont natives dans l'écosystème, sans imposer leur coût aux programmes qui ne les utilisent pas :

- `spawn`, `send`, `receive`, PID et liens/monitors ;
- GenServer et StateMachine ;
- supervisors `one_for_one`, `one_for_all`, `rest_for_one`, avec intensité/période de restart ;
- applications et dépendances de démarrage ;
- registry, tracing et introspection ;
- distribution, nœuds, incarnation et reconnexion.

Le processus, le scheduler et le supervisor ont chacun un propriétaire unique. OTP ne réimplémente pas la mailbox ou l'ordonnanceur.

## 8. Plan de consolidation

### P0 — Mesurer et cartographier
- Inventorier tous les types PID/process/task/mailbox et tous les chemins spawn/send/receive/run/exit.
- Capturer taille des structures, allocations par processus, RSS, coût spawn/exit et latences de mailbox.
- Établir des tests différentiels entre le modèle `Engine.Process` et `runtime/actor`.

### P1 — Unifier l'identité et la mailbox
- Définir un type PID/génération canonique.
- Définir un contrat mailbox commun, borné, avec ownership explicite.
- Adapter les deux façades existantes au contrat sans changer la sémantique publique avant tests.

### P2 — Unifier cycle de vie et scheduler
- Une seule machine d'état du processus.
- Une relation explicite Process ↔ Task ↔ Continuation.
- Wakeup atomique, timeouts, cancellation et stale-event rejection.

### P3 — Pool de workers
- Introduire le parallélisme CPU seulement après continuation reprenable et ownership vérifié.
- Work stealing optionnel, files locales et stratégie de réveil mesurée.
- Tests de stress, races, cancellation, crash et absence de double exécution.

### P4 — OTP, MPST et distribution
- Brancher supervision et sessions sur le même cycle de vie.
- Ajouter transport et identité distribuée sans confondre livraison, ordre, progression et tolérance aux partitions.

### P5 — Self-hosting
- Porter les API, outils d'observation et outils de test vers Heaven.
- Zig reste bootstrap transitoire, jamais propriétaire architectural permanent.

## 9. Gates de performance et de correction

Chaque campagne doit publier les données brutes, versions, configuration, workload et état de validation.

| Axe | Mesures minimales |
|---|---|
| Densité | 1k / 10k / 100k processus inactifs, mémoire totale et octets/processus |
| Création | spawn/s, p50/p95/p99, allocations et octets alloués |
| Arrêt | exit/s, coût de nettoyage, mémoire retenue |
| Mailbox | messages/s, latence p50/p95/p99, octets/message, copies |
| Scheduling | coût de sélection selon N, fairness, starvation, queue depth |
| Concurrence | throughput, latence, workers actifs, migrations |
| Résilience | crash/restart, supervision storms, messages en vol |
| Ressources | CPU, RSS, allocations, énergie du domaine mesuré, réseau |

Profils obligatoires : idle, nominal, burst, saturation et long-running. Java/Erlang/Pony/Go et Heaven doivent être comparés sur des sémantiques et workloads déclarés. Un résultat n'est comparable que si les garanties et le travail accompli sont explicités.

### Seuils de validation

- Aucun thread OS créé par processus logique.
- Aucun processus bloqué qui monopolise un worker.
- Aucune perte ou duplication de message dans les scénarios garantis par le protocole.
- Aucun double exécuteur pour un PID.
- Aucune fuite d'ownership lors de send, cancel, exit et restart.
- Croissance mémoire bornée par les limites de mailbox et les ressources explicitement configurées.
- Résultats à 1k/10k/100k disponibles avant de revendiquer une capacité de grande échelle.

## 10. Distinctions à préserver

- PID ≠ TaskId ≠ ContinuationId ≠ WorkerId.
- Processus léger ≠ green thread déjà préemptible.
- Scheduler coopératif ≠ préemption ≠ parallélisme multicœur.
- Mailbox FIFO locale ≠ ordre causal distribué.
- MPST progression ≠ terminaison distribuée.
- Supervisor restart ≠ transaction distribuée.
- Tests de stress ≠ preuve formelle.
- Faible mémoire observée ≠ garantie mémoire universelle.

## 11. Décision

Le modèle de référence est un runtime à processus légers, mailboxes bornées, continuations reprenables et pool de workers borné, inspiré d'Erlang/OTP sans copier ses choix internes aveuglément. Les deux implémentations de processus actuelles sont des façades/prototypes à réconcilier, pas deux architectures durables.

Toute optimisation doit être mesurée, traçable, réversible et sans affaiblissement des garanties de typage, ownership, protocoles ou reprise.
