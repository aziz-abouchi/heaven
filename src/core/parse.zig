//! Parser S-expression et syntaxes alternatives pour Heaven
//! Extrait de heaven_expr.zig pour modularité

const std = @import("std");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;
const engine_expr = @import("engine_expr");
const Engine = engine_expr.Engine;

pub const Parser = struct {
    store: *Store,
    engine: *Engine,
    env: *engine_expr.Env,
    allocator: Allocator,

    pub fn init(store: *Store, engine: *Engine, env: *engine_expr.Env, allocator: std.mem.Allocator) Parser {
        return .{
            .store = store,
            .engine = engine,
            .env = env,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Parser) void {
        _ = self;
        // Libérer les ressources si nécessaire
    }

    /// Cherche un mot-clé à la racine (profondeur parenthèses = 0)
    pub fn findKeywordAtRoot(text: []const u8, kw: []const u8) ?usize {
        var depth: i32 = 0;
        var i: usize = 0;
        while (i < text.len) : (i += 1) {
            if (text[i] == '(') depth += 1 else if (text[i] == ')') depth -= 1;
            if (depth == 0 and i + kw.len <= text.len) {
                if (std.mem.startsWith(u8, text[i..], kw)) {
                    const after = if (i + kw.len < text.len) text[i + kw.len] else ' ';
                    if (after == ' ' or after == '\t' or after == '(') return i;
                }
            }
        }
        return null;
    }

    /// Desugar `<<v1:s1, ..., vn:sn>>` en chaine :
    /// `(bor (shl (band v1 m1) sh1) (bor ... (band vn mn)))`.
    /// Retourne null si pas un bitstring de construction.
    fn tryDesugarBitstringExprStr(
        allocator: std.mem.Allocator,
        input: []const u8,
    ) !?[]u8 {
        const trimmed = std.mem.trim(u8, input, " \t");
        if (trimmed.len < 4) return null;
        if (!std.mem.startsWith(u8, trimmed, "<<")) return null;
        if (!std.mem.endsWith(u8, trimmed, ">>")) return null;

        const inner = trimmed[2 .. trimmed.len - 2];
        if (inner.len == 0) return null;

        var exprs: [16][]const u8 = undefined;
        var sizes: [16]u32 = undefined;
        var n: usize = 0;
        var it = std.mem.splitScalar(u8, inner, ',');
        while (it.next()) |seg| {
            const s = std.mem.trim(u8, seg, " \t");
            if (s.len == 0) continue;
            const colon = std.mem.lastIndexOfScalar(u8, s, ':') orelse return null;
            const estr = std.mem.trim(u8, s[0..colon], " \t");
            var szstr = std.mem.trim(u8, s[colon + 1 ..], " \t");
            if (std.mem.indexOfScalar(u8, szstr, '/')) |slash| szstr = szstr[0..slash];
            szstr = std.mem.trim(u8, szstr, " \t");
            const size = std.fmt.parseInt(u32, szstr, 10) catch return null;
            if (size == 0 or size > 64) return null;
            if (n >= 16) return null;
            exprs[n] = estr;
            sizes[n] = size;
            n += 1;
        }
        if (n == 0) return null;

        var shifts: [16]u32 = undefined;
        var total: u32 = 0;
        var i: usize = n;
        while (i > 0) {
            i -= 1;
            shifts[i] = total;
            total += sizes[i];
        }

        var buf = std.ArrayListUnmanaged(u8){};
        errdefer buf.deinit(allocator);

        // (bor (shl (band <v> <mask>) <shift>) (bor ...))
        i = 0;
        while (i + 1 < n) : (i += 1) {
            try buf.appendSlice(allocator, "(bor ");
        }
        for (exprs[0..n], 0..) |e, idx| {
            const sz = sizes[idx];
            const mask: u64 = if (sz >= 64) ~@as(u64, 0) else (@as(u64, 1) << @intCast(sz)) - 1;
            if (shifts[idx] == 0) {
                const term = try std.fmt.allocPrint(allocator, "(band {s} {d})", .{ e, mask });
                defer allocator.free(term);
                try buf.appendSlice(allocator, term);
            } else {
                const term = try std.fmt.allocPrint(allocator, "(shl (band {s} {d}) {d})", .{ e, mask, shifts[idx] });
                defer allocator.free(term);
                try buf.appendSlice(allocator, term);
            }
            if (idx + 1 < n) {
                try buf.appendSlice(allocator, " ");
            }
        }
        // fermer les n-1 parens de bor
        i = 0;
        while (i + 1 < n) : (i += 1) {
            try buf.append(allocator, ')');
        }

        return try buf.toOwnedSlice(allocator);
    }

    pub fn parseSExpr(self: *Parser, input: []const u8) !Id {
        const trimmed = std.mem.trim(u8, input, " \t");
        if (trimmed.len == 0) return self.store.unitLit();

        // P2 : construction bitstring <<v1:s1, ...>> (rewrite en string).
        if (try tryDesugarBitstringExprStr(self.allocator, trimmed)) |rw| {
            defer self.allocator.free(rw);
            return self.parseSExpr(rw);
        }

        // === INTERCEPTION QUOTE / UNQUOTE ===
        if (std.mem.startsWith(u8, trimmed, "quote ") or std.mem.startsWith(u8, trimmed, "quote(")) {
            if (std.mem.indexOfScalar(u8, trimmed, '(')) |start| {
                if (std.mem.lastIndexOfScalar(u8, trimmed, ')')) |end| {
                    if (end > start) {
                        // On garde les parenthèses autour de l'expression intérieure
                        const inner_str = trimmed[start .. end + 1];
                        const inner_id = try self.parseSExpr(inner_str);
                        return self.store.quote(inner_id);
                    }
                }
            }
        }
        if (std.mem.startsWith(u8, trimmed, "unquote ") or std.mem.startsWith(u8, trimmed, "unquote(")) {
            if (std.mem.indexOfScalar(u8, trimmed, '(')) |start| {
                if (std.mem.lastIndexOfScalar(u8, trimmed, ')')) |end| {
                    if (end > start) {
                        // On garde les parenthèses
                        const inner_str = trimmed[start .. end + 1];
                        const inner_id = try self.parseSExpr(inner_str);
                        return self.store.unquote(inner_id);
                    }
                }
            }
        }
        // =====================================

        // Syntaxe fn(x) => body ou fn(x) body
        if (std.mem.startsWith(u8, trimmed, "fn(")) {
            const close = std.mem.indexOfScalar(u8, trimmed, ')') orelse return self.store.sym(trimmed);
            const params_str = trimmed[3..close];
            const rest = std.mem.trim(u8, trimmed[close + 1 ..], " \t");

            const body_str = if (std.mem.startsWith(u8, rest, "=>"))
                std.mem.trim(u8, rest[2..], " \t")
            else
                rest;

            var param_ids: std.ArrayListUnmanaged(Id) = .{};
            defer param_ids.deinit(self.allocator);
            var it = std.mem.tokenizeAny(u8, params_str, " ,");
            while (it.next()) |p| {
                try param_ids.append(self.allocator, try self.store.sym(p));
            }
            const body_id = try self.parseSExpr(body_str);
            try param_ids.append(self.allocator, body_id);
            return self.store.call("λ", param_ids.items);
        }

        // Chaîne de caractères (String)
        if (trimmed.len >= 2 and trimmed[0] == '"' and trimmed[trimmed.len - 1] == '"') {
            const raw = trimmed[1 .. trimmed.len - 1];
            const decoded = try expr.decodeEscapes(self.allocator, raw);
            defer self.allocator.free(decoded);
            const sym = try self.store.interner.intern(decoded);
            return self.store.lit(.{ .str = sym });
        }

        // Hex : 0x... ou 0X...
        if (trimmed.len >= 3 and trimmed[0] == '0' and (trimmed[1] == 'x' or trimmed[1] == 'X')) {
            if (std.fmt.parseInt(i64, trimmed[2..], 16)) |v| return self.store.int(v) else |_| {}
        }

        // Entier littéral
        if (std.fmt.parseInt(i64, trimmed, 10)) |v| return self.store.int(v) else |_| {}

        // Float littéral
        if (std.mem.indexOfScalar(u8, trimmed, '.') != null) {
            if (std.fmt.parseFloat(f64, trimmed)) |v| return self.store.float(v) else |_| {}
        }

        // Délégation à parseLambda pour gérer correctement λx. body ou \x. body
        if (std.mem.startsWith(u8, trimmed, "λ") or std.mem.startsWith(u8, trimmed, "\\") or std.mem.startsWith(u8, trimmed, "fun ")) {
            return self.parseLambda(trimmed);
        }

        // Syntaxe let x = expr ou let x := expr
        if (std.mem.startsWith(u8, trimmed, "let ")) {
            const rest = trimmed["let ".len..];
            if (std.mem.indexOfScalar(u8, rest, '=')) |eq_pos| {
                const name = std.mem.trim(u8, rest[0..eq_pos], " \t");
                const after_eq = rest[eq_pos + 1 ..];
                const expr_str = if (after_eq.len > 0 and after_eq[0] == ':')
                    std.mem.trim(u8, after_eq[1..], " \t")
                else
                    std.mem.trim(u8, after_eq, " \t");
                if (std.mem.indexOf(u8, expr_str, " in ")) |in_pos| {
                    const bound_expr = std.mem.trim(u8, expr_str[0..in_pos], " \t");
                    const body = std.mem.trim(u8, expr_str[in_pos + 4 ..], " \t");
                    const lambda = try self.store.call("λ", &.{ try self.store.sym(name), try self.parseSExpr(body) });
                    return self.store.apply(lambda, &.{try self.parseSExpr(bound_expr)});
                }
                const sym = try self.store.interner.intern(name);
                const body_id = try self.parseSExpr(expr_str);
                return self.store.bindSym(sym, body_id);
            }
        }

        // Appels explicites : f(a,b,c)
        if (trimmed.len > 0 and std.ascii.isAlphabetic(trimmed[0])) {
            var paren: ?usize = null;
            for (trimmed, 0..) |c, i| {
                if (c == '(') {
                    paren = i;
                    break;
                }
                if (c == ' ' or c == '\t') break;
            }
            if (paren) |p| {
                const func_name = std.mem.trim(u8, trimmed[0..p], " \t");
                if (func_name.len == 0) return self.store.sym(trimmed);

                // === INTERCEPTION QUOTE/UNQUOTE ===
                if (std.mem.eql(u8, func_name, "quote")) {
                    const end = std.mem.lastIndexOfScalar(u8, trimmed, ')') orelse return self.store.sym(trimmed);
                    const args_str = std.mem.trim(u8, trimmed[p + 1 .. end], " \t");
                    if (args_str.len > 0) {
                        const inner_id = try self.parseSExpr(args_str);
                        return self.store.quote(inner_id);
                    }
                }
                if (std.mem.eql(u8, func_name, "unquote")) {
                    const end = std.mem.lastIndexOfScalar(u8, trimmed, ')') orelse return self.store.sym(trimmed);
                    const args_str = std.mem.trim(u8, trimmed[p + 1 .. end], " \t");
                    if (args_str.len > 0) {
                        const inner_id = try self.parseSExpr(args_str);
                        return self.store.unquote(inner_id);
                    }
                }
                // ===================================

                // On cherche la parenthèse fermante qui correspond à la bonne profondeur
                var depth: i32 = 1;
                var end: usize = 0;
                for (trimmed[p + 1 ..], 0..) |c, i| {
                    if (c == '(') depth += 1;
                    if (c == ')') {
                        depth -= 1;
                        if (depth == 0) {
                            end = p + 1 + i;
                            break;
                        }
                    }
                }
                if (end == 0) return self.store.sym(trimmed);

                const args_str = std.mem.trim(u8, trimmed[p + 1 .. end], " \t");
                var arg_ids: std.ArrayListUnmanaged(Id) = .{};
                defer arg_ids.deinit(self.allocator);
                var d: i32 = 0;
                var start: usize = 0;
                var in_string_b: bool = false;
                for (args_str, 0..) |ch, i| {
                    if (ch == '"') {
                        in_string_b = !in_string_b;
                        continue;
                    }
                    if (in_string_b) continue;
                    switch (ch) {
                        '(' => d += 1,
                        ')' => d -= 1,
                        ',' => if (d == 0) {
                            const part = std.mem.trim(u8, args_str[start..i], " \t");
                            if (part.len > 0) try arg_ids.append(self.allocator, try self.parseSExpr(part));
                            start = i + 1;
                        },
                        else => {},
                    }
                }
                const last = std.mem.trim(u8, args_str[start..], " \t");
                if (last.len > 0) try arg_ids.append(self.allocator, try self.parseSExpr(last));
                return self.store.call(func_name, arg_ids.items);
            }
        }

        // Syntaxe let x := expr
        if (std.mem.startsWith(u8, trimmed, "let ")) {
            const rest = trimmed["let ".len..];
            const eq_pos = std.mem.indexOfScalar(u8, rest, ':') orelse return self.store.sym(trimmed);
            const name = std.mem.trim(u8, rest[0..eq_pos], " \t");
            const after_colon = std.mem.trim(u8, rest[eq_pos + 1 ..], " \t");
            if (!std.mem.startsWith(u8, after_colon, "=")) return self.store.sym(trimmed);
            const expr_str = std.mem.trim(u8, after_colon["=".len..], " \t");
            const sym = try self.store.interner.intern(name);
            const body_id = try self.parseSExpr(expr_str);
            return self.store.bindSym(sym, body_id);
        }

        // Liste entre parenthèses (syntaxe Lisp)
        if (trimmed[0] == '(' and trimmed[trimmed.len - 1] == ')') {
            const inner = std.mem.trim(u8, trimmed[1 .. trimmed.len - 1], " ");
            if (inner.len == 0) return self.store.unitLit();

            // Conversion spéciale : (let x = value body) → (let x value body)
            if (std.mem.startsWith(u8, inner, "let ")) {
                const after_let = inner[4..];
                if (std.mem.indexOfScalar(u8, after_let, '=')) |eq_pos| {
                    // Vérifier que ce n'est pas ==
                    if (eq_pos + 1 >= after_let.len or after_let[eq_pos + 1] != '=') {
                        const before_eq = std.mem.trim(u8, after_let[0..eq_pos], " ");
                        const after_eq = std.mem.trim(u8, after_let[eq_pos + 1 ..], " ");
                        if (std.mem.indexOf(u8, after_eq, " in ")) |in_pos| {
                            const bound_expr = std.mem.trim(u8, after_eq[0..in_pos], " \t");
                            const body_str = std.mem.trim(u8, after_eq[in_pos + " in ".len ..], " \t");
                            const lam_str = std.fmt.allocPrint(self.allocator, "(λ {s} {s})", .{ before_eq, body_str }) catch {
                                return self.store.sym(trimmed);
                            };
                            defer self.allocator.free(lam_str);
                            const lam_id = try self.parseSExpr(lam_str);
                            const bound_id = try self.parseSExpr(bound_expr);
                            return self.store.apply(lam_id, &.{ bound_id });
                        }
                        const needs_wrap = after_eq.len > 0 and after_eq[0] != '(' and std.mem.indexOfScalar(u8, after_eq, ' ') != null;
                        const converted = if (needs_wrap)
                            std.fmt.allocPrint(self.allocator, "(let {s} ({s}))", .{ before_eq, after_eq }) catch {
                                return self.store.sym(trimmed);
                            }
                        else
                            std.fmt.allocPrint(self.allocator, "(let {s} {s})", .{ before_eq, after_eq }) catch {
                                return self.store.sym(trimmed);
                            };
                        defer self.allocator.free(converted);
                        // Re-parser avec la string convertie
                        return self.parseSExpr(converted);
                    }
                }
            }

            // Conversion spéciale : (letrec x = value body) → (letrec x value body)
            if (std.mem.startsWith(u8, inner, "letrec ")) {
                const after_letrec = inner[7..];
                if (std.mem.indexOfScalar(u8, after_letrec, '=')) |eq_pos| {
                    // Vérifier que ce n'est pas ==
                    if (eq_pos + 1 >= after_letrec.len or after_letrec[eq_pos + 1] != '=') {
                        const before_eq = std.mem.trim(u8, after_letrec[0..eq_pos], " ");
                        const after_eq = std.mem.trim(u8, after_letrec[eq_pos + 1 ..], " ");
                        const needs_wrap = after_eq.len > 0 and after_eq[0] != '(' and std.mem.indexOfScalar(u8, after_eq, ' ') != null;
                        const converted = if (needs_wrap)
                            std.fmt.allocPrint(self.allocator, "(letrec {s} ({s}))", .{ before_eq, after_eq }) catch {
                                return self.store.sym(trimmed);
                            }
                        else
                            std.fmt.allocPrint(self.allocator, "(letrec {s} {s})", .{ before_eq, after_eq }) catch {
                                return self.store.sym(trimmed);
                            };
                        defer self.allocator.free(converted);
                        // Re-parser avec la string convertie
                        return self.parseSExpr(converted);
                    }
                }
            }

            var parts: [16][]const u8 = undefined;
            var num_parts: usize = 0;
            var depth: i32 = 0;
            var start: usize = 0;
            var in_string: bool = false;
            for (inner, 0..) |ch, i| {
                // G.30 fix : ne pas spliter à l'intérieur d'une string
                if (ch == '"') {
                    in_string = !in_string;
                    continue;
                }
                if (in_string) continue;
                switch (ch) {
                    '(' => depth += 1,
                    ')' => depth -= 1,
                    ' ', '\t', ',' => if (depth == 0) {
                        const part = std.mem.trim(u8, inner[start..i], " ");
                        if (part.len > 0 and num_parts < 16) {
                            parts[num_parts] = part;
                            num_parts += 1;
                        }
                        start = i + 1;
                    },
                    else => {},
                }
            }
            const last = std.mem.trim(u8, inner[start..], " ");
            if (last.len > 0 and num_parts < 16) {
                parts[num_parts] = last;
                num_parts += 1;
            }
            if (num_parts == 0) return self.store.unitLit();
            if (num_parts == 1) return self.parseSExpr(parts[0]);
            const op = parts[0];

            // === NOUVEAU CODE QUOTE/UNQUOTE ===
            if (std.mem.eql(u8, op, "quote") and num_parts > 1) {
                const inner_id = try self.parseSExpr(parts[1]);
                return self.store.quote(inner_id);
            }
            if (std.mem.eql(u8, op, "unquote") and num_parts > 1) {
                const inner_id = try self.parseSExpr(parts[1]);
                return self.store.unquote(inner_id);
            }
            // ==================================

            // === EFFETS ALGÉBRIQUES ===
            if (std.mem.eql(u8, op, "perform") and num_parts >= 2) {
                const first = parts[1];
                // Gap 3 : `perform (S-expr)` -> un seul Id structure.
                // `(perform (Test 42))` -> `apply(perform, [apply(Test, [42])])`.
                if (first.len >= 2 and first[0] == '(' and first[first.len - 1] == ')') {
                    const op_id = try self.parseSExpr(first);
                    const p = try self.store.sym("perform");
                    var one = [_]Id{op_id};
                    return self.store.apply(p, one[0..]);
                }
                const effect_name = first;
                var args: std.ArrayListUnmanaged(Id) = .{};
                defer args.deinit(self.allocator);
                for (parts[2..num_parts]) |p| {
                    try args.append(self.allocator, try self.parseSExpr(p));
                }
                return self.store.perform(effect_name, args.items);
            }
            if (std.mem.eql(u8, op, "handle") and num_parts == 3) {
                const body_id = try self.parseSExpr(parts[1]);
                const handler_id = try self.parseSExpr(parts[2]);
                return self.store.handle(body_id, handler_id);
            }
            // ============================

            if (std.mem.eql(u8, op, "letrec") and num_parts >= 3) {
                // letrec x = value body (syntaxe avec =)
                // ou letrec x value body (syntaxe sans =)
                var eq_idx: ?usize = null;
                var i: usize = 1;
                while (i < num_parts) : (i += 1) {
                    if (std.mem.eql(u8, parts[i], "=")) {
                        eq_idx = i;
                        break;
                    }
                }

                if (eq_idx) |eq| {
                    // Syntaxe avec = : (letrec x = value body)
                    if (eq >= 2 and eq + 1 < num_parts) {
                        const name_sym = try self.store.interner.intern(parts[1]);
                        const val_id = try self.parseSExpr(parts[eq + 1]);

                        if (eq + 2 < num_parts) {
                            // Reconcatener les parts restantes pour le body
                            var body_parts = std.ArrayListUnmanaged(u8){};
                            defer body_parts.deinit(self.allocator);
                            var j: usize = eq + 2;
                            while (j < num_parts) : (j += 1) {
                                if (j > eq + 2) try body_parts.appendSlice(self.allocator, " ");
                                try body_parts.appendSlice(self.allocator, parts[j]);
                            }
                            const body_str = try body_parts.toOwnedSlice(self.allocator);
                            defer self.allocator.free(body_str);
                            const body_id = try self.parseSExpr(body_str);
                            const span = try self.store.reserveSpan(2);
                            self.store.pool.items[span.start] = val_id;
                            self.store.pool.items[span.start + 1] = body_id;
                            return self.store.addNode(.{
                                .tag = .letrec,
                                .payload = name_sym,
                                .aux = 0,
                                .span_a = span,
                                .span_b = .{ .start = 0, .len = 0 },
                            });
                        } else {
                            // Pas de body
                            return self.store.bindSym(name_sym, val_id);
                        }
                    }
                } else {
                    // Syntaxe sans = : (letrec x value body)
                    const name_sym = try self.store.interner.intern(parts[1]);
                    const val_id = try self.parseSExpr(parts[2]);
                    if (num_parts == 3) return self.store.bindSym(name_sym, val_id);
                    const body_id = try self.parseSExpr(parts[3]);
                    const span = try self.store.reserveSpan(2);
                    self.store.pool.items[span.start] = val_id;
                    self.store.pool.items[span.start + 1] = body_id;
                    const node_id = try self.store.addNode(.{
                        .tag = .letrec,
                        .payload = name_sym,
                        .aux = 0,
                        .span_a = span,
                        .span_b = .{ .start = 0, .len = 0 },
                    });
                    return node_id;
                }
            }
            if (std.mem.eql(u8, op, "let") and num_parts >= 3) {
                // Support deux syntaxes :
                // 1. (let x = value body) - syntaxe avec =
                // 2. (let x value body) - syntaxe sans =

                // Chercher le = dans les parts
                var eq_idx: ?usize = null;
                var i: usize = 1;
                while (i < num_parts) : (i += 1) {
                    if (std.mem.eql(u8, parts[i], "=")) {
                        eq_idx = i;
                        break;
                    }
                }

                if (eq_idx) |eq| {
                    // Syntaxe avec = : (let x = value body)
                    if (eq >= 2 and eq + 1 < num_parts) {
                        const sym = try self.store.interner.intern(parts[1]);
                        const val_id = try self.parseSExpr(parts[eq + 1]);

                        // Parser le body s'il existe
                        if (eq + 2 < num_parts) {
                            // Reconcatener les parts restantes pour le body
                            var body_parts = std.ArrayListUnmanaged(u8){};
                            defer body_parts.deinit(self.allocator);
                            var j: usize = eq + 2;
                            while (j < num_parts) : (j += 1) {
                                if (j > eq + 2) try body_parts.appendSlice(self.allocator, " ");
                                try body_parts.appendSlice(self.allocator, parts[j]);
                            }
                            const body_str = try body_parts.toOwnedSlice(self.allocator);
                            defer self.allocator.free(body_str);
                            const body_id = try self.parseSExpr(body_str);
                            return self.store.letIn(parts[1], val_id, body_id);
                        } else {
                            // Pas de body, juste un binding
                            return self.store.bindSym(sym, val_id);
                        }
                    }
                } else {
                    // Syntaxe sans = : (let x value body)
                    const sym = try self.store.interner.intern(parts[1]);
                    const val_id = try self.parseSExpr(parts[2]);
                    if (num_parts == 3) return self.store.bindSym(sym, val_id);
                    const body_id = try self.parseSExpr(parts[3]);
                    return self.store.bindSymWithBody(sym, val_id, body_id);
                }
            }
            if (std.mem.eql(u8, op, "while") and num_parts == 3) return self.store.binop("while", try self.parseSExpr(parts[1]), try self.parseSExpr(parts[2]));
            if (std.mem.eql(u8, op, "if") and num_parts == 4) return self.store.call("if", &.{ try self.parseSExpr(parts[1]), try self.parseSExpr(parts[2]), try self.parseSExpr(parts[3]) });
            if (std.mem.eql(u8, op, "break") and num_parts == 2) return self.store.call("break", &.{try self.parseSExpr(parts[1])});
            if (num_parts == 3) {
                if (std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "-") or std.mem.eql(u8, op, "*") or
                    std.mem.eql(u8, op, "/") or std.mem.eql(u8, op, "^") or std.mem.eql(u8, op, "<") or
                    std.mem.eql(u8, op, "=") or
                    std.mem.eql(u8, op, "=="))
                {
                    return self.store.binop(op, try self.parseSExpr(parts[1]), try self.parseSExpr(parts[2]));
                }
            }
            var arg_ids: [15]Id = undefined;
            var ai: usize = 0;
            for (parts[1..num_parts]) |p| {
                arg_ids[ai] = try self.parseSExpr(p);
                ai += 1;
            }

            const op_sym = try self.store.sym(op);
            return self.store.apply(op_sym, arg_ids[0..ai]);
        }

        // Syntaxe if algébrique
        if (std.mem.startsWith(u8, trimmed, "if ")) {
            const rest = trimmed["if ".len..];
            if (findKeywordAtRoot(rest, " then ")) |then_pos| {
                const cond_str = std.mem.trim(u8, rest[0..then_pos], " ");
                const after_then = rest[then_pos + " then ".len ..];
                if (findKeywordAtRoot(after_then, " else ")) |else_pos| {
                    const then_str = std.mem.trim(u8, after_then[0..else_pos], " ");
                    const else_str = std.mem.trim(u8, after_then[else_pos + " else ".len ..], " ");
                    return self.store.call("if", &.{ try self.parseSExpr(cond_str), try self.parseSExpr(then_str), try self.parseSExpr(else_str) });
                }
            }
            return self.store.sym(trimmed);
        }

        // Opérateur ==
        if (std.mem.indexOf(u8, trimmed, "==")) |idx| {
            if (idx > 0 and idx + 2 < trimmed.len) {
                const lhs = std.mem.trim(u8, trimmed[0..idx], " ");
                const rhs = std.mem.trim(u8, trimmed[idx + 2 ..], " ");
                if (lhs.len > 0 and rhs.len > 0) return self.store.binop("==", try self.parseSExpr(lhs), try self.parseSExpr(rhs));
            }
        }
        
        // Opérateurs logiques infix : and / or
        if (std.mem.indexOf(u8, trimmed, " and ")) |idx| {
            if (idx > 0 and idx + 5 < trimmed.len) {
                const lhs = std.mem.trim(u8, trimmed[0..idx], " ");
                const rhs = std.mem.trim(u8, trimmed[idx + 5 ..], " ");
                if (lhs.len > 0 and rhs.len > 0) return self.store.binop("and", try self.parseSExpr(lhs), try self.parseSExpr(rhs));
            }
        }
        if (std.mem.indexOf(u8, trimmed, " or ")) |idx| {
            if (idx > 0 and idx + 4 < trimmed.len) {
                const lhs = std.mem.trim(u8, trimmed[0..idx], " ");
                const rhs = std.mem.trim(u8, trimmed[idx + 4 ..], " ");
                if (lhs.len > 0 and rhs.len > 0) return self.store.binop("or", try self.parseSExpr(lhs), try self.parseSExpr(rhs));
            }
        }

        // Opérateurs binaires sans parenthèses
        const binary_ops = [_][]const u8{ "<", "=", "+", "-", "*", "/", "^" };
        for (binary_ops) |op| {
            if (std.mem.indexOfScalar(u8, trimmed, op[0])) |idx| {
                if (idx > 0 and idx < trimmed.len - 1) {
                    const lhs = std.mem.trim(u8, trimmed[0..idx], " ");
                    const rhs = std.mem.trim(u8, trimmed[idx + 1 ..], " ");
                    if (lhs.len > 0 and rhs.len > 0) return self.store.binop(op, try self.parseSExpr(lhs), try self.parseSExpr(rhs));
                }
            }
        }

        // Juxtaposition : "f x y" -> apply(f, [x, y]) si f est une fonction enregistrée
        if (std.mem.indexOfScalar(u8, trimmed, ' ')) |space| {
            const func_name = trimmed[0..space];
            const arg_str = std.mem.trim(u8, trimmed[space + 1 ..], " ");
            if (func_name.len > 0 and arg_str.len > 0) {
                // Vérifier si c'est une fonction enregistrée OU un constructeur connu
                const is_registered = self.engine.fns.getEntry(func_name) != null;
                const known_constructors = [_][]const u8{
                    "cons", "nil", // List
                    "pair", // Pair
                    "some", "none", // Option
                    "ok", "err", // Result
                    "zero", "succ", // Nat
                };
                var is_constructor = false;
                for (known_constructors) |ctor| {
                    if (std.mem.eql(u8, func_name, ctor)) {
                        is_constructor = true;
                        break;
                    }
                }
                const is_multi_arg_form =
                    std.mem.eql(u8, func_name, "seq") or
                    std.mem.eql(u8, func_name, "block");
                if (is_registered or is_constructor or is_multi_arg_form) {
                    var arg_ids: std.ArrayListUnmanaged(Id) = .{};
                    defer arg_ids.deinit(self.allocator);
                    var depth: i32 = 0;
                    var start: usize = 0;
                    var in_string_c: bool = false;
                    for (arg_str, 0..) |ch, i| {
                        if (ch == '"') {
                            in_string_c = !in_string_c;
                            continue;
                        }
                        if (in_string_c) continue;
                        switch (ch) {
                            '(' => depth += 1,
                            ')' => depth -= 1,
                            ' ' => {
                                if (depth == 0 and i > start) {
                                    const part = std.mem.trim(u8, arg_str[start..i], " ");
                                    if (part.len > 0) try arg_ids.append(self.allocator, try self.parseSExpr(part));
                                    start = i + 1;
                                }
                            },
                            else => {},
                        }
                    }
                    if (start < arg_str.len) {
                        const part = std.mem.trim(u8, arg_str[start..], " ");
                        if (part.len > 0) try arg_ids.append(self.allocator, try self.parseSExpr(part));
                    }
                    if (arg_ids.items.len > 0) {
                        const func_id = try self.store.sym(func_name);
                        return self.store.apply(func_id, arg_ids.items);
                    }
                } else {
                    const func_id = try self.store.sym(func_name);
                    const arg_id = try self.parseSExpr(arg_str);
                    return self.store.apply(func_id, &.{arg_id});
                }
            }
        }

        // Symbole simple
        return self.store.sym(trimmed);
    }

    pub fn parseLambda(self: *Parser, input: []const u8) (std.mem.Allocator.Error || error{ NotALambda, StoreCapacityExceeded })!Id {
        var work = std.mem.trim(u8, input, " \t");
        if (work.len == 0) return error.NotALambda;
        const is_backslash = work[0] == '\\';
        const is_lambda_char = std.mem.startsWith(u8, work, "λ");
        const arrow_pos = blk: {
            var i: usize = 0;
            while (i < work.len - 1) : (i += 1) {
                if ((work[i] == '-' or work[i] == '=') and work[i + 1] == '>') break :blk i;
            }
            break :blk null;
        };
        var param_str: []const u8 = undefined;
        var body_str: []const u8 = undefined;
        if (is_backslash or is_lambda_char) {
            const after_prefix = if (is_backslash) work[1..] else work[2..]; // 'λ' est 2 octets en UTF-8
            const trimmed_prefix = std.mem.trimLeft(u8, after_prefix, " \t");
            var delim_pos: usize = 0;
            var found = false;
            for (trimmed_prefix, 0..) |c, idx| {
                if (found) break;
                if (c == '.' or (c == '=' and idx + 1 < trimmed_prefix.len and trimmed_prefix[idx + 1] == '>')) {
                    delim_pos = idx;
                    found = true;
                } else if (c == ' ' or c == '\t') {
                    delim_pos = idx;
                    found = true;
                }
            }
            if (!found) delim_pos = trimmed_prefix.len;

            param_str = std.mem.trim(u8, trimmed_prefix[0..delim_pos], " \t");
            var body_start = delim_pos;
            if (body_start < trimmed_prefix.len and (trimmed_prefix[body_start] == '-' or trimmed_prefix[body_start] == '=')) {
                body_start += 2; // skip -> ou =>
            } else if (body_start < trimmed_prefix.len and trimmed_prefix[body_start] == '.') {
                body_start += 1; // skip .
            }
            body_str = std.mem.trimLeft(u8, trimmed_prefix[body_start..], " \t");
        } else if (arrow_pos) |apos| {
            param_str = std.mem.trim(u8, work[0..apos], " \t");
            body_str = std.mem.trimLeft(u8, work[apos + 2 ..], " \t");
            for (param_str) |c| {
                if (!std.ascii.isAlphanumeric(c) and c != '_') return error.NotALambda;
            }
        } else return error.NotALambda;
        if (param_str.len == 0 or body_str.len == 0) return error.NotALambda;
        // Le corps d'une lambda peut être n'importe quelle expression S-Expr
        const body_id = self.parseSExpr(body_str) catch |err| {
            return err;
        };
        return self.store.lambdaNative(&.{param_str}, body_id);
    }

    pub fn parseLetExpr(self: *Parser, input: []const u8) (std.mem.Allocator.Error || error{ NotALambda, StoreCapacityExceeded })!Id {
        var work = input;
        if (std.mem.startsWith(u8, work, "let ")) work = std.mem.trimLeft(u8, work[4..], " \t");
        if (std.mem.indexOf(u8, work, " in ")) |pos| {
            const lhs_str = std.mem.trim(u8, work[0..pos], " \t");
            const body_str = std.mem.trim(u8, work[pos + 4 ..], " \t");
            var eq_pos: ?usize = null;
            var i: usize = lhs_str.len;
            while (i > 0) : (i -= 1) {
                if (lhs_str[i - 1] == '=') {
                    const next_c = if (i < lhs_str.len) lhs_str[i] else ' ';
                    const prev_c = if (i >= 2) lhs_str[i - 2] else ' ';
                    if (next_c != '=' and prev_c != '!' and prev_c != '<' and prev_c != '>') {
                        eq_pos = i - 1;
                        break;
                    }
                }
            }
            if (eq_pos) |eq| {
                const name = std.mem.trim(u8, lhs_str[0..eq], " \t");
                const rhs_str = std.mem.trim(u8, lhs_str[eq + 1 ..], " \t");
                const rhs_id = if (self.parseLambda(rhs_str)) |id| id else |_| try self.parseSExpr(rhs_str);
                // Fix 3.4b : corps du let = n'importe quelle expression
                // (infixe, application, litteral, lambda), pas seulement
                // un let imbrique. Avant : parseLetExpr(body_str) seul
                // -> sym(body_str) pour tout corps non-let (bug).
                const body_id = if (std.mem.startsWith(u8, body_str, "let "))
                    try self.parseLetExpr(body_str)
                else
                    try self.parseSExpr(body_str);
                return self.store.letIn(name, rhs_id, body_id);
            }
        }
        return self.store.sym(work);
    }

    pub fn preprocessCallSyntax(self: *Parser, input: []const u8) ![]u8 {
        var buf = std.ArrayListUnmanaged(u8){};
        errdefer buf.deinit(self.allocator);
        var i: usize = 0;
        while (i < input.len) {
            if (input[i] == '(') {
                var start = i;
                while (start > 0 and input[start - 1] != ' ' and input[start - 1] != '(') start -= 1;
                const func_name = input[start..i];
                try buf.append(self.allocator, '(');
                try buf.appendSlice(self.allocator, func_name);
                try buf.append(self.allocator, ' ');
                i += 1;
                var depth: u32 = 1;
                var arg_start = i;
                while (i < input.len and depth > 0) {
                    switch (input[i]) {
                        '(' => depth += 1,
                        ')' => depth -= 1,
                        ',' => {
                            if (depth == 1) {
                                const arg = input[arg_start..i];
                                const processed = try self.preprocessCallSyntax(arg);
                                defer self.allocator.free(processed);
                                try buf.appendSlice(self.allocator, processed);
                                try buf.append(self.allocator, ' ');
                                arg_start = i + 1;
                            }
                        },
                        else => {},
                    }
                    i += 1;
                }
                if (arg_start < i - 1) {
                    const arg = input[arg_start .. i - 1];
                    const processed = try self.preprocessCallSyntax(arg);
                    defer self.allocator.free(processed);
                    try buf.appendSlice(self.allocator, processed);
                }
                try buf.append(self.allocator, ')');
            } else {
                try buf.append(self.allocator, input[i]);
                i += 1;
            }
        }
        return buf.toOwnedSlice(self.allocator);
    }
};
