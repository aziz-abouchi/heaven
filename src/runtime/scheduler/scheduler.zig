const std = @import("std");
const scheduler_task = @import("scheduler_task");

const Task = scheduler_task.Task;
const TaskState = scheduler_task.TaskState;
const TaskId = scheduler_task.TaskId;
const WaitKey = scheduler_task.WaitKey;
const WaitResolution = scheduler_task.WaitResolution;

const Policy = @import("policy.zig").Policy;

pub const Scheduler = struct {
    allocator: std.mem.Allocator,
    tasks: std.ArrayListUnmanaged(Task),
    policy: Policy = .priority,
    now_ns: u64 = 0,
    /// Scan origin for priority/EDF tie rotation; FIFO policies start at zero.
    cursor: usize = 0,

    pub fn init(allocator: std.mem.Allocator) Scheduler {
        return .{
            .allocator = allocator,
            .tasks = .{},
        };
    }

    pub fn deinit(self: *Scheduler) void {
        self.tasks.deinit(self.allocator);
    }

    pub const AddError = error{ DuplicateTaskId, DuplicateLiveActorTask };

    /// TaskId is the scheduler's stable logical identity. Actor wakeup also
    /// assumes at most one non-terminal task per actor. Enforce both invariants
    /// before append, so rejection leaves scheduler storage untouched.
    ///
    /// The current coordinator is serialized, so this check needs no lock.
    /// It is O(n); indexed lookup belongs with the future worker-safe scheduler.
    pub fn add(self: *Scheduler, task: Task) (AddError || std.mem.Allocator.Error)!void {
        for (self.tasks.items) |existing| {
            if (existing.id == task.id) return AddError.DuplicateTaskId;
            if (task.actor_id) |actor_id| {
                const existing_actor_id = existing.actor_id orelse continue;
                if (existing_actor_id != actor_id) continue;
                if (existing.state == .finished or existing.state == .cancelled) continue;
                if (task.state == .finished or task.state == .cancelled) continue;
                return AddError.DuplicateLiveActorTask;
            }
        }
        try self.tasks.append(self.allocator, task);
    }

    pub const ClockError = error{TimeOverflow};
    pub const CpuAccountingError = error{ InvalidTaskIndex, TimeOverflow };
    pub const CpuCharge = enum {
        /// No CPU budget was configured; usage is still accumulated.
        unbudgeted,
        /// Cumulative usage remains below the configured allowance.
        within_budget,
        /// Cumulative usage reached or exceeded the configured allowance.
        exhausted,
    };

    /// Charge measured CPU time to a task.
    ///
    /// This method only accounts for elapsed CPU time. In particular, it does
    /// not change Task.state: an exhausted budget is not a captured
    /// continuation and must never be treated as a resumable preemption.
    /// The caller supplies measured task CPU time, not wall-clock delay.
    /// Overflow and invalid indices leave task accounting unchanged.
    pub fn chargeCpu(self: *Scheduler, task_index: usize, elapsed_ns: u64) CpuAccountingError!CpuCharge {
        const task = self.taskAt(task_index) orelse return CpuAccountingError.InvalidTaskIndex;
        const consumed = std.math.add(u64, task.cpu_consumed_ns, elapsed_ns) catch
            return CpuAccountingError.TimeOverflow;
        task.cpu_consumed_ns = consumed;

        const budget = task.cpu_budget_ns orelse return .unbudgeted;
        return if (consumed >= budget) .exhausted else .within_budget;
    }

    /// Advances the monotonic scheduler clock without allowing wraparound.
    /// On overflow, the clock is left unchanged.
    pub fn tick(self: *Scheduler, delta_ns: u64) ClockError!void {
        const next_time = std.math.add(u64, self.now_ns, delta_ns) catch
            return ClockError.TimeOverflow;
        self.now_ns = next_time;
    }

    /// Returns the selected task's stable array index, not a pointer.
    /// Task entries are append-only, so the index survives append reallocations.
    pub fn next(self: *Scheduler) ?usize {
        const items = self.tasks.items;
        if (items.len == 0) return null;

        // FIFO and the not-yet-implemented energy policy use stable
        // insertion order. Priority and EDF rotate equal-ranked candidates.
        const rotates_ties = self.policy == .priority or self.policy == .edf;
        const scan_start = if (rotates_ties) self.cursor % items.len else 0;
        var best_index: ?usize = null;

        var index = scan_start;
        for (0..items.len) |_| {
            const scanned_index = index;
            // Advance on every iteration, including non-ready entries.
            // Keeping this before the readiness check prevents a blocked or
            // preempted task at the cursor from stalling the whole scheduler.
            index += 1;
            if (index == items.len) index = 0;

            const task = &items[scanned_index];
            if (task.state != .ready) continue;

            if (best_index == null) {
                best_index = scanned_index;
                continue;
            }

            const best = &items[best_index.?];
            switch (self.policy) {
                .edf => {
                    const best_deadline = best.deadline_ns orelse std.math.maxInt(u64);
                    const task_deadline = task.deadline_ns orelse std.math.maxInt(u64);
                    if (task_deadline < best_deadline) best_index = scanned_index;
                },
                .priority => {
                    if (task.priority < best.priority) best_index = scanned_index;
                },
                .fifo, .energy_aware => {},
            }
        }

        const selected = best_index orelse return null;
        if (rotates_ties) {
            self.cursor = if (selected + 1 == items.len) 0 else selected + 1;
        }
        return selected;
    }

    pub const StartError = error{ InvalidTaskIndex, NotReady };

    /// Transition a selected ready task to running before invoking its body.
    pub fn start(self: *Scheduler, task_index: usize) StartError!void {
        const task = self.taskAt(task_index) orelse return error.InvalidTaskIndex;
        if (task.state != .ready) return error.NotReady;
        task.state = .running;
    }

    pub const ContinuationToken = struct {
        task_id: TaskId,
        continuation_id: scheduler_task.ContinuationId,
        generation: u64,
    };

    pub const CaptureContinuationError = error{
        InvalidTaskIndex,
        InvalidContinuationId,
        TaskNotRunning,
        TaskAlreadyHasContinuation,
        GenerationOverflow,
    };

    /// Register a continuation already captured by the evaluator. This binds
    /// scheduler identity to a runtime-owned handle; it does not capture state.
    pub fn registerCapturedContinuation(
        self: *Scheduler,
        task_index: usize,
        continuation_id: scheduler_task.ContinuationId,
    ) CaptureContinuationError!ContinuationToken {
        const task = self.taskAt(task_index) orelse return error.InvalidTaskIndex;
        if (continuation_id == 0) return error.InvalidContinuationId;
        if (task.state != .running) return error.TaskNotRunning;
        if (task.continuation_id != null) return error.TaskAlreadyHasContinuation;
        const generation = std.math.add(u64, task.continuation_generation, 1) catch
            return error.GenerationOverflow;
        task.continuation_generation = generation;
        task.continuation_id = continuation_id;
        task.state = .preempted;
        return .{ .task_id = task.id, .continuation_id = continuation_id, .generation = generation };
    }

    pub const ContinuationLeaseError = error{
        InvalidTaskIndex,
        TaskNotPreempted,
        StaleContinuation,
    };
    /// Compatibility alias for callers using the original requeue-specific name.
    /// New code should use ContinuationLeaseError, which also covers release validation.
    pub const RequeueContinuationError = ContinuationLeaseError;

    pub const RestoreContinuationFn = *const fn (
        context: *anyopaque,
        continuation_id: scheduler_task.ContinuationId,
    ) anyerror!void;

    /// Restore the runtime-owned continuation before making its task runnable.
    /// A failed restoration preserves the preempted state and lease identity.
    /// The runtime coordinator must serialize this operation with task events.
    pub fn restoreAndRequeueContinuation(
        self: *Scheduler,
        task_index: usize,
        token: ContinuationToken,
        context: *anyopaque,
        restore: RestoreContinuationFn,
    ) anyerror!void {
        const task = self.taskAt(task_index) orelse return ContinuationLeaseError.InvalidTaskIndex;
        if (task.state != .preempted) return ContinuationLeaseError.TaskNotPreempted;
        if (task.id != token.task_id or task.continuation_id == null or
            task.continuation_id.? != token.continuation_id or
            task.continuation_generation != token.generation)
            return ContinuationLeaseError.StaleContinuation;

        try restore(context, token.continuation_id);
        task.continuation_id = null;
        task.state = .ready;
    }

    /// Lower-level assertion boundary for callers that restored the context
    /// before entering the scheduler. Runtime integrations should prefer the
    /// callback-based restoreAndRequeueContinuation method.
    pub fn requeueRestoredContinuation(
        self: *Scheduler,
        task_index: usize,
        token: ContinuationToken,
    ) ContinuationLeaseError!void {
        const task = self.taskAt(task_index) orelse return error.InvalidTaskIndex;
        if (task.state != .preempted) return error.TaskNotPreempted;
        if (task.id != token.task_id or task.continuation_id == null or
            task.continuation_id.? != token.continuation_id or
            task.continuation_generation != token.generation)
            return error.StaleContinuation;
        task.continuation_id = null;
        task.state = .ready;
    }

    pub const DestroyContinuationFn = *const fn (
        context: *anyopaque,
        continuation_id: scheduler_task.ContinuationId,
    ) anyerror!void;

    /// Destroy a captured runtime continuation before allowing task termination.
    /// A failed destroy leaves both the preempted state and lease token intact.
    pub fn releaseContinuation(
        self: *Scheduler,
        task_index: usize,
        token: ContinuationToken,
        context: *anyopaque,
        destroy: DestroyContinuationFn,
    ) anyerror!void {
        const task = self.taskAt(task_index) orelse return ContinuationLeaseError.InvalidTaskIndex;
        if (task.state != .preempted) return ContinuationLeaseError.TaskNotPreempted;
        if (task.id != token.task_id or task.continuation_id == null or
            task.continuation_id.? != token.continuation_id or
            task.continuation_generation != token.generation)
            return ContinuationLeaseError.StaleContinuation;

        try destroy(context, token.continuation_id);
        task.continuation_id = null;
    }

    pub const WaitError = error{ InvalidTaskIndex, TaskNotWaitable, GenerationExhausted, TimeOverflow };

    /// Register a wait and block the task in one scheduler-owned transition.
    /// The source should be armed for source_id first; its callback must enqueue
    /// readiness to the serialized coordinator until this key is available.
    /// If a later arming step fails, abortWait restores the prior task state.
    pub fn beginWait(self: *Scheduler, task_index: usize, source_id: u64) WaitError!WaitKey {
        const task = self.taskAt(task_index) orelse return WaitError.InvalidTaskIndex;
        if (task.state != .ready and task.state != .running) return WaitError.TaskNotWaitable;
        if (task.active_wait != null) return WaitError.TaskNotWaitable;

        const generation = std.math.add(u64, task.wait_generation, 1) catch
            return WaitError.GenerationExhausted;
        const key: WaitKey = .{
            .task_index = task_index,
            .task_id = task.id,
            .source_id = source_id,
            .generation = generation,
        };
        task.wait_generation = generation;
        task.wait_previous_state = task.state;
        task.active_wait = key;
        task.wait_deadline_ns = null;
        task.state = .blocked;
        return key;
    }


    /// Register a wait that expires at an absolute monotonic deadline.
    /// Deadline overflow is rejected before the task state is changed.
    pub fn beginTimedWait(self: *Scheduler, task_index: usize, source_id: u64, timeout_ns: u64) WaitError!WaitKey {
        const deadline = std.math.add(u64, self.now_ns, timeout_ns) catch
            return WaitError.TimeOverflow;
        const key = try self.beginWait(task_index, source_id);
        self.taskAt(task_index).?.wait_deadline_ns = deadline;
        return key;
    }

    pub const WaitResolutionError = error{
        TaskNotFound,
        StaleWait,
        InvalidWaitKey,
        WaitAlreadyResolved,
    };

    pub const CancelWaitOutcome = enum {
        cancelled,
        already_cancelled,
    };

    /// Resolve a wait through its stable append-only task slot. Keeping the
    /// slot in the key avoids an O(number of tasks) scan on every event wake.
    fn taskForWait(self: *Scheduler, key: WaitKey) WaitResolutionError!*Task {
        const task = self.taskAt(key.task_index) orelse return WaitResolutionError.TaskNotFound;
        if (task.id != key.task_id) return WaitResolutionError.StaleWait;
        return task;
    }


    /// Expire all timed waits whose monotonic deadline has been reached.
    /// This is a deterministic scheduler operation; the runtime coordinator
    /// must advance tick() from its monotonic clock and call this while serialized
    /// with wake/cancel events. Each wait has exactly one winning resolution.
    pub fn expireTimedWaits(self: *Scheduler) usize {
        var expired: usize = 0;
        for (self.tasks.items) |*task| {
            const deadline = task.wait_deadline_ns orelse continue;
            if (task.state != .blocked or task.active_wait == null or self.now_ns < deadline) continue;
            task.active_wait = null;
            task.wait_previous_state = null;
            task.wait_deadline_ns = null;
            task.last_wait_resolution = .timed_out;
            task.state = .ready;
            expired += 1;
        }
        return expired;
    }

    /// Resolve a wait from an event source. A valid key can wake exactly once.
    /// Scheduler methods are serialized by the owning runtime coordinator;
    /// this method does not claim to be independently thread-safe.
    pub fn wakeWait(self: *Scheduler, key: WaitKey) WaitResolutionError!void {
        const task = try self.taskForWait(key);
        if (task.wait_generation != key.generation) return WaitResolutionError.StaleWait;
        const active = task.active_wait orelse return WaitResolutionError.WaitAlreadyResolved;
        if (!std.meta.eql(active, key)) return WaitResolutionError.InvalidWaitKey;
        if (task.state != .blocked) return WaitResolutionError.WaitAlreadyResolved;

        task.active_wait = null;
        task.wait_previous_state = null;
        task.wait_deadline_ns = null;
        task.last_wait_resolution = .woken;
        task.state = .ready;
    }

    /// Roll back a wait if the event source could not be armed. Late events
    /// carrying this key are rejected and cannot wake the restored task.
    pub fn abortWait(self: *Scheduler, key: WaitKey) WaitResolutionError!void {
        const task = try self.taskForWait(key);
        if (task.wait_generation != key.generation) return WaitResolutionError.StaleWait;
        const active = task.active_wait orelse return WaitResolutionError.WaitAlreadyResolved;
        if (!std.meta.eql(active, key)) return WaitResolutionError.InvalidWaitKey;
        if (task.state != .blocked) return WaitResolutionError.WaitAlreadyResolved;
        const previous = task.wait_previous_state orelse return WaitResolutionError.WaitAlreadyResolved;

        task.active_wait = null;
        task.wait_previous_state = null;
        task.wait_deadline_ns = null;
        task.last_wait_resolution = .aborted;
        task.state = previous;
    }

    /// Cancellation wins the same single-resolution race as wakeup.
    /// Repeating cancellation for the same generation is idempotent.
    pub fn cancelWait(self: *Scheduler, key: WaitKey) WaitResolutionError!CancelWaitOutcome {
        const task = try self.taskForWait(key);
        if (task.wait_generation != key.generation) return WaitResolutionError.StaleWait;
        const active = task.active_wait orelse {
            if (task.last_wait_resolution == .cancelled) return .already_cancelled;
            return WaitResolutionError.WaitAlreadyResolved;
        };
        if (!std.meta.eql(active, key)) return WaitResolutionError.InvalidWaitKey;
        if (task.state != .blocked) return WaitResolutionError.WaitAlreadyResolved;

        task.active_wait = null;
        task.wait_previous_state = null;
        task.wait_deadline_ns = null;
        task.last_wait_resolution = .cancelled;
        task.state = .cancelled;
        return .cancelled;
    }

    pub const TaskLifecycleError = error{ InvalidTaskIndex, AlreadyTerminal, ContinuationOutstanding };

    /// Complete a task and invalidate any outstanding event wait atomically
    /// with the scheduler state transition. A delayed source callback can no
    /// longer revive a task after its execution has terminated.
    pub fn finishTask(self: *Scheduler, task_index: usize) TaskLifecycleError!void {
        const task = self.taskAt(task_index) orelse return TaskLifecycleError.InvalidTaskIndex;
        if (task.state == .finished or task.state == .cancelled) return TaskLifecycleError.AlreadyTerminal;
        // A runtime-owned continuation must be restored or explicitly released
        // by its owner before terminal transition; never orphan its handle.
        if (task.continuation_id != null) return TaskLifecycleError.ContinuationOutstanding;
        if (task.active_wait != null) {
            task.active_wait = null;
            task.wait_previous_state = null;
            task.last_wait_resolution = .terminated;
        }
        task.wait_deadline_ns = null;
        task.state = .finished;
    }

    /// Cancel a task independently of cancellation of its current wait.
    /// The active wait is invalidated so late wakeups cannot make it runnable.
    pub fn cancelTask(self: *Scheduler, task_index: usize) TaskLifecycleError!void {
        const task = self.taskAt(task_index) orelse return TaskLifecycleError.InvalidTaskIndex;
        if (task.state == .finished or task.state == .cancelled) return TaskLifecycleError.AlreadyTerminal;
        // Cancellation cannot silently discard a runtime-owned continuation.
        if (task.continuation_id != null) return TaskLifecycleError.ContinuationOutstanding;
        if (task.active_wait != null) {
            task.active_wait = null;
            task.wait_previous_state = null;
            task.last_wait_resolution = .terminated;
        }
        task.wait_deadline_ns = null;
        task.state = .cancelled;
    }

    pub const WakeError = error{ InvalidTaskIndex, NotBlocked };

    /// Makes a blocked task runnable after the event it awaited has arrived.
    ///
    /// A preempted task is deliberately not accepted here: it may only become
    /// runnable after its owned execution continuation has been restored.
    /// Failed wake attempts leave the task state unchanged.
    pub fn wake(self: *Scheduler, task_index: usize) WakeError!void {
        const task = self.taskAt(task_index) orelse return WakeError.InvalidTaskIndex;
        if (task.state != .blocked) return WakeError.NotBlocked;
        if (task.active_wait != null) task.last_wait_resolution = .woken;
        task.active_wait = null; // Legacy wake invalidates any generation key.
        task.wait_previous_state = null;
        task.wait_deadline_ns = null;
        task.state = .ready;
    }
    pub const ActorWakeError = error{ ActorTaskNotFound, AmbiguousActorTasks, ActorTaskNotBlocked };

    /// Wake the unique live task associated with an actor after message admission.
    /// Terminal historical tasks are ignored so a restarted actor can own a new task.
    /// The caller performs this only after a successful mailbox enqueue.
    pub fn wakeActor(self: *Scheduler, actor_id: scheduler_task.ActorId) ActorWakeError!usize {
        var found: ?usize = null;
        for (self.tasks.items, 0..) |task, index| {
            const task_actor_id = task.actor_id orelse continue;
            if (task_actor_id != actor_id) continue;
            if (task.state == .finished or task.state == .cancelled) continue;
            if (found != null) return ActorWakeError.AmbiguousActorTasks;
            found = index;
        }
        const index = found orelse return ActorWakeError.ActorTaskNotFound;
        const task = self.taskAt(index).?;
        if (task.state != .blocked) return ActorWakeError.ActorTaskNotBlocked;
        if (task.active_wait != null) task.last_wait_resolution = .woken;
        task.active_wait = null; // Actor mailbox wake resolves a legacy wait.
        task.wait_previous_state = null;
        task.wait_deadline_ns = null;
        task.state = .ready;
        return index;
    }

    /// Reacquires a task pointer after any operation that may append tasks.
    pub fn taskAt(self: *Scheduler, index: usize) ?*Task {
        if (index >= self.tasks.items.len) return null;
        return &self.tasks.items[index];
    }
};


test "scheduler rejects duplicate task identity without mutation" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 41, .state = .ready });
    try std.testing.expectError(
        Scheduler.AddError.DuplicateTaskId,
        scheduler.add(.{ .id = 41, .state = .blocked }),
    );
    try std.testing.expectEqual(@as(usize, 1), scheduler.tasks.items.len);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
}

test "scheduler permits actor task history but rejects duplicate live actor tasks" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 70, .actor_id = 9, .state = .finished });
    try scheduler.add(.{ .id = 71, .actor_id = 9, .state = .blocked });
    try std.testing.expectError(
        Scheduler.AddError.DuplicateLiveActorTask,
        scheduler.add(.{ .id = 72, .actor_id = 9, .state = .ready }),
    );
    try std.testing.expectEqual(@as(usize, 2), scheduler.tasks.items.len);
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(1).?.state);

    // A terminal replacement is historical state, not a second live actor.
    try scheduler.add(.{ .id = 73, .actor_id = 9, .state = .finished });
    try std.testing.expectEqual(@as(usize, 3), scheduler.tasks.items.len);
}

test "scheduler does not select a preempted task without explicit requeue" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .state = .preempted });
    try std.testing.expect(scheduler.next() == null);

    try scheduler.add(.{ .id = 2, .state = .ready });
    const selected = scheduler.next().?;
    try std.testing.expectEqual(@as(TaskId, 2), scheduler.taskAt(selected).?.id);
}


test "scheduler wakes only blocked tasks and never revives preempted work" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .state = .blocked });
    try scheduler.add(.{ .id = 2, .state = .preempted });
    try scheduler.add(.{ .id = 3, .state = .finished });

    try std.testing.expectError(Scheduler.WakeError.InvalidTaskIndex, scheduler.wake(3));
    try std.testing.expectError(Scheduler.WakeError.NotBlocked, scheduler.wake(1));
    try std.testing.expectError(Scheduler.WakeError.NotBlocked, scheduler.wake(2));
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(TaskState.preempted, scheduler.taskAt(1).?.state);
    try std.testing.expectEqual(TaskState.finished, scheduler.taskAt(2).?.state);

    try scheduler.wake(0);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
    const selected = scheduler.next().?;
    try std.testing.expectEqual(@as(TaskId, 1), scheduler.taskAt(selected).?.id);
}
test "scheduler wakes the unique live blocked task for an actor after mailbox delivery" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 9, .actor_id = 7, .state = .finished });
    try scheduler.add(.{ .id = 10, .actor_id = 7, .state = .blocked });
    try scheduler.add(.{ .id = 11, .actor_id = 8, .state = .ready });
    const index = try scheduler.wakeActor(7);
    try std.testing.expectEqual(@as(usize, 1), index);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(index).?.state);
    const selected = scheduler.next().?;
    try std.testing.expectEqual(@as(TaskId, 10), scheduler.taskAt(selected).?.id);
}

test "scheduler rejects duplicate live actor tasks and preserves wake state" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 1, .actor_id = 1, .state = .ready });
    try scheduler.add(.{ .id = 2, .actor_id = 2, .state = .blocked });
    try std.testing.expectError(Scheduler.AddError.DuplicateLiveActorTask, scheduler.add(.{
        .id = 3,
        .actor_id = 2,
        .state = .blocked,
    }));
    try std.testing.expectError(Scheduler.ActorWakeError.ActorTaskNotFound, scheduler.wakeActor(99));
    try std.testing.expectError(Scheduler.ActorWakeError.ActorTaskNotBlocked, scheduler.wakeActor(1));
    const index = try scheduler.wakeActor(2);
    try std.testing.expectEqual(@as(usize, 1), index);
    try std.testing.expectEqual(@as(usize, 2), scheduler.tasks.items.len);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(1).?.state);
}

test "scheduler clock advances monotonically" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.tick(10);
    try std.testing.expectEqual(@as(u64, 10), scheduler.now_ns);

    try scheduler.tick(std.math.maxInt(u64) - 10);
    try std.testing.expectEqual(std.math.maxInt(u64), scheduler.now_ns);
}

test "scheduler clock overflow is explicit and transactional" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.tick(std.math.maxInt(u64) - 2);
    try std.testing.expectError(Scheduler.ClockError.TimeOverflow, scheduler.tick(3));
    try std.testing.expectEqual(std.math.maxInt(u64) - 2, scheduler.now_ns);
}

test "scheduler rotates equal-priority ready tasks" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .priority = 128, .state = .ready });
    try scheduler.add(.{ .id = 2, .priority = 128, .state = .ready });
    try scheduler.add(.{ .id = 3, .priority = 128, .state = .ready });

    for ([_]TaskId{ 1, 2, 3, 1, 2, 3 }) |expected| {
        const selected_index = scheduler.next().?;
        const selected = scheduler.taskAt(selected_index).?;
        try std.testing.expectEqual(expected, selected.id);
        // Model the scheduler's running → explicit yield → ready transition.
        selected.state = .running;
        selected.state = .ready;
    }
}

test "scheduler preserves strict priority while rotating ties" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .priority = 100, .state = .ready });
    try scheduler.add(.{ .id = 2, .priority = 10, .state = .ready });
    try scheduler.add(.{ .id = 3, .priority = 10, .state = .ready });

    const first_index = scheduler.next().?;
    const first = scheduler.taskAt(first_index).?;
    try std.testing.expectEqual(@as(TaskId, 2), first.id);
    first.state = .running;

    const second_index = scheduler.next().?;
    const second = scheduler.taskAt(second_index).?;
    try std.testing.expectEqual(@as(TaskId, 3), second.id);
    second.state = .running;

    const third_index = scheduler.next().?;
    const third = scheduler.taskAt(third_index).?;
    try std.testing.expectEqual(@as(TaskId, 1), third.id);
}

test "scheduler FIFO preserves insertion order" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    scheduler.policy = .fifo;

    try scheduler.add(.{ .id = 1, .state = .ready });
    try scheduler.add(.{ .id = 2, .state = .ready });

    const first_index = scheduler.next().?;
    try std.testing.expectEqual(@as(TaskId, 1), scheduler.taskAt(first_index).?.id);
    scheduler.taskAt(first_index).?.state = .running;

    const second_index = scheduler.next().?;
    try std.testing.expectEqual(@as(TaskId, 2), scheduler.taskAt(second_index).?.id);
}

test "energy-aware policy remains an explicit FIFO fallback" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    scheduler.policy = .energy_aware;

    try scheduler.add(.{ .id = 1, .state = .ready });
    try scheduler.add(.{ .id = 2, .state = .ready });

    const selected_index = scheduler.next().?;
    try std.testing.expectEqual(@as(TaskId, 1), scheduler.taskAt(selected_index).?.id);
}



test "CPU accounting accumulates measured time and reports budget boundary" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .state = .running, .cpu_budget_ns = 10 });
    const index: usize = 0;

    try std.testing.expectEqual(Scheduler.CpuCharge.within_budget, try scheduler.chargeCpu(index, 4));
    try std.testing.expectEqual(@as(u64, 4), scheduler.taskAt(index).?.cpu_consumed_ns);
    try std.testing.expectEqual(Scheduler.CpuCharge.exhausted, try scheduler.chargeCpu(index, 6));
    try std.testing.expectEqual(@as(u64, 10), scheduler.taskAt(index).?.cpu_consumed_ns);

    // Accounting never invents a resumable state transition.
    try std.testing.expectEqual(TaskState.running, scheduler.taskAt(index).?.state);
}

test "CPU accounting records usage without a configured budget" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1 });
    try std.testing.expectEqual(Scheduler.CpuCharge.unbudgeted, try scheduler.chargeCpu(0, 7));
    try std.testing.expectEqual(@as(u64, 7), scheduler.taskAt(0).?.cpu_consumed_ns);
}

test "CPU accounting reports zero budget as exhausted" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .cpu_budget_ns = 0 });
    try std.testing.expectEqual(Scheduler.CpuCharge.exhausted, try scheduler.chargeCpu(0, 0));
}

test "CPU accounting overflow and invalid index are transactional" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .cpu_consumed_ns = std.math.maxInt(u64) });
    try std.testing.expectError(Scheduler.CpuAccountingError.TimeOverflow, scheduler.chargeCpu(0, 1));
    try std.testing.expectEqual(std.math.maxInt(u64), scheduler.taskAt(0).?.cpu_consumed_ns);
    try std.testing.expectError(Scheduler.CpuAccountingError.InvalidTaskIndex, scheduler.chargeCpu(1, 1));
}

test "wait keys block and wake a task exactly once" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 41, .state = .running });
    const key = try scheduler.beginWait(0, 9001);
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(0).?.state);
    try std.testing.expect(scheduler.taskAt(0).?.active_wait != null);
    try std.testing.expect(std.meta.eql(key, scheduler.taskAt(0).?.active_wait.?));
    try std.testing.expect(scheduler.next() == null);

    try scheduler.wakeWait(key);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
    try std.testing.expect(scheduler.taskAt(0).?.active_wait == null);
    try std.testing.expectError(Scheduler.WaitResolutionError.WaitAlreadyResolved, scheduler.wakeWait(key));
}

test "wait generations reject delayed events from an earlier wait" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 42, .state = .ready });
    const first = try scheduler.beginWait(0, 10);
    try scheduler.wakeWait(first);
    const second = try scheduler.beginWait(0, 10);

    try std.testing.expect(second.generation > first.generation);
    try std.testing.expectError(Scheduler.WaitResolutionError.StaleWait, scheduler.wakeWait(first));
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(0).?.state);
    try scheduler.wakeWait(second);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
}

test "wait keys validate their event source without consuming a valid wait" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 43, .state = .ready });
    const key = try scheduler.beginWait(0, 100);
    var forged = key;
    forged.source_id = 101;

    try std.testing.expectError(Scheduler.WaitResolutionError.InvalidWaitKey, scheduler.wakeWait(forged));
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(0).?.state);
    try scheduler.wakeWait(key);
}

test "wait source identity is validated consistently by wake abort and cancel" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 430, .state = .running });
    const key = try scheduler.beginWait(0, 1000);
    var wrong_source = key;
    wrong_source.source_id += 1;

    try std.testing.expectError(Scheduler.WaitResolutionError.InvalidWaitKey, scheduler.wakeWait(wrong_source));
    try std.testing.expectError(Scheduler.WaitResolutionError.InvalidWaitKey, scheduler.abortWait(wrong_source));
    try std.testing.expectError(Scheduler.WaitResolutionError.InvalidWaitKey, scheduler.cancelWait(wrong_source));
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(0).?.state);
    try std.testing.expect(std.meta.eql(key, scheduler.taskAt(0).?.active_wait.?));

    try scheduler.wakeWait(key);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
}

test "wait cancellation is idempotent and defeats later wakeups" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 44, .state = .running });
    const key = try scheduler.beginWait(0, 200);
    try std.testing.expectEqual(Scheduler.CancelWaitOutcome.cancelled, try scheduler.cancelWait(key));
    try std.testing.expectEqual(Scheduler.CancelWaitOutcome.already_cancelled, try scheduler.cancelWait(key));
    try std.testing.expectError(Scheduler.WaitResolutionError.WaitAlreadyResolved, scheduler.wakeWait(key));
    try std.testing.expectEqual(TaskState.cancelled, scheduler.taskAt(0).?.state);
    try std.testing.expect(scheduler.next() == null);
}

test "wait registration rejects invalid states and generation overflow transactionally" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 45, .state = .finished });
    try scheduler.add(.{ .id = 46, .state = .ready, .wait_generation = std.math.maxInt(u64) });

    try std.testing.expectError(Scheduler.WaitError.TaskNotWaitable, scheduler.beginWait(0, 1));
    try std.testing.expectError(Scheduler.WaitError.GenerationExhausted, scheduler.beginWait(1, 2));
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(1).?.state);
    try std.testing.expect(scheduler.taskAt(1).?.active_wait == null);
    try std.testing.expectError(Scheduler.WaitError.InvalidTaskIndex, scheduler.beginWait(2, 3));
}

test "wait resolution uses stable task slots with distinct task identities" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 47, .state = .ready });
    const key = try scheduler.beginWait(0, 300);
    try scheduler.add(.{ .id = 48, .state = .blocked });

    try scheduler.wakeWait(key);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(1).?.state);
}

test "failed event-source registration can abort a wait without losing task state" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 48, .state = .running });
    const key = try scheduler.beginWait(0, 400);
    try scheduler.abortWait(key);

    try std.testing.expectEqual(TaskState.running, scheduler.taskAt(0).?.state);
    try std.testing.expect(scheduler.taskAt(0).?.active_wait == null);
    try std.testing.expect(scheduler.taskAt(0).?.wait_previous_state == null);
    try std.testing.expectError(Scheduler.WaitResolutionError.WaitAlreadyResolved, scheduler.wakeWait(key));
}

test "wait cancellation does not confuse a later task cancellation with an earlier wait cancellation" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 49, .state = .ready });
    const key = try scheduler.beginWait(0, 500);
    try scheduler.wakeWait(key);
    scheduler.taskAt(0).?.state = .cancelled;

    try std.testing.expectError(Scheduler.WaitResolutionError.WaitAlreadyResolved, scheduler.cancelWait(key));
}


test "wait resolution rejects invalid stable slots and mismatched task identities" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 50, .state = .ready });
    const key = try scheduler.beginWait(0, 600);

    var invalid_slot = key;
    invalid_slot.task_index = 99;
    try std.testing.expectError(Scheduler.WaitResolutionError.TaskNotFound, scheduler.wakeWait(invalid_slot));
    try std.testing.expectError(Scheduler.WaitResolutionError.TaskNotFound, scheduler.abortWait(invalid_slot));
    try std.testing.expectError(Scheduler.WaitResolutionError.TaskNotFound, scheduler.cancelWait(invalid_slot));

    var wrong_identity = key;
    wrong_identity.task_id = 51;
    try std.testing.expectError(Scheduler.WaitResolutionError.StaleWait, scheduler.wakeWait(wrong_identity));

    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(0).?.state);
    try scheduler.wakeWait(key);
}


test "finishing a blocked task invalidates its active wait key" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 701, .state = .running });
    const key = try scheduler.beginWait(0, 900);
    try scheduler.finishTask(0);

    const task = scheduler.taskAt(0).?;
    try std.testing.expectEqual(TaskState.finished, task.state);
    try std.testing.expect(task.active_wait == null);
    try std.testing.expect(task.wait_previous_state == null);
    try std.testing.expectEqual(WaitResolution.terminated, task.last_wait_resolution);
    try std.testing.expectError(Scheduler.WaitResolutionError.WaitAlreadyResolved, scheduler.wakeWait(key));
    try std.testing.expectError(Scheduler.TaskLifecycleError.AlreadyTerminal, scheduler.finishTask(0));
}

test "task cancellation invalidates a blocked wait without making it runnable" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 702, .state = .ready });
    const key = try scheduler.beginWait(0, 901);
    try scheduler.cancelTask(0);

    const task = scheduler.taskAt(0).?;
    try std.testing.expectEqual(TaskState.cancelled, task.state);
    try std.testing.expect(task.active_wait == null);
    try std.testing.expectEqual(WaitResolution.terminated, task.last_wait_resolution);
    try std.testing.expectError(Scheduler.WaitResolutionError.WaitAlreadyResolved, scheduler.wakeWait(key));
    try std.testing.expect(scheduler.next() == null);
}

test "task lifecycle transitions reject invalid indices and terminal rewrites" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try std.testing.expectError(Scheduler.TaskLifecycleError.InvalidTaskIndex, scheduler.finishTask(0));
    try std.testing.expectError(Scheduler.TaskLifecycleError.InvalidTaskIndex, scheduler.cancelTask(0));

    try scheduler.add(.{ .id = 703, .state = .finished });
    try std.testing.expectError(Scheduler.TaskLifecycleError.AlreadyTerminal, scheduler.cancelTask(0));
}

test "scheduler preemption requires a captured continuation and requeues it once" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 41 });
    try scheduler.start(0);
    const token = try scheduler.registerCapturedContinuation(0, 9001);
    try std.testing.expectEqual(TaskState.preempted, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(@as(?usize, null), scheduler.next());
    try scheduler.requeueRestoredContinuation(0, token);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, null), scheduler.taskAt(0).?.continuation_id);
    try std.testing.expectError(Scheduler.ContinuationLeaseError.TaskNotPreempted,
        scheduler.requeueRestoredContinuation(0, token));
}

const RestoreProbe = struct {
    calls: u32 = 0,
    restored_id: ?scheduler_task.ContinuationId = null,
    fail: bool = false,

    fn restore(raw: *anyopaque, continuation_id: scheduler_task.ContinuationId) anyerror!void {
        const self: *RestoreProbe = @ptrCast(@alignCast(raw));
        self.calls += 1;
        if (self.fail) return error.RestoreFailed;
        self.restored_id = continuation_id;
    }
};

test "restoreAndRequeue leaves task preempted when restoration fails" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 40 });
    try scheduler.start(0);
    const token = try scheduler.registerCapturedContinuation(0, 9000);

    var probe = RestoreProbe{ .fail = true };
    try std.testing.expectError(error.RestoreFailed, scheduler.restoreAndRequeueContinuation(
        0,
        token,
        @ptrCast(&probe),
        RestoreProbe.restore,
    ));
    try std.testing.expectEqual(@as(u32, 1), probe.calls);
    try std.testing.expectEqual(TaskState.preempted, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, 9000), scheduler.taskAt(0).?.continuation_id);
    try std.testing.expectEqual(@as(?usize, null), scheduler.next());
}

test "restoreAndRequeue consumes the lease only after successful restoration" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 39 });
    try scheduler.start(0);
    const token = try scheduler.registerCapturedContinuation(0, 8999);

    var probe = RestoreProbe{};
    try scheduler.restoreAndRequeueContinuation(
        0,
        token,
        @ptrCast(&probe),
        RestoreProbe.restore,
    );
    try std.testing.expectEqual(@as(u32, 1), probe.calls);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, 8999), probe.restored_id);
    try std.testing.expectEqual(TaskState.ready, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, null), scheduler.taskAt(0).?.continuation_id);
    try std.testing.expectError(Scheduler.ContinuationLeaseError.TaskNotPreempted,
        scheduler.restoreAndRequeueContinuation(0, token, @ptrCast(&probe), RestoreProbe.restore));
    try std.testing.expectEqual(@as(u32, 1), probe.calls);
}

test "scheduler rejects stale or cross-task continuation tokens" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 51 });
    try scheduler.add(.{ .id = 52 });
    try scheduler.start(0);
    const token = try scheduler.registerCapturedContinuation(0, 7001);
    try scheduler.start(1);
    _ = try scheduler.registerCapturedContinuation(1, 7002);
    try std.testing.expectError(Scheduler.ContinuationLeaseError.StaleContinuation,
        scheduler.requeueRestoredContinuation(1, token));
    var forged = token;
    forged.generation += 1;
    try std.testing.expectError(Scheduler.ContinuationLeaseError.StaleContinuation,
        scheduler.requeueRestoredContinuation(0, forged));
    try scheduler.requeueRestoredContinuation(0, token);
}

test "scheduler rejects preemption without running state or valid continuation id" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 61 });
    try std.testing.expectError(Scheduler.CaptureContinuationError.TaskNotRunning,
        scheduler.registerCapturedContinuation(0, 1));
    try scheduler.start(0);
    try std.testing.expectError(Scheduler.CaptureContinuationError.InvalidContinuationId,
        scheduler.registerCapturedContinuation(0, 0));
    try std.testing.expectEqual(TaskState.running, scheduler.taskAt(0).?.state);
}

test "scheduler continuation generation overflow leaves task runnable" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 71, .continuation_generation = std.math.maxInt(u64) });
    try scheduler.start(0);
    try std.testing.expectError(Scheduler.CaptureContinuationError.GenerationOverflow,
        scheduler.registerCapturedContinuation(0, 7001));
    try std.testing.expectEqual(TaskState.running, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, null), scheduler.taskAt(0).?.continuation_id);
}


 
fn failDestroyContinuation(_: *anyopaque, _: scheduler_task.ContinuationId) anyerror!void {
    return error.DestroyFailed;
}

fn destroyContinuationForTest(_: *anyopaque, _: scheduler_task.ContinuationId) anyerror!void {}

test "continuation release destroys the handle before allowing terminal transition" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 705 });
    try scheduler.start(0);
    const token = try scheduler.registerCapturedContinuation(0, 9003);
    var context_byte: u8 = 0;
    const context: *anyopaque = @ptrCast(&context_byte);

    try std.testing.expectError(error.DestroyFailed, scheduler.releaseContinuation(0, token, context, failDestroyContinuation));
    try std.testing.expectEqual(TaskState.preempted, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, 9003), scheduler.taskAt(0).?.continuation_id);

    try scheduler.releaseContinuation(0, token, context, destroyContinuationForTest);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, null), scheduler.taskAt(0).?.continuation_id);
    try scheduler.cancelTask(0);
    try std.testing.expectEqual(TaskState.cancelled, scheduler.taskAt(0).?.state);
}

test "releaseContinuation reports lease validation errors before destroying a handle" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    var context_byte: u8 = 0;
    const context: *anyopaque = @ptrCast(&context_byte);

    const token = Scheduler.ContinuationToken{
        .task_id = 1,
        .continuation_id = 7,
        .generation = 1,
    };
    try std.testing.expectError(error.InvalidTaskIndex, scheduler.releaseContinuation(0, token, context, destroyContinuationForTest));

    try scheduler.add(.{ .id = 1 });
    try std.testing.expectError(error.TaskNotPreempted, scheduler.releaseContinuation(0, token, context, destroyContinuationForTest));
    try scheduler.start(0);
    const live_token = try scheduler.registerCapturedContinuation(0, 7);
    const stale_token = Scheduler.ContinuationToken{
        .task_id = live_token.task_id,
        .continuation_id = live_token.continuation_id,
        .generation = live_token.generation + 1,
    };
    try std.testing.expectError(error.StaleContinuation, scheduler.releaseContinuation(0, stale_token, context, destroyContinuationForTest));
    try std.testing.expectEqual(TaskState.preempted, scheduler.taskAt(0).?.state);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, 7), scheduler.taskAt(0).?.continuation_id);
}

test "task terminal transitions preserve an outstanding runtime continuation lease" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 704 });
    try scheduler.start(0);
    const token = try scheduler.registerCapturedContinuation(0, 9002);

    try std.testing.expectError(Scheduler.TaskLifecycleError.ContinuationOutstanding, scheduler.finishTask(0));
    try std.testing.expectError(Scheduler.TaskLifecycleError.ContinuationOutstanding, scheduler.cancelTask(0));
    const task = scheduler.taskAt(0).?;
    try std.testing.expectEqual(TaskState.preempted, task.state);
    try std.testing.expectEqual(@as(?scheduler_task.ContinuationId, 9002), task.continuation_id);

    try scheduler.requeueRestoredContinuation(0, token);
    try scheduler.cancelTask(0);
    try std.testing.expectEqual(TaskState.cancelled, scheduler.taskAt(0).?.state);
}


test "timed waits expire exactly at their monotonic deadline" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 801, .state = .running });

    const key = try scheduler.beginTimedWait(0, 7001, 25);
    try std.testing.expectEqual(@as(?u64, 25), scheduler.taskAt(0).?.wait_deadline_ns);
    try scheduler.tick(24);
    try std.testing.expectEqual(@as(usize, 0), scheduler.expireTimedWaits());
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(0).?.state);

    try scheduler.tick(1);
    try std.testing.expectEqual(@as(usize, 1), scheduler.expireTimedWaits());
    const task = scheduler.taskAt(0).?;
    try std.testing.expectEqual(TaskState.ready, task.state);
    try std.testing.expectEqual(WaitResolution.timed_out, task.last_wait_resolution);
    try std.testing.expect(task.active_wait == null);
    try std.testing.expect(task.wait_deadline_ns == null);
    try std.testing.expectError(Scheduler.WaitResolutionError.WaitAlreadyResolved, scheduler.wakeWait(key));
    try std.testing.expectEqual(@as(usize, 0), scheduler.expireTimedWaits());
}

test "event wake wins over a later timeout and clears its deadline" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 802, .state = .ready });

    const key = try scheduler.beginTimedWait(0, 7002, 10);
    try scheduler.wakeWait(key);
    try scheduler.tick(10);
    try std.testing.expectEqual(@as(usize, 0), scheduler.expireTimedWaits());
    try std.testing.expectEqual(WaitResolution.woken, scheduler.taskAt(0).?.last_wait_resolution);
    try std.testing.expect(scheduler.taskAt(0).?.wait_deadline_ns == null);
}

test "zero-duration timed wait expires immediately when polled" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 803, .state = .running });
    _ = try scheduler.beginTimedWait(0, 7003, 0);
    try std.testing.expectEqual(@as(usize, 1), scheduler.expireTimedWaits());
    try std.testing.expectEqual(WaitResolution.timed_out, scheduler.taskAt(0).?.last_wait_resolution);
}

test "timed wait deadline overflow leaves task unchanged" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 804, .state = .running });
    try scheduler.tick(std.math.maxInt(u64) - 2);

    try std.testing.expectError(Scheduler.WaitError.TimeOverflow, scheduler.beginTimedWait(0, 7004, 3));
    const task = scheduler.taskAt(0).?;
    try std.testing.expectEqual(TaskState.running, task.state);
    try std.testing.expect(task.active_wait == null);
    try std.testing.expect(task.wait_deadline_ns == null);
    try std.testing.expectEqual(@as(u64, 0), task.wait_generation);
}

test "timed wait abort and cancellation both clear deadlines" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 805, .state = .running });
    try scheduler.add(.{ .id = 806, .state = .ready });

    const aborted = try scheduler.beginTimedWait(0, 7005, 50);
    try scheduler.abortWait(aborted);
    try std.testing.expectEqual(TaskState.running, scheduler.taskAt(0).?.state);
    try std.testing.expect(scheduler.taskAt(0).?.wait_deadline_ns == null);
    try std.testing.expectEqual(WaitResolution.aborted, scheduler.taskAt(0).?.last_wait_resolution);

    const cancelled = try scheduler.beginTimedWait(1, 7006, 75);
    try std.testing.expectEqual(Scheduler.CancelWaitOutcome.cancelled, try scheduler.cancelWait(cancelled));
    try std.testing.expectEqual(TaskState.cancelled, scheduler.taskAt(1).?.state);
    try std.testing.expect(scheduler.taskAt(1).?.wait_deadline_ns == null);
    try std.testing.expectEqual(WaitResolution.cancelled, scheduler.taskAt(1).?.last_wait_resolution);
    try scheduler.tick(100);
    try std.testing.expectEqual(@as(usize, 0), scheduler.expireTimedWaits());
}

test "timed wait expiry resolves all due tasks but preserves later deadlines" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();
    try scheduler.add(.{ .id = 807, .state = .ready });
    try scheduler.add(.{ .id = 808, .state = .running });
    try scheduler.add(.{ .id = 809, .state = .ready });

    _ = try scheduler.beginTimedWait(0, 7007, 10);
    _ = try scheduler.beginTimedWait(1, 7008, 20);
    _ = try scheduler.beginTimedWait(2, 7009, 10);
    try scheduler.tick(10);

    try std.testing.expectEqual(@as(usize, 2), scheduler.expireTimedWaits());
    try std.testing.expectEqual(WaitResolution.timed_out, scheduler.taskAt(0).?.last_wait_resolution);
    try std.testing.expectEqual(TaskState.blocked, scheduler.taskAt(1).?.state);
    try std.testing.expectEqual(@as(?u64, 20), scheduler.taskAt(1).?.wait_deadline_ns);
    try std.testing.expectEqual(WaitResolution.timed_out, scheduler.taskAt(2).?.last_wait_resolution);

    try scheduler.tick(10);
    try std.testing.expectEqual(@as(usize, 1), scheduler.expireTimedWaits());
}
