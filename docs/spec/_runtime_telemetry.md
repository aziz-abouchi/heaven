# Runtime telemetry contract

**Status:** implemented for the current Engine/Store counters and browser HDE panel; host RSS/CPU sampling is not implemented. This is the current local baseline, not the complete native telemetry or distributed load-balancing design. See [`_distributed_resource_scheduling.md`](./_distributed_resource_scheduling.md) for the typed cross-node contract and staged implementation path.

## Metrics

The formatter reports two distinct domains:

- processes and process_mem: Engine process count and an estimate of the reserved capacities of each process record, mailbox, trace and link buffer. This is **not** host RSS, heap usage or OS process memory.
- store_*: live lengths and capacities for Store nodes, literals, pool IDs, symbols and interner map, plus used/reserved buffer bytes and interned-string payload bytes.

mem_kb is retained for compatibility and is derived from the same process-capacity estimate. Consumers should prefer process_mem and must label it estimated.

## Resource and transport guarantees

- Engine.formatRuntimeStats writes into a caller-provided slice and does not allocate or mutate the Store.
- The WASM host exposes one fixed 1024-byte telemetry buffer and a length; a refresh overwrites that buffer. Consumers must read the pointer and length together and must not retain the pointer across refreshes or memory growth.
- The REPL publishes metrics after WASM initialization and dispatch, and answers an explicit same-origin `request-runtime-stats` message so a panel opened later can obtain a fresh snapshot. The process panel treats messages as untrusted data and accepts only finite, non-negative counters.
- Telemetry is best-effort and must never fail or interrupt user evaluation. Missing fields remain unavailable; they are not fabricated as zero.
- The legacy @runtime_stats magic still returns a Heaven string for explicit callers. It uses a bounded 1024-byte stack buffer before interning the returned value.

## Limits

This telemetry is not a profiler, allocator census, host process monitor, CPU sampler or energy meter. It does not expose arbitrary memory addresses, source text or user payloads. More detailed profiling remains a separate capability with explicit overhead and sampling semantics.

## Budget accounting integration (initial code tranche)

The scheduler budget read model is evidence-aware and scope-checked:

- A configured limit is policy; it is not itself a measurement.
- An observation carries the canonical `Metric(T)` precision state (`measured`, `estimated`, or `unavailable`) and an explicit accounting scope.
- Evaluation reports `not_configured`, `unavailable`, `scope_mismatch`, `within_budget`, `exhausted`, `estimated_within_budget`, or `estimated_exhausted`. Remaining allowance and overrun are absent when no valid in-scope observation exists.
- Task CPU evaluation consumes only CPU samples already charged to that task by the scheduler. Before the first valid charge, the value is unavailable rather than a fabricated measured zero.
- Process-scoped `Profiler.ResourceMetrics.cpu_time_ns` is not accepted as task CPU. A caller must supply a genuinely task-attributed observation before it can affect a task budget.

This tranche is accounting and inspection only. It does not collect per-task CPU by itself, enforce quotas, preempt execution, capture continuations, or migrate work. The scheduler's existing charge operation remains a caller-supplied accounting boundary; the source and attribution validity of each sample must be established upstream.
Estimated observations produce distinct estimated budget states; they must not be treated as hard-limit enforcement evidence. Only a valid observation with the required scope and sufficient precision may support a hard enforcement decision.

## Profiler ABI projection

The profiler now provides a process-only adapter into the existing `abi.Profile` fields via `toProfileSnapshot`. It preserves a `process` scope wrapper and deliberately omits package energy, current RSS, temperature and network values from the Profile projection when their scope or meaning does not match the ABI field. The wrapper is not yet a serialized ProfileTree node; see #517 for the versioned per-metric scope/provenance envelope.

Budget observations now also carry a resource dimension (`cpu_time_ns`, `memory_bytes`, or `energy_pj`). Evaluation rejects a dimension mismatch even when the raw integer values happen to be equal. CPU, memory and energy helpers share the same evaluator; the memory/energy helpers are accounting interfaces only and do not imply that task-attributed providers currently exist. Hardware-domain joules must not be relabelled as task picojoules. Hardware instruction/cycle counters also remain outside the process Profile projection until their attribution scope is explicit.
