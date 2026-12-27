# Heaven Reactive Core: Cells, Propagators and Incremental Computation

**Status: architectural proposal with a first Hab runtime prototype.** This document does not claim that Heaven's parser, type checker, evaluator or compiler already implement these semantics.

## 1. Decision

Heaven should not make FRP the foundational reactive model. Its foundation should be a typed, incremental propagation substrate built from cells, computations and propagators. FRP, fine-grained UI reactivity, constraint networks and incremental compiler services are abstractions over this substrate.

The substrate is language-level and independent of Hab, River, JavaScript and the DOM. Hab is its Web specialization. River supplies scheduling, cancellation, supervision and distributed execution where required.

## 2. Design influences

- Solid-style dynamic dependency tracking and fine-grained invalidation.
- Svelte-style compile-time dependency extraction and specialized update code.
- Reflex-style explicit event/time semantics and deterministic composition.
- Radul/Sussman's propagator model for information propagation and constraint networks.
- Heaven's requirements: infix-first syntax, pure-by-default computation, explicit effects, QTT ownership, bounded resources and proof-aware compilation.

These are design inputs, not claims of feature parity.

## 3. Semantic entities

### Cell

Cell<A> is a typed identity-bearing location with a current value, monotonically increasing version, ownership policy and explicit mutation authority. Reads participate in dependency tracking only inside a tracked computation. Writes occur through a transaction or an explicit effect boundary.

### Derived

Derived<A> is a pure computation over cells and other derived values. Its dependencies may be static (compiler extracted) or dynamic (runtime tracked). It is invalidated by upstream changes and recomputed lazily or by a selected scheduling policy. Equality is configurable only when the equality relation is sound for the type.

### Event

Event<A, Clock> is a sequence of typed occurrences associated with an explicit logical clock and transaction order. An event is not a mutable cell and does not imply a continuously changing value.

### Propagator

A Propagator is a typed computation that consumes information from declared ports and contributes information to one or more ports. A simple map propagator is directional. A constraint propagator may be multidirectional and refine abstract domains. These are separate contracts.

### Effect

Effects are not ordinary derived computations. DOM writes, network requests, timers, storage and host interactions must be explicit, cancellable and scoped.

## 4. Transaction and glitch semantics

A transaction stages writes and publishes the complete write set atomically. No observer may see a partial write set. The propagation engine then invalidates dependent computations, schedules propagators in deterministic order and runs effects only after the committed snapshot is coherent.

Nested transactions join their outer transaction unless an explicitly specified savepoint/rollback construct is used. A failed transaction publishes no staged writes. Reads inside a transaction observe its staged writes.

The implementation must define whether propagators run before derived effects, how writes produced by propagators enter the next propagation round, and how non-convergence is reported. No polling loop is permitted.

## 5. Dependency and invalidation model

Each dependency edge has an owner and lifetime. Dynamic computations replace their dependency set on successful reevaluation. Disposing a scope removes its outgoing subscriptions and queued work. Static dependencies may be specialized by the compiler to avoid runtime tracking overhead.

A computation is not required to rerun merely because an input changed: equality-aware derived nodes may suppress downstream invalidation when their observable result is unchanged.

## 6. Information and constraint domains

The base cell stores a value of A. A separate KnowledgeCell<Domain> stores partial information in a domain with an explicit information ordering and merge operation. The merge must be monotone within a propagation epoch and must report contradiction rather than silently choose a value.

A multidirectional propagator must declare:
- input and output domains;
- soundness contract for every refinement;
- monotonicity or a termination/convergence argument;
- provenance for each contributed refinement;
- a retraction strategy when an assumption or source is withdrawn.

Removing a source contribution must not erase independent contributions. This requires contribution identity and dependency/provenance tracking, not a naïve reset-to-unknown operation.

## 7. Cycles, convergence and backpressure

Acyclic dependency graphs are the fast path. Cycles are allowed only under a declared policy: monotone finite-height domains, a proven fixed-point algorithm, or a bounded iterative policy with an explicit failure result. Oscillation and budget exhaustion are observable errors.

Async propagators must declare cancellation, resource budget and backpressure behavior. They must not block a browser main thread or River scheduler worker indefinitely.

## 8. QTT and ownership

Cell identity, mutation authority, subscriptions, propagators and scopes have distinct ownership. QTT multiplicity 1 controls exclusive mutation or transfer; omega permits only the sharing guaranteed by the cell's type and synchronization discipline. A mutable cell is not automatically omega-shareable.

Subscriptions are scoped resources. Dropping a scope cancels queued callbacks and releases edges. Distributed cells require explicit replication/consistency semantics and cannot inherit local atomicity by assumption.

## 9. Compiler integration

The compiler may lower static dependency graphs into specialized update code. Dynamic dependencies retain a runtime tracking path. Optimization must preserve transaction boundaries and visible snapshots, dependency replacement semantics, effect ordering, cancellation and resource ownership, provenance and proof obligations for constraint refinements.

The initial Zig implementation is bootstrap-only. The semantic model and eventual core library must be expressible in Heaven.

## 10. Layering

- Heaven.Cells: typed state and versioning.
- Heaven.Derived: pure incremental computations.
- Heaven.Propagators: directional maps and multidirectional constraints.
- Heaven.Transactions: atomic write sets and deterministic publication.
- Heaven.Events: typed occurrences and logical clocks.
- Heaven.Reactive: high-level composition.
- Heaven.Effects: explicit external interactions.

FRP is a library over Event, Behavior (a time-indexed value), transactions and clocks. It is not the primitive semantics of all reactivity.

## 11. Verification gates

The minimum test matrix includes atomic multi-cell commits, rollback on failure, dynamic dependency switching, equality suppression, deterministic order, no glitches, scope disposal, event order, propagator convergence, contradiction, retraction/provenance, cancellation, backpressure, cycle rejection and differential behavior across interpreter/MIR/backends.

## 12. Delivery stages

- R0: cell identity, versioning and transaction write sets.
- R1: dynamic and static dependency tracking; lazy derived values.
- R2: deterministic propagator scheduling and bounded convergence.
- R3: knowledge domains, contribution provenance and retraction.
- R4: QTT ownership and structured cancellation.
- R5: event clocks and FRP library.
- R6: static graph extraction and compiler specialization.
- R7: River distribution and Hab DOM specialization.

A stage is complete only when its semantics, implementation, negative tests and resource behavior are demonstrated. Documentation or a passing unit test alone does not establish formal soundness.
