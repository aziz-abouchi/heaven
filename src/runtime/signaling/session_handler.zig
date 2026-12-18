const std = @import("std");
const protocol = @import("protocol.zig");
const framing = @import("framing.zig");
const server_mod = @import("server.zig");

pub const Handler = struct {
    allocator: std.mem.Allocator,
    server: *server_mod.Server,

    pub fn init(
        allocator: std.mem.Allocator,
        server: *server_mod.Server,
    ) Handler {
        return .{
            .allocator = allocator,
            .server = server,
        };
    }

    fn enqueue(
        self: *Handler,
        session_id: u64,
        message: protocol.Message,
    ) !void {
        const json = try protocol.encode(self.allocator, message);
        defer self.allocator.free(json);

        const frame = try framing.encodeFrame(self.allocator, json);
        defer self.allocator.free(frame);

        const queue = try self.server.outboundQueue(session_id);
        try queue.push(frame);
    }

    fn sendPeerList(
        self: *Handler,
        session_id: u64,
        sender: []const u8,
    ) !void {
        const peers = try self.server.registry.snapshot();
        defer self.allocator.free(peers);

        var names: std.ArrayList([]const u8) = .empty;
        defer names.deinit(self.allocator);

        for (peers) |peer| {
            if (std.ascii.eqlIgnoreCase(&peer, sender)) continue;
            try names.append(self.allocator, try self.allocator.dupe(u8, &peer));
        }
        defer {
            for (names.items) |name| self.allocator.free(name);
        }

        const payload = try std.json.Stringify.valueAlloc(
            self.allocator,
            names.items,
            .{},
        );
        defer self.allocator.free(payload);

        try self.enqueue(session_id, .{
            .kind = .peer_list,
            .sender_peer_id = sender,
            .payload = payload,
        });
    }

    /// Actualise les listes des pairs déjà connectés.
    /// Les déconnexions concurrentes sont tolérées : une file fermée
    /// ou une session déjà retirée ne bloque pas les autres diffusions.
    fn broadcastPeerLists(
        self: *Handler,
        except_session_id: u64,
    ) !void {
        const sessions = try self.server.registeredSessionsSnapshot(self.allocator);
        defer self.allocator.free(sessions);

        for (sessions) |session| {
            if (session.session_id == except_session_id) continue;

            self.sendPeerList(session.session_id, &session.peer_id) catch |err| {
                switch (err) {
                    error.UnknownSession, error.QueueClosed => continue,
                    else => return err,
                }
            };
        }
    }

    /// Notifie les pairs encore connectés du départ d'un pair.
    pub fn broadcastPeerLeft(self: *Handler, departed: []const u8) !void {
        const sessions = try self.server.registeredSessionsSnapshot(self.allocator);
        defer self.allocator.free(sessions);

        for (sessions) |session| {
            self.enqueue(session.session_id, .{
                .kind = .peer_left,
                .sender_peer_id = departed,
            }) catch |err| {
                switch (err) {
                    error.UnknownSession, error.QueueClosed => continue,
                    else => return err,
                }
            };
        }
    }

    /// Traite un message entièrement pendant la durée de vie du décodage.
    pub fn handle(
        self: *Handler,
        session_id: u64,
        incoming: protocol.Message,
    ) !void {
        if (incoming.kind == .register) {
            const previous = try self.server.register(session_id, incoming.sender_peer_id);

            try self.enqueue(session_id, .{
                .kind = .registered,
                .sender_peer_id = incoming.sender_peer_id,
                .request_id = incoming.request_id,
            });

            try self.sendPeerList(session_id, incoming.sender_peer_id);

            // Une reconnexion conserve la même identité : seules les
            // nouvelles inscriptions modifient les listes des autres pairs.
            if (previous == null) {
                try self.broadcastPeerLists(session_id);
            }
            return;
        }

        switch (incoming.kind) {
            .heartbeat => {
                _ = try self.server.routeAndEnqueue(session_id, incoming);

                try self.enqueue(session_id, .{
                    .kind = .heartbeat,
                    .sender_peer_id = incoming.sender_peer_id,
                    .request_id = incoming.request_id,
                });
            },
            .offer, .answer, .ice_candidate => {
                _ = try self.server.routeAndEnqueue(session_id, incoming);
            },
            .registered, .peer_list, .peer_left, .protocol_error, .register => {
                return error.ServerOnlyMessage;
            },
        }
    }
};

const PEER_A = "11111111111111111111111111111111";
const PEER_B = "22222222222222222222222222222222";

test "une inscription produit registered et peer_list" {
    const allocator = std.testing.allocator;

    var server = server_mod.Server.init(allocator);
    defer server.deinit();

    const session = try server.openSession();
    var handler = Handler.init(allocator, &server);

    try handler.handle(session.id, .{
        .kind = .register,
        .sender_peer_id = PEER_A,
        .request_id = "registration-1",
    });

    const queue = try server.outboundQueue(session.id);

    const first = queue.pop().?;
    defer allocator.free(first);

    const first_frame = (try framing.nextFrame(first)).?;
    var registered = try protocol.decode(allocator, first_frame.payload);
    defer registered.deinit();

    try std.testing.expectEqual(protocol.Kind.registered, registered.message.kind);
    try std.testing.expectEqualStrings("registration-1", registered.message.request_id.?);

    const second = queue.pop().?;
    defer allocator.free(second);

    const second_frame = (try framing.nextFrame(second)).?;
    var peer_list = try protocol.decode(allocator, second_frame.payload);
    defer peer_list.deinit();

    try std.testing.expectEqual(protocol.Kind.peer_list, peer_list.message.kind);
    try std.testing.expectEqualStrings("[]", peer_list.message.payload.?);
}

test "une nouvelle inscription actualise la liste des pairs existants" {
    const allocator = std.testing.allocator;

    var server = server_mod.Server.init(allocator);
    defer server.deinit();

    const a = try server.openSession();
    const b = try server.openSession();
    var handler = Handler.init(allocator, &server);

    try handler.handle(a.id, .{
        .kind = .register,
        .sender_peer_id = PEER_A,
    });

    // Consomme registered et la liste initiale de A.
    const queue_a = try server.outboundQueue(a.id);
    for (0..2) |_| {
        const frame = queue_a.pop().?;
        allocator.free(frame);
    }

    try handler.handle(b.id, .{
        .kind = .register,
        .sender_peer_id = PEER_B,
    });

    // A reçoit une seule liste actualisée contenant B.
    const update = queue_a.pop().?;
    defer allocator.free(update);
    try std.testing.expectEqual(@as(usize, 0), try server.outboundCount(a.id));

    const parsed_frame = (try framing.nextFrame(update)).?;
    var decoded = try protocol.decode(allocator, parsed_frame.payload);
    defer decoded.deinit();

    try std.testing.expectEqual(protocol.Kind.peer_list, decoded.message.kind);
    try std.testing.expectEqualStrings(PEER_A, decoded.message.sender_peer_id);
    const peers = try std.json.parseFromSlice(
        []const []const u8,
        allocator,
        decoded.message.payload.?,
        .{ .allocate = .alloc_always },
    );
    defer peers.deinit();

    try std.testing.expectEqual(@as(usize, 1), peers.value.len);
    try std.testing.expectEqualStrings(PEER_B, peers.value[0]);
}

test "peer_left est diffusé après le départ d'un pair" {
    const allocator = std.testing.allocator;

    var server = server_mod.Server.init(allocator);
    defer server.deinit();

    const a = try server.openSession();
    const b = try server.openSession();
    _ = try server.register(a.id, PEER_A);
    _ = try server.register(b.id, PEER_B);

    const departed = (try server.disconnectPeer(b.id)) orelse
        return error.ExpectedPeerId;

    var handler = Handler.init(allocator, &server);
    try handler.broadcastPeerLeft(&departed);

    const queue_a = try server.outboundQueue(a.id);
    const frame = queue_a.pop().?;
    defer allocator.free(frame);

    const parsed = (try framing.nextFrame(frame)).?;
    var decoded = try protocol.decode(allocator, parsed.payload);
    defer decoded.deinit();

    try std.testing.expectEqual(protocol.Kind.peer_left, decoded.message.kind);
    try std.testing.expectEqualStrings(PEER_B, decoded.message.sender_peer_id);
    try std.testing.expect(decoded.message.target_peer_id == null);
    try std.testing.expect(decoded.message.payload == null);
}

test "un heartbeat reçoit un accusé de réception" {
    const allocator = std.testing.allocator;

    var server = server_mod.Server.init(allocator);
    defer server.deinit();

    const session = try server.openSession();
    _ = try server.register(session.id, PEER_A);

    var handler = Handler.init(allocator, &server);

    try handler.handle(session.id, .{
        .kind = .heartbeat,
        .sender_peer_id = PEER_A,
        .request_id = "heartbeat-1",
    });

    const queue = try server.outboundQueue(session.id);
    const frame = queue.pop().?;
    defer allocator.free(frame);

    const parsed_frame = (try framing.nextFrame(frame)).?;
    var decoded = try protocol.decode(allocator, parsed_frame.payload);
    defer decoded.deinit();

    try std.testing.expectEqual(protocol.Kind.heartbeat, decoded.message.kind);
    try std.testing.expectEqualStrings("heartbeat-1", decoded.message.request_id.?);
}

test "une session non enregistrée ne peut pas envoyer un heartbeat" {
    const allocator = std.testing.allocator;

    var server = server_mod.Server.init(allocator);
    defer server.deinit();

    const session = try server.openSession();
    var handler = Handler.init(allocator, &server);

    try std.testing.expectError(
        error.RegistrationRequired,
        handler.handle(session.id, .{
            .kind = .heartbeat,
            .sender_peer_id = PEER_A,
        }),
    );
}

test "un message réservé au serveur est refusé" {
    const allocator = std.testing.allocator;

    var server = server_mod.Server.init(allocator);
    defer server.deinit();

    const session = try server.openSession();
    _ = try server.register(session.id, PEER_A);

    var handler = Handler.init(allocator, &server);

    try std.testing.expectError(
        error.ServerOnlyMessage,
        handler.handle(session.id, .{
            .kind = .peer_left,
            .sender_peer_id = PEER_A,
        }),
    );
}

test "une offre est transférée vers la file du destinataire" {
    const allocator = std.testing.allocator;

    var server = server_mod.Server.init(allocator);
    defer server.deinit();

    const a = try server.openSession();
    const b = try server.openSession();

    _ = try server.register(a.id, PEER_A);
    _ = try server.register(b.id, PEER_B);

    var handler = Handler.init(allocator, &server);

    try handler.handle(a.id, .{
        .kind = .offer,
        .sender_peer_id = PEER_A,
        .target_peer_id = PEER_B,
        .request_id = "offer-1",
        .payload = "opaque-sdp",
    });

    try std.testing.expectEqual(@as(usize, 1), try server.outboundCount(b.id));
    try std.testing.expectEqual(@as(usize, 0), try server.outboundCount(a.id));
}
