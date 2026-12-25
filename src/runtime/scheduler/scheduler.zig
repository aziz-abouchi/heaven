const std = @import("std");
const scheduler_task = @import("scheduler_task");

const Task = scheduler_task.Task;
const TaskState = scheduler_task.TaskState;
const TaskId = scheduler_task.TaskId;

const Policy = @import("policy.zig").Policy;

pub const Scheduler = struct {
    allocator: std.mem.Allocator,
    tasks: std.ArrayListUnmanaged(Task),
    policy: Policy = .priority,
    now_ns: u64 = 0,
    /// Circular scan origin. Equal-ranked ready tasks rotate after each selection.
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

    pub fn add(self: *Scheduler, task: Task) !void {
        try self.tasks.append(self.allocator, task);
    }

    pub const ClockError = error{TimeOverflow};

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
        const start = if (rotates_ties) self.cursor % items.len else 0;
        var best_index: ?usize = null;

        var index = start;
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

    /// Reacquires a task pointer after any operation that may append tasks.
    pub fn taskAt(self: *Scheduler, index: usize) ?*Task {
        if (index >= self.tasks.items.len) return null;
        return &self.tasks.items[index];
    }
};


test "scheduler does not select a preempted task without explicit requeue" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .state = .preempted });
    try std.testing.expect(scheduler.next() == null);

    try scheduler.add(.{ .id = 2, .state = .ready });
    const selected = scheduler.next().?;
    try std.testing.expectEqual(@as(TaskId, 2), scheduler.taskAt(selected).?.id);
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

