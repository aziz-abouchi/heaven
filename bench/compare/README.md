# GREEN & FAST: native cross-language benchmark

This harness compares compiled Heaven/QBE, C, Rust and Zig programs. It reports compilation and execution separately and validates exact stdout before accepting measurements.

## Run

After building the Heaven compiler:

```sh
zig build -Doptimize=ReleaseFast
python3 bench/compare/run.py --runs 5 --build-runs 3 --require-all
```

- `--build-runs 3`: three independent compiler invocations; report median, p95 and raw samples.
- `--runs 5`: one warmup is excluded, then five fresh-process executions are measured.
- `--timeout`: per-build/per-run timeout.
- `--language`: optionally restrict the run to Heaven, C, Rust or Zig.

## Workloads

- `sum_squares_48m`: eight paired differences of sums of squares, 48 million integer terms. The input is read at runtime. C, Rust and Zig use non-inlined functions; Heaven's function calls remain explicit. This prevents constant arguments from allowing a competitor to precompute the entire workload during compilation.
- `memory_touch_16m`: one 128 MiB system allocation, 16 million writes, 16 million reads/checksum operations, and release. Heaven uses raw allocation; C uses `malloc`, Rust uses `System`, Zig uses `c_allocator`.

Every implementation must produce the exact expected integer on stdout. Compiler diagnostics and benchmark diagnostics stay on stderr.

## Measurement method

- Wall time includes process startup and shutdown. A warmup is excluded.
- The runner does not poll process state every millisecond. That polling distorted very short measurements.
- On Linux, GNU `time` supplies per-child user CPU, system CPU and peak RSS. If unavailable, the metric is null rather than fabricated.
- RAPL package energy is optional and includes system-level noise.
- Heaven compiler phase measurements are enabled in CI with `HEAVEN_PROFILE_COMPILE=1`. The JSON report and console summary include source-read, Heaven initialization, parsing, MIR lowering, QBE emission/backend, linking and output-copy phases.
- Source hashes, compiler versions/options, platform metadata and raw samples are retained in the JSON report.

## Limits

The suite is a diagnostic corpus, not a universal language ranking. It currently emphasizes integer loops and memory bandwidth. It does not yet measure allocations, bytes copied, cache misses, branch misses, vector utilization or energy attributable to one process. Add workloads for parsing, strings, data structures, allocation patterns, I/O, concurrency and distributed messaging before making general performance claims.

The Heaven compile-time measurement includes `compile-qbe`, QBE and native linking, but excludes building the Heaven compiler itself. Full-project bootstrap time and incremental project compilation are separate benchmarks.
