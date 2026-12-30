# Self-hosted tooling transfer inventory

**Status:** audit baseline, 2026-12-30. This is an implementation inventory, not a claim that the listed ports are complete.

## Objective

Transfer Heaven-owned developer, build, test, documentation, benchmark, diagnostics, profiling, release and Studio service tools into Heaven. Zig, shell, Python, JavaScript and C implementations are not considered the desired long-term implementation merely because they currently exist.

The target is not "rewrite every executable dependency". Keep external compilers, linkers, formatters, package managers, platform tools and vendored projects as external dependencies behind explicit, versioned capability adapters. Reimplement Heaven-owned orchestration and domain logic in Heaven.

## Transfer policy

For every tool:
1. Record its current implementation, inputs/outputs, side effects, host dependencies and callers.
2. Define a typed Heaven API/CLI contract before porting.
3. Build a differential corpus from the existing implementation.
4. Implement in Heaven using bounded memory, explicit capabilities and streaming where useful.
5. Compare semantic output and failure behavior.
6. Benchmark wall/CPU time, peak memory, allocations, startup, binary size and energy when measurable.
7. Switch callers to the Heaven implementation; keep the old implementation only as a temporary test oracle.
8. Remove the old implementation once parity, security and FAST/GREEN gates pass.

Performance gates are per-tool and established before the port. Self-hosting does not excuse a slowdown or memory regression.

## Current repository inventory

### A. Zig-owned CLI commands — critical transfer target

The user-facing CLI command layer is currently largely Zig-owned:

- `src/commands/build.zig`
- `src/commands/check.zig`
- `src/commands/compile.zig`
- `src/commands/compile_c_cmd.zig`
- `src/commands/doc.zig`
- `src/commands/dump_sexpr.zig`
- `src/commands/fmt.zig`
- `src/commands/interop_cmd.zig`
- `src/commands/lsp_cmd.zig`
- `src/commands/mir_lower.zig`
- `src/commands/parse.zig`
- `src/commands/qbe_cmd.zig`
- `src/commands/run.zig`
- `src/commands/test_cmd.zig`
- `src/commands/transpile.zig`
- `src/commands/wasm_cmd.zig`
- `src/commands/bench_interp.zig`

`src/main.zig` is the current Zig command/bootstrap entry point. Target: move argument parsing, command dispatch, orchestration, diagnostics and reporting into Heaven. Retain only a small host ABI for process startup, argv/env, filesystem, clocks, process execution, signals and platform-specific operations until Heaven can safely own those capabilities.

### B. Python-owned repository tooling — transfer domain logic, not Python itself

Repository-owned Python tools currently include:

- Benchmarks and analysis: `bench/compare/profile_perf.py`, `bench/compare/run.py`, `bench/metrics.py`, `bench/representation/measure.py`.
- Benchmark test harnesses: `bench/test_compare.py`, `bench/test_compare_runner.py`, `bench/test_metrics.py`, `bench/test_profile_perf.py`, `bench/test_web_contract.py`, `bench/web_contract.py`.
- Documentation: `scripts/book_check_v2.py`, `scripts/check_book_links.py`, `scripts/docgen.py`, `scripts/doctest.py`, `scripts/status_gen.py`, `scripts/status_import.py`.
- Source/CI validation: `scripts/check_ci_security.py`, `scripts/ci_permission_policy.py`, `scripts/check_parens.py`, `scripts/infix_migrate.py`, `scripts/mcp_diff_check.py`, `scripts/test_all_hvn.py`.
- Fuzzing: `tests/fuzz/difffuzz.py`, `tests/fuzz/gen_prog.py`.
- Environment diagnosis: `tools/heaven-doctor.py` (there are already partial Heaven implementations in `tools/doctor.hvn` and `tools/doctor-json.hvn`; unify and complete them instead of creating a parallel tool).

Python files under `vendor/` are upstream bindings/package setup and are not Heaven-owned repository tools. Python test fixtures should be migrated only when they contain production tool logic; tests themselves may remain in host CI temporarily as independent oracles.

### C. Shell orchestration — transfer policy and orchestration into Heaven

Repository-owned shell entry points include `build.sh`, `check_all.sh`, `go.sh`, `tests.sh`, `scripts/ci-preflight.sh`, `scripts/test_all_hvn.sh`, benchmark wrappers and test/security scripts.

Target: Heaven command runner owns sequencing, argument validation, reports, timeouts, provenance and policy. Keep tiny POSIX launchers only where needed to bootstrap the Heaven executable or invoke external host tools. Do not port third-party/vendor shell scripts.

### D. C helpers — audit individually

- `scripts/power.c`: hardware energy/power counter integration; likely remains a minimal platform adapter behind a Heaven API unless equivalent supported OS primitives are available.
- `bench/representation/rssrun.c`: process memory measurement adapter; may remain a tiny host helper if no safe portable primitive exists.
- `bench/compare/programs/*.c`: benchmark comparison subjects, not Heaven tooling; retain as external-language baselines.

### E. JavaScript and web tooling

Browser runtime and Studio UI code under `src/vessel/public/` is application/client code, not automatically a candidate for replacement. Move compiler semantics, proof/test/diagnostic/profiler logic and orchestration behind Heaven services. Keep browser-specific DOM, rendering and browser API adapters in JavaScript where required.

### F. External dependencies — do not reimplement without cause

Zig compiler/bootstrap, QBE, Tree-sitter, C toolchains, WASM runtimes, Git, operating-system tools, vendored libraries and browser APIs are external tools/platforms. Heaven should own their safe invocation, typed contracts, validation and reporting; it need not reimplement their internals.

## Transfer waves and order

### Wave 0 — inventory and contracts (now)

- Publish and maintain this inventory.
- Map each tool to callers, inputs/outputs, host capabilities, tests and benchmark baseline.
- Establish one Heaven CLI command dispatcher and structured result/error model.
- Make the Heaven-native logger part of the shared tool runtime after its API passes tests.

### Wave 1 — fast, bounded, high-leverage tools

1. Complete `heaven-doctor` in Heaven (filesystem checks plus capability-backed tool/version probes); replace Python implementation.
2. Port `check_parens.py` into Heaven with correct lexical handling of comments, strings and escapes; differential fixtures.
3. Port status JSON/Markdown import/export and deterministic doc generation.
4. Port documentation link/book checks and doctest extraction/orchestration.
5. Port benchmark metrics parsing/reporting and comparison summaries.

### Wave 2 — test/build/CI orchestration

- Heaven test discovery and runner orchestration, preserving the current test execution engine initially.
- Differential test runner, fuzz corpus generation and failure minimization.
- CI security policy parser/checker with fail-closed behavior and adversarial tests.
- Build/check/compile/run/test/doc/format command orchestration in Heaven.
- Shell wrappers become minimal bootstrap shims.

### Wave 3 — compiler developer tools

- Formatter, parser/type/MIR inspection, diagnostics, S-expression dump, documentation generator, LSP/MCP server orchestration.
- Benchmark/profile/trace data analysis and reproducible performance reports.
- Package/dependency/build graph tooling.

### Wave 4 — bootstrap and compiler ownership

- Move CLI entry/dispatch and compiler pipeline stages into Heaven in dependency order.
- Differentially validate every stage and backend.
- Rebuild Heaven with the previous Heaven compiler and repeat bootstrap.
- Reduce Zig to the smallest measured and documented host/boot boundary.

## Initial concrete acceptance criteria

- The inventory covers every repository-owned executable tool and records exclusions.
- Each transferred tool has a Heaven implementation and tests before the old tool is removed.
- The same corpus produces equivalent results and exit/failure semantics.
- Inputs are bounded; filesystem/process/network access requires explicit capabilities.
- Reports are deterministic and machine-readable where applicable.
- CI records before/after FAST/GREEN measurements; no unreviewed regressions.
- Old Python/Zig/shell implementations are deleted after all callers have switched and parity is demonstrated.
- No long-term duplicate "legacy" implementations remain without an explicit bootstrap/platform reason.

## Progress tracking

Track implementation status in the self-hosting epic: [#923](https://github.com/aziz-abouchi/heaven/issues/923). This document must be updated as tools are ported and removed; it is not a substitute for implementation or CI evidence.
