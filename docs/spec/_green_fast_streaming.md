# GREEN & FAST: multidimensional resources and streaming

## Measurement contract
Measure compilation and execution separately. Each sample records wall latency, user/system CPU, utilization, peak and steady RSS, virtual memory, allocations, allocated/copied bytes, fragmentation, total/peak threads, context switches, migrations, synchronization, queue wait, energy domains, joules per useful unit, thermal start/end/peak and throttling, network bytes/packets/RTT/retransmits/throughput, disk I/O, page faults, startup-to-ready, first useful output, first artifact, completion, backpressure and cancellation latency.
Every metric carries scope, source, sampling method, sample count, availability and limitations. Missing metrics are null, never zero. Prefer process-scoped counters. Label host-wide network and thermal sensors as noisy. Record instrumentation overhead and interval. Prefer cgroups, perf, RAPL and native OS APIs; sampled procfs counters are diagnostic and can miss short-lived peaks. Separate cold and warm cache runs. Report median, tail percentiles, dispersion and raw samples.

## Streaming compilation
Streaming is not progress logging. Every stage consumes and emits bounded chunks; it must not materialize the complete previous stage. Backpressure propagates upstream. Each stream has explicit framing, ownership, cancellation, error, ordering and resource-budget semantics.
- Incremental source reader with bounded buffers, UTF-8 boundary handling, source maps and resumable I/O.
- Lexer/parser emit completed tokens and syntax nodes incrementally, with deterministic diagnostics across chunk boundaries.
- Incremental dependency discovery and module loading use content hashes to reuse unchanged artifacts.
- Type/Core elaboration proceeds in dependency-ordered units. Diagnostics are structured events; invalid intermediate artifacts are never published as successful builds.
- MIR lowering and optimization operate on function/basic-block/module partitions with cross-partition summaries and invalidation.
- Backend emits functions/sections incrementally where target formats permit; linker consumes bounded streams and temporary storage.
- Independent modules compile concurrently within explicit CPU, memory, thread and energy budgets.
- Queued AST/Core/MIR/object bytes are bounded. Backpressure stops producers when downstream stages lag.
- Cancellation stops upstream work, releases temporary resources and leaves no partially published artifact. Final publication is atomic.
- Measure time to first diagnostic, typed unit, object, runnable artifact and total build time.

## Streaming loading and execution
- Loader validates sections, hashes, signatures and relocations incrementally before exposing executable pages.
- Demand paging and function-level lazy loading avoid reading/decompressing unused code.
- Content-addressed code cache is bounded, eviction-aware and safe across concurrent processes.
- Runtime supports bounded input/output streams, incremental deserialization, zero-copy slices where ownership permits and explicit backpressure.
- Actor mailboxes are bounded. Continuations and distributed streams use credits/demand signalling rather than unbounded queues.
- Network transport defines framing, flow control, batching, zero-copy ownership and cancellation/deadline propagation.
- Measure cold start, ready time, first result, throughput, tail latency, memory high-water mark, queue depth, blocked time, network bytes and joules per item.
- Streaming must preserve type safety, QTT ownership, proof validation, provenance and trust boundaries.

## Benchmark corpus
Maintain separate suites for cold compiler initialization; clean build; no-op and one-file incremental builds; large-file and many-module streaming compilation; first diagnostics/typed unit/object and bounded peak memory; cold/warm loading and lazy function loading; bounded producer/consumer execution with slow downstream; actors/mailboxes/continuations/preemption; loopback and remote network streams; allocation/copy/cache/NUMA; thermal steady-state; energy per build and useful runtime unit.
Compare Heaven with C, Rust and Zig only where semantics and workload are equivalent. Also compare Heaven modes: QBE versus optimized native backend, eager versus streaming, cold versus cached. Distinguish end-to-end allocator comparisons from component-level allocator tests.

## Optimization policy
A candidate is an improvement only if correctness is preserved and its resource vector improves under a declared objective. Use Pareto analysis and workload-specific budgets, not one weighted score. Report regressions and trade-offs. Record thermal throttling, host network noise, frequency scaling and background load. Re-run noisy trials, not every passing test.

## Stages
- A: enrich reports and label scopes.
- B: process-scoped OS counters and isolated benchmark runner.
- C: compiler phase and streaming latency instrumentation.
- D: incremental lexer/parser/module graph and bounded compiler pipeline.
- E: incremental/lazy loader and content-addressed artifact cache.
- F: runtime streaming, bounded actor mailboxes, network flow control and zero-copy ownership.
- G: self-host benchmark/profiling/optimization tools in Heaven.
