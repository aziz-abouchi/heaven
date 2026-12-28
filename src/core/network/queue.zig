const std = @import("std");
const platform = @import("platform");

pub const Message = struct {
    peer_id: [16]u8,
    msg_type: MessageType,
    payload: []const u8,
    timestamp: u64,
};

pub const MessageType = enum(u8) {
    handshake = 1,
    egraph_sync = 2,
    proof_request = 3,
    proof_result = 4,
    work_steal_request = 5,
    work_steal_response = 6,
    _,
};

pub const MessageQueue = struct {
    buffer: std.ArrayListUnmanaged(Message) = .{},
    allocator: std.mem.Allocator,
    max_capacity: usize,
    max_bytes: usize = 16 * 1024 * 1024,
    queued_bytes: usize = 0,
    mutex: MutexType = .{},

    const MutexType = if (platform.target.is_wasm) WasmMutex else StdMutex;

    const WasmMutex = struct {
        pub fn lock(_: *WasmMutex) void {}
        pub fn unlock(_: *WasmMutex) void {}
        pub fn tryLock(_: *WasmMutex) bool {
            return true;
        }
    };

    const StdMutex = platform.Thread.Mutex;

    pub fn init(allocator: std.mem.Allocator, max_capacity: usize) MessageQueue {
        return initWithLimits(allocator, max_capacity, 16 * 1024 * 1024);
    }

    pub fn initWithLimits(
        allocator: std.mem.Allocator,
        max_capacity: usize,
        max_bytes: usize,
    ) MessageQueue {
        return .{
            .allocator = allocator,
            .max_capacity = max_capacity,
            .max_bytes = max_bytes,
        };
    }

    pub fn deinit(self: *MessageQueue) void {
        for (self.buffer.items) |msg| {
            self.allocator.free(msg.payload);
        }
        self.buffer.deinit(self.allocator);
    }

    pub fn push(self: *MessageQueue, msg: Message) !void {
        self.mutex.lock();
        defer self.mutex.unlock();

        if (self.max_capacity == 0 or self.max_bytes == 0) return error.QueueDisabled;
        if (msg.payload.len > self.max_bytes) return error.MessageTooLarge;

        // Reserve before evicting: allocation failure must not discard
        // already queued messages. A full buffer already has room after one
        // eviction, so it needs no additional allocation.
        if (self.buffer.items.len < self.max_capacity) {
            try self.buffer.ensureUnusedCapacity(self.allocator, 1);
        }

        // Keep both message count and retained payload bytes bounded. Preserve
        // the existing drop-oldest policy when pressure requires eviction.
        while (self.buffer.items.len >= self.max_capacity or
            self.queued_bytes > self.max_bytes - msg.payload.len)
        {
            if (self.buffer.items.len == 0) return error.MessageTooLarge;
            const oldest = self.buffer.orderedRemove(0);
            self.queued_bytes -= oldest.payload.len;
            self.allocator.free(oldest.payload);
        }
        self.buffer.appendAssumeCapacity(msg);
        self.queued_bytes += msg.payload.len;
    }

    pub fn pop(self: *MessageQueue) ?Message {
        self.mutex.lock();
        defer self.mutex.unlock();

        if (self.buffer.items.len == 0) return null;
        const msg = self.buffer.orderedRemove(0);
        self.queued_bytes -= msg.payload.len;
        return msg;
    }

    pub fn len(self: *MessageQueue) usize {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.buffer.items.len;
    }
};

test "MessageQueue bounds retained payload bytes and evicts oldest" {
    const allocator = std.testing.allocator;
    var queue = MessageQueue.initWithLimits(allocator, 8, 5);
    defer queue.deinit();

    const first = try allocator.dupe(u8, "abc");
    try queue.push(.{
        .peer_id = [_]u8{0} ** 16,
        .msg_type = .proof_request,
        .payload = first,
        .timestamp = 1,
    });
    const second = try allocator.dupe(u8, "def");
    try queue.push(.{
        .peer_id = [_]u8{0} ** 16,
        .msg_type = .proof_result,
        .payload = second,
        .timestamp = 2,
    });

    try std.testing.expectEqual(@as(usize, 1), queue.len());
    try std.testing.expectEqual(@as(usize, 3), queue.queued_bytes);
    const received = queue.pop().?;
    defer allocator.free(received.payload);
    try std.testing.expectEqualStrings("def", received.payload);
    try std.testing.expectEqual(@as(usize, 0), queue.queued_bytes);
}

test "MessageQueue rejects oversized payload without evicting retained messages" {
    const allocator = std.testing.allocator;
    var queue = MessageQueue.initWithLimits(allocator, 8, 4);
    defer queue.deinit();

    const first = try allocator.dupe(u8, "abc");
    try queue.push(.{
        .peer_id = [_]u8{0} ** 16,
        .msg_type = .proof_request,
        .payload = first,
        .timestamp = 1,
    });
    const too_large = try allocator.dupe(u8, "12345");
    try std.testing.expectError(error.MessageTooLarge, queue.push(.{
        .peer_id = [_]u8{0} ** 16,
        .msg_type = .proof_result,
        .payload = too_large,
        .timestamp = 2,
    }));
    allocator.free(too_large);
    try std.testing.expectEqual(@as(usize, 1), queue.len());
    try std.testing.expectEqual(@as(usize, 3), queue.queued_bytes);
}
