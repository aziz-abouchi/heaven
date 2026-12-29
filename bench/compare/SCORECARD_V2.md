# GREEN & FAST cross-language scorecard v2

The v2 scorecard extends the native harness with C++ and Go and uses
counterbalanced execution sampling. It currently compares Heaven/QBE, C,
C++, Rust, Zig and Go. The additional comparison targets Haskell, Idris,
Erlang, Pony, Carp, lys-lang, Goose and Rattle are tracked separately in
the language-expansion workstream; they are not yet present in this manifest.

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
- CPU uses child wait accounting. RSS is unavailable in this sampler and is
  recorded as null rather than estimated with a polling approximation.
- Package energy is retained only when counter domain and range provenance agree.
  It is a hardware-domain measurement, not process-attributed energy.
- The report stores the seed and exact measured order so a run is auditable.
- The median, nearest-rank p95 and a deterministic percentile-bootstrap
  interval for the median are reported.
- Build duration, first-run latency and executable file size are recorded separately.

## Current workloads

The manifest `manifest.scorecard-v2.json` currently defines exactly three
workloads:

1. **sum_squares_3m**: sum of squares from 1 through 3,000,000. Heaven uses
   tail recursion; the other implementations use their idiomatic native loops.
   The mathematical result is identical and checked against
   `9000004500000500000`.
2. **memory_touch_1m**: allocate one million 64-bit values, write each value,
   read each value and sum them. The expected result is `499999500000`.
3. **fib_recursive_30**: naive recursive Fibonacci(30), stressing recursive
   calls and branch-heavy control flow. The expected result is `832040`.

The first workload compares idiomatic implementations of the same mathematical
computation, not identical control-flow structures. This distinction must be
preserved in any interpretation of the results.

## Scope and next extensions

The current native comparison covers Heaven/QBE, C, C++, Rust, Zig and Go.
It is not a broad language shootout. It does not yet cover strings, collections,
parsing, concurrency, networking, distributed startup, compiler throughput or
incremental builds.

Haskell, Idris, Erlang, Pony, Carp, lys-lang, Goose and Rattle are explicit
targets for subsequent work. They must not be silently omitted from the
project's competitive scope, but they must also not be inserted into a single
native score without accounting for their distinct execution models:

- GHC/Haskell and Idris need compiler/version/optimization profiles and
  separately reported runtime and allocation behavior.
- Erlang/OTP needs actor/process, message throughput, tail latency, scheduler,
  supervision and distribution workloads, not only scalar arithmetic.
- Pony needs actor and capability-oriented workloads as well as native
  computational workloads.
- Carp, lys-lang, Goose and Rattle require an exact repository/toolchain
  identity and a verified executable fixture before any result is reported.
- Interpreters, VMs and JITs require their own profiles, including warmup and
  steady-state phases. They must not be mixed into an ahead-of-time native
  compilation table without qualification.

The wall time is fresh-process latency, including startup, execution, output
capture and process exit. Build time is one sample per compiler and is
therefore exploratory, not a statistically stable compilation ranking.
A proper compile-time study must separate cold and warm caches, repeat builds
in isolated worktrees or clean cache roots, and report artifact size.

Missing metrics remain unavailable; they are never replaced with zero or
inferred from another metric. In particular, RSS is currently unavailable in
this blocking-wait sampler, and package energy includes unrelated system
activity.

Each workload is implemented with the same mathematical result or
memory-access pattern across implementations. This does not erase differences
in compiler optimization, ABI, runtime startup or generated code, which are
part of the measured implementation.

The benchmark validates only the exact observable result of each fixture.
It does not prove that the implementations have identical internal behavior,
nor that a language is universally faster. Compiler versions, flags, source
hashes, host metadata and raw samples must accompany any published claim.
