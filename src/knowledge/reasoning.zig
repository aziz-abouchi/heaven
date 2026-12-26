//! Shared, provenance-preserving evidence contract for development assistance.
//! Solver outputs remain proposals; only a local proof checker can certify them.
const std = @import("std");
const assertion = @import("assertion");
const knowledge_store = @import("knowledge_store");

pub const Engine = enum { knowledge_store, minikanren, prolog, ontology, typechecker, egraph, smt_solver, lean, rocq, semantic_search, knowledge_extraction, llm, external_tool };
pub const Outcome = enum { candidate, logical_consequence, ontology_inference, rejected, locally_verified };
pub const Trust = enum { untrusted, source_asserted, derived, inferred, externally_claimed, kernel_checked };

pub const Evidence = struct {
    engine: Engine,
    outcome: Outcome,
    trust: Trust,
    derivation_id: ?assertion.DerivationId = null,
    premises: []const assertion.PremiseRef = &.{},
    rule_id: ?[]const u8 = null,

    /// Converts stored knowledge into evidence without upgrading its trust.
    pub fn fromAssertion(item: assertion.Assertion) Evidence {
        const trust: Trust = switch (item.status) {
            .asserted => .source_asserted,
            .imported => .source_asserted,
            .derived => .derived,
            .inferred => .inferred,
            .certified => .externally_claimed,
        };
        const outcome: Outcome = switch (item.status) {
            .inferred => .ontology_inference,
            .derived => .logical_consequence,
            else => .candidate,
        };
        return .{
            .engine = switch (item.provenance.source) {
                .rdfs, .owl => .ontology,
                .smt => .smt_solver,
                .lean => .lean,
                .rocq => .rocq,
                .llm => .llm,
                else => .knowledge_store,
            },
            .outcome = outcome,
            .trust = trust,
            .rule_id = item.provenance.rule_id,
            .premises = item.provenance.premise_refs,
        };
    }

    /// This is deliberately not inferred from Assertion.Status.certified.
    pub fn isKernelChecked(self: Evidence) bool {
        return self.trust == .kernel_checked and self.outcome == .locally_verified;
    }
};

pub const Result = struct {
    evidence: Evidence,
    subject: []const u8,
    predicate: []const u8,
    object: []const u8,
};

/// Stable read-only view over a KnowledgeStore. It never mutates or reclassifies facts.
pub const KnowledgeView = struct {
    store: *const knowledge_store.Store,

    pub fn init(store: *const knowledge_store.Store) KnowledgeView {
        return .{ .store = store };
    }

    pub fn count(self: KnowledgeView) usize {
        return self.store.count();
    }

    pub fn evidenceAt(self: KnowledgeView, index: usize) ?Evidence {
        const item = self.store.get(index) orelse return null;
        return Evidence.fromAssertion(item);
    }
};

test "imported and inferred assertions preserve distinct trust levels" {
    const imported = assertion.Assertion{
        .triple = undefined,
        .status = .imported,
        .provenance = .{ .source = .rdf, .source_id = "dataset" },
    };
    const inferred = assertion.Assertion{
        .triple = undefined,
        .status = .inferred,
        .provenance = .{ .source = .rdfs, .rule_id = "rdfs.subClassOf.transitive" },
    };
    const claimed = assertion.Assertion{
        .triple = undefined,
        .status = .certified,
        .provenance = .{ .source = .lean, .rule_id = "external-certificate" },
    };
    try std.testing.expectEqual(Trust.source_asserted, Evidence.fromAssertion(imported).trust);
    try std.testing.expectEqual(Trust.inferred, Evidence.fromAssertion(inferred).trust);
    try std.testing.expectEqual(Trust.externally_claimed, Evidence.fromAssertion(claimed).trust);
    try std.testing.expect(!Evidence.fromAssertion(claimed).isKernelChecked());
    try std.testing.expectEqual(Engine.lean, Evidence.fromAssertion(claimed).engine);

    const smt_claim = assertion.Assertion{
        .triple = undefined,
        .status = .certified,
        .provenance = .{ .source = .smt, .rule_id = "z3-result" },
    };
    try std.testing.expectEqual(Engine.smt_solver, Evidence.fromAssertion(smt_claim).engine);
}

test "knowledge view exposes provenance without mutating store" {
    var store = knowledge_store.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(.{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:heaven:module" } },
            .predicate = .{ .resource = .{ .uri = "urn:heaven:dependsOn" } },
            .object = .{ .resource = .{ .uri = "urn:heaven:core" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user, .source_id = "workspace" },
    });
    const view = KnowledgeView.init(&store);
    try std.testing.expectEqual(@as(usize, 1), view.count());
    try std.testing.expectEqual(Trust.source_asserted, view.evidenceAt(0).?.trust);
    try std.testing.expect(view.evidenceAt(1) == null);
    try std.testing.expectEqual(@as(usize, 1), store.count());
}
