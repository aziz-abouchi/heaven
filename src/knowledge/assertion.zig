const std = @import("std");
pub const triple = @import("triple");

pub const Status = enum {
    asserted,
    imported,
    derived,
    inferred,
    certified,
};

pub const Confidence = enum {
    low,
    medium,
    high,
};

pub const SourceKind = enum {
    user,
    wikidata,
    rdf,
    rdfs,
    owl,
    llm,
    smt,
    lean,
    rocq,
    internal,
};

pub const SnapshotId = struct {
    low: u64,
    high: u64,

    pub fn eql(a: SnapshotId, b: SnapshotId) bool {
        return a.low == b.low and a.high == b.high;
    }
};

/// Stable local fingerprint of a derivation within a particular premise snapshot.
/// This is deterministic but non-cryptographic: it is not proof or authenticity.
pub const DerivationId = struct {
    low: u64,
    high: u64,

    pub fn eql(a: DerivationId, b: DerivationId) bool {
        return a.low == b.low and a.high == b.high;
    }

    /// Identifies a rule application by its versioned rule ID and ordered premises.
    /// Snapshot identity is included so identical indices from different stores
    /// cannot accidentally denote the same derivation context.
    pub fn fromPremises(rule_id: []const u8, premises: []const PremiseRef) DerivationId {
        var low = std.hash.Wyhash.init(0x4445_5249_5645_0001);
        var high = std.hash.Wyhash.init(0x4445_5249_5645_0002);
        hashDerivationU64(&low, &high, 1); // Derivation digest schema version.
        hashDerivationU64(&low, &high, rule_id.len);
        low.update(rule_id);
        high.update(rule_id);
        hashDerivationU64(&low, &high, premises.len);
        for (premises) |premise| {
            hashDerivationU64(&low, &high, premise.snapshot_id.low);
            hashDerivationU64(&low, &high, premise.snapshot_id.high);
            hashDerivationU64(&low, &high, @intCast(premise.assertion_index));
        }
        return .{ .low = low.final(), .high = high.final() };
    }
};

fn hashDerivationU64(low: *std.hash.Wyhash, high: *std.hash.Wyhash, value: u64) void {
    var bytes: [8]u8 = undefined;
    for (0..8) |index| {
        bytes[index] = @truncate(value >> @intCast(index * 8));
    }
    low.update(&bytes);
    high.update(&bytes);
}

/// Identifies one premise in an immutable, content-addressed Store snapshot.
/// Snapshot IDs use a deterministic non-cryptographic digest; they are not
/// authenticity tokens and must not be used against adversarial collisions.
pub const PremiseRef = struct {
    snapshot_id: SnapshotId,
    assertion_index: usize,

    pub fn eql(a: PremiseRef, b: PremiseRef) bool {
        return a.snapshot_id.eql(b.snapshot_id) and a.assertion_index == b.assertion_index;
    }
};

pub const Provenance = struct {
    source: SourceKind,
    source_id: ?[]const u8 = null,
    timestamp: i64 = 0,
    revision: ?[]const u8 = null,
    /// Stable identifier of the inference/derivation rule, when applicable.
    rule_id: ?[]const u8 = null,
    /// Indices of premise assertions in the source KnowledgeStore snapshot.
    /// These are references, not proofs; the source snapshot must be retained.
    premise_ids: []const usize = &.{},
    /// Content-addressed references for the same premises; preferred by new consumers.
    premise_refs: []const PremiseRef = &.{},
};

pub const Assertion = struct {
    triple: triple.Triple,
    status: Status,
    confidence: ?Confidence = null,
    provenance: Provenance,
};


test "derivation IDs bind rule, ordered premises and source snapshot" {
    const snapshot = SnapshotId{ .low = 11, .high = 22 };
    const premises = [_]PremiseRef{
        .{ .snapshot_id = snapshot, .assertion_index = 3 },
        .{ .snapshot_id = snapshot, .assertion_index = 8 },
    };
    const original = DerivationId.fromPremises("rule.v1", &premises);
    const repeated = DerivationId.fromPremises("rule.v1", &premises);
    try std.testing.expect(original.eql(repeated));

    const reversed = [_]PremiseRef{ premises[1], premises[0] };
    try std.testing.expect(!original.eql(DerivationId.fromPremises("rule.v1", &reversed)));
    try std.testing.expect(!original.eql(DerivationId.fromPremises("rule.v2", &premises)));

    var other_snapshot = premises;
    other_snapshot[0].snapshot_id = .{ .low = 11, .high = 23 };
    try std.testing.expect(!original.eql(DerivationId.fromPremises("rule.v1", &other_snapshot)));
}
