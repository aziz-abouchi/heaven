const std = @import("std");
const protocol = @import("protocol.zig");

pub const PeerId = [protocol.PEER_ID_HEX_LEN]u8;

pub const Entry = struct {
    session_id: u64,
};

/// Registre des sessions de signalisation actives.
/// Aucun socket ni pointeur externe n'est conservé ici.
pub const Registry = struct {
    allocator: std.mem.Allocator,
    entries: std.AutoHashMap(PeerId, Entry),
    mutex: std.Thread.Mutex = .{},

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{
            .allocator = allocator,
            .entries = std.AutoHashMap(PeerId, Entry).init(allocator),
        };
    }

    pub fn deinit(self: *Registry) void {
        self.entries.deinit();
        self.* = undefined;
    }

    fn normalize(peer_id: []const u8) !PeerId {
        if (!protocol.isValidPeerId(peer_id)) return error.InvalidPeerId;

        var key: PeerId = undefined;
        for (peer_id, 0..) |c, i| {
            key[i] = std.ascii.toLower(c);
        }
        return key;
    }

    /// Enregistre ou remplace une session.
    /// Retourne l'ancien identifiant de session en cas de reconnexion.
    pub fn register(
        self: *Registry,
        peer_id: []const u8,
        session_id: u64,
    ) !?u64 {
        const key = try normalize(peer_id);

        self.mutex.lock();
        defer self.mutex.unlock();

        const previous = self.entries.get(key);
        try self.entries.put(key, .{ .session_id = session_id });

        return if (previous) |entry| entry.session_id else null;
    }

    pub fn lookup(
        self: *Registry,
        peer_id: []const u8,
    ) !?Entry {
        const key = try normalize(peer_id);

        self.mutex.lock();
        defer self.mutex.unlock();

        return self.entries.get(key);
    }

    /// Supprime uniquement si la session correspond encore.
    /// Une ancienne connexion ne peut pas supprimer une reconnexion.
    pub fn unregister(
        self: *Registry,
        peer_id: []const u8,
        session_id: u64,
    ) !bool {
        const key = try normalize(peer_id);

        self.mutex.lock();
        defer self.mutex.unlock();

        const current = self.entries.get(key) orelse return false;
        if (current.session_id != session_id) return false;

        return self.entries.remove(key);
    }


    /// Vérifie qu'une session est toujours propriétaire de cette identité.
    pub fn verifySession(self: *Registry, peer_id: []const u8, session_id: u64) !void {
        const key = try normalize(peer_id);
        self.mutex.lock();
        defer self.mutex.unlock();

        const entry = self.entries.get(key) orelse return error.UnknownSender;
        if (entry.session_id != session_id) return error.StaleSession;
    }

    pub const RouteSnapshot = struct {
        sender: PeerId,
        target: PeerId,
        target_session_id: u64,
    };

    /// Résout une route sous un seul verrou.
    /// Le résultat est un instantané : le serveur devra encore vérifier
    /// que la session destinataire est active avant de lui remettre le message.
    pub fn resolveRoute(
        self: *Registry,
        sender_id: []const u8,
        sender_session_id: u64,
        target_id: []const u8,
    ) !RouteSnapshot {
        const sender_key = try normalize(sender_id);
        const target_key = try normalize(target_id);

        self.mutex.lock();
        defer self.mutex.unlock();

        const sender_entry = self.entries.get(sender_key) orelse return error.UnknownSender;
        if (sender_entry.session_id != sender_session_id) return error.StaleSession;

        if (std.mem.eql(u8, &sender_key, &target_key)) return error.SelfRoute;

        const target_entry = self.entries.get(target_key) orelse return error.TargetOffline;

        return .{
            .sender = sender_key,
            .target = target_key,
            .target_session_id = target_entry.session_id,
        };
    }

    /// Copie les identités actuellement enregistrées.
    /// L'appelant possède le slice retourné.
    pub fn snapshot(self: *Registry) ![]PeerId {
        self.mutex.lock();
        defer self.mutex.unlock();

        const result = try self.allocator.alloc(PeerId, self.entries.count());
        errdefer self.allocator.free(result);

        var iterator = self.entries.iterator();
        var index: usize = 0;

        while (iterator.next()) |item| {
            result[index] = item.key_ptr.*;
            index += 1;
        }

        return result;
    }

    pub fn count(self: *Registry) usize {
        self.mutex.lock();
        defer self.mutex.unlock();

        return self.entries.count();
    }
};

test "enregistrement et recherche d'une session" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    const peer = "00112233445566778899aabbccddeeff";

    try std.testing.expect((try registry.register(peer, 42)) == null);

    const entry = (try registry.lookup(peer)).?;
    try std.testing.expectEqual(@as(u64, 42), entry.session_id);
    try std.testing.expectEqual(@as(usize, 1), registry.count());
}

test "reconnexion remplace la session precedente" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    const peer = "00112233445566778899aabbccddeeff";

    try std.testing.expect((try registry.register(peer, 10)) == null);

    const previous = (try registry.register(peer, 20)).?;
    try std.testing.expectEqual(@as(u64, 10), previous);

    const current = (try registry.lookup(peer)).?;
    try std.testing.expectEqual(@as(u64, 20), current.session_id);
    try std.testing.expectEqual(@as(usize, 1), registry.count());
}

test "une ancienne session ne supprime pas la reconnexion" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    const peer = "00112233445566778899aabbccddeeff";

    _ = try registry.register(peer, 10);
    _ = try registry.register(peer, 20);

    try std.testing.expect(!(try registry.unregister(peer, 10)));

    const current = (try registry.lookup(peer)).?;
    try std.testing.expectEqual(@as(u64, 20), current.session_id);

    try std.testing.expect(try registry.unregister(peer, 20));
    try std.testing.expect((try registry.lookup(peer)) == null);
    try std.testing.expectEqual(@as(usize, 0), registry.count());
}

test "les PeerId sont normalises sans distinction de casse" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    const lower = "00112233445566778899aabbccddeeff";
    const upper = "00112233445566778899AABBCCDDEEFF";

    _ = try registry.register(lower, 7);

    const entry = (try registry.lookup(upper)).?;
    try std.testing.expectEqual(@as(u64, 7), entry.session_id);

    const replaced = (try registry.register(upper, 8)).?;
    try std.testing.expectEqual(@as(u64, 7), replaced);
    try std.testing.expectEqual(@as(usize, 1), registry.count());
}

test "un PeerId invalide est rejete" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    try std.testing.expectError(
        error.InvalidPeerId,
        registry.register("invalid", 1),
    );

    try std.testing.expectError(
        error.InvalidPeerId,
        registry.lookup("invalid"),
    );

    try std.testing.expectError(
        error.InvalidPeerId,
        registry.unregister("invalid", 1),
    );

    try std.testing.expectEqual(@as(usize, 0), registry.count());
}

test "snapshot retourne les identites actives" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    const peer_a = "00112233445566778899aabbccddeeff";
    const peer_b = "ffeeddccbbaa99887766554433221100";

    _ = try registry.register(peer_a, 1);
    _ = try registry.register(peer_b, 2);

    const peers = try registry.snapshot();
    defer allocator.free(peers);

    try std.testing.expectEqual(@as(usize, 2), peers.len);

    var found_a = false;
    var found_b = false;

    for (peers) |peer| {
        if (std.mem.eql(u8, &peer, peer_a)) found_a = true;
        if (std.mem.eql(u8, &peer, peer_b)) found_b = true;
    }

    try std.testing.expect(found_a);
    try std.testing.expect(found_b);
}

test "snapshot vide retourne un slice vide" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    const peers = try registry.snapshot();
    defer allocator.free(peers);

    try std.testing.expectEqual(@as(usize, 0), peers.len);
}
