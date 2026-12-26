//! Mathématiques symboliques pour Heaven
//! Extrait de heaven_expr.zig pour modularité
//! Contient : derive, integrate, solve, expand, plot

const std = @import("std");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;
const engine_expr = @import("engine_expr");
const Engine = engine_expr.Engine;
const matrix_bridge_mod = @import("matrix_bridge");
const parse_mod = @import("parse");
const platform = @import("platform");

fn getIntFromId(store: *Store, id: Id) ?i64 {
    if (id >= store.len()) return null;
    const node = store.get(id);
    if (node.tag == .lit) {
        const lit = store.lits.items[node.aux];
        if (lit == .int) return lit.int;
    }
    return null;
}

pub const Math = struct {
    store: *Store,
    engine: *Engine,
    bridge: *matrix_bridge_mod.MatrixBridge,
    parser: *parse_mod.Parser,
    allocator: Allocator,

    pub fn init(store: *Store, engine: *Engine, bridge: *matrix_bridge_mod.MatrixBridge, parser: *parse_mod.Parser, allocator: Allocator) Math {
        return .{ .store = store, .engine = engine, .bridge = bridge, .parser = parser, .allocator = allocator };
    }

    pub fn deinit(self: *Math) void {
        _ = self;
        // Si Math alloue des ressources, libérez-les ici
    }

    // ─── Dérivation ───
    pub fn derive(self: *Math, input: []const u8, var_name: []const u8) ![]u8 {
        //  Pré-traiter : convertir x^2 en (^ x 2)
        const processed = try preprocessPower(input, self.allocator);
        defer self.allocator.free(processed);

        const id = try self.bridge.importExpr(processed);

        // Récupérer le Sym de la variable (pas l'Id)
        const var_node = self.store.get(try self.store.sym(var_name));
        const var_sym = var_node.payload; // C'est un Sym !

        const result = try self.deriveExpr(id, var_sym);
        return try expr.toStringInfix(self.store, result, self.allocator);
    }

    /// Convertit les expressions infixes avec ^ en S-expressions
    /// x^2 → (^ x 2)
    /// x^2 + 1 → (^ x 2) + 1  (le parseExpression gèrera le +)
    pub fn preprocessPower(input: []const u8, allocator: std.mem.Allocator) ![]u8 {
        // Cas : input entierement parenthese `(...)`. On traite
        // l'interieur et on remet les parens externes — sinon `^`
        // est a depth 1 et jamais detecte.
        const t = std.mem.trim(u8, input, " \t");
        if (t.len > 2 and t[0] == '(' and t[t.len - 1] == ')') {
            // Verifier que la paren externe est bien equilibree
            var d: usize = 0;
            var balanced = true;
            for (t[1 .. t.len - 1], 0..) |c, idx| {
                if (c == '(') d += 1;
                if (c == ')') {
                    if (d == 0) { balanced = false; break; }
                    d -= 1;
                }
                _ = idx;
            }
            if (balanced and d == 0) {
                const inner = try preprocessPower(t[1 .. t.len - 1], allocator);
                defer allocator.free(inner);
                return try std.fmt.allocPrint(allocator, "({s})", .{inner});
            }
        }

        // Chercher ^ en dehors des parenthèses
        var depth: usize = 0;
        var i: usize = 0;
        while (i < input.len) {
            switch (input[i]) {
                '(' => depth += 1,
                ')' => if (depth > 0) {
                    depth -= 1;
                },
                '^' => {
                    if (depth == 0) {
                        // ─── LHS : remonter en gerant les parens ───
                        var lhs_end = i;
                        while (lhs_end > 0 and input[lhs_end - 1] == ' ') lhs_end -= 1;
                        var lhs_start = lhs_end;
                        if (lhs_start > 0 and input[lhs_start - 1] == ')') {
                            // Le LHS finit par une paren : on remonte jusqu'a
                            // la paren ouvrante correspondante.
                            var d: usize = 0;
                            while (lhs_start > 0) {
                                lhs_start -= 1;
                                if (input[lhs_start] == ')') d += 1;
                                if (input[lhs_start] == '(') {
                                    d -= 1;
                                    if (d == 0) break;
                                }
                            }
                        } else {
                            while (lhs_start > 0 and input[lhs_start - 1] != ' ' and input[lhs_start - 1] != '(' and input[lhs_start - 1] != ')') {
                                lhs_start -= 1;
                            }
                        }

                        // ─── RHS : idem, mais vers la droite ───
                        var rhs_start = i + 1;
                        while (rhs_start < input.len and input[rhs_start] == ' ') rhs_start += 1;
                        var rhs_end = rhs_start;
                        if (rhs_start < input.len and input[rhs_start] == '(') {
                            // RHS est parenthese : remonter jusqu'a la fermante
                            var d: usize = 0;
                            while (rhs_end < input.len) {
                                if (input[rhs_end] == '(') d += 1;
                                if (input[rhs_end] == ')') {
                                    d -= 1;
                                    if (d == 0) { rhs_end += 1; break; }
                                }
                                rhs_end += 1;
                            }
                        } else {
                            while (rhs_end < input.len and input[rhs_end] != ' ' and input[rhs_end] != '+' and input[rhs_end] != '-' and input[rhs_end] != '*' and input[rhs_end] != '/' and input[rhs_end] != ')') {
                                rhs_end += 1;
                            }
                        }

                        const lhs = input[lhs_start..lhs_end];
                        const rhs = input[rhs_start..rhs_end];

                        // `^` en position prefixe (`(^ x 2)` deja S-expr) :
                        // lhs vide, ne pas transformer. Le parser sait
                        // gerer la forme prefixe directement.
                        if (lhs.len > 0 and rhs.len > 0) {
                            // Construire la nouvelle chaîne
                            var result = std.ArrayListUnmanaged(u8){};
                            defer result.deinit(allocator);

                            // Partie avant lhs
                            _ = try result.appendSlice(allocator, input[0..lhs_start]);
                            // (^ lhs rhs)
                            _ = try result.writer(allocator).print("(^ {s} {s})", .{ lhs, rhs });
                            // Partie après rhs
                            _ = try result.appendSlice(allocator, input[rhs_end..]);

                            // Récursivement traiter le reste
                            const intermediate = try result.toOwnedSlice(allocator);
                            defer allocator.free(intermediate);
                            return preprocessPower(intermediate, allocator);
                        }
                    }
                },
                else => {},
            }
            i += 1;
        }
        return try allocator.dupe(u8, input);
    }

    fn preprocessPowerExpr(self: *Math, input: []const u8) ![]u8 {
        // Remplacer x^2 par (^ x 2)
        // Simple version : si on détecte ^, on wrapper
        if (std.mem.indexOfScalar(u8, input, '^')) |pos| {
            const base = std.mem.trim(u8, input[0..pos], " ");
            const exp = std.mem.trim(u8, input[pos + 1 ..], " ");
            return try std.fmt.allocPrint(self.allocator, "(^ {s} {s})", .{ base, exp });
        }
        return try self.allocator.dupe(u8, input);
    }

    pub fn deriveExpr(self: *Math, expr_id: Id, variable: expr.Sym) !Id {
        const node = self.store.get(expr_id);

        if (platform.target.is_debug) {
            platform.dbg("[deriveExpr] node tag={s}\n", .{@tagName(node.tag)});
        }

        return switch (node.tag) {
            .lit => try self.store.int(0),

            .sym => blk: {
                // MAINTENANT : node.payload et variable sont tous les deux des Sym
                if (node.payload == variable) {
                    break :blk try self.store.int(1);
                }
                break :blk try self.store.int(0);
            },

            .apply => blk: {
                const func_node = self.store.get(node.payload);
                if (func_node.tag != .sym) {
                    return error.UnsupportedDeriveOp;
                }
                const op = self.store.interner.resolve(func_node.payload);
                const all = self.store.spanSliceConst(node.span_a);
                if (all.len < 1) return error.UnsupportedDeriveOp;
                const args = try self.store.snapshotArgs(self.allocator, all[1..]);
                defer self.allocator.free(args);

                if (platform.target.is_debug) {
                    platform.dbg("[deriveExpr] apply op={s}, args.len={d}\n", .{ op, args.len });
                }

                if (std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add")) {
                    var derived = try self.allocator.alloc(Id, args.len);
                    defer self.allocator.free(derived);
                    for (args, 0..) |arg, i| {
                        derived[i] = try self.deriveExpr(arg, variable);
                    }
                    const plus_sym = try self.store.sym("+");
                    break :blk try self.store.apply(plus_sym, derived);
                } else if (std.mem.eql(u8, op, "-") or std.mem.eql(u8, op, "sub")) {
                    const du = try self.deriveExpr(args[0], variable);
                    const dv = try self.deriveExpr(args[1], variable);
                    const minus_sym = try self.store.sym("-");
                    break :blk try self.store.apply(minus_sym, &.{ du, dv });
                } else if (std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul")) {
                    const u = args[0];
                    const v = args[1];
                    const du = try self.deriveExpr(u, variable);
                    const dv = try self.deriveExpr(v, variable);
                    const mul_sym = try self.store.sym("*");
                    const plus_sym = try self.store.sym("+");
                    const du_v = try self.store.apply(mul_sym, &.{ du, v });
                    const u_dv = try self.store.apply(mul_sym, &.{ u, dv });
                    break :blk try self.store.apply(plus_sym, &.{ du_v, u_dv });
                } else if (std.mem.eql(u8, op, "^") or std.mem.eql(u8, op, "pow")) {
                    const base = args[0];
                    const exp = args[1];
                    const exp_node = self.store.get(exp);
                    if (exp_node.tag != .lit) {
                        return error.UnsupportedPowerVarExp;
                    }
                    const n_val = switch (self.store.lits.items[exp_node.aux]) {
                        .int => |v| v,
                        else => return error.UnsupportedPowerType,
                    };
                    const n_id = try self.store.int(n_val);
                    const n_minus_1 = try self.store.int(n_val - 1);
                    const pow_sym = try self.store.sym("^");
                    const mul_sym = try self.store.sym("*");
                    const base_n_minus_1 = try self.store.apply(pow_sym, &.{ base, n_minus_1 });
                    const du = try self.deriveExpr(base, variable);
                    const n_times_base = try self.store.apply(mul_sym, &.{ n_id, base_n_minus_1 });
                    break :blk try self.store.apply(mul_sym, &.{ n_times_base, du });
                } else if (std.mem.eql(u8, op, "/")) {
                    const u = args[0];
                    const v = args[1];
                    const du = try self.deriveExpr(u, variable);
                    const dv = try self.deriveExpr(v, variable);
                    const mul_sym = try self.store.sym("*");
                    const minus_sym = try self.store.sym("-");
                    const div_sym = try self.store.sym("/");
                    const pow_sym = try self.store.sym("^");
                    const du_v = try self.store.apply(mul_sym, &.{ du, v });
                    const u_dv = try self.store.apply(mul_sym, &.{ u, dv });
                    const num = try self.store.apply(minus_sym, &.{ du_v, u_dv });
                    const two = try self.store.int(2);
                    const v_sq = try self.store.apply(pow_sym, &.{ v, two });
                    break :blk try self.store.apply(div_sym, &.{ num, v_sq });
                } else if (std.mem.eql(u8, op, "sin")) {
                    const du = try self.deriveExpr(args[0], variable);
                    const cos_sym = try self.store.sym("cos");
                    const mul_sym = try self.store.sym("*");
                    const cos_u = try self.store.apply(cos_sym, &.{args[0]});
                    break :blk try self.store.apply(mul_sym, &.{ cos_u, du });
                } else if (std.mem.eql(u8, op, "cos")) {
                    const du = try self.deriveExpr(args[0], variable);
                    const sin_sym = try self.store.sym("sin");
                    const mul_sym = try self.store.sym("*");
                    const minus_sym = try self.store.sym("-");
                    const zero = try self.store.int(0);
                    const sin_u = try self.store.apply(sin_sym, &.{args[0]});
                    const neg_sin = try self.store.apply(minus_sym, &.{ zero, sin_u });
                    break :blk try self.store.apply(mul_sym, &.{ neg_sin, du });
                } else if (std.mem.eql(u8, op, "exp")) {
                    // d/dx (exp u) = (exp u) * u'
                    const du = try self.deriveExpr(args[0], variable);
                    const exp_sym = try self.store.sym("exp");
                    const mul_sym = try self.store.sym("*");
                    const exp_u = try self.store.apply(exp_sym, &.{args[0]});
                    break :blk try self.store.apply(mul_sym, &.{ exp_u, du });
                } else if (std.mem.eql(u8, op, "log")) {
                    // d/dx (log u) = u' / u
                    const du = try self.deriveExpr(args[0], variable);
                    const div_sym = try self.store.sym("/");
                    break :blk try self.store.apply(div_sym, &.{ du, args[0] });
                } else {
                    platform.dbg("[deriveExpr] unsupported op: {s}\n", .{op});
                    return error.UnsupportedDeriveOp;
                }
            },

            else => {
                platform.dbg("[deriveExpr] fallback tag={s}\n", .{@tagName(node.tag)});
                return try self.store.int(0);
            },
        };
    }

    /// Simplification récursive directe (sans E-Graph).
    /// Applique les règles de base jusqu'à point fixe.
    pub fn simplifyBasic(self: *Math, expr_id: Id) !Id {
        var current = expr_id;
        var changed = true;
        var iterations: u32 = 0;
        while (changed and iterations < 20) : (iterations += 1) {
            changed = false;
            current = try self.simplifyStep(current, &changed);
        }
        return current;
    }

    fn simplifyStep(self: *Math, expr_id: Id, changed: *bool) !Id {
        const node = self.store.get(expr_id);

        switch (node.tag) {
            .lit, .sym => return expr_id,

            .apply => {
                const func_node = self.store.get(node.payload);
                if (func_node.tag != .sym) return expr_id;
                const op = self.store.interner.resolve(func_node.payload);
                const all = self.store.spanSliceConst(node.span_a);
                if (all.len < 1) return expr_id;
                const args = all[1..];

                // Snapshot AVANT toute mutation du pool
                const args_snapshot = try self.store.snapshotArgs(self.allocator, args);
                defer self.allocator.free(args_snapshot);

                const new_args = try self.allocator.alloc(Id, args.len);
                defer self.allocator.free(new_args);
                for (args_snapshot, 0..) |arg, i| {
                    new_args[i] = try self.simplifyStep(arg, changed);
                }

                                // ── Constant folding : (+ 2 3) → 5, (add 2 3) → 5, etc. ──
                if (args.len == 2) {
                    if (self.getIntLit(new_args[0])) |a| {
                        if (self.getIntLit(new_args[1])) |b| {
                            if (std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add")) {
                                changed.* = true;
                                return try self.store.int(a + b);
                            }
                            if (std.mem.eql(u8, op, "-") or std.mem.eql(u8, op, "sub")) {
                                changed.* = true;
                                return try self.store.int(a - b);
                            }
                            if (std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul")) {
                                changed.* = true;
                                return try self.store.int(a * b);
                            }
                            if ((std.mem.eql(u8, op, "/") or std.mem.eql(u8, op, "div")) and b != 0) {
                                changed.* = true;
                                return try self.store.int(@divTrunc(a, b));
                            }
                            if (std.mem.eql(u8, op, "^") and b >= 0 and b < 32) {
                                changed.* = true;
                                return try self.store.int(std.math.pow(i64, a, b));
                            }
                        }
                    }
                }

                // Règle : (* 1 x) → x  et  (* x 1) → x  et  (* x 0) → 0
                if ((std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul")) and args.len == 2) {
                    if (self.isIntLit(new_args[0], 1)) {
                        changed.* = true;
                        return new_args[1];
                    }
                    if (self.isIntLit(new_args[1], 1)) {
                        changed.* = true;
                        return new_args[0];
                    }
                    if (self.isIntLit(new_args[0], 0) or self.isIntLit(new_args[1], 0)) {
                        changed.* = true;
                        return try self.store.int(0);
                    }
                }

                // Règle fondamentale : (add (succ x) y) -> (succ (add x y))
                if ((std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add")) and args.len == 2) {
                    const arg0_node = self.store.get(new_args[0]);
                    if (arg0_node.tag == .apply) {
                        const succ_node = self.store.get(arg0_node.payload);
                        if (succ_node.tag == .sym) {
                            const succ_name = self.store.interner.resolve(succ_node.payload);
                            if (std.mem.eql(u8, succ_name, "succ") or std.mem.eql(u8, succ_name, "inc")) {
                                const inner_args = self.store.spanSliceConst(arg0_node.span_a);
                                if (inner_args.len >= 2) {
                                    changed.* = true;
                                    // Créer (add x y) où x est inner_args[1] et y est new_args[1]
                                    const add_sym = try self.store.sym("add");
                                    const inner_add = try self.store.apply(add_sym, &.{inner_args[1], new_args[1]});
                                    // Retourner (succ (add x y))
                                    // arg0_node.payload est DÉJÀ l'Id du nœud symbole "succ", on l'utilise directement !
                                    return try self.store.apply(arg0_node.payload, &.{inner_add});
                                }
                            }
                        }
                    }
                }

                // Règle : (+ x 0) -> x et (+ 0 x) -> x (gère "+" et "add", ainsi que le symbole "zero")
                if ((std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add")) and args.len == 2) {
                    const node0 = self.store.get(new_args[0]);
                    const node1 = self.store.get(new_args[1]);
                    const is_zero_0 = self.isIntLit(new_args[0], 0) or (node0.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(node0.payload), "zero"));
                    const is_zero_1 = self.isIntLit(new_args[1], 0) or (node1.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(node1.payload), "zero"));
                    
                    if (is_zero_0) {
                        changed.* = true;
                        return new_args[1];
                    }
                    if (is_zero_1) {
                        changed.* = true;
                        return new_args[0];
                    }



                    // Règle : (+ x x) → (* 2 x)
                    if (self.structuralEq(new_args[0], new_args[1])) {
                        changed.* = true;
                        const two = try self.store.int(2);
                        const mul_sym = try self.store.sym("*");
                        return try self.store.apply(mul_sym, &.{ two, new_args[0] });
                    }

                    // Factorisation : (+ (* a b) (* a c)) → (* a (+ b c))
                    if (self.asMul(new_args[0])) |m0| {
                        if (self.asMul(new_args[1])) |m1| {
                            var common: ?Id = null;
                            var other0: Id = undefined;
                            var other1: Id = undefined;

                            if (self.structuralEq(m0.a, m1.a)) {
                                common = m0.a; other0 = m0.b; other1 = m1.b;
                            } else if (self.structuralEq(m0.a, m1.b)) {
                                common = m0.a; other0 = m0.b; other1 = m1.a;
                            } else if (self.structuralEq(m0.b, m1.a)) {
                                common = m0.b; other0 = m0.a; other1 = m1.b;
                            } else if (self.structuralEq(m0.b, m1.b)) {
                                common = m0.b; other0 = m0.a; other1 = m1.a;
                            }

                            if (common) |c| {
                                changed.* = true;
                                const inner = try self.store.binop("+", other0, other1);
                                const mul_sym = try self.store.sym("*");
                                return try self.store.apply(mul_sym, &.{ c, inner });
                            }
                        }
                    }
                }

                // Règle : (succ zero) -> 1 ou (succ n) -> n + 1
                if ((std.mem.eql(u8, op, "succ") or std.mem.eql(u8, op, "inc")) and args.len == 1) {
                    const arg_node = self.store.get(new_args[0]);
                    const is_zero_sym = arg_node.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(arg_node.payload), "zero");
                    
                    // Vérifie la VALEUR réelle (0) via isIntLit, ou le symbole "zero"
                    if (self.isIntLit(new_args[0], 0) or is_zero_sym) {
                        changed.* = true;
                        return try self.store.int(1);
                    }
                    if (self.getIntLit(new_args[0])) |a| {
                        changed.* = true;
                        return try self.store.int(a + 1);
                    }
                }

                // Règle : (^ x 1) → x
                if (std.mem.eql(u8, op, "^") and args.len == 2) {
                    if (self.isIntLit(new_args[1], 1)) {
                        changed.* = true;
                        return new_args[0];
                    }
                    // (^ x 0) → 1
                    if (self.isIntLit(new_args[1], 0)) {
                        changed.* = true;
                        return try self.store.int(1);
                    }
                }

                // ═══ RÈGLES DE NÉGATION ═══
                // (- 0 X) → (* -1 X)    [négation unaire canonique]
                if (std.mem.eql(u8, op, "-") and args.len == 2) {
                    if (self.isIntLit(new_args[0], 0)) {
                        changed.* = true;
                        const m_one = try self.store.int(-1);
                        const mul_sym = try self.store.sym("*");
                        return try self.store.apply(mul_sym, &.{ m_one, new_args[1] });
                    }
                }

                // (+ A (* -1 B)) → (- A B)   [absorbe la négation dans la soustraction]
                if (std.mem.eql(u8, op, "+") and args.len == 2) {
                    if (self.isMulByLit(new_args[1], -1)) {
                        changed.* = true;
                        const minus_sym = try self.store.sym("-");
                        const inner = self.getMulInner(new_args[1]);
                        return try self.store.apply(minus_sym, &.{ new_args[0], inner });
                    }
                    if (self.isMulByLit(new_args[0], -1)) {
                        changed.* = true;
                        const minus_sym = try self.store.sym("-");
                        const inner = self.getMulInner(new_args[0]);
                        return try self.store.apply(minus_sym, &.{ new_args[1], inner });
                    }
                }

                // (- A (* -1 B)) → (+ A B)   [double négation dans la soustraction]
                if (std.mem.eql(u8, op, "-") and args.len == 2) {
                    if (self.isMulByLit(new_args[1], -1)) {
                        changed.* = true;
                        const plus_sym = try self.store.sym("+");
                        const inner = self.getMulInner(new_args[1]);
                        return try self.store.apply(plus_sym, &.{ new_args[0], inner });
                    }
                }

                // ═══ NÉGATION NICHÉE ═══
                // (- A (* B (* -1 C))) → (+ A (* B C))
                // et (- A (* B (* C -1))) → (+ A (* B C))
                // Cas général : si un argument de la soustraction contient un
                // facteur -1 quelque part, l'extraire et transformer en addition
                if (std.mem.eql(u8, op, "-") and args.len == 2) {
                    if (try self.extractNegOne(new_args[1])) |inner_expr| {
                        changed.* = true;
                        const plus_sym = try self.store.sym("+");
                        return try self.store.apply(plus_sym, &.{ new_args[0], inner_expr });
                    }
                }

                // Reconstruire l'apply avec les args simplifiés
                const func_sym = try self.store.sym(op);
                return try self.store.apply(func_sym, new_args);
            },

            else => return expr_id,
        }
    }

    /// Si expr contient un facteur -1 niché, retourne l'expression sans le -1.
    /// (* x (* -1 (sin x))) → (* x (sin x))
    /// (* -1 x) → x
    /// (* x -1) → x
    fn extractNegOne(self: *Math, expr_id: Id) !?Id {
        if (expr_id >= self.store.len()) return null;
        const node = self.store.get(expr_id);
        if (node.tag != .apply) return null;

        const fnode = self.store.get(node.payload);
        if (fnode.tag != .sym) return null;
        const op = self.store.interner.resolve(fnode.payload);
        if (!std.mem.eql(u8, op, "*")) return null;

        const args = self.store.spanSliceConst(node.span_a);
        if (args.len != 3) return null;

        // Cas 1 : (* -1 X) → X
        if (self.isIntLit(args[1], -1)) return args[2];
        // Cas 2 : (* X -1) → X
        if (self.isIntLit(args[2], -1)) return args[1];

        // Cas 3 : (* A (* -1 B)) → (* A B)  — le -1 est niché dans le second
        const sub_node = self.store.get(args[2]);
        if (sub_node.tag == .apply) {
            const sub_fnode = self.store.get(sub_node.payload);
            if (sub_fnode.tag == .sym) {
                const sub_op = self.store.interner.resolve(sub_fnode.payload);
                if (std.mem.eql(u8, sub_op, "*")) {
                    const sub_args = self.store.spanSliceConst(sub_node.span_a);
                    if (sub_args.len == 3) {
                        if (self.isIntLit(sub_args[1], -1)) {
                            // (* A (* -1 B)) → (* A B)
                            const mul_sym = try self.store.sym("*");
                            return try self.store.apply(mul_sym, &.{ args[1], sub_args[2] });
                        }
                        if (self.isIntLit(sub_args[2], -1)) {
                            // (* A (* B -1)) → (* A B)
                            const mul_sym = try self.store.sym("*");
                            return try self.store.apply(mul_sym, &.{ args[1], sub_args[1] });
                        }
                    }
                }
            }
        }

        // Cas 4 : symétrique — le -1 est niché dans le PREMIER argument
        const first_node = self.store.get(args[1]);
        if (first_node.tag == .apply) {
            const first_fnode = self.store.get(first_node.payload);
            if (first_fnode.tag == .sym) {
                const first_op = self.store.interner.resolve(first_fnode.payload);
                if (std.mem.eql(u8, first_op, "*")) {
                    const first_args = self.store.spanSliceConst(first_node.span_a);
                    if (first_args.len == 3) {
                        if (self.isIntLit(first_args[1], -1)) {
                            // ((* -1 A) B) → (* A B)
                            const mul_sym = try self.store.sym("*");
                            return try self.store.apply(mul_sym, &.{ first_args[2], args[2] });
                        }
                        if (self.isIntLit(first_args[2], -1)) {
                            // ((* A -1) B) → (* A B)
                            const mul_sym = try self.store.sym("*");
                            return try self.store.apply(mul_sym, &.{ first_args[1], args[2] });
                        }
                    }
                }
            }
        }

        return null;
    }

    /// Si `id` est `(* A B)`, retourne les deux facteurs. Sinon null.
    ///
    /// Note : un nœud `apply` a `span_a = [func, arg1, arg2]` — la
    /// fonction est incluse dans le span. On la saute via `all[1..]`.
    fn asMul(self: *Math, id: Id) ?struct { a: Id, b: Id } {
        if (id >= self.store.len()) return null;
        const node = self.store.get(id);
        if (node.tag != .apply) return null;
        const fnode = self.store.get(node.payload);
        if (fnode.tag != .sym) return null;
        const op = self.store.interner.resolve(fnode.payload);
        if (!std.mem.eql(u8, op, "*")) return null;
        const all = self.store.spanSliceConst(node.span_a);
        if (all.len != 3) return null; // [func, a, b]
        return .{ .a = all[1], .b = all[2] };
    }

    fn isMulByLit(self: *Math, id: Id, val: i64) bool {
        const node = self.store.get(id);
        if (node.tag != .apply) return false;
        const fnode = self.store.get(node.payload);
        if (fnode.tag != .sym) return false;
        const op = self.store.interner.resolve(fnode.payload);
        if (!std.mem.eql(u8, op, "*")) return false;
        const args = self.store.spanSliceConst(node.span_a);
        if (args.len != 3) return false;
        return self.isIntLit(args[1], val) or self.isIntLit(args[2], val);
    }

    fn getMulInner(self: *Math, id: Id) Id {
        const node = self.store.get(id);
        const args = self.store.spanSliceConst(node.span_a);
        if (args.len == 3) {
            if (self.isIntLit(args[1], -1)) return args[2];
            if (self.isIntLit(args[2], -1)) return args[1];
        }
        return id;
    }

    fn isIntLit(self: *Math, id: Id, val: i64) bool {
        const node = self.store.get(id);
        if (node.tag != .lit) return false;
        const lit = self.store.lits.items[node.aux];
        return switch (lit) {
            .int => |v| v == val,
            else => false,
        };
    }

    // Helper :
    fn getIntLit(self: *Math, id: Id) ?i64 {
        const node = self.store.get(id);
        if (node.tag != .lit) return null;
        return switch (self.store.lits.items[node.aux]) {
            .int => |v| v,
            else => null,
        };
    }

    /// Compare sym("true"/"false") a lit(.boolean) comme egaux.
    /// `a` doit etre le sym, `b` le lit. Retourne false sinon.
    fn boolSymLitEq(self: *Math, a: expr.Node, b: expr.Node) bool {
        if (a.tag != .sym or b.tag != .lit) return false;
        const name = self.store.interner.resolve(a.payload);
        const lit = self.store.lits.items[b.aux];
        if (lit != .boolean) return false;
        if (std.mem.eql(u8, name, "true")) return lit.boolean == true;
        if (std.mem.eql(u8, name, "false")) return lit.boolean == false;
        return false;
    }

    pub fn structuralEq(self: *Math, a: Id, b: Id) bool {
        if (a == b) return true;
        const na = self.store.get(a);
        const nb = self.store.get(b);
        if (na.tag != nb.tag) {
            // Normalisation bool : l'engine retourne sym("true"/"false")
            // quand le parser du test produit lit(.boolean=true/false).
            // Les deux designent la meme valeur.
            return self.boolSymLitEq(na, nb) or self.boolSymLitEq(nb, na);
        }
        switch (na.tag) {
            .lit => {
                const la = self.store.lits.items[na.aux];
                const lb = self.store.lits.items[nb.aux];
                return la.eql(lb);
            },
            .sym => {
                if (na.payload == nb.payload) return true;
                const sa = self.store.interner.resolve(na.payload);
                const sb = self.store.interner.resolve(nb.payload);
                const da = std.mem.lastIndexOfScalar(u8, sa, '.');
                const db = std.mem.lastIndexOfScalar(u8, sb, '.');
                if (da != null and db != null) return false;
                if (da == null and db == null) return false;
                const la = if (da) |d| sa[d + 1 ..] else sa;
                const lb = if (db) |d| sb[d + 1 ..] else sb;
                return std.mem.eql(u8, la, lb);
            },
            .apply => {
                //  Le span_a contient [func, args...] — tout est comparé récursivement
                const sa = self.store.spanSliceConst(na.span_a);
                const sb = self.store.spanSliceConst(nb.span_a);
                if (sa.len != sb.len) return false;
                for (sa, sb) |ca, cb| {
                    if (!self.structuralEq(ca, cb)) return false;
                }
                return true;
            },
            else => return false,
        }
    }

    fn normalizeUnicode(self: *Math, input: []const u8) ![]u8 {
        var buf = try self.allocator.alloc(u8, input.len * 2);
        var pos: usize = 0;
        var i: usize = 0;
        while (i < input.len and pos < buf.len - 4) {
            if (i + 1 < input.len and input[i] == 0xc2) {
                const c2 = input[i + 1];
                if (c2 == 0xb2) {
                    buf[pos] = '^';
                    buf[pos + 1] = '2';
                    pos += 2;
                    i += 2;
                    continue;
                }
                if (c2 == 0xb3) {
                    buf[pos] = '^';
                    buf[pos + 1] = '3';
                    pos += 2;
                    i += 2;
                    continue;
                }
                if (c2 == 0xb9) {
                    buf[pos] = '^';
                    buf[pos + 1] = '1';
                    pos += 2;
                    i += 2;
                    continue;
                }
                if (c2 == 0xb0) {
                    buf[pos] = '^';
                    buf[pos + 1] = '0';
                    pos += 2;
                    i += 2;
                    continue;
                }
            }
            if (i + 2 < input.len and input[i] == 0xe2 and input[i + 1] == 0x81) {
                const c3 = input[i + 2];
                if (c3 == 0xb0) {
                    buf[pos] = '^';
                    buf[pos + 1] = '0';
                    pos += 2;
                    i += 3;
                    continue;
                }
                if (c3 >= 0xb4 and c3 <= 0xb9) {
                    buf[pos] = '^';
                    buf[pos + 1] = '0' + (c3 - 0xb0);
                    pos += 2;
                    i += 3;
                    continue;
                }
            }
            buf[pos] = input[i];
            pos += 1;
            i += 1;
        }
        return self.allocator.realloc(buf, pos);
    }

    /// Convertit un AST (Id) en notation infix normalisée pour deriveStr
    fn idToInfix(self: *Math, id: Id) ![]u8 {
        const node = self.store.get(id);
        const pool = self.store.pool.items;
        switch (node.tag) {
            .lit => {
                const lit = self.store.lits.items[node.aux];
                switch (lit) {
                    .int => |v| return std.fmt.allocPrint(self.allocator, "{d}", .{v}),
                    .float => |v| return std.fmt.allocPrint(self.allocator, "{d}", .{v}),
                    else => return self.allocator.dupe(u8, "0"),
                }
            },
            .sym => return self.allocator.dupe(u8, self.store.interner.resolve(node.payload)),
            .apply => {
                const func_node = self.store.get(node.payload);
                if (func_node.tag != .sym) return self.allocator.dupe(u8, "?");
                const op = self.store.interner.resolve(func_node.payload);
                const raw = node.span_a.slice(pool);
                if (raw.len == 3) {
                    const args = raw[1..];
                    const lhs = try self.idToInfix(args[0]);
                    defer self.allocator.free(lhs);
                    const rhs = try self.idToInfix(args[1]);
                    defer self.allocator.free(rhs);
                    // Mapper les noms internes vers infix
                    const infix_op = blk: {
                        if (std.mem.eql(u8, op, "add") or std.mem.eql(u8, op, "+")) break :blk "+";
                        if (std.mem.eql(u8, op, "sub") or std.mem.eql(u8, op, "-")) break :blk "-";
                        if (std.mem.eql(u8, op, "mul") or std.mem.eql(u8, op, "*")) break :blk "*";
                        if (std.mem.eql(u8, op, "div") or std.mem.eql(u8, op, "/")) break :blk "/";
                        if (std.mem.eql(u8, op, "pow") or std.mem.eql(u8, op, "^")) break :blk "^";
                        break :blk op;
                    };
                    return std.fmt.allocPrint(self.allocator, "{s}{s}{s}", .{ lhs, infix_op, rhs });
                }
                if (raw.len == 2) {
                    const args = raw[1..];
                    const arg = try self.idToInfix(args[0]);
                    defer self.allocator.free(arg);
                    return std.fmt.allocPrint(self.allocator, "{s}({s})", .{ op, arg });
                }
                return self.allocator.dupe(u8, "?");
            },
            else => return self.allocator.dupe(u8, "?"),
        }
    }

    pub fn deriveStr(self: *Math, input: []const u8, v: []const u8) ![]u8 {
        const trimmed = std.mem.trim(u8, input, " ");
        if (trimmed.len == 0) return self.allocator.dupe(u8, "0");

        // Constante numérique
        if (std.fmt.parseInt(i64, trimmed, 10)) |_| {
            return self.allocator.dupe(u8, "0");
        } else |_| {}

        // Variable ou symbole simple
        var all_alpha = true;
        for (trimmed) |ch| {
            if (!std.ascii.isAlphabetic(ch) and ch != '_') {
                all_alpha = false;
                break;
            }
        }
        if (all_alpha and trimmed.len > 0) {
            if (std.mem.eql(u8, trimmed, v)) return self.allocator.dupe(u8, "1");
            return self.allocator.dupe(u8, "0");
        }

        // Parenthèses
        if (trimmed[0] == '(' and trimmed[trimmed.len - 1] == ')') {
            return self.deriveStr(trimmed[1 .. trimmed.len - 1], v);
        }

        // Trouver opérateur principal
        var depth: i32 = 0;
        var last_add: ?usize = null;
        var last_add_op: u8 = '+';
        var last_mul: ?usize = null;
        var last_div: ?usize = null;
        var last_pow: ?usize = null;
        for (trimmed, 0..) |ch, idx| {
            switch (ch) {
                '(' => depth += 1,
                ')' => depth -= 1,
                '+' => if (depth == 0 and idx > 0) {
                    last_add = idx;
                    last_add_op = '+';
                },
                '-' => if (depth == 0 and idx > 0 and trimmed[idx - 1] != '(' and trimmed[idx - 1] != ',') {
                    last_add = idx;
                    last_add_op = '-';
                },
                '*' => if (depth == 0 and idx > 0) {
                    last_mul = idx;
                },
                '/' => if (depth == 0 and idx > 0) {
                    last_div = idx;
                },
                '^' => if (depth == 0 and idx > 0) {
                    last_pow = idx;
                },
                else => {},
            }
        }

        // + ou -
        if (last_add) |idx| {
            const lhs = std.mem.trim(u8, trimmed[0..idx], " ");
            const rhs = std.mem.trim(u8, trimmed[idx + 1 ..], " ");
            const dl = try self.deriveStr(lhs, v);
            defer self.allocator.free(dl);
            const dr = try self.deriveStr(rhs, v);
            defer self.allocator.free(dr);
            if (std.mem.eql(u8, dl, "0") and std.mem.eql(u8, dr, "0")) return self.allocator.dupe(u8, "0");
            if (std.mem.eql(u8, dl, "0")) {
                if (last_add_op == '-') return std.fmt.allocPrint(self.allocator, "0 - {s}", .{dr});
                return self.allocator.dupe(u8, dr);
            }
            if (std.mem.eql(u8, dr, "0")) return self.allocator.dupe(u8, dl);
            return std.fmt.allocPrint(self.allocator, "{s} {c} {s}", .{ dl, last_add_op, dr });
        }

        // *
        if (last_mul) |idx| {
            const lhs = std.mem.trim(u8, trimmed[0..idx], " ");
            const rhs = std.mem.trim(u8, trimmed[idx + 1 ..], " ");
            const dl = try self.deriveStr(lhs, v);
            defer self.allocator.free(dl);
            const dr = try self.deriveStr(rhs, v);
            defer self.allocator.free(dr);
            const dl_zero = std.mem.eql(u8, dl, "0");
            const dr_zero = std.mem.eql(u8, dr, "0");
            const dl_one = std.mem.eql(u8, dl, "1");
            const dr_one = std.mem.eql(u8, dr, "1");
            if (dl_zero and dr_zero) return self.allocator.dupe(u8, "0");
            if (dl_zero) {
                if (dr_one) return self.allocator.dupe(u8, lhs);
                return std.fmt.allocPrint(self.allocator, "{s} * {s}", .{ lhs, dr });
            }
            if (dr_zero) {
                if (dl_one) return self.allocator.dupe(u8, rhs);
                return std.fmt.allocPrint(self.allocator, "{s} * {s}", .{ dl, rhs });
            }
            var left: []u8 = undefined;
            if (dl_one) {
                left = try self.allocator.dupe(u8, rhs);
            } else {
                left = try std.fmt.allocPrint(self.allocator, "{s} * {s}", .{ dl, rhs });
            }
            defer self.allocator.free(left);
            var right: []u8 = undefined;
            if (dr_one) {
                right = try self.allocator.dupe(u8, lhs);
            } else {
                right = try std.fmt.allocPrint(self.allocator, "{s} * {s}", .{ lhs, dr });
            }
            defer self.allocator.free(right);
            return std.fmt.allocPrint(self.allocator, "{s} + {s}", .{ left, right });
        }

        // /
        if (last_div) |idx| {
            const lhs = std.mem.trim(u8, trimmed[0..idx], " ");
            const rhs = std.mem.trim(u8, trimmed[idx + 1 ..], " ");
            const dl = try self.deriveStr(lhs, v);
            defer self.allocator.free(dl);
            const dr = try self.deriveStr(rhs, v);
            defer self.allocator.free(dr);
            if (std.mem.eql(u8, dr, "0")) {
                if (std.mem.eql(u8, dl, "0")) return self.allocator.dupe(u8, "0");
                return std.fmt.allocPrint(self.allocator, "({s}) / {s}", .{ dl, rhs });
            }
            return std.fmt.allocPrint(self.allocator, "(({s}) * {s} - ({s}) * ({s})) / ({s}) ^ 2", .{ dl, rhs, lhs, dr, rhs });
        }

        // ^
        if (last_pow) |idx| {
            const base = std.mem.trim(u8, trimmed[0..idx], " ");
            const exp_str = std.mem.trim(u8, trimmed[idx + 1 ..], " ");
            if (std.fmt.parseInt(i64, exp_str, 10)) |n| {
                if (std.mem.eql(u8, base, v)) {
                    if (n == 2) return std.fmt.allocPrint(self.allocator, "{d} * {s}", .{ n, base });
                    return std.fmt.allocPrint(self.allocator, "{d} * {s} ^ {d}", .{ n, base, n - 1 });
                }
            } else |_| {}
            return self.allocator.dupe(u8, "0");
        }

        return self.allocator.dupe(u8, "0");
    }

    // ─── Intégration ───

    pub fn integrate(self: *Math, expr_str: []const u8, variable: []const u8) ![]u8 {
        const id = try self.bridge.importExpr(expr_str);
        {
            const s = try expr.toString(self.store, id, self.allocator);
            defer self.allocator.free(s);
            platform.dbg("[integrate] parsed '{s}' → {s}\n", .{ expr_str, s });
        }
        const var_id = try self.store.sym(variable);
        const result = try self.integrateExpr(id, var_id);
        const str = try expr.toStringInfix(self.store, result, self.allocator);
        defer self.allocator.free(str);
        return try std.fmt.allocPrint(self.allocator, "{s} + C", .{str});
    }

    fn integrateExpr(self: *Math, expr_id: Id, variable: Id) !Id {
        const node = self.store.get(expr_id);
        platform.dbg("[integrateExpr] tag={s}\n", .{@tagName(node.tag)});
        switch (node.tag) {
            .lit => {
                const lit = self.store.lits.items[node.aux];
                if (lit == .int) {
                    // ∫ a dx = a*x — récupérer le Sym via le nœud
                    const var_node = self.store.get(variable);
                    const var_sym = var_node.payload;
                    const x = try self.store.symId(var_sym);
                    return self.store.binop("*", expr_id, x);
                }
                return self.store.int(0);
            },
            .sym => {
                const var_node = self.store.get(variable);
                const var_sym = var_node.payload; // Le Sym du nœud
                if (std.mem.eql(u8, self.store.interner.resolve(node.payload), self.store.interner.resolve(var_sym))) {
                    // ∫ x dx = x^2/2
                    const two = try self.store.int(2);
                    const x_sq = try self.store.binop("^", expr_id, two);
                    return self.store.binop("/", x_sq, two);
                }
                return self.store.binop("*", expr_id, try self.store.sym(self.store.interner.resolve(var_sym)));
            },
            .apply => {
                const p = self.store.pool.items;
                const raw = node.span_a.slice(p);
                // span_a = [func_id, arg1, arg2, ...] — on saute le func
                if (raw.len < 2) return self.store.int(0);
                const args = raw[1..];
                const op_node = self.store.get(node.payload);
                if (op_node.tag != .sym) return self.store.int(0);
                const op = self.store.interner.resolve(op_node.payload);
                if (std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add")) {
                    var result: Id = 0;
                    for (args) |arg| {
                        const integ = try self.integrateExpr(arg, variable);
                        if (result == 0) {
                            result = integ;
                        } else result = try self.store.binop("+", result, integ);
                    }
                    return result;
                }
                if (std.mem.eql(u8, op, "-") or std.mem.eql(u8, op, "sub")) {
                    if (args.len < 2) return self.store.int(0);
                    const in1 = try self.integrateExpr(args[0], variable);
                    const in2 = try self.integrateExpr(args[1], variable);
                    return self.store.binop("-", in1, in2);
                }
                if (std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul")) {
                    // Version simplifiée : si un facteur est constant, on l'intègre avec l'autre
                    // Sinon, on retourne 0.
                    if (args.len < 2) return self.store.int(0);
                    const a_node = self.store.get(args[0]);
                    const b_node = self.store.get(args[1]);
                    if (a_node.tag == .lit and b_node.tag == .lit) {
                        return self.store.binop("*", args[0], args[1]);
                    }
                    // Si a est constant
                    if (a_node.tag == .lit) {
                        const integ_b = try self.integrateExpr(args[1], variable);
                        return self.store.binop("*", args[0], integ_b);
                    }
                    if (b_node.tag == .lit) {
                        const integ_a = try self.integrateExpr(args[0], variable);
                        return self.store.binop("*", integ_a, args[1]);
                    }
                    // Cas x^n
                    if (a_node.tag == .sym) {
                        const name_a = self.store.interner.resolve(a_node.payload);
                        if (std.mem.eql(u8, name_a, self.store.interner.resolve(variable))) {
                            // ∫ x * f(x) dx
                        }
                    }
                    return self.store.int(0);
                }
                if (std.mem.eql(u8, op, "^")) {
                    if (args.len < 2) return self.store.int(0);
                    const base = args[0];
                    const exp = args[1];
                    const exp_node = self.store.get(exp);
                    if (exp_node.tag == .lit) {
                        const lit = self.store.lits.items[exp_node.aux];
                        if (lit == .int) {
                            const n = lit.int;
                            if (n == -1) {
                                // ∫ x^{-1} dx = ln(x)
                                return self.store.sym("ln");
                            }
                            const new_n = try self.store.int(n + 1);
                            const new_pow = try self.store.binop("^", base, new_n);
                            return self.store.binop("/", new_pow, new_n);
                        }
                    }
                    return self.store.int(0);
                }
                return self.store.int(0);
            },
            else => return self.store.int(0),
        }
    }

    // ─── Résolution d'équations ───

    pub fn solve(self: *Math, input: []const u8, varname: []const u8) ![]u8 {
        const id = blk: {
            if (self.parser.parseSExpr(input)) |parsed| break :blk parsed else |_| {}
            break :blk try self.bridge.importExpr(input);
        };
        var buf: std.ArrayListUnmanaged(u8) = .{};
        errdefer buf.deinit(self.allocator);
        var a: i64 = 0;
        var b: i64 = 0;
        var constant: i64 = 0;
        self.collectCoeffs(id, varname, &a, &b, &constant);
        if (a == 0 and b == 0) {
            if (constant == 0) {
                try buf.appendSlice(self.allocator, "tout x (identite)");
            } else {
                try buf.appendSlice(self.allocator, "aucune solution");
            }
        } else if (a == 0) {
            const num = -constant;
            const den = b;
            if (@rem(num, den) == 0) {
                var tmp: [64]u8 = undefined;
                const s = std.fmt.bufPrint(&tmp, "{s} = {d}", .{ varname, @divTrunc(num, den) }) catch "?";
                try buf.appendSlice(self.allocator, s);
            } else {
                var tmp: [64]u8 = undefined;
                const s = std.fmt.bufPrint(&tmp, "{s} = {d}/{d}", .{ varname, num, den }) catch "?";
                try buf.appendSlice(self.allocator, s);
            }
        } else {
            const disc = b * b - 4 * a * constant;
            if (disc < 0) {
                try buf.appendSlice(self.allocator, "aucune solution reelle (discriminant < 0)");
            } else if (disc == 0) {
                const num = -b;
                const den = 2 * a;
                var tmp: [64]u8 = undefined;
                if (@rem(num, den) == 0) {
                    const s = std.fmt.bufPrint(&tmp, "{s} = {d} (racine double)", .{ varname, @divTrunc(num, den) }) catch "?";
                    try buf.appendSlice(self.allocator, s);
                } else {
                    const s = std.fmt.bufPrint(&tmp, "{s} = {d}/{d} (racine double)", .{ varname, num, den }) catch "?";
                    try buf.appendSlice(self.allocator, s);
                }
            } else {
                const sqrt_disc = intSqrt(disc);
                var tmp: [128]u8 = undefined;
                if (sqrt_disc * sqrt_disc == disc) {
                    const x1_num = -b + sqrt_disc;
                    const x2_num = -b - sqrt_disc;
                    const den = 2 * a;
                    if (@rem(x1_num, den) == 0 and @rem(x2_num, den) == 0) {
                        const s = std.fmt.bufPrint(&tmp, "{s} = {d}  ou  {s} = {d}", .{ varname, @divTrunc(x1_num, den), varname, @divTrunc(x2_num, den) }) catch "?";
                        try buf.appendSlice(self.allocator, s);
                    } else {
                        const s = std.fmt.bufPrint(&tmp, "{s} = ({d}+sqrt({d}))/{d}  ou  {s} = ({d}-sqrt({d}))/{d}", .{ varname, -b, disc, den, varname, -b, disc, den }) catch "?";
                        try buf.appendSlice(self.allocator, s);
                    }
                } else {
                    const s = std.fmt.bufPrint(&tmp, "{s} = ({d}+sqrt({d}))/{d}  ou  {s} = ({d}-sqrt({d}))/{d}", .{ varname, -b, disc, 2 * a, varname, -b, disc, 2 * a }) catch "?";
                    try buf.appendSlice(self.allocator, s);
                }
            }
        }
        return buf.toOwnedSlice(self.allocator);
    }

    fn collectCoeffs(self: *Math, id: Id, v: []const u8, a: *i64, b: *i64, c: *i64) void {
        if (id >= self.store.len()) return;
        const node = self.store.get(id);
        switch (node.tag) {
            .lit => {
                const l = self.store.lits.items[node.aux];
                switch (l) {
                    .int => |val| c.* += val,
                    else => {},
                }
            },
            .sym => {
                const name = self.store.interner.resolve(node.payload);
                if (std.mem.eql(u8, name, v)) b.* += 1;
            },
            .apply => {
                const func_node = self.store.get(node.payload);
                if (func_node.tag != .sym) return;
                const op = self.store.interner.resolve(func_node.payload);
                const raw = node.span_a.slice(self.store.pool.items);
                if (raw.len < 3) return; // func + au moins 2 args
                const args = raw[1..]; // skip func
                if (args.len != 2) return; // binaire pour l'instant
                if (std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add")) {
                    self.collectCoeffs(args[0], v, a, b, c);
                    self.collectCoeffs(args[1], v, a, b, c);
                } else if (std.mem.eql(u8, op, "-") or std.mem.eql(u8, op, "sub")) {
                    self.collectCoeffs(args[0], v, a, b, c);
                    var a2: i64 = 0;
                    var b2: i64 = 0;
                    var c2: i64 = 0;
                    self.collectCoeffs(args[1], v, &a2, &b2, &c2);
                    a.* -= a2;
                    b.* -= b2;
                    c.* -= c2;
                } else if (std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul")) {
                    const n0 = self.store.get(args[0]);
                    const n1 = self.store.get(args[1]);
                    if (n0.tag == .lit and n1.tag == .sym) {
                        const k = self.store.lits.items[n0.aux];
                        const name = self.store.interner.resolve(n1.payload);
                        if (std.mem.eql(u8, name, v)) {
                            switch (k) {
                                .int => |val| b.* += val,
                                else => {},
                            }
                        } else {
                            switch (k) {
                                .int => |val| c.* += val,
                                else => {},
                            }
                        }
                    } else if (n1.tag == .lit and n0.tag == .sym) {
                        const k = self.store.lits.items[n1.aux];
                        const name = self.store.interner.resolve(n0.payload);
                        if (std.mem.eql(u8, name, v)) {
                            switch (k) {
                                .int => |val| b.* += val,
                                else => {},
                            }
                        }
                    } else if (n0.tag == .lit) {
                        const k = self.store.lits.items[n0.aux];
                        var sa: i64 = 0;
                        var sb: i64 = 0;
                        var sc: i64 = 0;
                        self.collectCoeffs(args[1], v, &sa, &sb, &sc);
                        switch (k) {
                            .int => |val| {
                                a.* += sa * val;
                                b.* += sb * val;
                                c.* += sc * val;
                            },
                            else => {},
                        }
                    }
                } else if (std.mem.eql(u8, op, "^")) {
                    const base = self.store.get(args[0]);
                    const exp_node = self.store.get(args[1]);
                    if (base.tag == .sym and exp_node.tag == .lit) {
                        const name = self.store.interner.resolve(base.payload);
                        if (std.mem.eql(u8, name, v)) {
                            const e = self.store.lits.items[exp_node.aux];
                            switch (e) {
                                .int => |val| {
                                    if (val == 2) a.* += 1 else if (val == 1) b.* += 1 else if (val == 0) c.* += 1;
                                },
                                else => {},
                            }
                        }
                    }
                }
            },
            else => {},
        }
    }

    fn intSqrt(n: i64) i64 {
        if (n <= 0) return 0;
        var x: i64 = 1;
        while (x * x <= n) : (x += 1) {}
        return x - 1;
    }

    // ─── Expansion ───

    pub fn expand(self: *Math, input: []const u8) ![]u8 {
        const id = blk: {
            if (self.parser.parseSExpr(input)) |parsed| break :blk parsed else |_| {}
            break :blk try self.bridge.importExpr(input);
        };
        const expanded = try self.expandExpr(id);
        const simplified = try self.simplifyMath(expanded);
        return expr.toString(self.store, simplified, self.allocator);
    }

    pub fn simplify(self: *Math, input: []const u8) ![]u8 {
        platform.dbg("[core math SIMPLIFY] kb.rules.len = {d}\n", .{self.kb.rules.items.len});
        const id = try self.bridge.importExpr(input);
        const simplified = try self.simplifyMath(id);
        return expr.toString(self.store, simplified, self.allocator);
    }

    /// Simplification mathématique basique pour expressions développées
    pub fn simplifyMath(self: *Math, id: Id) !Id {
        if (id >= self.store.len()) return id;
        const node = self.store.get(id);
        switch (node.tag) {
            .lit, .sym => return id,
            .apply => {
                const func_node = self.store.get(node.payload);
                if (func_node.tag != .sym) return id;
                const op = self.store.interner.resolve(func_node.payload);
                const p = self.store.pool.items;
                const raw = node.span_a.slice(p);
                if (raw.len != 3) return id; // func + 2 args
                const args = raw[1..]; // skip func

                const left = try self.simplifyMath(args[0]);
                const right = try self.simplifyMath(args[1]);

                const li = getIntFromId(self.store, left);
                const ri = getIntFromId(self.store, right);

                // Vérification directe de 0 et 1
                const left_is_zero = blk: {
                    if (left >= self.store.len()) break :blk false;
                    const nd = self.store.get(left);
                    if (nd.tag != .lit) break :blk false;
                    if (nd.aux >= self.store.lits.items.len) break :blk false;
                    const lit = self.store.lits.items[nd.aux];
                    break :blk (lit == .int and lit.int == 0);
                };
                const right_is_zero = blk: {
                    if (right >= self.store.len()) break :blk false;
                    const nd = self.store.get(right);
                    if (nd.tag != .lit) break :blk false;
                    if (nd.aux >= self.store.lits.items.len) break :blk false;
                    const lit = self.store.lits.items[nd.aux];
                    break :blk (lit == .int and lit.int == 0);
                };
                const left_is_one = blk: {
                    if (left >= self.store.len()) break :blk false;
                    const nd = self.store.get(left);
                    if (nd.tag != .lit) break :blk false;
                    if (nd.aux >= self.store.lits.items.len) break :blk false;
                    const lit = self.store.lits.items[nd.aux];
                    break :blk (lit == .int and lit.int == 1);
                };
                const right_is_one = blk: {
                    if (right >= self.store.len()) break :blk false;
                    const nd = self.store.get(right);
                    if (nd.tag != .lit) break :blk false;
                    if (nd.aux >= self.store.lits.items.len) break :blk false;
                    const lit = self.store.lits.items[nd.aux];
                    break :blk (lit == .int and lit.int == 1);
                };


                // Normalisation des opérateurs
                const op_norm = blk: {
                    if (std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add")) break :blk "+";
                    if (std.mem.eql(u8, op, "-") or std.mem.eql(u8, op, "sub")) break :blk "-";
                    if (std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul")) break :blk "*";
                    if (std.mem.eql(u8, op, "/") or std.mem.eql(u8, op, "div")) break :blk "/";
                    if (std.mem.eql(u8, op, "^") or std.mem.eql(u8, op, "pow")) break :blk "^";
                    break :blk op;
                };

                if (std.mem.eql(u8, op_norm, "+")) {
                    if (left_is_zero) return right;
                    if (right_is_zero) return left;
                    if (li != null and ri != null) return self.store.int(li.? + ri.?);
                    return self.store.binop("+", left, right);
                }

                if (std.mem.eql(u8, op_norm, "*")) {
                    if (left_is_zero or right_is_zero) return self.store.int(0);
                    if (left_is_one) return right;
                    if (right_is_one) return left;
                    if (li != null and ri != null) return self.store.int(li.? * ri.?);
                    return self.store.binop("*", left, right);
                }

                if (std.mem.eql(u8, op, "^")) {
                    if (li != null and ri != null) {
                        const base = li.?;
                        const exp = ri.?;
                        if (exp >= 0 and exp <= 20) {
                            var acc: i64 = 1;
                            var k: i64 = 0;
                            while (k < exp) : (k += 1) acc *= base;
                            return self.store.int(acc);
                        }
                    }
                    return self.store.binop("^", left, right);
                }

                return self.store.binop(op, left, right);
            },
            else => return id,
        }
    }

    fn expandExpr(self: *Math, id: Id) !Id {
        if (id >= self.store.len()) return id;
        const node = self.store.get(id);
        if (node.tag != .apply) return id;
        const func_node = self.store.get(node.payload);
        if (func_node.tag != .sym) return id;
        const op = self.store.interner.resolve(func_node.payload);
        const raw = node.span_a.slice(self.store.pool.items);
        if (raw.len != 3) return id; // func + 2 args
        const args = raw[1..];
        const a0 = args[0];
        const a1 = args[1];
        if (std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul")) {
            const left = try self.expandExpr(a0);
            const right = try self.expandExpr(a1);
            if (left < self.store.len()) {
                const ln = self.store.get(left);
                if (ln.tag == .apply) {
                    const lf = self.store.get(ln.payload);
                    if (lf.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(lf.payload), "+")) {
                        const la_raw = ln.span_a.slice(self.store.pool.items);
                        if (la_raw.len >= 3) { // func + au moins 2 args
                            const la = la_raw[1..]; // skip func
                            const la0 = la[0];
                            const la1 = la[1];
                            if (right < self.store.len()) {
                                const rn = self.store.get(right);
                                if (rn.tag == .apply) {
                                    const rf = self.store.get(rn.payload);
                                    if (rf.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(rf.payload), "+")) {
                                        const ra_raw = rn.span_a.slice(self.store.pool.items);
                                        if (ra_raw.len >= 3) {
                                            const ra = ra_raw[1..];
                                            const ra0 = ra[0];
                                            const ra1 = ra[1];
                                            const ac = try self.store.binop("*", la0, ra0);
                                            const ad = try self.store.binop("*", la0, ra1);
                                            const bc = try self.store.binop("*", la1, ra0);
                                            const bd = try self.store.binop("*", la1, ra1);
                                            const t1 = try self.store.binop("+", ac, ad);
                                            const t2 = try self.store.binop("+", bc, bd);
                                            return self.store.binop("+", t1, t2);
                                        }
                                    }
                                }
                            }
                            const t1 = try self.store.binop("*", la0, right);
                            const t2 = try self.store.binop("*", la1, right);
                            return self.store.binop("+", t1, t2);
                        }
                    }
                }
            }
            if (right < self.store.len()) {
                const rn = self.store.get(right);
                if (rn.tag == .apply) {
                    const rf = self.store.get(rn.payload);
                    if (rf.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(rf.payload), "+")) {
                        const ra_raw = rn.span_a.slice(self.store.pool.items);
                        if (ra_raw.len >= 3) {
                            const ra = ra_raw[1..];
                            const ra0 = ra[0];
                            const ra1 = ra[1];
                            const t1 = try self.store.binop("*", left, ra0);
                            const t2 = try self.store.binop("*", left, ra1);
                            return self.store.binop("+", t1, t2);
                        }
                    }
                }
            }
            return self.store.binop("*", left, right);
        }
        if (std.mem.eql(u8, op, "^")) {
            const base_node = self.store.get(a0);
            const exp_node = self.store.get(a1);
            if (exp_node.tag == .lit and base_node.tag == .apply) {
                const e = self.store.lits.items[exp_node.aux];
                switch (e) {
                    .int => |val| {
                        if (val >= 2 and val <= 12) {
                            const bf = self.store.get(base_node.payload);
                            if (bf.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(bf.payload), "+")) {
                                const ba_raw = base_node.span_a.slice(self.store.pool.items);
                                if (ba_raw.len >= 3) {
                                    const ba = ba_raw[1..];
                                    const ba0 = ba[0];
                                    const ba1 = ba[1];
                                    // Développement binomial direct: Σ C(n,k) * a^(n-k) * b^k
                                    const n = @as(usize, @intCast(val));
                                    // Coefficients binomiaux C(n,k)
                                    var coeffs: [13]i64 = undefined;
                                    coeffs[0] = 1;
                                    for (1..n + 1) |k| {
                                        coeffs[k] = @divExact(coeffs[k - 1] * @as(i64, @intCast(n - k + 1)), @as(i64, @intCast(k)));
                                    }
                                    // Construire la somme terme par terme
                                    var result: ?Id = null;
                                    for (0..n + 1) |k| {
                                        const c = coeffs[k];
                                        const exp_a = n - k;
                                        const exp_b = k;
                                        // Construire coeff * a^exp_a * b^exp_b
                                        var term: Id = undefined;
                                        if (exp_a == 0 and exp_b == 0) {
                                            term = try self.store.int(c);
                                        } else if (exp_a == 0) {
                                            const bp = if (exp_b == 1) ba1 else try self.store.binop("^", ba1, try self.store.int(@as(i64, @intCast(exp_b))));
                                            term = if (c == 1) bp else try self.store.binop("*", try self.store.int(c), bp);
                                        } else if (exp_b == 0) {
                                            const ap = if (exp_a == 1) ba0 else try self.store.binop("^", ba0, try self.store.int(@as(i64, @intCast(exp_a))));
                                            term = if (c == 1) ap else try self.store.binop("*", try self.store.int(c), ap);
                                        } else {
                                            const ap = if (exp_a == 1) ba0 else try self.store.binop("^", ba0, try self.store.int(@as(i64, @intCast(exp_a))));
                                            const bp = if (exp_b == 1) ba1 else try self.store.binop("^", ba1, try self.store.int(@as(i64, @intCast(exp_b))));
                                            const ab = try self.store.binop("*", ap, bp);
                                            term = if (c == 1) ab else try self.store.binop("*", try self.store.int(c), ab);
                                        }
                                        result = if (result) |r| try self.store.binop("+", r, term) else term;
                                    }
                                    return result orelse id;
                                }
                            }
                        }
                    },
                    else => {},
                }
            }
        }
        if (std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "-")) {
            const left = try self.expandExpr(a0);
            const right = try self.expandExpr(a1);
            return self.store.binop(op, left, right);
        }
        return id;
    }

    // ─── Plot ASCII ───

    pub fn plot(self: *Math, input: []const u8, varname: []const u8) ![]u8 {
        const id = try self.bridge.importExpr(input);
        var buf: std.ArrayListUnmanaged(u8) = .{};
        errdefer buf.deinit(self.allocator);
        const width: usize = 60;
        const height: usize = 20;
        var values: [60]f64 = undefined;
        var min_val: f64 = std.math.floatMax(f64);
        var max_val: f64 = -std.math.floatMax(f64);
        const var_sym = try self.store.interner.intern(varname);
        for (0..width) |i| {
            const x_f: f64 = -10.0 + @as(f64, @floatFromInt(i)) * 20.0 / @as(f64, @floatFromInt(width));
            const x_int: i64 = @intFromFloat(x_f);
            const x_id = try self.store.int(x_int);
            const old_binding = self.engine.env.get(var_sym);
            try self.engine.env.put(var_sym, x_id);
            self.engine.fuel = 200;
            const result = engine_expr.evaluate(self.store, self.engine.env, self.engine, id, 0) catch {
                values[i] = 0;
                if (old_binding) |ob| self.engine.env.put(var_sym, ob) catch {} else {}
                continue;
            };
            if (old_binding) |ob| try self.engine.env.put(var_sym, ob) else {}
            const rn = self.store.get(result);
            if (rn.tag == .lit) {
                const l = self.store.lits.items[rn.aux];
                switch (l) {
                    .int => |v| {
                        values[i] = @floatFromInt(v);
                    },
                    .float => |v| {
                        values[i] = v;
                    },
                    else => {
                        values[i] = 0;
                    },
                }
            } else {
                values[i] = 0;
            }
            if (values[i] < min_val) min_val = values[i];
            if (values[i] > max_val) max_val = values[i];
        }
        if (max_val == min_val) max_val = min_val + 1;
        var grid: [20][60]u8 = undefined;
        for (&grid) |*row| @memset(row, ' ');
        const zero_row_f = (0 - min_val) / (max_val - min_val) * @as(f64, @floatFromInt(height - 1));
        const zero_row: usize = if (zero_row_f >= 0 and zero_row_f < @as(f64, @floatFromInt(height))) height - 1 - @as(usize, @intFromFloat(zero_row_f)) else height;
        if (zero_row < height) {
            for (&grid[zero_row]) |*ch| ch.* = '-';
        }
        for (0..width) |i| {
            const norm = (values[i] - min_val) / (max_val - min_val);
            const row_f = norm * @as(f64, @floatFromInt(height - 1));
            if (row_f >= 0 and row_f < @as(f64, @floatFromInt(height))) {
                const row: usize = height - 1 - @as(usize, @intFromFloat(row_f));
                grid[row][i] = '*';
            }
        }
        var tmp: [64]u8 = undefined;
        const max_s = std.fmt.bufPrint(&tmp, "{d:.0}", .{max_val}) catch "?";
        try buf.appendSlice(self.allocator, max_s);
        try buf.appendSlice(self.allocator, " |\n");
        for (grid) |row| {
            try buf.appendSlice(self.allocator, "     |");
            try buf.appendSlice(self.allocator, &row);
            try buf.append(self.allocator, '\n');
        }
        const min_s = std.fmt.bufPrint(&tmp, "{d:.0}", .{min_val}) catch "?";
        try buf.appendSlice(self.allocator, min_s);
        try buf.appendSlice(self.allocator, " |");
        for (0..width) |_| try buf.append(self.allocator, '_');
        try buf.append(self.allocator, '\n');
        try buf.appendSlice(self.allocator, "      -10");
        for (0..width - 19) |_| try buf.append(self.allocator, ' ');
        try buf.appendSlice(self.allocator, "10\n");
        return buf.toOwnedSlice(self.allocator);
    }

    /// Pliage constant récursif pur : (* 2 3) → 6, sans appliquer de règles.
    pub fn foldConstants(self: *Math, expr_id: Id) !Id {
        const node = self.store.get(expr_id);
        switch (node.tag) {
            .lit, .sym => return expr_id,
            .apply => {
                const fnode = self.store.get(node.payload);
                if (fnode.tag != .sym) return expr_id;
                const op = self.store.interner.resolve(fnode.payload);
                // Recursive folding can append to Store.pool and invalidate borrowed spans.
                const args = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(args);
                if (args.len != 3) return expr_id;
                const a_f = try self.foldConstants(args[1]);
                const b_f = try self.foldConstants(args[2]);
                if (self.getIntLit(a_f)) |a| {
                    if (self.getIntLit(b_f)) |b| {
                        if (std.mem.eql(u8, op, "+")) {
                            const value = @addWithOverflow(a, b);
                            if (value[1] == 0) return try self.store.int(value[0]);
                        } else if (std.mem.eql(u8, op, "-")) {
                            const value = @subWithOverflow(a, b);
                            if (value[1] == 0) return try self.store.int(value[0]);
                        } else if (std.mem.eql(u8, op, "*")) {
                            const value = @mulWithOverflow(a, b);
                            if (value[1] == 0) return try self.store.int(value[0]);
                        } else if (std.mem.eql(u8, op, "/")) {
                            if (b != 0 and !(a == std.math.minInt(i64) and b == -1))
                                return try self.store.int(@divTrunc(a, b));
                        } else if (std.mem.eql(u8, op, "^") and b >= 0 and b < 16) {
                            var value: i64 = 1;
                            var exponent: i64 = 0;
                            var overflow = false;
                            while (exponent < b) : (exponent += 1) {
                                const product = @mulWithOverflow(value, a);
                                if (product[1] != 0) {
                                    overflow = true;
                                    break;
                                }
                                value = product[0];
                            }
                            if (!overflow) return try self.store.int(value);
                        }
                    }
                }
                const f = try self.store.sym(op);
                return try self.store.apply(f, &.{ a_f, b_f });
            },
            else => return expr_id,
        }
    }
};


test "deriveExpr snapshots arguments across forced pool growth" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var math = Math.init(&store, undefined, undefined, undefined, allocator);
    defer math.deinit();

    const count = 20_000;
    const plus = try store.sym("+");
    const x = try store.sym("x");
    const one = try store.int(1);
    const children = try allocator.alloc(Id, count);
    defer allocator.free(children);

    for (children) |*child| {
        child.* = try store.apply(plus, &.{ x, one });
    }
    const root = try store.apply(plus, children);
    const capacity_before = store.pool.capacity;

    const variable = store.get(x).payload;
    const derived = try math.deriveExpr(root, variable);
    const derived_node = store.get(derived);
    const derived_args = store.applyArgs(derived_node);

    try std.testing.expectEqual(@as(usize, count), derived_args.len);
    try std.testing.expect(store.pool.capacity > capacity_before);
    try std.testing.expectEqual(expr.Tag.apply, store.get(derived_args[0]).tag);
    try std.testing.expectEqual(expr.Tag.apply, store.get(derived_args[count - 1]).tag);
}


test "foldConstants snapshots sibling IDs across recursive Store pool growth" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var math = Math{
        .store = &store,
        .engine = undefined,
        .bridge = undefined,
        .parser = undefined,
        .allocator = allocator,
    };

    const f = try store.sym("f");
    const x = try store.sym("x");
    const y = try store.sym("y");
    var left = x;
    var level: usize = 0;
    while (level < 16) : (level += 1) {
        const name = try std.fmt.allocPrint(allocator, "x{d}", .{level});
        const sibling = try store.sym(name);
        allocator.free(name);
        left = try store.apply(f, &.{ left, sibling });
    }
    const plus = try store.sym("+");
    const root = try store.apply(plus, &.{ left, y });

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const old_capacity = store.pool.capacity;
    const result = try math.foldConstants(root);

    try std.testing.expect(store.pool.capacity > old_capacity);
    const result_node = store.get(result);
    try std.testing.expectEqual(expr.Tag.apply, result_node.tag);
    const result_args = store.spanSliceConst(result_node.span_a);
    try std.testing.expectEqual(@as(usize, 3), result_args.len);
    try std.testing.expectEqual(y, result_args[2]);
    try std.testing.expectEqual(expr.Tag.apply, store.get(result_args[1]).tag);
}


test "foldConstants preserves signed overflow and division edge cases" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var math = Math{
        .store = &store,
        .engine = undefined,
        .bridge = undefined,
        .parser = undefined,
        .allocator = allocator,
    };

    const plus = try store.sym("+");
    const minus = try store.sym("-");
    const mul = try store.sym("*");
    const div = try store.sym("/");
    const pow = try store.sym("^");
    const max = try store.int(std.math.maxInt(i64));
    const min = try store.int(std.math.minInt(i64));
    const one = try store.int(1);
    const minus_one = try store.int(-1);
    const two = try store.int(2);

    const add_overflow = try store.apply(plus, &.{ max, one });
    const sub_overflow = try store.apply(minus, &.{ min, one });
    const mul_overflow = try store.apply(mul, &.{ min, minus_one });
    const div_overflow = try store.apply(div, &.{ min, minus_one });
    const pow_overflow = try store.apply(pow, &.{ max, two });

    try std.testing.expectEqual(add_overflow, try math.foldConstants(add_overflow));
    try std.testing.expectEqual(sub_overflow, try math.foldConstants(sub_overflow));
    try std.testing.expectEqual(mul_overflow, try math.foldConstants(mul_overflow));
    try std.testing.expectEqual(div_overflow, try math.foldConstants(div_overflow));
    try std.testing.expectEqual(pow_overflow, try math.foldConstants(pow_overflow));

    const safe_add = try store.apply(plus, &.{ two, one });
    const folded = try math.foldConstants(safe_add);
    try std.testing.expectEqual(@as(?i64, 3), math.getIntLit(folded));
}
