const std = @import("std");
const queue_mod = @import("outbound_queue.zig");
const writer = @import("writer.zig");

pub const Context = struct {
    stream: std.net.Stream,
    exiting: *const std.atomic.Value(bool),
};

/// Écrit intégralement une trame sur un socket non bloquant.
pub fn writeAll(
    context: ?*anyopaque,
    bytes: []const u8,
) anyerror!void {
    const ctx: *Context = @ptrCast(@alignCast(context.?));

    var offset: usize = 0;
    while (offset < bytes.len) {
        if (ctx.exiting.load(.acquire)) return error.ShuttingDown;

        const written = ctx.stream.write(bytes[offset..]) catch |err| {
            if (err == error.WouldBlock) {
                std.Thread.sleep(std.time.ns_per_ms);
                continue;
            }
            return err;
        };

        if (written == 0) return error.ConnectionClosed;
        offset += written;
    }
}

/// Consomme la file jusqu'à son drainage ou jusqu'à une erreur réseau.
pub fn run(
    queue: *queue_mod.OutboundQueue,
    context: *Context,
) anyerror!void {
    try writer.run(queue, @ptrCast(context), writeAll);
}

test "le writer transmet une file complète sur TCP loopback" {
    const allocator = std.testing.allocator;

    const address = std.net.Address.parseIp4("127.0.0.1", 0) catch unreachable;
    var listener = try address.listen(.{ .reuse_address = true });
    defer listener.deinit();

    const port = listener.listen_address.getPort();
    const client = try std.net.tcpConnectToHost(allocator, "127.0.0.1", port);
    defer client.close();

    const connection = try listener.accept();
    defer connection.stream.close();

    var queue = queue_mod.OutboundQueue.init(allocator);
    defer queue.deinit();

    var exiting = std.atomic.Value(bool).init(false);
    var context = Context{
        .stream = connection.stream,
        .exiting = &exiting,
    };

    try queue.push("premiere-trame");
    try queue.push("deuxieme-trame");
    queue.close();

    try run(&queue, &context);

    const expected = "premiere-tramedeuxieme-trame";
    var received: [expected.len]u8 = undefined;
    var offset: usize = 0;

    while (offset < received.len) {
        const n = try client.read(received[offset..]);
        if (n == 0) return error.ConnectionClosed;
        offset += n;
    }

    try std.testing.expectEqualStrings(expected, &received);
    try std.testing.expectEqual(@as(usize, 0), queue.bytesLen());
}
