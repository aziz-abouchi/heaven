const std = @import("std");
const egraph_mod = @import("egraph");

const EGraph = egraph_mod.EGraph;
const Allocator = std.mem.Allocator;

fn writeJsonString(writer: anytype, value: []const u8) !void {
    try writer.writeByte('"');
    for (value) |byte| {
        switch (byte) {
            '"' => try writer.writeAll("\\\""),
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            else => {
                if (byte < 0x20) {
                    const hex = "0123456789abcdef";
                    try writer.writeAll("\\u00");
                    const high: usize = @intCast(byte >> 4);
                    const low: usize = @intCast(byte & 0x0f);
                    try writer.writeByte(hex[high]);
                    try writer.writeByte(hex[low]);
                } else {
                    try writer.writeByte(byte);
                }
            },
        }
    }
    try writer.writeByte('"');
}

/// Snapshot JSON du graphe réellement saturé.
/// Les nœuds exportés sont exactement ceux référencés par les classes,
/// pas l'ensemble du Store Core.
pub fn exportToJson(eg: *EGraph, allocator: Allocator) ![]u8 {
    var buffer: std.ArrayListUnmanaged(u8) = .{};
    errdefer buffer.deinit(allocator);

    const store = eg.store;
    const seen = try allocator.alloc(bool, store.len());
    defer allocator.free(seen);
    @memset(seen, false);

    for (eg.classes.items) |class| {
        for (class.nodes.items) |node_id| {
            const index: usize = @intCast(node_id);
            if (index >= seen.len) return error.InvalidNodeId;
            seen[index] = true;
        }
    }

    const writer = buffer.writer(allocator);
    try writer.writeAll("{\"schema_version\":1,\"status\":\"ready\",\"classes\":[");

    var first_class = true;
    for (eg.classes.items, 0..) |class, class_id| {
        if (!first_class) try writer.writeAll(",");
        first_class = false;

        try writer.print("{{\"id\":{d},\"nodes\":[", .{class_id});
        var first_node = true;
        for (class.nodes.items) |node_id| {
            if (!first_node) try writer.writeAll(",");
            first_node = false;
            try writer.print("{d}", .{node_id});
        }
        try writer.writeAll("]}");
    }

    try writer.writeAll("],\"nodes\":[");
    var first_node = true;
    for (seen, 0..) |included, node_id| {
        if (!included) continue;
        if (!first_node) try writer.writeAll(",");
        first_node = false;

        const node = store.get(@intCast(node_id));
        try writer.print("{{\"id\":{d},\"tag\":", .{node_id});
        try writeJsonString(writer, @tagName(node.tag));

        if (node.tag == .sym) {
            try writer.writeAll(",\"name\":");
            try writeJsonString(writer, store.interner.resolve(node.payload));
        }
        try writer.writeByte('}');
    }

    try writer.writeAll("],\"merges\":[");
    var first_merge = true;
    for (eg.proofs.items) |proof| {
        if (!first_merge) try writer.writeAll(",");
        first_merge = false;
        try writer.print("{{\"lhs\":{d},\"rhs\":{d},\"rule\":{d}}}", .{
            proof.lhs, proof.rhs, proof.rule_id,
        });
    }

    try writer.writeAll("]}");
    return buffer.toOwnedSlice(allocator);
}
