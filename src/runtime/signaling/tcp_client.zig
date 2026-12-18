const std = @import("std");
const platform = @import("platform");
const protocol = @import("protocol.zig");
const framing = @import("framing.zig");
const queue_mod = @import("outbound_queue.zig");
const reader = @import("tcp_reader.zig");
const writer = @import("tcp_writer.zig");

pub const MessageFn = reader.MessageFn;

pub const TcpClient = struct {
    allocator: std.mem.Allocator,
    peer_id: []u8,
    callback_context: ?*anyopaque,
    on_message: MessageFn,

    stream: ?std.net.Stream = null,
    queue: queue_mod.OutboundQueue,
    exiting: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

    reader_context: ?reader.Context = null,
    writer_context: ?writer.Context = null,
    reader_thread: ?std.Thread = null,
    writer_thread: ?std.Thread = null,

    pub fn init(
        allocator: std.mem.Allocator,
        peer_id: []const u8,
        callback_context: ?*anyopaque,
        on_message: MessageFn,
    ) !TcpClient {
        if (!protocol.isValidPeerId(peer_id)) return error.InvalidPeerId;

        return .{
            .allocator = allocator,
            .peer_id = try allocator.dupe(u8, peer_id),
            .callback_context = callback_context,
            .on_message = on_message,
            .queue = queue_mod.OutboundQueue.init(allocator),
        };
    }

    fn requestStop(self: *TcpClient) void {
        self.exiting.store(true, .release);
        self.queue.close();
    }

    fn writerMain(self: *TcpClient) void {
        if (self.writer_context) |*context| {
            tcpWriterRun(&self.queue, context) catch {};
        }
        self.requestStop();
    }

    fn readerMain(self: *TcpClient) void {
        if (self.reader_context) |*context| {
            reader.run(context) catch {};
        }
        self.requestStop();
    }

    fn tcpWriterRun(
        queue: *queue_mod.OutboundQueue,
        context: *writer.Context,
    ) !void {
        try writer.run(queue, context);
    }

    /// Une instance représente une seule session TCP.
    /// Pour se reconnecter, créer une nouvelle instance.
    pub fn connect(
        self: *TcpClient,
        host: []const u8,
        port: u16,
    ) !void {
        if (self.stream != null) return error.AlreadyConnected;
        if (self.exiting.load(.acquire)) return error.ClientStopped;

        const connection = try std.net.tcpConnectToHost(
            self.allocator,
            host,
            port,
        );
        var connection_owned = true;
        errdefer if (connection_owned) connection.close();

        try platform.setNonBlocking(connection.handle);

        const json = try protocol.encode(self.allocator, .{
            .kind = .register,
            .sender_peer_id = self.peer_id,
        });
        defer self.allocator.free(json);

        const frame = try framing.encodeFrame(self.allocator, json);
        defer self.allocator.free(frame);

        try self.queue.push(frame);

        self.stream = connection;
        connection_owned = false;
        errdefer {
            self.requestStop();
            if (self.reader_thread) |thread| {
                thread.join();
                self.reader_thread = null;
            }
            if (self.writer_thread) |thread| {
                thread.join();
                self.writer_thread = null;
            }
            if (self.stream) |stream| {
                stream.close();
                self.stream = null;
            }
        }
        self.writer_context = .{
            .stream = connection,
            .exiting = &self.exiting,
        };
        self.reader_context = .{
            .allocator = self.allocator,
            .stream = connection,
            .exiting = &self.exiting,
            .callback_context = self.callback_context,
            .on_message = self.on_message,
        };

        self.writer_thread = try std.Thread.spawn(
            .{},
            writerMain,
            .{self},
        );

        self.reader_thread = try std.Thread.spawn(
            .{},
            readerMain,
            .{self},
        );
    }

    pub fn send(self: *TcpClient, message: protocol.Message) !void {
        if (self.stream == null) return error.NotConnected;
        if (self.exiting.load(.acquire)) return error.ClientStopped;

        if (!std.mem.eql(u8, message.sender_peer_id, self.peer_id))
            return error.SenderMismatch;

        const json = try protocol.encode(self.allocator, message);
        defer self.allocator.free(json);

        const frame = try framing.encodeFrame(self.allocator, json);
        defer self.allocator.free(frame);

        try self.queue.push(frame);
    }

    /// Arrête les deux threads avant de fermer le socket et de libérer la file.
    pub fn stop(self: *TcpClient) void {
        self.requestStop();

        if (self.reader_thread) |thread| {
            thread.join();
            self.reader_thread = null;
        }

        if (self.writer_thread) |thread| {
            thread.join();
            self.writer_thread = null;
        }

        if (self.stream) |stream| {
            stream.close();
            self.stream = null;
        }
    }

    pub fn deinit(self: *TcpClient) void {
        self.stop();
        self.queue.deinit();
        self.allocator.free(self.peer_id);
        self.* = undefined;
    }
};

fn testReadExact(stream: std.net.Stream, buffer: []u8) !void {
    var offset: usize = 0;
    while (offset < buffer.len) {
        const n = try stream.read(buffer[offset..]);
        if (n == 0) return error.ConnectionClosed;
        offset += n;
    }
}

fn testWriteExact(stream: std.net.Stream, bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const n = try stream.write(bytes[offset..]);
        if (n == 0) return error.ConnectionClosed;
        offset += n;
    }
}

fn testReadFrame(allocator: std.mem.Allocator, stream: std.net.Stream) ![]u8 {
    var header: [4]u8 = undefined;
    try testReadExact(stream, &header);
    const len = (@as(usize, header[0]) << 24) |
        (@as(usize, header[1]) << 16) |
        (@as(usize, header[2]) << 8) |
        @as(usize, header[3]);
    if (len == 0 or len > framing.MAX_FRAME_SIZE)
        return error.InvalidFrameSize;
    const payload = try allocator.alloc(u8, len);
    errdefer allocator.free(payload);
    try testReadExact(stream, payload);
    return payload;
}

fn testSendMessage(
    allocator: std.mem.Allocator,
    stream: std.net.Stream,
    message: protocol.Message,
) !void {
    const json = try protocol.encode(allocator, message);
    defer allocator.free(json);
    const frame = try framing.encodeFrame(allocator, json);
    defer allocator.free(frame);
    try testWriteExact(stream, frame);
}

test "le client s'enregistre, échange des messages et s'arrête proprement" {
    const allocator = std.testing.allocator;
    const peer_id = "00112233445566778899aabbccddeeff";

    const Server = struct {
        allocator: std.mem.Allocator,
        listener: *std.net.Server,
        failed: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

        fn run(self: *@This()) void {
            self.serve() catch self.failed.store(true, .release);
        }

        fn serve(self: *@This()) !void {
            const connection = try self.listener.accept();
            defer connection.stream.close();

            const register_json = try testReadFrame(self.allocator, connection.stream);
            defer self.allocator.free(register_json);
            var register = try protocol.decode(self.allocator, register_json);
            defer register.deinit();

            if (register.message.kind != .register or
                !std.mem.eql(u8, register.message.sender_peer_id, peer_id))
                return error.InvalidRegister;

            try testSendMessage(self.allocator, connection.stream, .{
                .kind = .registered,
                .sender_peer_id = peer_id,
                .request_id = "registration-1",
            });
            try testSendMessage(self.allocator, connection.stream, .{
                .kind = .peer_list,
                .sender_peer_id = peer_id,
                .payload = "[]",
            });

            const heartbeat_json = try testReadFrame(self.allocator, connection.stream);
            defer self.allocator.free(heartbeat_json);
            var heartbeat = try protocol.decode(self.allocator, heartbeat_json);
            defer heartbeat.deinit();

            if (heartbeat.message.kind != .heartbeat or
                !std.mem.eql(u8, heartbeat.message.sender_peer_id, peer_id))
                return error.InvalidHeartbeat;
        }
    };

    const Sink = struct {
        registered: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        peer_list: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

        fn receive(context: ?*anyopaque, message: protocol.Message) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(context.?));
            switch (message.kind) {
                .registered => self.registered.store(true, .release),
                .peer_list => self.peer_list.store(true, .release),
                else => {},
            }
        }
    };

    const address = try std.net.Address.parseIp4("127.0.0.1", 0);
    var listener = try address.listen(.{ .reuse_address = true });
    defer listener.deinit();

    var server = Server{ .allocator = allocator, .listener = &listener };
    const server_thread = try std.Thread.spawn(.{}, Server.run, .{&server});

    var sink = Sink{};
    var client = try TcpClient.init(
        allocator,
        peer_id,
        @ptrCast(&sink),
        Sink.receive,
    );
    defer client.deinit();

    try client.connect("127.0.0.1", listener.listen_address.getPort());

    var attempts: usize = 0;
    while ((!sink.registered.load(.acquire) or
        !sink.peer_list.load(.acquire)) and attempts < 2000) : (attempts += 1)
    {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    const received_registration = sink.registered.load(.acquire);
    const received_peer_list = sink.peer_list.load(.acquire);

    // Envoie le heartbeat même si le callback a échoué, pour libérer le serveur.
    try client.send(.{
        .kind = .heartbeat,
        .sender_peer_id = peer_id,
    });

    server_thread.join();

    try std.testing.expect(received_registration);
    try std.testing.expect(received_peer_list);
    try std.testing.expect(!server.failed.load(.acquire));

    client.stop();
}
