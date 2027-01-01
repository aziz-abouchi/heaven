# Suite contracts: Heaven, River, Hab and Studio

## Purpose and status

This document defines cross-component contracts. It is normative architecture guidance, not a claim that every capability is implemented.

## Responsibility boundaries

- **Heaven** owns language semantics, types, effects, compilation and proof checking.
- **River** owns processes, continuations, scheduling, supervision and runtime I/O.
- **Hab** owns application composition and typed application-facing APIs.
- **Studio** owns editing, navigation, diagnostics and developer workflows.
- **Tooling** owns build, tests, fuzzing, benchmarks, packaging and deployment. Heaven-specific tools must ultimately be implemented in Heaven.

These boundaries do not permit duplicated policy. Components share versioned contracts for identity, ownership, authority, cancellation, errors, budgets, provenance and compatibility.

## Shared contracts

### Identity and provenance

Every operation requiring correlation carries a stable identity. Identity is not authority. Compiler artifacts record source revision, target, compiler identity, flags and transformation provenance. Runtime events preserve correlation across scheduling, suspension and resumption. Studio diagnostics bind to an exact document version. Missing or stale identity is rejected when correlation is required.

### Ownership and lifetime

Borrowed buffers have documented validity; transferred values have one owner; shared mutable state requires synchronization or an explicit capability. Cancellation and failure release owned resources exactly once. APIs promising caller-owned storage must not allocate implicitly. QTT multiplicity is not by itself a complete alias-safety or lifetime proof: static use constraints and runtime ownership remain separately specified.

### Capabilities

Authority is explicit and attenuated. Validate capabilities at each resource operation, not only at resource creation. Hab exposes least-authority APIs. Studio and background tooling must not silently elevate permissions. Denials fail closed and diagnostics must not leak secrets.

### Cancellation and budgets

Long-running work accepts cancellation/deadline context where meaningful. Propagate it through compiler jobs, River tasks, Hab requests and Studio workflows. Budgets distinguish wall time, CPU/reductions, memory/allocations, network operations/bytes and energy when trustworthy counters exist. Exhaustion is a distinct outcome. Cleanup is deterministic; a component cannot silently widen a caller's budget.

### Typed errors and partial results

Public boundaries use discriminated outcomes, never ambiguous sentinels overlapping valid values. Distinguish interruption, permanent failure, cancellation, timeout, truncation and resource exhaustion. Partial output is never exposed as success. Preserve structured host error context and document retry/idempotency semantics.

### Determinism and reproducibility

Record exact revision, toolchain, flags, workload parameters and raw samples for builds and benchmarks. Use explicit seeds for deterministic tests and fuzz reproduction. Entropy-backed identifiers differ from deterministic test identifiers. Dirty or unknown worktree state is never labelled clean. Determinism is not a substitute for cryptographic unpredictability.

### Observability and measurement

Separate timed production-path runs from instrumented diagnostics. Record unavailable metrics as unavailable, never zero. Do not infer allocations or copies from elapsed time. Measure instrumentation overhead or exclude it from timed runs. Performance claims require paired workloads, repeated samples, dispersion and published limitations.

### Compatibility

Version cross-component contracts. Breaking changes identify affected APIs, migration path, wire/storage impact, interoperability tests and removal condition. Bootstrap implementations need a named Heaven replacement and measurable exit criterion; no permanent duplicate fallback.

## Acceptance matrix

| Contract | Heaven | River | Hab | Studio | Evidence |
|---|---|---|---|---|---|
| Identity | source/artifact | task/message | request/component | document version | stale/missing identity tests |
| Ownership | typed resources | task/I/O lifetime | component scope | editor buffers | negative lifetime and cleanup tests |
| Capabilities | effects/resources | operation-time checks | least authority | explicit grants | denial/escalation tests |
| Cancellation | bounded compile/proof | task cancellation | request propagation | cancellable workflows | timeout/cancel/cleanup tests |
| Errors | typed diagnostics | runtime outcomes | typed API failures | actionable diagnostics | failure injection/no partial success |
| Reproducibility | deterministic artifacts | scheduler tests | stable composition | reproducible workspace | exact-revision CI |
| Performance | compile/runtime cost | dispatch/wakeup/memory | allocations/request | latency/responsiveness | paired benchmark data |

## Change record required

Every change records: observed problem; evidence versus assumptions; alternatives and rationale; expected effects and risks; tests/differential checks and exact validated revision; measured resource results or explicit non-measurement; documentation and migration/removal condition.

Use evidence vocabulary precisely: **implemented**, **tested**, **validated by differential**, **trusted** and **proved** are not synonyms. A green test suite is not a formal proof.

## Non-goals

This contract does not require identical internal representations or a single runtime for all components. It does not claim that listed guarantees are currently implemented. It defines composition requirements so specialized components do not weaken system-wide security, performance or resource guarantees.
