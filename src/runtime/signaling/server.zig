const std = @import("std");
const protocol = @import("protocol.zig");
const registry_mod = @import("registry.zig");
const router_mod = @import("router.zig");
const queue_mod = @import("outbound_queue.zig");
const framing = @import("framing.zig");

pub const PeerId = registry_mod.PeerId;
pub const Decision = router_mod.Decision;

const Session = struct {
    peer_id: ?PeerId = null,
    outbound: *queue_mod.OutboundQueue,
};

pub const OpenedSession = struct {
    id: u64,
};

pub const RegisteredSession = struct {
    session_id: u64,
    peer_id: PeerId,
};

/// Noyau du serveur de signalisation.
/// Les sessions restent indépendantes des sockets TCP.
pub const Server = struct {
    allocator: std.mem.Allocator,
    registry: registry_mod.Registry,
    // Les sessions sont allouées séparément : leurs files restent stables
    // même si la table de hachage se réalloue.
    sessions: std.AutoHashMap(u64, *Session),
    retired_sessions: std.ArrayListUnmanaged(*Session) = .{},
    mutex: std.Thread.Mutex = .{},
    next_session_id: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) Server {
        return .{
            .allocator = allocator,
            .registry = registry_mod.Registry.init(allocator),
            .sessions = std.AutoHashMap(u64, *Session).init(allocator),
        };
    }

    fn destroySession(self: *Server, session: *Session) void {
        session.outbound.deinit();
        self.allocator.destroy(session.outbound);
        self.allocator.destroy(session);
    }

    /// À appeler uniquement après le join de tous les workers.
    /// Les sessions retirées restent vivantes jusqu'à ce point.
    pub fn deinit(self: *Server) void {
        var it = self.sessions.valueIterator();
        while (it.next()) |session| {
            self.destroySession(session.*);
        }
        self.sessions.deinit();

        for (self.retired_sessions.items) |session| {
            self.destroySession(session);
        }
        self.retired_sessions.deinit(self.allocator);

        self.registry.deinit();
        self.* = undefined;
    }

    fn normalizePeerId(value: []const u8) !PeerId {
        if (!protocol.isValidPeerId(value)) return error.InvalidPeerId;

        var result: PeerId = undefined;
        for (value, 0..) |c, i| {
            result[i] = std.ascii.toLower(c);
        }
        return result;
    }

    /// Ouvre une session logique. Aucun socket n'est créé ici.
    pub fn openSession(self: *Server) !OpenedSession {
        self.mutex.lock();
        defer self.mutex.unlock();

        const id = self.next_session_id;
        if (id == std.math.maxInt(u64)) return error.SessionIdExhausted;
        self.next_session_id += 1;

        const session = try self.allocator.create(Session);
        errdefer self.allocator.destroy(session);

        const outbound = try self.allocator.create(queue_mod.OutboundQueue);
        outbound.* = queue_mod.OutboundQueue.init(self.allocator);
        errdefer {
            outbound.deinit();
            self.allocator.destroy(outbound);
        }

        session.* = .{ .outbound = outbound };

        try self.sessions.put(id, session);
        return .{ .id = id };
    }

    /// Associe un PeerId à une session.
    /// Une reconnexion invalide immédiatement l'ancienne session.
    pub fn register(
        self: *Server,
        session_id: u64,
        peer_id: []const u8,
    ) !?u64 {
        const normalized = try normalizePeerId(peer_id);

        self.mutex.lock();
        defer self.mutex.unlock();

        const session = self.sessions.get(session_id) orelse
            return error.UnknownSession;

        if (session.peer_id != null) return error.AlreadyRegistered;

        const previous = try self.registry.register(&normalized, session_id);

        if (previous) |old_id| {
            if (self.sessions.get(old_id)) |old_session| {
                old_session.peer_id = null;
                old_session.outbound.close();
            }
        }

        session.peer_id = normalized;
        return previous;
    }

    /// Vérifie l'émetteur et la session destinataire.
    /// Le résultat ne contient aucun pointeur vers une session.
    pub fn resolve(
        self: *Server,
        session_id: u64,
        incoming: protocol.Message,
    ) !Decision {
        self.mutex.lock();
        defer self.mutex.unlock();

        const source = self.sessions.get(session_id) orelse
            return error.UnknownSession;

        const source_peer = source.peer_id orelse
            return error.RegistrationRequired;
        if (!std.mem.eql(u8, &source_peer, incoming.sender_peer_id))
            return error.SenderMismatch;

        var router = router_mod.Router.init(&self.registry);
        const decision = try router.resolve(session_id, incoming);

        switch (decision) {
            .heartbeat => return .heartbeat,
            .forward => |forward| {
                const target = self.sessions.get(forward.target_session_id) orelse
                    return error.TargetSessionUnavailable;

                const target_peer = target.peer_id orelse
                    return error.TargetSessionUnavailable;

                if (!std.mem.eql(u8, &target_peer, &forward.target_peer_id)) {
                    return error.TargetSessionUnavailable;
                }

                return decision;
            },
        }
    }

    /// Résout un message puis place sa trame dans la file de la cible.
    /// Aucun accès socket ni attente de consommateur sous le verrou serveur.
    pub fn routeAndEnqueue(
        self: *Server,
        session_id: u64,
        incoming: protocol.Message,
    ) !Decision {
        self.mutex.lock();
        defer self.mutex.unlock();

        const source = self.sessions.get(session_id) orelse
            return error.UnknownSession;
        const source_peer = source.peer_id orelse
            return error.RegistrationRequired;
        if (!std.mem.eql(u8, &source_peer, incoming.sender_peer_id))
            return error.SenderMismatch;

        var router = router_mod.Router.init(&self.registry);
        const decision = try router.resolve(session_id, incoming);

        switch (decision) {
            .heartbeat => return .heartbeat,
            .forward => |forward| {
                const target = self.sessions.get(forward.target_session_id) orelse
                    return error.TargetSessionUnavailable;
                const target_peer = target.peer_id orelse
                    return error.TargetSessionUnavailable;

                if (!std.mem.eql(u8, &target_peer, &forward.target_peer_id))
                    return error.TargetSessionUnavailable;

                const outgoing = protocol.Message{
                    .version = protocol.VERSION,
                    .kind = forward.kind,
                    .sender_peer_id = incoming.sender_peer_id,
                    .target_peer_id = &forward.target_peer_id,
                    .request_id = forward.request_id,
                    .payload = forward.payload,
                };

                const json = try protocol.encode(self.allocator, outgoing);
                defer self.allocator.free(json);

                const frame = try framing.encodeFrame(self.allocator, json);
                defer self.allocator.free(frame);

                try target.outbound.push(frame);
                return decision;
            },
        }
    }

    /// Retourne une file stable jusqu'à Server.deinit().
    /// Le worker doit être rejoint avant la destruction du serveur.
    pub fn outboundQueue(self: *Server, session_id: u64) !*queue_mod.OutboundQueue {
        self.mutex.lock();
        defer self.mutex.unlock();

        const session = self.sessions.get(session_id) orelse
            return error.UnknownSession;
        return session.outbound;
    }

    /// Nombre de trames actuellement en attente pour une session.
    pub fn outboundCount(self: *Server, session_id: u64) !usize {
        self.mutex.lock();
        defer self.mutex.unlock();

        const session = self.sessions.get(session_id) orelse
            return error.UnknownSession;
        return session.outbound.len();
    }

    /// Déconnecte une session et retourne son identité uniquement si
    /// elle était encore propriétaire de cette identité dans le registre.
    pub fn disconnectPeer(self: *Server, session_id: u64) !?PeerId {
        self.mutex.lock();
        defer self.mutex.unlock();

        const session = self.sessions.get(session_id) orelse return null;

        // Réserver la place avant de modifier l'état de la session.
        try self.retired_sessions.append(self.allocator, session);

        var departed: ?PeerId = null;
        if (session.peer_id) |peer_id| {
            if (try self.registry.unregister(&peer_id, session_id)) {
                departed = peer_id;
            }
        }

        session.outbound.close();
        _ = self.sessions.remove(session_id);
        return departed;
    }

    /// Déconnecte une session sans affecter une éventuelle reconnexion.
    pub fn disconnect(self: *Server, session_id: u64) !bool {
        self.mutex.lock();
        defer self.mutex.unlock();

        const session = self.sessions.get(session_id) orelse return false;

        // Réserver la place avant de modifier l'état de la session.
        try self.retired_sessions.append(self.allocator, session);

        if (session.peer_id) |peer_id| {
            _ = try self.registry.unregister(&peer_id, session_id);
        }

        session.outbound.close();
        return self.sessions.remove(session_id);
    }

    /// Copie les sessions actuellement enregistrées.
    /// Le résultat appartient à l'appelant.
    pub fn registeredSessionsSnapshot(
        self: *Server,
        allocator: std.mem.Allocator,
    ) ![]RegisteredSession {
        self.mutex.lock();
        defer self.mutex.unlock();

        var count: usize = 0;
        var it = self.sessions.valueIterator();
        while (it.next()) |session| {
            if (session.*.peer_id != null) count += 1;
        }

        const result = try allocator.alloc(RegisteredSession, count);
        errdefer allocator.free(result);

        var index: usize = 0;
        var sessions_it = self.sessions.iterator();
        while (sessions_it.next()) |entry| {
            if (entry.value_ptr.*.peer_id) |peer_id| {
                result[index] = .{
                    .session_id = entry.key_ptr.*,
                    .peer_id = peer_id,
                };
                index += 1;
            }
        }

        return result;
    }

    pub fn sessionCount(self: *Server) usize {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.sessions.count();
    }

    pub fn peerCount(self: *Server) usize {
        return self.registry.count();
    }
};

const PEER_A = "11111111111111111111111111111111";
const PEER_B = "22222222222222222222222222222222";

fn message(kind: protocol.Kind, sender: []const u8) protocol.Message {
    return .{
        .kind = kind,
        .sender_peer_id = sender,
        .target_peer_id = PEER_B,
        .request_id = "req-1",
        .payload = "opaque-sdp",
    };
}

test "la file reste stable et drainable après déconnexion" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const session = try server.openSession();
    const queue = try server.outboundQueue(session.id);

    try queue.push("trame-en-attente");
    try std.testing.expect(try server.disconnect(session.id));

    const frame = queue.pop().?;
    defer std.testing.allocator.free(frame);
    try std.testing.expectEqualStrings("trame-en-attente", frame);
    try std.testing.expect(queue.pop() == null);
    try std.testing.expectError(error.QueueClosed, queue.push("trop-tard"));
}

test "une reconnexion ferme la file de l'ancienne session sans la libérer" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const old = try server.openSession();
    const current = try server.openSession();

    _ = try server.register(old.id, PEER_A);
    const old_queue = try server.outboundQueue(old.id);

    _ = try server.register(current.id, PEER_A);

    try std.testing.expect(old_queue.isClosed());
    try std.testing.expectError(error.QueueClosed, old_queue.push("ancienne-session"));

    try std.testing.expect(try server.disconnect(old.id));
    try std.testing.expectEqual(@as(usize, 1), server.peerCount());
}

test "le snapshot exclut les sessions non enregistrées et remplacées" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const old = try server.openSession();
    const current = try server.openSession();
    _ = try server.openSession(); // Session non enregistrée.

    _ = try server.register(old.id, PEER_A);
    _ = try server.register(current.id, PEER_A);

    const snapshot = try server.registeredSessionsSnapshot(std.testing.allocator);
    defer std.testing.allocator.free(snapshot);

    try std.testing.expectEqual(@as(usize, 1), snapshot.len);
    try std.testing.expectEqual(current.id, snapshot[0].session_id);
    try std.testing.expectEqualStrings(PEER_A, &snapshot[0].peer_id);
}

test "ouvre et ferme une session" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const session = try server.openSession();
    try std.testing.expect(session.id != 0);
    try std.testing.expectEqual(@as(usize, 1), server.sessionCount());
    try std.testing.expect(try server.disconnect(session.id));
    try std.testing.expectEqual(@as(usize, 0), server.sessionCount());
}

test "enregistre deux pairs et résout une offre" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();
    const b = try server.openSession();

    try std.testing.expect((try server.register(a.id, PEER_A)) == null);
    try std.testing.expect((try server.register(b.id, PEER_B)) == null);

    const decision = try server.resolve(a.id, message(.offer, PEER_A));
    switch (decision) {
        .forward => |forward| {
            try std.testing.expectEqual(b.id, forward.target_session_id);
            try std.testing.expectEqual(protocol.Kind.offer, forward.kind);
        },
        .heartbeat => return error.ExpectedForward,
    }
}

test "une session ne peut pas usurper le PeerId d'un autre pair" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();
    const b = try server.openSession();
    _ = try server.register(a.id, PEER_A);
    _ = try server.register(b.id, PEER_B);

    // La session A annonce frauduleusement l'identité de B.
    const forged = message(.offer, PEER_B);

    try std.testing.expectError(
        error.SenderMismatch,
        server.resolve(a.id, forged),
    );
    try std.testing.expectError(
        error.SenderMismatch,
        server.routeAndEnqueue(a.id, forged),
    );

    // Aucune trame ne doit avoir été déposée dans la file de B.
    try std.testing.expectEqual(@as(usize, 0), try server.outboundCount(b.id));
}

test "routeAndEnqueue place une trame encodée dans la file cible" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();
    const b = try server.openSession();
    _ = try server.register(a.id, PEER_A);
    _ = try server.register(b.id, PEER_B);

    const decision = try server.routeAndEnqueue(a.id, message(.offer, PEER_A));
    try std.testing.expect(decision == .forward);
    try std.testing.expectEqual(@as(usize, 1), try server.outboundCount(b.id));
    try std.testing.expectEqual(@as(usize, 0), try server.outboundCount(a.id));
}

test "routeAndEnqueue propage QueueFull sans perdre la trame" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();
    const b = try server.openSession();
    _ = try server.register(a.id, PEER_A);
    _ = try server.register(b.id, PEER_B);

    const target = server.sessions.get(b.id).?;
    const full_frame = try std.testing.allocator.alloc(u8, queue_mod.MAX_QUEUED_BYTES);
    defer std.testing.allocator.free(full_frame);
    try target.outbound.push(full_frame);

    try std.testing.expectError(
        error.QueueFull,
        server.routeAndEnqueue(a.id, message(.offer, PEER_A)),
    );
    try std.testing.expectEqual(@as(usize, 1), try server.outboundCount(b.id));
}

test "une session non enregistrée ne peut pas router" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();

    try std.testing.expectError(
        error.RegistrationRequired,
        server.resolve(a.id, message(.offer, PEER_A)),
    );
}

test "une reconnexion invalide l'ancienne session" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const old = try server.openSession();
    const current = try server.openSession();
    const b = try server.openSession();

    _ = try server.register(old.id, PEER_A);
    _ = try server.register(b.id, PEER_B);

    const replaced = (try server.register(current.id, PEER_A)).?;
    try std.testing.expectEqual(old.id, replaced);

    try std.testing.expectError(
        error.RegistrationRequired,
        server.resolve(old.id, message(.offer, PEER_A)),
    );

    const decision = try server.resolve(current.id, message(.offer, PEER_A));
    switch (decision) {
        .forward => |forward| try std.testing.expectEqual(b.id, forward.target_session_id),
        .heartbeat => return error.ExpectedForward,
    }
}

test "la déconnexion de l'ancienne session préserve la reconnexion" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const old = try server.openSession();
    const current = try server.openSession();

    _ = try server.register(old.id, PEER_A);
    _ = try server.register(current.id, PEER_A);

    const departed = try server.disconnectPeer(old.id);
    try std.testing.expect(departed == null);
    try std.testing.expectEqual(@as(usize, 1), server.peerCount());

    const entry = (try server.registry.lookup(PEER_A)).?;
    try std.testing.expectEqual(current.id, entry.session_id);
}

test "une vraie déconnexion retourne le PeerId retiré" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const session = try server.openSession();
    _ = try server.register(session.id, PEER_A);

    const departed = (try server.disconnectPeer(session.id)) orelse
        return error.ExpectedPeerId;
    try std.testing.expectEqualStrings(PEER_A, &departed);
    try std.testing.expectEqual(@as(usize, 0), server.peerCount());
}

test "une cible déconnectée ne peut plus recevoir" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();
    const b = try server.openSession();

    _ = try server.register(a.id, PEER_A);
    _ = try server.register(b.id, PEER_B);
    try std.testing.expect(try server.disconnect(b.id));

    try std.testing.expectError(
        error.TargetOffline,
        server.resolve(a.id, message(.offer, PEER_A)),
    );
}

test "le heartbeat exige une session enregistrée" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();
    _ = try server.register(a.id, PEER_A);

    const decision = try server.resolve(a.id, message(.heartbeat, PEER_A));
    try std.testing.expect(decision == .heartbeat);
}

test "refuse un PeerId invalide" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();
    try std.testing.expectError(
        error.InvalidPeerId,
        server.register(a.id, "invalid"),
    );
}

test "une session ne peut pas changer d'identité après registration" {
    var server = Server.init(std.testing.allocator);
    defer server.deinit();

    const a = try server.openSession();
    _ = try server.register(a.id, PEER_A);

    try std.testing.expectError(
        error.AlreadyRegistered,
        server.register(a.id, PEER_B),
    );

    const original = (try server.registry.lookup(PEER_A)).?;
    try std.testing.expectEqual(a.id, original.session_id);

    try std.testing.expect((try server.registry.lookup(PEER_B)) == null);
}
