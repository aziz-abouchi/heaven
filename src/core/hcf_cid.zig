//! Heaven Content Fabric — strict CIDv1 subset.
//!
//! This module deliberately owns only content identifiers and block integrity.
//! It does not perform I/O, peer discovery, persistence, or publisher trust.
//! Supported multibase: lower-case base32 (RFC 4648, no padding).
//! Supported codecs: raw (0x55), dag-cbor (0x71).
//! Supported multihashes: sha2-256 (0x12), blake3-256 (0x1e).
//!
//! Unknown codecs and hash functions are rejected instead of being silently
//! interpreted. Extend this table only with matching conformance vectors.

const std = @import("std");

pub const Codec = enum(u64) {
    raw = 0x55,
    dag_cbor = 0x71,
};

pub const HashCode = enum(u64) {
    sha2_256 = 0x12,
    blake3_256 = 0x1e,
};

pub const Digest = [32]u8;
pub const max_binary_len = 36;
pub const max_text_len = 59;

pub const Error = error{
    InvalidMultibase,
    InvalidBase32,
    NonCanonicalBase32,
    InvalidVarint,
    VarintOverflow,
    UnsupportedVersion,
    UnsupportedCodec,
    UnsupportedMultihash,
    InvalidDigestLength,
    InputTooLarge,
    OutputTooSmall,
    InvalidCid,
    ContentTooLarge,
    DigestMismatch,
};

pub const Cid = struct {
    version: u64 = 1,
    codec: Codec,
    hash_code: HashCode,
    digest: Digest,

    /// Hash caller-provided bytes. This is O(bytes.len): callers handling external
    /// input MUST enforce their profile's byte/time budget before invoking it.
    pub fn fromBytes(codec: Codec, hash_code: HashCode, bytes: []const u8) Cid {
        var digest: Digest = undefined;
        switch (hash_code) {
            .sha2_256 => std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{}),
            .blake3_256 => std.crypto.hash.Blake3.hash(bytes, &digest, .{}),
        }
        return .{ .codec = codec, .hash_code = hash_code, .digest = digest };
    }

    pub fn verify(self: Cid, bytes: []const u8) bool {
        // A public Cid value may be constructed without decode(); never verify
        // an unsupported version merely because its digest happens to match.
        if (self.version != 1) return false;
        const actual = fromBytes(self.codec, self.hash_code, bytes);
        return std.mem.eql(u8, &self.digest, &actual.digest);
    }

    /// Verify untrusted or externally sourced bytes under an explicit caller
    /// budget. The size check happens before any hashing work.
    pub fn verifyBounded(self: Cid, bytes: []const u8, max_bytes: usize) Error!void {
        if (bytes.len > max_bytes) return error.ContentTooLarge;
        if (self.version != 1) return error.UnsupportedVersion;
        if (!self.verify(bytes)) return error.DigestMismatch;
    }

    /// Encode the binary CIDv1 form into caller-owned storage.
    pub fn encodeBinary(self: Cid, out: []u8) Error![]const u8 {
        if (self.version != 1) return error.UnsupportedVersion;
        if (out.len < max_binary_len) return error.OutputTooSmall;

        var index: usize = 0;
        index += writeVarint(1, out[index..]);
        index += writeVarint(@intFromEnum(self.codec), out[index..]);
        index += writeVarint(@intFromEnum(self.hash_code), out[index..]);
        index += writeVarint(self.digest.len, out[index..]);
        @memcpy(out[index .. index + self.digest.len], &self.digest);
        index += self.digest.len;
        return out[0..index];
    }

    /// Encode a canonical lower-case base32 CID with multibase prefix 'b'.
    pub fn encode(self: Cid, out: []u8) Error![]const u8 {
        var binary: [max_binary_len]u8 = undefined;
        const bytes = try self.encodeBinary(&binary);
        const required = 1 + (bytes.len * 8 + 4) / 5;
        if (out.len < required) return error.OutputTooSmall;

        out[0] = 'b';
        var accumulator: u32 = 0;
        var bits: usize = 0;
        var index: usize = 1;
        for (bytes) |byte| {
            accumulator = (accumulator << 8) | byte;
            bits += 8;
            while (bits >= 5) {
                bits -= 5;
                out[index] = base32_alphabet[(accumulator >> @as(u5, @intCast(bits))) & 0x1f];
                index += 1;
            }
            accumulator &= (@as(u32, 1) << @as(u5, @intCast(bits))) - 1;
        }
        if (bits != 0) {
            out[index] = base32_alphabet[(accumulator << @as(u5, @intCast(5 - bits))) & 0x1f];
            index += 1;
        }
        return out[0..index];
    }

    /// Parse only canonical CIDv1/base32 identifiers from the supported subset.
    pub fn decode(text: []const u8) Error!Cid {
        if (text.len < 2 or text[0] != 'b') return error.InvalidMultibase;
        if (text.len > max_text_len) return error.InputTooLarge;

        var binary: [max_binary_len]u8 = undefined;
        const bytes = try decodeBase32(text[1..], &binary);
        return decodeBinary(bytes);
    }

    pub fn decodeBinary(bytes: []const u8) Error!Cid {
        if (bytes.len == 0 or bytes.len > max_binary_len) return error.InvalidCid;
        var index: usize = 0;
        const version = try readVarint(bytes, &index);
        if (version != 1) return error.UnsupportedVersion;

        const codec_value = try readVarint(bytes, &index);
        const codec: Codec = std.meta.intToEnum(Codec, codec_value) catch return error.UnsupportedCodec;

        const hash_value = try readVarint(bytes, &index);
        const hash_code: HashCode = std.meta.intToEnum(HashCode, hash_value) catch return error.UnsupportedMultihash;

        const digest_len = try readVarint(bytes, &index);
        if (digest_len != 32) return error.InvalidDigestLength;
        if (bytes.len - index != 32) return error.InvalidCid;

        var digest: Digest = undefined;
        @memcpy(&digest, bytes[index..]);
        return .{ .codec = codec, .hash_code = hash_code, .digest = digest };
    }
};

const base32_alphabet = "abcdefghijklmnopqrstuvwxyz234567";

fn base32Value(byte: u8) ?u5 {
    for (base32_alphabet, 0..) |candidate, index| {
        if (byte == candidate) return @intCast(index);
    }
    return null;
}

fn decodeBase32(input: []const u8, out: []u8) Error![]const u8 {
    if (input.len == 0) return error.InvalidBase32;
    var accumulator: u32 = 0;
    var bits: usize = 0;
    var index: usize = 0;
    for (input) |byte| {
        const value = base32Value(byte) orelse return error.InvalidBase32;
        accumulator = (accumulator << 5) | value;
        bits += 5;
        if (bits >= 8) {
            bits -= 8;
            if (index >= out.len) return error.OutputTooSmall;
            out[index] = @truncate(accumulator >> @as(u5, @intCast(bits)));
            index += 1;
        }
        accumulator &= (@as(u32, 1) << @as(u5, @intCast(bits))) - 1;
    }
    if (bits >= 5 or accumulator != 0) return error.NonCanonicalBase32;
    if (index == 0) return error.InvalidBase32;
    return out[0..index];
}

fn writeVarint(value: u64, out: []u8) usize {
    var remaining = value;
    var index: usize = 0;
    while (remaining >= 0x80) : (index += 1) {
        out[index] = @as(u8, @truncate(remaining)) | 0x80;
        remaining >>= 7;
    }
    out[index] = @truncate(remaining);
    return index + 1;
}

fn readVarint(bytes: []const u8, index: *usize) Error!u64 {
    var value: u64 = 0;
    var shift: u6 = 0;
    var count: usize = 0;
    while (index.* < bytes.len and count < 10) : (count += 1) {
        const byte = bytes[index.*];
        index.* += 1;
        const payload: u64 = byte & 0x7f;
        if (shift == 63 and payload > 1) return error.VarintOverflow;
        value |= payload << shift;
        if ((byte & 0x80) == 0) {
            // Multi-byte varints whose final group is zero are non-canonical.
            if (count > 0 and payload == 0) return error.InvalidVarint;
            return value;
        }
        if (shift > 56) return error.VarintOverflow;
        shift += 7;
    }
    return error.InvalidVarint;
}

test "bounded verification rejects oversized input before hashing" {
    const cid = Cid.fromBytes(.raw, .sha2_256, "1234");
    try cid.verifyBounded("1234", 4);
    try std.testing.expectError(error.ContentTooLarge, cid.verifyBounded("12345", 4));
    try std.testing.expectError(error.DigestMismatch, cid.verifyBounded("1235", 4));

    var unsupported = cid;
    unsupported.version = 2;
    try std.testing.expectError(error.ContentTooLarge, unsupported.verifyBounded("12345", 4));
    try std.testing.expectError(error.UnsupportedVersion, unsupported.verifyBounded("1234", 4));
}

test "CID encoding accepts exact caller-owned buffers" {
    const cid = Cid.fromBytes(.dag_cbor, .blake3_256, "heaven");
    var binary: [max_binary_len]u8 = undefined;
    try std.testing.expectEqual(@as(usize, max_binary_len), (try cid.encodeBinary(&binary)).len);
    var short_binary: [max_binary_len - 1]u8 = undefined;
    try std.testing.expectError(error.OutputTooSmall, cid.encodeBinary(&short_binary));

    var text: [max_text_len]u8 = undefined;
    try std.testing.expectEqual(@as(usize, max_text_len), (try cid.encode(&text)).len);
    var short_text: [max_text_len - 1]u8 = undefined;
    try std.testing.expectError(error.OutputTooSmall, cid.encode(&short_text));
}

test "CIDv1 known raw sha2-256 empty block vector roundtrips" {
    const expected = "bafkreihdwdcefgh4dqkjv67uzcmw7ojee6xedzdetojuzjevtenxquvyku";
    const cid = try Cid.decode(expected);
    try std.testing.expectEqual(Codec.raw, cid.codec);
    try std.testing.expectEqual(HashCode.sha2_256, cid.hash_code);
    try std.testing.expect(cid.verify(""));
    var encoded: [max_text_len]u8 = undefined;
    try std.testing.expectEqualStrings(expected, try cid.encode(&encoded));
}

test "BLAKE3-256 empty input matches the published digest vector" {
    const expected = [_]u8{
        0xaf, 0x13, 0x49, 0xb9, 0xf5, 0xf9, 0xa1, 0xa6,
        0xa0, 0x40, 0x4d, 0xea, 0x36, 0xdc, 0xc9, 0x49,
        0x9b, 0xcb, 0x25, 0xc9, 0xad, 0xc1, 0x12, 0xb7,
        0xcc, 0x9a, 0x93, 0xca, 0xe4, 0x1f, 0x32, 0x62,
    };
    const cid = Cid.fromBytes(.raw, .blake3_256, "");
    try std.testing.expectEqualSlices(u8, &expected, &cid.digest);
}

test "CID verification rejects unsupported in-memory versions" {
    var cid = Cid.fromBytes(.raw, .sha2_256, "heaven");
    cid.version = 2;
    try std.testing.expect(!cid.verify("heaven"));
}

test "CIDv1 supports BLAKE3 blocks and rejects altered content" {
    const cid = Cid.fromBytes(.raw, .blake3_256, "heaven content");
    try std.testing.expect(cid.verify("heaven content"));
    try std.testing.expect(!cid.verify("Heaven content"));
    var encoded: [max_text_len]u8 = undefined;
    const text = try cid.encode(&encoded);
    const decoded = try Cid.decode(text);
    try std.testing.expectEqual(HashCode.blake3_256, decoded.hash_code);
    try std.testing.expect(decoded.verify("heaven content"));
}

test "CID parser rejects noncanonical base32 and unsupported multibase" {
    try std.testing.expectError(error.InvalidMultibase, Cid.decode("zabc"));
    try std.testing.expectError(error.InvalidBase32, Cid.decode("bABC"));
    try std.testing.expectError(error.NonCanonicalBase32, Cid.decode("bbb"));
}

test "CID binary parser rejects unsupported versions codecs and hash functions" {
    const unsupported_version = [_]u8{ 0x02, 0x55, 0x12, 0x20 } ++ [_]u8{0} ** 32;
    try std.testing.expectError(error.UnsupportedVersion, Cid.decodeBinary(&unsupported_version));
    const unsupported_codec = [_]u8{ 0x01, 0x99, 0x12, 0x20 } ++ [_]u8{0} ** 32;
    try std.testing.expectError(error.UnsupportedCodec, Cid.decodeBinary(&unsupported_codec));
    const unsupported_hash = [_]u8{ 0x01, 0x55, 0x99, 0x20 } ++ [_]u8{0} ** 32;
    try std.testing.expectError(error.UnsupportedMultihash, Cid.decodeBinary(&unsupported_hash));
    const wrong_digest_len = [_]u8{ 0x01, 0x55, 0x12, 0x10 } ++ [_]u8{0} ** 16;
    try std.testing.expectError(error.InvalidDigestLength, Cid.decodeBinary(&wrong_digest_len));
}

test "CID parser rejects truncated and overflowing varints" {
    try std.testing.expectError(error.InvalidVarint, Cid.decodeBinary(&.{ 0x81 }));
    // Overflow the first varint (CID version), before any later field is parsed.
    const overflow = [_]u8{ 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x02 };
    try std.testing.expectError(error.VarintOverflow, Cid.decodeBinary(&overflow));
}
