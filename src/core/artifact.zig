//! Typed, immutable-by-contract artifact envelope for cross-engine exchange.
//!
//! Content identity covers only canonical semantic content: kind, schema version,
//! semantic profile, and payload bytes. Origin, provenance, epistemic status,
//! timestamps and loss annotations are deliberately excluded.
//!
//! The 128-bit Wyhash identifier is deterministic and suitable for local
//! deduplication/cache keys. It is NOT cryptographic and must not be used as
//! an authenticity, integrity, or adversarial collision-resistance primitive.

const std = @import("std");

pub const Kind = enum(u8) {
    expression,
    proposition,
    proof,
    assertion,
    observation,
    model,
    transformation,
    calculation,
    intention,
};

pub const Status = enum(u8) {
    observed,
    imported,
    proposed,
    asserted,
    derived,
    inferred,
    tested,
    certified,
    rejected,
};

pub const EpistemicLevel = enum(u8) {
    unspecified,
    heuristic,
    empirical,
    derived,
    formally_checked,
};

pub const ContentId = struct {
    low: u64,
    high: u64,

    pub fn eql(a: ContentId, b: ContentId) bool {
        return a.low == b.low and a.high == b.high;
    }
};

pub const Origin = struct {
    source: []const u8,
    source_id: ?[]const u8 = null,
    revision: ?[]const u8 = null,
};

pub const Provenance = struct {
    parents: []const ContentId = &.{},
    transformation: ?[]const u8 = null,
};

pub const Artifact = struct {
    kind: Kind,
    schema_version: u32,
    payload: []const u8,
    semantic_profile: []const u8,
    origin: Origin,
    provenance: Provenance = .{},
    status: Status = .proposed,
    epistemic: EpistemicLevel = .unspecified,
    assumptions: []const []const u8 = &.{},
    losses: []const []const u8 = &.{},

    /// Deterministic identity of the canonical semantic content.
    /// Metadata changes do not change this identifier.
    pub fn contentId(self: Artifact) ContentId {
        var low = std.hash.Wyhash.init(0x4845_4156_454e_0001);
        var high = std.hash.Wyhash.init(0x4845_4156_454e_0002);

        updateU8(&low, @intFromEnum(self.kind));
        updateU8(&high, @intFromEnum(self.kind));
        updateU32(&low, self.schema_version);
        updateU32(&high, self.schema_version);
        updateField(&low, self.semantic_profile);
        updateField(&high, self.semantic_profile);
        updateField(&low, self.payload);
        updateField(&high, self.payload);

        return .{ .low = low.final(), .high = high.final() };
    }

    pub fn validate(self: Artifact) error{ InvalidSchemaVersion, MissingSemanticProfile, MissingOrigin }!void {
        if (self.schema_version == 0) return error.InvalidSchemaVersion;
        if (self.semantic_profile.len == 0) return error.MissingSemanticProfile;
        if (self.origin.source.len == 0) return error.MissingOrigin;
    }
};

fn updateU8(hasher: *std.hash.Wyhash, value: u8) void {
    const bytes = [_]u8{value};
    hasher.update(&bytes);
}

fn updateU32(hasher: *std.hash.Wyhash, value: u32) void {
    var bytes: [4]u8 = undefined;
    for (0..4) |i| bytes[i] = @truncate(value >> @as(u5, @intCast(i * 8)));
    hasher.update(&bytes);
}

fn updateField(hasher: *std.hash.Wyhash, value: []const u8) void {
    updateU32(hasher, @intCast(value.len));
    hasher.update(value);
}

test "content identity is stable and independent from provenance metadata" {
    const first = Artifact{
        .kind = .expression,
        .schema_version = 1,
        .payload = "x + 0",
        .semantic_profile = "heaven.core.expr/v1",
        .origin = .{ .source = "user", .source_id = "chat-1" },
    };
    const second = Artifact{
        .kind = .expression,
        .schema_version = 1,
        .payload = "x + 0",
        .semantic_profile = "heaven.core.expr/v1",
        .origin = .{ .source = "agent", .source_id = "proposal-9", .revision = "r2" },
        .status = .tested,
        .epistemic = .empirical,
        .losses = &.{"source formatting omitted"},
    };
    try std.testing.expect(first.contentId().eql(second.contentId()));
}

test "content identity changes with semantic content, kind, schema, or profile" {
    const base = Artifact{
        .kind = .expression,
        .schema_version = 1,
        .payload = "x + 0",
        .semantic_profile = "heaven.core.expr/v1",
        .origin = .{ .source = "test" },
    };
    var changed = base;
    changed.payload = "x";
    try std.testing.expect(!base.contentId().eql(changed.contentId()));

    changed = base;
    changed.kind = .proposition;
    try std.testing.expect(!base.contentId().eql(changed.contentId()));

    changed = base;
    changed.schema_version = 2;
    try std.testing.expect(!base.contentId().eql(changed.contentId()));

    changed = base;
    changed.semantic_profile = "heaven.cas.expr/v1";
    try std.testing.expect(!base.contentId().eql(changed.contentId()));
}

test "artifact validation rejects missing schema, semantic profile and origin" {
    const valid = Artifact{
        .kind = .assertion,
        .schema_version = 1,
        .payload = "subject predicate object",
        .semantic_profile = "rdf-triple/v1",
        .origin = .{ .source = "turtle-import" },
    };
    try valid.validate();

    var invalid = valid;
    invalid.schema_version = 0;
    try std.testing.expectError(error.InvalidSchemaVersion, invalid.validate());

    invalid = valid;
    invalid.semantic_profile = "";
    try std.testing.expectError(error.MissingSemanticProfile, invalid.validate());

    invalid = valid;
    invalid.origin.source = "";
    try std.testing.expectError(error.MissingOrigin, invalid.validate());
}

test "length-prefixing distinguishes ambiguous field concatenations" {
    const a = Artifact{
        .kind = .expression,
        .schema_version = 1,
        .payload = "ab",
        .semantic_profile = "c",
        .origin = .{ .source = "test" },
    };
    const b = Artifact{
        .kind = .expression,
        .schema_version = 1,
        .payload = "b",
        .semantic_profile = "ac",
        .origin = .{ .source = "test" },
    };
    try std.testing.expect(!a.contentId().eql(b.contentId()));
}
