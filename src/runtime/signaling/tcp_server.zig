const std = @import("std");
const platform = @import("platform");
const server_mod = @import("server.zig");
const worker_mod = @import("connection_worker.zig");
const client_mod = @import("tcp_client.zig");

/// Hard ceiling for accepted signaling workers, including pre-auth sessions.
/// Keep this conservative until the bounded-pool implementation replaces
/// the current one-reader/one-writer-thread-per-connection model.
pub const MAX_ACTIVE_WORKERS: usize = 128;

fn canAdmitWorker(active_workers: usize) bool {
    return active_workers < MAX_ACTIVE_WORKERS;
}

const Worker = struct {
    allocator: std.mem.Allocator,
    server: *server_mod.Server,
    stream: std.net.Stream,
    exiting: *const std.atomic.Value(bool),
    thread: ?std.Thread = null,
    done: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

    fn start(self: *Worker) !void {
        self.thread = try std.Thread.spawn(.{}, threadMain, .{self});
    }

    fn threadMain(self: *Worker) void {
        worker_mod.run(
            self.allocator,
            self.server,
            self.stream,
            self.exiting,
        ) catch {};
        self.done.store(true, .release);
    }

    fn join(self: *Worker) void {
        if (self.thread) |thread| {
            thread.join();
            self.thread = null;
        }
    }
};

pub const TcpServer = struct {
    allocator: std.mem.Allocator,
    server: server_mod.Server,
    port: u16,
    /// Bind scope is loopback-only unless an operator explicitly opts in.
    bind_ip: [4]u8 = .{ 127, 0, 0, 1 },
    bound_port: std.atomic.Value(u16) = std.atomic.Value(u16).init(0),
    exiting: *const std.atomic.Value(bool),
    worker_exiting: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

    pub fn init(
        allocator: std.mem.Allocator,
        port: u16,
        exiting: *const std.atomic.Value(bool),
    ) TcpServer {
        return .{
            .allocator = allocator,
            .server = server_mod.Server.init(allocator),
            .port = port,
            .exiting = exiting,
        };
    }

    /// Explicit bind override for deployments that intentionally expose signaling.
    /// Remote exposure still requires a separately secured transport; this API
    /// does not provide TLS or peer authentication by itself.
    pub fn initWithBindIp(
        allocator: std.mem.Allocator,
        port: u16,
        exiting: *const std.atomic.Value(bool),
        bind_ip: [4]u8,
    ) TcpServer {
        var result = init(allocator, port, exiting);
        result.bind_ip = bind_ip;
        return result;
    }

    /// À appeler après la fin de run et la jonction de tous les workers.
    pub fn deinit(self: *TcpServer) void {
        self.server.deinit();
        self.* = undefined;
    }

    fn reap(self: *TcpServer, workers: *std.ArrayListUnmanaged(*Worker)) void {
        var i: usize = 0;
        while (i < workers.items.len) {
            const worker = workers.items[i];
            if (!worker.done.load(.acquire)) {
                i += 1;
                continue;
            }

            worker.join();
            _ = workers.swapRemove(i);
            self.allocator.destroy(worker);
        }
    }

    fn joinAll(
        self: *TcpServer,
        workers: *std.ArrayListUnmanaged(*Worker),
    ) void {
        for (workers.items) |worker| {
            worker.join();
            self.allocator.destroy(worker);
        }
        workers.clearRetainingCapacity();
    }

    /// Écoute jusqu'à ce que exiting passe à true.
    pub fn run(self: *TcpServer) !void {
        var address_buf: [16]u8 = undefined;
        const bind_text = try std.fmt.bufPrint(&address_buf, "{d}.{d}.{d}.{d}", .{ self.bind_ip[0], self.bind_ip[1], self.bind_ip[2], self.bind_ip[3] });
        const address = try std.net.Address.parseIp4(bind_text, self.port);
        var listener = try address.listen(.{ .reuse_address = true });
        defer listener.deinit();

        self.bound_port.store(listener.listen_address.getPort(), .release);
        try platform.setNonBlocking(listener.stream.handle);

        var workers: std.ArrayListUnmanaged(*Worker) = .empty;
        defer {
            self.worker_exiting.store(true, .release);
            self.joinAll(&workers);
            workers.deinit(self.allocator);
        }

        while (!self.exiting.load(.acquire)) {
            self.reap(&workers);

            const connection = listener.accept() catch |err| {
                if (err == error.WouldBlock) {
                    std.Thread.sleep(std.time.ns_per_ms);
                    continue;
                }
                return err;
            };

            // Enforce the global cap before allocating a Worker, Session,
            // outbound queue or reader/writer threads. Excess sockets are
            // closed immediately; they never reach the signaling handler.
            if (!canAdmitWorker(workers.items.len)) {
                connection.stream.close();
                continue;
            }

            platform.setNonBlocking(connection.stream.handle) catch {
                connection.stream.close();
                continue;
            };

            workers.ensureUnusedCapacity(self.allocator, 1) catch {
                connection.stream.close();
                continue;
            };

            const worker = self.allocator.create(Worker) catch {
                connection.stream.close();
                continue;
            };

            worker.* = .{
                .allocator = self.allocator,
                .server = &self.server,
                .stream = connection.stream,
                .exiting = &self.worker_exiting,
            };

            worker.start() catch {
                connection.stream.close();
                self.allocator.destroy(worker);
                continue;
            };

            workers.appendAssumeCapacity(worker);
        }
    }
};

const TestServerThread = struct {
    server: *TcpServer,
    failure: ?anyerror = null,

    fn run(context: *TestServerThread) void {
        context.server.run() catch |err| {
            context.failure = err;
        };
    }
};

test "l'arrêt du serveur libère les workers aux clients silencieux" {
    const allocator = std.testing.allocator;

    var exiting = std.atomic.Value(bool).init(false);
    var server = TcpServer.init(allocator, 0, &exiting);
    defer server.deinit();

    var thread_context = TestServerThread{ .server = &server };
    const thread = try std.Thread.spawn(.{}, TestServerThread.run, .{&thread_context});

    var attempts: usize = 0;
    var bound_port: u16 = 0;
    while (bound_port == 0 and attempts < 2000) : (attempts += 1) {
        bound_port = server.bound_port.load(.acquire);
        if (bound_port == 0) std.Thread.sleep(std.time.ns_per_ms);
    }

    if (bound_port == 0) {
        exiting.store(true, .release);
        thread.join();
        return error.ListenerStartTimeout;
    }

    const client = try std.net.tcpConnectToHost(allocator, "127.0.0.1", bound_port);
    defer client.close();

    // Laisser le serveur accepter la connexion et démarrer son worker.
    std.Thread.sleep(20 * std.time.ns_per_ms);

    exiting.store(true, .release);
    thread.join();

    try std.testing.expect(thread_context.failure == null);
    try std.testing.expectEqual(@as(usize, 0), server.server.sessionCount());
}

test "le listener accepte une connexion et s'arrête proprement" {
    const allocator = std.testing.allocator;

    var exiting = std.atomic.Value(bool).init(false);
    var server = TcpServer.init(allocator, 0, &exiting);
    defer server.deinit();

    var thread_context = TestServerThread{ .server = &server };
    const thread = try std.Thread.spawn(.{}, TestServerThread.run, .{&thread_context});

    var attempts: usize = 0;
    while (server.bound_port.load(.acquire) == 0 and attempts < 2000) : (attempts += 1) {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    const bound_port = server.bound_port.load(.acquire);
    if (bound_port == 0) {
        exiting.store(true, .release);
        thread.join();
        return error.ListenerStartTimeout;
    }

    const client = try std.net.tcpConnectToHost(
        allocator,
        "127.0.0.1",
        bound_port,
    );
    client.close();

    exiting.store(true, .release);
    thread.join();

    try std.testing.expect(thread_context.failure == null);
    try std.testing.expectEqual(@as(usize, 0), server.server.sessionCount());
}

test "client et serveur échangent via le vrai routeur de signalisation" {
    const allocator = std.testing.allocator;
    const peer_id = "102132435465768798a9bacbdcedfe0f";

    const Sink = struct {
        registered: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        peer_list: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        heartbeat: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

        fn receive(context: ?*anyopaque, message: @import("protocol.zig").Message) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(context.?));
            switch (message.kind) {
                .registered => self.registered.store(true, .release),
                .peer_list => self.peer_list.store(true, .release),
                .heartbeat => self.heartbeat.store(true, .release),
                else => {},
            }
        }
    };

    var exiting = std.atomic.Value(bool).init(false);
    var server = TcpServer.init(allocator, 0, &exiting);
    defer server.deinit();

    var thread_context = TestServerThread{ .server = &server };
    const server_thread = try std.Thread.spawn(
        .{},
        TestServerThread.run,
        .{&thread_context},
    );
    defer {
        exiting.store(true, .release);
        server_thread.join();
    }

    var attempts: usize = 0;
    var port: u16 = 0;
    while (port == 0 and attempts < 2000) : (attempts += 1) {
        port = server.bound_port.load(.acquire);
        if (port == 0) std.Thread.sleep(std.time.ns_per_ms);
    }
    if (port == 0) return error.ListenerStartTimeout;

    var sink = Sink{};
    var client = try client_mod.TcpClient.init(
        allocator,
        peer_id,
        @ptrCast(&sink),
        Sink.receive,
    );
    defer client.deinit();

    try client.connect("127.0.0.1", port);

    attempts = 0;
    while (!sink.registered.load(.acquire) and attempts < 2000) : (attempts += 1) {
        std.Thread.sleep(std.time.ns_per_ms);
    }
    try std.testing.expect(sink.registered.load(.acquire));

    try std.testing.expectEqual(@as(usize, 1), server.server.peerCount());

    try client.send(.{
        .kind = .heartbeat,
        .sender_peer_id = peer_id,
    });

    attempts = 0;
    while ((!sink.peer_list.load(.acquire) or
        !sink.heartbeat.load(.acquire)) and attempts < 2000) : (attempts += 1)
    {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    try std.testing.expect(sink.peer_list.load(.acquire));
    try std.testing.expect(sink.heartbeat.load(.acquire));

    client.stop();

    attempts = 0;
    while (server.server.sessionCount() != 0 and attempts < 2000) : (attempts += 1) {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    try std.testing.expectEqual(@as(usize, 0), server.server.sessionCount());
    try std.testing.expectEqual(@as(usize, 0), server.server.peerCount());
    try std.testing.expect(thread_context.failure == null);
}

test "routage TCP entre deux pairs distincts" {
    const allocator = std.testing.allocator;
    const protocol = @import("protocol.zig");

    const PEER_A = "11111111111111111111111111111111";
    const PEER_B = "22222222222222222222222222222222";

    const Sink = struct {
        registered: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        peer_list_has_b: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        offer_valid: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        answer_valid: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        ice_valid: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        peer_left_valid: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

        fn receive(context: ?*anyopaque, message: protocol.Message) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(context.?));

            if (message.kind == .registered) {
                self.registered.store(true, .release);
            }

            if (message.kind == .peer_list) {
                const contains_b = if (message.payload) |payload|
                    std.mem.indexOf(u8, payload, PEER_B) != null
                else
                    false;
                if (contains_b) self.peer_list_has_b.store(true, .release);
            }

            if (message.kind == .offer) {
                const valid =
                    std.mem.eql(u8, message.sender_peer_id, PEER_A) and
                    message.target_peer_id != null and
                    std.mem.eql(u8, message.target_peer_id.?, PEER_B) and
                    message.request_id != null and
                    std.mem.eql(u8, message.request_id.?, "offer-1") and
                    message.payload != null and
                    std.mem.eql(u8, message.payload.?, "opaque-sdp-offer");

                self.offer_valid.store(valid, .release);
            }

            if (message.kind == .answer) {
                const valid =
                    std.mem.eql(u8, message.sender_peer_id, PEER_B) and
                    message.target_peer_id != null and
                    std.mem.eql(u8, message.target_peer_id.?, PEER_A) and
                    message.request_id != null and
                    std.mem.eql(u8, message.request_id.?, "answer-1") and
                    message.payload != null and
                    std.mem.eql(u8, message.payload.?, "opaque-sdp-answer");

                self.answer_valid.store(valid, .release);
            }

            if (message.kind == .ice_candidate) {
                const valid =
                    std.mem.eql(u8, message.sender_peer_id, PEER_B) and
                    message.target_peer_id != null and
                    std.mem.eql(u8, message.target_peer_id.?, PEER_A) and
                    message.request_id != null and
                    std.mem.eql(u8, message.request_id.?, "ice-1") and
                    message.payload != null and
                    std.mem.eql(u8, message.payload.?, "candidate-B");

                self.ice_valid.store(valid, .release);
            }

            if (message.kind == .peer_left) {
                const valid =
                    std.mem.eql(u8, message.sender_peer_id, PEER_B) and
                    message.target_peer_id == null and
                    message.request_id == null and
                    message.payload == null;

                self.peer_left_valid.store(valid, .release);
            }
        }
    };

    var exiting = std.atomic.Value(bool).init(false);
    var server = TcpServer.init(allocator, 0, &exiting);
    defer server.deinit();

    var thread_context = TestServerThread{ .server = &server };
    const server_thread = try std.Thread.spawn(
        .{},
        TestServerThread.run,
        .{&thread_context},
    );
    defer {
        exiting.store(true, .release);
        server_thread.join();
    }

    var attempts: usize = 0;
    var port: u16 = 0;
    while (port == 0 and attempts < 2000) : (attempts += 1) {
        port = server.bound_port.load(.acquire);
        if (port == 0) std.Thread.sleep(std.time.ns_per_ms);
    }
    if (port == 0) return error.ListenerStartTimeout;

    var sink_a = Sink{};
    var sink_b = Sink{};

    var client_a = try client_mod.TcpClient.init(
        allocator,
        PEER_A,
        @ptrCast(&sink_a),
        Sink.receive,
    );
    defer client_a.deinit();

    var client_b = try client_mod.TcpClient.init(
        allocator,
        PEER_B,
        @ptrCast(&sink_b),
        Sink.receive,
    );
    defer client_b.deinit();

    try client_a.connect("127.0.0.1", port);
    try client_b.connect("127.0.0.1", port);

    attempts = 0;
    while ((!sink_a.registered.load(.acquire) or
        !sink_b.registered.load(.acquire)) and attempts < 2000) : (attempts += 1)
    {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    try std.testing.expect(sink_a.registered.load(.acquire));
    try std.testing.expect(sink_b.registered.load(.acquire));

    attempts = 0;
    while (!sink_a.peer_list_has_b.load(.acquire) and attempts < 2000) : (attempts += 1) {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    try std.testing.expect(sink_a.peer_list_has_b.load(.acquire));
    try std.testing.expectEqual(@as(usize, 2), server.server.peerCount());

    try client_a.send(.{
        .kind = .offer,
        .sender_peer_id = PEER_A,
        .target_peer_id = PEER_B,
        .request_id = "offer-1",
        .payload = "opaque-sdp-offer",
    });

    attempts = 0;
    while (!sink_b.offer_valid.load(.acquire) and attempts < 2000) : (attempts += 1) {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    try std.testing.expect(sink_b.offer_valid.load(.acquire));

    try client_b.send(.{
        .kind = .answer,
        .sender_peer_id = PEER_B,
        .target_peer_id = PEER_A,
        .request_id = "answer-1",
        .payload = "opaque-sdp-answer",
    });

    try client_b.send(.{
        .kind = .ice_candidate,
        .sender_peer_id = PEER_B,
        .target_peer_id = PEER_A,
        .request_id = "ice-1",
        .payload = "candidate-B",
    });

    attempts = 0;
    while ((!sink_a.answer_valid.load(.acquire) or
        !sink_a.ice_valid.load(.acquire)) and attempts < 2000) : (attempts += 1)
    {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    try std.testing.expect(sink_a.answer_valid.load(.acquire));
    try std.testing.expect(sink_a.ice_valid.load(.acquire));

    // La déconnexion de B doit notifier A avant sa propre fermeture.
    client_b.stop();

    attempts = 0;
    while (!sink_a.peer_left_valid.load(.acquire) and attempts < 2000) : (attempts += 1) {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    try std.testing.expect(sink_a.peer_left_valid.load(.acquire));

    client_a.stop();

    attempts = 0;
    while (server.server.sessionCount() != 0 and attempts < 2000) : (attempts += 1) {
        std.Thread.sleep(std.time.ns_per_ms);
    }

    try std.testing.expectEqual(@as(usize, 0), server.server.sessionCount());
    try std.testing.expectEqual(@as(usize, 0), server.server.peerCount());
    try std.testing.expect(thread_context.failure == null);
}


test "le plafond de workers refuse toute connexion supplémentaire" {
    try std.testing.expect(canAdmitWorker(0));
    try std.testing.expect(canAdmitWorker(MAX_ACTIVE_WORKERS - 1));
    try std.testing.expect(!canAdmitWorker(MAX_ACTIVE_WORKERS));
    try std.testing.expect(!canAdmitWorker(MAX_ACTIVE_WORKERS + 1));
}


test "le bind par défaut du serveur de signalisation est loopback" {
    const allocator = std.testing.allocator;
    var exiting = std.atomic.Value(bool).init(false);
    const server = TcpServer.init(allocator, 0, &exiting);
    try std.testing.expectEqual([_]u8{ 127, 0, 0, 1 }, server.bind_ip);
}

test "le listener par défaut n'est pas exposé sur une autre adresse loopback" {
    const allocator = std.testing.allocator;

    var exiting = std.atomic.Value(bool).init(false);
    var server = TcpServer.init(allocator, 0, &exiting);
    defer server.deinit();

    var thread_context = TestServerThread{ .server = &server };
    const thread = try std.Thread.spawn(.{}, TestServerThread.run, .{&thread_context});
    defer {
        exiting.store(true, .release);
        thread.join();
    }

    var attempts: usize = 0;
    var port: u16 = 0;
    while (port == 0 and attempts < 2000) : (attempts += 1) {
        port = server.bound_port.load(.acquire);
        if (port == 0) std.Thread.sleep(std.time.ns_per_ms);
    }
    if (port == 0) return error.ListenerStartTimeout;

    // 127.0.0.2 is loopback too, but a listener bound only to 127.0.0.1
    // must not accept connections addressed to this distinct local address.
    const alternate = std.net.tcpConnectToHost(allocator, "127.0.0.2", port);
    if (alternate) |stream| {
        stream.close();
        return error.ListenerExposedBeyondConfiguredAddress;
    } else |_| {}
}

test "le bind distant nécessite un opt-in explicite" {
    const allocator = std.testing.allocator;
    var exiting = std.atomic.Value(bool).init(false);
    const server = TcpServer.initWithBindIp(allocator, 0, &exiting, .{ 192, 0, 2, 10 });
    try std.testing.expectEqual([_]u8{ 192, 0, 2, 10 }, server.bind_ip);
}
