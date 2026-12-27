# Preemptive multitasking, continuations and QTT

**Status**: architecture decision and implementation plan; not an implementation claim.
**Scope**: local runtime first. Native parallel workers and distribution are later stages.

## Executive decision

Heaven's target is **safepoint-preemptive, continuation-backed multitasking**.

A task can be in one of four operational situations:

- `ready`: eligible to run;
- `running`: currently executing;
- `blocked`: waiting for an event/resource and parked with its continuation;
- `preempted`: in the target design, runnable again only when it owns a resumable continuation. The current scheduler does not populate this state on budget exhaustion; it cancels the task when no resumable continuation exists.

A blocked task is not a preempted task. A preempted task is not restarted from its entry point. Both preserve a resumable execution state, but only a blocked task waits for an external readiness condition.

The first implementation target is bounded preemption at compiler/runtime safepoints, not arbitrary interruption of any native instruction. This distinction keeps the implementation portable across the interpreter, QBE and WebAssembly and avoids pretending that a fuel counter alone captures a stack.

## Why this is currently blocked

The repository contains useful pieces, but they are not yet one working mechanism:

1. `src/runtime/scheduler/scheduler.zig` currently selects a ready task by priority or deadline. It does not execute, suspend or resume continuations.
2. `src/runtime/scheduler/task.zig` already has `blocked` and `preempted` states and budget fields, but its execution payload is still opaque integer IDs (`body_fn`, `current_state`, `pending_state`).
3. `src/core/continuation.zig` implements prompt/capture data structures and symbolic frame stacks. Its comments explicitly leave real evaluator integration and scheduler integration incomplete.
4. `engine_expr.zig` has `SuspendRequested`, `pending_capture` and a cooperative scheduler path. Budget exhaustion can suspend an evaluation, but restarting with a larger budget is not continuation resumption.
5. `docs/spec/_continuations.md` records one-shot prompts and throws, but the captured environment/frames are not yet a verified, evaluator-owned resumable machine state.
6. `src/core/types.zig` still contains a stub `DependentChecker`. The existence of QTT syntax or a `linear` annotation is not proof that ownership is statically enforced throughout the compiler.

Consequently, the current scheduler is a selection skeleton plus cooperative yield/budget machinery, not a preemptive continuation scheduler.

### Prototype capture semantics audit (2026-12-27)

The current symbolic implementation is deliberately weaker than the target above:

- `captureCont` copies the selected frame slice, retains each referenced `Env`, and leaves the source `CaptureStack` unchanged.
- `throwCont` accepts `*const Continuation`; it restores a copy and does not mark the continuation consumed.
- The nested-continuation tests explicitly restore two snapshots in sequence, demonstrating repeatable restoration in this model.
- Frame arguments are not stored as evaluated values; the comments state that they may be re-evaluated. Effects and allocation replay are therefore not controlled.

This is a symbolic snapshot/restore experiment, not a safe multi-shot continuation and not a one-shot continuation. In particular, retaining `Env` references is not equivalent to transferring QTT multiplicity-1 ownership. It must not be used to resume a task that owns linear resources or to claim preemption.

The implementation gate is now explicit: either make capture consume the source segment and make resume consume/invalidate the continuation, or introduce a separate typed multi-shot clone operation restricted to duplicable (`ω`) state. The latter must account for effect replay and shared mutable state. Tests must cover double resume rejection, cancellation/drop cleanup, exact ownership transfer, and evaluator-level differential traces before the scheduler may rely on the primitive.

## Execution model

### Continuation representation

Use an explicit, compact continuation frame sequence. Each frame must contain only the data required to resume:

- code/expression program counter or stable Core/MIR node handle;
- frame kind and resume phase;
- environment/store handles with explicit lifetime guarantees;
- already evaluated operands and argument progress;
- active prompt/handler identity;
- resource ownership metadata required by cleanup.

Do not store raw pointers into growable pools across suspension. Store stable handles or pin/segment ownership. A resumed continuation must not observe a reallocated or reclaimed environment.

The first version is one-shot. Capturing transfers ownership of the captured frame segment to the continuation; resuming consumes it. A continuation must be resumed at most once or explicitly cancelled/dropped. Multi-shot cloning is a separate, effectful operation and is not part of the initial scheduler.

### Safepoints and preemption

Insert a poll at well-defined evaluator and generated-code boundaries:

- evaluator loop / function-call boundaries;
- loop back-edges;
- allocation slow paths;
- explicit `yield`, blocking operations and effect-handler boundaries.

At a poll, the runtime checks cancellation, CPU/fuel budget and scheduler requests. If a budget expires, it captures or already owns the current continuation, marks the task `preempted`, and returns to the scheduler. The scheduler may then run another ready task.

QBE and WASM backends must emit equivalent poll semantics at corresponding MIR safepoints. Differential tests must compare observable results and suspension/resumption traces, not just final values.

No preemption is promised inside an opaque foreign call or a non-interruptible runtime critical section. Such regions must be bounded, declared, or rejected when they violate the configured latency contract.

## QTT and memory ownership

QTT governs resource use and lifetime. It does **not** choose priorities, deadlines, CPU quanta or energy budgets.

### Initial ownership rules

- Multiplicity `0`: erased proof/type information; never retained in runtime continuation frames.
- Multiplicity `1`: unique ownership. Capturing a frame transfers its linear resources into the continuation. Resuming transfers them back to the evaluator. Cancelling/dropping the continuation destroys them exactly once.
- Multiplicity `ω`: shared/reusable values. A continuation may retain a reference only through a defined shared ownership mechanism; mutable sharing requires synchronization or uniqueness recovery.

A blocked task retains the resources needed to resume, but must release transient worker-local resources. A preempted task retains its continuation-owned state. A finished or cancelled task must release all remaining linear resources.

### Store and environment constraints

The current Store uses IDs into pools. IDs are safer than raw pointers only while the referenced nodes remain alive and are not recycled. Before claiming QTT-safe continuation capture, implement and test one of:

1. stable, non-moving segments with explicit roots and reclamation; or
2. generational handles with liveness checks and pin/retain counts; or
3. ownership transfer of immutable Store segments into continuation-owned regions.

The selected design must prevent use-after-free, stale-ID aliasing and accidental retention of an entire Store. Arena reset is forbidden while any live continuation can reference that arena.

### Runtime budgets are separate

Keep these dimensions in the runtime cost model, not in QTT multiplicities:

- CPU/fuel quantum;
- wall-clock deadline;
- memory quota;
- optional energy estimate/quota.

A scheduler policy may use these values. The type checker must not conflate them with `0/1/ω`.

## Implementation sequence

### P0 — Make the existing boundary honest

- Reconcile `_continuations.md` and `_concurrency.md` with actual code.
- Add tests proving that budget exhaustion does not claim to resume a continuation.
- Keep the scheduler's `blocked` and `preempted` states distinct.

### P1 — Evaluator-owned resumable machine

- Replace the symbolic-only capture path with an evaluator-owned frame stack.
- Capture the exact resume phase and evaluated operands; do not re-evaluate effectful arguments.
- Add one-shot ownership transfer and explicit cancellation/drop.
- Prove nested prompts and nested handlers preserve the correct delimiter.
- Test effectful expressions before and after a suspension point.

### P2 — Local continuation scheduler

- Queue ready and preempted tasks; park blocked tasks by wait key/event.
- Resume a continuation exactly where it suspended.
- Add deterministic round-robin first, then priority/EDF policies.
- Test fairness, no duplicate execution, no lost wakeups, cancellation and cleanup.

### P3 — QTT integration

- Replace the dependent-type stub with a real, independently tested multiplicity checker before relying on QTT for memory safety.
- Track linear resources through capture, enqueue, resume, return, cancellation and failure.
- Add negative tests for double resume, double drop, use-after-transfer and arena reset while rooted.
- Add MIR ownership/drop/reuse annotations only after the checker and runtime invariants agree.

### P4 — Backend safepoints

- Define a backend-neutral MIR safepoint operation.
- Emit it in QBE and WASM at semantically equivalent boundaries.
- Run differential tests across interpreter/QBE/WASM, including forced preemption at every eligible safepoint.

### P5 — Parallel workers

Only after P1-P4 are stable: worker-local run queues, work stealing, synchronization and cross-worker continuation transfer. Distribution and multi-shot continuations remain later work.

## Acceptance criteria

The term **preemptive** may be used for a backend only when all of the following hold:

1. A CPU-bound task with no explicit `yield` is suspended at compiler/runtime safepoints within a documented bound.
2. Another ready task makes progress while the first is suspended.
3. The first task resumes at the exact next semantic step, without replaying prior side effects.
4. Blocking waits do not occupy a worker and wakeups cannot be lost.
5. Linear resources are consumed/dropped exactly once on normal return, preemption, blocking, cancellation and failure.
6. Interpreter, QBE and WASM agree on observable traces for the supported subset.
7. Benchmarks report throughput, scheduling latency, memory retained per suspended task and allocation count.

Until these criteria pass, describe the feature as cooperative scheduling or a preemptive-scheduling prototype, not a production preemptive runtime.

## Green & Fast constraints

- Prefer stackless, compact frame records over copying native stacks.
- Avoid allocating a fresh heap object at every poll; use task-owned frame segments or reusable slabs.
- Keep the hot scheduling path allocation-free after queue capacity is established.
- Use integer handles, compact enums and bounded metadata in hot structures.
- Measure capture cost, resume cost, scheduler overhead, retained bytes/task and tail latency.
- Do not introduce a tracing GC to solve continuation lifetime. Ownership must remain explicit and compatible with QTT.
- Keep source syntax infix-first; this runtime design does not dictate prefix surface syntax.
