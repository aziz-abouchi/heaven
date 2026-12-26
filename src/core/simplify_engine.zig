//! Moteur de simplification pour Heaven
//! Extrait de commands.zig pour modularité
const std = @import("std");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;
const engine_expr = @import("engine_expr");
const transform_mod = @import("transform");
const pattern_mod = @import("pattern");
const egraph_mod = @import("egraph");
const egraph_rewriter_mod = @import("egraph_rewriter");
const egraph_viz = @import("egraph_viz");
const canon_mod = @import("canon");
const platform = @import("platform");
const types = @import("types");

const rules_mod = @import("rules");
const Rule = rules_mod.Rule;

pub var log_saturation: bool = false; // silencieux par défaut

pub const SimplifyEngine = struct {
    store: *Store,
    engine: *engine_expr.Engine,
    env: *engine_expr.Env,
    kb: *transform_mod.KnowledgeBase,
    allocator: Allocator,

    pub fn init(
        store: *Store,
        engine: *engine_expr.Engine,
        env: *engine_expr.Env,
        kb: *transform_mod.KnowledgeBase,
        allocator: Allocator,
    ) SimplifyEngine {
        return .{
            .store = store,
            .engine = engine,
            .env = env,
            .kb = kb,
            .allocator = allocator,
        };
    }

    pub fn isFullyNumeric(self: *SimplifyEngine, id: Id) bool {
        if (id >= self.store.len()) return false;
        const node = self.store.get(id);
        return switch (node.tag) {
            .lit => true,
            .sym => false,
            .apply => {
                const args = node.span_a.slice(self.store.pool.items);
                for (args) |a| {
                    if (!self.isFullyNumeric(a)) return false;
                }
                return true;
            },
            else => false,
        };
    }

    pub fn simplifyOnePass(self: *SimplifyEngine, id: Id, buf: *std.ArrayListUnmanaged(u8), step: *u32) !Id {
        if (id >= self.store.len()) return id;
        const node = self.store.get(id);
        var current = id;
        if (node.tag == .apply) {
            const func_id = node.payload;
            const args_span = node.span_a;
            const old_args = args_span.slice(self.store.pool.items);
            if (old_args.len == 2) {
                // Copy both IDs before recursive calls can grow the Store pool.
                const arg0 = old_args[0];
                const arg1 = old_args[1];
                const new_l = try self.simplifyOnePass(arg0, buf, step);
                const new_r = try self.simplifyOnePass(arg1, buf, step);
                if (new_l != arg0 or new_r != arg1) {
                    if (func_id < self.store.len()) {
                        const func_node = self.store.get(func_id);
                        if (func_node.tag == .sym) {
                            const op_name = self.store.interner.resolve(func_node.payload);
                            current = try self.store.binop(op_name, new_l, new_r);
                        }
                    }
                }
            }
        }
        if (current >= self.store.len()) return current;

        for (self.kb.rules.items) |rule_id| {
            const rule = Rule.fromNode(self.store, rule_id) orelse continue;
            if (try rule.apply(self.store, current, self.allocator)) |new_id| {
                const lhs_str = expr.toString(self.store, rule.lhs, self.allocator) catch continue;
                defer self.allocator.free(lhs_str);
                const rhs_str = expr.toString(self.store, rule.rhs, self.allocator) catch continue;
                defer self.allocator.free(rhs_str);
                const new_str = expr.toString(self.store, new_id, self.allocator) catch continue;
                defer self.allocator.free(new_str);

                var tmp: [16]u8 = undefined;
                const sn = std.fmt.bufPrint(&tmp, "  step {d}: ", .{step.*}) catch "  step ?: ";
                buf.appendSlice(self.allocator, sn) catch continue;
                buf.appendSlice(self.allocator, new_str) catch continue;
                buf.appendSlice(self.allocator, "  [") catch continue;
                buf.appendSlice(self.allocator, lhs_str) catch continue;
                buf.appendSlice(self.allocator, " → ") catch continue;
                buf.appendSlice(self.allocator, rhs_str) catch continue;
                buf.appendSlice(self.allocator, "]\n") catch continue;
                step.* += 1;
                return new_id;
            }
        }

        if (current < self.store.len()) {
            self.engine.fuel = 100;
            const folded = engine_expr.evaluate(self.store, self.env, self.engine, current, 0) catch current;
            if (folded != current and folded < self.store.len()) {
                const folded_node = self.store.get(folded);
                if (folded_node.tag == .lit) {
                    const old_str = expr.toString(self.store, current, self.allocator) catch return current;
                    defer self.allocator.free(old_str);
                    const new_str = expr.toString(self.store, folded, self.allocator) catch return current;
                    defer self.allocator.free(new_str);
                    var tmp: [16]u8 = undefined;
                    const sn = std.fmt.bufPrint(&tmp, " step {d}: ", .{step.*}) catch " step ?: ";
                    buf.appendSlice(self.allocator, sn) catch {};
                    buf.appendSlice(self.allocator, new_str) catch {};
                    buf.appendSlice(self.allocator, " [eval ") catch {};
                    buf.appendSlice(self.allocator, old_str) catch {};
                    buf.appendSlice(self.allocator, "]\n") catch {};
                    step.* += 1;
                    return folded;
                }
            }
        }
        return current;
    }

    pub fn simplifyRec(self: *SimplifyEngine, id: Id, depth: u32) !Id {
        platform.dbg("[src/core/simplify_engine.zig simplifyRec] called with id={d}, depth={d}\n", .{ id, depth });
        if (depth > 50) return id;
        if (id >= self.store.len()) return id;
        const node = self.store.get(id);
        var current = id;
        if (node.tag == .apply) {
            const old_children = try self.store.snapshotArgs(self.allocator, node.span_a.slice(self.store.pool.items));
            defer self.allocator.free(old_children);
            if (old_children.len >= 2) {
                const func_id = old_children[0];
                const new_func = try self.simplifyRec(func_id, depth + 1);
                var new_args = std.ArrayListUnmanaged(Id){};
                defer new_args.deinit(self.allocator);
                var changed = false;
                for (old_children[1..]) |child| {
                    const new_child = try self.simplifyRec(child, depth + 1);
                    try new_args.append(self.allocator, new_child);
                    if (new_child != child) changed = true;
                }
                if (changed or new_func != func_id) {
                    current = try self.store.apply(new_func, new_args.items);
                }
            }
        }

        // Appliquer les règles jusqu'à saturation
        var changed = true;
        var iterations: u32 = 0;
        while (changed and iterations < 10) : (iterations += 1) {
            changed = false;
            if (current >= self.store.len()) break;

            if (try rules_mod.applyFirstRule(self.store, self.kb.rules.items, current, self.allocator)) |match| {
                platform.dbg("[simplifyRec] applying rule {d}, new_id={d}\n", .{ match.rule.id, match.new_id });
                current = match.new_id;
                changed = true;
            }
        }
        return current;
    }

    pub fn evaluateLiteral(self: *SimplifyEngine, id: Id) ?Id {
        if (platform.target.is_debug and id == 0xAAAAAAAA) {
            @panic("poison Id at evaluate entry");
        }

        if (id >= self.store.len()) return null;
        const node = self.store.get(id);

        switch (node.tag) {
            .lit => return id,
            .sym => return null,
            .apply => {
                const args = node.span_a.slice(self.store.pool.items);
                if (args.len < 3) return null;

                const func_id = args[0];
                if (func_id >= self.store.len()) return null;
                const func_node = self.store.get(func_id);
                if (func_node.tag != .sym) return null;

                const op_name = self.store.interner.resolve(func_node.payload);

                const left_lit = self.evaluateLiteral(args[1]) orelse return null;
                const right_lit = self.evaluateLiteral(args[2]) orelse return null;

                const left_node = self.store.get(left_lit);
                const right_node = self.store.get(right_lit);

                if (left_node.tag != .lit or right_node.tag != .lit) return null;

                const left_val = self.store.lits.items[left_node.aux];
                const right_val = self.store.lits.items[right_node.aux];

                if (left_val != .int or right_val != .int) return null;

                var result: i64 = 0;
                if (std.mem.eql(u8, op_name, "+")) {
                    result = left_val.int + right_val.int;
                } else if (std.mem.eql(u8, op_name, "*")) {
                    result = left_val.int * right_val.int;
                } else if (std.mem.eql(u8, op_name, "-")) {
                    result = left_val.int - right_val.int;
                } else if (std.mem.eql(u8, op_name, "/")) {
                    if (right_val.int == 0) return null;
                    result = @divTrunc(left_val.int, right_val.int);
                } else {
                    return null;
                }

                return self.store.lit(.{ .int = result }) catch null;
            },
            else => return null,
        }
    }

    pub fn simplifyWithEGraph(self: *SimplifyEngine, id: Id, qtt: ?*egraph_mod.QttCost, type_env: ?*types.TypeEnv) !Id {
        platform.dbg("[SimplifyEngine] kb.rules.len = {d}\n", .{self.kb.rules.items.len});
        if (id >= self.store.len()) {
            platform.dbg("[EGraph] ID invalide: {} >= store.len() = {}\n", .{ id, self.store.len() });
            return id;
        }

        const node = self.store.get(id);
        if (!node.tag.isPrimitive()) {
            platform.dbg(
                "[EGraph] extension non lowered: {s}\n",
                .{@tagName(node.tag)},
            );
            return error.ExtensionNotLowered;
        }

        if (!node.tag.isPrimitive()) {
            const lowered = try self.store.lowerRec(id);
            if (!self.store.get(lowered).tag.isPrimitive()) return id;
            return self.simplifyWithEGraph(lowered, qtt, null);
        }

        var egraph = egraph_mod.EGraph.init(self.store, self.allocator);
        defer egraph.deinit();

        const root_class = try egraph.addExpr(id);

        var rewriter = egraph_rewriter_mod.Rewriter.init(&egraph, self.store, self.allocator);
        defer rewriter.deinit();

        const merges = try rewriter.saturate(10000);
        // Capture uniquement après activation explicite de la capability
        // observability ; le snapshot décrit la dernière saturation terminée.
        if (self.engine.capture_egraph_snapshot) {
            const json = try egraph_viz.exportToJson(&egraph, self.allocator);
            defer self.allocator.free(json);
            const snapshot_json = if (json.len <= 2 * 1024 * 1024)
                json
            else
                "{\"schema_version\":1,\"status\":\"too_large\",\"classes\":[],\"nodes\":[],\"merges\":[]}";
            const snapshot_sym = try self.store.interner.intern(snapshot_json);
            self.engine.last_egraph_snapshot = try self.store.lit(.{ .str = snapshot_sym });
            self.engine.capture_egraph_snapshot = false;
        }
        if (log_saturation) platform.dbg("[EGraph] saturation: {} merges\n", .{merges});

        const extracted = if (type_env) |tenv| blk: {
            var mem_cost = egraph_mod.MemoryCost{
                .type_env = tenv,
                .allocator = self.allocator,
                .cache = std.AutoHashMap(Id, types.Type).init(self.allocator),
            };
            defer mem_cost.cache.deinit();

            const cost_fn = struct {
                fn cost(store: *const expr.Store, node_id: expr.Id, ctx: ?*anyopaque) u32 {
                    const mc = @as(*egraph_mod.MemoryCost, @ptrCast(@alignCast(ctx orelse unreachable)));
                    return mc.total(store, node_id);
                }
            }.cost;
            break :blk egraph.extractWithContext(root_class, cost_fn, &mem_cost) orelse id;
        } else blk: {
            // Utiliser la fonction de coût par nombre de nœuds (définie plus bas)
            break :blk egraph.extractWithContext(root_class, nodeCountCost, null) orelse id;
        };

        // --- NOUVEAU : Évaluer avec l'évaluateur de littéraux ---
        const root_canonical = egraph.uf.find(root_class);
        if (root_canonical < egraph.classes.items.len) {
            const eclass = &egraph.classes.items[root_canonical];
            for (eclass.nodes.items) |node_id| {
                if (self.evaluateLiteral(node_id)) |lit_id| {
                    return lit_id;
                }
            }
        }

        return extracted;
    }
};

fn nodeCountCost(store: *const expr.Store, id: expr.Id, ctx: ?*anyopaque) u32 {
    _ = ctx;
    const node = store.get(id);

    // Bonus/malus par opérateur — départage les formes à nombre de nœuds égal.
    // ^ est préféré à * (notation compacte), / est pénalisé (coûteux).
    var bonus: i32 = 0;
    if (node.tag == .apply) {
        const fn_node = store.get(node.payload);
        if (fn_node.tag == .sym) {
            const name = store.interner.resolve(fn_node.payload);
            if (std.mem.eql(u8, name, "^")) bonus = -1;
            if (std.mem.eql(u8, name, "/")) bonus = 2;
        }
    }

    var count: i32 = 1 + bonus;
    switch (node.tag) {
        .sym, .lit => {},
        .apply => {
            count += @as(i32, @intCast(nodeCountCost(store, node.payload, null)));
            // span_a = [func, args...] : payload déjà compté, skip [0]
            const args = store.applyArgs(node);
            for (args) |child| {
                count += @as(i32, @intCast(nodeCountCost(store, child, null)));
            }
        },
        .bind, .lambda, .relation => {
            for (node.span_a.slice(store.pool.items)) |child| {
                count += @as(i32, @intCast(nodeCountCost(store, child, null)));
            }
        },
        else => {},
    }
    return if (count < 0) 0 else @intCast(count);
}


test "E-Graph snapshot capability captures the last real saturation" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const env = try expr.Env.create(allocator);
    defer env.unref();

    var engine = engine_expr.Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    var kb = transform_mod.KnowledgeBase.init(allocator);
    defer kb.deinit(allocator);

    var simplify = SimplifyEngine.init(&store, &engine, env, &kb, allocator);
    engine.capture_egraph_snapshot = true;

    const x = try store.sym("snapshot_x");
    const one = try store.int(1);
    const expression = try store.binop("+", x, one);
    _ = try simplify.simplifyWithEGraph(expression, null, null);

    const snapshot_id = engine.last_egraph_snapshot orelse return error.MissingEGraphSnapshot;
    const snapshot_node = store.get(snapshot_id);
    try std.testing.expectEqual(expr.Tag.lit, snapshot_node.tag);
    const snapshot_lit = store.lits.items[snapshot_node.aux];
    if (snapshot_lit != .str) return error.SnapshotIsNotString;
    const json = store.interner.resolve(snapshot_lit.str);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"status\":\"ready\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"classes\":[") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "snapshot_x") != null);
}


test "SimplifyEngine recursive and one-pass snapshots survive Store growth" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try engine_expr.Env.create(allocator);
    defer env.unref();
    var engine = engine_expr.Engine.initTest(allocator, &store, env);
    defer engine.deinit();
    var kb = transform_mod.KnowledgeBase.init(allocator);
    defer kb.deinit(allocator);
    const one = try store.int(1);
    const two = try store.int(2);
    const rule = try store.relation("=>", &.{one}, &.{two});
    try kb.rules.append(allocator, rule);
    var simplifier = SimplifyEngine{
        .allocator = allocator,
        .store = &store,
        .engine = &engine,
        .env = env,
        .kb = &kb,
    };

    const func = try store.sym("f");
    var leaf = one;
    var level: usize = 0;
    while (level < 8) : (level += 1) {
        const left = try store.apply(func, &.{ leaf, leaf });
        const right = try store.apply(func, &.{ leaf, leaf });
        leaf = try store.apply(func, &.{ left, right });
    }

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const recursive_capacity = store.pool.capacity;
    const recursive_result = try simplifier.simplifyRec(leaf, 0);
    try std.testing.expectEqual(expr.Tag.apply, store.get(recursive_result).tag);
    try std.testing.expect(store.pool.capacity > recursive_capacity);

    leaf = one;
    level = 0;
    while (level < 8) : (level += 1) {
        const partial = try store.apply(func, &.{leaf});
        leaf = try store.apply(partial, &.{leaf});
    }
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const one_pass_capacity = store.pool.capacity;
    var buf = std.ArrayListUnmanaged(u8){};
    defer buf.deinit(allocator);
    var step: u32 = 0;
    const one_pass_result = try simplifier.simplifyOnePass(leaf, &buf, &step);
    try std.testing.expectEqual(expr.Tag.apply, store.get(one_pass_result).tag);
    try std.testing.expect(store.pool.capacity > one_pass_capacity);
}
