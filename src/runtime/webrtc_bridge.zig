const std = @import("std");
const platform = @import("platform");
const network_queue = @import("queue");

pub const MAX_RTC_PACKET_BYTES: usize = 1024 * 1024;

pub const DecodedPacket = struct {
    peer_id: [16]u8,
    msg_type: network_queue.MessageType,
    timestamp: u64,
    payload: []const u8,
};

/// Décode l'enveloppe RTC :
/// [0..16] Peer ID, [16] type, [17..25] timestamp LE, [25..] payload.
pub fn decodePacket(data: []const u8) !DecodedPacket {
    if (data.len < 25) return error.InvalidPacketLength;
    if (data.len > MAX_RTC_PACKET_BYTES) return error.PacketTooLarge;

    const msg_type: network_queue.MessageType = switch (data[16]) {
        1 => .handshake,
        2 => .egraph_sync,
        3 => .proof_request,
        4 => .proof_result,
        5 => .work_steal_request,
        6 => .work_steal_response,
        else => return error.UnknownMessageType,
    };

    var peer_id: [16]u8 = undefined;
    @memcpy(&peer_id, data[0..16]);

    const timestamp = std.mem.readInt(
        u64,
        @ptrCast(data[17..25].ptr),
        .little,
    );

    return .{
        .peer_id = peer_id,
        .msg_type = msg_type,
        .timestamp = timestamp,
        .payload = data[25..],
    };
}

fn hexNibble(value: u8) ?u8 {
    if (value >= '0' and value <= '9') return value - '0';
    if (value >= 'a' and value <= 'f') return value - 'a' + 10;
    if (value >= 'A' and value <= 'F') return value - 'A' + 10;
    return null;
}

/// Legacy rtc_init ABI carries a NUL-terminated 32-character hexadecimal ID.
pub fn peerIdMatchesLegacyHex(remote_peer_id: [*c]const u8, packet_peer_id: [16]u8) bool {
    if (remote_peer_id == null) return false;
    var parsed: [16]u8 = undefined;
    for (0..16) |i| {
        const high_byte = remote_peer_id[i * 2];
        if (high_byte == 0) return false;
        const low_byte = remote_peer_id[i * 2 + 1];
        if (low_byte == 0) return false;
        const hi = hexNibble(high_byte) orelse return false;
        const lo = hexNibble(low_byte) orelse return false;
        parsed[i] = (hi << 4) | lo;
    }
    if (remote_peer_id[32] != 0) return false;
    return std.mem.eql(u8, &parsed, &packet_peer_id);
}

/// Modern heaven_rtc_* ABI guarantees a raw 16-byte peer ID.
pub fn peerIdMatchesBinary(remote_peer_id: []const u8, packet_peer_id: [16]u8) bool {
    return remote_peer_id.len == packet_peer_id.len and
        std.mem.eql(u8, remote_peer_id, &packet_peer_id);
}

pub var global_queue: *network_queue.MessageQueue = undefined;
pub var global_allocator: std.mem.Allocator = undefined;

var bridge_mutex: std.Thread.Mutex = .{};
var accepting_messages = false;

pub fn activate(
    queue: *network_queue.MessageQueue,
    allocator: std.mem.Allocator,
) void {
    bridge_mutex.lock();
    defer bridge_mutex.unlock();

    global_queue = queue;
    global_allocator = allocator;
    accepting_messages = true;
}

pub fn shutdown() void {
    bridge_mutex.lock();
    defer bridge_mutex.unlock();
    accepting_messages = false;
}

fn enqueueDecoded(decoded: DecodedPacket) void {
    const payload = global_allocator.dupe(u8, decoded.payload) catch {
        platform.dbg("[RTC] Allocation payload impossible\n", .{});
        return;
    };
    global_queue.push(.{
        .msg_type = decoded.msg_type,
        .peer_id = decoded.peer_id,
        .payload = payload,
        .timestamp = decoded.timestamp,
    }) catch |err| {
        platform.dbg("[RTC] Erreur injection queue: {any}\n", .{err});
        global_allocator.free(payload);
    };
}

/// Legacy rtc_init callback: remote_peer_id is a bounded 32-hex C string.
pub export fn on_rtc_message(
    remote_peer_id: [*c]const u8,
    msg: [*c]const u8,
    len: usize,
) void {
    if (remote_peer_id == null or msg == null or len < 25 or len > MAX_RTC_PACKET_BYTES) return;
    bridge_mutex.lock();
    defer bridge_mutex.unlock();
    if (!accepting_messages) return;
    const decoded = decodePacket(msg[0..len]) catch |err| {
        platform.dbg("[RTC] Paquet invalide : {any}\n", .{err});
        return;
    };
    if (!peerIdMatchesLegacyHex(remote_peer_id, decoded.peer_id)) {
        platform.dbg("[RTC] Legacy peer ID mismatch\n", .{});
        return;
    }
    enqueueDecoded(decoded);
}

/// Modern HeavenRtcMessageCallback: peer_id is exactly 16 raw bytes.
/// Keep this entry point separate from the legacy NUL-terminated C-string ABI.
pub export fn on_heaven_rtc_message(
    remote_peer_id: [*c]const u8,
    msg: [*c]const u8,
    len: usize,
) void {
    if (remote_peer_id == null or msg == null or len < 25 or len > MAX_RTC_PACKET_BYTES) return;
    bridge_mutex.lock();
    defer bridge_mutex.unlock();
    if (!accepting_messages) return;
    const decoded = decodePacket(msg[0..len]) catch |err| {
        platform.dbg("[RTC] Paquet invalide : {any}\n", .{err});
        return;
    };
    if (!peerIdMatchesBinary(remote_peer_id[0..16], decoded.peer_id)) {
        platform.dbg("[RTC] Native peer ID mismatch\n", .{});
        return;
    }
    enqueueDecoded(decoded);
}

test "decodePacket décode l'enveloppe RTC" {
    var packet: [28]u8 = [_]u8{0} ** 28;
    packet[0] = 0xAB;
    packet[15] = 0xCD;
    packet[16] = 3;
    packet[17] = 0xD2;
    packet[18] = 0x04;
    packet[25] = 0x11;
    packet[26] = 0x22;
    packet[27] = 0x33;

    const decoded = try decodePacket(&packet);

    try std.testing.expectEqual(@as(u8, 0xAB), decoded.peer_id[0]);
    try std.testing.expectEqual(@as(u8, 0xCD), decoded.peer_id[15]);
    try std.testing.expectEqual(network_queue.MessageType.proof_request, decoded.msg_type);
    try std.testing.expectEqual(@as(u64, 1234), decoded.timestamp);
    try std.testing.expectEqualSlices(u8, &.{ 0x11, 0x22, 0x33 }, decoded.payload);
}

test "decodePacket rejette les enveloppes trop courtes" {
    try std.testing.expectError(error.InvalidPacketLength, decodePacket(&.{}));
}

test "decodePacket rejette les types inconnus" {
    var packet: [25]u8 = [_]u8{0} ** 25;
    packet[16] = 99;
    try std.testing.expectError(error.UnknownMessageType, decodePacket(&packet));
}

test "decodePacket rejects packets above the transport bound" {
    const packet = try std.testing.allocator.alloc(u8, MAX_RTC_PACKET_BYTES + 1);
    defer std.testing.allocator.free(packet);
    @memset(packet, 0);
    packet[16] = 3;
    try std.testing.expectError(error.PacketTooLarge, decodePacket(packet));
}

test "peerIdMatches checks envelope identity against the session peer identifier" {
    const expected = [_]u8{0xAB} ** 16;
    try std.testing.expect(peerIdMatches(&expected, expected));
    var other = expected;
    other[15] = 0xCD;
    try std.testing.expect(!peerIdMatches(&expected, other));
    try std.testing.expect(!peerIdMatches(&expected[0..15], expected));
}


test "legacy RTC peer ID parser validates bounded hexadecimal C strings" {
    const expected = [_]u8{ 0xAB, 0xCD, 0x00, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0, 0x11, 0x22, 0x33, 0x44, 0x55 };
    const valid = "abcd00123456789abcdef01122334455";
    const terminated = valid ++ "\x00";
    try std.testing.expect(peerIdMatchesLegacyHex(terminated.ptr, expected));
    try std.testing.expect(!peerIdMatchesLegacyHex("abcd00123456789abcdef0112233445g".ptr, expected));
    try std.testing.expect(!peerIdMatchesLegacyHex("abcd".ptr, expected));
}

test "native RTC peer ID comparison requires exactly sixteen binary bytes" {
    const expected = [_]u8{0xAB} ** 16;
    try std.testing.expect(peerIdMatchesBinary(&expected, expected));
    try std.testing.expect(!peerIdMatchesBinary(&expected[0..15], expected));
    var other = expected;
    other[15] = 0xCD;
    try std.testing.expect(!peerIdMatchesBinary(&other, expected));
}
