# Heaven Web Benchmark Contract

**Status:** implementation contract for the benchmark service and its Hab dashboard.

## Purpose

The browser dashboard is a read-only client of benchmark evidence produced by the existing Heaven benchmark runners and CI. It must not manufacture measurements or reinterpret missing values as zero.

## Run identity and provenance

Every run has a stable `run_id` and records:

- schema version and creation timestamp (UTC);
- repository, commit SHA, dirty-tree state and benchmark-suite revision;
- workload identifier, workload input/size and correctness verdict;
- implementation/backend and compiler/runtime versions;
- target triple, OS, architecture, build mode and relevant compiler flags;
- machine/runner identity class, CPU model when available, memory and OS/kernel metadata;
- warmup count, measured repetitions, timeout and sampling methodology;
- raw sample references and their content hashes.

A comparison is valid only when workload identity and correctness semantics match. Differences in environment or toolchain remain visible and are never silently normalized away.

## Metric representation

A metric is an observation, not a bare number. It carries value, unit, scope, source, method, precision and status. Status is one of:

- `measured`: a numeric observation exists, including a legitimate zero;
- `unavailable`: the runner explicitly confirmed that the measurement source is unavailable;
- `not_collected`: the instrumentation exists, but this campaign did not enable or collect it;
- `not_instrumented`: the measurement requires instrumentation that does not yet exist (for example semantic copied-byte attribution);
- `not_reported`: the aggregate is null but no explicit availability result proves why.

Do not collapse `not_reported`, `not_collected`, or `not_instrumented` into `unavailable`, and never substitute zero for any null state.

## FAST and GREEN dimensions

FAST presents wall-time distributions, throughput and latency percentiles. GREEN presents peak/resident memory, CPU time, allocation count/bytes, I/O, network and energy only where the runner can attribute them to the declared scope.

Keep dimensions separate. Do not hide trade-offs in a single composite score. Package-level RAPL readings must be labeled as package/domain energy, not process energy. System-wide counters must never be described as per-process measurements.

## Samples and aggregates

Preserve raw samples. Aggregates include sample count, median, nearest-rank p90/p95 where applicable, minimum, maximum and dispersion. Failed, timed-out and unavailable runs remain visible and are excluded from successful-performance aggregates with an explicit reason.

Comparisons identify the exact pair of run IDs and show per-workload deltas, units, sample counts, environment differences and raw evidence links. Pareto analysis uses only axes measured for every successful candidate in that comparison.

## Browser service boundary

- Benchmark ingestion is performed by trusted runners/CI, not by browser-supplied metric payloads.
- Browser APIs expose versioned read-only run listings, run details, raw samples and comparisons.
- Pagination uses stable cursors; snapshots and deltas carry schema version and sequence/cursor metadata.
- Every artifact is content-addressed and tied to a commit and run.
- The dashboard can request a new run only through an authenticated, authorized, audited job command; it cannot execute arbitrary shell commands.
- The server enforces job time, CPU, memory, output and concurrency budgets.

## Minimum acceptance tests

1. A measured zero is distinguishable from unavailable/null.
2. Missing RSS or energy does not invalidate unrelated wall-time results.
3. Package energy is not labeled process energy.
4. A failed or timed-out run is never ranked as a successful faster result.
5. Incompatible workloads/toolchains are not compared without a visible warning.
6. Raw sample hashes and commit provenance survive serialization and retrieval.
7. Pagination and comparison results are deterministic for the same immutable run set.
8. The dashboard renders FAST and GREEN separately and never fabricates missing values.

## Existing runner integration

The first adapter targets `bench/compare/run.py` and its JSON output. Preserve compatibility with the current runner while adding the versioned envelope; do not rewrite the measurement engine merely to satisfy the UI. CI artifacts remain the initial durable evidence source until a native Heaven benchmark service is available.
