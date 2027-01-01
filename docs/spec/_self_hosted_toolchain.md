# Self-hosted toolchain contract

## Normative requirement

Every Heaven-specific tool must ultimately be implemented in Heaven. This is an architectural constraint, not an optional optimization. Zig, Python, shell and other languages may be used only as bootstrap or host-integration mechanisms while the Heaven implementation is unavailable. Each such use must have a named Heaven replacement, a measurable exit criterion and a removal condition.

This contract does not prohibit operating-system interfaces, C ABI bindings, system libraries, assemblers, linkers, debuggers or external target toolchains. Those are host/target dependencies, not implementations of Heaven-specific tooling. Their adapters, orchestration, diagnostics and policy remain Heaven-owned.

## Migration ledger

The paths below are the current implementation locations observed in the repository. Target module names are architectural destinations, not claims that those modules already exist.

| Capability | Current implementation | Heaven destination | Exit criterion |
|---|---|---|---|
| CLI dispatch and command lifecycle | `src/commands/*.zig`, `src/core/commands/*.zig` | `tools/cli.hvn`, `tools/commands/*.hvn` | Heaven executable handles the same command surface and exit codes |
| Environment doctor | `tools/heaven-doctor.py` | `tools/doctor.hvn` | JSON/text output and strict-mode tests pass; Python doctor removed |
| Parser and formatter | `src/commands/parse.zig`, `src/commands/fmt.zig`, parser modules under `src/core` | `tools/parser.hvn`, `tools/formatter.hvn` | Golden tests and formatter idempotence pass using Heaven-built tools |
| LSP and JSON-RPC | `src/commands/lsp_cmd.zig` and associated Zig modules | `tools/lsp/*.hvn` | Framing, cancellation, UTF-16 ranges and protocol tests pass without Zig LSP implementation |
| Compiler and backends | `src/compiler`, `src/kernel`, `src/backend`, `src/core` Zig modules | `compiler/*.hvn`, `kernel/*.hvn`, `backend/*.hvn` | Heaven compiler builds and validates its own compiler and supported targets |
| Tests, fuzzing and differential validation | `tests/**`, Zig test modules, `tools/extract_book_tests.sh` | `tools/test/*.hvn`, `tools/fuzz/*.hvn` | Heaven runner executes unit, property, differential and fuzz suites reproducibly |
| Proof inspection and trust reporting | `src/core/proof*.zig`, `src/kernel/*.zig`, CI scripts | `tools/proof/*.hvn` | Heaven tools preserve the distinction between tested, differentially validated, trusted and proved |
| Documentation and book checks | `scripts/**`, `tools/extract_book_tests.sh` | `tools/docs/*.hvn` | Link, doctest, freshness and status checks run through Heaven tools |
| Build, package and dependency orchestration | `build.zig`, `build.sh`, CI workflows | `tools/build/*.hvn`, `tools/package/*.hvn` | Reproducible bootstrap and build orchestration are driven by Heaven; host primitives remain thin |
| Benchmarks and reports | `src/commands/bench_interp.zig`, `bench/**`, scripts | `tools/bench/*.hvn` | Heaven generates machine-readable, reproducible benchmark reports |

## Bootstrap stages

1. **Seed:** retain the smallest Zig implementation required to compile and execute the current compiler. Record every retained Zig entry point and its dependent modules.
2. **Heaven-hosted tools:** implement the doctor, test runner, formatter and command orchestration in Heaven, using only language/runtime features already supported by the seed.
3. **Compiler self-hosting:** compile the Heaven compiler and its tool modules from Heaven sources; compare outputs and behavior against the seed.
4. **Replacement:** switch CI and developer workflows to the Heaven-built tools. Keep the Zig implementation as a temporary differential oracle only where necessary.
5. **Removal:** delete migrated Zig/Python/shell implementations when parity, reproducibility and regression gates pass. Do not retain duplicate implementations as permanent fallbacks.

## Required evidence for each migration

A migration is complete only when all of the following are recorded:

- source module and replacement module;
- supported commands and compatibility differences;
- deterministic tests and negative/error-path tests;
- differential comparison against the bootstrap implementation where meaningful;
- reproducible bootstrap/build evidence;
- removal commit for the superseded implementation.

A green test suite is evidence of tested behavior, not a proof of semantic correctness. Proof claims must use the repository's explicit proof-status vocabulary and trusted-kernel boundary.

## Enforcement

New Heaven-specific tooling must not introduce a permanent implementation in Zig, Python, shell or another language. A temporary bootstrap implementation must reference this ledger in its documentation or source comment and must have a concrete migration issue or milestone. CI should eventually reject new untracked tool implementations and verify that migrated entry points no longer depend on their bootstrap predecessors.


## Current evidence snapshot — 2026-12-31

On main `ea09b72edbc3051b9b36916aab6c371d2f2b9234`, Zig is still required for the native/WASM build and CI. The Z0 scanner records 286 tracked Zig files, 1,227 imports, 121 module aliases, 256 reachable sources, 29 not reached and 10 unresolved imports (all in the latter set). This is an inventory snapshot, not proof that the 29 files are dead. Five `src/vessel/` files remain; WASI/WASM entrypoints are still build roots. No Zig-free CI or Stage 0/1/2 fixed point has been demonstrated. See #992, #1010, #1019 and the current [Zig independence roadmap](_zig_independence_roadmap.md).
