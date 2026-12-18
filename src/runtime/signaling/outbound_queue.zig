const std = @import("std");

pub const MAX_MESSAGES: usize = 256;
pub const MAX_QUEUED_BYTES: usize = 4 * 1024 * 1024;

pub const OutboundQueue = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayListUnmanaged([]u8) = .{},
    queued_bytes: usize = 0,
    closed: bool = false,
    mutex: std.Thread.Mutex = .{},
    condition: std.Thread.Condition = .{},

    pub fn init(allocator: std.mem.Allocator) OutboundQueue {
        return .{ .allocator = allocator };
    }

    /// À appeler après l'arrêt du consommateur.
    pub fn deinit(self: *OutboundQueue) void {
        self.close();

        for (self.items.items) |item| {
            self.allocator.free(item);
        }
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    /// Copie et place une trame complète dans la file.
    pub fn push(self: *OutboundQueue, frame: []const u8) !void {
        if (frame.len == 0) return error.EmptyFrame;
        if (frame.len > MAX_QUEUED_BYTES) return error.FrameTooLarge;

        self.mutex.lock();
        defer self.mutex.unlock();

        if (self.closed) return error.QueueClosed;
        if (self.items.items.len >= MAX_MESSAGES) return error.QueueFull;
        if (frame.len > MAX_QUEUED_BYTES - self.queued_bytes)
            return error.QueueFull;

        const owned = try self.allocator.dupe(u8, frame);
        errdefer self.allocator.free(owned);

        try self.items.ensureUnusedCapacity(self.allocator, 1);
        self.items.appendAssumeCapacity(owned);
        self.queued_bytes += owned.len;

        self.condition.signal();
    }

    /// Attend une trame ou la fermeture de la file.
    /// Le slice retourné appartient à l'appelant.
    pub fn pop(self: *OutboundQueue) ?[]u8 {
        self.mutex.lock();
        defer self.mutex.unlock();

        while (self.items.items.len == 0 and !self.closed) {
            self.condition.wait(&self.mutex);
        }

        if (self.items.items.len == 0) return null;

        const frame = self.items.orderedRemove(0);
        self.queued_bytes -= frame.len;
        return frame;
    }

    /// Réveille les consommateurs et interdit toute nouvelle insertion.
    pub fn close(self: *OutboundQueue) void {
        self.mutex.lock();
        defer self.mutex.unlock();

        self.closed = true;
        self.condition.broadcast();
    }

    pub fn len(self: *OutboundQueue) usize {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.items.items.len;
    }

    pub fn bytesLen(self: *OutboundQueue) usize {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.queued_bytes;
    }

    pub fn isClosed(self: *OutboundQueue) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.closed;
    }
};

test "push copie les données et pop transfère leur propriété" {
    var queue = OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    var source = [_]u8{ 1, 2, 3, 4 };
    try queue.push(&source);

    source[0] = 99;

    const received = queue.pop().?;
    defer std.testing.allocator.free(received);

    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3, 4 }, received);
    try std.testing.expectEqual(@as(usize, 0), queue.bytesLen());
}

test "préserve l'ordre FIFO" {
    var queue = OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    try queue.push("premier");
    try queue.push("deuxieme");
    try queue.push("troisieme");

    const first = queue.pop().?;
    defer std.testing.allocator.free(first);
    const second = queue.pop().?;
    defer std.testing.allocator.free(second);
    const third = queue.pop().?;
    defer std.testing.allocator.free(third);

    try std.testing.expectEqualStrings("premier", first);
    try std.testing.expectEqualStrings("deuxieme", second);
    try std.testing.expectEqualStrings("troisieme", third);
}

test "refuse les trames vides" {
    var queue = OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    try std.testing.expectError(error.EmptyFrame, queue.push(""));
}

test "refuse une trame trop volumineuse" {
    var queue = OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    const oversized = try std.testing.allocator.alloc(u8, MAX_QUEUED_BYTES + 1);
    defer std.testing.allocator.free(oversized);

    try std.testing.expectError(error.FrameTooLarge, queue.push(oversized));
}

test "la fermeture interdit les nouvelles insertions" {
    var queue = OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    try queue.push("avant");
    queue.close();

    try std.testing.expectError(error.QueueClosed, queue.push("apres"));

    const frame = queue.pop().?;
    defer std.testing.allocator.free(frame);
    try std.testing.expectEqualStrings("avant", frame);

    try std.testing.expect(queue.pop() == null);
}

test "la fermeture réveille un consommateur bloqué" {
    const Context = struct {
        queue: *OutboundQueue,
        returned: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

        fn consume(self: *@This()) void {
            const result = self.queue.pop();
            if (result) |frame| {
                self.queue.allocator.free(frame);
            }
            self.returned.store(true, .release);
        }
    };

    var queue = OutboundQueue.init(std.testing.allocator);
    defer queue.deinit();

    var context = Context{ .queue = &queue };
    const thread = try std.Thread.spawn(.{}, Context.consume, .{&context});

    std.Thread.sleep(10 * std.time.ns_per_ms);
    queue.close();
    thread.join();

    try std.testing.expect(context.returned.load(.acquire));
}
