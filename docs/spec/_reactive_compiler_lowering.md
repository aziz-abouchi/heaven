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


## Current MIR boundary inspected

The current MIR instruction union in src/core/mir/types.zig is register/CFG-oriented: constants, arithmetic, comparisons, load/store, allocation, calls, phi and terminators. It has no reactive graph, transaction, effect-scope or propagator instruction family. This is a useful separation point, not a reason to add opcodes immediately.

A future implementation must update the full instruction lifecycle, not only the union:
- lowering and validation in src/core/mir/compile.zig and src/core/mir/validate.zig;
- interpreter semantics in src/core/mir/interp.zig;
- instruction shifting/copying and any serialization/dump logic;
- QBE and WAT lowering;
- all exhaustive switches, differential tests and proof/certificate checks.

The first compiler milestone should be a non-executable graph analysis over typed source metadata, producing dependency/read-write summaries and diagnostics. Only after the semantics and optimizer invariants stabilize should a new executable MIR opcode family be considered. This avoids prematurely making reactive graph management a backend-specific runtime primitive.
