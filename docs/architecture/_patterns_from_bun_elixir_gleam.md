# Patterns to adopt from Bun, Elixir and Gleam

Status: research and architecture proposal, not an implementation claim.
Date: 2027-01-01.

This document records transferable engineering ideas for the Heaven suite. It does not propose copying another runtime wholesale. The acceptance rule is that each adopted feature must preserve Heaven's capability security, explicit resource budgets, portability, semantic guarantees and measured FAST/GREEN goals.

## Executive decisions

| Source | Adopt the idea | Do not copy blindly |
|---|---|---|
| Bun | Cohesive developer toolchain; fast startup; integrated runner/test/build; Web APIs; single-file deployment; incremental watch; package cache | JavaScript compatibility surface, implicit ambient authority, bundling as a substitute for semantic analysis |
| Elixir/OTP | Supervision trees; restart strategies; isolated processes; message passing; monitored tasks; partitioned registries; observable runtime | Unbounded mailboxes, unbounded process creation, implicit distributed trust, BEAM GC/runtime assumptions |
| Gleam | Exhaustive algebraic data types; friendly diagnostics; immutable-by-default data; explicit Result/Option; typed message protocols at library/API boundaries; portable target design | Assuming type-safe mailboxes arise automatically from syntax; requiring BEAM or JavaScript as Heaven's execution model |

## Bun: product and toolchain cohesion

Bun's strongest transferable idea is not a single micro-optimization: it ships a cohesive toolkit around one executable, including runtime, package manager, test runner, bundler, transpiler, formatter and linter. It supports TypeScript/JSX without a separate user-visible setup step, watch mode and a single-file compilation/deployment path.

For Heaven, this suggests:
1. A unified `heaven` CLI with stable subcommands: `run`, `build`, `test`, `fmt`, `lint`, `check`, `bench`, `repl`, `package`, `serve`.
2. One shared project/package manifest and lockfile, with deterministic resolution, integrity hashes, provenance and capability declarations.
3. A content-addressed dependency/build cache. Cache keys must include source tree, compiler/toolchain versions, target, optimization mode, feature flags and dependency hashes. Verify checksums before reuse.
4. Incremental build/watch based on dependency fingerprints and invalidation, with cancellation and stale-result protection (the latter already matters in Studio imports).
5. Reproducible single-file or self-contained deployment bundles, with explicit embedded-resource manifests and target compatibility. Do not silently include ambient filesystem/network access.
6. Web-standard APIs in Hab where they are portable and capability-scoped: Fetch, URL, streams, WebSocket and AbortSignal-like cancellation contracts.
7. A fast test runner with process isolation, deterministic seeds, structured output, retries only for explicitly classified flaky infrastructure, and coverage/proof integration.

Performance gates: cold/warm startup, no-op rebuild, incremental rebuild, package install/cache hit, test discovery/execution, bundle size, peak RSS, CPU time, bytes read/written and energy where measurable. Bun's own published numbers are vendor benchmarks and must not be used as Heaven targets without reproducing the workload and host.

## Elixir/OTP: fault tolerance and runtime operations

The transferable core is the supervision model: failures are expected, isolated and handled by explicit restart policies rather than being hidden or allowed to corrupt unrelated work. Elixir's task supervisors also make dynamically created work visible and controllable; partition supervisors address coordinator bottlenecks by routing independent keys across partitions.

For River:
1. Define supervision trees for services, workers, actors and distributed node agents.
2. Make restart policy explicit: one-for-one, one-for-all, rest-for-one equivalents, restart intensity/window, permanent/transient/temporary child semantics.
3. Add structured task lifecycle: spawn, monitor, await, cancel, timeout, shutdown, restart and join. Every task has owner, capability set, resource budget and trace identity.
4. Partition registries/mailboxes by stable routing key only when independence is proven; retain deterministic routing contracts only if exposed as API.
5. Add bounded mailboxes, explicit overflow policy (reject/drop/coalesce/backpressure), queue byte limits, sender quotas and fairness. An unbounded BEAM-style mailbox is not acceptable as a default for a frugal runtime.
6. Expose lifecycle and telemetry events with low-overhead counters/histograms; allow sampling and bounded retention.
7. Model node membership, drain, migration and reconnect as explicit state machines with authenticated capabilities and leases.

For Heaven's no-GC and resource goals, use explicit arenas/regions, ownership or lifetime proofs where possible, and per-process memory/CPU/fuel/I/O budgets. Supervision must not turn a crash loop into an unbounded restart storm. Distributed restarts must never imply trust or capability transfer.

## Gleam: type-driven API design and portability

Gleam's useful lessons are a deliberately approachable typed functional surface, immutable data structures with structural sharing, Result/Option-style explicit failure, and clear separation between portable language semantics and target-specific concurrency. Its documentation explicitly notes that typed message passing is provided by libraries rather than guaranteed by the core language; Heaven can improve on this by tying protocol types to capabilities and actor endpoints.

For Heaven:
1. Make diagnostics explain the rejected construct, source span, expected/actual type, likely cause and concrete repair.
2. Prefer exhaustive ADTs for protocol state, task state, transport state and compiler phases; ban silent catch-all fallbacks in security-sensitive state machines.
3. Standardize `Result<T, E>`, `Option<T>`, typed error propagation and effect/capability annotations across stdlib and APIs.
4. Define typed actor endpoints: `Sender<Message>` / `Receiver<Message>` with protocol state transitions, session identity and capability checks. Reject messages invalid for the current protocol state.
5. Keep immutable-by-default semantics for shared state, while making mutation explicit and efficient for uniquely owned or region-scoped data. Measure persistent data structure overhead before adopting it everywhere.
6. Specify backend-neutral semantics first; then test native, WASM/browser and any future target for equivalent observable behavior.
7. Keep foreign-language interop explicit: generated bindings must state ownership, lifetime, error mapping, thread/worker rules and capability grants.

## Suite-wide ownership

- Heaven owns language semantics, type/effect/capability system, compiler, MIR, proofs and runtime contracts.
- River owns scheduling, supervision, task lifecycle, mailboxes, cancellation, backpressure and distributed worker orchestration.
- Hab owns general web application composition, routing, rendering, reactivity, streaming and web-facing security boundaries.
- Studio is a Hab application for editing, REPL, build/test, diagnostics, proofs, debugging, process/resource management and profiling.
- The package/build toolchain is shared infrastructure; it must not become a second source of truth for compiler semantics.

## Implementation order

### P0 — correctness and security foundations
- Typed task/actor lifecycle and bounded mailbox contracts in River.
- Capability-scoped Web APIs and safe HTML rendering in Hab.
- Secure Studio frame/session channels; no privileged commands on shared same-origin BroadcastChannel.
- Bounded parsers, serializers and memory provenance for all untrusted boundaries.
- Exhaustive state machines and actionable diagnostics.

### P1 — FAST/GREEN instrumentation and runtime
- Per-task CPU/fuel/allocations/bytes copied/I/O/queue wait metrics.
- Scheduler throughput and p50/p95/p99 latency, fairness, cancellation latency and memory per task.
- Bounded worker pool, work stealing only after deterministic scheduling and cancellation semantics are specified.
- Measure idle CPU, wakeups and timer precision; optimize idle behavior without delaying deadlines.
- Separate instrumentation runs from timing runs to quantify observer overhead.

### P2 — cohesive developer experience
- Unified CLI, package manifest/lockfile, content-addressed cache.
- Incremental build and watch with cancellation and stale-result rejection.
- First-class REPL and integrated test/build/proof workflows in Studio.
- Reproducible self-contained deployment artifacts.

### P3 — ecosystem and distribution
- Typed FFI and generated bindings.
- Capability-secured node discovery, authenticated peer lifecycle, drain/migration.
- Package distribution over content-addressed storage; P2P transport is a transport, not a trust root.

## Benchmark expansion: fair cross-language matrix

The current campaign #135 measured Heaven, C, C++, Rust, Zig, Go, Java and Node.js. Bun, Elixir and Gleam are not in that campaign.

Add these runtimes in separate, clearly labelled tracks:
- Bun (JavaScript/TypeScript runtime; include version and engine build).
- Elixir/OTP (report OTP and Elixir versions, JIT/BEAM settings).
- Gleam on Erlang/OTP and Gleam on JavaScript as separate targets.

Never compare unlike execution models as if they were the same:
- Native compiled microbenchmarks: Heaven/QBE/native, C, C++, Rust, Zig, Go.
- Managed/JIT runtimes: Java, Node.js, Bun, Elixir/BEAM, Gleam/BEAM.
- Browser/WASM: Heaven WASM, Gleam JS/WASM-compatible paths, JavaScript runtimes and browser engines, with browser and server results kept separate.
- End-to-end services: identical HTTP/WebSocket workload, concurrency, payload, TLS, limits, warmup and correctness assertions.

For every fixture record exact algorithm, input, output hash, source, flags, compiler/runtime version, host/OS/kernel, CPU topology, warmup, sample count and raw samples. Report median and p95/p99, confidence intervals, CPU time, peak memory (whole process tree where possible), allocations, bytes copied, binary size, startup and energy only when directly measurable. Use paired/counterbalanced runs on the same host. Do not merge vendor benchmark numbers into Heaven's dataset.

## References

- Bun documentation: https://bun.com/docs
- Bun runtime: https://bun.com/docs/runtime
- Bun bundler and watch mode: https://bun.com/docs/bundler
- Elixir Supervisor: https://hexdocs.pm/elixir/Supervisor.html
- Elixir Task.Supervisor: https://hexdocs.pm/elixir/Task.Supervisor.html
- Elixir PartitionSupervisor: https://hexdocs.pm/elixir/PartitionSupervisor.html
- Phoenix PubSub: https://hexdocs.pm/phoenix_pubsub/Phoenix.PubSub.html
- Gleam FAQ: https://gleam.run/frequently-asked-questions/
- Gleam language: https://gleam.run/

## Acceptance rule

A proposal becomes implemented only with code, tests, documentation and an exact CI result. A performance claim additionally requires a reproducible A/B result with raw data and uncertainty. No feature is considered secure solely because it has a type: authorization, resource bounds, isolation and protocol validation remain explicit.
