const std = @import("std");
const assertion = @import("assertion");

pub const Store = struct {
    allocator: std.mem.Allocator,
    assertions: std.ArrayListUnmanaged(assertion.Assertion) = .{},

    pub fn init(allocator: std.mem.Allocator) Store {
        return .{
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Store) void {
        for (self.assertions.items) |*item| deinitOwned(item, self.allocator);
        self.assertions.deinit(self.allocator);
    }

    /// Store-owned insertion. Inputs are deep-copied; callers retain ownership.
    pub fn add(self: *Store, value: assertion.Assertion) !usize {
        return self.addOwned(value);
    }

    fn cloneNode(allocator: std.mem.Allocator, node: assertion.triple.Node) !assertion.triple.Node {
        return switch (node) {
            .resource => |resource| .{ .resource = switch (resource) {
                .uri => |uri| .{ .uri = try allocator.dupe(u8, uri) },
                .blank => |id| blk: {
                    const source_id = try allocator.dupe(u8, id.source_id);
                    errdefer allocator.free(source_id);
                    const revision = if (id.revision) |value|
                        try allocator.dupe(u8, value)
                    else
                        null;
                    errdefer if (revision) |value| allocator.free(value);
                    const label = try allocator.dupe(u8, id.label);
                    break :blk .{ .blank = .{
                        .source_id = source_id,
                        .revision = revision,
                        .label = label,
                    } };
                },
            } },
            .literal => |literal| blk: {
                const lexical = try allocator.dupe(u8, literal.lexical);
                errdefer allocator.free(lexical);
                const datatype = if (literal.datatype) |value| try allocator.dupe(u8, value) else null;
                errdefer if (datatype) |value| allocator.free(value);
                const language = if (literal.language) |value| try allocator.dupe(u8, value) else null;
                break :blk .{ .literal = .{
                    .lexical = lexical,
                    .datatype = datatype,
                    .language = language,
                } };
            },
        };
    }

    fn deinitNode(allocator: std.mem.Allocator, node: assertion.triple.Node) void {
        switch (node) {
            .resource => |resource| switch (resource) {
                .uri => |uri| allocator.free(uri),
                .blank => |id| {
                    allocator.free(id.source_id);
                    if (id.revision) |value| allocator.free(value);
                    allocator.free(id.label);
                },
            },
            .literal => |literal| {
                allocator.free(literal.lexical);
                if (literal.datatype) |value| allocator.free(value);
                if (literal.language) |value| allocator.free(value);
            },
        }
    }

    fn deinitOwned(value: *assertion.Assertion, allocator: std.mem.Allocator) void {
        deinitNode(allocator, value.triple.subject);
        deinitNode(allocator, value.triple.predicate);
        deinitNode(allocator, value.triple.object);
        if (value.provenance.source_id) |source| allocator.free(source);
        if (value.provenance.revision) |revision| allocator.free(revision);
        if (value.provenance.rule_id) |rule| allocator.free(rule);
        if (value.provenance.premise_ids.len > 0) allocator.free(value.provenance.premise_ids);
        if (value.provenance.premise_refs.len > 0) allocator.free(value.provenance.premise_refs);
    }

    /// Deep-copy an assertion and its provenance into this Store.
    /// The caller may release every source buffer immediately after success.
    pub fn addOwned(self: *Store, value: assertion.Assertion) !usize {
        var owned = value;
        owned.triple.subject = try cloneNode(self.allocator, value.triple.subject);
        errdefer deinitNode(self.allocator, owned.triple.subject);
        owned.triple.predicate = try cloneNode(self.allocator, value.triple.predicate);
        errdefer deinitNode(self.allocator, owned.triple.predicate);
        owned.triple.object = try cloneNode(self.allocator, value.triple.object);
        errdefer deinitNode(self.allocator, owned.triple.object);
        owned.provenance.source_id = if (value.provenance.source_id) |source|
            try self.allocator.dupe(u8, source)
        else
            null;
        errdefer if (owned.provenance.source_id) |source| self.allocator.free(source);
        owned.provenance.revision = if (value.provenance.revision) |revision|
            try self.allocator.dupe(u8, revision)
        else
            null;
        errdefer if (owned.provenance.revision) |revision| self.allocator.free(revision);
        owned.provenance.rule_id = if (value.provenance.rule_id) |rule|
            try self.allocator.dupe(u8, rule)
        else
            null;
        errdefer if (owned.provenance.rule_id) |rule| self.allocator.free(rule);
        owned.provenance.premise_ids = if (value.provenance.premise_ids.len > 0)
            try self.allocator.dupe(usize, value.provenance.premise_ids)
        else
            &.{};
        errdefer if (owned.provenance.premise_ids.len > 0) self.allocator.free(owned.provenance.premise_ids);
        owned.provenance.premise_refs = if (value.provenance.premise_refs.len > 0)
            try self.allocator.dupe(assertion.PremiseRef, value.provenance.premise_refs)
        else
            &.{};
        errdefer if (owned.provenance.premise_refs.len > 0) self.allocator.free(owned.provenance.premise_refs);
        try self.assertions.append(self.allocator, owned);
        return self.assertions.items.len - 1;
    }

    /// Deep-copy a batch atomically. If any field allocation fails, every
    /// assertion appended by this call is released and the Store is unchanged.
    pub fn addOwnedBatch(self: *Store, values: []const assertion.Assertion) ![]usize {
        const start = self.assertions.items.len;
        try self.assertions.ensureTotalCapacity(self.allocator, start + values.len);
        errdefer {
            for (self.assertions.items[start..]) |*item| deinitOwned(item, self.allocator);
            self.assertions.items.len = start;
        }

        const indices = try self.allocator.alloc(usize, values.len);
        errdefer self.allocator.free(indices);
        for (values, 0..) |value, offset| {
            indices[offset] = try self.addOwned(value);
        }
        return indices;
    }

    /// Deterministic identity of the complete ordered assertion snapshot.
    /// This digest is non-cryptographic; it is for stable local references only.
    pub fn snapshotId(self: *const Store) assertion.SnapshotId {
        var low = std.hash.Wyhash.init(0x4b4e_4f57_4c45_4401);
        var high = std.hash.Wyhash.init(0x4b4e_4f57_4c45_4402);
        hashU64(&low, &high, 1); // Snapshot digest schema version.
        hashU64(&low, &high, self.assertions.items.len);
        for (self.assertions.items) |item| hashAssertion(&low, &high, item);
        return .{ .low = low.final(), .high = high.final() };
    }

    /// Resolve a premise only when this Store is exactly the referenced snapshot.
    pub fn resolvePremise(
        self: *const Store,
        reference: assertion.PremiseRef,
    ) ?assertion.Assertion {
        if (!self.snapshotId().eql(reference.snapshot_id)) return null;
        return self.get(reference.assertion_index);
    }

    pub fn count(self: *const Store) usize {
        return self.assertions.items.len;
    }

    pub fn get(
        self: *const Store,
        index: usize,
    ) ?assertion.Assertion {
        if (index >= self.assertions.items.len) return null;
        return self.assertions.items[index];
    }

    /// Retourne la première assertion portant exactement le triple demandé.
    /// Le Store ne déduplique pas et ne fusionne pas les assertions.
    pub fn find(
        self: *const Store,
        wanted: assertion.triple.Triple,
    ) ?assertion.Assertion {
        for (self.assertions.items) |item| {
            if (item.triple.eql(wanted)) {
                return item;
            }
        }

        return null;
    }
};

test "same triple can have multiple provenance records" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const t = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "A" } },
            .predicate = .{ .resource = .{ .uri = "type" } },
            .object = .{ .resource = .{ .uri = "Person" } },
        },
        .status = .imported,
        .confidence = .high,
        .provenance = .{
            .source = .wikidata,
            .source_id = "Q42",
        },
    };

    var t2 = t;
    t2.provenance = .{
        .source = .user,
        .source_id = "local",
    };

    _ = try store.add(t);
    _ = try store.add(t2);

    try std.testing.expectEqual(@as(usize, 2), store.count());

    const found = store.find(t.triple) orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(assertion.SourceKind.wikidata, found.provenance.source);
}

test "find returns null for an absent triple" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const wanted = assertion.triple.Triple{
        .subject = .{ .resource = .{ .uri = "Missing" } },
        .predicate = .{ .resource = .{ .uri = "type" } },
        .object = .{ .resource = .{ .uri = "Person" } },
    };

    try std.testing.expect(store.find(wanted) == null);
}

test "get returns assertion by insertion index" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const value = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "A" } },
            .predicate = .{ .resource = .{ .uri = "name" } },
            .object = .{ .literal = .{ .lexical = "Alice" } },
        },
        .status = .asserted,
        .provenance = .{
            .source = .user,
        },
    };

    const index = try store.add(value);

    try std.testing.expectEqual(@as(usize, 0), index);

    const found = store.get(index) orelse return error.TestExpectedEqual;
    try std.testing.expect(found.triple.eql(value.triple));
    try std.testing.expectEqual(assertion.Status.asserted, found.status);
}

test "addOwned copies triple and provenance buffers" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const source_uri = try allocator.dupe(u8, "https://example.test/alice");
    const source_predicate = try allocator.dupe(u8, "https://example.test/name");
    const source_lexical = try allocator.dupe(u8, "Alice");
    const source_id = try allocator.dupe(u8, "dataset-7");
    const revision = try allocator.dupe(u8, "rev-3");
    const input = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = source_uri } },
            .predicate = .{ .resource = .{ .uri = source_predicate } },
            .object = .{ .literal = .{ .lexical = source_lexical, .datatype = "http://www.w3.org/2001/XMLSchema#string" } },
        },
        .status = .imported,
        .provenance = .{ .source = .rdf, .source_id = source_id, .revision = revision },
    };
    _ = try store.addOwned(input);
    allocator.free(source_uri);
    allocator.free(source_predicate);
    allocator.free(source_lexical);
    allocator.free(source_id);
    allocator.free(revision);

    const stored = store.get(0) orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(assertion.Status.imported, stored.status);
    try std.testing.expectEqualStrings("Alice", stored.triple.object.literal.lexical);
    try std.testing.expectEqualStrings("dataset-7", stored.provenance.source_id.?);
    try std.testing.expectEqualStrings("rev-3", stored.provenance.revision.?);
}

test "addOwnedBatch appends all assertions and returns stable insertion indices" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const values = [_]assertion.Assertion{
        .{
            .triple = .{
                .subject = .{ .resource = .{ .uri = "urn:alice" } },
                .predicate = .{ .resource = .{ .uri = "urn:name" } },
                .object = .{ .literal = .{ .lexical = "Alice" } },
            },
            .status = .imported,
            .provenance = .{ .source = .rdf, .source_id = "doc-1" },
        },
        .{
            .triple = .{
                .subject = .{ .resource = .{ .uri = "urn:bob" } },
                .predicate = .{ .resource = .{ .uri = "urn:name" } },
                .object = .{ .literal = .{ .lexical = "Bob" } },
            },
            .status = .imported,
            .provenance = .{ .source = .rdf, .source_id = "doc-1" },
        },
    };
    const indices = try store.addOwnedBatch(&values);
    defer allocator.free(indices);

    try std.testing.expectEqual(@as(usize, 2), store.count());
    try std.testing.expectEqual(@as(usize, 0), indices[0]);
    try std.testing.expectEqual(@as(usize, 1), indices[1]);
}


test "addOwned copies inference rule and premise references" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const rule = try allocator.dupe(u8, "rdfs.subClassOf.transitive.v1");
    const premises = try allocator.dupe(usize, &.{ 3, 7, 11 });
    const input = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:A" } },
            .predicate = .{ .resource = .{ .uri = "urn:subClassOf" } },
            .object = .{ .resource = .{ .uri = "urn:D" } },
        },
        .status = .inferred,
        .provenance = .{
            .source = .rdfs,
            .rule_id = rule,
            .premise_ids = premises,
        },
    };

    _ = try store.addOwned(input);
    allocator.free(rule);
    allocator.free(premises);

    const stored = store.get(0) orelse return error.TestExpectedEqual;
    try std.testing.expectEqualStrings("rdfs.subClassOf.transitive.v1", stored.provenance.rule_id.?);
    try std.testing.expectEqualSlices(usize, &.{ 3, 7, 11 }, stored.provenance.premise_ids);
}


fn hashByte(low: *std.hash.Wyhash, high: *std.hash.Wyhash, value: anytype) void {
    const bytes = [_]u8{@intCast(value)};
    low.update(&bytes);
    high.update(&bytes);
}

fn hashU64(low: *std.hash.Wyhash, high: *std.hash.Wyhash, value: anytype) void {
    const encoded: u64 = @intCast(value);
    var bytes: [8]u8 = undefined;
    for (0..8) |index| bytes[index] = @truncate(encoded >> @as(u6, @intCast(index * 8)));
    low.update(&bytes);
    high.update(&bytes);
}

fn hashField(low: *std.hash.Wyhash, high: *std.hash.Wyhash, value: []const u8) void {
    hashU64(low, high, value.len);
    low.update(value);
    high.update(value);
}

fn hashOptionalField(low: *std.hash.Wyhash, high: *std.hash.Wyhash, value: ?[]const u8) void {
    if (value) |field| {
        hashByte(low, high, 1);
        hashField(low, high, field);
    } else {
        hashByte(low, high, 0);
    }
}

fn hashNode(low: *std.hash.Wyhash, high: *std.hash.Wyhash, node: assertion.triple.Node) void {
    switch (node) {
        .resource => |resource| {
            hashByte(low, high, 0);
            switch (resource) {
                .uri => |uri| {
                    hashByte(low, high, 0);
                    hashField(low, high, uri);
                },
                .blank => |blank| {
                    hashByte(low, high, 1);
                    hashField(low, high, blank.source_id);
                    hashOptionalField(low, high, blank.revision);
                    hashField(low, high, blank.label);
                },
            }
        },
        .literal => |literal| {
            hashByte(low, high, 1);
            hashField(low, high, literal.lexical);
            hashOptionalField(low, high, literal.datatype);
            hashOptionalField(low, high, literal.language);
        },
    }
}

fn hashAssertion(low: *std.hash.Wyhash, high: *std.hash.Wyhash, item: assertion.Assertion) void {
    hashNode(low, high, item.triple.subject);
    hashNode(low, high, item.triple.predicate);
    hashNode(low, high, item.triple.object);
    hashByte(low, high, @intFromEnum(item.status));
    if (item.confidence) |confidence| {
        hashByte(low, high, 1);
        hashByte(low, high, @intFromEnum(confidence));
    } else {
        hashByte(low, high, 0);
    }
    hashByte(low, high, @intFromEnum(item.provenance.source));
    hashOptionalField(low, high, item.provenance.source_id);
    hashU64(low, high, @as(u64, @bitCast(item.provenance.timestamp)));
    hashOptionalField(low, high, item.provenance.revision);
    hashOptionalField(low, high, item.provenance.rule_id);
    hashU64(low, high, item.provenance.premise_ids.len);
    for (item.provenance.premise_ids) |index| hashU64(low, high, index);
    hashU64(low, high, item.provenance.premise_refs.len);
    for (item.provenance.premise_refs) |reference| {
        hashU64(low, high, reference.snapshot_id.low);
        hashU64(low, high, reference.snapshot_id.high);
        hashU64(low, high, reference.assertion_index);
    }
}

test "snapshot identity is stable for an identical ordered assertion snapshot" {
    const allocator = std.testing.allocator;
    var first = Store.init(allocator);
    defer first.deinit();
    var second = Store.init(allocator);
    defer second.deinit();

    const value = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:alice" } },
            .predicate = .{ .resource = .{ .uri = "urn:type" } },
            .object = .{ .resource = .{ .uri = "urn:Person" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user, .source_id = "test" },
    };
    _ = try first.add(value);
    _ = try second.add(value);
    try std.testing.expect(first.snapshotId().eql(second.snapshotId()));
}

test "snapshot identity changes when assertion provenance changes" {
    const allocator = std.testing.allocator;
    var first = Store.init(allocator);
    defer first.deinit();
    var second = Store.init(allocator);
    defer second.deinit();

    const base = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:alice" } },
            .predicate = .{ .resource = .{ .uri = "urn:type" } },
            .object = .{ .resource = .{ .uri = "urn:Person" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user, .source_id = "test-a" },
    };
    var changed = base;
    changed.provenance.source_id = "test-b";
    _ = try first.add(base);
    _ = try second.add(changed);
    try std.testing.expect(!first.snapshotId().eql(second.snapshotId()));
}

test "premise references resolve only against their exact snapshot" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const value = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:A" } },
            .predicate = .{ .resource = .{ .uri = "urn:type" } },
            .object = .{ .resource = .{ .uri = "urn:B" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    };
    _ = try store.add(value);
    const reference = assertion.PremiseRef{
        .snapshot_id = store.snapshotId(),
        .assertion_index = 0,
    };
    try std.testing.expect(store.resolvePremise(reference) != null);
    _ = try store.add(value);
    try std.testing.expect(store.resolvePremise(reference) == null);
}


test "addOwned deep-copies content-addressed premise references" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const references = try allocator.alloc(assertion.PremiseRef, 1);
    references[0] = .{
        .snapshot_id = .{ .low = 0x1234, .high = 0x5678 },
        .assertion_index = 9,
    };
    const input = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:A" } },
            .predicate = .{ .resource = .{ .uri = "urn:subClassOf" } },
            .object = .{ .resource = .{ .uri = "urn:C" } },
        },
        .status = .inferred,
        .provenance = .{
            .source = .rdfs,
            .premise_refs = references,
        },
    };

    _ = try store.addOwned(input);
    allocator.free(references);

    const stored = store.get(0) orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(@as(usize, 1), stored.provenance.premise_refs.len);
    try std.testing.expect(stored.provenance.premise_refs[0].snapshot_id.eql(.{
        .low = 0x1234,
        .high = 0x5678,
    }));
    try std.testing.expectEqual(@as(usize, 9), stored.provenance.premise_refs[0].assertion_index);
}


test "snapshot identity preserves assertion order" {
    const allocator = std.testing.allocator;
    var first = Store.init(allocator);
    defer first.deinit();
    var second = Store.init(allocator);
    defer second.deinit();

    const a = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:A" } },
            .predicate = .{ .resource = .{ .uri = "urn:type" } },
            .object = .{ .resource = .{ .uri = "urn:One" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    };
    const b = assertion.Assertion{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:B" } },
            .predicate = .{ .resource = .{ .uri = "urn:type" } },
            .object = .{ .resource = .{ .uri = "urn:Two" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    };
    _ = try first.add(a);
    _ = try first.add(b);
    _ = try second.add(b);
    _ = try second.add(a);
    try std.testing.expect(!first.snapshotId().eql(second.snapshotId()));
}
