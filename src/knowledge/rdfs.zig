const std = @import("std");
const assertion = @import("assertion");
const store_mod = @import("knowledge_store");
const resource = @import("resource");

pub const RDFS_SUBCLASS_OF =
    "http://www.w3.org/2000/01/rdf-schema#subClassOf";
pub const TRANSITIVE_RULE_ID = "rdfs.subClassOf.transitive.v1";
const NO_INDEX = std.math.maxInt(usize);

pub const Reasoner = struct {
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) Reasoner {
        return .{ .allocator = allocator };
    }

    /// Calcule une fermeture transitive non réflexive de rdfs:subClassOf.
    ///
    /// Chaque résultat conserve un chemin justificatif déterministe : l'index
    /// de l'assertion de départ puis les indices des arêtes du chemin.
    /// Les indices référencent le snapshot source et ne sont pas des preuves.
    /// Le Store source n'est jamais modifié.
    pub fn close(
        self: *const Reasoner,
        store: *const store_mod.Store,
    ) !std.ArrayListUnmanaged(assertion.Assertion) {
        var result: std.ArrayListUnmanaged(assertion.Assertion) = .{};
        errdefer deinitResults(self.allocator, &result);
        const source_snapshot_id = store.snapshotId();

        var edges: std.ArrayListUnmanaged(Edge) = .{};
        defer edges.deinit(self.allocator);

        for (store.assertions.items, 0..) |item, index| {
            if (!isSubclassAssertion(item)) continue;
            try edges.append(self.allocator, .{
                .from = item.triple.subject,
                .to = item.triple.object,
                .assertion_index = index,
            });
        }

        // Chaque première arête fixe le sujet de l'inférence. Un parcours
        // BFS choisit le premier chemin en ordre d'insertion des assertions.
        for (edges.items) |start| {
            var nodes: std.ArrayListUnmanaged(resource.Node) = .{};
            defer nodes.deinit(self.allocator);
            var parent_nodes: std.ArrayListUnmanaged(usize) = .{};
            defer parent_nodes.deinit(self.allocator);
            var parent_edges: std.ArrayListUnmanaged(usize) = .{};
            defer parent_edges.deinit(self.allocator);

            try nodes.append(self.allocator, start.to);
            try parent_nodes.append(self.allocator, NO_INDEX);
            try parent_edges.append(self.allocator, NO_INDEX);

            var cursor: usize = 0;
            while (cursor < nodes.items.len) : (cursor += 1) {
                const current = nodes.items[cursor];

                if (!current.eql(start.from) and
                    !hasDirectEdge(edges.items, start.from, current))
                {
                    var reverse_path: std.ArrayListUnmanaged(usize) = .{};
                    defer reverse_path.deinit(self.allocator);
                    var path_cursor = cursor;
                    while (parent_nodes.items[path_cursor] != NO_INDEX) {
                        try reverse_path.append(self.allocator, parent_edges.items[path_cursor]);
                        path_cursor = parent_nodes.items[path_cursor];
                    }

                    const premises = try self.allocator.alloc(usize, reverse_path.items.len + 1);
                    errdefer self.allocator.free(premises);
                    premises[0] = start.assertion_index;
                    for (reverse_path.items, 0..) |_, index| {
                        premises[index + 1] = reverse_path.items[reverse_path.items.len - 1 - index];
                    }

                    const premise_refs = try self.allocator.alloc(assertion.PremiseRef, premises.len);
                    for (premises, 0..) |premise_index, index| {
                        premise_refs[index] = .{
                            .snapshot_id = source_snapshot_id,
                            .assertion_index = premise_index,
                        };
                    }

                    result.append(self.allocator, .{
                        .triple = .{
                            .subject = start.from,
                            .predicate = .{ .resource = .{ .uri = RDFS_SUBCLASS_OF } },
                            .object = current,
                        },
                        .status = .inferred,
                        .provenance = .{
                            .source = .rdfs,
                            .rule_id = TRANSITIVE_RULE_ID,
                            .premise_ids = premises,
                            .premise_refs = premise_refs,
                        },
                    }) catch |err| {
                        self.allocator.free(premise_refs);
                        self.allocator.free(premises);
                        return err;
                    };
                }

                for (edges.items) |edge| {
                    if (!edge.from.eql(current) or containsNode(nodes.items, edge.to)) continue;
                    try nodes.append(self.allocator, edge.to);
                    try parent_nodes.append(self.allocator, cursor);
                    try parent_edges.append(self.allocator, edge.assertion_index);
                }
            }
        }

        return result;
    }

    /// Libère les justifications allouées par close, puis le tableau résultat.
    pub fn deinitResults(
        allocator: std.mem.Allocator,
        results: *std.ArrayListUnmanaged(assertion.Assertion),
    ) void {
        for (results.items) |item| {
            if (item.provenance.premise_ids.len > 0) {
                allocator.free(item.provenance.premise_ids);
            }
            if (item.provenance.premise_refs.len > 0) {
                allocator.free(item.provenance.premise_refs);
            }
        }
        results.deinit(allocator);
    }
};

const Edge = struct {
    from: resource.Node,
    to: resource.Node,
    assertion_index: usize,
};

fn isSubclassAssertion(value: assertion.Assertion) bool {
    return switch (value.triple.predicate) {
        .resource => |r| switch (r) {
            .uri => |uri| std.mem.eql(u8, uri, RDFS_SUBCLASS_OF),
            .blank => false,
        },
        .literal => false,
    };
}

fn containsNode(nodes: []const resource.Node, wanted: resource.Node) bool {
    for (nodes) |node| {
        if (node.eql(wanted)) return true;
    }
    return false;
}

fn hasDirectEdge(edges: []const Edge, from: resource.Node, to: resource.Node) bool {
    for (edges) |edge| {
        if (edge.from.eql(from) and edge.to.eql(to)) return true;
    }
    return false;
}

fn nodeUri(uri: []const u8) resource.Node {
    return .{ .resource = .{ .uri = uri } };
}

fn subclass(subject: []const u8, object: []const u8) assertion.Assertion {
    return .{
        .triple = .{
            .subject = nodeUri(subject),
            .predicate = nodeUri(RDFS_SUBCLASS_OF),
            .object = nodeUri(object),
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    };
}

test "RDFS transitivity records the exact premise chain" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("A", "B"));
    _ = try store.add(subclass("B", "C"));

    const reasoner = Reasoner.init(std.testing.allocator);
    var closure = try reasoner.close(&store);
    defer Reasoner.deinitResults(std.testing.allocator, &closure);

    try std.testing.expectEqual(@as(usize, 1), closure.items.len);
    const inferred = closure.items[0];
    const expected_snapshot = store.snapshotId();
    try std.testing.expectEqual(@as(usize, 2), inferred.provenance.premise_refs.len);
    for (inferred.provenance.premise_refs, 0..) |reference, index| {
        try std.testing.expect(reference.snapshot_id.eql(expected_snapshot));
        try std.testing.expectEqual(index, reference.assertion_index);
        try std.testing.expect(store.resolvePremise(reference) != null);
    }
    try std.testing.expect(inferred.triple.eql(subclass("A", "C").triple));
    try std.testing.expectEqual(assertion.Status.inferred, inferred.status);
    try std.testing.expectEqual(assertion.SourceKind.rdfs, inferred.provenance.source);
    try std.testing.expectEqualStrings(TRANSITIVE_RULE_ID, inferred.provenance.rule_id.?);
    try std.testing.expectEqual(@as(usize, 2), inferred.provenance.premise_ids.len);
    try std.testing.expectEqual(@as(usize, 0), inferred.provenance.premise_ids[0]);
    try std.testing.expectEqual(@as(usize, 1), inferred.provenance.premise_ids[1]);
}

test "RDFS does not infer reflexive subclassOf" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("A", "B"));

    const reasoner = Reasoner.init(std.testing.allocator);
    var closure = try reasoner.close(&store);
    defer Reasoner.deinitResults(std.testing.allocator, &closure);
    try std.testing.expectEqual(@as(usize, 0), closure.items.len);
}

test "RDFS preserves the source Store" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("A", "B"));
    _ = try store.add(subclass("B", "C"));
    const before = store.count();

    const reasoner = Reasoner.init(std.testing.allocator);
    var closure = try reasoner.close(&store);
    defer Reasoner.deinitResults(std.testing.allocator, &closure);
    try std.testing.expectEqual(before, store.count());
}

test "RDFS ignores unrelated predicates" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(.{
        .triple = .{ .subject = nodeUri("A"), .predicate = nodeUri("knows"), .object = nodeUri("B") },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });
    _ = try store.add(subclass("B", "C"));

    const reasoner = Reasoner.init(std.testing.allocator);
    var closure = try reasoner.close(&store);
    defer Reasoner.deinitResults(std.testing.allocator, &closure);
    try std.testing.expectEqual(@as(usize, 0), closure.items.len);
}

test "RDFS computes multi-hop transitivity with complete paths" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("A", "B"));
    _ = try store.add(subclass("B", "C"));
    _ = try store.add(subclass("C", "D"));

    const reasoner = Reasoner.init(std.testing.allocator);
    var closure = try reasoner.close(&store);
    defer Reasoner.deinitResults(std.testing.allocator, &closure);
    try std.testing.expectEqual(@as(usize, 3), closure.items.len);

    var found_a_d = false;
    for (closure.items) |item| {
        if (item.triple.subject.eql(nodeUri("A")) and item.triple.object.eql(nodeUri("D"))) {
            found_a_d = true;
            try std.testing.expectEqual(@as(usize, 3), item.provenance.premise_ids.len);
            try std.testing.expectEqual(@as(usize, 0), item.provenance.premise_ids[0]);
            try std.testing.expectEqual(@as(usize, 1), item.provenance.premise_ids[1]);
            try std.testing.expectEqual(@as(usize, 2), item.provenance.premise_ids[2]);
        }
    }
    try std.testing.expect(found_a_d);
}
