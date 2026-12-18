const std = @import("std");
const protocol = @import("protocol.zig");
const registry_mod = @import("registry.zig");

pub const Registry = registry_mod.Registry;

pub const Forward = struct {
    target_peer_id: registry_mod.PeerId,
    target_session_id: u64,
    kind: protocol.Kind,
    request_id: ?[]const u8,
    payload: []const u8,
};

pub const Decision = union(enum) {
    forward: Forward,
    heartbeat,
};

pub const Router = struct {
    registry: *Registry,

    pub fn init(registry: *Registry) Router {
        return .{ .registry = registry };
    }

    /// Produit une décision de routage. Les slices payload/request_id
    /// restent empruntées au message fourni par l'appelant.
    pub fn resolve(self: *Router, session_id: u64, message: protocol.Message) !Decision {
        switch (message.kind) {
            .heartbeat => {
                try self.registry.verifySession(message.sender_peer_id, session_id);
                return .heartbeat;
            },
            .register => return error.RegistrationRequired,
            .registered, .peer_list, .peer_left, .protocol_error => {
                return error.ServerOnlyMessage;
            },
            .offer, .answer, .ice_candidate => {
                const target_id = message.target_peer_id orelse return error.MissingTarget;
                const payload = message.payload orelse return error.MissingPayload;

                const route = try self.registry.resolveRoute(
                    message.sender_peer_id,
                    session_id,
                    target_id,
                );

                return .{ .forward = .{
                    .target_peer_id = route.target,
                    .target_session_id = route.target_session_id,
                    .kind = message.kind,
                    .request_id = message.request_id,
                    .payload = payload,
                } };
            },
        }
    }
};

fn testPeer(byte: u8) []const u8 {
    return switch (byte) {
        1 => "11111111111111111111111111111111",
        2 => "22222222222222222222222222222222",
        3 => "33333333333333333333333333333333",
        else => unreachable,
    };
}

fn setupRegistry(allocator: std.mem.Allocator) !Registry {
    var registry = Registry.init(allocator);
    _ = try registry.register(testPeer(1), 101);
    _ = try registry.register(testPeer(2), 202);
    return registry;
}

fn makeMessage(kind: protocol.Kind, sender: []const u8) protocol.Message {
    return .{
        .version = protocol.VERSION,
        .kind = kind,
        .sender_peer_id = sender,
        .target_peer_id = testPeer(2),
        .request_id = "req-1",
        .payload = "opaque-sdp",
    };
}

test "route une offre vers la session active du destinataire" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);

    const decision = try router.resolve(101, makeMessage(.offer, testPeer(1)));
    switch (decision) {
        .forward => |forward| {
            try std.testing.expectEqual(@as(u64, 202), forward.target_session_id);
            try std.testing.expectEqual(protocol.Kind.offer, forward.kind);
            try std.testing.expectEqualStrings("opaque-sdp", forward.payload);
            try std.testing.expectEqualStrings(testPeer(2), &forward.target_peer_id);
        },
        .heartbeat => return error.ExpectedForward,
    }
}

test "refuse un émetteur inconnu" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);

    try std.testing.expectError(
        error.UnknownSender,
        router.resolve(999, makeMessage(.offer, testPeer(3))),
    );
}

test "refuse une ancienne session émettrice" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);

    try std.testing.expectError(
        error.StaleSession,
        router.resolve(100, makeMessage(.offer, testPeer(1))),
    );
}

test "refuse une cible hors ligne" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);
    var message = makeMessage(.offer, testPeer(1));
    message.target_peer_id = testPeer(3);

    try std.testing.expectError(error.TargetOffline, router.resolve(101, message));
}

test "refuse le routage vers soi-même" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);
    var message = makeMessage(.offer, testPeer(1));
    message.target_peer_id = testPeer(1);

    try std.testing.expectError(error.SelfRoute, router.resolve(101, message));
}

test "refuse les messages réservés au serveur" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);

    inline for (.{ .registered, .peer_list, .peer_left, .protocol_error }) |kind| {
        try std.testing.expectError(
            error.ServerOnlyMessage,
            router.resolve(101, makeMessage(kind, testPeer(1))),
        );
    }
}

test "la registration reste réservée au traitement initial" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);

    try std.testing.expectError(
        error.RegistrationRequired,
        router.resolve(101, makeMessage(.register, testPeer(1))),
    );
}

test "accepte le heartbeat d'une session authentifiée" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);

    try std.testing.expectEqual(
        Decision.heartbeat,
        try router.resolve(101, makeMessage(.heartbeat, testPeer(1))),
    );
}

test "refuse le heartbeat d'une ancienne session" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);

    try std.testing.expectError(
        error.StaleSession,
        router.resolve(100, makeMessage(.heartbeat, testPeer(1))),
    );
}

test "refuse une offre sans destinataire" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);
    var message = makeMessage(.offer, testPeer(1));
    message.target_peer_id = null;

    try std.testing.expectError(error.MissingTarget, router.resolve(101, message));
}

test "refuse une offre sans payload" {
    var registry = try setupRegistry(std.testing.allocator);
    defer registry.deinit();
    var router = Router.init(&registry);
    var message = makeMessage(.offer, testPeer(1));
    message.payload = null;

    try std.testing.expectError(error.MissingPayload, router.resolve(101, message));
}
