# External tooling migration inventory

**Normative objective:** autonomy, performance and frugality are co-equal
acceptance criteria. This inventory covers Heaven-owned tooling implemented
outside Heaven. It does not classify external compilers, operating-system
utilities, language runtimes or benchmark reference programs as duplicate
Heaven tooling.

## Classification rules

- **Port:** Heaven owns the policy, semantics, parsing, transformation,
  diagnostics and orchestration. Move these into Heaven.
- **Host adapter:** retain only the minimal OS-facing operation (process
  creation, file descriptors, clocks, energy counters, signals, permissions).
  Expose it through explicit capability-checked Heaven effects.
- **Reference fixture:** keep non-Heaven programs when they are intentionally
  the comparison target, not an implementation of Heaven tooling.
- **Review:** inspect usage and reachability before removal. A stale-looking
  helper is not deleted until no build, CI, docs or developer workflow depends
  on it.

## Python tools

| Current path | Responsibility | Heaven destination | Migration priority / boundary |
|---|---|---|---|
| `tools/heaven-doctor.py` | Environment and bootstrap diagnosis | `tools/doctor.hvn`, `tools/doctor/*.hvn` | High. Complete structured checks, versions, JSON/text, strict mode; process/environment access through explicit host effects. |
| `scripts/status_gen.py` | Render `docs/STATUS.md` from JSON | `tools/status_render.hvn` + `tools/status_gen.hvn` | High. Rendering core is the first Heaven slice; replace Python only after byte-identical differential output. |
| `scripts/docgen.py` | Execute tests and update factual README markers | `tools/docs/docgen.hvn` | High. Requires process execution, bounded output capture and fail-closed exit status handling. |
| `scripts/doctest.py` | Extract and run book REPL examples | `tools/docs/doctest.hvn` | High. File scanning, extraction, process supervision and timeouts required. |
| `scripts/book_check_v2.py` | Extract/classify/run v2 book blocks and MCP checks | `tools/docs/book_check.hvn` | High. Reuse shared Markdown/fence scanner; don't duplicate doctest logic. |
| `scripts/mcp_diff_check.py` | Differentially compare MCP and Heaven tool results | `tools/mcp/mcp_diff.hvn` | High. Reuse MCP JSON-RPC client and structured JSON; preserve bounded time tolerance. |
| `scripts/agent_capabilities.py` | Query live MCP registry and emit capability manifest | `tools/mcp/capabilities.hvn` | High. Registry is already Heaven-authoritative; migrate subprocess/JSON envelope orchestration after process API exists. |
| `scripts/infix_migrate.py` | Source-preserving S-expression to infix migration | `tools/formatter/migrate_infix.hvn` | Medium. Requires quote/comment-aware parser and exact source-span preservation. |
| `scripts/check_ci_security.py`, `scripts/ci_permission_policy.py` | Fail-closed workflow policy checks | `tools/ci/security_policy.hvn` | High. Keep policy in Heaven; a YAML parser or deliberately bounded schema parser is required. |
| `bench/**/*.py` | Benchmark execution, analysis and reports | `tools/bench/*.hvn` | High. Preserve workload identity, paired runs, raw samples, environment metadata and uncertainty. |
| `tests/fuzz/**/*.py` | Differential generation, shrinking and regression corpus | `tools/fuzz/*.hvn` | High. Preserve deterministic seeds, budgets, shrinking and independent oracle checks. |

## Shell tools

| Current path | Responsibility | Heaven destination | Migration priority / boundary |
|---|---|---|---|
| `build.sh`, `build.zig` | Bootstrap and build orchestration | `tools/build/*.hvn` | Critical. Retain minimal compiler/linker/OS adapters; Heaven owns dependency policy and build graph. |
| `go.sh`, `check_all.sh` | Developer workflow and aggregate checks | `tools/cli.hvn`, `tools/test/*.hvn` | High. Consolidate instead of porting duplicate wrappers independently. |
| `scripts/ci-preflight.sh`, `scripts/test_all_hvn.sh` | CI preflight and test discovery | `tools/ci/*.hvn`, `tools/test/*.hvn` | High. Shared test discovery and structured exit results. |
| `scripts/smoke.sh`, `scripts/fuzz.sh` | Backend smoke tests and fuzz orchestration | `tools/test/*.hvn`, `tools/fuzz/*.hvn` | High. Bounded process runner and deterministic seeds. |
| `scripts/setup-rapl.sh` | Host energy-counter permissions | `tools/bench/energy_setup.hvn` | Host adapter only. Privileged udev/group mutation must require explicit user authorization; no silent elevation. |
| `scripts/debug-selfrecursion.sh` | Debugging helper | `tools/debug/*.hvn` | Review. Keep debugger interaction as an external host-tool adapter. |

## C and native helpers

| Current path | Responsibility | Classification |
|---|---|---|
| `core/bootstrap_main.c` | Early minimal bootstrap evaluator | Port/retire after the Heaven compiler and runtime can build and execute this path; preserve only as a historical bootstrap fixture if useful. |
| `scripts/power.c` | Small native/JIT demonstration entry | Review reachability and build references; remove if dead, otherwise express the demo in Heaven and retain only generated ABI glue. |
| `bench/representation/rssrun.c` | Low-overhead process launcher to avoid inherited Python RSS contaminating child measurements | Host measurement adapter for now. Port only if Heaven can reproduce the isolation and measurement semantics; do not weaken benchmark validity to eliminate C. |
| `bench/compare/programs/*.c` | C implementations used as benchmark comparison targets | Reference fixtures. Keep as C: converting the comparison target to Heaven would invalidate the cross-language comparison. |
| `src/codegen/*.zig`, generated C | Target code generation | Compiler implementation is Heaven-owned in the long term; generated C remains a target artifact, not a tooling dependency. |

## Shared capabilities required before large-scale migration

1. **Process API:** spawn with argv (never shell-concatenated by default), cwd,
   explicit environment, stdin/stdout/stderr pipes, timeout, cancellation,
   exit/signal status and bounded output capture.
2. **Filesystem API:** directory iteration, metadata, atomic writes/rename,
   permissions and explicit path roots/capabilities.
3. **Structured data:** complete JSON escape decoding, schema validation and
   deterministic JSON encoding. Reject malformed/trailing data.
4. **Text/source API:** bounded UTF-8 handling, line/column mapping, source
   spans and a shared Markdown/YAML scanner where appropriate.
5. **Diagnostics:** stable machine-readable records with source, severity,
   code, message and remediation; preserve exact nonzero exit semantics.
6. **Resource budgets:** wall/CPU time, memory, process count, output bytes,
   recursion and cancellation. No unbounded subprocess or parser loops.

## Acceptance criteria

Every migration records:

- behavior and command/exit-code compatibility;
- positive, negative, malformed-input and timeout tests;
- differential comparison against the existing tool where meaningful;
- cold/warm wall time, CPU time, peak RSS, allocations/copies where observable,
  and energy only where a valid measurement source exists;
- dependency count and required host capabilities;
- provenance and exact toolchain versions.

A port is not automatically an optimization. Keep the existing tool until
correctness and reproducibility gates pass; then compare performance and
frugality. Remove the old implementation only after the Heaven implementation
is the CI/developer entry point and no live reference remains.

Unknown metrics remain unknown, not zero. RAPL package energy must not be
reported as per-process energy. C benchmark fixtures are not counted as
migration debt because they are intentional reference implementations.


## First implemented migration slice: status generation

- `tools/status_render.hvn` owns the pure Markdown rendering logic.
- `tools/status_gen.hvn` owns the initial Heaven-side file orchestration:
  read `docs/status.json`, validate the top-level object and every nested raw/table section and feature record, render, then write `docs/STATUS.md`.
- Invocation: `heaven --eval-file tools/status_gen.hvn`.
- The Python implementation remains the reference and is not removed.
- Remaining acceptance work: exact byte-for-byte differential output, a Heaven-native `--check` mode, CI execution through the Heaven entry point, transactional temp-file plus atomic rename, reliable nonzero exit status, and reproducible performance and resource measurements.
- The initial Heaven writer must not be used as the sole CI generator until
  those gates pass.
