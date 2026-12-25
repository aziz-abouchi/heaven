//! Static capability descriptors for routing requests to existing engines.
//!
//! This module does not execute engines. It describes the operations that
//! callers may request and makes unsupported work explicit. Concrete adapters
//! must still validate arguments and preserve the engine's own semantics.

const std = @import("std");
const artifact = @import("artifact");

pub const Engine = enum(u8) {
    agent,
    cas,
    egraph,
    knowledge_store,
    turtle_parser,
    rdfs,
    proof_kernel,
};

pub const Operation = enum(u8) {
    propose_intent,
    simplify,
    derive,
    integrate,
    solve,
    expand,
    saturate_equivalences,
    import_turtle,
    query_assertions,
    infer_rdfs,
    check_proof,
};

pub const Determinism = enum(u8) {
    deterministic,
    environment_dependent,
    model_dependent,
};

pub const Capability = struct {
    id: []const u8,
    engine: Engine,
    operation: Operation,
    input: artifact.Kind,
    output: artifact.Kind,
    deterministic: Determinism,
    requires_external_service: bool = false,
    scope: []const u8,
};

const entries = [_]Capability{
    .{ .id = "agent.propose-intent.v1", .engine = .agent, .operation = .propose_intent, .input = .intention, .output = .intention, .deterministic = .model_dependent, .requires_external_service = false, .scope = "May consult an optional external LLM; must never execute directly." },
    .{ .id = "cas.simplify.v1", .engine = .cas, .operation = .simplify, .input = .expression, .output = .expression, .deterministic = .deterministic, .scope = "Existing symbolic simplification pipeline; supported expression subset only." },
    .{ .id = "cas.derive.v1", .engine = .cas, .operation = .derive, .input = .expression, .output = .expression, .deterministic = .deterministic, .scope = "Existing symbolic derivative rules; supported operators and forms only." },
    .{ .id = "cas.integrate.v1", .engine = .cas, .operation = .integrate, .input = .expression, .output = .expression, .deterministic = .deterministic, .scope = "Existing integration implementation; restricted supported forms." },
    .{ .id = "cas.solve.v1", .engine = .cas, .operation = .solve, .input = .expression, .output = .calculation, .deterministic = .deterministic, .scope = "Existing solver subset; do not assume general symbolic solving." },
    .{ .id = "cas.expand.v1", .engine = .cas, .operation = .expand, .input = .expression, .output = .expression, .deterministic = .deterministic, .scope = "Existing expansion implementation; restricted expression forms." },
    .{ .id = "eqsat.saturate.v1", .engine = .egraph, .operation = .saturate_equivalences, .input = .expression, .output = .transformation, .deterministic = .deterministic, .scope = "E-graph saturation; equivalence is not automatically a kernel-checked proof." },
    .{ .id = "knowledge.query.v1", .engine = .knowledge_store, .operation = .query_assertions, .input = .assertion, .output = .assertion, .deterministic = .deterministic, .scope = "Existing assertion store; preserves multiple provenance records." },
    .{ .id = "rdf.import-turtle.v1", .engine = .turtle_parser, .operation = .import_turtle, .input = .observation, .output = .assertion, .deterministic = .deterministic, .scope = "Turtle MVP parser plus atomic import adapter into the owning KnowledgeStore; blank nodes are rejected until document-scoped identity lands." },
    .{ .id = "rdfs.infer.v1", .engine = .rdfs, .operation = .infer_rdfs, .input = .assertion, .output = .assertion, .deterministic = .deterministic, .scope = "Partial RDFS inference; not general first-order theorem proving." },
    .{ .id = "proof.check.v1", .engine = .proof_kernel, .operation = .check_proof, .input = .proof, .output = .proposition, .deterministic = .deterministic, .scope = "Only the proof fragment accepted by the current kernel." },
};

pub fn all() []const Capability {
    return &entries;
}

pub fn find(operation: Operation, input: artifact.Kind) ?Capability {
    for (entries) |entry| {
        if (entry.operation == operation and entry.input == input) return entry;
    }
    return null;
}

pub fn findById(id: []const u8) ?Capability {
    for (entries) |entry| {
        if (std.mem.eql(u8, entry.id, id)) return entry;
    }
    return null;
}

test "capability ids are unique and non-empty" {
    for (entries, 0..) |entry, i| {
        try std.testing.expect(entry.id.len > 0);
        for (entries[0..i]) |previous| {
            try std.testing.expect(!std.mem.eql(u8, entry.id, previous.id));
        }
    }
}

test "capability lookup routes a simplify intent to the existing CAS" {
    const found = find(.simplify, .expression) orelse return error.MissingCapability;
    try std.testing.expectEqual(Engine.cas, found.engine);
    try std.testing.expectEqual(artifact.Kind.expression, found.output);
    try std.testing.expect(findById("cas.simplify.v1") != null);
}

test "capability lookup does not invent unsupported operations" {
    try std.testing.expect(find(.check_proof, .expression) == null);
    try std.testing.expect(find(.solve, .assertion) == null);
}
