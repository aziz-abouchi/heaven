# GREEN & FAST: resource observability and streaming contract

**Status:** proposed architecture contract. This document does not claim that the
metrics or streaming mechanisms described here are already implemented.

## 1. Objective

GREEN & FAST optimization must account for the complete cost of a workload:
compilation, artifact production, loading, warm-up, execution, communication,
and teardown. Wall-clock runtime alone is not an adequate objective.

A benchmark result is a resource vector, not a single score:

- wall-clock latency and throughput;
- process and host CPU time, cycles, instructions, IPC, context switches,
  migrations, and throttling;
- peak resident, private, proportional, and virtual memory where available;
- allocation count, allocated/freed bytes, copy volume, and allocator pressure;
- thread count, per-thread CPU time, runnable/blocked time, and contention;
- energy by explicitly named hardware domain, average/peak power, and counter
  wrap handling;
- thermal sensor readings, thermal headroom, frequency changes, and throttling;
- network bytes/packets, retransmissions, RTT, jitter, and socket queue pressure;
- storage bytes, operations, latency, page faults, and queue depth.

No aggregate score may hide a material regression in one dimension. Compare
configurations using Pareto dominance and explicit workload-specific budgets.

## 2. Measurement provenance and scope

Every metric must carry:

- `value`, `unit`, and `availability` (`measured`, `estimated`,
  `unsupported`, or `invalid`);
- `scope` (`process`, `process_tree`, `cgroup`, `device`, or `host`);
- `method`, `source`, sampling interval, and counter resolution;
- start/end timestamps and the phase to which it applies;
- confidence/limitations and whether the value is cumulative, sampled, or peak.

Unavailable data is null, never zero. Host-wide energy, temperature, or network
counters must not be attributed to one process without an isolation method.
Shared RSS must not be summed as if it were private memory. A temperature
reading is not a measurement of dissipated thermal power. RAPL package energy
is a package-domain observation, not process energy.

For Linux, prefer cgroup v2 isolation and accounting when available. Process
tree accounting is a fallback and must state its blind spots. For energy,
record all accessible domains and handle counter wrap using the domain's
maximum range. For thermal data, record sensor identity and sampling cadence.
Never infer missing samples as zero.

## 3. Workload phases

Record separate measurements for:

1. toolchain setup (reported separately, not charged to compiler execution);
2. cold compiler startup;
3. source ingestion and first diagnostic;
4. first parsed/typed unit;
5. first emitted object or executable;
6. full compilation and linking;
7. loader startup and first ready state;
8. first useful result;
9. steady-state execution;
10. shutdown and resource reclamation.

Cold and warm runs must be reported separately. Compilation time must not be
mixed with execution time. For JIT or adaptive compilation, report compile
work, time-to-first-result, steady-state performance, and break-even count.

## 4. Fair comparison protocol

Each language implementation must compute the same observable result over the
same runtime-provided inputs. Inputs must be read after process startup and
must not be compile-time constants unless the workload explicitly measures
constant folding. Validate output and exit status before accepting a sample.

Record compiler/runtime versions, flags, target CPU, kernel, CPU model,
microcode where available, memory configuration, governor, container limits,
and benchmark source digest. Use randomized or counterbalanced run order,
warm-up policy, repeated samples, median and tail percentiles, and robust
outlier reporting. Preserve raw samples.

Report both:
- native best-practice mode, using documented production-grade flags for each
  language;
- controlled-feature mode, where target ISA and optimization assumptions are
  aligned as closely as possible.

Do not compare interpreted Heaven to native competitors while labeling the
result a native comparison. Do not silently discard failed or slow samples.
A failed implementation invalidates that workload's cross-language ranking.

## 5. Streaming pipeline

Streaming is an end-to-end contract, not merely incremental output formatting.
The intended pipeline is:

source chunks -> incremental decode/lex -> parser units -> elaborated/typed
units -> Core/MIR partitions -> optimization -> object sections -> loader ->
runtime execution -> output/network streams.

Each stage must define:

- bounded input/output buffers and a maximum retained working set;
- ownership and lifetime of buffered data;
- a demand/credit protocol and backpressure propagation;
- cancellation and error propagation;
- ordering guarantees and framing boundaries;
- checkpoint/resume behavior where supported;
- observability for queue depth, wait time, bytes in flight, and stalls.

A downstream stage that cannot accept more data must suspend upstream work
rather than allow unbounded buffering. Cancellation must propagate upstream
and release resources. Partial artifacts must not be published as complete.
Streaming must preserve source locations, diagnostics, type information,
provenance, and proof obligations.

## 6. Incremental compilation and cache correctness

Cache keys must include source/dependency content digests, compiler and schema
versions, target triple, feature set, optimization profile, backend version,
and relevant environment inputs. Cache entries are immutable after publication.
Write to a temporary artifact, validate it, then atomically publish it.

Invalidation must follow semantic dependencies, not timestamps alone. A change
to a function body should not rebuild unrelated units when interface summaries
are unchanged. Interface/type changes must invalidate dependent units. Cache
eviction must be bounded by byte budget and must never evict an artifact still
leased by an active compilation or loader.

## 7. Loader and execution streaming

The loader should validate metadata and required dependencies before publishing
an executable unit. Lazy loading may defer code pages or functions, but must
define failure semantics, relocation ownership, concurrent-load deduplication,
and safe publication. Measure first-ready and first-call latency separately.

Runtime streams must support bounded channels, explicit close/error states,
fair scheduling where promised, cancellation, and backpressure. Queue
implementations must document FIFO/LIFO semantics; a FIFO channel must never
silently use a stack. Boundedness must cover both payload bytes and item count.

## 8. Optimization acceptance

Every optimization candidate must state:

- semantic equivalence obligation and proof status;
- baseline and candidate source/artifact digests;
- affected workload and target;
- resource-vector deltas with raw samples;
- uncertainty and environmental limitations;
- memory/energy/latency trade-offs;
- rollback conditions.

Accept only when correctness gates pass and the candidate improves the
declared objective without violating hard budgets. For multi-objective work,
use Pareto comparison rather than an arbitrary weighted score. A candidate
that improves wall time while causing unacceptable energy, memory, thermal,
network, or tail-latency regression must be rejected or explicitly scoped.

## 9. CI economy

CI must not rerun an identical command/configuration merely because another
step needs its output. Each canonical validation task produces a content-
addressed result artifact that downstream checks may consume.

A repeated execution is justified only when it tests a distinct property:
different target/configuration, cold-vs-warm behavior, determinism, race
detection, sanitizer mode, or independent reproduction. Such distinctions
must be visible in the step name and report metadata.

Separate fast static contracts, native build/tests, cross-target validation,
differential tests, fuzzing, and scheduled resource campaigns. Pull requests
should run the smallest complete validation set selected by changed dependency
domains; main/nightly runs retain broader coverage. Skips must be fail-closed
when change detection is uncertain.

## 10. Implementation sequence

1. Correct metric scope and provenance in the existing Linux collector.
2. Add cgroup v2 process-tree isolation and resource accounting.
3. Add phase markers and first-output/first-ready measurements.
4. Add CPU counters, thread accounting, page faults, I/O and network metrics.
5. Add energy/thermal collection with explicit host/device scope.
6. Build a benchmark matrix for arithmetic, memory, allocation, parsing,
   compilation, loading, streaming, concurrency, network and WASM.
7. Implement bounded streaming front-end and MIR partitions.
8. Implement atomic incremental artifact publication and lazy loading.
9. Add end-to-end backpressure and runtime channel contracts.
10. Integrate resource-aware optimization and Pareto regression gates.

## 11. Evidence classification

A benchmark is empirical evidence, not a proof of semantic correctness.
Differential agreement is evidence within its tested domain, not a universal
proof. A resource measurement is valid only for its declared scope and
method. Architectural goals in this document remain proposals until code,
tests, and measurements establish their implementation status.
