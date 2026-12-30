const std = @import("std");

const actor_mod = @import("actor");
const Actor = actor_mod.Actor;
const ActorRegistry = @import("registry").ActorRegistry;

const scheduler_task = @import("scheduler_task");
const scheduler = @import("scheduler");

const TaskState = scheduler_task.TaskState;
const Scheduler = scheduler.Scheduler;

test "actor → mailbox → task → scheduler" {
    const allocator = std.testing.allocator;

    var actor = Actor.init(allocator, 42);
    defer actor.deinit();

    var registry = ActorRegistry.init(allocator);
    defer registry.deinit();

    try registry.register(&actor);

    try actor.start();

    _ = try actor.send(null, "hello");

    try std.testing.expect(actor.hasWork());

    var sched = Scheduler.init(allocator);
    defer sched.deinit();

    try sched.add(actor.makeTask(1001));

    const task_index = sched.next() orelse {
        return error.ExpectedTask;
    };
    const task = sched.taskAt(task_index) orelse return error.ExpectedTask;

    try std.testing.expectEqual(
        @as(u64, 1001),
        task.id,
    );

    try std.testing.expectEqual(
        @as(?u64, 42),
        task.actor_id,
    );

    try std.testing.expectEqual(
        TaskState.ready,
        task.state,
    );

    const registered = registry.get(42) orelse {
        return error.ActorNotFound;
    };

    try std.testing.expectEqual(
        @as(usize, 1),
        registered.mailboxLen(),
    );
}


test "actor mailbox admission wakes its unique blocked scheduler task" {
    const allocator = std.testing.allocator;

    var actor = Actor.init(allocator, 43);
    defer actor.deinit();
    try actor.start();
    try actor.run();
    try actor.block();

    var sched = Scheduler.init(allocator);
    defer sched.deinit();
    try sched.add(actor.makeTask(1002));
    try std.testing.expectEqual(TaskState.blocked, sched.taskAt(0).?.state);

    // The coordinator wakes only after successful mailbox admission.
    _ = try actor.send(null, "wake");
    const awakened = try sched.wakeActor(actor.id);

    try std.testing.expectEqual(@as(usize, 0), awakened);
    try std.testing.expectEqual(TaskState.ready, sched.taskAt(awakened).?.state);
    try std.testing.expectEqual(@as(usize, 1), actor.mailboxLen());

    // A duplicate wake cannot create a second runnable instance.
    try std.testing.expectError(
        Scheduler.ActorWakeError.ActorTaskNotBlocked,
        sched.wakeActor(actor.id),
    );
    try std.testing.expectEqual(TaskState.ready, sched.taskAt(awakened).?.state);
}
