# Language-native programmable tooling

**Status:** architecture requirement, 2026-12-30. This specification defines the target; it does not claim the runtime already implements these APIs.

## Core requirement

Every Heaven-owned developer tool must expose its functionality as a typed, composable Heaven API. A CLI, REPL command, Studio action, Hab endpoint, actor and user program must invoke the same implementation and receive the same structured result.

The command line is an adapter, not the implementation boundary. No tool's core semantics may exist only inside a Python, shell, Zig or JavaScript command wrapper.

## Four layers (keep the trusted core small)

1. **Language semantics:** types, functions, modules, effects, capabilities, errors/results, async/actor composition. Only genuinely universal semantics belong here.
2. **Stable capability interfaces:** typed interfaces for filesystem, process execution, clocks, environment, networking, Git, compiler/build, test, docs, benchmark, profiling, tracing, proof and package operations. These are explicit effects/capabilities, not ambient authority.
3. **Heaven tool modules:** implementations in Heaven, importable and callable like any other module. Tools compose each other through typed functions and structured data, not shell text or JSON strings.
4. **Adapters:** CLI, REPL, LSP/MCP, Hab/Studio, CI and platform host adapters. They invoke the same Heaven functions and translate arguments/results at the boundary.

Do not turn every tool into a primitive opcode. Prefer ordinary Heaven code over a stable, minimal set of host capabilities. The kernel/TCB must not expand just because the tool catalog expands.

## Required programming model

- Importable modules with stable, versioned APIs and explicit dependency declarations.
- Typed request/result records, structured diagnostics and typed error variants; no parsing human-readable output to control another tool.
- Effects declared in function signatures or equivalent checked metadata.
- Capability values passed explicitly (least authority); no ambient filesystem, process, network, Git credential or environment access.
- Composition through normal functions, higher-order functions, data types, actors and async streams.
- Cancellation, deadlines, resource budgets, bounded queues and backpressure for long-running work.
- Streaming progress/events and final typed result; deterministic snapshots where reproducibility is required.
- Reusable plans/DAGs for workflows, with inspectable dependencies, parallelism limits, provenance and failure/cancellation semantics.
- Versioned APIs and compatibility policy; tool modules must be usable by other Heaven programs without CLI-specific setup.
- A programmatic introspection/registry API: discover tool modules, signatures, effects, required capabilities, version, resource budget and evidence/validation level.

## Initial capability families

| Family | Programmatic Heaven API must expose |
|---|---|
| Source/compiler | lex, parse, resolve, typecheck, elaborate, lower MIR, optimize, compile, format, inspect diagnostics |
| Build/package | resolve dependencies, build graph, build targets, cache, package metadata and artifact provenance |
| Test/proof | discover/run tests, property/fuzz/differential tests, proof goals, kernel-check results, coverage and structured failure capsules |
| Documentation/knowledge | generate/check docs, doctests, links, book indexes, ontology queries and provenance |
| Benchmark/profiling | execute controlled workloads, collect samples, compare baselines, inspect CPU/memory/allocations/energy with confidence metadata |
| Runtime/actors | inspect processes/actors/mailboxes/traces/resources through scoped capabilities; debugger control must use real runtime state |
| Git/CI | repository status/diff/history and authorized mutations; workflow dispatch/status/logs via explicit provider capabilities |
| System | filesystem, process, clock, environment, sockets, terminal and platform counters through narrow host interfaces |

This is a capability taxonomy, not a requirement that every operation is a kernel primitive. GitHub/CI, compiler backends and OS operations can be provider adapters; their orchestration, validation and domain logic remains callable from Heaven.

## CLI and REPL behavior

- `heaven tool list` and `heaven tool describe <name>` are generated from the same registry used by programs.
- `heaven <tool> ...` is a thin argument parser/serializer that invokes a Heaven function.
- REPL supports importing, inspecting, composing and invoking the same tool modules.
- Studio actions call the same typed API, never a parallel JS implementation of compiler/test/proof/profiler semantics.
- Tool functions can be called from ordinary Heaven code and actor workflows, subject to capabilities.
- Human-readable output is a presentation of structured results; machine callers never scrape terminal text.

## Security and trust

- Capability checks at every boundary; validate paths, arguments, URLs, resource limits and process environments.
- No implicit network/model access; no credentials in tool results, logs, traces or failure capsules.
- Treat repository files, compiler input, external docs and model-generated patches as untrusted data.
- Sandboxed process execution with executable allowlists, bounded stdin/stdout/stderr, timeout and kill semantics.
- Distinguish trusted kernel proof, solver output, tests, static analysis, benchmark observation and LLM suggestion.
- Every mutation (write, delete, Git commit/push, CI dispatch, package publish) requires the relevant capability and explicit policy; interactive clients may require confirmation.
- Record provenance: source revision/dirty fingerprint, tool/API version, inputs (redacted), capabilities, environment, outputs, evidence and resource use.

## Performance and frugality

- Ordinary tool composition should compile to native code and/or optimized MIR; avoid forcing a subprocess or serialization boundary between Heaven modules.
- Use typed in-memory values for internal composition; serialize only at external boundaries.
- Streaming parsers, bounded buffers, incremental updates, structural sharing and cancellation.
- Benchmark tool APIs independently and end-to-end, including dispatch overhead, startup, memory, allocations, CPU, wall time and energy where measurable.
- No performance claim without reproducible baseline, raw samples and workload equivalence.
- Keep optional heavyweight services lazy; importing a module must not start servers, spawn processes or open network connections.

## Migration plan

1. Define effect/capability/result/error/stream/workflow contracts and the registry.
2. Port each tool's core logic into importable Heaven modules; old implementation becomes a differential oracle only.
3. Make CLI and REPL call the Heaven module; prove same behavior and compare performance.
4. Connect Studio/Hab/LSP/MCP to those same APIs.
5. Remove old language implementation after parity, security review and FAST/GREEN acceptance.
6. Move CLI dispatch and orchestration into Heaven; shrink Zig bootstrap/host boundary.
7. Add CI enforcement: new Heaven-owned tool functionality must not be introduced only in a non-Heaven implementation.

## Acceptance criteria

- A Heaven source program can import and call each migrated tool API without launching its CLI.
- The same operation called from CLI, REPL, program and Studio reaches the same implementation and returns equivalent structured results.
- Tool discovery returns signatures, effects, capabilities and versions.
- No ambient authority; denied capability and resource exhaustion are structured, tested outcomes.
- Long-running tools expose progress, cancellation and bounded resource use.
- End-to-end tool composition avoids unnecessary subprocess and serialization overhead.
- Differential, adversarial, integration and FAST/GREEN tests pass before the old implementation is deleted.
