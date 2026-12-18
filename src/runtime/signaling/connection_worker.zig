const std = @import("std");
const server_mod = @import("server.zig");
const queue_mod = @import("outbound_queue.zig");
const handler_mod = @import("session_handler.zig");
const reader = @import("tcp_reader.zig");
const writer = @import("tcp_writer.zig");

const WriterState = struct {
    queue: *queue_mod.OutboundQueue,
    context: *writer.Context,
    stop: *std.atomic.Value(bool),
};

fn writerMain(state: *WriterState) void {
    writer.run(state.queue, state.context) catch {};
    state.stop.store(true, .release);
    // Réveille le lecteur si le writer s'arrête prématurément.
    state.queue.close();
}

fn shouldStop(context: ?*anyopaque) bool {
    const queue: *queue_mod.OutboundQueue = @ptrCast(@alignCast(context.?));
    return queue.isClosed();
}

const HandlerContext = struct {
    handler: *handler_mod.Handler,
    session_id: u64,
};

fn onMessage(
    context: ?*anyopaque,
    message: @import("protocol.zig").Message,
) anyerror!void {
    const ctx: *HandlerContext = @ptrCast(@alignCast(context.?));
    try ctx.handler.handle(ctx.session_id, message);
}

/// Prend possession du socket jusqu'à la fin du worker.
/// Le socket doit être non bloquant.
pub fn run(
    allocator: std.mem.Allocator,
    server: *server_mod.Server,
    stream: std.net.Stream,
    exiting: *const std.atomic.Value(bool),
) !void {
    defer stream.close();

    const opened = try server.openSession();
    const session_id = opened.id;
    const queue = try server.outboundQueue(session_id);

    var stop = std.atomic.Value(bool).init(false);
    var write_context = writer.Context{
        .stream = stream,
        .exiting = &stop,
    };

    var writer_state = WriterState{
        .queue = queue,
        .context = &write_context,
        .stop = &stop,
    };

    var handler = handler_mod.Handler.init(allocator, server);

    var writer_thread: ?std.Thread = null;
    defer {
        stop.store(true, .release);
        queue.close();
        if (writer_thread) |thread| thread.join();

        // Seule une déconnexion propriétaire de l'identité produit peer_left.
        if (server.disconnectPeer(session_id) catch null) |departed| {
            handler.broadcastPeerLeft(&departed) catch {};
        }
    }

    writer_thread = try std.Thread.spawn(.{}, writerMain, .{&writer_state});

    var handler_context = HandlerContext{
        .handler = &handler,
        .session_id = session_id,
    };

    var read_context = reader.Context{
        .allocator = allocator,
        .stream = stream,
        .exiting = exiting,
        .callback_context = @ptrCast(&handler_context),
        .on_message = onMessage,
        .stop_context = @ptrCast(queue),
        .should_stop = shouldStop,
    };

    reader.run(&read_context) catch {};

    stop.store(true, .release);
    queue.close();
    if (writer_thread) |thread| {
        thread.join();
        writer_thread = null;
    }
}

const WorkerTest = struct {
    allocator: std.mem.Allocator,
    server: *server_mod.Server,
    stream: std.net.Stream,
    exiting: *const std.atomic.Value(bool),
    failure: ?anyerror = null,

    fn run(context: *WorkerTest) void {
        runWorker(
            context.allocator,
            context.server,
            context.stream,
            context.exiting,
        ) catch |err| {
            context.failure = err;
        };
    }
};

fn runWorker(
    allocator: std.mem.Allocator,
    server: *server_mod.Server,
    stream: std.net.Stream,
    exiting: *const std.atomic.Value(bool),
) !void {
    try run(allocator, server, stream, exiting);
}

test "une fermeture TCP termine le worker et retire sa session" {
    const allocator = std.testing.allocator;

    const address = try std.net.Address.parseIp4("127.0.0.1", 0);
    var listener = try address.listen(.{ .reuse_address = true });
    defer listener.deinit();

    const port = listener.listen_address.getPort();
    const client = try std.net.tcpConnectToHost(allocator, "127.0.0.1", port);

    const accepted = try listener.accept();

    var server = server_mod.Server.init(allocator);
    defer server.deinit();

    var exiting = std.atomic.Value(bool).init(false);
    var context = WorkerTest{
        .allocator = allocator,
        .server = &server,
        .stream = accepted.stream,
        .exiting = &exiting,
    };

    const thread = try std.Thread.spawn(.{}, WorkerTest.run, .{&context});

    client.close();
    thread.join();

    try std.testing.expect(context.failure == null);
    try std.testing.expectEqual(@as(usize, 0), server.sessionCount());
    try std.testing.expectEqual(@as(usize, 0), server.peerCount());
}
