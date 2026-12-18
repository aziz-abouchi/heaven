const std = @import("std");
const protocol = @import("protocol.zig");

pub const HEADER_SIZE: usize = 4;
pub const MAX_FRAME_SIZE: usize = protocol.MAX_FRAME_SIZE;

pub const Frame = struct {
    payload: []const u8,
    consumed: usize,
};

/// Construit une trame : longueur Big Endian sur 4 octets + payload.
pub fn encodeFrame(
    allocator: std.mem.Allocator,
    payload: []const u8,
) ![]u8 {
    if (payload.len == 0 or payload.len > MAX_FRAME_SIZE)
        return error.InvalidFrameSize;

    const frame = try allocator.alloc(u8, HEADER_SIZE + payload.len);

    const len: u32 = @intCast(payload.len);
    frame[0] = @truncate(len >> 24);
    frame[1] = @truncate(len >> 16);
    frame[2] = @truncate(len >> 8);
    frame[3] = @truncate(len);

    @memcpy(frame[HEADER_SIZE..], payload);
    return frame;
}

/// Retourne null si le buffer ne contient pas encore une trame complète.
/// Le payload retourné emprunte la mémoire de buffer.
pub fn nextFrame(buffer: []const u8) !?Frame {
    if (buffer.len < HEADER_SIZE) return null;

    const len: usize =
        (@as(usize, buffer[0]) << 24) |
        (@as(usize, buffer[1]) << 16) |
        (@as(usize, buffer[2]) << 8) |
        @as(usize, buffer[3]);

    if (len == 0 or len > MAX_FRAME_SIZE)
        return error.InvalidFrameSize;

    const total = HEADER_SIZE + len;
    if (buffer.len < total) return null;

    return Frame{
        .payload = buffer[HEADER_SIZE..total],
        .consumed = total,
    };
}

test "encodage Big Endian et décodage d'une trame" {
    const allocator = std.testing.allocator;
    const payload = "{\"type\":\"heartbeat\"}";

    const encoded = try encodeFrame(allocator, payload);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(u8, 0), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0), encoded[1]);
    try std.testing.expectEqual(@as(u8, 0), encoded[2]);
    try std.testing.expectEqual(@as(u8, payload.len), encoded[3]);

    const decoded = (try nextFrame(encoded)).?;
    try std.testing.expectEqualStrings(payload, decoded.payload);
    try std.testing.expectEqual(encoded.len, decoded.consumed);
}

test "une trame fragmentée reste incomplète jusqu'au dernier octet" {
    const allocator = std.testing.allocator;
    const payload = "{\"type\":\"register\"}";

    const encoded = try encodeFrame(allocator, payload);
    defer allocator.free(encoded);

    for (0..encoded.len) |end| {
        try std.testing.expect((try nextFrame(encoded[0..end])) == null);
    }

    const decoded = (try nextFrame(encoded)).?;
    try std.testing.expectEqualStrings(payload, decoded.payload);
}

test "plusieurs trames consécutives sont décodables" {
    const allocator = std.testing.allocator;

    const first = try encodeFrame(allocator, "premiere");
    defer allocator.free(first);

    const second = try encodeFrame(allocator, "seconde");
    defer allocator.free(second);

    const combined = try allocator.alloc(u8, first.len + second.len);
    defer allocator.free(combined);

    @memcpy(combined[0..first.len], first);
    @memcpy(combined[first.len..], second);

    const decoded_first = (try nextFrame(combined)).?;
    try std.testing.expectEqualStrings("premiere", decoded_first.payload);

    const remaining = combined[decoded_first.consumed..];
    const decoded_second = (try nextFrame(remaining)).?;
    try std.testing.expectEqualStrings("seconde", decoded_second.payload);

    try std.testing.expectEqual(@as(usize, 0), remaining[decoded_second.consumed..].len);
}

test "un buffer partiel peut contenir une première trame complète" {
    const allocator = std.testing.allocator;

    const first = try encodeFrame(allocator, "A");
    defer allocator.free(first);

    const second = try encodeFrame(allocator, "B");
    defer allocator.free(second);

    const partial = try allocator.alloc(u8, first.len + 2);
    defer allocator.free(partial);

    @memcpy(partial[0..first.len], first);
    @memcpy(partial[first.len..], second[0..2]);

    const decoded = (try nextFrame(partial)).?;
    try std.testing.expectEqualStrings("A", decoded.payload);

    try std.testing.expect((try nextFrame(partial[decoded.consumed..])) == null);
}

test "taille nulle et taille excessive rejetées" {
    const allocator = std.testing.allocator;

    try std.testing.expectError(error.InvalidFrameSize, encodeFrame(allocator, ""));

    const too_large = try allocator.alloc(u8, MAX_FRAME_SIZE + 1);
    defer allocator.free(too_large);
    try std.testing.expectError(error.InvalidFrameSize, encodeFrame(allocator, too_large));

    const zero_header = [_]u8{ 0, 0, 0, 0 };
    try std.testing.expectError(error.InvalidFrameSize, nextFrame(&zero_header));

    const oversized_header = [_]u8{ 0, 0x10, 0, 1 };
    try std.testing.expectError(error.InvalidFrameSize, nextFrame(&oversized_header));
}

test "un en-tête incomplet ne provoque pas d'erreur" {
    const partial = [_]u8{ 0, 0, 0 };
    try std.testing.expect((try nextFrame(&partial)) == null);
}


/// Accumulateur borné pour les lectures TCP partielles.
/// pop() retourne une copie possédée par l'appelant.
pub const Receiver = struct {
    allocator: std.mem.Allocator,
    buffer: []u8,
    len: usize = 0,

    const MAX_BUFFER_SIZE = HEADER_SIZE + MAX_FRAME_SIZE;

    pub fn init(allocator: std.mem.Allocator) !Receiver {
        return .{
            .allocator = allocator,
            .buffer = try allocator.alloc(u8, 0),
        };
    }

    pub fn deinit(self: *Receiver) void {
        self.allocator.free(self.buffer);
        self.* = undefined;
    }

    fn ensureCapacity(self: *Receiver, needed: usize) !void {
        if (needed > MAX_BUFFER_SIZE) return error.BufferLimitExceeded;
        if (needed <= self.buffer.len) return;

        var new_capacity: usize = if (self.buffer.len == 0) 4096 else self.buffer.len;
        while (new_capacity < needed) {
            new_capacity = @min(new_capacity * 2, MAX_BUFFER_SIZE);
        }

        const new_buffer = try self.allocator.alloc(u8, new_capacity);
        @memcpy(new_buffer[0..self.len], self.buffer[0..self.len]);
        self.allocator.free(self.buffer);
        self.buffer = new_buffer;
    }

    /// Ajoute les octets reçus depuis TCP.
    /// L'appelant doit extraire les trames avant de dépasser la capacité.
    pub fn feed(self: *Receiver, bytes: []const u8) !void {
        if (bytes.len > MAX_BUFFER_SIZE - self.len)
            return error.BufferLimitExceeded;

        const needed = self.len + bytes.len;
        try self.ensureCapacity(needed);

        @memcpy(self.buffer[self.len..needed], bytes);
        self.len = needed;
    }

    /// Extrait la prochaine trame complète.
    /// Retourne null si les données reçues sont encore incomplètes.
    /// La mémoire retournée appartient à l'appelant.
    pub fn pop(self: *Receiver) !?[]u8 {
        const frame = (try nextFrame(self.buffer[0..self.len])) orelse return null;

        const payload = try self.allocator.dupe(u8, frame.payload);
        const remaining = self.len - frame.consumed;

        std.mem.copyForwards(
            u8,
            self.buffer[0..remaining],
            self.buffer[frame.consumed..self.len],
        );

        self.len = remaining;
        return payload;
    }

    pub fn pendingBytes(self: *const Receiver) usize {
        return self.len;
    }
};

test "Receiver reconstitue une trame fragmentee" {
    const allocator = std.testing.allocator;

    const encoded = try encodeFrame(allocator, "message-fragmente");
    defer allocator.free(encoded);

    var receiver = try Receiver.init(allocator);
    defer receiver.deinit();

    try receiver.feed(encoded[0..2]);
    try std.testing.expect((try receiver.pop()) == null);

    try receiver.feed(encoded[2..7]);
    try std.testing.expect((try receiver.pop()) == null);

    try receiver.feed(encoded[7..]);

    const message = (try receiver.pop()).?;
    defer allocator.free(message);

    try std.testing.expectEqualStrings("message-fragmente", message);
    try std.testing.expectEqual(@as(usize, 0), receiver.pendingBytes());
    try std.testing.expect((try receiver.pop()) == null);
}

test "Receiver extrait plusieurs trames dans l'ordre" {
    const allocator = std.testing.allocator;

    const first = try encodeFrame(allocator, "premier");
    defer allocator.free(first);

    const second = try encodeFrame(allocator, "deuxieme");
    defer allocator.free(second);

    const third = try encodeFrame(allocator, "troisieme");
    defer allocator.free(third);

    var receiver = try Receiver.init(allocator);
    defer receiver.deinit();

    try receiver.feed(first);
    try receiver.feed(second);
    try receiver.feed(third);

    const a = (try receiver.pop()).?;
    defer allocator.free(a);
    const b = (try receiver.pop()).?;
    defer allocator.free(b);
    const c = (try receiver.pop()).?;
    defer allocator.free(c);

    try std.testing.expectEqualStrings("premier", a);
    try std.testing.expectEqualStrings("deuxieme", b);
    try std.testing.expectEqualStrings("troisieme", c);
    try std.testing.expect((try receiver.pop()) == null);
}

test "Receiver conserve une trame incomplete apres extraction" {
    const allocator = std.testing.allocator;

    const first = try encodeFrame(allocator, "A");
    defer allocator.free(first);

    const second = try encodeFrame(allocator, "message-B");
    defer allocator.free(second);

    var receiver = try Receiver.init(allocator);
    defer receiver.deinit();

    try receiver.feed(first);
    try receiver.feed(second[0..3]);

    const a = (try receiver.pop()).?;
    defer allocator.free(a);
    try std.testing.expectEqualStrings("A", a);

    try std.testing.expect((try receiver.pop()) == null);

    try receiver.feed(second[3..]);

    const b = (try receiver.pop()).?;
    defer allocator.free(b);
    try std.testing.expectEqualStrings("message-B", b);
}

test "Receiver refuse un buffer qui depasse sa limite" {
    const allocator = std.testing.allocator;

    var receiver = try Receiver.init(allocator);
    defer receiver.deinit();

    const oversized = try allocator.alloc(u8, HEADER_SIZE + MAX_FRAME_SIZE + 1);
    defer allocator.free(oversized);

    try std.testing.expectError(
        error.BufferLimitExceeded,
        receiver.feed(oversized),
    );

    try std.testing.expectEqual(@as(usize, 0), receiver.pendingBytes());
}

test "Receiver ne perd pas les donnees apres un echec d allocation logique" {
    const allocator = std.testing.allocator;

    var receiver = try Receiver.init(allocator);
    defer receiver.deinit();

    try receiver.feed(&[_]u8{ 0, 0, 0, 1, 'X' });

    const message = (try receiver.pop()).?;
    defer allocator.free(message);

    try std.testing.expectEqualStrings("X", message);
    try std.testing.expectEqual(@as(usize, 0), receiver.pendingBytes());
}
