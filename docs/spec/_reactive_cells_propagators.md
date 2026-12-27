# Heaven Reactive Core: Cells, Propagators and Incremental Computation

**Status:** architecture proposal; Hab has a JavaScript bootstrap prototype. Heaven parser/type checker/evaluator/MIR do not yet implement these primitives.

## 1. Architectural decision

Heaven's reactive foundation is a typed incremental propagation substrate. FRP, fine-grained UI reactivity, constraint solving and incremental compiler services are layers built over it. FRP is not the primitive semantics of all reactivity.

This substrate is independent of Hab, River, JavaScript and the DOM. Hab specializes it for browser interfaces. River supplies scheduling, cancellation, supervision, resource budgets and distribution.

## 2. Existing Heaven propagator work

This design extends rather than replaces lib/heaven_propagator.hvn and tests/test_propagator.hvn. That library already provides value cells represented by pairs, merge operators over join-semilattices, directional function application, chained propagation and a watch/fold API. Its abstraction is a pure, explicit batch transformation. It does not provide identity-bearing mutable cells, dependency subscriptions, invalidation, transactions, automatic scheduling or lifetime management.

The separate src/core/react.zig ReactionEngine is a rule/fact reaction mechanism over the semantic matrix. It is not the reactive UI engine and should not be conflated with cells/propagators.

## 3. Semantic entities

- Cell<A, M>: typed identity-bearing state, version, mutation authority and ownership. M distinguishes immutable, uniquely mutable and safely shared cells.
- Derived<A>: pure incremental computation over cells and derived values, with static or dynamic dependencies.
- KnowledgeCell<D>: partial information in a domain with an information order, bottom/unknown, join and explicit contradiction.
- Directional Propagator: computes an output from declared inputs.
- Constraint Propagator: refines multiple ports in multiple directions over partial-information domains. It declares soundness, monotonicity, convergence, contribution identity, provenance and retraction.
- Event<A, Clock>: typed occurrences in a logical clock and transaction order.
- Behavior<A, Clock>: a value sampled at a logical time.
- Effect: explicit, cancellable, scoped interaction with DOM, network, timers, storage or host services.

## 4. Transactions and glitch freedom

A transaction stages a write set and publishes it atomically. No observer sees a partially published set. Propagation then invalidates dependent computations, schedules propagators deterministically, reaches a coherent snapshot, and only then runs externally visible effects.

Nested transactions join their outer transaction. A caught inner error does not roll back its staged writes or create an implicit savepoint; only failure of the outer transaction discards the complete write set. Savepoints require a separate explicit construct. A failed outer transaction publishes none of its staged writes. Errors during propagation are distinct from callback errors because committed state may already be visible.

The target scheduler phase order is: validate writes and equality relations; publish the complete write set; invalidate graph nodes; run pure propagators to quiescence within budgets; recompute derived values in topological/epoch order; publish host effects against the coherent snapshot.

The Hab prototype implements only an approximation of this protocol. A bounded callback loop is not a proof of glitch freedom for arbitrary cyclic graphs.

## 5. Information domains, provenance and retraction

For a knowledge domain (D, order, join, bottom), join is associative, commutative and idempotent. A contribution is identified by its producer and input-version set. When an assumption is withdrawn, only dependent contributions are retracted; independent evidence remains.

A domain exposes contradiction rather than silently resolving incompatible facts. Non-monotone rules require stratification, recomputation from provenance, or a separately justified algorithm.

## 6. Cycles, convergence and backpressure

Acyclic graphs are the fast path. Cycles are admitted only for monotone finite-height domains, a proven fixed-point algorithm, or an explicitly bounded iterative policy with an observable non-convergence result. No polling loop is allowed.

Async propagators declare cancellation, backpressure, queue bounds and resource budgets. They cannot monopolize a browser main thread or River worker.

## 7. QTT and ownership

Cell identity, mutation authority, subscriptions, propagators and scopes have distinct ownership. Multiplicity 1 governs exclusive mutation or transfer. omega permits only sharing guaranteed by the cell's type and synchronization discipline. A mutable cell is not automatically omega-shareable.

Dropping a scope releases graph edges and cancels queued work. Distributed cells require explicit consistency/replication semantics; local transaction atomicity does not imply distributed atomicity.

## 8. Compiler integration

The compiler may extract static dependencies and lower them to specialized update functions. Dynamic dependency discovery remains a runtime fallback. An intermediate graph representation preserves cell identity/version dependencies, read/write sets, transaction boundaries, purity/effect classification, invalidation edges, ownership and proof obligations.

Optimizations preserve observable snapshots, effect ordering, cancellation and proof-relevant refinement behavior.

## 9. Layering

Heaven.Cells owns typed state and versions; Heaven.Derived owns pure incremental values; Heaven.Knowledge owns partial-information domains; Heaven.Propagators owns directional maps and multidirectional constraints; Heaven.Transactions owns atomic publication; Heaven.Events/Behaviors own temporal abstractions; Heaven.Effects owns external interactions. Hab owns DOM bindings. River owns scheduling, cancellation, supervision, budgets and distribution.

## 10. Verification gates

Test atomic commits and rollback, nested transaction behavior, equality exceptions, dynamic dependency switching, equality suppression, deterministic order, no glitches, scope disposal, event order, propagator convergence, contradiction, provenance/retraction, cancellation, backpressure, cycle rejection and differential semantics across interpreter/MIR/backends.

## 11. Delivery stages

R0 cell/transaction semantics; R1 dependency tracking and scopes; R2 deterministic propagator scheduling; R3 KnowledgeCell domains and provenance/retraction; R4 QTT ownership and cancellation; R5 Event/Behavior clocks and FRP; R6 static dependency extraction; R7 River/Hab specialization.

A stage is complete only when semantics, implementation, negative tests and resource behavior are demonstrated. Documentation or unit tests alone do not establish formal soundness.
