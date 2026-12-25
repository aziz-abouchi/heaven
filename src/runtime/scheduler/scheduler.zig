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

    pub fn next(self: *Scheduler) ?*Task {
        var best: ?*Task = null;

        for (self.tasks.items) |*task| {
            if (task.state != .ready) continue;

            if (best == null) {
                best = task;
                continue;
            }

            switch (self.policy) {
                .edf => {
                    const bd = best.?.deadline_ns orelse std.math.maxInt(u64);
                    const td = task.deadline_ns orelse std.math.maxInt(u64);
                    if (td < bd) best = task;
                },
                .priority => {
                    if (task.priority < best.?.priority) best = task;
                },
                .fifo, .energy_aware => {},
            }
        }

        return best;
    }
};


test "scheduler does not select a preempted task without explicit requeue" {
    var scheduler = Scheduler.init(std.testing.allocator);
    defer scheduler.deinit();

    try scheduler.add(.{ .id = 1, .state = .preempted });
    try std.testing.expect(scheduler.next() == null);

    try scheduler.add(.{ .id = 2, .state = .ready });
    try std.testing.expectEqual(@as(TaskId, 2), scheduler.next().?.id);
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
