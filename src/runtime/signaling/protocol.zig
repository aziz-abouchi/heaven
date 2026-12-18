const std = @import("std");

pub const VERSION: u32 = 1;
pub const PEER_ID_HEX_LEN: usize = 32;
pub const MAX_FRAME_SIZE: usize = 1024 * 1024;

pub const Kind = enum {
    register,
    registered,
    peer_list,
    offer,
    answer,
    ice_candidate,
    peer_left,
    heartbeat,
    protocol_error,
};

pub const Message = struct {
    version: u32 = VERSION,
    kind: Kind,
    sender_peer_id: []const u8,
    target_peer_id: ?[]const u8 = null,
    request_id: ?[]const u8 = null,
    payload: ?[]const u8 = null,
};

pub const DecodedMessage = struct {
    parsed: std.json.Parsed(std.json.Value),
    message: Message,

    pub fn deinit(self: *DecodedMessage) void {
        self.parsed.deinit();
        self.* = undefined;
    }
};

fn kindName(kind: Kind) []const u8 {
    return switch (kind) {
        .register => "register",
        .registered => "registered",
        .peer_list => "peer_list",
        .offer => "offer",
        .answer => "answer",
        .ice_candidate => "ice_candidate",
        .peer_left => "peer_left",
        .heartbeat => "heartbeat",
        .protocol_error => "error",
    };
}

fn parseKind(name: []const u8) !Kind {
    const kinds = [_]Kind{
        .register, .registered, .peer_list, .offer, .answer,
        .ice_candidate, .peer_left, .heartbeat, .protocol_error,
    };
    for (kinds) |kind| {
        if (std.mem.eql(u8, name, kindName(kind))) return kind;
    }
    return error.UnknownMessageType;
}

pub fn isValidPeerId(id: []const u8) bool {
    if (id.len != PEER_ID_HEX_LEN) return false;
    for (id) |c| {
        if (!std.ascii.isHex(c)) return false;
    }
    return true;
}

fn validate(message: Message) !void {
    if (message.version != VERSION) return error.UnsupportedVersion;
    if (!isValidPeerId(message.sender_peer_id)) return error.InvalidPeerId;

    if (message.target_peer_id) |target| {
        if (!isValidPeerId(target)) return error.InvalidPeerId;
    }
    if (message.request_id) |id| {
        if (id.len == 0) return error.InvalidRequestId;
    }

    switch (message.kind) {
        .offer, .answer, .ice_candidate => {
            if (message.target_peer_id == null) return error.MissingTarget;
            if (message.payload == null) return error.MissingPayload;
        },
        else => {},
    }
}

pub fn encode(allocator: std.mem.Allocator, message: Message) ![]u8 {
    try validate(message);

    const WireMessage = struct {
        version: u32,
        @"type": []const u8,
        sender_peer_id: []const u8,
        target_peer_id: ?[]const u8,
        request_id: ?[]const u8,
        payload: ?[]const u8,
    };

    return try std.json.Stringify.valueAlloc(allocator, WireMessage{
        .version = message.version,
        .@"type" = kindName(message.kind),
        .sender_peer_id = message.sender_peer_id,
        .target_peer_id = message.target_peer_id,
        .request_id = message.request_id,
        .payload = message.payload,
    }, .{});
}

fn getString(object: std.json.ObjectMap, key: []const u8) ![]const u8 {
    const value = object.get(key) orelse return error.MissingField;
    if (value != .string) return error.InvalidFieldType;
    return value.string;
}

fn getOptionalString(object: std.json.ObjectMap, key: []const u8) !?[]const u8 {
    const value = object.get(key) orelse return null;
    if (value == .null) return null;
    if (value != .string) return error.InvalidFieldType;
    return value.string;
}

/// Les slices retournées appartiennent à DecodedMessage.
/// Elles restent valides jusqu'à decoded.deinit().
pub fn decode(allocator: std.mem.Allocator, bytes: []const u8) !DecodedMessage {
    if (bytes.len == 0 or bytes.len > MAX_FRAME_SIZE)
        return error.InvalidFrameSize;

    var parsed = try std.json.parseFromSlice(
        std.json.Value, allocator, bytes, .{},
    );
    errdefer parsed.deinit();

    if (parsed.value != .object) return error.InvalidMessage;
    const object = parsed.value.object;

    const version = object.get("version") orelse return error.MissingField;
    if (version != .integer or version.integer < 0 or
        version.integer > std.math.maxInt(u32))
        return error.InvalidVersion;

    const message = Message{
        .version = @intCast(version.integer),
        .kind = try parseKind(try getString(object, "type")),
        .sender_peer_id = try getString(object, "sender_peer_id"),
        .target_peer_id = try getOptionalString(object, "target_peer_id"),
        .request_id = try getOptionalString(object, "request_id"),
        .payload = try getOptionalString(object, "payload"),
    };

    try validate(message);
    return .{ .parsed = parsed, .message = message };
}

test "PeerId hexadecimal" {
    try std.testing.expect(isValidPeerId("00112233445566778899aabbccddeeff"));
    try std.testing.expect(isValidPeerId("AABBCCDDEEFF00112233445566778899"));
    try std.testing.expect(!isValidPeerId("0011"));
    try std.testing.expect(!isValidPeerId("00112233445566778899aabbccddeefg"));
}

test "register encode/decode" {
    const allocator = std.testing.allocator;
    const original = Message{
        .kind = .register,
        .sender_peer_id = "00112233445566778899aabbccddeeff",
        .request_id = "req-1",
    };

    const bytes = try encode(allocator, original);
    defer allocator.free(bytes);

    var decoded = try decode(allocator, bytes);
    defer decoded.deinit();

    try std.testing.expectEqual(VERSION, decoded.message.version);
    try std.testing.expectEqual(Kind.register, decoded.message.kind);
    try std.testing.expectEqualStrings(original.sender_peer_id, decoded.message.sender_peer_id);
    try std.testing.expectEqualStrings("req-1", decoded.message.request_id.?);
}

test "offer conserve le SDP et ses caractères spéciaux" {
    const allocator = std.testing.allocator;
    const sdp = "v=0\r\no=- 123 2 IN IP4 127.0.0.1\r\ns=Heaven \"P2P\"\\session\r\na=end-of-candidates\r\n";

    const bytes = try encode(allocator, .{
        .kind = .offer,
        .sender_peer_id = "00112233445566778899aabbccddeeff",
        .target_peer_id = "ffeeddccbbaa99887766554433221100",
        .payload = sdp,
    });
    defer allocator.free(bytes);

    var decoded = try decode(allocator, bytes);
    defer decoded.deinit();

    try std.testing.expectEqual(Kind.offer, decoded.message.kind);
    try std.testing.expectEqualStrings(sdp, decoded.message.payload.?);
}

test "JSON invalide et type inconnu rejetés" {
    const allocator = std.testing.allocator;

    try std.testing.expectError(
        error.SyntaxError,
        decode(allocator, "{not-json"),
    );
    try std.testing.expectError(
        error.UnknownMessageType,
        decode(allocator,
            "{\"version\":1,\"type\":\"unknown\",\"sender_peer_id\":\"00112233445566778899aabbccddeeff\"}"),
    );
}

test "version incompatible et PeerId invalide rejetés" {
    const allocator = std.testing.allocator;

    try std.testing.expectError(error.UnsupportedVersion, encode(allocator, .{
        .version = 2,
        .kind = .register,
        .sender_peer_id = "00112233445566778899aabbccddeeff",
    }));

    try std.testing.expectError(error.InvalidPeerId, encode(allocator, .{
        .kind = .register,
        .sender_peer_id = "not-a-peer-id",
    }));
}

test "offer sans destinataire ou payload rejetée" {
    const allocator = std.testing.allocator;

    try std.testing.expectError(error.MissingTarget, encode(allocator, .{
        .kind = .offer,
        .sender_peer_id = "00112233445566778899aabbccddeeff",
        .payload = "v=0",
    }));

    try std.testing.expectError(error.MissingPayload, encode(allocator, .{
        .kind = .offer,
        .sender_peer_id = "00112233445566778899aabbccddeeff",
        .target_peer_id = "ffeeddccbbaa99887766554433221100",
    }));
}

test "trames vides et trop grandes rejetées" {
    const allocator = std.testing.allocator;

    try std.testing.expectError(error.InvalidFrameSize, decode(allocator, ""));

    const oversized = try allocator.alloc(u8, MAX_FRAME_SIZE + 1);
    defer allocator.free(oversized);
    @memset(oversized, ' ');

    try std.testing.expectError(error.InvalidFrameSize, decode(allocator, oversized));
}
