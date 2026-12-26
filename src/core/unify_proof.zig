//! Unification de premier ordre sur `expr.Id` (Core IR).
//!
//! Ne dépend que du `Store` et d'un `Allocator`. Utilisé par :
//! - `tactics.zig` (apply / reflexivity)
//! - `heaven_expr.zig` (type-dep v2d : unifier un résultat de ctor
//!   avec un domaine indexé, ex. `Vec (succ k)` vs `Vec (succ n)`).
//!
//! Les métavariables sont des nœuds `Tag.evar`. La substitution lie
//! `payload` (u32) → `Id`.

const std = @import("std");
const expr = @import("expr");
const Id = expr.Id;
const Store = expr.Store;
const canon = @import("canon");

pub const Subst = std.AutoHashMapUnmanaged(u32, Id);

pub const Ctx = struct {
    store: *Store,
    allocator: std.mem.Allocator,
};

pub const UnifyError = error{
    Mismatch,
    OutOfMemory,
    StoreCapacityExceeded,
};

/// Unification. Retourne `true` si `a` et `b` peuvent être unifiés,
/// en remplissant `subst` au passage. Retourne `false` sinon (sans
/// rollback partiel — l'appelant doit jeter la subst en cas d'échec).

/// Évaluation arithmétique partielle pour l'unification (v2f).
/// Réduit les expressions comme (add zero x) -> x, (add 2 3) -> 5,
/// (succ (succ zero)) -> 2, (mul 2 3) -> 6, (mul x 0) -> 0.
/// Appelle récursivement evalArith sur les arguments pour gérer les
/// expressions imbriquées (ex: succ (succ zero)).
fn intLiteralValue(store: *const Store, id: Id) ?i64 {
    if (id >= store.len()) return null;
    const node = store.get(id);
    if (node.tag != .lit or node.aux >= store.lits.items.len) return null;
    return switch (store.lits.items[node.aux]) {
        .int => |value| value,
        else => null,
    };
}

fn evalArith(ctx: *const Ctx, id: Id) !Id {
    if (id >= ctx.store.len()) return id;
    const node = ctx.store.get(id);
    if (node.tag != .apply) return id;
    
    const func = ctx.store.get(node.payload);
    if (func.tag != .sym) return id;
    
    const name = ctx.store.interner.resolve(func.payload);
    const pool = ctx.store.pool.items;
    const args = node.span_a.slice(pool);
    
    // Cas : (add zero x) -> x  ou  (add x zero) -> x  ou  (add 2 3) -> 5
    if (std.mem.eql(u8, name, "add") or std.mem.eql(u8, name, "+")) {
        if (args.len == 3) {
            // Evaluer recursivement les arguments d'abord
            const arg1 = try evalArith(ctx, args[1]);
            const arg2 = try evalArith(ctx, args[2]);
            const node1 = ctx.store.get(arg1);
            const node2 = ctx.store.get(arg2);

            // (add zero x) -> x
            if (node1.tag == .sym and std.mem.eql(u8, ctx.store.interner.resolve(node1.payload), "zero")) {
                return arg2;
            }
            // (add x zero) -> x
            if (node2.tag == .sym and std.mem.eql(u8, ctx.store.interner.resolve(node2.payload), "zero")) {
                return arg1;
            }
            // Les littéraux sont indexés par Node.aux, jamais Node.payload.
            if (intLiteralValue(ctx.store, arg1)) |lhs| {
                if (intLiteralValue(ctx.store, arg2)) |rhs| {
                    const sum = @addWithOverflow(lhs, rhs);
                    if (sum[1] == 0) return try ctx.store.lit(.{ .int = sum[0] });
                }
            }
        }
    }
    
    // Cas : (mul x 0) -> 0, (mul 0 x) -> 0, (mul x 1) -> x, (mul 1 x) -> x, (mul 2 3) -> 6
    if (std.mem.eql(u8, name, "mul") or std.mem.eql(u8, name, "*")) {
        if (args.len == 3) {
            const arg1 = try evalArith(ctx, args[1]);
            const arg2 = try evalArith(ctx, args[2]);
            const zero_lit = try ctx.store.lit(.{ .int = 0 });
            const one_lit = try ctx.store.lit(.{ .int = 1 });

            // (mul x 0) -> 0 ou (mul 0 x) -> 0
            if (expr.structuralEql(ctx.store, arg1, zero_lit) or expr.structuralEql(ctx.store, arg2, zero_lit)) {
                return zero_lit;
            }
            // (mul x 1) -> x
            if (expr.structuralEql(ctx.store, arg2, one_lit)) return arg1;
            // (mul 1 x) -> x
            if (expr.structuralEql(ctx.store, arg1, one_lit)) return arg2;
            // (mul 2 3) -> 6
            if (intLiteralValue(ctx.store, arg1)) |lhs| {
                if (intLiteralValue(ctx.store, arg2)) |rhs| {
                    const product = @mulWithOverflow(lhs, rhs);
                    if (product[1] == 0) return try ctx.store.lit(.{ .int = product[0] });
                }
            }
        }
    }
    
    // Cas : (succ n) -> n + 1 (avec evaluation recursive de n)
    if (std.mem.eql(u8, name, "succ")) {
        if (args.len == 2) {
            const arg = try evalArith(ctx, args[1]);
            const arg_node = ctx.store.get(arg);
            // (succ 5) -> 6, sans overflow signé.
            if (intLiteralValue(ctx.store, arg)) |value| {
                const incremented = @addWithOverflow(value, 1);
                if (incremented[1] == 0) return try ctx.store.lit(.{ .int = incremented[0] });
            }
            // (succ zero) -> 1
            if (arg_node.tag == .sym and std.mem.eql(u8, ctx.store.interner.resolve(arg_node.payload), "zero")) {
                return try ctx.store.lit(.{ .int = 1 });
            }
        }
    }
    
    return id;
}

pub fn unify(ctx: *const Ctx, a: Id, b: Id, subst: *Subst) UnifyError!bool {
    if (a == b) return true;

    // 1. Normalisation AC (commutativite/associativite)
    const norm_a = try canon.canonicalizeAC(ctx.store, a);
    const norm_b = try canon.canonicalizeAC(ctx.store, b);
    
    if (norm_a == norm_b) return true;

    // 2. Evaluation arithmetique partielle (ex: add zero x -> x)
    const eval_a = try evalArith(ctx, norm_a);
    const eval_b = try evalArith(ctx, norm_b);
    
    if (eval_a == eval_b) return true;

    if (ctx.store.isEvar(a)) |pa| {
        if (subst.get(pa)) |bound| return unify(ctx, bound, b, subst);
        subst.put(ctx.allocator, pa, b) catch return error.OutOfMemory;
        return true;
    }
    if (ctx.store.isEvar(b)) |pb| {
        if (subst.get(pb)) |bound| return unify(ctx, a, bound, subst);
        subst.put(ctx.allocator, pb, a) catch return error.OutOfMemory;
        return true;
    }

    if (expr.structuralEql(ctx.store, a, b)) return true;
    if (a >= ctx.store.len() or b >= ctx.store.len()) return false;

    const na = ctx.store.get(a);
    const nb = ctx.store.get(b);
    if (na.tag != .apply or nb.tag != .apply) return false;

    // span_a = [head] ++ args.
    if (!try unify(ctx, na.payload, nb.payload, subst)) return false;
    // Recursive unify() can canonicalize AC expressions and append spans
    // into this same Store. Own both argument lists before descending.
    const all_a = try ctx.store.snapshotArgs(ctx.allocator, ctx.store.spanSliceConst(na.span_a));
    defer ctx.allocator.free(all_a);
    const all_b = try ctx.store.snapshotArgs(ctx.allocator, ctx.store.spanSliceConst(nb.span_a));
    defer ctx.allocator.free(all_b);
    if (all_a.len != all_b.len) return false;
    for (all_a, all_b) |x, y| {
        if (!try unify(ctx, x, y, subst)) return false;
    }
    return true;
}

/// Substitue les evars liées dans `e`.
pub fn instantiate(ctx: *const Ctx, e: Id, subst: *const Subst) UnifyError!Id {
    if (e >= ctx.store.len()) return e;
    if (ctx.store.isEvar(e)) |p| {
        if (subst.get(p)) |bound| return instantiate(ctx, bound, subst);
        return e;
    }
    const node = ctx.store.get(e);
    switch (node.tag) {
        .apply => {
            const new_func = try instantiate(ctx, node.payload, subst);
            const all = ctx.store.spanSliceConst(node.span_a);
            if (all.len < 1) return e;
            const args_copy = try ctx.allocator.dupe(Id, all[1..]);
            defer ctx.allocator.free(args_copy);
            var new_args: std.ArrayListUnmanaged(Id) = .{};
            defer new_args.deinit(ctx.allocator);
            var changed = (new_func != node.payload);
            for (args_copy) |a| {
                const na = try instantiate(ctx, a, subst);
                try new_args.append(ctx.allocator, na);
                if (na != a) changed = true;
            }
            if (!changed) return e;
            return ctx.store.apply(new_func, new_args.items) catch return error.OutOfMemory;
        },
        else => return e,
    }
}

/// Réécrit `from` par `to` dans `e`, en récursion sur les `.apply`.
pub fn rewriteIn(ctx: *const Ctx, e: Id, from: Id, to: Id) UnifyError!Id {
    if (expr.structuralEql(ctx.store, e, from)) return to;
    if (e >= ctx.store.len()) return e;
    const node = ctx.store.get(e);
    switch (node.tag) {
        .apply => {
            const new_func = try rewriteIn(ctx, node.payload, from, to);
            const all = ctx.store.spanSliceConst(node.span_a);
            if (all.len < 1) return e;
            const args_copy = try ctx.allocator.dupe(Id, all[1..]);
            defer ctx.allocator.free(args_copy);
            var new_args: std.ArrayListUnmanaged(Id) = .{};
            defer new_args.deinit(ctx.allocator);
            var changed = (new_func != node.payload);
            for (args_copy) |a| {
                const na = try rewriteIn(ctx, a, from, to);
                try new_args.append(ctx.allocator, na);
                if (na != a) changed = true;
            }
            if (!changed) return e;
            return ctx.store.apply(new_func, new_args.items) catch return error.OutOfMemory;
        },
        else => return e,
    }
}


test "unification modulo AC - commutativite" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    // Créer : add x y
    const x = try store.sym("x");
    const y = try store.sym("y");
    const add_sym = try store.sym("add");
    const add_x_y = try store.apply(add_sym, &.{ x, y });
    
    // Créer : add y x
    const add_y_x = try store.apply(add_sym, &.{ y, x });
    
    // Tester l'unification
    const result = try unify(&ctx, add_x_y, add_y_x, &subst);
    try std.testing.expect(result);
}

test "unification modulo AC - avec evars" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    // Créer : add x y
    const x = try store.sym("x");
    const y = try store.sym("y");
    const add_sym = try store.sym("add");
    const add_x_y = try store.apply(add_sym, &.{ x, y });
    
    // Créer une evar
    const evar = try store.evar(0);
    
    // Unifier add x y avec evar
    const result = try unify(&ctx, add_x_y, evar, &subst);
    try std.testing.expect(result);
    
    // Vérifier que evar est liée à add x y
    const bound = subst.get(0);
    try std.testing.expect(bound != null);
}

test "unification modulo arithmetique - zero identity" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    // Créer : add x zero
    const x = try store.sym("x");
    const zero = try store.sym("zero");
    const add_sym = try store.sym("add");
    const add_x_zero = try store.apply(add_sym, &.{ x, zero });
    
    // Unifier avec : x
    const result = try unify(&ctx, add_x_zero, x, &subst);
    try std.testing.expect(result);
}

test "unification modulo arithmetique - addition de litteraux" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    // Créer : add 2 3
    const two = try store.lit(.{ .int = 2 });
    const three = try store.lit(.{ .int = 3 });
    const add_sym = try store.sym("add");
    const add_2_3 = try store.apply(add_sym, &.{ two, three });
    
    // Unifier avec : 5
    const five = try store.lit(.{ .int = 5 });
    const result = try unify(&ctx, add_2_3, five, &subst);
    try std.testing.expect(result);
}

test "unification modulo arithmetique - succ de zero" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    // Créer : succ zero
    const zero = try store.sym("zero");
    const succ_sym = try store.sym("succ");
    const succ_zero = try store.apply(succ_sym, &.{ zero });
    
    // Unifier avec : 1
    const one = try store.lit(.{ .int = 1 });
    const result = try unify(&ctx, succ_zero, one, &subst);
    try std.testing.expect(result);
}

test "unification - succ chaines : succ (succ zero) = 2" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    // Creer : succ (succ zero)
    const zero = try store.sym("zero");
    const succ_sym = try store.sym("succ");
    const succ_zero = try store.apply(succ_sym, &.{ zero });
    const succ_succ_zero = try store.apply(succ_sym, &.{ succ_zero });
    
    // Unifier avec : 2
    const two = try store.lit(.{ .int = 2 });
    const result = try unify(&ctx, succ_succ_zero, two, &subst);
    try std.testing.expect(result);
}

test "unification - multiplication de litteraux : mul 2 3 = 6" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    const two = try store.lit(.{ .int = 2 });
    const three = try store.lit(.{ .int = 3 });
    const mul_sym = try store.sym("mul");
    const mul_2_3 = try store.apply(mul_sym, &.{ two, three });
    
    const six = try store.lit(.{ .int = 6 });
    const result = try unify(&ctx, mul_2_3, six, &subst);
    try std.testing.expect(result);
}

test "unification - identite mul : mul x 1 = x" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    const x = try store.sym("x");
    const one = try store.lit(.{ .int = 1 });
    const mul_sym = try store.sym("mul");
    const mul_x_1 = try store.apply(mul_sym, &.{ x, one });
    
    const result = try unify(&ctx, mul_x_1, x, &subst);
    try std.testing.expect(result);
}

test "unification - annulation mul : mul x 0 = 0" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    const x = try store.sym("x");
    const zero_lit = try store.lit(.{ .int = 0 });
    const mul_sym = try store.sym("mul");
    const mul_x_0 = try store.apply(mul_sym, &.{ x, zero_lit });
    
    const result = try unify(&ctx, mul_x_0, zero_lit, &subst);
    try std.testing.expect(result);
}

test "unification dependante - Vec (add 2 3) unifie avec Vec 5" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    // Construire : Vec (add 2 3)
    const two = try store.lit(.{ .int = 2 });
    const three = try store.lit(.{ .int = 3 });
    const add_sym = try store.sym("add");
    const add_2_3 = try store.apply(add_sym, &.{ two, three });
    const vec_sym = try store.sym("Vec");
    const vec_add_2_3 = try store.apply(vec_sym, &.{ add_2_3 });
    
    // Construire : Vec 5
    const five = try store.lit(.{ .int = 5 });
    const vec_5 = try store.apply(vec_sym, &.{ five });
    
    // Unifier
    const result = try unify(&ctx, vec_add_2_3, vec_5, &subst);
    try std.testing.expect(result);
}

test "unification dependante - Vec (add n m) unifie avec Vec (add m n) via AC" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();
    
    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    
    // Variables (représentées comme des symboles pour ce test simplifié)
    const n = try store.sym("n");
    const m = try store.sym("m");
    const add_sym = try store.sym("add");
    const vec_sym = try store.sym("Vec");
    
    // Construire : Vec (add n m)
    const add_n_m = try store.apply(add_sym, &.{ n, m });
    const vec_n_m = try store.apply(vec_sym, &.{ add_n_m });
    
    // Construire : Vec (add m n)
    const add_m_n = try store.apply(add_sym, &.{ m, n });
    const vec_m_n = try store.apply(vec_sym, &.{ add_m_n });
    
    // Unifier (doit réussir grâce à la normalisation AC)
    const result = try unify(&ctx, vec_n_m, vec_m_n, &subst);
    try std.testing.expect(result);
}


test "unify snapshots parent arguments across recursive AC canonicalization" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const add = try store.sym("add");
    const zero = try store.sym("zero");
    const x = try store.sym("x");
    const one = try store.int(1);
    const left = try store.apply(add, &.{ zero, x });
    const right = try store.apply(add, &.{ x, zero });
    const outer = try store.sym("f");
    const a = try store.apply(outer, &.{ left, one });
    const b = try store.apply(outer, &.{ right, one });

    // The recursive comparison of the first child canonicalizes both
    // add applications and appends spans before the outer loop reads arg 2.
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const capacity_before = store.pool.capacity;
    var subst = Subst{};
    defer subst.deinit(allocator);
    const ctx = Ctx{ .store = &store, .allocator = allocator };

    try std.testing.expect(try unify(&ctx, a, b, &subst));
    try std.testing.expect(store.pool.capacity > capacity_before);
}


test "unification arithmetic multiplication reads literal aux" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();

    const two = try store.lit(.{ .int = 2 });
    const three = try store.lit(.{ .int = 3 });
    const six = try store.lit(.{ .int = 6 });
    const mul_sym = try store.sym("mul");
    const mul_2_3 = try store.apply(mul_sym, &.{ two, three });

    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    try std.testing.expect(try unify(&ctx, mul_2_3, six, &subst));
}

test "unification arithmetic succ reads literal aux" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();

    const five = try store.lit(.{ .int = 5 });
    const six = try store.lit(.{ .int = 6 });
    const succ_sym = try store.sym("succ");
    const succ_five = try store.apply(succ_sym, &.{five});

    const ctx = Ctx{ .store = &store, .allocator = allocator };
    var subst = Subst{};
    defer subst.deinit(allocator);
    try std.testing.expect(try unify(&ctx, succ_five, six, &subst));
}

test "unification arithmetic overflow leaves expression unreduced" {
    const allocator = std.testing.allocator;
    var store = try Store.init(allocator);
    defer store.deinit();

    const max = try store.lit(.{ .int = std.math.maxInt(i64) });
    const one = try store.lit(.{ .int = 1 });
    const add_sym = try store.sym("add");
    const add_max_one = try store.apply(add_sym, &.{ max, one });
    const ctx = Ctx{ .store = &store, .allocator = allocator };

    try std.testing.expectEqual(add_max_one, try evalArith(&ctx, add_max_one));
}
