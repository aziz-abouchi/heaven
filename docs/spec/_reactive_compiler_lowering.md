# Reactive Graph IR and Compiler Lowering

**Status:** design proposal; no compiler lowering is claimed implemented.

## Goal

Compile statically visible reactive graphs into direct update code without forcing dynamic UI patterns through a Virtual DOM or universal runtime dependency tracker.

## Graph model

A graph contains typed nodes (Cell, Derived, Propagator, Effect) and edges (reads, writes, invalidates, owns, schedules). Each node has a stable local identity, effect class, ownership multiplicity and resource estimate. Edges carry source locations and type/provenance metadata.

## Static extraction

Dependencies can be extracted when a derived expression reads lexically known cells and calls pure functions with known summaries. Dynamic branches remain legal: specialize branch graphs and switch edge sets, or emit dynamic tracking fallback. Unknown calls, reflection and effectful reads are extraction barriers.

## Proposed MIR operations

- cell.read %cell -> %value, %version
- cell.write %cell, %value
- txn.begin %epoch
- txn.stage %cell, %value
- txn.commit %epoch
- react.invalidate %node
- react.enqueue %propagator
- react.eval %derived
- react.effect %effect
- scope.drop %scope

These are design notation, not existing Heaven MIR opcodes.

## Optimization constraints

CSE may merge pure derived expressions only when dependency versions and effect summaries agree. Reordering is forbidden across transaction publication or effect barriers. Dead-node elimination retains owned cleanup. Backend lowering preserves scheduler phases and cancellation. An optimizer certificate identifies the graph transformation and invariants preserved.

## Backend strategy

Native/QBE uses direct calls and compact graph tables; avoid heap allocation on statically known acyclic graphs. WASM/WASI uses linear-memory graph records and explicit host calls for timers/async work. JavaScript uses dynamic tracking for open graphs and generated direct subscriptions for static graphs. BEAM maps long-lived async propagators to processes only when isolation, mailbox semantics or distribution justify the cost.

No backend is forced to emulate another backend's scheduler when a native mechanism has equivalent semantics. BCE reports delivery mechanism and semantic fidelity separately.
