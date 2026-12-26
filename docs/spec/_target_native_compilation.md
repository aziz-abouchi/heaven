# Target-Native First Compilation

**Date:** 2026-12-26  
**Status:** architecture decision and implementation plan; JVM and BEAM backends are not implemented by this document.

## 1. Decision

Heaven is a universal transpiler. It must compile Heaven semantics to the target, not mechanically reproduce a runtime that the target already provides.

Before implementing a capability in Heaven or River for a target, the compiler must inspect the target language, runtime, ABI, standard libraries and platform services. If a target capability satisfies the required Heaven contract, prefer reuse through native ABI, library calls, runtime primitives or a thin adapter. Generate a Heaven implementation only when the target has no adequate capability or its semantics require an explicit adaptation.

This is a compiler policy, not a preference for any one host. It applies to JVM, BEAM, native/QBE, WebAssembly, Go, Rust, JavaScript, Python and future targets.

## 2. Four lowering strategies

Each capability use is assigned one strategy in the target capability plan:

| Strategy | Meaning | Required evidence |
|---|---|---|
| `Reuse` | Call or represent the target-native capability directly. | Contract equivalence and ABI compatibility. |
| `Adapt` | Wrap a target capability to expose Heaven's contract. | Adapter semantics, ownership and measurable overhead. |
| `Lower` | Translate the operation to simpler target primitives. | A semantics-preserving lowering rule and tests. |
| `Implement` | Generate or link a Heaven implementation. | Documented target gap and conformance tests. |

The choice is per capability and may differ within one program. A backend can reuse native scheduling while implementing a Heaven-specific ownership check, for example. It must not classify a whole runtime as either reusable or unusable.

## 3. Target Capability Analysis

A target profile records, at minimum:

- target language, runtime and ABI versions;
- value and object representation, calling convention and FFI constraints;
- threads, lightweight tasks, scheduling, suspension and cancellation;
- actors, mailboxes, ordering, selective receive, links, monitors and supervision;
- allocation, ownership, immutability, sharing, copying and reclamation;
- exceptions, effects, stack traces and failure propagation;
- timers, clocks, files, sockets, networking and distribution;
- serialization formats and compatibility guarantees;
- security boundaries, sandboxing and resource limits;
- profiling, tracing, metrics and debugger integration.

Each entry records: capability, source/version, availability, semantic properties, selected strategy, known gaps, adapter cost, and evidence status. Unknown is not equivalent to unsupported. Version-sensitive features must be guarded by an explicit target profile.

A capability record has a stable identifier and separates facts from decisions. A minimal illustrative profile is:

```yaml
target:
  id: beam
  runtime: "OTP version pinned by the build"
  abi: "BEAM external/runtime interfaces"
capabilities:
  actor.process:
    availability: native
    semantics: [isolated_heap, asynchronous_send, selective_receive]
    strategy: Reuse
    evidence: "versioned runtime documentation + conformance tests"
  actor.fifo_mailbox:
    availability: partial
    semantics: [selective_receive]
    strategy: Adapt
    gap: "selective receive is not strict FIFO dequeue"
  memory.linear_ownership:
    availability: unsupported
    strategy: Implement
    gap: "BEAM process heaps do not express QTT ownership"
```

This is a schema illustration, not a checked-in capability profile or a claim that the mappings above have passed conformance tests. A production profile must also carry source links or artifact identifiers, target-version constraints, test identifiers, and the confidence/status of each fact.

Capability analysis is compile-time metadata. It must not add discovery or dynamic dispatch to the ordinary runtime hot path.

## 4. Semantic compatibility gate

A target feature may be reused only when its guarantees satisfy the Heaven operation at the call site. Similar names are not evidence of equivalent semantics.

The compatibility check covers:

1. observable ordering and atomicity;
2. failure, cancellation and timeout behavior;
3. ownership, aliasing, mutation and lifetime;
4. scheduling and fairness guarantees;
5. message delivery and duplication/loss behavior;
6. isolation and security;
7. resource accounting and observability.

When a target is weaker, the backend must either adapt/lower it while preserving the contract, select a Heaven implementation, or reject the compilation with a precise diagnostic. It must never silently weaken Heaven semantics.

## 5. Target-specific MIRs

The generic Core/MIR remains the semantic interchange representation. It must not be polluted with JVM bytecode details or BEAM instruction details.

Introduce target-aware lowering layers:

- **MIR-JVM:** typed operations and layouts selected for the JVM, including descriptors, method/field access, exception edges, native interop and explicit representation conversions.
- **MIR-BEAM:** operations selected for BEAM, including process creation, send/receive, selective receive, links/monitors, supervision integration, ETF/distribution boundaries and NIF/port interop.
- **MIR-native:** native ABI, memory layout, calling convention, atomics, OS primitives and platform runtime boundaries.
- Existing QBE and WAT emitters remain concrete consumers of the native and WebAssembly paths; they are not replaced by JVM/BEAM abstractions.

Target MIR is derived from validated generic MIR plus a versioned target capability profile. It may make target-specific decisions, but every transformation must preserve the source-level contract or report an explicit unsupported construct. Keep source locations and provenance through lowering.

## 6. JVM strategy

The JVM offers a mature object model, bytecode verifier, garbage-collected heaps, exceptions, threads and runtime libraries. These are useful capabilities, but they do not automatically satisfy Heaven's ownership and zero-hidden-cost contracts.

Initial policy:

- Reuse JVM class loading, verification, standard libraries, JIT compilation and garbage collection only where the selected Heaven memory profile permits it.
- Reuse Java concurrency primitives or virtual-thread facilities only when their lifecycle, cancellation, scheduling and resource semantics match the Heaven task contract.
- Reuse executors/ForkJoin-style facilities for compatible parallel work; do not assume a Java thread is a River actor.
- Use direct method calls and primitive JVM values for specialized monomorphic code where possible; avoid boxing and reflection in hot paths.
- Use JNI or the Foreign Function & Memory API only at explicit ABI boundaries, with ownership and pinning/copying rules recorded.
- If a Heaven profile forbids tracing GC, the JVM heap cannot be presented as a zero-GC implementation. Either use a compatible off-heap/native representation with explicit lifetime management, or reject that profile for the JVM target.

JVM target acceptance must include bytecode verification, ABI round trips, exception/effect mapping, allocation/boxing inspection and benchmarks against equivalent Java baselines.

## 7. BEAM strategy

BEAM provides lightweight isolated processes, per-process heaps, message passing, reductions-based scheduling, selective receive, links, monitors, supervisors and distribution through OTP/Erlang facilities.

Initial policy:

- Prefer native BEAM processes and OTP behaviours for Heaven actor deployments when their lifecycle and failure contracts match.
- Preserve the distinction between FIFO mailbox semantics and BEAM selective receive. A FIFO River mailbox cannot be silently mapped to a selective receive operation if this changes observable ordering or message selection.
- Reuse links, monitors and supervision where restart, shutdown and failure propagation policies are compatible; otherwise use a thin adapter or explicit River supervision logic.
- Use Erlang External Term Format and distribution facilities at declared interop boundaries, with schema/version validation and security checks.
- Respect BEAM message-copying and immutable-term behavior. Large binaries may have runtime-specific sharing behavior; do not infer general zero-copy ownership transfer.
- NIFs and ports are explicit escape hatches. NIF execution constraints, scheduler blocking risk, memory ownership and crash isolation must be declared.

BEAM does not provide Heaven's arbitrary continuation migration or QTT ownership semantics by default. These require explicit representation and protocol work; arbitrary live BEAM process migration is not assumed.

BEAM target acceptance must include message-ordering and selective-receive tests, link/monitor/supervisor conformance, failure/cancellation tests, distribution compatibility, and allocation/copy profiling.

## 8. Cost model and Green & Fast

For each strategy, record at least:

- generated code size and compile time;
- allocations, copies, boxing/unboxing and reference-count operations;
- indirections, dynamic dispatch and FFI transitions;
- synchronization and scheduler transitions;
- memory retained and lifetime;
- latency and throughput under pinned workloads.

The zero-cost claim is local and falsifiable: an abstraction is zero-cost only when its generated target representation has no additional runtime work relative to the selected native equivalent, or when the unavoidable semantic cost is explicitly accounted for. An adapter is not zero-cost merely because its source syntax is elegant.

Benchmarks compare equivalent semantics and include the target-native baseline. Report compiler/runtime versions, warmup, workload, repetitions and dispersion. Never use historical estimates as measured results.

## 9. Required artifacts and tests

For each supported target, maintain:

1. a versioned capability profile;
2. a mapping table from Heaven operations to Reuse/Adapt/Lower/Implement;
3. semantic compatibility tests and negative tests;
4. ABI and serialization fixtures;
5. generated-code inspection for representations and hot paths;
6. benchmarks against native target baselines;
7. an explicit list of unsupported or weaker guarantees.

The compiler must emit a diagnostic when a required capability is absent or incompatible. A fallback to a different strategy is allowed only when it preserves the same contract and is recorded in compilation metadata.

## 10. Sequencing

1. Inventory current generic MIR and existing QBE/WAT contracts.
2. Define a capability-profile schema and a small set of semantic capability interfaces.
3. Prototype JVM and BEAM target profiles without claiming executable backends.
4. Implement one vertical slice per target: pure arithmetic/function calls for JVM; actor send/receive plus supervision boundary for BEAM.
5. Add differential tests against the generic MIR interpreter and target-native reference implementations.
6. Extend the target MIR only when a concrete lowering requires it.

**Current repository state:** generic MIR is still largely an i64-oriented pseudo-SSA with explicit memory and call instructions; QBE and WAT are implemented emitters with documented subsets. No JVM or BEAM backend is established by this specification. The existing MIR is therefore a source representation for future target lowering, not yet a universal typed IR.
