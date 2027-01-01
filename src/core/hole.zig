//! Hole management for Core expressions.
//!
//! A hole is a typed placeholder represented by Tag.hole and a unique u32 id.
//! Refinement is monotonic and performs an occurs check through existing
//! substitutions: cyclic metavariable solutions are rejected before mutation.

const std = @import("std");
const expr = @import("expr");

const Store = expr.Store;
const Id = expr.Id;

pub const HoleInfo = struct {
    id: u32,
    seen_in: ?Id = null,
};

pub const Error = error{
    UnknownHole,
    AlreadyRefined,
    InvalidExpression,
    OccursCheck,
    OutOfMemory,
    StoreCapacityExceeded,
};

pub const HoleState = struct {
    allocator: std.mem.Allocator,
    next_id: u32 = 0,
    ids_exhausted: bool = false,
    holes: std.AutoHashMapUnmanaged(u32, HoleInfo) = .{},
    subst: std.AutoHashMapUnmanaged(u32, Id) = .{},
    last_root_expr: ?Id = null,

    pub fn init(allocator: std.mem.Allocator) HoleState {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *HoleState) void {
        self.holes.deinit(self.allocator);
        self.subst.deinit(self.allocator);
    }

    /// Create a fresh hole. The id advances only after both allocations succeed.
    pub fn fresh(self: *HoleState, store: *Store) Error!Id {
        if (self.ids_exhausted) return Error.StoreCapacityExceeded;
        const id = self.next_id;

        try self.holes.ensureUnusedCapacity(self.allocator, 1);
        const node_id = try store.hole(id);
        self.holes.putAssumeCapacity(id, .{
            .id = id,
            .seen_in = self.last_root_expr,
        });
        if (id == std.math.maxInt(u32)) {
            self.ids_exhausted = true;
        } else {
            self.next_id = id + 1;
        }
        return node_id;
    }

    /// Refine a hole with a Core expression, rejecting direct and indirect cycles.
    /// The substitution is monotonic: an already refined hole cannot be replaced.
    pub fn refine(self: *HoleState, store: *const Store, hole_id: u32, expr_id: Id) Error!void {
        if (!self.holes.contains(hole_id)) return Error.UnknownHole;
        if (self.subst.get(hole_id)) |existing| {
            if (existing == expr_id) return;
            return Error.AlreadyRefined;
        }
        if (expr_id >= store.len()) return Error.InvalidExpression;

        var visited = std.AutoHashMapUnmanaged(Id, void){};
        defer visited.deinit(self.allocator);
        if (try self.containsHoleTransitively(store, hole_id, expr_id, &visited))
            return Error.OccursCheck;

        try self.subst.put(self.allocator, hole_id, expr_id);
    }

    /// Follows refined holes while searching the expression graph.
    /// The visited set also protects against malformed cyclic Store graphs.
    fn containsHoleTransitively(
        self: *const HoleState,
        store: *const Store,
        target_hole: u32,
        expr_id: Id,
        visited: *std.AutoHashMapUnmanaged(Id, void),
    ) Error!bool {
        if (expr_id >= store.len()) return Error.InvalidExpression;
        if (visited.contains(expr_id)) return false;
        try visited.put(self.allocator, expr_id, {});

        const node = store.get(expr_id);
        switch (node.tag) {
            .hole => {
                if (node.payload == target_hole) return true;
                if (self.subst.get(node.payload)) |resolved| {
                    return self.containsHoleTransitively(store, target_hole, resolved, visited);
                }
            },
            .apply => {
                if (try self.containsHoleTransitively(store, target_hole, node.payload, visited))
                    return true;
                for (store.spanSliceConst(node.span_a)) |child| {
                    if (try self.containsHoleTransitively(store, target_hole, child, visited))
                        return true;
                }
            },
            .bind => {
                if (try self.containsHoleTransitively(store, target_hole, node.aux, visited))
                    return true;
                for (store.spanSliceConst(node.span_a)) |child| {
                    if (try self.containsHoleTransitively(store, target_hole, child, visited))
                        return true;
                }
                for (store.spanSliceConst(node.span_b)) |child| {
                    if (try self.containsHoleTransitively(store, target_hole, child, visited))
                        return true;
                }
            },
            .lambda, .relation => {
                for (store.spanSliceConst(node.span_a)) |child| {
                    if (try self.containsHoleTransitively(store, target_hole, child, visited))
                        return true;
                }
                for (store.spanSliceConst(node.span_b)) |child| {
                    if (try self.containsHoleTransitively(store, target_hole, child, visited))
                        return true;
                }
            },
            else => {
                for (store.spanSliceConst(node.span_a)) |child| {
                    if (try self.containsHoleTransitively(store, target_hole, child, visited))
                        return true;
                }
                for (store.spanSliceConst(node.span_b)) |child| {
                    if (try self.containsHoleTransitively(store, target_hole, child, visited))
                        return true;
                }
            },
        }
        return false;
    }

    pub fn isRefined(self: *const HoleState, hole_id: u32) bool {
        return self.subst.contains(hole_id);
    }

    pub fn resolve(self: *const HoleState, hole_id: u32) ?Id {
        return self.subst.get(hole_id);
    }

    /// Returns true if id contains an unresolved hole, following substitutions.
    /// A depth budget makes malformed cyclic stores fail closed instead of recursing forever.
    pub fn hasUnresolved(self: *const HoleState, store: *const Store, id: Id) bool {
        const budget = store.len() + self.holes.count() + 1;
        return self.hasUnresolvedAt(store, id, 0, budget);
    }

    fn hasUnresolvedAt(
        self: *const HoleState,
        store: *const Store,
        id: Id,
        depth: usize,
        budget: usize,
    ) bool {
        if (id >= store.len()) return true;
        if (depth > budget) return true;

        const node = store.get(id);
        switch (node.tag) {
            .hole => {
                const resolved = self.subst.get(node.payload) orelse return true;
                return self.hasUnresolvedAt(store, resolved, depth + 1, budget);
            },
            .apply => {
                if (self.hasUnresolvedAt(store, node.payload, depth + 1, budget)) return true;
                for (store.spanSliceConst(node.span_a)) |child| {
                    if (self.hasUnresolvedAt(store, child, depth + 1, budget)) return true;
                }
            },
            .bind => {
                if (self.hasUnresolvedAt(store, node.aux, depth + 1, budget)) return true;
                for (store.spanSliceConst(node.span_a)) |child| {
                    if (self.hasUnresolvedAt(store, child, depth + 1, budget)) return true;
                }
                for (store.spanSliceConst(node.span_b)) |child| {
                    if (self.hasUnresolvedAt(store, child, depth + 1, budget)) return true;
                }
            },
            .lambda, .relation => {
                for (store.spanSliceConst(node.span_a)) |child| {
                    if (self.hasUnresolvedAt(store, child, depth + 1, budget)) return true;
                }
                for (store.spanSliceConst(node.span_b)) |child| {
                    if (self.hasUnresolvedAt(store, child, depth + 1, budget)) return true;
                }
            },
            else => {
                for (store.spanSliceConst(node.span_a)) |child| {
                    if (self.hasUnresolvedAt(store, child, depth + 1, budget)) return true;
                }
                for (store.spanSliceConst(node.span_b)) |child| {
                    if (self.hasUnresolvedAt(store, child, depth + 1, budget)) return true;
                }
            },
        }
        return false;
    }

    /// Sorted list of all known hole ids.
    pub fn listIds(self: *const HoleState, allocator: std.mem.Allocator) ![]u32 {
        const ids = try allocator.alloc(u32, self.holes.count());
        var i: usize = 0;
        var it = self.holes.iterator();
        while (it.next()) |entry| : (i += 1) ids[i] = entry.key_ptr.*;
        std.mem.sort(u32, ids, {}, std.sort.asc(u32));
        return ids;
    }
};

test "hole_state standalone no leak" {
    const allocator = std.testing.allocator;
    var hs = HoleState.init(allocator);
    defer hs.deinit();
    var store = expr.Store.init(allocator);
    defer store.deinit();
    _ = try hs.fresh(&store);
}

test "hole refinement rejects direct self reference" {
    const allocator = std.testing.allocator;
    var hs = HoleState.init(allocator);
    defer hs.deinit();
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const hole_node = try hs.fresh(&store);
    try std.testing.expectError(error.OccursCheck, hs.refine(&store, 0, hole_node));
    try std.testing.expect(!hs.isRefined(0));
}

test "hole refinement rejects indirect cycles through existing substitutions" {
    const allocator = std.testing.allocator;
    var hs = HoleState.init(allocator);
    defer hs.deinit();
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const first = try hs.fresh(&store);
    const second = try hs.fresh(&store);
    try hs.refine(&store, 0, second);
    try std.testing.expectError(error.OccursCheck, hs.refine(&store, 1, first));
    try std.testing.expect(!hs.isRefined(1));
}

test "hole ids do not wrap at the u32 boundary" {
    const allocator = std.testing.allocator;
    var hs = HoleState.init(allocator);
    defer hs.deinit();
    var store = expr.Store.init(allocator);
    defer store.deinit();

    hs.next_id = std.math.maxInt(u32);
    const final_hole = try hs.fresh(&store);
    try std.testing.expectEqual(std.math.maxInt(u32), store.get(final_hole).payload);
    try std.testing.expect(hs.ids_exhausted);
    try std.testing.expectError(error.StoreCapacityExceeded, hs.fresh(&store));
    try std.testing.expectEqual(std.math.maxInt(u32), hs.next_id);
    try std.testing.expectEqual(@as(usize, 1), hs.holes.count());
}

test "hole refinement is monotonic and rejects invalid expressions" {
    const allocator = std.testing.allocator;
    var hs = HoleState.init(allocator);
    defer hs.deinit();
    var store = expr.Store.init(allocator);
    defer store.deinit();

    _ = try hs.fresh(&store);
    const value = try store.lit(.{ .int = 42 });
    try std.testing.expectError(error.InvalidExpression, hs.refine(&store, 0, std.math.maxInt(Id)));
    try hs.refine(&store, 0, value);
    try hs.refine(&store, 0, value);
    const other = try store.lit(.{ .int = 43 });
    try std.testing.expectError(error.AlreadyRefined, hs.refine(&store, 0, other));
}


test "unresolved inspection follows refined holes transitively" {
    const allocator = std.testing.allocator;
    var hs = HoleState.init(allocator);
    defer hs.deinit();
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const outer = try hs.fresh(&store);
    const inner = try hs.fresh(&store);
    try hs.refine(&store, 0, inner);
    try std.testing.expect(hs.hasUnresolved(&store, outer));

    const value = try store.lit(.{ .int = 7 });
    try hs.refine(&store, 1, value);
    try std.testing.expect(!hs.hasUnresolved(&store, outer));
}
