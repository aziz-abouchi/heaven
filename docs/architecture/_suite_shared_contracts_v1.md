# Heaven suite: shared contracts V1

**Status:** architecture contract proposal. This document does not claim that every contract is implemented or consumed by every component.

## 1. Components and dependency direction

- **Heaven** owns language semantics, Core/MIR, types, effects, capabilities, proofs, compilation and package metadata.
- **River** owns execution, actors, continuations, supervision, transport and distributed lifecycle.
- **Hab** owns application/web composition, request handling, routing and service integration.
- **Studio** owns editing, project navigation, diagnostics presentation, debugging and developer workflows.

Dependency direction is one-way at the contract level:

`Heaven Core contracts → River execution contracts → Hab application contracts`

Studio consumes the public contracts and diagnostics of the other components. Core contracts must not import River, Hab or Studio. River must not depend on Hab or Studio. Hab must not depend on Studio. Integration adapters belong at boundaries, not in the semantic core.

## 2. Shared contract envelope

Every cross-component operation should be describable using a stable envelope:

- `contract_version`: explicit version and compatibility policy;
- `operation_id`: stable operation identity;
- `provenance`: source module, source span, transformation and build identity where available;
- `capabilities`: explicit authority required and granted;
- `effects`: declared effects and actual effects observed;
- `budget`: time, CPU, memory, allocation, bytes, energy and network limits where measurable;
- `result`: typed success or structured failure;
- `diagnostics`: stable code, severity, context and remediation hint;
- `trace_context`: correlation identity without embedding secrets.

Missing authority must deny the operation. Missing budget means use a documented safe default or reject operations that require an explicit budget. Missing provenance must be represented as unknown, never fabricated.

## 3. Shared semantic contracts

### Types and representations
Logical type identity, dependent expressions, QTT quantity, machine representation and target layout remain distinct. A backend or application adapter must not erase logical information merely because the current target uses an i64 representation.

### Effects
Effects are declared at the language boundary and checked against the capabilities of the execution context. Runtime enforcement is required where static enforcement cannot establish the boundary.

### Capabilities
Capabilities are unforgeable authority tokens or references. Names and strings are not capabilities. Components receive the minimum capability set required for an operation. Revocation and delegation semantics must be explicit.

### Budgets
Budgets are propagated with explicit accounting semantics. A child task cannot silently reset or enlarge its parent's limits. Distinguish hard limits, soft targets and unavailable measurements.

### Diagnostics and provenance
Diagnostic codes are stable API, not presentation strings. Studio may render them differently, but must preserve code, severity, source location, provenance and machine-readable details.

## 4. Runtime and distributed execution

River should expose typed actor messages, continuation identity, supervision state and cancellation as explicit contracts. Message delivery guarantees, ordering, replay behavior and failure semantics must be declared per transport. A distributed operation must not imply exactly-once execution unless it has a concrete protocol and evidence.

Hab should use River's execution and capability contracts rather than inventing a second actor, task or authority model. Request context should carry bounded budgets, cancellation, trace context and provenance.

## 5. Build and package metadata

A suite package manifest should identify:
- package and contract versions;
- source and generated artifact hashes;
- target triple and backend profile;
- compiler and toolchain identities;
- declared capabilities and effects;
- dependency graph and licenses;
- reproducible build inputs where supported;
- proof and validation artifacts with explicit status.

A hash establishes identity/integrity of bytes, not semantic correctness. A test establishes only the tested property. A proof claim must name its theorem, assumptions, checker and trust base.

## 6. Performance and frugality

Performance gates must compare equivalent semantics and target settings. Record:
- wall and CPU time, with warmup and repeated samples;
- peak RSS and static/data/BSS sizes separately;
- allocation count/bytes and copy count/bytes where instrumented;
- output size and dependency footprint;
- energy only when measured with a documented method.

Use randomized or interleaved benchmark order, preserve raw samples, report median and dispersion, and avoid mixing CI runners. A change that adds indirection or metadata should justify its cost. Prefer compact immutable descriptors and borrowed views over redundant copies where lifetime safety can be established.

## 7. Security baseline

- Fail closed on unknown variants, missing capabilities and malformed boundary data.
- Validate lengths, integer conversions and arithmetic before allocation or indexing.
- Bound recursion, graph traversal, message size, queue depth and total work.
- Treat external inputs and plugin/transport payloads as untrusted.
- Keep secrets out of diagnostics and traces.
- Make cancellation, timeout and cleanup behavior explicit.
- Separate a proposed, tested, differentially validated and formally proved property.

## 8. Migration strategy

1. Publish versioned contract types in Heaven.
2. Add adapters in River, Hab and Studio without duplicating semantics.
3. Add compatibility and negative tests at every boundary.
4. Instrument allocations, copies, latency and resource accounting.
5. Move implementations into Heaven incrementally, retaining Zig or host-language shims only where required for bootstrap or OS integration.
6. Remove a shim only after parity tests, failure-mode tests and a reproducible rollback path.

## 9. Acceptance criteria

A component integration is not complete until:
- it consumes the canonical contract rather than a local duplicate;
- invalid authority and malformed payload tests fail closed;
- diagnostics preserve provenance and stable codes;
- budget propagation and cancellation are tested;
- compatibility behavior is documented;
- performance and memory costs are measured against a baseline.

This document is an architecture proposal. It does not assert that the current codebase already satisfies these criteria.
