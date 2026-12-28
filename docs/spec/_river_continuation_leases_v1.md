# River continuation leases v1

## Scope

This document specifies the scheduler contract for associating a preempted
task with a continuation already captured by the execution runtime. It does not
specify machine-context capture or a complete preemptive runtime.

## Identity and capture

A continuation lease contains:
- the stable task identity;
- an opaque runtime-owned continuation identity;
- a monotonically increasing per-task generation.

Registration is allowed only for a running task, with a nonzero continuation
identity and no existing task continuation. Registration transitions the task
to `preempted`. The scheduler does not capture, own, serialize or inspect the
continuation itself.

## Restore before requeue

A preempted task is not selectable. The preferred API is
`restoreAndRequeueContinuation(task, token, context, restore)`:

1. Validate task identity, continuation identity, generation and preempted state.
2. Invoke the runtime-owned restoration callback.
3. If restoration fails, preserve the preempted state and continuation handle.
4. Only after successful restoration, consume the handle and transition to ready.

The callback must restore transactionally, must not re-enter the scheduler and
must execute under the runtime coordinator's serialization discipline. No
fallible operation may occur between successful restoration and the state
transition.

The lower-level `requeueRestoredContinuation` remains an assertion boundary:
its caller is responsible for having completed restoration before invoking it.

## Wait and lifecycle interaction

A task with an outstanding continuation lease cannot be finished or cancelled
through the ordinary lifecycle operations. Those operations return
`ContinuationOutstanding` without changing task state or invalidating the
lease. The runtime owner must first restore the continuation and then perform
the terminal transition, or use a future explicit release operation that
destroys the runtime-owned continuation before changing task state. This
prevents silently orphaning an opaque runtime handle.

## Wait and lifecycle interaction

Event waits and continuation leases are distinct state machines. A wait key
cannot restore a continuation, and a continuation token cannot resolve an
event wait. Task termination and cancellation must invalidate any outstanding
wait registration. Runtime coordination serializes these transitions.

## Explicit nonclaims

This contract does not capture native registers, stack segments, native frames
or OS thread state. It does not establish that the current evaluator can
capture and restore arbitrary execution contexts. It does not prove scheduler
fairness, preemption latency or distributed continuation migration.

## Required tests

- Reject registration for non-running tasks and invalid continuation IDs.
- Reject duplicate registration and generation overflow.
- Keep preempted tasks unselectable.
- Reject stale, forged and cross-task tokens.
- Preserve the lease and preempted state when restoration fails.
- Consume the lease exactly once after successful restoration.
- Reject attempts to restore or requeue a consumed lease.
