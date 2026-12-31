const std = @import("std");

const lifecycle = @import("lifecycle");
const mailbox_mod = @import("mailbox");
const scheduler_task = @import("scheduler_task");
const Task = scheduler_task.Task;
const TaskState = scheduler_task.TaskState;

pub const ActorId = mailbox_mod.ActorId;
pub const ActorState = lifecycle.ActorState;
pub const Lifecycle = lifecycle.Lifecycle;
pub const Mailbox = mailbox_mod.Mailbox;

pub const Actor = struct {
    allocator: std.mem.Allocator,
    id: ActorId,
    lifecycle: Lifecycle,
    mailbox: Mailbox,
    priority: u8 = 128,
    /// Serializes lifecycle transitions with mailbox admission. Actor methods are
    /// safe to call concurrently; direct access to the public mailbox is not.
    mutex: std.Thread.Mutex = .{},

    pub fn init(
        allocator: std.mem.Allocator,
        id: ActorId,
    ) Actor {
        return initWithMailboxLimits(allocator, id, .{});
    }

    pub fn initWithMailboxLimits(
        allocator: std.mem.Allocator,
        id: ActorId,
        limits: mailbox_mod.Limits,
    ) Actor {
        return .{
            .allocator = allocator,
            .id = id,
            .lifecycle = Lifecycle.init(),
            .mailbox = Mailbox.initWithLimits(allocator, limits),
        };
    }

    /// The caller must stop and join all users before deinit. A mutex cannot
    /// make reclamation safe while other threads still hold an Actor pointer.
    pub fn deinit(self: *Actor) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.mailbox.deinit();
    }

    pub fn state(self: *Actor) ActorState {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.lifecycle.state;
    }

    pub fn start(self: *Actor) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        try self.lifecycle.start();
    }

    pub fn run(self: *Actor) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        try self.lifecycle.run();
    }

    pub fn block(self: *Actor) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        try self.lifecycle.block();
    }

    pub fn resumeActor(self: *Actor) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        try self.lifecycle.resumeActor();
    }

    pub fn stop(self: *Actor) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        try self.lifecycle.stop();
    }

    pub fn fail(self: *Actor) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        try self.lifecycle.fail();
    }

    pub fn send(
        self: *Actor,
        sender: ?ActorId,
        payload: []const u8,
    ) !mailbox_mod.MessageId {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.lifecycle.isTerminal()) return error.ActorTerminated;
        return self.mailbox.send(sender, payload);
    }

    /// Transfer an already-owned payload into this actor's mailbox without copying.
    ///
    /// The payload must be releasable by this mailbox's allocator. On success,
    /// the mailbox owns it and later frees it with that allocator; after receive(),
    /// the receiver owns it and must free it with the same allocator. On any error,
    /// ownership stays with the caller, which must free it with its original allocator.
    /// Use send() when the payload was not allocated by a compatible allocator.
    pub fn sendOwned(
        self: *Actor,
        sender: ?ActorId,
        payload: []u8,
    ) !mailbox_mod.MessageId {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.lifecycle.isTerminal()) return error.ActorTerminated;
        return self.mailbox.sendOwned(sender, payload);
    }

    pub fn receive(self: *Actor) !mailbox_mod.Message {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.mailbox.receive();
    }

    pub fn hasWork(self: *Actor) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return !self.mailbox.isEmpty();
    }

    pub fn mailboxLen(self: *Actor) usize {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.mailbox.len();
    }

    pub fn makeTask(
        self: *Actor,
        task_id: u64,
    ) Task {
        self.mutex.lock();
        defer self.mutex.unlock();
        return .{
            .id = task_id,
            .actor_id = self.id,
            .priority = self.priority,
            .state = switch (self.lifecycle.state) {
                .created => .blocked,
                .ready => if (!self.mailbox.isEmpty()) .ready else .blocked,
                .running => .running,
                .blocked => if (!self.mailbox.isEmpty()) .ready else .blocked,
                .stopped => .finished,
                .failed => .cancelled,
            },
        };
    }
};

test "actor — lifecycle and mailbox" {
    var actor = Actor.init(std.testing.allocator, 7);
    defer actor.deinit();

    try std.testing.expectEqual(
        @as(ActorId, 7),
        actor.id,
    );

    try std.testing.expectEqual(
        ActorState.created,
        actor.state(),
    );

    try actor.start();

    try std.testing.expectEqual(
        ActorState.ready,
        actor.state(),
    );

    _ = try actor.send(1, "hello");

    try std.testing.expect(actor.hasWork());
    try std.testing.expectEqual(
        @as(usize, 1),
        actor.mailboxLen(),
    );

    try actor.run();

    try std.testing.expectEqual(
        ActorState.running,
        actor.state(),
    );
}


test "actor — task state reflects lifecycle and mailbox readiness" {
    var actor = Actor.init(std.testing.allocator, 17);
    defer actor.deinit();
    try std.testing.expectEqual(TaskState.blocked, actor.makeTask(1).state);
    try actor.start();
    try std.testing.expectEqual(TaskState.blocked, actor.makeTask(1).state);
    _ = try actor.send(null, "wake");
    try std.testing.expectEqual(TaskState.ready, actor.makeTask(1).state);
    try actor.run();
    try std.testing.expectEqual(TaskState.running, actor.makeTask(1).state);
    try actor.block();
    try std.testing.expectEqual(TaskState.ready, actor.makeTask(1).state);
    try actor.stop();
    try std.testing.expectEqual(TaskState.finished, actor.makeTask(1).state);
}

test "actor — terminal lifecycle rejects messages without mailbox mutation" {
    var actor = Actor.init(std.testing.allocator, 18);
    defer actor.deinit();
    try actor.start();
    try actor.stop();
    try std.testing.expectError(error.ActorTerminated, actor.send(null, "late"));
    try std.testing.expectEqual(@as(usize, 0), actor.mailboxLen());
    var failed = Actor.init(std.testing.allocator, 19);
    defer failed.deinit();
    try failed.start();
    try failed.fail();
    try std.testing.expectError(error.ActorTerminated, failed.send(null, "late"));
    try std.testing.expectEqual(@as(usize, 0), failed.mailboxLen());
}

test "actor — mailbox limits are configurable and enforced" {
    var actor = Actor.initWithMailboxLimits(std.testing.allocator, 9, .{
        .max_messages = 1,
        .max_payload_bytes = 8,
        .max_queued_bytes = 8,
    });
    defer actor.deinit();

    _ = try actor.send(null, "12345678");
    try std.testing.expectError(error.Full, actor.send(null, "x"));
    try std.testing.expectEqual(@as(usize, 8), actor.mailbox.queuedBytes());
}


test "actor — sendOwned transfers payload ownership without copying" {
    var actor = Actor.init(std.testing.allocator, 20);
    defer actor.deinit();
    try actor.start();

    const payload = try std.testing.allocator.dupe(u8, "owned-payload");
    const original_ptr = payload.ptr;
    _ = try actor.sendOwned(3, payload);

    try std.testing.expectEqual(@as(usize, 1), actor.mailboxLen());
    const message = try actor.receive();
    defer std.testing.allocator.free(message.payload);
    try std.testing.expectEqualStrings("owned-payload", message.payload);
    try std.testing.expect(message.payload.ptr == original_ptr);
}

test "actor — sendOwned preserves caller ownership when admission fails" {
    var actor = Actor.initWithMailboxLimits(std.testing.allocator, 21, .{
        .max_messages = 1,
        .max_payload_bytes = 4,
        .max_queued_bytes = 4,
    });
    defer actor.deinit();
    try actor.start();

    const rejected = try std.testing.allocator.dupe(u8, "too-large");
    try std.testing.expectError(error.PayloadTooLarge, actor.sendOwned(null, rejected));
    // The failed transfer leaves ownership with the caller.
    std.testing.allocator.free(rejected);
    try std.testing.expectEqual(@as(usize, 0), actor.mailboxLen());
}

test "actor — sendOwned does not consume payload when actor is terminal" {
    var actor = Actor.init(std.testing.allocator, 22);
    defer actor.deinit();
    try actor.start();
    try actor.stop();

    const rejected = try std.testing.allocator.dupe(u8, "late");
    try std.testing.expectError(error.ActorTerminated, actor.sendOwned(null, rejected));
    std.testing.allocator.free(rejected);
    try std.testing.expectEqual(@as(usize, 0), actor.mailboxLen());
}
