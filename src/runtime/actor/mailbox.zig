const std = @import("std");

pub const ActorId = u64;
pub const MessageId = u64;

pub const Message = struct {
    id: MessageId,
    sender: ?ActorId,
    /// Payload owned by the receiver after receive(); caller must free it
    /// with the mailbox allocator. Before receive(), the mailbox owns it.
    payload: []u8,
};

pub const MailboxError = error{
    Empty,
    Full,
    PayloadTooLarge,
    ByteLimitExceeded,
    IdExhausted,
    OutOfMemory,
};

pub const Limits = struct {
    /// Maximum queued messages. null means explicitly unbounded.
    max_messages: ?usize = 1024,
    /// Maximum size of one payload. null means explicitly unbounded.
    max_payload_bytes: ?usize = 64 * 1024,
    /// Maximum aggregate payload bytes retained by this mailbox.
    max_queued_bytes: ?usize = 1024 * 1024,
};

/// FIFO mailbox with amortized O(1) dequeue.
///
/// Consumed entries form a prefix [0, head). The prefix is compacted only
/// occasionally, rather than shifting every remaining message on receive().
/// Payload ownership is unchanged: queued messages belong to the mailbox;
/// receive() transfers the payload to the caller.
pub const Mailbox = struct {
    allocator: std.mem.Allocator,
    messages: std.ArrayListUnmanaged(Message) = .{},
    head: usize = 0,
    next_id: MessageId = 1,
    limits: Limits = .{},
    queued_bytes: usize = 0,

    pub fn init(allocator: std.mem.Allocator) Mailbox {
        return initWithLimits(allocator, .{});
    }

    pub fn initWithLimits(allocator: std.mem.Allocator, limits: Limits) Mailbox {
        return .{
            .allocator = allocator,
            .limits = limits,
        };
    }

    pub fn deinit(self: *Mailbox) void {
        for (self.messages.items[self.head..]) |message| {
            self.allocator.free(message.payload);
        }
        self.messages.deinit(self.allocator);
        self.head = 0;
        self.queued_bytes = 0;
    }

    pub fn len(self: *const Mailbox) usize {
        return self.messages.items.len - self.head;
    }

    pub fn isEmpty(self: *const Mailbox) bool {
        return self.head == self.messages.items.len;
    }

    pub fn queuedBytes(self: *const Mailbox) usize {
        return self.queued_bytes;
    }

    const Admission = struct {
        following_id: MessageId,
        queued_bytes: usize,
    };

    fn validateAdmission(self: *const Mailbox, payload_len: usize) !Admission {
        if (self.limits.max_messages) |limit| {
            if (self.len() >= limit) return MailboxError.Full;
        }
        if (self.limits.max_payload_bytes) |limit| {
            if (payload_len > limit) return MailboxError.PayloadTooLarge;
        }

        const next_queued = std.math.add(usize, self.queued_bytes, payload_len) catch
            return MailboxError.OutOfMemory;
        if (self.limits.max_queued_bytes) |limit| {
            if (next_queued > limit) return MailboxError.ByteLimitExceeded;
        }

        // Zero is the permanent exhausted sentinel. The maximum non-zero
        // identifier remains usable exactly once, without integer wraparound.
        if (self.next_id == 0) return MailboxError.IdExhausted;
        const following_id = if (self.next_id == std.math.maxInt(MessageId))
            0
        else
            self.next_id + 1;
        return .{ .following_id = following_id, .queued_bytes = next_queued };
    }

    fn appendOwned(
        self: *Mailbox,
        sender: ?ActorId,
        payload: []u8,
        admission: Admission,
    ) !MessageId {
        try self.messages.append(self.allocator, .{
            .id = self.next_id,
            .sender = sender,
            .payload = payload,
        });

        const id = self.next_id;
        self.next_id = admission.following_id;
        self.queued_bytes = admission.queued_bytes;
        return id;
    }

    /// Copying convenience API. Admission is checked before allocating.
    pub fn send(
        self: *Mailbox,
        sender: ?ActorId,
        payload: []const u8,
    ) !MessageId {
        const admission = try self.validateAdmission(payload.len);
        const owned = try self.allocator.dupe(u8, payload);
        errdefer self.allocator.free(owned);
        return self.appendOwned(sender, owned, admission);
    }

    /// Transfer an already-owned payload into the mailbox without copying.
    ///
    /// The buffer must be releasable by this mailbox's allocator. Ownership
    /// transfers only when this returns successfully. On any error, the caller
    /// still owns the payload and must release it.
    pub fn sendOwned(
        self: *Mailbox,
        sender: ?ActorId,
        payload: []u8,
    ) !MessageId {
        const admission = try self.validateAdmission(payload.len);
        return self.appendOwned(sender, payload, admission);
    }

    pub fn receive(self: *Mailbox) !Message {
        if (self.isEmpty()) return MailboxError.Empty;

        const message = self.messages.items[self.head];
        self.head += 1;
        self.queued_bytes -= message.payload.len;
        self.compactIfNeeded();
        return message;
    }

    /// Keep the consumed prefix until it is large enough to justify one
    /// linear compaction. A fully drained queue is reset without moving data.
    fn compactIfNeeded(self: *Mailbox) void {
        if (self.head == self.messages.items.len) {
            self.messages.clearRetainingCapacity();
            self.head = 0;
            return;
        }

        if (self.head < 64 or self.head < self.messages.items.len - self.head) return;

        const remaining = self.messages.items.len - self.head;
        std.mem.copyForwards(
            Message,
            self.messages.items[0..remaining],
            self.messages.items[self.head..],
        );
        self.messages.items.len = remaining;
        self.head = 0;
    }

    pub fn peek(self: *const Mailbox) ?*const Message {
        if (self.isEmpty()) return null;
        return &self.messages.items[self.head];
    }

    pub fn clear(self: *Mailbox) void {
        for (self.messages.items[self.head..]) |message| {
            self.allocator.free(message.payload);
        }
        self.messages.clearRetainingCapacity();
        self.head = 0;
        self.queued_bytes = 0;
    }
};

test "mailbox — FIFO ordering" {
    var mailbox = Mailbox.init(std.testing.allocator);
    defer mailbox.deinit();

    const id1 = try mailbox.send(1, "first");
    const id2 = try mailbox.send(2, "second");

    try std.testing.expectEqual(@as(MessageId, 1), id1);
    try std.testing.expectEqual(@as(MessageId, 2), id2);
    try std.testing.expectEqual(@as(usize, 2), mailbox.len());

    const first = try mailbox.receive();
    defer std.testing.allocator.free(first.payload);

    try std.testing.expectEqual(id1, first.id);
    try std.testing.expectEqualStrings("first", first.payload);

    const second = try mailbox.receive();
    defer std.testing.allocator.free(second.payload);

    try std.testing.expectEqual(id2, second.id);
    try std.testing.expectEqualStrings("second", second.payload);
}

test "mailbox — empty receive" {
    var mailbox = Mailbox.init(std.testing.allocator);
    defer mailbox.deinit();

    try std.testing.expectError(MailboxError.Empty, mailbox.receive());
}

test "mailbox — sender preserved" {
    var mailbox = Mailbox.init(std.testing.allocator);
    defer mailbox.deinit();

    _ = try mailbox.send(42, "hello");
    const message = try mailbox.receive();
    defer std.testing.allocator.free(message.payload);

    try std.testing.expectEqual(@as(?ActorId, 42), message.sender);
}

test "mailbox — message count and payload limits reject without mutation" {
    var mailbox = Mailbox.initWithLimits(std.testing.allocator, .{
        .max_messages = 1,
        .max_payload_bytes = 4,
        .max_queued_bytes = 4,
    });
    defer mailbox.deinit();

    _ = try mailbox.send(1, "four");
    try std.testing.expectError(MailboxError.Full, mailbox.send(1, "x"));
    try std.testing.expectError(MailboxError.PayloadTooLarge, mailbox.send(1, "12345"));
    try std.testing.expectEqual(@as(usize, 1), mailbox.len());
    try std.testing.expectEqual(@as(usize, 4), mailbox.queuedBytes());

    const received = try mailbox.receive();
    defer std.testing.allocator.free(received.payload);
    try std.testing.expectEqual(@as(usize, 0), mailbox.queuedBytes());
}

test "mailbox — aggregate byte limit and clear accounting" {
    var mailbox = Mailbox.initWithLimits(std.testing.allocator, .{
        .max_messages = 4,
        .max_payload_bytes = 4,
        .max_queued_bytes = 5,
    });
    defer mailbox.deinit();

    _ = try mailbox.send(null, "abc");
    try std.testing.expectError(MailboxError.ByteLimitExceeded, mailbox.send(null, "def"));
    try std.testing.expectEqual(@as(usize, 3), mailbox.queuedBytes());
    try std.testing.expectEqual(@as(usize, 1), mailbox.len());

    mailbox.clear();
    try std.testing.expectEqual(@as(usize, 0), mailbox.queuedBytes());
    try std.testing.expect(mailbox.isEmpty());
}

test "mailbox — maximum message identifier is used once before exhaustion" {
    var mailbox = Mailbox.init(std.testing.allocator);
    defer mailbox.deinit();
    mailbox.next_id = std.math.maxInt(MessageId);

    const last_id = try mailbox.send(null, "last valid id");
    try std.testing.expectEqual(std.math.maxInt(MessageId), last_id);
    try std.testing.expectEqual(@as(MessageId, 0), mailbox.next_id);
    try std.testing.expectError(MailboxError.IdExhausted, mailbox.send(null, "never queued"));
    try std.testing.expectEqual(@as(usize, 1), mailbox.len());
    try std.testing.expectEqual(@as(usize, 13), mailbox.queuedBytes());

    const last = try mailbox.receive();
    defer std.testing.allocator.free(last.payload);
    try std.testing.expectEqual(std.math.maxInt(MessageId), last.id);
    try std.testing.expectEqualStrings("last valid id", last.payload);
}

test "mailbox — dequeue is FIFO across repeated amortized compaction" {
    var mailbox = Mailbox.initWithLimits(std.testing.allocator, .{
        .max_messages = 256,
        .max_payload_bytes = 8,
        .max_queued_bytes = 2048,
    });
    defer mailbox.deinit();

    for (0..192) |i| {
        const payload = try std.fmt.allocPrint(std.testing.allocator, "{d}", .{i});
        defer std.testing.allocator.free(payload);
        const id = try mailbox.send(null, payload);
        try std.testing.expectEqual(@as(MessageId, @intCast(i + 1)), id);
    }

    for (0..192) |i| {
        const message = try mailbox.receive();
        defer std.testing.allocator.free(message.payload);
        const expected = try std.fmt.allocPrint(std.testing.allocator, "{d}", .{i});
        defer std.testing.allocator.free(expected);
        try std.testing.expectEqual(@as(MessageId, @intCast(i + 1)), message.id);
        try std.testing.expectEqualStrings(expected, message.payload);
    }

    try std.testing.expect(mailbox.isEmpty());
    try std.testing.expectEqual(@as(usize, 0), mailbox.len());
    try std.testing.expectEqual(@as(usize, 0), mailbox.queuedBytes());
    try std.testing.expectEqual(@as(usize, 0), mailbox.head);
    try std.testing.expectEqual(@as(usize, 0), mailbox.messages.items.len);
}
test "mailbox — clear and deinit free only live suffix after partial drain" {
    var mailbox = Mailbox.init(std.testing.allocator);
    defer mailbox.deinit();

    _ = try mailbox.send(null, "first");
    _ = try mailbox.send(null, "second");
    _ = try mailbox.send(null, "third");

    const first = try mailbox.receive();
    std.testing.allocator.free(first.payload);

    try std.testing.expectEqual(@as(usize, 2), mailbox.len());
    mailbox.clear();
    try std.testing.expect(mailbox.isEmpty());
    try std.testing.expectEqual(@as(usize, 0), mailbox.queuedBytes());
}

test "mailbox — sendOwned transfers the original buffer without copying" {
    var mailbox = Mailbox.init(std.testing.allocator);
    defer mailbox.deinit();

    const owned = try std.testing.allocator.dupe(u8, "owned payload");
    const original_ptr = owned.ptr;
    const id = try mailbox.sendOwned(7, owned);

    const queued = mailbox.peek().?;
    try std.testing.expectEqual(original_ptr, queued.payload.ptr);
    try std.testing.expectEqual(id, queued.id);

    const received = try mailbox.receive();
    try std.testing.expectEqual(original_ptr, received.payload.ptr);
    try std.testing.expectEqualStrings("owned payload", received.payload);
    std.testing.allocator.free(received.payload);
}

test "mailbox — sendOwned retains caller ownership when admission fails" {
    var mailbox = Mailbox.initWithLimits(std.testing.allocator, .{
        .max_messages = 0,
    });
    defer mailbox.deinit();

    const owned = try std.testing.allocator.dupe(u8, "still mine");
    const original_ptr = owned.ptr;
    try std.testing.expectError(MailboxError.Full, mailbox.sendOwned(null, owned));

    try std.testing.expectEqual(original_ptr, owned.ptr);
    try std.testing.expect(mailbox.isEmpty());
    try std.testing.expectEqual(@as(usize, 0), mailbox.queuedBytes());
    std.testing.allocator.free(owned);
}
