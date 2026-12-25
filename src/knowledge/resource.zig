const std = @import("std");

pub const KnowledgeId = u32;
pub const NULL_ID: KnowledgeId = std.math.maxInt(KnowledgeId);

/// RDF blank-node identity is scoped to the source document revision.
/// Labels are only unique inside that scope; they are not global IDs.
pub const BlankNodeId = struct {
    source_id: []const u8,
    revision: ?[]const u8 = null,
    label: []const u8,

    pub fn eql(a: BlankNodeId, b: BlankNodeId) bool {
        if (!std.mem.eql(u8, a.source_id, b.source_id)) return false;
        if (!optionalSliceEql(a.revision, b.revision)) return false;
        return std.mem.eql(u8, a.label, b.label);
    }
};

fn optionalSliceEql(a: ?[]const u8, b: ?[]const u8) bool {
    if (a == null or b == null) return a == null and b == null;
    return std.mem.eql(u8, a.?, b.?);
}

pub const Resource = union(enum) {
    uri: []const u8,
    blank: BlankNodeId,

    pub fn eql(a: Resource, b: Resource) bool {
        return switch (a) {
            .uri => |au| switch (b) {
                .uri => |bu| std.mem.eql(u8, au, bu),
                else => false,
            },
            .blank => |ab| switch (b) {
                .blank => |bb| ab.eql(bb),
                else => false,
            },
        };
    }
};

pub const Literal = struct {
    lexical: []const u8,
    datatype: ?[]const u8 = null,
    language: ?[]const u8 = null,

    pub fn eql(a: Literal, b: Literal) bool {
        if (!std.mem.eql(u8, a.lexical, b.lexical)) return false;

        const ad = a.datatype orelse "";
        const bd = b.datatype orelse "";
        if (!std.mem.eql(u8, ad, bd)) return false;

        const al = a.language orelse "";
        const bl = b.language orelse "";
        return std.mem.eql(u8, al, bl);
    }
};

pub const Node = union(enum) {
    resource: Resource,
    literal: Literal,

    pub fn eql(a: Node, b: Node) bool {
        return switch (a) {
            .resource => |ar| switch (b) {
                .resource => |br| ar.eql(br),
                else => false,
            },
            .literal => |al| switch (b) {
                .literal => |bl| al.eql(bl),
                else => false,
            },
        };
    }
};

test "resource URI equality" {
    const a = Resource{ .uri = "https://example.org/Alice" };
    const b = Resource{ .uri = "https://example.org/Alice" };
    try std.testing.expect(a.eql(b));
}

test "different URI are not equal" {
    const a = Resource{ .uri = "https://example.org/Alice" };
    const b = Resource{ .uri = "https://example.org/Bob" };
    try std.testing.expect(!a.eql(b));
}

test "blank node equality includes document revision and local label" {
    const a = Resource{ .blank = .{ .source_id = "dataset", .revision = "r1", .label = "node1" } };
    const same = Resource{ .blank = .{ .source_id = "dataset", .revision = "r1", .label = "node1" } };
    const other_label = Resource{ .blank = .{ .source_id = "dataset", .revision = "r1", .label = "node2" } };
    const other_source = Resource{ .blank = .{ .source_id = "other", .revision = "r1", .label = "node1" } };
    const other_revision = Resource{ .blank = .{ .source_id = "dataset", .revision = "r2", .label = "node1" } };
    const no_revision = Resource{ .blank = .{ .source_id = "dataset", .label = "node1" } };

    try std.testing.expect(a.eql(same));
    try std.testing.expect(!a.eql(other_label));
    try std.testing.expect(!a.eql(other_source));
    try std.testing.expect(!a.eql(other_revision));
    try std.testing.expect(!a.eql(no_revision));
}
