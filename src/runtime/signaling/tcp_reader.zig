const std = @import("std");
const protocol = @import("protocol.zig");
const framing = @import("framing.zig");

pub const MessageFn = *const fn (
    context: ?*anyopaque,
    message: protocol.Message,
) anyerror!void;

/// Traite tous les messages complets présents dans l'accumulateur.
/// Le callback ne doit pas conserver les slices du message après son retour.
pub fn processBytes(
    allocator: std.mem.Allocator,
    receiver: *framing.Receiver,
    bytes: []const u8,
    context: ?*anyopaque,
    on_message: MessageFn,
) !usize {
    try receiver.feed(bytes);

    var count: usize = 0;
    while (try receiver.pop()) |payload| {
        defer allocator.free(payload);

        var decoded = try protocol.decode(allocator, payload);
        defer decoded.deinit();

        try on_message(context, decoded.message);
        count += 1;
    }

    return count;
}

pub const StopFn = *const fn (context: ?*anyopaque) bool;

pub const Context = struct {
    allocator: std.mem.Allocator,
    stream: std.net.Stream,
    exiting: *const std.atomic.Value(bool),
    callback_context: ?*anyopaque,
    on_message: MessageFn,
    stop_context: ?*anyopaque = null,
    should_stop: ?StopFn = null,

    fn isStopped(self: *const Context) bool {
        if (self.exiting.load(.acquire)) return true;
        if (self.should_stop) |callback| {
            return callback(self.stop_context);
        }
        return false;
    }
};

/// Lit un socket TCP non bloquant jusqu'à fermeture ou arrêt demandé.
pub fn run(context: *Context) !void {
    var receiver = try framing.Receiver.init(context.allocator);
    defer receiver.deinit();

    var buffer: [8192]u8 = undefined;

    while (!context.isStopped()) {
        const n = context.stream.read(&buffer) catch |err| {
            if (err == error.WouldBlock) {
                std.Thread.sleep(std.time.ns_per_ms);
                continue;
            }
            return err;
        };

        if (n == 0) return error.ConnectionClosed;

        _ = try processBytes(
            context.allocator,
            &receiver,
            buffer[0..n],
            context.callback_context,
            context.on_message,
        );
    }
}

const TestSink = struct {
    count: usize = 0,
    last_kind: ?protocol.Kind = null,

    fn receive(
        context: ?*anyopaque,
        message: protocol.Message,
    ) anyerror!void {
        const self: *TestSink = @ptrCast(@alignCast(context.?));
        self.count += 1;
        self.last_kind = message.kind;
    }
};

fn makeFrame(allocator: std.mem.Allocator, kind: protocol.Kind) ![]u8 {
    const json = try protocol.encode(allocator, .{
        .kind = kind,
        .sender_peer_id = "00112233445566778899aabbccddeeff",
    });
    defer allocator.free(json);

    return framing.encodeFrame(allocator, json);
}

test "le lecteur reconstitue une trame fragmentee" {
    const allocator = std.testing.allocator;

    const frame = try makeFrame(allocator, .heartbeat);
    defer allocator.free(frame);

    var receiver = try framing.Receiver.init(allocator);
    defer receiver.deinit();

    var sink = TestSink{};

    const first_count = try processBytes(
        allocator,
        &receiver,
        frame[0..2],
        @ptrCast(&sink),
        TestSink.receive,
    );
    try std.testing.expectEqual(@as(usize, 0), first_count);
    try std.testing.expectEqual(@as(usize, 0), sink.count);

    const second_count = try processBytes(
        allocator,
        &receiver,
        frame[2..7],
        @ptrCast(&sink),
        TestSink.receive,
    );
    try std.testing.expectEqual(@as(usize, 0), second_count);

    const final_count = try processBytes(
        allocator,
        &receiver,
        frame[7..],
        @ptrCast(&sink),
        TestSink.receive,
    );
    try std.testing.expectEqual(@as(usize, 1), final_count);
    try std.testing.expectEqual(@as(usize, 1), sink.count);
    try std.testing.expectEqual(protocol.Kind.heartbeat, sink.last_kind.?);
}

test "le lecteur traite plusieurs trames dans une seule lecture" {
    const allocator = std.testing.allocator;

    const first = try makeFrame(allocator, .heartbeat);
    defer allocator.free(first);

    const second = try makeFrame(allocator, .register);
    defer allocator.free(second);

    const combined = try allocator.alloc(u8, first.len + second.len);
    defer allocator.free(combined);

    @memcpy(combined[0..first.len], first);
    @memcpy(combined[first.len..], second);

    var receiver = try framing.Receiver.init(allocator);
    defer receiver.deinit();

    var sink = TestSink{};

    const count = try processBytes(
        allocator,
        &receiver,
        combined,
        @ptrCast(&sink),
        TestSink.receive,
    );

    try std.testing.expectEqual(@as(usize, 2), count);
    try std.testing.expectEqual(@as(usize, 2), sink.count);
    try std.testing.expectEqual(protocol.Kind.register, sink.last_kind.?);
    try std.testing.expectEqual(@as(usize, 0), receiver.pendingBytes());
}

test "le lecteur rejette un message JSON invalide" {
    const allocator = std.testing.allocator;

    const frame = try framing.encodeFrame(allocator, "{invalid");
    defer allocator.free(frame);

    var receiver = try framing.Receiver.init(allocator);
    defer receiver.deinit();

    var sink = TestSink{};

    try std.testing.expectError(
        error.SyntaxError,
        processBytes(
            allocator,
            &receiver,
            frame,
            @ptrCast(&sink),
            TestSink.receive,
        ),
    );
    try std.testing.expectEqual(@as(usize, 0), sink.count);
}
