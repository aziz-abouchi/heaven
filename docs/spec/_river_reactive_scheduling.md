# River Reactive Scheduling Contract

**Status:** architecture proposal; no claim that the current River scheduler executes this graph protocol.

## Responsibility boundary

Heaven defines cell/derived/propagator semantics, effects and ownership. River schedules asynchronous work, cancellation, supervision, resource budgets and node-to-node transport. Hab owns browser DOM bindings and component scopes.

## Scheduler contract

A local reactive epoch has these phases: accept a validated write set; publish atomically; invalidate graph nodes; run pure synchronous propagators to quiescence within CPU/step budgets; enqueue asynchronous propagators with bounded queues and cancellation tokens; publish external effects against a coherent epoch; record traces and resource attribution.

A scheduler never suspends midway through partially published transaction state. Preemption occurs at declared safe points between propagation units, not inside atomic publication.

### Sélection des tâches dans l'ordonnanceur actuel

Les politiques FIFO et `energy_aware` (qui reste un repli FIFO, pas une optimisation énergétique mesurée) parcourent les slots dans l'ordre d'insertion et retournent dès la première tâche `ready`. Le coût de sélection est ainsi proportionnel au préfixe parcouru, sans scan inutile de la fin de la file. Les politiques priorité et EDF conservent un scan complet afin de choisir le meilleur rang tout en faisant tourner les égalités. Cette optimisation ne constitue pas une preuve de débit : les performances doivent être mesurées sur des charges représentatives.

## Cancellation and ownership

Each asynchronous propagator belongs to a scope and owns its queue slot, timer, continuation and subscriptions. Scope cancellation marks work cancelled, removes pending queue entries and releases resources exactly once. QTT multiplicity 1 is the target for exclusive continuation/resource transfer; shared omega work requires immutable inputs or explicit synchronization.

## Backpressure

Every async edge declares a policy: bounded queue with reject, latest-value coalescing, lossless backpressure, or domain-specific merge. These policies are not interchangeable. Lossy coalescing is forbidden for lossless events and proof/knowledge contributions.

## Distribution

A distributed cell is not a local cell with a network address. Replication requires an explicit consistency model, version/vector-clock policy, partition behavior, conflict semantics and provenance. Local transaction atomicity is not a distributed transaction guarantee.

## Observability

Trace transaction/epoch IDs, propagator identity, enqueue/start/finish/cancel, queue depth, CPU time, memory, allocation count and budget exhaustion. Missing platform measurements are unavailable, never zero.
