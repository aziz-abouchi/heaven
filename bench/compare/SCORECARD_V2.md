# GREEN & FAST cross-language scorecard v2

The v2 scorecard extends the existing native smoke harness with C++ and Go,
and changes execution sampling to a counterbalanced design.

## Run

After building the Heaven compiler and installing the required toolchains:

```sh
zig build -Doptimize=ReleaseFast
python3 bench/compare/scorecard.py --runs 15 --require-all
```

The runner writes a JSON report containing raw samples and randomized order,
plus a CSV summary. Use `--seed` to reproduce the round order and
`--output` to choose a report path. At least five measured rounds are
required because the report includes a bootstrap interval for the median.

## Protocol

- Each implementation is compiled once. Build time is reported separately.
- The build order is shuffled for each workload.
- One correctness-checked warmup is run per implementation in randomized order.
- Every measured round independently shuffles implementation order. This
  reduces systematic bias from always running the same language first or last.
- Every sample must exit successfully and produce the exact expected stdout.
  Invalid samples are retained and make the benchmark fail.
- Wall time uses a blocking child wait rather than 1 ms procfs polling, avoiding
  polling-interval quantization for short programs.
- CPU uses child wait accounting. RSS is currently reported as unavailable rather
  than estimated with a polling sampler that can miss short-lived peaks.
- Package energy is retained only when counter domain and range provenance agree.
- The report stores the seed and exact measured order so a run is auditable.
- The median, nearest-rank p95 and a deterministic percentile-bootstrap
  interval for the median are reported.
- Build duration, first-run latency and executable file size are recorded separately.

## Scope

The current scorecard has three workloads:

1. Linear recursive exponentiation (3^30), with the same recurrence in all six languages.
2. Allocation, sequential writes and reads over an 8 MiB buffer.
3. Naive recursive Fibonacci(30), stressing recursive calls and branching.

The native comparison currently covers Heaven/QBE, C, C++, Rust, Zig and Go.
This is not yet a broad language shootout. It does not cover strings,
collections, parsing, recursion-heavy workloads, concurrency, networking,
startup distributions, compiler throughput, incremental builds or code size.
Java, JavaScript and Python are intentionally not mixed into this native
compiled-code table; they need separate runtime/JIT profiles and warmup
protocols.

The wall time is fresh-process latency, including startup, execution, output
capture and process exit. Build time is one sample per compiler and is
therefore exploratory, not a statistically stable compilation ranking.
A proper compile-time study must separate cold and warm caches, repeat builds
in isolated worktrees or clean cache roots, and report artifact size.

RAPL package energy is a hardware-domain measurement and includes unrelated
system activity. RSS is sampled and may miss short peaks. Missing metrics
remain unavailable; they are never replaced with zero or inferred from
another metric.

Each workload is implemented with the same algorithmic recurrence or memory-access pattern in all six languages. This does not erase differences in compiler optimization, ABI, runtime startup or generated code, which are part of the measured implementation.

The benchmark validates only the exact observable result of each fixture.
It does not prove that the implementations have identical internal behavior,
nor that a language is universally faster. Compiler versions, flags, source
hashes, host metadata and raw samples must accompany any published claim.
