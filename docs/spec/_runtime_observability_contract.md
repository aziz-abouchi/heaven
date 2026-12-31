# Runtime observability contract

Status: partially implemented (opt-in process allocator counters; remaining domains are planned)
Date: 2026-12-30
Related: #899, #901, #896, #885, #882

## 1. Purpose

Define a bounded, opt-in and reproducible observability contract for Heaven's compiler, runtime, memory system and distributed execution. The contract is intended to make optimization decisions attributable without making instrumented measurements look like ordinary performance measurements.

This document specifies metrics and evidence requirements. The process allocator wrapper described below is implemented behind an opt-in environment flag; compiler phase attribution, per-domain counters, copy accounting and the other domains remain planned.

## 2. Evidence vocabulary

Every metric sample MUST carry one of:

- `observed`: directly read from a counter, clock, OS API or recorded event;
- `derived`: deterministically calculated from observed samples, with formula recorded;
- `estimated`: model-based or sampled estimate, with method and uncertainty recorded;
- `unavailable`: not supported or not collected, with a reason.

Missing values MUST be null plus a reason. Zero means an observed zero and MUST NOT stand for unavailable.

Every report MUST identify whether the value is measured with instrumentation enabled.

## 3. Instrumentation modes

- `off`: no optional counters, sampling or event capture.
- `counters`: bounded aggregate counters and high-water marks.
- `profile`: counters plus sampled stacks or explicitly bounded event traces.

The selected mode, configuration, sampling period, event cap and budget MUST be recorded. Detailed event traces MUST be bounded by memory, time and event count. No unbounded logging is permitted in the default runtime.

## 4. Metric domains

### 4.1 Compiler

Record wall and CPU time separately for source loading, lexing/parsing, elaboration, name resolution, type checking, Core construction, MIR lowering, each MIR pass, QBE emission, WASM emission, linking and artifact validation.

Where supported, record per-phase allocation counts, requested/committed bytes, peak live bytes and failures. Phase totals MUST reconcile with the overall compiler process within documented measurement boundaries.

### 4.2 Allocators and regions

Per allocator domain, record allocation calls, requested bytes, reserved/committed bytes, peak live bytes, failures, region creation, transfer, rewind and destruction.

**Implemented subset:** the native CLI can wrap its selected process allocator when `HEAVEN_ALLOC_STATS=1`. It reports successful allocation calls, cumulative requested bytes for successful `alloc` calls, current/peak requested live bytes, and failed `alloc` calls. Successful in-place `resize` and `remap` operations adjust live bytes but do not add to the allocation-call or cumulative-allocation totals. `free` reduces live bytes. Counters are atomic and saturating. This is requested-byte accounting at the wrapper boundary, not allocator-reserved/committed bytes, OS RSS, compiler-phase attribution, or a count of all subprocess allocations. The wrapper is absent from the normal path unless explicitly enabled.

Copy bytes remain unavailable: allocator traffic cannot identify semantic copies. Resize/remap failures are not included in the allocation-failure counter.

Allocator domains MUST be named and versioned. Do not combine compiler arena, runtime heap, actor mailbox storage and backend/tool subprocess allocations into one unexplained number.

Copy/move counters are optional. A counter may be published only when it measures a defined semantic boundary and does not infer copies from allocation counts.

### 4.3 Scheduler and continuations

Record runnable/running/blocked/suspended counts, enqueue/dequeue totals, queue high-water marks, dispatches, yields, preemptions, resumptions, continuation lifecycle counts, work-steal attempts/successes and worker idle/busy time.

Counters MUST specify whether they are global, per-worker or sampled. Aggregation must avoid a single global atomic hot spot on the scheduling fast path.

### 4.4 Actors and mailboxes

Record actor creation/termination, mailbox current depth and high-water mark, admitted/consumed/rejected/dropped messages, rejection reasons, backpressure count and duration, supervision restarts and failure classifications.

Message bytes may be recorded only where the byte count is known without forcing an otherwise absent copy. The ownership-transfer event is mailbox admission at its documented linearization point. QTT multiplicity MUST NOT be conflated with ownership transfer.

### 4.5 Distributed execution

Record transport, protocol and peer identity in privacy-safe, bounded form; message count/bytes, queueing and transport latency, retries, timeouts, disconnects, flow-control stalls and resource-budget rejections.

Do not collect payload contents by default. Remote telemetry export requires explicit authorization and must obey network, memory, time and retention budgets.

### 4.6 Host and physical context

Where available, record CPU model/features, affinity, frequency, temperature, throttling, kernel, libc, memory limit and package energy. Package RAPL is package-level energy, not process-attributed energy. The scope must be stated.

## 5. Provenance

Each artifact MUST identify:

- Heaven source commit and dirty-tree state;
- compiler binary hash and build identity;
- Zig bootstrap version while Zig remains in the bootstrap path;
- QBE version and binary hash;
- Wasmtime/runtime version where applicable;
- target triple, build flags and relevant environment;
- generated QBE/WASM artifact hashes and final executable/module hashes;
- exact commands, exit codes and tool availability.

A failed or malformed version probe MUST be unavailable, never a plausible version string. This complements #896.

## 6. Measurement protocol

For every claimed optimization:

1. Define the hypothesis and the metric expected to change.
2. Keep the workload, input, compiler flags and host conditions fixed.
3. Use a separate uninstrumented timing campaign.
4. Use profiling/counters only to attribute causes.
5. Counterbalance implementation order and record raw samples.
6. Include warm-up policy, sample count, median, MAD and confidence interval.
7. Report p95/p99 only when sample count and methodology justify them.
8. Separate compile, link, startup and steady-state execution.
9. Record instrumentation overhead by comparing `off`, `counters` and `profile`.
10. Publish null for unsupported metrics and document the reason.

No performance, energy or memory-efficiency claim may be based solely on instrumented runs.

## 7. Correctness and overhead requirements

Instrumentation MUST NOT change program values, message ordering, actor failure semantics, continuation ownership, QTT checking, scheduling policy or resource-budget enforcement.

Tests MUST cover concurrent increments, snapshot consistency, overflow, worker shutdown, actor termination, mailbox saturation, region rewind/destruction and unavailable host counters.

The disabled path must be benchmarked against the pre-instrumentation baseline. If the overhead is not negligible, the implementation must document the affected path and justify the trade-off before enabling it by default.

## 8. Snapshot schema

A snapshot is versioned and contains:

- schema version, timestamp and monotonic clock domain;
- instrumentation mode and configuration;
- runtime/compiler identity and provenance;
- metric domain and metric name;
- value, unit, evidence class and availability reason;
- aggregation scope and reset epoch;
- sample count and uncertainty where relevant.

Cumulative counters are monotonic within a reset epoch; live values are gauges and peak values are high-water marks. A multi-field snapshot may be only individually atomic unless the implementation provides a stronger consistency protocol. Overflow behavior must be explicit. Consumers must tolerate unknown future fields.

## 9. Implementation sequence

1. Land schema and vocabulary tests.
2. Add compiler phase timings and extend the initial process allocator counters into separately named compiler/runtime/backend domains; capture the opt-in process summary in benchmark reports.
3. Add region lifecycle counters.
4. Add per-worker scheduler counters.
5. Add actor/mailbox and backpressure counters.
6. Add sampled profiling and optional distributed telemetry.
7. Measure overhead at each stage; do not activate by default until the disabled/counters/profile comparison is published.

## 10. Non-goals

This contract does not itself implement a profiler, prove runtime correctness, guarantee low overhead, or claim a performance improvement. It does not mandate a third-party telemetry dependency or expose user payloads.

## 11. Acceptance checklist

- [ ] Schema is versioned and validated.
- [ ] Unavailable differs from zero.
- [ ] Compiler and backend provenance is complete.
- [ ] Initial process allocator counters reconcile with unit tests; per-domain and region counters remain pending.
- [ ] Scheduler and mailbox counters reconcile under stress.
- [ ] Ownership transfer and QTT multiplicity remain distinct.
- [ ] Traces are bounded and privacy-safe.
- [ ] Instrumentation overhead is measured for every mode.
- [ ] Normal benchmark results come from `off` mode.
- [ ] No unsupported metric or guarantee is presented as observed.
