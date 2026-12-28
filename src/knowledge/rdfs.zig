const std = @import("std");
const assertion = @import("assertion");
const store_mod = @import("knowledge_store");
const resource = @import("resource");

pub const RDFS_SUBCLASS_OF =
    "http://www.w3.org/2000/01/rdf-schema#subClassOf";
pub const RDF_TYPE =
    "http://www.w3.org/1999/02/22-rdf-syntax-ns#type";
pub const TRANSITIVE_RULE_ID = "rdfs.subClassOf.transitive.v1";
pub const RDFS_TYPE_PROPAGATION_RULE_ID = "rdfs.type.subClassOf.v1";
const NO_INDEX = std.math.maxInt(usize);

/// One independently traceable derivation of an inferred conclusion.
/// These references identify premises in the exact source snapshot; they are
/// provenance, not a proof object accepted by the formal proof kernel.
pub const Justification = struct {
    derivation_id: assertion.DerivationId,
    rule_id: []const u8,
    premise_ids: []usize,
    premise_refs: []assertion.PremiseRef,
};

/// A conclusion with all derivations found by the selected reasoner policy.
/// The conclusion is stored once; alternative derivations remain separate.
pub const DetailedInference = struct {
    conclusion: assertion.Assertion,
    justifications: std.ArrayListUnmanaged(Justification) = .{},
};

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
        return self.closeBounded(store, std.math.maxInt(usize), std.math.maxInt(usize), std.math.maxInt(usize));
    }

    /// Bounded variant used by orchestration and untrusted query paths.
    /// `max_work` counts edge inspections, visited-node membership comparisons,
    /// and direct-edge scans across all breadth-first traversals.
    pub fn closeBounded(
        self: *const Reasoner,
        store: *const store_mod.Store,
        max_results: usize,
        max_work: usize,
        max_source_assertions: usize,
    ) !std.ArrayListUnmanaged(assertion.Assertion) {
        if (store.assertions.items.len > max_source_assertions) return error.SourceLimitExceeded;
        var work: usize = 0;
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
                    !(try hasDirectEdgeBounded(edges.items, start.from, current, &work, max_work)))
                {
                    var reverse_path: std.ArrayListUnmanaged(usize) = .{};
                    defer reverse_path.deinit(self.allocator);
                    var path_cursor = cursor;
                    while (parent_nodes.items[path_cursor] != NO_INDEX) {
                        try reverse_path.append(self.allocator, parent_edges.items[path_cursor]);
                        path_cursor = parent_nodes.items[path_cursor];
                    }

                    if (result.items.len >= max_results) return error.ResultLimitExceeded;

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
                        return err;
                    };
                }

                for (edges.items) |edge| {
                    if (work == max_work) return error.WorkLimitExceeded;
                    work += 1;
                    if (!edge.from.eql(current) or edge.to.eql(start.from) or
                        (try containsNodeBounded(nodes.items, edge.to, &work, max_work))) continue;
                    try nodes.append(self.allocator, edge.to);
                    try parent_nodes.append(self.allocator, cursor);
                    try parent_edges.append(self.allocator, edge.assertion_index);
                }
            }
        }

        return result;
    }

    /// Applies the RDFS9 rule: if x rdf:type A and A rdfs:subClassOf B,
    /// infer x rdf:type B. The source Store remains immutable and each result
    /// references the exact source snapshot and ordered premise chain.
    /// `max_work` counts edge inspections, visited-node membership comparisons,
    /// and source assertions scanned while suppressing already asserted types.
    pub fn inferTypesBounded(
        self: *const Reasoner,
        store: *const store_mod.Store,
        max_results: usize,
        max_work: usize,
        max_source_assertions: usize,
    ) !std.ArrayListUnmanaged(assertion.Assertion) {
        if (store.assertions.items.len > max_source_assertions) return error.SourceLimitExceeded;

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

        var work: usize = 0;
        for (store.assertions.items, 0..) |type_item, type_index| {
            if (!isTypeAssertion(type_item)) continue;
            const subject = type_item.triple.subject;
            const asserted_class = type_item.triple.object;

            var nodes: std.ArrayListUnmanaged(resource.Node) = .{};
            defer nodes.deinit(self.allocator);
            var parent_nodes: std.ArrayListUnmanaged(usize) = .{};
            defer parent_nodes.deinit(self.allocator);
            var parent_edges: std.ArrayListUnmanaged(usize) = .{};
            defer parent_edges.deinit(self.allocator);

            try nodes.append(self.allocator, asserted_class);
            try parent_nodes.append(self.allocator, NO_INDEX);
            try parent_edges.append(self.allocator, NO_INDEX);

            var cursor: usize = 0;
            while (cursor < nodes.items.len) : (cursor += 1) {
                const current = nodes.items[cursor];
                if (cursor != 0 and !(try hasDirectTypeBounded(store, subject, current, &work, max_work))) {
                    if (result.items.len >= max_results) return error.ResultLimitExceeded;

                    var reverse_path: std.ArrayListUnmanaged(usize) = .{};
                    defer reverse_path.deinit(self.allocator);
                    var path_cursor = cursor;
                    while (parent_nodes.items[path_cursor] != NO_INDEX) {
                        try reverse_path.append(self.allocator, parent_edges.items[path_cursor]);
                        path_cursor = parent_nodes.items[path_cursor];
                    }

                    const premises = try self.allocator.alloc(usize, reverse_path.items.len + 1);
                    premises[0] = type_index;
                    for (reverse_path.items, 0..) |_, path_index| {
                        premises[path_index + 1] = reverse_path.items[reverse_path.items.len - 1 - path_index];
                    }

                    const premise_refs = self.allocator.alloc(assertion.PremiseRef, premises.len) catch |err| {
                        self.allocator.free(premises);
                        return err;
                    };
                    for (premises, 0..) |premise_index, premise_index_in_path| {
                        premise_refs[premise_index_in_path] = .{
                            .snapshot_id = source_snapshot_id,
                            .assertion_index = premise_index,
                        };
                    }

                    result.append(self.allocator, .{
                        .triple = .{
                            .subject = subject,
                            .predicate = .{ .resource = .{ .uri = RDF_TYPE } },
                            .object = current,
                        },
                        .status = .inferred,
                        .provenance = .{
                            .source = .rdfs,
                            .rule_id = RDFS_TYPE_PROPAGATION_RULE_ID,
                            .premise_ids = premises,
                            .premise_refs = premise_refs,
                        },
                    }) catch |err| {
                        self.allocator.free(premises);
                        self.allocator.free(premise_refs);
                        return err;
                    };
                }

                for (edges.items) |edge| {
                    if (work == max_work) return error.WorkLimitExceeded;
                    work += 1;
                    if (!edge.from.eql(current) or
                        (try containsNodeBounded(nodes.items, edge.to, &work, max_work))) continue;
                    try nodes.append(self.allocator, edge.to);
                    try parent_nodes.append(self.allocator, cursor);
                    try parent_edges.append(self.allocator, edge.assertion_index);
                }
            }
        }

        return result;
    }

    /// Regroupe les conclusions identiques sans perdre leurs chemins de dérivation.
    /// La politique actuelle conserve les chemins simples découverts par le BFS
    /// déterministe de close(); elle ne prétend pas énumérer les chemins cycliques
    /// ni toutes les preuves possibles d'un système logique général.
    pub fn closeDetailed(
        self: *const Reasoner,
        store: *const store_mod.Store,
    ) !std.ArrayListUnmanaged(DetailedInference) {
        var raw = try self.close(store);
        defer deinitResults(self.allocator, &raw);

        var detailed: std.ArrayListUnmanaged(DetailedInference) = .{};
        errdefer deinitDetailed(self.allocator, &detailed);

        for (raw.items) |item| {
            var target: ?usize = null;
            for (detailed.items, 0..) |existing, index| {
                if (existing.conclusion.triple.eql(item.triple)) {
                    target = index;
                    break;
                }
            }

            const premise_ids = try self.allocator.dupe(usize, item.provenance.premise_ids);
            errdefer self.allocator.free(premise_ids);
            const premise_refs = try self.allocator.dupe(assertion.PremiseRef, item.provenance.premise_refs);
            errdefer self.allocator.free(premise_refs);
            const rule_id = item.provenance.rule_id orelse TRANSITIVE_RULE_ID;
            const justification = Justification{
                .derivation_id = assertion.DerivationId.fromPremises(rule_id, premise_refs),
                .rule_id = rule_id,
                .premise_ids = premise_ids,
                .premise_refs = premise_refs,
            };

            if (target) |index| {
                try detailed.items[index].justifications.append(self.allocator, justification);
            } else {
                var justifications: std.ArrayListUnmanaged(Justification) = .{};
                errdefer justifications.deinit(self.allocator);
                try justifications.append(self.allocator, justification);
                var conclusion = item;
                conclusion.provenance.rule_id = null;
                conclusion.provenance.premise_ids = &.{};
                conclusion.provenance.premise_refs = &.{};
                try detailed.append(self.allocator, .{
                    .conclusion = conclusion,
                    .justifications = justifications,
                });
            }
        }
        return detailed;
    }

    /// Libère les conclusions groupées et toutes leurs justifications.
    pub fn deinitDetailed(
        allocator: std.mem.Allocator,
        results: *std.ArrayListUnmanaged(DetailedInference),
    ) void {
        for (results.items) |*item| {
            for (item.justifications.items) |justification| {
                if (justification.premise_ids.len > 0) allocator.free(justification.premise_ids);
                if (justification.premise_refs.len > 0) allocator.free(justification.premise_refs);
            }
            item.justifications.deinit(allocator);
        }
        results.deinit(allocator);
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

fn isTypeAssertion(value: assertion.Assertion) bool {
    if (value.triple.subject != .resource or value.triple.object != .resource) return false;
    return switch (value.triple.predicate) {
        .resource => |predicate| switch (predicate) {
            .uri => |uri| std.mem.eql(u8, uri, RDF_TYPE),
            .blank => false,
        },
        .literal => false,
    };
}

fn hasDirectTypeBounded(
    store: *const store_mod.Store,
    subject: resource.Node,
    class: resource.Node,
    work: *usize,
    max_work: usize,
) error{WorkLimitExceeded}!bool {
    for (store.assertions.items) |item| {
        if (work.* == max_work) return error.WorkLimitExceeded;
        work.* += 1;
        if (isTypeAssertion(item) and item.triple.subject.eql(subject) and item.triple.object.eql(class)) return true;
    }
    return false;
}

fn isSubclassAssertion(value: assertion.Assertion) bool {
    // RDF subjects must be resources, and rdfs:subClassOf relates classes
    // (resources) rather than literals. Keep malformed triples out of closure.
    if (value.triple.subject != .resource or value.triple.object != .resource) return false;
    return switch (value.triple.predicate) {
        .resource => |r| switch (r) {
            .uri => |uri| std.mem.eql(u8, uri, RDFS_SUBCLASS_OF),
            .blank => false,
        },
        .literal => false,
    };
}

fn containsNodeBounded(
    nodes: []const resource.Node,
    wanted: resource.Node,
    work: *usize,
    max_work: usize,
) error{WorkLimitExceeded}!bool {
    for (nodes) |node| {
        if (work.* == max_work) return error.WorkLimitExceeded;
        work.* += 1;
        if (node.eql(wanted)) return true;
    }
    return false;
}

fn hasDirectEdgeBounded(
    edges: []const Edge,
    from: resource.Node,
    to: resource.Node,
    work: *usize,
    max_work: usize,
) error{WorkLimitExceeded}!bool {
    for (edges) |edge| {
        if (work.* == max_work) return error.WorkLimitExceeded;
        work.* += 1;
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

test "RDFS9 propagates rdf:type along subclass edges with exact premises" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("Dog", "Mammal"));
    _ = try store.add(subclass("Mammal", "Animal"));
    _ = try store.add(.{
        .triple = .{
            .subject = nodeUri("Fido"),
            .predicate = nodeUri(RDF_TYPE),
            .object = nodeUri("Dog"),
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });

    const reasoner = Reasoner.init(std.testing.allocator);
    var inferred = try reasoner.inferTypesBounded(&store, 10, 100, 10);
    defer Reasoner.deinitResults(std.testing.allocator, &inferred);

    try std.testing.expectEqual(@as(usize, 2), inferred.items.len);
    try std.testing.expect(inferred.items[0].triple.eql(.{
        .subject = nodeUri("Fido"),
        .predicate = nodeUri(RDF_TYPE),
        .object = nodeUri("Mammal"),
    }));
    try std.testing.expect(inferred.items[1].triple.eql(.{
        .subject = nodeUri("Fido"),
        .predicate = nodeUri(RDF_TYPE),
        .object = nodeUri("Animal"),
    }));
    try std.testing.expectEqualStrings(RDFS_TYPE_PROPAGATION_RULE_ID, inferred.items[1].provenance.rule_id.?);
    try std.testing.expectEqualSlices(usize, &.{ 2, 0, 1 }, inferred.items[1].provenance.premise_ids);
    for (inferred.items[1].provenance.premise_refs) |reference| {
        try std.testing.expect(reference.snapshot_id.eql(store.snapshotId()));
        try std.testing.expect(store.resolvePremise(reference) != null);
    }
    try std.testing.expectEqual(@as(usize, 3), store.count());
}

test "RDFS9 respects source, work and result budgets" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("A", "B"));
    _ = try store.add(subclass("B", "C"));
    _ = try store.add(.{
        .triple = .{ .subject = nodeUri("x"), .predicate = nodeUri(RDF_TYPE), .object = nodeUri("A") },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });
    const reasoner = Reasoner.init(std.testing.allocator);
    try std.testing.expectError(error.SourceLimitExceeded, reasoner.inferTypesBounded(&store, 10, 100, 2));
    try std.testing.expectError(error.WorkLimitExceeded, reasoner.inferTypesBounded(&store, 10, 0, 10));
    try std.testing.expectError(error.WorkLimitExceeded, reasoner.inferTypesBounded(&store, 10, 3, 10));
    try std.testing.expectError(error.ResultLimitExceeded, reasoner.inferTypesBounded(&store, 0, 100, 10));
}

test "RDFS9 work budget includes visited-node membership comparisons" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("A", "B"));
    _ = try store.add(subclass("B", "C"));
    _ = try store.add(.{
        .triple = .{ .subject = nodeUri("x"), .predicate = nodeUri(RDF_TYPE), .object = nodeUri("A") },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });

    const reasoner = Reasoner.init(std.testing.allocator);
    // Eight units cover the first edge walk and source scan. The next
    // visited-node membership comparison must exhaust the budget.
    try std.testing.expectError(
        error.WorkLimitExceeded,
        reasoner.inferTypesBounded(&store, 10, 8, 10),
    );
}

test "RDFS bounded closure enforces source, work and result budgets" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    const edges = [_]struct { from: []const u8, to: []const u8 }{
        .{ .from = "urn:Dog", .to = "urn:Mammal" },
        .{ .from = "urn:Mammal", .to = "urn:Animal" },
    };
    for (edges) |edge| {
        _ = try store.add(.{
            .triple = .{
                .subject = .{ .resource = .{ .uri = edge.from } },
                .predicate = .{ .resource = .{ .uri = RDFS_SUBCLASS_OF } },
                .object = .{ .resource = .{ .uri = edge.to } },
            },
            .status = .asserted,
            .provenance = .{ .source = .user },
        });
    }
    const reasoner = Reasoner.init(std.testing.allocator);
    try std.testing.expectError(error.SourceLimitExceeded, reasoner.closeBounded(&store, 10, 100, 1));
    try std.testing.expectError(error.WorkLimitExceeded, reasoner.closeBounded(&store, 10, 0, 10));
    try std.testing.expectError(error.ResultLimitExceeded, reasoner.closeBounded(&store, 0, 100, 10));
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

test "RDFS detailed closure groups a conclusion and retains alternate paths" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("A", "B")); // premise 0
    _ = try store.add(subclass("A", "C")); // premise 1
    _ = try store.add(subclass("B", "D")); // premise 2
    _ = try store.add(subclass("C", "D")); // premise 3

    const reasoner = Reasoner.init(std.testing.allocator);
    var detailed = try reasoner.closeDetailed(&store);
    defer Reasoner.deinitDetailed(std.testing.allocator, &detailed);

    var found: ?DetailedInference = null;
    for (detailed.items) |item| {
        if (item.conclusion.triple.subject.eql(nodeUri("A")) and
            item.conclusion.triple.object.eql(nodeUri("D")))
        {
            found = item;
            break;
        }
    }
    const inference = found orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(assertion.Status.inferred, inference.conclusion.status);
    try std.testing.expectEqual(@as(usize, 2), inference.justifications.items.len);
    try std.testing.expectEqualSlices(usize, &.{ 0, 2 }, inference.justifications.items[0].premise_ids);
    try std.testing.expectEqualSlices(usize, &.{ 1, 3 }, inference.justifications.items[1].premise_ids);
    for (inference.justifications.items) |justification| {
        try std.testing.expectEqualStrings(TRANSITIVE_RULE_ID, justification.rule_id);
        try std.testing.expectEqual(@as(usize, 2), justification.premise_refs.len);
        for (justification.premise_refs) |reference| {
            try std.testing.expect(reference.snapshot_id.eql(store.snapshotId()));
            try std.testing.expect(store.resolvePremise(reference) != null);
        }
    }
    const first_id = inference.justifications.items[0].derivation_id;
    const second_id = inference.justifications.items[1].derivation_id;
    try std.testing.expect(!first_id.eql(second_id));
    try std.testing.expect(first_id.eql(assertion.DerivationId.fromPremises(
        TRANSITIVE_RULE_ID,
        inference.justifications.items[0].premise_refs,
    )));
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


test "RDFS subclass closure ignores malformed literal endpoints" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();

    const predicate = nodeUri(RDFS_SUBCLASS_OF);
    _ = try store.add(.{
        .triple = .{
            .subject = .{ .literal = .{ .lexical = "not-a-class" } },
            .predicate = predicate,
            .object = nodeUri("B"),
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });
    _ = try store.add(.{
        .triple = .{
            .subject = nodeUri("A"),
            .predicate = predicate,
            .object = .{ .literal = .{ .lexical = "not-a-class" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });

    const reasoner = Reasoner.init(std.testing.allocator);
    var closure = try reasoner.close(&store);
    defer Reasoner.deinitResults(std.testing.allocator, &closure);
    try std.testing.expectEqual(@as(usize, 0), closure.items.len);
}


test "RDFS detailed closure excludes cyclic detours from witness paths" {
    var store = store_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    _ = try store.add(subclass("A", "B")); // 0
    _ = try store.add(subclass("B", "A")); // 1 cycle
    _ = try store.add(subclass("A", "C")); // 2
    _ = try store.add(subclass("C", "D")); // 3

    const reasoner = Reasoner.init(std.testing.allocator);
    var detailed = try reasoner.closeDetailed(&store);
    defer Reasoner.deinitDetailed(std.testing.allocator, &detailed);

    for (detailed.items) |item| {
        if (item.conclusion.triple.subject.eql(nodeUri("A")) and
            item.conclusion.triple.object.eql(nodeUri("D")))
        {
            try std.testing.expectEqual(@as(usize, 1), item.justifications.items.len);
            try std.testing.expectEqualSlices(usize, &.{ 2, 3 }, item.justifications.items[0].premise_ids);
            return;
        }
    }
    return error.TestExpectedEqual;
}
