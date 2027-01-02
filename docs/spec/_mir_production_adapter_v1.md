# Production MIR adapter and selective QBE runtime plan

**Date:** 2027-01-02  
**Status:** implementation contract and audit; no production adapter or runtime pruning is claimed.

## 1. Why this tranche exists

The Heaven-native MIR model and QBE runtime-needs scanner are useful prototypes, but they do not yet consume the production `MirFunction`. Connecting them by copying a reduced view without an explicit loss policy would make the analysis unsound: a missed instruction or metadata field could cause a required helper or host capability to be omitted.

This document defines the next migration boundary from Zig to Heaven. It is intentionally an audit and acceptance contract, not a claim that the adapter is implemented.

## 2. Production data inventory

The current Zig MIR defines `Reg = u32`, `BlockId = u32`, and the following instruction families in `src/core/mir/types.zig`:

- Constants: `const_int`, `const_str`.
- Integer operations: `add`, `sub`, `mul`, `div`, `rem`, `band`, `bor`, `shl`, `shr`.
- Comparisons: `cmp_lt`, `cmp_eq`.
- Control-flow instructions: `jump`, `branch`, `ret`, `phi`.
- Symbol storage: `load`, `store`.
- Heap/memory: `alloc`, `load_at`, `store_at`.
- Calls: `call_user`, `extern_call`, `fn_ref`, `call_indirect`.

A production `BasicBlock` stores a list of instructions and a separate terminator union (`jump`, `branch`, `ret`, `fallthrough`). The adapter must preserve this distinction; it must not silently convert a terminator into an ordinary instruction.

The production `MirFunction` also carries information absent from a minimal instruction-only model:

- `next_value`, `next_block` and block order;
- `fn_defs`, each with `fn_mir`, parameter names/registers and signature binding;
- `str_pool` and `argv_sym`;
- `typed_values`, including optional logical type and QTT quantity metadata;
- closure/capture information (`clos`, `clos_vals`, `reg_kinds`, capture context and pending lifted functions);
- root/lift relationships and allocator/store/engine references.

Some of these fields are not needed by runtime helper discovery, but their omission must be explicit and justified. The adapter must retain an opaque, versioned provenance link to the source function and source instruction for diagnostics and differential checks.

## 3. Adapter design

### 3.1 Two stages, no hidden loss

Use two distinct operations:

1. **Structural projection** creates a Heaven-side immutable MIR view. It preserves block identity/order, instruction variant, operands, call name/arity, string-pool identity, function identity, terminators and relevant metadata.
2. **Runtime-needs analysis** consumes that view and returns a requirement set plus a completeness status and diagnostics.

The projection result must include a loss report. Initially, any field not represented in the Heaven model is listed as `intentionally_omitted` with a reason, or causes rejection if it can affect semantics, helper selection, host imports, type/QTT validation or provenance.

### 3.2 Exhaustiveness

The adapter must have an explicit case for every production instruction and terminator variant. There is no wildcard-success case. Unknown future variants return `UnsupportedMirVariant` and block selective emission.

For each function, the adapter must visit the root and every lifted function definition reachable or present in the production function map. The initial safe policy is to include all definitions, matching the current scanner's conservative scope. Dead-function elimination is a separate reachability proof and must not be smuggled into runtime scanning.

### 3.3 Bounded traversal

The adapter and scanner accept explicit limits for functions, blocks, instructions, call arguments, string bytes and total work units. Every counter uses checked arithmetic. On limit exhaustion, malformed input or integer overflow, the operation returns a non-success status.

A partial scan must never be treated as a complete requirement set. The caller either:
- emits the full conservative runtime and host-import set; or
- fails compilation with a deterministic diagnostic.

The default production integration should fail closed until the conservative fallback is proven to include every helper and import.

### 3.4 Typed and QTT metadata

The projection must not invent missing logical types or quantities. Preserve the distinction between absent, unresolved and known metadata. QTT quantities remain attached to stable register identities. The runtime-needs scanner may ignore metadata only after the adapter has validated and recorded that omission as irrelevant to helper selection.

Closure and indirect-call information must remain explicit. A function reference or indirect call requires the function-table path even when it does not require an allocator or string helper.

## 4. Selective QBE emission

The current QBE runtime writer emits a fixed collection of helper definitions, including byte access, memory fill, i64 access, string equality and raw allocation helpers; the non-libc profile adds byte-to-string, syscall and concatenation helpers. The native runtime also reserves a 16 MiB static data region for its bump allocator. This is a source-level footprint observation, not a claim that 16 MiB is resident RSS.

The first selective-emission implementation should be deliberately small:

1. Keep the existing full-runtime output as the reference mode.
2. Derive a deterministic requirement bitset from the complete production MIR.
3. Emit the transitive dependency closure of required helpers only.
4. Preserve host imports and libc/freestanding profile semantics.
5. Compare program output and exit behavior against the full-runtime mode for the same corpus.
6. Only then enable selective emission by default.

Do not remove the static arena in the same patch. Runtime helper pruning and allocator redesign are separate experiments. An arena-size change can alter allocation success, memory layout and failure behavior, so it needs its own semantic and resource tests.

## 5. Differential validation gates

For each fixture, record:
- production MIR structural digest and adapter result;
- full-runtime and selective-runtime QBE text;
- QBE assembler/linker result and exact program output;
- exit status and stderr;
- helper definitions and host imports emitted;
- rejection behavior for unsupported or malformed MIR.

Required test families:
- every instruction and terminator variant;
- each helper-triggering external name and arity;
- inline `__peek_int64/2` and `__poke_int64/3`, plus wrong arities;
- unknown externals and host-backed functions;
- root plus multiple lifted functions;
- closures, function references and indirect calls;
- strings and globals;
- malformed register/block references;
- every traversal budget at boundary and one unit beyond;
- arithmetic overflow in all size/count calculations.

The Zig production path is the temporary oracle, not the long-term authority. Differential equality is evidence for the tested corpus, not a proof of semantic equivalence for all MIR programs.

## 6. Performance and frugality measurements

A change is not a performance improvement until measured against a same-host baseline. Capture at least:

| Metric | Required interpretation |
|---|---|
| QBE text bytes | emitted helper and program text |
| object/executable bytes | final artifact size |
| ELF BSS and data | static virtual sections, separately |
| peak RSS | process residency, not allocator usage |
| compile wall time | adapter, analysis, QBE and link phases separately where possible |
| runtime wall time | paired workload samples |
| allocations/copies | only when instrumented and attributable |
| energy | report unavailable if counters are inaccessible |

Use randomized, interleaved baseline/candidate order on the same runner, fixed toolchain versions, warmups, enough fresh-process samples and confidence intervals. Do not compare medians from different runner models as if they were a causal A/B result.

The existing native campaigns show Heaven behind Zig on arithmetic and recursion, with workload-specific near parity on one memory fixture. The immediate goal is to identify costs, not to advertise a general speedup.

## 7. Zig-to-Heaven migration order

1. Heaven-native pure MIR model and validators.
2. Production MIR projection with explicit loss report and bounded traversal.
3. Runtime-needs analysis over production projection.
4. Differentially validated selective QBE emission.
5. Heaven-native deterministic diagnostics and inspection tools.
6. Heaven-native emitter implementation behind the same conformance corpus.
7. Switch production path only after CI and reproducible performance/resource gates.
8. Remove the corresponding Zig implementation only after replacement coverage and rollback window are satisfied.

Zig remains a bootstrap and host integration mechanism during this sequence. No permanent duplicate implementation should be introduced without a documented compatibility or oracle role.

## 8. Acceptance status

| Item | Status |
|---|---|
| Production instruction inventory | Observed in Zig source |
| Production metadata inventory | Partial source audit; validate against current source before coding |
| Heaven-side MIR prototype | Exists in separate PR; not a production adapter |
| Exhaustive production adapter | Not implemented |
| Bounded adapter/scanner | Not implemented |
| Selective QBE runtime emission | Not implemented |
| Differential parity for selective emission | Not established |
| Performance gain from pruning | Not measured |
| Zig replacement | Not completed |

The next code change should implement the adapter in small compileable slices, beginning with scalar instructions, blocks and terminators, then calls/strings, then metadata and lifted functions. Each slice must add positive and negative tests before proceeding.
