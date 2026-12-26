const std = @import("std");
const resource = @import("resource");
const triple = @import("triple");
const assertion = @import("assertion");
const store = @import("knowledge_store");
const rdfs = @import("knowledge_rdfs");
const rdf_bridge = @import("rdf_bridge");
const triple_store = @import("triple_store");
const reasoning = @import("knowledge_reasoning");
const orchestrator = @import("knowledge_orchestrator");

test "Knowledge modules are wired" {
    _ = resource;
    _ = triple;
    _ = assertion;
    _ = store;
    _ = rdfs;
    _ = rdf_bridge;
    _ = triple_store;
    _ = reasoning;
    _ = orchestrator;

    try std.testing.expect(true);
}
