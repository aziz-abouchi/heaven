# Runtime resource-aware, reactive, asynchronous and stream-oriented

**Date:** 2026-12-26  
**Status:** architecture contract and implementation roadmap. This document does not claim that the complete model is implemented.

## 1. Design target

Heaven is to support functional composition, reactive propagation, non-blocking asynchronous operations and incremental streams as first-class programming styles. These are not four unrelated libraries: they must share one execution model, one ownership model and one resource-accounting model.

The runtime must optimize the total useful work and its resource envelope, not merely peak throughput. The objectives are:

- low and predictable CPU consumption, bounded scheduling latency and fairness;
- bounded live memory, low allocation/copy volume and prompt release;
- low startup and wake-up overhead;
- incremental processing without materializing whole collections unnecessarily;
- backpressure instead of unbounded queues;
- cancellation and structured shutdown without leaked tasks or retained regions;
- graceful degradation under CPU, memory, I/O or network pressure.

Correctness, deterministic ownership and protocol semantics take precedence over a local speedup.

## 2. One execution model

The intended runtime unifies:

1. **Task/process:** isolated unit of scheduling, ownership root and resource budget.
2. **Continuation:** owned, resumable execution state. A budget expiry is not a continuation.
3. **Effect operation:** typed request (I/O, timer, channel, storage, network, etc.) handled by an explicit scoped handler.
4. **Stream:** a pull/push protocol over bounded demand, not an implicitly materialized list.
5. **Actor/channel:** message ownership transfer and isolation boundary.
6. **Scheduler:** fair selection, wake-up, cancellation, deadline and budget enforcement.
7. **Region:** bounded allocation domain whose lifetime is statically or dynamically tied to task/continuation/stream ownership.

The semantic contracts belong to Heaven. Zig remains a temporary bootstrap/host adapter for OS primitives until Heaven can implement or generate the relevant runtime components.

## 2.1 — Audit des implémentations existantes (2026-12-26)

Les noms similaires dans le dépôt ne désignent pas encore un même protocole :

| Composant | Comportement observé | Statut |
|---|---|---|
| `core/stream.hvn` | `Stream a = Cons a (Stream a) | End`, avec `delay/force`, générateurs infinis et map/filter/take/drop | Flux purement fonctionnel et paresseux ; pas de demande asynchrone, annulation ni backpressure runtime |
| `lib/std/stream.hvn` | `SNil/SCons` strict, map/filter/take sur une séquence finie | Utilitaire de séquence strict ; ne doit pas devenir un second noyau Stream |
| `lib/std/channel.hvn` | File persistante bornée à deux listes (`front`/`rear`), réception `Result ChannelItem`, projections explicites de la valeur et du nouvel état | FIFO séquentiel implémenté ; tests d'ordre ajoutés, validation CI en attente. Inversion différée de `rear`, coût amorti O(1) sur une séquence linéaire d'opérations. Pas encore un canal asynchrone : pas de suspension, backpressure runtime, fermeture ni annulation |
| `src/runtime/actor/mailbox.zig` | FIFO de payloads octets possédés, bornes en nombre et en octets, copie à l'envoi et transfert au receive | Mailbox runtime utile, mais séparée des processus Core et de la sémantique Heaven-native |

Conséquences :

- Conserver `core/stream.hvn` comme référence du flux purement fonctionnel paresseux pendant la convergence.
- Classer `lib/std/stream.hvn` comme utilitaire de séquence fini historique ; ne pas lui ajouter un protocole concurrent.
- `lib/std/channel.hvn` expose désormais le message et le nouvel état via `ChannelItem`, et teste l'ordre FIFO sur deux messages. Cela établit uniquement le contrat séquentiel de la file persistante ; cela ne fournit pas encore l'attente asynchrone, le réveil, la fermeture, l'annulation ni le backpressure runtime.
- Le runtime doit unifier les protocoles derrière une abstraction typée et possédée ; les représentations `expr.Id`, payloads sérialisés et valeurs Heaven ne sont pas interchangeables sans contrat de durée de vie/transport.
- Aucune de ces implémentations ne fournit aujourd'hui à elle seule le contrat `Item | Pending | End | Error` avec demande bornée et annulation.

Cet audit évite de confondre la paresse d'une valeur fonctionnelle avec l'asynchronisme, ou une file bornée avec une communication FIFO correcte.

## 3. Stream contract

A stream is conceptually a producer of zero or more values with an explicit terminal outcome:

- next(demand) -> Item | Pending | End | Error
- cancel(reason) is idempotent and releases producer-owned resources.
- Demand is finite and accounted for. A consumer cannot silently cause unbounded buffering.
- Every item has a clear ownership rule: borrowed for a scoped callback, transferred, or explicitly shared.
- Errors and completion are terminal protocol events, not sentinel payload values.

The exact surface syntax and type constructors remain to be designed against the existing infix grammar and QTT. These signatures are semantic notation, not a claim that the API already exists.

### Operators

The standard pipeline should include map, filter, flatMap, scan, take, drop, zip, merge, concat, window, buffer, fold and collect.

- Stateless operators should fuse into a single loop/state machine when semantics permit.
- Stateful operators must declare retained state and its lifetime.
- collect is an explicit materialization boundary.
- buffer(n) is bounded and exposes overflow policy.
- Parallel operators declare ordering, concurrency and resource limits.
- A pipeline must not allocate one task or one heap object per element by default.

## 4. Backpressure and boundedness

Backpressure is end-to-end. A slow sink reduces upstream demand; it must not merely move the queue elsewhere.

Every asynchronous boundary declares:
- maximum item count and, where useful, maximum bytes;
- overflow policy: suspend producer, reject, drop oldest/newest, or fail;
- whether ordering is preserved;
- whether delivery is best-effort or acknowledged;
- ownership and cleanup on cancellation, failure and shutdown.

Unbounded queues are forbidden as an implicit default. Network delivery guarantees (at-most-once, at-least-once, exactly-once within a defined scope) must be stated separately; UDP send success is not peer acknowledgement.

## 5. Async, cancellation and structured concurrency

An asynchronous wait suspends a task without blocking an OS thread. The wait is represented by a continuation plus a registration with a timer, I/O poller, channel or other event source.

Required semantics:
- cancellation propagates through child scopes according to an explicit policy;
- child tasks are joined, cancelled or transferred before their parent scope exits;
- resource cleanup runs exactly once on normal completion, error and cancellation;
- deadlines and timeouts are distinct from CPU budgets;
- blocking foreign calls are isolated in a bounded blocking pool and are never mislabeled as async;
- a task is marked suspended only when its continuation is owned and resumable.

The current perform/handle implementation is experimental and does not capture continuations. The R1 owned-continuation prototype is local and is not yet a complete scheduler. These gaps remain blocking prerequisites.

## 6. Reactive model

Reactive computation is dependency-driven, not a global polling loop.

- A signal/source publishes versioned changes.
- Derived nodes track dependencies and invalidate only affected descendants.
- Recompute is lazy or scheduled according to an explicit policy.
- Multiple updates may be coalesced only where the declared semantics permit it.
- Cycles are rejected or handled by an explicitly defined fixed-point semantics.
- Subscriptions have bounded queues, cancellation and ownership.
- UI rendering, monitoring and distributed state updates consume the same stream protocol.

Pure derived computations can be memoized and incrementally recomputed. Effects are never silently repeated by cache invalidation.

The reactive substrate is being consolidated in _reactive_cells_propagators.md. It distinguishes versioned state Cells, pure Derived values, partial-information KnowledgeCells, directional/constraint Propagators, transactions and explicit effects. Hab's first JavaScript prototype is tracked in PR #205; it is not yet a Heaven-native runtime or a River scheduler implementation. River integration follows the epoch and cancellation contract in _river_reactive_scheduling.md. FRP Event/Behavior is a temporal library over this substrate, not a competing dependency graph.

## 7. Resource model and optimization

Each task and asynchronous boundary should expose a resource vector:

R = (cpu_time, reductions, live_bytes, peak_bytes, alloc_count, allocated_bytes, copied_bytes, io_bytes, net_bytes, queue_depth, latency, energy, thermal)

Every field carries availability, scope, precision and provenance. Missing data is unavailable, never zero. Process-wide CPU time must not be attributed to individual tasks.

### CPU

- Avoid wakeups, polling and scheduler churn; use event-driven readiness.
- Batch small messages and I/O where latency constraints allow.
- Fuse pure stream operators and eliminate intermediate traversals.
- Use static dispatch and specialization on hot paths.
- Apply fair scheduling with explicit quantum, deadline and priority policy.
- Adapt concurrency to measured CPU saturation and queueing latency.
- Never infer task CPU time from process-wide counters.

### Memory

- Use QTT/ownership to prove when values can be moved, borrowed, reused or erased.
- Allocate stream state in bounded regions tied to stream/task lifetimes.
- Reuse buffers with explicit capacity and ownership; avoid per-item allocation.
- Prefer compact tagged representations, contiguous frames and arenas where lifetime permits.
- Bound queues by both element count and bytes.
- Apply backpressure before memory pressure becomes an emergency.
- Do not reset a region while a continuation, closure, actor or external value can reference it.
- Measure fragmentation, retained capacity, peak live bytes and allocation churn separately.

### Latency, I/O and energy

- Track end-to-end latency and queueing time, not only service time.
- Use platform event pollers and batched syscalls behind a portable host interface.
- Reduce copies through ownership transfer and scatter/gather I/O where safe.
- Report energy and thermal metrics only when the hardware exposes reliable counters.
- Optimize energy per useful unit of work as well as total energy.

## 8. Adaptive resource control

A resource controller may adjust concurrency, batch size, queue admission and optional work using measured pressure. It must not change program results or reorder observable effects unless the program's declared semantics permit it.

Hard memory limits require deterministic admission/failure behavior. CPU budgets require attributable measurement or deterministic reduction budgets. The runtime must distinguish:
- measurement;
- accounting;
- admission control;
- scheduling policy;
- enforcement;
- adaptive optimization.

These are separate capabilities with separate tests.

## 9. Hab observability

Hab's Runtime Observatory should present the same resource vector at task, process, node and network scopes, with:
- current and peak usage;
- budget versus consumption;
- queue depth and backpressure state;
- task state and continuation ownership;
- stream throughput, dropped/rejected items and end-to-end latency;
- cancellation and failure propagation;
- source, precision and availability of every metric.

A graph is not a measurement source. Hab must expose unavailable fields honestly and allow tracing a metric to its provider.

## 10. Conformance and benchmark suite

Add deterministic tests for:
- bounded memory under a deliberately slow consumer;
- producer suspension and resumption without lost or duplicated items;
- cancellation at every pipeline stage and exactly-once cleanup;
- stream fusion equivalence against an unfused reference interpreter;
- ordering and error propagation across merge, zip and parallel maps;
- fairness between CPU-bound and I/O-bound tasks;
- scheduler wake-up and cancellation races;
- ownership safety across task/continuation/region boundaries;
- bounded queue behavior at count and byte limits;
- adaptive controller stability and non-interference with pure results.

Benchmark dimensions separately: throughput, p50/p95/p99 latency, CPU time, peak/live memory, allocations, copied bytes, context switches, wakeups, queue depth, energy per item and compilation cost. Always record hardware/software provenance and compare semantically equivalent programs.

## 11. Delivery sequence

- **S0 — contracts:** define stream, cancellation, demand, ownership, queue and resource semantics. (This document.)
- **S1 — continuation/scheduler:** make R1 continuations resumable in the real execution machine; add fair task scheduling and event-driven wakeups.
- **S2 — bounded channels:** connect actors and network queues to demand, byte limits, cancellation and explicit delivery semantics.
- **S3 — stream core:** implement pull protocol and fused pure operators with differential tests.
- **S4 — async effects:** typed I/O/timer/channel operations, scoped handlers, structured concurrency and cleanup.
- **S5 — reactive graph:** dependency tracking, invalidation, coalescing and incremental recomputation.
- **S6 — resource controller:** attribution, budgets, admission and adaptive policies.
- **S7 — Hab integration:** traces, live metrics, profiler and debugger controls.
- **S8 — Heaven-native runtime:** migrate scheduler, stream engine, effects and resource policies from Zig bootstrap to Heaven.

No phase is considered complete from documentation alone. Each needs implementation, tests, measured results and an explicit bootstrap-removal path.

## 12. Event-driven scheduling et processus légers

Cette section précise comment appliquer S1/S2 sans introduire un second modèle
de concurrence. Elle ne remplace ni C1-C5 de `_concurrency.md`, ni le contrat
R1 de `_r1_eval_machine.md`.

### 12.1 Vocabulaire et responsabilités

- **OS worker** : thread hôte qui exécute le scheduler et les transitions.
- **Process Heaven** : identité logique isolée, état, mailbox/capabilities et
  politique de durée de vie ; ce n'est jamais un thread OS par défaut.
- **Task** : unité exécutable ordonnançable, rattachée à un scope structuré ou
  au traitement d'un acteur.
- **Continuation** : état possédé qui permet de reprendre exactement au prochain
  pas sémantique. Un simple index de tâche ou un budget épuisé n'en est pas une.
- **Stream** : protocole de demande et de livraison d'items ; il n'est ni un
  worker ni une tâche par élément.
- **Event source** : poller I/O, timer, mailbox, canal ou source réactive qui
  signale qu'une condition d'attente est satisfaite.

Un acteur persistant peut traiter plusieurs messages séquentiellement avec une
même identité et une même mailbox. Une tâche courte peut être créée pour une
opération structurée. Le runtime ne doit pas créer automatiquement un process,
une continuation heap-allocated ou une tâche par item de stream.

### 12.2 Contrat d'attente événementielle

Une opération asynchrone suit ce cycle conceptuel :

1. La tâche en cours enregistre une attente sur une clé opaque
   `WaitKey(source, generation, condition)`.
2. La machine d'évaluation produit une continuation possédée et valide.
3. Le scheduler associe continuation et attente, puis marque la tâche
   `.blocked` dans une transition atomique du point de vue du runtime.
4. Le worker exécute une autre tâche prête ; il ne boucle pas en attendant
   l'événement et ne réserve pas un thread pour la tâche bloquée.
5. Le poller ou la source publie un événement borné. Le coordinateur valide
   la génération et réveille la tâche au plus une fois pour cette attente.
6. La continuation est remise en file ; la reprise commence au prochain pas
   sémantique, sans rejouer les effets déjà validés.

Un événement de disponibilité n'est pas le résultat de l'opération : le
consommateur doit encore lire/recevoir les données et traiter les erreurs.
Les événements peuvent être fusionnés/coalescés uniquement si la source
déclare une sémantique de niveau (level-triggered) ou si le protocole garantit
que l'information n'est pas perdue. Pour une source edge-triggered, le handler
doit drainer jusqu'à `WouldBlock` ou réarmer explicitement l'intérêt.

### 12.3 Course, doublons et arrêt

Chaque enregistrement d'attente possède une génération monotone. Les événements
tardifs d'une génération antérieure sont ignorés ; un handle recyclé ne peut
donc pas réveiller une tâche différente. Le réveil, l'annulation et la
terminaison se disputent une transition unique :

- `.blocked → .ready` : un événement valide gagne ;
- `.blocked → .cancelled` : l'annulation gagne ;
- les événements ultérieurs sont ignorés et ne réaniment jamais une tâche
  terminale ;
- un événement dupliqué ne produit ni double enqueue ni double resume ;
- l'échec d'inscription à l'event source laisse la tâche dans son état
  antérieur, sans attente orpheline.

Le nettoyage de la registration, des buffers et des capabilities empruntées
doit être exécuté exactement une fois. La fermeture d'une source réveille les
attentes avec un résultat terminal explicite (`End` ou `Error`), jamais par
un payload sentinelle.

### 12.4 Files, batching et backpressure

- Les files d'événements et de ready tasks ont des limites explicites en
  nombre et en mémoire ; aucune file auxiliaire non bornée ne doit contourner
  la limite de mailbox.
- Les notifications redondantes pour une même clé peuvent être coalescées
  dans un bit/état de readiness, sans perdre les messages déjà stockés dans
  la mailbox.
- Le poller retourne des lots bornés. Le scheduler traite un quantum borné
  avant de repoller, afin d'éviter qu'un flot d'événements affame les tâches
  CPU-bound ou que les tâches affament les événements I/O.
- Les APIs de batch et de transfert de propriété sont préférées aux
  allocations par message ; le chemin `Mailbox.sendOwned` existant fournit
  déjà un transfert sans copie lorsque l'allocateur et la propriété sont
  compatibles. Le chemin `send` reste une API de commodité qui copie.
- Une mailbox pleine doit appliquer sa politique déclarée (suspension du
  producteur, rejet ou politique de perte explicite) ; le scheduler ne doit
  pas accepter un événement qui implique une allocation hors quota.

### 12.5 Processus légers : choix à mesurer, pas à présumer

Le contrat source reste uniforme, mais la représentation doit être choisie
par cible et validée par benchmark :

- **stackless/state-machine** : frames compactes possédées ; coût mémoire
  proportionnel à l'état vivant ; suspension naturelle aux frontières de pas.
- **stackful/fiber** : pile dédiée et reprise plus directe des appels ; coût
  mémoire par pile, gestion des guards et contraintes de migration.
- **OS thread** : réservé aux workers et aux appels bloquants isolés, jamais
  créé par défaut pour chaque acteur ou tâche.

Cette comparaison affine les profils d'implémentation sans annuler la décision
hybride native/WASM déjà actée dans C1. Toute évolution de C1 devra être
motivée par des mesures et une preuve d'équivalence sémantique.

Le runtime doit réutiliser les workers : un grand nombre de tâches bloquées
ne doit pas augmenter le nombre de threads hôtes. Les appels étrangers
bloquants restent confinés dans un pool borné, avec quotas et propagation
d'annulation lorsqu'elle est possible.

### 12.6 Mesures GREEN & FAST et tests d'acceptation

Ajouter des workloads comparables, en plus des microbenchmarks CPU/mémoire :

- fan-in/fan-out de messages avec charge et tailles de payload identiques ;
- pipeline source → map/filter → sink avec consommateur volontairement ralenti ;
- nombreuses tâches attendant des timers/I/O, puis réveil en rafales ;
- cancellation/wakeup race, doublons et événements obsolètes ;
- actor long-lived traitant une séquence de messages sans création d'une tâche
  par message, comparé à la variante task-per-message ;
- transfert `sendOwned` contre copie `send`, avec résultats identiques.

Mesurer séparément le débit utile, p50/p95/p99 end-to-end, CPU attribuable,
mémoire live/pic, allocations, octets copiés, threads OS, changements de
contexte, wakeups, profondeur de files et énergie/item si disponible. Les
résultats doivent inclure le coût de création, la latence de queue et le coût
de nettoyage ; une meilleure moyenne ne justifie pas une queue non bornée.

Critères bloquants : aucune perte ni duplication, FIFO lorsque promis,
absence de busy-poll, bornes respectées sous consommateur lent, absence de
réveil après annulation/terminaison, nettoyage exactement une fois et reprise
sans replay. Les tests de concurrence doivent inclure fuzzing des ordres
d'événements et des générations, pas seulement des tests séquentiels.

### 12.7 Ordre d'implémentation proposé

1. Finaliser R1 (frames possédées et reprise exacte) avant d'autoriser un
   scheduler à suspendre une expression arbitraire.
2. Introduire `WaitKey` et le registre d'attentes avec générations, tests
   déterministes et transition wake/cancel atomique.
3. Brancher mailbox admission → readiness → scheduler, sans rendre le réveil
   implicite dans une API qui peut échouer après admission.
4. Ajouter le poller natif derrière une interface hôte et un adaptateur WASM
   coopératif ; le modèle de résultat reste identique.
5. Construire le protocole Stream sur ces primitives, puis fusionner les
   opérateurs purs.
6. Ajouter les workloads GREEN & FAST avant de changer la représentation
   stackful/stackless ou les tailles de buffers.

État honnête : ce contrat ne crée pas encore de poller, de registre d'attentes,
de Stream asynchrone ni de processus légers Heaven-native. Il fixe les
invariants et l'ordre qui empêchent ces ajouts de contourner la machine R1,
les quotas ou la propriété des ressources.


## 13. Première primitive exécutable : WaitKey (prototype scheduler)

Le scheduler possède maintenant une première primitive locale de wait registration,
sans poller ni I/O asynchrone :

- `WaitKey = (task_slot, task_id, source_id, generation)` est une identité de
  valeur gérée par le scheduler (pas un secret ni une capability cryptographique) ; le slot est un
  index append-only stable qui permet une résolution O(1), tandis que TaskId
  valide l'identité ; les identifiants de source restent opaques au scheduler.
- `beginWait` n'accepte qu'une tâche `.ready` ou `.running`, incrémente
  une génération monotone, conserve l'état antérieur et passe la tâche à
  `.blocked` dans la même transition du scheduler.
- `abortWait` restaure cet état si l'inscription de la source échoue ; tout
  événement tardif portant la clé abandonnée est ensuite rejeté.
- `wakeWait` valide l'identité unique de tâche, la génération et la source,
  consomme l'attente et rend la tâche `.ready` une seule fois.
- `cancelWait` consomme la même attente et passe la tâche à `.cancelled` ;
  répéter l'annulation de cette génération renvoie `already_cancelled`.
- Les événements retardés d'une génération antérieure, les sources incorrectes,
  les slots hors limites ou dont le TaskId ne correspond pas, les réveils en
  double et le débordement de génération sont refusés sans réveiller une
  mauvaise tâche.
- Les API historiques `wake` et `wakeActor` restent compatibles et
  invalident toute clé active ; les nouveaux producteurs d'événements doivent
  utiliser `wakeWait`.

Cette tranche est volontairement limitée : les méthodes du Scheduler sont
sérialisées par le coordinateur runtime et ne prétendent pas être
thread-safe à elles seules. Le slot stable évite une recherche linéaire par événement,
mais sa stabilité dépend du caractère append-only de la table des tâches. Il n'existe pas encore de registre externe,
de poller, de réservation atomique inter-threads, de rollback automatique
côté source, ni de continuation R1 raccordée. Le producteur doit appeler
`abortWait` si l'inscription de source échoue, puis retirer toute registration
partielle ; il n'expose la clé à la source qu'après armement réussi.


## 14. Transfert de propriété depuis l'API Actor

`Actor.sendOwned(sender, payload)` expose désormais le transfert de buffer déjà
présent dans `Mailbox.sendOwned` :

- succès : la mailbox devient propriétaire du buffer, sans copie du payload ;
- refus (acteur terminal, quota, taille, allocation de métadonnées) : le
  propriétaire appelant conserve le buffer et doit le libérer ;
- après `receive`, le destinataire devient propriétaire et libère le payload
  avec l'allocateur convenu.

L'API `send` reste la voie de commodité qui copie les octets. Les deux contrats
sont explicites ; aucun partage mutable implicite ni durée de vie empruntée
n'est introduit. Cette primitive réduit une copie et une allocation de payload
lorsque l'appelant possède déjà un buffer compatible. Le gain réel dépend de
la taille et du profil d'utilisation et reste à mesurer.


**Contrainte d'allocateur :** le buffer passé à `Actor.sendOwned` doit être libérable
par l'allocateur de la mailbox. Après succès, la mailbox puis le destinataire
le libèrent avec cet allocateur. En cas d'échec, l'appelant conserve le buffer
et le libère avec son allocateur d'origine. Si cette compatibilité n'est pas
garantie, utiliser `Actor.send`, qui copie les octets dans l'allocateur de la
mailbox.


### 12.3 Timed wait primitive (scheduler layer)

The scheduler exposes a deterministic timed-wait transition:

- `beginTimedWait(task, source, timeout_ns)` computes a checked absolute deadline from the scheduler's monotonic `now_ns` and blocks the task.
- `tick(delta_ns)` advances that clock without wraparound.
- `expireTimedWaits()` resolves every due wait as `timed_out` and makes its task ready. The deadline is inclusive (`now_ns >= deadline`).
- Event wake, timeout, cancellation and termination compete through serialized scheduler transitions; only the first valid resolution wins. Stale event keys cannot revive an expired task.
- Deadline overflow is rejected before the task is mutated. Ordinary event waits remain untimed.

This is a scheduler primitive, not yet an end-to-end asynchronous timeout: the runtime coordinator must feed it a real monotonic clock and poll or arm the next timer, and the evaluator must own a resumable continuation before blocking. MPST `ep_recv_timeout` must not claim wall-clock timeout semantics until those integrations and cross-target tests exist.
