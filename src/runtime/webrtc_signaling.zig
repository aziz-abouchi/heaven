const std = @import("std");
const protocol = @import("signaling/protocol.zig");

pub const PeerId = [16]u8;
pub const MAX_SIGNAL_PAYLOAD = protocol.MAX_FRAME_SIZE;

pub const IceCandidate = struct {
    candidate: []const u8,
    mid: []const u8,
};

pub fn peerIdToHex(peer_id: *const PeerId) [protocol.PEER_ID_HEX_LEN]u8 {
    const digits = "0123456789abcdef";
    var result: [protocol.PEER_ID_HEX_LEN]u8 = undefined;
    for (peer_id.*, 0..) |byte, i| {
        result[i * 2] = digits[byte >> 4];
        result[i * 2 + 1] = digits[byte & 0x0f];
    }
    return result;
}

pub fn peerIdFromHex(value: []const u8) !PeerId {
    if (!protocol.isValidPeerId(value)) return error.InvalidPeerId;
    var result: PeerId = undefined;
    for (0..result.len) |i| {
        const high = std.fmt.charToDigit(value[i * 2], 16) catch return error.InvalidPeerId;
        const low = std.fmt.charToDigit(value[i * 2 + 1], 16) catch return error.InvalidPeerId;
        result[i] = (@as(u8, high) << 4) | @as(u8, low);
    }
    return result;
}

fn validateText(bytes: []const u8) !void {
    if (bytes.len == 0) return error.EmptyPayload;
    if (bytes.len > MAX_SIGNAL_PAYLOAD) return error.PayloadTooLarge;
    if (std.mem.indexOfScalar(u8, bytes, 0) != null) return error.EmbeddedNul;
}

pub fn encodeDescription(
    allocator: std.mem.Allocator,
    kind: protocol.Kind,
    sdp: []const u8,
) ![]u8 {
    if (kind != .offer and kind != .answer) return error.InvalidDescriptionKind;
    try validateText(sdp);
    return try allocator.dupe(u8, sdp);
}

pub fn decodeDescription(kind: protocol.Kind, payload: []const u8) ![]const u8 {
    if (kind != .offer and kind != .answer) return error.InvalidDescriptionKind;
    try validateText(payload);
    return payload;
}

pub fn encodeIceCandidate(
    allocator: std.mem.Allocator,
    candidate: []const u8,
    mid: []const u8,
) ![]u8 {
    try validateText(candidate);
    if (mid.len > 256 or std.mem.indexOfScalar(u8, mid, 0) != null)
        return error.InvalidMid;
    const encoded = try std.json.Stringify.valueAlloc(allocator, IceCandidate{
        .candidate = candidate,
        .mid = mid,
    }, .{});
    errdefer allocator.free(encoded);
    if (encoded.len > MAX_SIGNAL_PAYLOAD) return error.PayloadTooLarge;
    return encoded;
}

pub fn decodeIceCandidate(
    allocator: std.mem.Allocator,
    payload: []const u8,
) !std.json.Parsed(IceCandidate) {
    try validateText(payload);
    var parsed = std.json.parseFromSlice(IceCandidate, allocator, payload, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidCandidatePayload,
    };
    errdefer parsed.deinit();
    try validateText(parsed.value.candidate);
    if (parsed.value.mid.len > 256 or
        std.mem.indexOfScalar(u8, parsed.value.mid, 0) != null)
        return error.InvalidMid;
    return parsed;
}

test "PeerId binaire et hexadécimal round-trip" {
    const original = PeerId{
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
        0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff,
    };
    const encoded = peerIdToHex(&original);
    try std.testing.expectEqualStrings("00112233445566778899aabbccddeeff", &encoded);
    const decoded = try peerIdFromHex(&encoded);
    try std.testing.expectEqualSlices(u8, &original, &decoded);
    try std.testing.expectError(error.InvalidPeerId, peerIdFromHex("not-a-peer"));
}

test "SDP payloads preserve bytes and reject invalid kinds" {
    const allocator = std.testing.allocator;
    const sdp = "v=0\r\no=- 42 1 IN IP4 127.0.0.1\r\ns=Heaven\r\n";
    const encoded = try encodeDescription(allocator, .offer, sdp);
    defer allocator.free(encoded);
    try std.testing.expectEqualStrings(sdp, try decodeDescription(.offer, encoded));
    try std.testing.expectError(error.InvalidDescriptionKind, encodeDescription(allocator, .heartbeat, sdp));
    try std.testing.expectError(error.EmptyPayload, decodeDescription(.answer, ""));
}

test "ICE candidate payload JSON round-trip" {
    const allocator = std.testing.allocator;
    const candidate = "candidate:1 1 UDP 2122260223 192.0.2.1 5000 typ host";
    const encoded = try encodeIceCandidate(allocator, candidate, "0");
    defer allocator.free(encoded);
    var decoded = try decodeIceCandidate(allocator, encoded);
    defer decoded.deinit();
    try std.testing.expectEqualStrings(candidate, decoded.value.candidate);
    try std.testing.expectEqualStrings("0", decoded.value.mid);
}

test "ICE candidate payload rejects malformed and oversized metadata" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.InvalidCandidatePayload, decodeIceCandidate(allocator, "{"));
    const too_long_mid = [_]u8{'x'} ** 257;
    try std.testing.expectError(error.InvalidMid, encodeIceCandidate(allocator, "candidate:1", &too_long_mid));
    try std.testing.expectError(error.EmbeddedNul, encodeIceCandidate(allocator, "candidate\x00bad", ""));
}
