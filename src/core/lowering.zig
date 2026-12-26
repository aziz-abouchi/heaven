const std = @import("std");
const Ast = @import("matrix_lib");
const expr = @import("expr");
const Span = expr.Span;
const Bridge = @import("matrix_bridge").MatrixBridge;

pub const Lowering = struct {
    allocator: std.mem.Allocator,
    bridge: *Bridge,

    pub fn init(allocator: std.mem.Allocator, bridge: *Bridge) Lowering {
        return .{ .allocator = allocator, .bridge = bridge };
    }

    pub fn lowerSource(self: *Lowering, root: Ast.BobId) !Ast.BobId {
        return self.lowerNode(root);
    }

    pub fn lowerNode(self: *Lowering, node_id: Ast.BobId) !Ast.BobId {
        const store = self.bridge.store;
        const node = store.get(node_id);
        const pool = store.pool.items;

        switch (node.tag) {
            .source_file => {
                var out = std.ArrayListUnmanaged(Ast.BobId){};
                defer out.deinit(self.allocator);

                // Recursive lowering can push nested source_file spans
                // into this same Store, so own the child IDs first.
                const children = try store.snapshotArgs(self.allocator, node.span_a.slice(pool));
                defer self.allocator.free(children);
                for (children) |c| {
                    try out.append(self.allocator, try self.lowerNode(c));
                }

                return store.addNode(.{ .tag = .source_file, .payload = 0, .aux = 0, .span_a = try store.pushSpan(out.items), .span_b = Span.EMPTY });
            },

            .block => {
                var body = std.ArrayListUnmanaged(Ast.BobId){};
                defer body.deinit(self.allocator);

                const children = try store.snapshotArgs(self.allocator, node.span_a.slice(pool));
                defer self.allocator.free(children);
                for (children) |c| {
                    try body.append(self.allocator, try self.lowerNode(c));
                }

                return store.push(.{
                    .tag = .block,
                    .span_a = try store.pushSpan(body.items),
                });
            },

            .call => {
                const args = try store.snapshotArgs(self.allocator, node.span_a.slice(pool));
                defer self.allocator.free(args);

                const callee = args[0];
                var lowered_args = std.ArrayListUnmanaged(Ast.BobId){};
                defer lowered_args.deinit(self.allocator);

                for (args[1..]) |a| {
                    try lowered_args.append(self.allocator, try self.lowerNode(a));
                }

                return store.apply(try self.lowerNode(callee), lowered_args.items);
            },

            .binary => {
                const args = try store.snapshotArgs(self.allocator, node.span_a.slice(pool));
                defer self.allocator.free(args);
                if (args.len != 2) return error.InvalidSyntax;

                return store.binop(
                    "op", // ou map node.payload → string op
                    try self.lowerNode(args[0]),
                    try self.lowerNode(args[1]),
                );
            },

            .identifier, .int, .float, .str, .bool_lit => {
                return node_id;
            },

            else => return error.UnsupportedNode,
        }
    }
};


test "Lowering snapshots every recursive AST span across pool growth" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var bridge = Bridge.init(&store, allocator);
    var lowering = Lowering.init(allocator, &bridge);

    const leaf = try store.addNode(.{
        .tag = .block,
        .payload = 0,
        .aux = 0,
        .span_a = Span.EMPTY,
        .span_b = Span.EMPTY,
    });
    const inner_span = try store.pushSpan(&.{leaf});
    const inner = try store.addNode(.{
        .tag = .source_file,
        .payload = 0,
        .aux = 0,
        .span_a = inner_span,
        .span_b = Span.EMPTY,
    });
    const plus_id = try store.sym("+");
    const plus_sym = store.get(plus_id).payload;

    const block_span = try store.pushSpan(&.{ inner, inner });
    const block = try store.addNode(.{
        .tag = .block,
        .payload = 0,
        .aux = 0,
        .span_a = block_span,
        .span_b = Span.EMPTY,
    });
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    var capacity_before = store.pool.capacity;
    const lowered_block = try lowering.lowerNode(block);
    try std.testing.expectEqual(expr.Tag.block, store.get(lowered_block).tag);
    try std.testing.expect(store.pool.capacity > capacity_before);

    const source_span = try store.pushSpan(&.{ inner, inner });
    const source = try store.addNode(.{
        .tag = .source_file,
        .payload = 0,
        .aux = 0,
        .span_a = source_span,
        .span_b = Span.EMPTY,
    });
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    capacity_before = store.pool.capacity;
    const lowered_source = try lowering.lowerNode(source);
    try std.testing.expectEqual(expr.Tag.source_file, store.get(lowered_source).tag);
    try std.testing.expect(store.pool.capacity > capacity_before);

    const call_span = try store.pushSpan(&.{ inner, inner, inner });
    const call = try store.addNode(.{
        .tag = .call,
        .payload = 0,
        .aux = 0,
        .span_a = call_span,
        .span_b = Span.EMPTY,
    });
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    capacity_before = store.pool.capacity;
    const lowered_call = try lowering.lowerNode(call);
    try std.testing.expectEqual(expr.Tag.apply, store.get(lowered_call).tag);
    try std.testing.expect(store.pool.capacity > capacity_before);

    const binary_span = try store.pushSpan(&.{ inner, inner });
    const binary = try store.addNode(.{
        .tag = .binary,
        .payload = plus_sym,
        .aux = 0,
        .span_a = binary_span,
        .span_b = Span.EMPTY,
    });
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    capacity_before = store.pool.capacity;
    const lowered_binary = try lowering.lowerNode(binary);
    try std.testing.expectEqual(expr.Tag.apply, store.get(lowered_binary).tag);
    try std.testing.expect(store.pool.capacity > capacity_before);
}
