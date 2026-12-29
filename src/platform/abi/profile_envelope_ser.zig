//! Canonical bounded HVP2 wire codec for per-metric evidence envelopes.
//!
//! Layout (all integers little-endian):
//!   magic[4] | version:u16 | total_len:u32 | count:u16 | envelopes[count]
//! Each envelope is exactly 70 bytes. No allocation is performed.
//! This first codec tranche deliberately does not define cross-sample
//! temporal ordering; clock/window semantics remain a separate validation layer.

const std = @import("std");
const envelope_mod = @import("profile_envelope.zig");

pub const Envelope = envelope_mod.Envelope;
pub const MAGIC: [4]u8 = .{ 'H', 'V', 'P', '2' };
pub const VERSION: u16 = 2;
pub const ENVELOPE_BYTES: usize = 70;
pub const HEADER_BYTES: usize = 12;
pub const MAX_ENVELOPES: usize = 64;
pub const MAX_BYTES: usize = HEADER_BYTES + MAX_ENVELOPES * ENVELOPE_BYTES;

pub const EncodeError = error{TooManyEnvelopes, InvalidEnvelope};
pub const DecodeError = error{
    BadMagic,
    UnsupportedVersion,
    LengthMismatch,
    TooManyEnvelopes,
    UnexpectedEof,
    InvalidTag,
    InvalidEnvelope,
};

pub const Encoded = struct {
    bytes: [MAX_BYTES]u8 = undefined,
    len: usize = 0,

    pub fn slice(self: *const Encoded) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Decoded = struct {
    envelopes: [MAX_ENVELOPES]Envelope = undefined,
    count: usize = 0,

    pub fn slice(self: *const Decoded) []const Envelope {
        return self.envelopes[0..self.count];
    }
};

pub fn encode(envelopes: []const Envelope) EncodeError!Encoded {
    if (envelopes.len > MAX_ENVELOPES) return error.TooManyEnvelopes;

    var out = Encoded{};
    var pos: usize = 0;
    putBytes(&out.bytes, &pos, &MAGIC);
    putInt(&out.bytes, &pos, u16, VERSION);
    const total_len: u32 = @intCast(HEADER_BYTES + envelopes.len * ENVELOPE_BYTES);
    putInt(&out.bytes, &pos, u32, total_len);
    putInt(&out.bytes, &pos, u16, @intCast(envelopes.len));

    for (envelopes) |e| {
        e.validate() catch return error.InvalidEnvelope;
        putInt(&out.bytes, &pos, u16, e.version);
        putInt(&out.bytes, &pos, u8, @intFromEnum(e.kind));
        putInt(&out.bytes, &pos, u8, @intFromEnum(e.unit));
        putInt(&out.bytes, &pos, u8, @intFromEnum(e.scope));
        putInt(&out.bytes, &pos, u8, @intFromEnum(e.source));
        switch (e.value) {
            .unavailable => { putInt(&out.bytes, &pos, u8, 0); putInt(&out.bytes, &pos, u64, 0); },
            .measured => |v| { putInt(&out.bytes, &pos, u8, 1); putInt(&out.bytes, &pos, u64, v); },
            .estimated => |v| { putInt(&out.bytes, &pos, u8, 2); putInt(&out.bytes, &pos, u64, v); },
        }
        putInt(&out.bytes, &pos, u32, e.method_id);
        putInt(&out.bytes, &pos, u8, @intFromEnum(e.clock_domain));
        putInt(&out.bytes, &pos, u64, e.observed_at_ns);
        putInt(&out.bytes, &pos, u64, e.window_ns);
        putInt(&out.bytes, &pos, u8, @intFromEnum(e.quality));
        putInt(&out.bytes, &pos, u8, @intFromEnum(e.availability_reason));
        putBytes(&out.bytes, &pos, &e.provenance);
    }
    out.len = pos;
    return out;
}

pub fn decode(bytes: []const u8) DecodeError!Decoded {
    if (bytes.len < HEADER_BYTES) return error.UnexpectedEof;
    if (!std.mem.eql(u8, bytes[0..4], &MAGIC)) return error.BadMagic;

    var pos: usize = 4;
    const version = try readInt(bytes, &pos, u16);
    if (version != VERSION) return error.UnsupportedVersion;
    const total_len = try readInt(bytes, &pos, u32);
    const count: usize = try readInt(bytes, &pos, u16);
    if (count > MAX_ENVELOPES) return error.TooManyEnvelopes;
    const expected = HEADER_BYTES + count * ENVELOPE_BYTES;
    if (total_len != expected or bytes.len != expected) return error.LengthMismatch;

    var result = Decoded{ .count = count };
    for (0..count) |i| {
        var e: Envelope = undefined;
        e.version = try readInt(bytes, &pos, u16);
        e.kind = try readEnum(envelope_mod.Kind, bytes, &pos);
        e.unit = try readEnum(envelope_mod.Unit, bytes, &pos);
        e.scope = try readEnum(envelope_mod.Scope, bytes, &pos);
        e.source = try readEnum(envelope_mod.Source, bytes, &pos);
        const metric_tag = try readInt(bytes, &pos, u8);
        const metric_value = try readInt(bytes, &pos, u64);
        e.value = switch (metric_tag) {
            0 => blk: {
                // Canonical unavailable encoding has a zero payload. Reject
                // alternate byte strings for the same semantic value.
                if (metric_value != 0) return error.InvalidEnvelope;
                break :blk .unavailable;
            },
            1 => .{ .measured = metric_value },
            2 => .{ .estimated = metric_value },
            else => return error.InvalidTag,
        };
        e.method_id = try readInt(bytes, &pos, u32);
        e.clock_domain = try readEnum(envelope_mod.ClockDomain, bytes, &pos);
        e.observed_at_ns = try readInt(bytes, &pos, u64);
        e.window_ns = try readInt(bytes, &pos, u64);
        e.quality = try readEnum(envelope_mod.Quality, bytes, &pos);
        e.availability_reason = try readEnum(envelope_mod.AvailabilityReason, bytes, &pos);
        if (pos + e.provenance.len > bytes.len) return error.UnexpectedEof;
        @memcpy(&e.provenance, bytes[pos .. pos + e.provenance.len]);
        pos += e.provenance.len;
        e.validate() catch return error.InvalidEnvelope;
        result.envelopes[i] = e;
    }
    if (pos != bytes.len) return error.LengthMismatch;
    return result;
}

fn putBytes(dst: []u8, pos: *usize, src: []const u8) void {
    @memcpy(dst[pos.* .. pos.* + src.len], src);
    pos.* += src.len;
}

fn putInt(dst: []u8, pos: *usize, comptime T: type, value: T) void {
    var encoded: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &encoded, value, .little);
    putBytes(dst, pos, &encoded);
}

fn readInt(bytes: []const u8, pos: *usize, comptime T: type) DecodeError!T {
    if (pos.* + @sizeOf(T) > bytes.len) return error.UnexpectedEof;
    var encoded: [@sizeOf(T)]u8 = undefined;
    @memcpy(&encoded, bytes[pos.* .. pos.* + @sizeOf(T)]);
    pos.* += @sizeOf(T);
    return std.mem.readInt(T, &encoded, .little);
}

fn readEnum(comptime T: type, bytes: []const u8, pos: *usize) DecodeError!T {
    const tag = try readInt(bytes, pos, u8);
    return std.meta.intToEnum(T, tag) catch error.InvalidTag;
}

test "HVP2 empty and populated roundtrip" {
    const empty = try encode(&.{});
    const empty_decoded = try decode(empty.slice());
    try std.testing.expectEqual(@as(usize, 0), empty_decoded.count);

    const e = Envelope{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .source = .profiler,
        .value = .{ .measured = 123 },
        .clock_domain = .thread_cpu,
        .observed_at_ns = 900,
        .window_ns = 20,
        .quality = .exact,
        .availability_reason = .none,
    };
    const encoded = try encode(&.{e});
    try std.testing.expectEqual(HEADER_BYTES + ENVELOPE_BYTES, encoded.len);
    const decoded = try decode(encoded.slice());
    try std.testing.expectEqual(@as(usize, 1), decoded.count);
    try std.testing.expectEqual(e.computeId(), decoded.envelopes[0].computeId());
}

test "HVP2 rejects truncated and trailing data" {
    const encoded = try encode(&.{});
    try std.testing.expectError(error.UnexpectedEof, decode(encoded.slice()[0 .. encoded.len - 1]));
    var with_trailing: [HEADER_BYTES + 1]u8 = undefined;
    @memcpy(with_trailing[0..HEADER_BYTES], encoded.slice());
    with_trailing[HEADER_BYTES] = 0;
    try std.testing.expectError(error.LengthMismatch, decode(&with_trailing));
}

test "HVP2 rejects invalid enum and metric tags" {
    const e = Envelope{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .source = .profiler,
        .value = .{ .measured = 1 },
        .clock_domain = .thread_cpu,
        .quality = .exact,
        .availability_reason = .none,
    };
    var encoded = try encode(&.{e});
    // First envelope kind tag begins after the 12-byte header and version.
    encoded.bytes[14] = 255;
    try std.testing.expectError(error.InvalidTag, decode(encoded.slice()));

    encoded = try encode(&.{e});
    // Metric tag follows the four one-byte enum tags.
    encoded.bytes[18] = 255;
    try std.testing.expectError(error.InvalidTag, decode(encoded.slice()));
}


test "HVP2 rejects every strict prefix of a valid payload" {
    const e = Envelope{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .source = .profiler,
        .value = .{ .measured = 7 },
        .clock_domain = .thread_cpu,
        .quality = .exact,
        .availability_reason = .none,
    };
    const encoded = try encode(&.{e});
    for (0..encoded.len) |end| {
        const result = decode(encoded.slice()[0..end]);
        try std.testing.expectError(
            if (end < HEADER_BYTES) error.UnexpectedEof else error.LengthMismatch,
            result,
        );
    }
}

test "HVP2 rejects excessive count before envelope reads" {
    const encoded = try encode(&.{});
    var corrupt = encoded;
    // count is the final two bytes of the fixed header.
    corrupt.bytes[10] = @intCast(MAX_ENVELOPES + 1);
    corrupt.bytes[11] = 0;
    try std.testing.expectError(error.TooManyEnvelopes, decode(corrupt.slice()));
}


test "HVP2 rejects nonzero payload for unavailable metric" {
    const e = Envelope{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .source = .profiler,
        .value = .unavailable,
        .clock_domain = .unavailable,
        .quality = .partial,
        .availability_reason = .not_collected,
    };
    var encoded = try encode(&.{e});
    // Metric payload begins at offset 19 (header 12, envelope version 2,
    // four enum tags and metric tag).
    encoded.bytes[19] = 1;
    try std.testing.expectError(error.InvalidEnvelope, decode(encoded.slice()));
}


test "HVP2 empty payload matches canonical golden vector" {
    const encoded = try encode(&.{});
    const expected = [_]u8{
        'H', 'V', 'P', '2',
        2, 0,
        12, 0, 0, 0,
        0, 0,
    };
    try std.testing.expectEqualSlices(u8, &expected, encoded.slice());
}

test "HVP2 maximum envelope count stays within fixed capacity" {
    const e = Envelope{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .source = .profiler,
        .value = .{ .measured = 1 },
        .clock_domain = .thread_cpu,
        .quality = .exact,
        .availability_reason = .none,
    };
    var items: [MAX_ENVELOPES]Envelope = undefined;
    @memset(&items, e);
    const encoded = try encode(&items);
    try std.testing.expectEqual(MAX_BYTES, encoded.len);
    const decoded = try decode(encoded.slice());
    try std.testing.expectEqual(MAX_ENVELOPES, decoded.count);
    try std.testing.expectError(error.TooManyEnvelopes, encode(&([_]Envelope{e} ** (MAX_ENVELOPES + 1))));
}


test "HVP2 deterministic byte mutations never break canonicality" {
    const samples = [_]Envelope{
        .{
            .kind = .cpu_time,
            .unit = .nanoseconds,
            .scope = .task,
            .source = .profiler,
            .value = .{ .measured = 123 },
            .clock_domain = .thread_cpu,
            .observed_at_ns = 900,
            .window_ns = 20,
            .quality = .exact,
            .availability_reason = .none,
        },
        .{
            .kind = .energy,
            .unit = .picojoules,
            .scope = .hardware_domain,
            .source = .hardware_counter,
            .value = .{ .estimated = 456 },
            .clock_domain = .device,
            .observed_at_ns = 901,
            .window_ns = 30,
            .quality = .estimated,
            .availability_reason = .none,
        },
        .{
            .kind = .rss,
            .unit = .bytes,
            .scope = .process,
            .source = .operating_system,
            .value = .unavailable,
            .clock_domain = .unavailable,
            .quality = .partial,
            .availability_reason = .permission_denied,
        },
    };
    const valid = try encode(&samples);
    for (0..valid.len) |offset| {
        for (0..256) |byte_value| {
            var mutated = valid;
            mutated.bytes[offset] = @intCast(byte_value);
            if (decode(mutated.slice())) |decoded| {
                const canonical = try encode(decoded.slice());
                try std.testing.expectEqualSlices(u8, mutated.slice(), canonical.slice());
            } else |_| {}
        }
    }
}


test "HVP2 rejects unsupported header and envelope versions" {
    const encoded_empty = try encode(&.{});
    var bad_header = encoded_empty;
    bad_header.bytes[4] = VERSION + 1;
    try std.testing.expectError(error.UnsupportedVersion, decode(bad_header.slice()));

    const e = Envelope{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .source = .profiler,
        .value = .{ .measured = 1 },
        .clock_domain = .thread_cpu,
        .quality = .exact,
        .availability_reason = .none,
    };
    var bad_envelope = try encode(&.{e});
    bad_envelope.bytes[12] = envelope_mod.CURRENT_VERSION + 1;
    try std.testing.expectError(error.InvalidEnvelope, decode(bad_envelope.slice()));
}

test "HVP2 rejects declared length mismatch before body decode" {
    var encoded = try encode(&.{});
    encoded.bytes[6] = 13;
    try std.testing.expectError(error.LengthMismatch, decode(encoded.slice()));
}


test "HVP2 populated envelope matches canonical golden vector" {
    const e = Envelope{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .source = .profiler,
        .value = .{ .measured = 123 },
        .clock_domain = .thread_cpu,
        .observed_at_ns = 900,
        .window_ns = 20,
        .quality = .exact,
        .availability_reason = .none,
    };
    const encoded = try encode(&.{e});
    const expected = [_]u8{ 72, 86, 80, 50, 2, 0, 82, 0, 0, 0, 1, 0, 2, 0, 1, 0, 0, 1, 1, 123, 0, 0, 0, 123, 0, 0, 0, 0, 0, 0, 0, 3, 132, 3, 0, 0, 132, 3, 0, 0, 20, 0, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    try std.testing.expectEqualSlices(u8, &expected, encoded.slice());
}


test "HVP2 seeded multi-byte mutations preserve canonicality" {
    const e = Envelope{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .source = .profiler,
        .value = .{ .measured = 123 },
        .clock_domain = .thread_cpu,
        .observed_at_ns = 900,
        .window_ns = 20,
        .quality = .exact,
        .availability_reason = .none,
    };
    const valid = try encode(&.{e});
    var state: u64 = 0x9e3779b97f4a7c15;
    for (0..4096) |_| {
        var mutated = valid;
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        const changes: usize = 1 + @as(usize, @intCast(state % 8));
        for (0..changes) |_| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            const offset: usize = @intCast(state % valid.len);
            mutated.bytes[offset] = @truncate(state >> 32);
        }
        if (decode(mutated.slice())) |decoded| {
            const canonical = try encode(decoded.slice());
            try std.testing.expectEqualSlices(u8, mutated.slice(), canonical.slice());
        } else |_| {}
    }
}


test "HVP2 deterministic generated envelopes roundtrip without identity drift" {
    for (0..4096) |index| {
        const i: u64 = @intCast(index);
        var e = Envelope{
            .kind = if (index % 3 == 2) .instructions else .cpu_time,
            .unit = if (index % 3 == 2) .count else .nanoseconds,
            .scope = switch (index % 5) {
                0 => .task,
                1 => .actor,
                2 => .process,
                3 => .runtime,
                else => .node,
            },
            .source = switch (index % 4) {
                0 => .profiler,
                1 => .engine_counter,
                2 => .operating_system,
                else => .deterministic_test,
            },
            .value = switch (index % 3) {
                0 => .{ .measured = i *% 17 },
                1 => .{ .estimated = i *% 19 },
                else => .unavailable,
            },
            .method_id = @truncate(i *% 31),
            .clock_domain = if (index % 3 == 2) .unavailable else .thread_cpu,
            .observed_at_ns = i *% 101,
            .window_ns = i % 997,
            .quality = switch (index % 3) {
                0 => .exact,
                1 => .estimated,
                else => .partial,
            },
            .availability_reason = if (index % 3 == 2) .not_collected else .none,
        };
        for (&e.provenance, 0..) |*byte, offset| {
            byte.* = @truncate(i +% @as(u64, @intCast(offset)) *% 13);
        }

        try e.validate();
        const encoded = try encode(&.{e});
        const decoded = try decode(encoded.slice());
        try std.testing.expectEqual(@as(usize, 1), decoded.count);
        try std.testing.expectEqual(e.computeId(), decoded.envelopes[0].computeId());
        const reencoded = try encode(decoded.slice());
        try std.testing.expectEqualSlices(u8, encoded.slice(), reencoded.slice());
    }
}
