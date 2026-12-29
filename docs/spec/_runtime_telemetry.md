# Runtime telemetry contract

**Status:** legacy Engine/Store counters and the browser HDE panel are implemented. A typed local `RuntimeTelemetrySnapshot` API is now exposed by Engine; host RSS, task-attributed CPU, hardware energy and temperature providers remain unavailable.

## Metrics

The formatter reports two distinct domains:

- processes and process_mem: Engine process count and an estimate of the reserved capacities of each process record, mailbox, trace and link buffer. This is **not** host RSS, heap usage or OS process memory.
- store_*: live lengths and capacities for Store nodes, literals, pool IDs, symbols and interner map, plus used/reserved buffer bytes and interned-string payload bytes.

mem_kb is retained for compatibility and is derived from the same process-capacity estimate. Consumers should prefer process_mem and must label it estimated.

## Typed local snapshot API

`Engine.runtimeTelemetrySnapshot()` returns schema version 1 with a saturating nondecreasing sequence and the same Engine/Store counter domains as the legacy formatter. Process reserved bytes remain an estimate. This snapshot is a runtime-counter view, not a second profiler schema. The existing `Profile`/`ProfileTree` and `Precision`/`Metric` ABI remains canonical for profiling artefacts; a scope-safe adapter between runtime snapshots, profiler samples and budgets is tracked separately in #508. Host RSS, task CPU, hardware energy and temperature are not fabricated by this snapshot. The snapshot is local and does not imply remote node telemetry or adaptive placement.

## Resource and transport guarantees

- Engine.formatRuntimeStats writes into a caller-provided slice and does not allocate or mutate the Store.
- The WASM host exposes one fixed 1024-byte telemetry buffer and a length; a refresh overwrites that buffer. Consumers must read the pointer and length together and must not retain the pointer across refreshes or memory growth.
- The REPL publishes metrics after WASM initialization and dispatch, and answers an explicit same-origin `request-runtime-stats` message so a panel opened later can obtain a fresh snapshot. The process panel treats messages as untrusted data and accepts only finite, non-negative counters.
- Telemetry is best-effort and must never fail or interrupt user evaluation. Missing fields remain unavailable; they are not fabricated as zero.
- The legacy @runtime_stats magic still returns a Heaven string for explicit callers. It uses a bounded 1024-byte stack buffer before interning the returned value.

## Limits

This telemetry is not a profiler, allocator census, host process monitor, CPU sampler or energy meter. It does not expose arbitrary memory addresses, source text or user payloads. More detailed profiling remains a separate capability with explicit overhead and sampling semantics.
