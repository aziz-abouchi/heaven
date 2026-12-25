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

pub const Mailbox = struct {
    allocator: std.mem.Allocator,
    messages: std.ArrayListUnmanaged(Message) = .{},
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
        for (self.messages.items) |message| {
            self.allocator.free(message.payload);
        }
        self.messages.deinit(self.allocator);
        self.queued_bytes = 0;
    }

    pub fn len(self: *const Mailbox) usize {
        return self.messages.items.len;
    }

    pub fn isEmpty(self: *const Mailbox) bool {
        return self.messages.items.len == 0;
    }

    pub fn queuedBytes(self: *const Mailbox) usize {
        return self.queued_bytes;
    }

    pub fn send(
        self: *Mailbox,
        sender: ?ActorId,
        payload: []const u8,
    ) !MessageId {
        if (self.limits.max_messages) |limit| {
            if (self.messages.items.len >= limit) return MailboxError.Full;
        }
        if (self.limits.max_payload_bytes) |limit| {
            if (payload.len > limit) return MailboxError.PayloadTooLarge;
        }

        const next_queued = std.math.add(usize, self.queued_bytes, payload.len) catch
            return MailboxError.OutOfMemory;
        if (self.limits.max_queued_bytes) |limit| {
            if (next_queued > limit) return MailboxError.ByteLimitExceeded;
        }

        const following_id = std.math.add(MessageId, self.next_id, 1) catch
            return MailboxError.IdExhausted;
        const owned = try self.allocator.dupe(u8, payload);
        errdefer self.allocator.free(owned);

        try self.messages.append(self.allocator, .{
            .id = self.next_id,
            .sender = sender,
            .payload = owned,
        });

        const id = self.next_id;
        self.next_id = following_id;
        self.queued_bytes = next_queued;
        return id;
    }

    pub fn receive(self: *Mailbox) !Message {
        if (self.messages.items.len == 0) return MailboxError.Empty;

        const message = self.messages.orderedRemove(0);
        self.queued_bytes -= message.payload.len;
        return message;
    }

    pub fn peek(self: *const Mailbox) ?*const Message {
        if (self.messages.items.len == 0) return null;
        return &self.messages.items[0];
    }

    pub fn clear(self: *Mailbox) void {
        for (self.messages.items) |message| {
            self.allocator.free(message.payload);
        }
        self.messages.clearRetainingCapacity();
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

test "mailbox — message identifiers fail before wrapping" {
    var mailbox = Mailbox.init(std.testing.allocator);
    defer mailbox.deinit();
    mailbox.next_id = std.math.maxInt(MessageId);

    try std.testing.expectError(MailboxError.IdExhausted, mailbox.send(null, "never queued"));
    try std.testing.expect(mailbox.isEmpty());
    try std.testing.expectEqual(@as(usize, 0), mailbox.queuedBytes());
}
