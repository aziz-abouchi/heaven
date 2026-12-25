const triple = @import("triple");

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
