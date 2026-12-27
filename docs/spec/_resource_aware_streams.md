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
| `lib/std/channel.hvn` | Valeur persistante bornée avec une seule liste ; envoi en tête et retrait en tête | Prototype de capacité, pas un canal FIFO : l'ordre est LIFO et la valeur reçue n'est pas exposée par l'API actuelle |
| `src/runtime/actor/mailbox.zig` | FIFO de payloads octets possédés, bornes en nombre et en octets, copie à l'envoi et transfert au receive | Mailbox runtime utile, mais séparée des processus Core et de la sémantique Heaven-native |

Conséquences :

- Conserver `core/stream.hvn` comme référence du flux purement fonctionnel paresseux pendant la convergence.
- Classer `lib/std/stream.hvn` comme utilitaire de séquence fini historique ; ne pas lui ajouter un protocole concurrent.
- Ne pas présenter `lib/std/channel.hvn` comme un canal de messages FIFO tant que l'API ne retourne pas explicitement le message et le nouvel état du canal, avec un test d'ordre.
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
