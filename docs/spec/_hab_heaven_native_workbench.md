# Hab: Heaven-native development workbench

**Status:** roadmap and acceptance contract. This document does not claim that the workbench or a Heaven-native compiler is implemented.

## Product goal

Hab is the environment in which developers build, test, understand, compose, operate and distribute Heaven applications and the Heaven toolchain itself. It is not limited to an editor, diagnostics panel or monitoring dashboard. A Heaven development workbench is one integrated capability within Hab.

The target workflow is:

1. Open a Heaven workspace and inspect its modules, dependencies and build graph.
2. Edit `.hvn` sources with syntax-aware editing, navigation, refactoring and structured diagnostics.
3. Run focused tests, property tests, fuzzers and complete suites in isolated, resource-bounded jobs.
4. Inspect compiler output, MIR, proofs/certificates, runtime traces and GREEN/FAST measurements.
5. Apply changes, rebuild and validate Heaven itself from inside Hab.
6. Reproduce the same build outside Hab through a documented CLI/CI interface.

Hab must call the same versioned compiler, build and test protocols as CLI/CI. It must not maintain a second semantic implementation.

## Evidence-based baseline (2026-12-28)

| Capability | Observed state | Gap before workbench |
|---|---|---|
| Heaven source language and compiler | Zig implementation with a partial Heaven self-hosting path | Complete module interchange, Heaven Core reconstruction, MIR/backend path and Stage 0/1/2 fixed point |
| LSP | Zig server exists with initialize, sync, hover, completion and document symbols | Robust JSON-RPC framing/parsing, per-document state, versioned changes, close/cancel, UTF-16 position correctness, semantic diagnostics/navigation/refactoring and protocol tests |
| Hab browser runtime | JavaScript MVU bootstrap and first reactive cells/propagators prototype | Production integration, compiler-generated bindings, lifecycle/resource guarantees and security review |
| Hab components | Web Components adapter and a counter sample | Workspace, project tree, editor surface, build/test orchestration and artifact views |
| Heaven-native test tools | QuickCheck, mock/fuzz/load-test and profiling tools exist in varying maturity | Stable machine-readable reports and safe orchestration from Hab |
| Build pipeline | Zig bootstrap and GitHub CI | A single versioned build/test API; later a Heaven-owned build driver and Zig-absent CI |

The current Hab reactive runtime prototype is not a Heaven-native compiler integration. The LSP server is not yet a production language service. A working browser runtime alone is not the developer workbench.

## Milestones and exit gates

### H0 — Reliable developer protocol

- Define versioned JSON-RPC/compiler-service messages shared by CLI, Hab and CI.
- Replace ad-hoc JSON field scanning with a bounded, standards-compliant parser.
- Enforce frame-size, nesting, document-size, request-count and execution-time limits.
- Maintain document state by URI and version; reject stale changes and handle close/cancel.
- Convert parser byte offsets to LSP UTF-16 positions with Unicode boundary tests.
- Publish structured diagnostics with stable code, severity, source span, cause and actionable help.
- Add adversarial protocol tests: malformed JSON, duplicate keys, invalid UTF-8, oversized frames, truncated frames, unknown methods, stale versions and cancellation.

**Exit:** a test client can open two documents, edit them independently, request diagnostics/hover/symbols/completion, close them and recover cleanly from malformed requests. No editor UI is required yet.

### H1 — Hab can develop ordinary Heaven projects

- Provide a workspace explorer and editor surface for `.hvn` files.
- Connect the editor to H0 through a capability-limited language-service process.
- Support diagnostics, go-to-definition, references, symbols, completion and formatting only where semantics are implemented.
- Expose build/test tasks using the same versioned service protocol.
- Display test results and actionable compiler errors with source navigation.
- Support cancellation, bounded output, process isolation and explicit workspace permissions.

**Exit:** from Hab, a developer can create, edit, build, test and debug a small multi-module Heaven application without leaving Hab; the same project passes the equivalent CLI/CI commands.

### H2 — Hab becomes the Heaven development environment

- Add dependency/build graph navigation, documentation and examples.
- Integrate QuickCheck, Lawcheck, fuzzing and load testing with deterministic seeds and bounded resources.
- Add MIR/Core inspection, proof/certificate results and runtime traces.
- Add GREEN and FAST reports with raw samples, environment metadata and separate axes.
- Provide safe change review: show complete diffs, test evidence and dependency/security changes before accepting generated or automated patches.
- Preserve Hab's wider product scope: application composition, deployment, collaboration and ecosystem/package workflows remain first-class.

**Exit:** Heaven contributors can perform the normal edit → test → inspect → review → package workflow in Hab. Tool outputs are traceable and reproducible.

### H3 — Compile Heaven itself inside Hab

- Import the Heaven repository as a workspace with explicit build profiles.
- Add bootstrap-stage selection and display Stage 0/1/2 provenance.
- Drive the current Zig bootstrap only as a temporary, visible compatibility backend.
- Implement the Heaven-owned module reader/reconstruction path, then MIR and backend stages against shared differential fixtures.
- Run the full relevant regression, property, fuzz and differential suites from Hab with resource budgets.
- Make failures navigable to source, test, compiler stage and minimized reproducer.

**Exit:** Hab builds and tests a new Heaven compiler revision from source, records the exact source/toolchain/test evidence, and can reproduce the build through CLI/CI. This is the first milestone at which the user can genuinely develop Heaven itself through Hab, while Zig may still bootstrap it.

### H4 — Heaven-native compiler and Hab

- Stage 1 Heaven compiler builds Stage 2 from the same declared source set.
- Stage 1/2 outputs satisfy deterministic or normalized fixed-point comparisons.
- Hab's compiler-service, build driver and required developer tools run on the Heaven-native toolchain.
- The release path is tested in a clean environment with Zig absent.
- Keep low-level OS/ABI adapters and external tools explicit; do not disguise them as compiler independence.

**Exit:** a contributor can edit Heaven in Hab, build/test Heaven with Heaven, and use that toolchain to rebuild the compiler and Hab without Zig. This is the true autonomous target.

## Security and resource contract

- Workspace files, dependency metadata, diagnostics, build logs and AI-generated changes are untrusted input.
- Compiler and test jobs run with least privilege, bounded memory/CPU/time/output, isolated temporary directories and explicit network policy.
- No project code executes merely because a workspace is opened or indexed.
- Build and test actions require explicit user intent; destructive or publishing actions require separate confirmation.
- Dependencies are content-addressed and verified; signatures establish provenance, not safety.
- Every run records source revision, compiler version, target, flags, seed, resource limits and exit status.
- Hab must not claim correctness, safety or performance from a green UI status alone.

## Current critical path

1. Stabilize the LSP/JSON-RPC boundary and document model (H0).
2. Complete the Heaven module interchange reader and reconstruction path already identified by the self-hosting roadmap.
3. Produce a minimal but reproducible Heaven-owned MIR/backend path with differential tests.
4. Build H1 against the stable language-service protocol while the compiler work proceeds.
5. Use H3 to bring the compiler repository into Hab; then H4 closes the Zig bootstrap.

H1 and the self-hosting compiler path can progress in parallel once H0 is stable. H3 must not wait for the full H4 fixed point: the first useful workbench can use the Zig bootstrap transparently.

## Progress reporting rules

Report H0–H4 separately. Never call a browser prototype a developer workbench, a syntax highlighter an LSP, a compiler component a self-hosted compiler, or a Hab-driven Zig build a Heaven-native build. Every milestone needs exact commit references and passing tests on that commit.
