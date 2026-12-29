# Distributed resource telemetry and adaptive scheduling

**Status:** architecture contract and staged implementation plan. Cross-node adaptive placement and migration are not yet claimed as implemented.

## 1. Purpose

Measurement is a native Heaven language/runtime capability, not merely an external benchmark harness or dashboard. The runtime must use trustworthy, scoped observations to make explainable decisions about admission, concurrency and placement across heterogeneous nodes.

Target feedback loop: observe → validate → estimate → admit → place → execute → observe outcome → update.

The loop is subordinate to program semantics, QTT ownership, capabilities, cancellation and declared resource budgets. Optimization may change where and when work executes only where program semantics permit it.

## 2. Architectural boundary

- Heaven language/Core: typed metric values, resource budgets, instrumentation scopes, effect/capability declarations and placement contracts.
- Runtime/River: task accounting, local aggregation, node advertisements, placement, migration protocol and feedback control.
- OS/hardware adapters: collect host and device counters with explicit scope and limitations.
- HDE/Profiler/Resources Manager: consume the same versioned contracts; they are clients, not the scheduling authority.
- Benchmark harness: calibrates and compares policies. It is not the production scheduler and is not required for runtime correctness.

A local process, actor, task, continuation, node and hardware package are different scopes. Their identities and measurements must not be conflated.

## 3. Typed measurement envelope

Every measurement carries a typed value or unavailable state, metric name, unit, scope, source/provider version, collection method, timestamp and clock domain, sampling window, quality/confidence, availability reason and provenance.

Required scopes: task, actor, process, runtime, node, device and hardware domain. Methods distinguish exact counters, sampled values, estimates, aggregates and externally reported values. Availability distinguishes unsupported, permission denied, temporarily unavailable, collection failed, stale, invalid and available.

Unknown is not zero. Host-wide CPU frequency, temperature, load average and package energy are not attributed to an individual task. Monotonic timestamps from different nodes cannot establish cross-node causal order.

### Metric families

| Family | Examples | Scope constraint |
|---|---|---|
| CPU | user/system time, utilization, runnable delay, queue depth | task attribution only with provider support |
| Memory | current/peak working set, pressure, live bytes, allocation/copy counters | distinguish logical live bytes, allocator reservation and OS RSS |
| Scheduling | ready wait, service time, wakeups, context switches, migrations | identify task and scheduler instance |
| Network | bytes, RTT, loss, retransmits, queue depth, bandwidth estimate | distinguish interface, connection and task |
| Storage | bytes, IOPS, latency, queue depth, errors | distinguish device and operation |
| Energy | joules, power estimate, energy/useful-work | hardware domain and attribution method mandatory |
| Thermal/power | zone temperature, frequency, governor, throttling, power cap | host/device-wide context unless finer attribution exists |
| Health | availability, failures, pressure, capacity reservations | freshness and failure-domain metadata mandatory |

## 4. Native instrumentation API

The eventual Heaven surface provides typed, composable primitives for counters, gauges, histograms, distributions, traces/spans, instrumentation scopes, sampling policies, resource budgets, explicit export capabilities, task-local/node-local context and scheduler decision explanations.

Instrumentation is bounded and non-interfering: bounded ring buffers and aggregation windows, backpressure, explicit drop counters, bounded cardinality, configurable sampling/retention, no unbounded per-task labels, no hidden network access, and no failure of user evaluation because an optional sink is unavailable. Its overhead is measured separately.

The compiler/runtime may elide optional instrumentation or select lower-overhead profiles where policy permits, while retaining semantic resource guards required for correctness.

## 5. Node capacity advertisement

Each node periodically advertises a signed, versioned capacity snapshot containing authenticated node incarnation; execution profiles, ISA/backend/runtime versions and capabilities; available CPU and queue/service-time estimates; memory availability/pressure and reservations; network topology/latency/bandwidth and locality; thermal/power headroom and throttling where available; current reservations, health, failure domain and trust policy; timestamps, freshness, uncertainty and provider provenance.

An advertisement is an estimate, not a reservation. The scheduler obtains a lease/reservation or performs admission control before assigning work that requires guaranteed resources. Stale or unverifiable advertisements are excluded or conservatively discounted.

## 6. Placement model

A task declares or infers a resource demand vector and constraints: CPU, memory, network, storage, latency, energy, capabilities and locality.

Candidate selection proceeds in this order:

1. Semantic and target compatibility.
2. Capability, trust and data-access authorization.
3. Hard resource budgets and available reservations.
4. Locality and transfer cost.
5. Estimated queueing/service time and tail-latency objective.
6. Memory pressure and capacity headroom.
7. Thermal throttling and power constraints.
8. Fairness, priority and failure-domain diversity.

Hard constraints are filters, not weighted preferences. Soft objectives are policy-specific, versioned and explainable. Temperature is never a capacity score by itself: interpret it with sensor type, throttling, frequency, workload and confidence. The coolest node is not automatically the best node.

### Stability and anti-oscillation

Use smoothing and confidence-aware estimates, minimum dwell time, migration cooldown, hysteresis, bounded migration rate and transfer budgets, admission control, reservation leases, and safe fallback when telemetry is stale, contradictory or unavailable. A single noisy sample must not trigger migration.

### Migration safety

Migration is permitted only when the runtime can transfer the continuation and all owned resources safely. It requires a valid resumable continuation at a defined safe point; one-shot ownership transfer consistent with QTT; serialization and transport of continuation state and required capabilities; destination admission before source release; timeout, duplicate and partial-transfer handling; explicit effect/delivery semantics; and rollback or source retention until destination acceptance.

Sending a task record or actor identity is not task migration. R1 continuation work and QTT ownership are prerequisites.

## 7. Control loop and safety separation

Separate observation, accounting, admission/enforcement, policy and execution. Failure or forgery in telemetry must not violate memory safety, ownership, capability boundaries or program results. When optimization policy fails, fall back safely. When a hard budget cannot be measured or enforced, report the limitation.

Record decision traces with candidate set, input snapshot IDs, stale-data exclusions, hard constraints, score components, policy version, chosen action and outcome. Exclude sensitive labels and payloads by default.

## 8. Security and privacy

Authenticate node identity/incarnation and authorize subscriptions/exports independently. Validate schema, ranges, units, timestamps, sequence and freshness. Protect against replay, forged capacity, Sybil nodes and metric poisoning. Remote telemetry is not proof of node trustworthiness. Apply least privilege, explicit export capabilities, retention limits and data minimization. Keep observation permission separate from execution/control permission. Bound messages, queues, subscriptions, cardinality and decoding cost.

## 9. Learning and policy improvement

Heaven may learn from historical node/workload outcomes and competitor systems, but observations, predictions, hypotheses and formal guarantees remain distinct. Learned models propose scores and never bypass hard constraints. Datasets record provenance and hardware/software profiles. Offline replay and deterministic simulation precede live rollout. Policy changes are versioned, reversible and compared with a static baseline. Exploration is budgeted and cannot violate user limits. No learned update changes language semantics or the trusted kernel.

Research includes Erlang/OTP scheduling and supervision, Pony capabilities/actors, Go scheduling, OS schedulers, Kubernetes resource placement and distributed dataflow systems. Each inspiration must be version-specific, evidence-backed and adapted to Heaven rather than copied wholesale.

## 10. Validation and benchmarks

Build a deterministic multi-node simulator before enabling adaptive production placement. Model heterogeneous CPU/memory/network nodes, stale/missing sensors, thermal throttling, DVFS, noisy load, node failures, partitions and malicious advertisements.

Workloads include CPU-bound, memory-bandwidth-bound, allocation/retention-heavy, network-bound, data-locality-sensitive, latency-sensitive actor/message, streaming/backpressure, thermal-constrained and eventually continuation-migration workloads.

Compare static placement, queue-length heuristics, resource-vector policies and adaptive policies. Report makespan, throughput, p50/p95/p99 latency, fairness, queueing, energy per useful work, migrations, transfer bytes, throttling and instrumentation overhead. Preserve raw samples and seeds. Stratify hardware/runtime profiles.

Test missing/stale/contradictory/forged telemetry, clock skew, reordered/replayed samples, reservation races, lease expiry, anti-oscillation under noise, fairness/starvation, migration failure/rollback, QTT ownership and continuation one-shot invariants, and semantic equivalence with instrumentation enabled/disabled except explicitly declared resource-limit outcomes.

## 11. Implementation sequence

- T0: consolidate this contract with runtime telemetry, HDE, resource-aware streams, preemptive continuations/QTT and River scheduling specifications.
- T1: local typed telemetry and deterministic fake provider, preserving current bounded/no-allocation constraints.
- T2: bounded counters/histograms/traces for scheduler, actors and continuations, including overhead/drop accounting.
- T3: task attribution and budgets; explicit unavailable states where providers cannot attribute.
- T4: node snapshots, authenticated advertisements, freshness and capability negotiation.
- T5: deterministic placement simulator with explainable policy comparisons and noise/failure injection.
- T6: local adaptive concurrency/admission with hysteresis and rollback.
- T7: distributed placement and reservations, without arbitrary continuation migration.
- T8: continuation migration only after R1, QTT ownership and effect semantics satisfy the contract.
- T9: Heaven-native instrumentation and policy code, replacing Zig bootstrap components with differential tests.

Every phase requires code, tests, measured overhead, documentation and an explicit maturity statement. Documentation alone does not complete a phase.

## 12. Current baseline and non-claims

The existing runtime telemetry specification describes Engine/Store counters and a bounded WASM telemetry buffer. It does not claim host RSS/CPU sampling or a complete profiler. Local scheduler wait registration does not make the scheduler a distributed multi-worker scheduler. The R1 continuation contract is not yet a completed migration mechanism.

This document specifies the integration target and staged work. It does not claim node telemetry exchange, adaptive distributed load balancing or safe cross-node continuation migration are implemented.