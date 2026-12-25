// src/core/kernel_bridge.zig — Pont Expr (Store) ↔ Term kernel Peano
// Option B : vit côté core car kernel_mod n'a pas expr en dep.
// Iso-morphisme pools : Id (Store) ↔ u32 (TermPool).
const std = @import("std");
const expr = @import("expr");
const kernel = @import("kernel");
const Store = expr.Store;
const Id = expr.Id;
const TermPool = kernel.TermPool;

const MAX_BRIDGE_DEPTH: u16 = 512;
const MAX_BRIDGE_NODES: u32 = 100_000;

/// Traduit une expression Core (6 primitives) en Term kernel Peano.
/// Périmètre : lit(int) [→ Peano], sym [→ ref par identité internée exacte],
/// apply binop arithmétique [+ → add (δ-règles), * → mul],
/// apply générique [curryfié].
/// bind/lambda/relation : error.UnsupportedExprTag.
pub fn exprToTerm(store: *const Store, pool: *TermPool, id: Id) anyerror!u32 {
    var remaining = MAX_BRIDGE_NODES;
    return exprToTermBounded(store, pool, id, 0, &remaining);
}

fn exprToTermBounded(store: *const Store, pool: *TermPool, id: Id, depth: u16, remaining: *u32) anyerror!u32 {
    if (depth > MAX_BRIDGE_DEPTH) return error.BridgeDepthExceeded;
    if (remaining.* == 0) return error.BridgeFuelExceeded;
    remaining.* -= 1;
    const node = store.get(id);
    switch (node.tag) {
        .lit => {
            const lit = store.lits.items[node.aux];
            return switch (lit) {
                .int => |v| intToPeano(pool, v, remaining),
                else => error.UnsupportedLit,
            };
        },
        .sym => {
            const name = store.interner.resolve(node.payload);
            return pool.mkRef(name);
        },
        .apply => {
            const args = node.span_a.slice(store.pool.items);
            // Convention span_a : [0] = func_id. Sécurité : si [0] ≠
            // payload, traiter tout span_a comme args.
            const args_slice: []const Id = if (args.len > 0 and args[0] == node.payload)
                args[1..]
            else
                args;

            // Binop arithmétique → refs kernel (add : δ-règles actives)
            if (args_slice.len == 2) {
                const func_node = store.get(node.payload);
                if (func_node.tag == .sym) {
                    const op = store.interner.resolve(func_node.payload);
                    if (opToRef(pool, op)) |ref| {
                        const l = try exprToTermBounded(store, pool, args_slice[0], depth + 1, remaining);
                        const r = try exprToTermBounded(store, pool, args_slice[1], depth + 1, remaining);
                        return pool.mkApp(try pool.mkApp(ref, l), r);
                    }
                }
            }
            // Curryfication générique
            var func_term = try exprToTermBounded(store, pool, node.payload, depth + 1, remaining);
            for (args_slice) |arg| {
                const arg_term = try exprToTermBounded(store, pool, arg, depth + 1, remaining);
                func_term = try pool.mkApp(func_term, arg_term);
            }
            return func_term;
        },
        else => return error.UnsupportedExprTag,
    }
}

fn opToRef(pool: *TermPool, op: []const u8) ?u32 {
    const name: []const u8 = if (std.mem.eql(u8, op, "+"))
        "add"
    else if (std.mem.eql(u8, op, "*"))
        "mul"
    else
        return null; // pas une binop kernel
    return pool.mkRef(name) catch null; // OOM → null
}

fn intToPeano(pool: *TermPool, v: i64, remaining: *u32) anyerror!u32 {
    if (v < 0) return error.UnsupportedLit;
    if (v > @as(i64, MAX_BRIDGE_NODES)) return error.BridgeFuelExceeded;
    if (remaining.* == 0) return error.BridgeFuelExceeded;
    remaining.* -= 1;
    var term = try pool.mkZero();
    var i: i64 = 0;
    while (i < v) : (i += 1) {
        if (remaining.* == 0) return error.BridgeFuelExceeded;
        remaining.* -= 1;
        term = try pool.mkSucc(term);
    }
    return term;
}

// ═══ Test : le pont en isolation ═══
const testing = std.testing;

test "Core bridge rejects excessive recursion depth" {
    var store = Store.init(testing.allocator);
    defer store.deinit();
    const zero = try store.int(0);
    var pool = try TermPool.init(testing.allocator);
    defer pool.deinit();
    var remaining = MAX_BRIDGE_NODES;
    try testing.expectError(
        error.BridgeDepthExceeded,
        exprToTermBounded(&store, pool, zero, MAX_BRIDGE_DEPTH + 1, &remaining),
    );
}

test "Core bridge fuel bounds node traversal and Peano literal expansion" {
    var store = Store.init(testing.allocator);
    defer store.deinit();
    const zero = try store.int(0);
    var pool = try TermPool.init(testing.allocator);
    defer pool.deinit();
    var no_fuel: u32 = 0;
    try testing.expectError(error.BridgeFuelExceeded, exprToTermBounded(&store, pool, zero, 0, &no_fuel));
}

test "exprToTerm — x + 0 translates but undeclared x is rejected" {
    const allocator = testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const zero = try store.int(0);
    const plus = try store.sym("+");
    const applied = try store.apply(plus, &.{ one, zero });

    var pool = try TermPool.init(allocator);
    defer pool.deinit();
    try kernel.initNatAxioms(pool);

    const term = try exprToTerm(&store, pool, applied);
    const one_term = try pool.mkSucc(try pool.mkZero());
    const add_ref = try pool.mkRef("add");
    const expected = try pool.mkApp(try pool.mkApp(add_ref, one_term), try pool.mkZero());
    const equality = try pool.mkEq(term, expected);
    const reflexivity = try pool.mkRefl(expected);
    try testing.expect(try kernel.verify(pool, reflexivity, equality));

    // The bridge must not invent an axiom x : Nat. An undeclared
    // reference is rejected by the kernel, even when the equation looks
    // arithmetically plausible.
    const x = try store.sym("x");
    const x_applied = try store.apply(plus, &.{ x, zero });
    const x_term = try exprToTerm(&store, pool, x_applied);
    const x_ref = try pool.mkRef("x");
    const x_equality = try pool.mkEq(x_term, x_ref);
    const x_refl = try pool.mkRefl(x_ref);
    try testing.expect(!(try kernel.verify(pool, x_refl, x_equality)));
}
