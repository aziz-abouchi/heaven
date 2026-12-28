// Bounded newline-delimited JSON-RPC framing for MCP stdio.
const std = @import("std");

pub const MAX_FRAME_BYTES: usize = 1024 * 1024;

/// Complete a write even when the underlying stream accepts only a prefix.
pub fn writeAll(writer: anytype, bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const written = try writer.write(bytes[offset..]);
        if (written == 0) return error.WriteZero;
        offset += written;
    }
}

pub const FrameBuffer = struct {
    allocator: std.mem.Allocator,
    pending: std.ArrayListUnmanaged(u8) = .{},
    /// Offset of the next unread frame; consumed prefixes are compacted once
    /// on the next append instead of memmoving the tail for every frame.
    head: usize = 0,
    tail_len: usize = 0,

    pub fn init(allocator: std.mem.Allocator) FrameBuffer {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *FrameBuffer) void {
        self.pending.deinit(self.allocator);
        self.* = undefined;
    }

    /// Append arbitrary OS read fragments. The limit applies to each frame,
    /// not to the total bytes in a read containing multiple frames.
    pub fn append(self: *FrameBuffer, bytes: []const u8) !void {
        var next_tail_len = self.tail_len;
        for (bytes) |byte| {
            if (byte == '\n') {
                next_tail_len = 0;
            } else {
                next_tail_len += 1;
                if (next_tail_len > MAX_FRAME_BYTES) return error.FrameTooLarge;
            }
        }

        // Reclaim all consumed frames once per append. popFrame itself only
        // advances head, avoiding quadratic memmoves for a batch of frames.
        if (self.head > 0) {
            const remaining = self.pending.items.len - self.head;
            std.mem.copyForwards(u8, self.pending.items[0..remaining], self.pending.items[self.head..]);
            self.pending.items.len = remaining;
            self.head = 0;
        }
        try self.pending.appendSlice(self.allocator, bytes);
        self.tail_len = next_tail_len;
    }

    /// Return the next complete frame, excluding LF and optional CR.
    /// The returned slice is owned by the caller.
    pub fn popFrame(self: *FrameBuffer) !?[]u8 {
        const relative_newline = std.mem.indexOfScalar(u8, self.pending.items[self.head..], '\n') orelse return null;
        const newline = self.head + relative_newline;
        var frame = self.pending.items[self.head..newline];
        if (frame.len > 0 and frame[frame.len - 1] == '\r') {
            frame = frame[0 .. frame.len - 1];
        }
        const trimmed = std.mem.trim(u8, frame, " \t\r");
        const owned = try self.allocator.dupe(u8, trimmed);

        self.head = newline + 1;
        if (self.head == self.pending.items.len) {
            self.pending.items.len = 0;
            self.head = 0;
        }
        return owned;
    }

    /// EOF is valid only between frames. A partial JSON-RPC message is fatal.
    pub fn finish(self: *const FrameBuffer) !void {
        if (self.tail_len != 0) return error.IncompleteFrame;
    }
};

test "framing is independent of every read boundary" {
    const allocator = std.testing.allocator;
    const message = "{\"jsonrpc\":\"2.0\",\"id\":\"alpha\",\"method\":\"initialize\"}";
    for (0..message.len + 1) |split| {
        var frames = FrameBuffer.init(allocator);
        defer frames.deinit();
        try frames.append(message[0..split]);
        try std.testing.expect((try frames.popFrame()) == null);
        try frames.append(message[split..]);
        try frames.append("\n");
        const frame = (try frames.popFrame()).?;
        defer allocator.free(frame);
        try std.testing.expectEqualStrings(message, frame);
        try std.testing.expect((try frames.popFrame()) == null);
        try frames.finish();
    }
}

test "multiple frames in one read and partial tail" {
    const allocator = std.testing.allocator;
    var frames = FrameBuffer.init(allocator);
    defer frames.deinit();
    try frames.append("{\"id\":1}\r\n{\"id\":2}\npartial");
    const first = (try frames.popFrame()).?;
    defer allocator.free(first);
    try std.testing.expectEqualStrings("{\"id\":1}", first);
    const second = (try frames.popFrame()).?;
    defer allocator.free(second);
    try std.testing.expectEqualStrings("{\"id\":2}", second);
    try std.testing.expect((try frames.popFrame()) == null);
    try std.testing.expectError(error.IncompleteFrame, frames.finish());
}

test "frame size is bounded without rejecting multiple small frames" {
    const allocator = std.testing.allocator;
    var frames = FrameBuffer.init(allocator);
    defer frames.deinit();
    const pair = "{\"id\":1}\n{\"id\":2}\n";
    try frames.append(pair);
    const first = (try frames.popFrame()).?;
    defer allocator.free(first);
    const second = (try frames.popFrame()).?;
    defer allocator.free(second);

    const oversized = try allocator.alloc(u8, MAX_FRAME_BYTES + 1);
    defer allocator.free(oversized);
    @memset(oversized, 'x');
    try std.testing.expectError(error.FrameTooLarge, frames.append(oversized));
    try std.testing.expectEqual(@as(usize, 0), frames.pending.items.len);
}

test "empty lines and CRLF are handled" {
    const allocator = std.testing.allocator;
    var frames = FrameBuffer.init(allocator);
    defer frames.deinit();
    try frames.append("\r\n {\"id\":3} \r\n");
    const empty = (try frames.popFrame()).?;
    defer allocator.free(empty);
    try std.testing.expectEqual(@as(usize, 0), empty.len);
    const message = (try frames.popFrame()).?;
    defer allocator.free(message);
    try std.testing.expectEqualStrings("{\"id\":3}", message);
    try frames.finish();
}

test "writeAll retries partial writes until the frame is complete" {
    const PartialWriter = struct {
        output: *std.ArrayListUnmanaged(u8),
        allocator: std.mem.Allocator,
        max_chunk: usize,
        pub fn write(self: *@This(), bytes: []const u8) !usize {
            const count = @min(bytes.len, self.max_chunk);
            try self.output.appendSlice(self.allocator, bytes[0..count]);
            return count;
        }
    };
    const allocator = std.testing.allocator;
    var output: std.ArrayListUnmanaged(u8) = .{};
    defer output.deinit(allocator);
    var writer = PartialWriter{ .output = &output, .allocator = allocator, .max_chunk = 2 };
    try writeAll(&writer, "abcdef");
    try std.testing.expectEqualStrings("abcdef", output.items);
}

test "writeAll fails closed on zero progress and stream errors" {
    const ZeroWriter = struct {
        pub fn write(_: *@This(), _: []const u8) !usize {
            return 0;
        }
    };
    const ErrorWriter = struct {
        pub fn write(_: *@This(), _: []const u8) !usize {
            return error.BrokenPipe;
        }
    };
    var zero = ZeroWriter{};
    var broken = ErrorWriter{};
    try std.testing.expectError(error.WriteZero, writeAll(&zero, "x"));
    try std.testing.expectError(error.BrokenPipe, writeAll(&broken, "x"));
}


test "frame buffer compacts consumed prefixes once before appending a partial tail" {
    const allocator = std.testing.allocator;
    var frames = FrameBuffer.init(allocator);
    defer frames.deinit();

    try frames.append("{\"id\":1}\npart");
    const first = (try frames.popFrame()).?;
    defer allocator.free(first);
    try std.testing.expectEqualStrings("{\"id\":1}", first);

    try frames.append("ial\n");
    const second = (try frames.popFrame()).?;
    defer allocator.free(second);
    try std.testing.expectEqualStrings("partial", second);
    try std.testing.expect((try frames.popFrame()) == null);
    try frames.finish();
}
