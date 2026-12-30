//! ExprParser — parseur d'expressions Heaven.
//!
//! Extrait de `heaven_expr.zig` pour préparer RFC-0001. Le parseur
//! ne dépend d'aucune méthode de `Heaven` ; il opère sur un `Store`,
//! un `Allocator`, et un `HoleState`. La gestion de `last_root_expr`
//! se fait via un pointeur vers le champ `Heaven.last_root_expr`.

const std = @import("std");
const expr = @import("expr");
const platform = @import("platform");
const hole_mod = @import("hole");

const Store = expr.Store;
const Id = expr.Id;

pub const ExprParser = struct {
    /// Depth guard anti-recursion infinie (fuzzer 2026-10-27).
    /// Empeche parseExpression <-> parseSExpr de cycler sur des
    /// identifiants non-ASCII (ex. 'é(g 0)' -> 1300 frames -> segfault).
    parse_depth: u32 = 0,
    store: *Store,
    allocator: std.mem.Allocator,
    hole_state: *hole_mod.HoleState,
    /// Pointeur vers `Heaven.last_root_expr`. Mis à jour quand `_`
    /// est parsé au top-level.
    last_root_expr: *?Id,

    pub fn init(
        store: *Store,
        allocator: std.mem.Allocator,
        hole_state: *hole_mod.HoleState,
        last_root_expr: *?Id,
    ) ExprParser {
        return .{
            .store = store,
            .allocator = allocator,
            .hole_state = hole_state,
            .last_root_expr = last_root_expr,
        };
    }

    fn freshHole(self: *ExprParser) !Id {
        const id = try self.hole_state.fresh(self.store);
        self.hole_state.last_root_expr = self.last_root_expr.*;
        return id;
    }

    /// P2 : desugar `<<v1:s1, ..., vn:sn>>` en
    /// `(bor (shl (band v1 m1) sh1) (bor ... (band vn mn)))`.
    fn tryDesugarBitstring(self: *ExprParser, trimmed: []const u8) !?Id {
        if (trimmed.len < 4) return null;

        // Strip les parens externes si presents : (<<...>>)
        var work = trimmed;
        if (work[0] == '(' and work[work.len - 1] == ')') {
            const inner_candidate = std.mem.trim(u8, work[1 .. work.len - 1], " \t");
            if (std.mem.startsWith(u8, inner_candidate, "<<")) {
                work = inner_candidate;
            }
        }

        if (work.len < 4) return null;
        if (!std.mem.startsWith(u8, work, "<<")) return null;
        if (!std.mem.endsWith(u8, work, ">>")) return null;

        const inner = work[2 .. work.len - 2];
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

        var terms: [16]Id = undefined;
        for (exprs[0..n], 0..) |e, idx| {
            const v_id = try self.parseExpression(e);
            const sz = sizes[idx];
            const mask: u64 = if (sz >= 64) ~@as(u64, 0) else (@as(u64, 1) << @intCast(sz)) - 1;
            const mask_id = try self.store.int(@intCast(mask));
            const banded = try self.store.binop("band", v_id, mask_id);
            if (shifts[idx] == 0) {
                terms[idx] = banded;
            } else {
                const shift_id = try self.store.int(@intCast(shifts[idx]));
                terms[idx] = try self.store.binop("shl", banded, shift_id);
            }
        }

        var result = terms[n - 1];
        var j: usize = n - 1;
        while (j > 0) {
            j -= 1;
            result = try self.store.binop("bor", terms[j], result);
        }
        return result;
    }

    pub fn parseExpression(self: *ExprParser, input: []const u8) anyerror!Id {
        self.parse_depth += 1;
        defer self.parse_depth -= 1;
        if (self.parse_depth > 500) return error.InvalidInput;

        const trimmed = std.mem.trim(u8, input, " \t");
        if (platform.getenv("HEAVEN_DEBUG") != null and
            std.mem.indexOf(u8, trimmed, "Num") != null)
        {
            platform.dbg("[PARSE-EXPR] input=<{s}>\\n", .{trimmed});
        }
        if (trimmed.len == 0) return error.InvalidInput;

        // P2 : construction bitstring <<v1:s1, ...>>.
        if (try self.tryDesugarBitstring(trimmed)) |id| return id;

        // ─── Trou : `_` seul ───
        if (std.mem.eql(u8, trimmed, "_")) {
            const hole_node = try self.freshHole();
            self.last_root_expr.* = hole_node;
            return hole_node;
        }

        // ─── Syntaxe courte lambda : `λx.body` ou `\x.body` ───
        // `λ` en UTF-8 fait 2 bytes (0xCE 0xBB) — comparer avec startsWith,
        // JAMAIS avec `trimmed[0] == 'λ'` (Zig interprète 'λ' comme codepoint u21,
        // pas comme byte).
        const is_unicode_lambda = std.mem.startsWith(u8, trimmed, "λ");
        const is_ascii_lambda = trimmed.len > 0 and trimmed[0] == '\\';
        if (is_unicode_lambda or is_ascii_lambda) {
            const prefix_len: usize = if (is_unicode_lambda) 2 else 1;

            // Cas A : λ(x, y) => body  ou  λ(x) -> body
            if (std.mem.indexOfScalarPos(u8, trimmed, prefix_len, '(')) |open| {
                if (std.mem.indexOfScalarPos(u8, trimmed, open + 1, ')')) |close| {
                    if (close + 1 < trimmed.len) {
                        const after = std.mem.trimLeft(u8, trimmed[close + 1 ..], " \t");
                        if (std.mem.startsWith(u8, after, "=>") or std.mem.startsWith(u8, after, "->")) {
                            const params_inner = std.mem.trim(u8, trimmed[open + 1 .. close], " \t");
                            const body_str = std.mem.trim(u8, after[2..], " \t");
                            if (params_inner.len == 0 or body_str.len == 0) return error.InvalidLambda;
                            var params_list: std.ArrayListUnmanaged([]const u8) = .{};
                            defer params_list.deinit(self.allocator);
                            var pit = std.mem.tokenizeAny(u8, params_inner, " ,");
                            while (pit.next()) |pname| try params_list.append(self.allocator, pname);
                            const body_id = try self.parseExpression(body_str);
                            return try self.store.lambdaNative(params_list.items, body_id);
                        }
                    }
                }
            }

            // Chercher séparateur : '.' en priorité, sinon '=>' / '->'
            var params_end: usize = 0;
            var body_start: usize = 0;
            var has_delim = false;

            if (std.mem.indexOfScalarPos(u8, trimmed, prefix_len, '.')) |dot_pos| {
                if (dot_pos > prefix_len) {
                    params_end = dot_pos;
                    body_start = dot_pos + 1;
                    has_delim = true;
                }
            }
            if (!has_delim) {
                var i: usize = prefix_len;
                while (i + 1 < trimmed.len) : (i += 1) {
                    if ((trimmed[i] == '=' or trimmed[i] == '-') and trimmed[i + 1] == '>') {
                        if (i > prefix_len) {
                            params_end = i;
                            body_start = i + 2;
                            has_delim = true;
                        }
                        break;
                    }
                }
            }
            if (!has_delim) return error.InvalidLambda;

            const param_str = std.mem.trim(u8, trimmed[prefix_len..params_end], " \t");
            const body_str = std.mem.trim(u8, trimmed[body_start..], " \t");
            if (param_str.len == 0 or body_str.len == 0) return error.InvalidLambda;

            // Multi-paramètres : λx y. body / λx y => body
            var params_list: std.ArrayListUnmanaged([]const u8) = .{};
            defer params_list.deinit(self.allocator);
            var pit = std.mem.tokenizeAny(u8, param_str, " ,");
            while (pit.next()) |pname| try params_list.append(self.allocator, pname);
            if (params_list.items.len == 0) return error.InvalidLambda;

            const body_id = try self.parseExpression(body_str);
            return try self.store.lambdaNative(params_list.items, body_id);
        }

        // Unicode : x² → x^2
        if (expr.containsSuperscript(trimmed)) {
            const normalized = try expr.normalizeUnicodePowers(trimmed, self.allocator);
            defer self.allocator.free(normalized);
            return self.parseExpression(normalized);
        }

        // SYNTAXE NATIVE : tout ce qui ne commence pas par '('
        if (trimmed[0] != '(') {
            var arena = std.heap.ArenaAllocator.init(self.allocator);
            defer arena.deinit();
            const sexpr = expr.nativeToSExpr(trimmed, arena.allocator()) catch {
                // Fallback : "func arg1 arg2" non parsable en infixe → wrapper S-expr
                if (std.mem.indexOfScalar(u8, trimmed, ' ') != null) {
                    const wrapped = std.fmt.allocPrint(self.allocator, "({s})", .{trimmed}) catch
                        return self.store.sym(trimmed);
                    defer self.allocator.free(wrapped);
                    return self.parseExpression(wrapped) catch self.store.sym(trimmed);
                }
                return self.store.sym(trimmed);
            };
            if (sexpr.len > 0 and sexpr[0] == '(') {
                // Forme composée → re-parser en Lisp (récursion sûre)
                const owned = try self.allocator.dupe(u8, sexpr);
                defer self.allocator.free(owned);
                return self.parseExpression(owned);
            }
            // Hex : 0x... ou 0X... (avant parseFloat qui accepte aussi 0x comme float C99)
            if (sexpr.len >= 3 and sexpr[0] == '0' and (sexpr[1] == 'x' or sexpr[1] == 'X')) {
                if (std.fmt.parseInt(i64, sexpr[2..], 16)) |val| {
                    return self.store.int(val);
                } else |_| {}
            }

            // Atome (nombre, identifiant, string) — interner duplique la chaîne ✓
            if (std.fmt.parseInt(i64, sexpr, 10)) |val| {
                return self.store.int(val);
            } else |_| {}

            // Flottant : "3.14"
            if (std.fmt.parseFloat(f64, sexpr)) |val| {
                return self.store.float(val);
            } else |_| {}

            // Booléens : "true" / "false"
            if (std.mem.eql(u8, sexpr, "true")) return self.store.boolean(true);
            if (std.mem.eql(u8, sexpr, "false")) return self.store.boolean(false);

            // Chaîne : "..."
            if (sexpr.len >= 2 and sexpr[0] == '"' and sexpr[sexpr.len - 1] == '"') {
                const raw = sexpr[1 .. sexpr.len - 1];
                const decoded = try expr.decodeEscapes(self.allocator, raw);
                defer self.allocator.free(decoded);
                const s = try self.store.interner.intern(decoded);
                return self.store.lit(.{ .str = s });
            }

            return self.store.sym(sexpr);
        }

        // 0. Hexadecimal : 0x ou 0X
        if (trimmed.len >= 3 and trimmed[0] == '0' and (trimmed[1] == 'x' or trimmed[1] == 'X')) {
            if (std.fmt.parseInt(i64, trimmed[2..], 16)) |val| {
                return self.store.int(val);
            } else |_| {}
        }

        // 1. Entier
        if (std.fmt.parseInt(i64, trimmed, 10)) |val| {
            return self.store.int(val);
        } else |_| {}

        // 2. Si commence par '(' → S-expression
        if (trimmed[0] == '(') {
            var depth: usize = 0;
            var i: usize = 0;
            while (i < trimmed.len) {
                if (trimmed[i] == '(') {
                    depth += 1;
                } else if (trimmed[i] == ')') {
                    depth -= 1;
                    if (depth == 0) break;
                }
                i += 1;
            }
            if (i >= trimmed.len or trimmed[i] != ')') return error.InvalidSyntax;

            const trailing = std.mem.trim(u8, trimmed[i + 1 ..], " \t");
            if (trailing.len > 0) {
                // Cas opérateur infixe après parenthèses : (X)^Y, (X)+Y, ...
                // → déléguer au Pratt parser natif qui gère la précédence.
                const op_chars = "^*+-/<>=";
                if (std.mem.indexOfScalar(u8, op_chars, trailing[0]) != null) {
                    var arena = std.heap.ArenaAllocator.init(self.allocator);
                    defer arena.deinit();
                    const sexpr = expr.nativeToSExpr(trimmed, arena.allocator()) catch {
                        return error.InvalidSyntax;
                    };
                    const owned = try self.allocator.dupe(u8, sexpr);
                    defer self.allocator.free(owned);
                    return self.parseExpression(owned);
                }

                // FIX 2026-10-12 (segfault test 'lambda courte λx.x') :
                // une ')' orpheline dans `trailing` (ex: "(X) dst_ptr)")
                // faisait boucler le fallback ci-dessous à l'infini — chaque
                // wrap ré-emballe sans jamais consommer la ')' en trop
                // (~1670 frames, +3 chars/tour → SIGSEGV allocateur).
                // Une ')' orpheline = erreur de syntaxe, pas un groupement.
                {
                    var bal: isize = 0;
                    for (trailing) |tc| {
                        if (tc == '(') { bal += 1; } else if (tc == ')') { bal -= 1; }
                        if (bal < 0) return error.InvalidSyntax;
                    }
                    if (bal != 0) return error.InvalidSyntax;
                }

                // Fallback : juxtaposition ((X) Y Z) → groupement
                const wrapped = try std.fmt.allocPrint(self.allocator, "({s} {s})", .{ trimmed[0 .. i + 1], trailing });
                defer self.allocator.free(wrapped);
                return self.parseExpression(wrapped);
            }

            const inner = std.mem.trim(u8, trimmed[1..i], " \\t");
            // Empty parentheses are the unit value, not an empty S-expression
            // (which would otherwise become an empty symbol and fail as unbound).
            if (inner.len == 0) return self.store.unitLit();
            return self.parseSExpr(inner);
        }

        // 3. NOUVEAU : Détecter les opérateurs infixes (^, +, -, *, /)
        // Priorité : ^ > * = / > + = -

        // Chercher ^ (puissance) - priorité la plus haute
        if (std.mem.indexOfScalar(u8, trimmed, '^')) |pos| {
            const lhs_str = std.mem.trim(u8, trimmed[0..pos], " ");
            const rhs_str = std.mem.trim(u8, trimmed[pos + 1 ..], " ");
            if (lhs_str.len > 0 and rhs_str.len > 0) {
                const lhs = try self.parseExpression(lhs_str);
                const rhs = try self.parseExpression(rhs_str);
                const pow_sym = try self.store.sym("^");
                return self.store.apply(pow_sym, &.{ lhs, rhs });
            }
        }

        // Chercher + ou - (binaire) - priorité la plus basse
        // Attention : ne pas confondre avec - unaire (ex: -5)
        var depth: usize = 0;
        var plus_pos: ?usize = null;
        var minus_pos: ?usize = null;
        var i: usize = 0;
        while (i < trimmed.len) {
            switch (trimmed[i]) {
                '(' => depth += 1,
                ')' => {
                    if (depth == 0) return error.InvalidSyntax;
                    depth -= 1;
                },
                '+', '-' => {
                    if (depth == 0 and i > 0) {
                        // Pas en début de chaîne (sinon c'est unaire)
                        if (trimmed[i] == '+') plus_pos = i else minus_pos = i;
                    }
                },
                else => {},
            }
            i += 1;
        }
        if (depth != 0) return error.InvalidSyntax;

        // Préférer + ou - le plus à droite (associativité à gauche)
        if (minus_pos) |pos| {
            const lhs_str = std.mem.trim(u8, trimmed[0..pos], " ");
            const rhs_str = std.mem.trim(u8, trimmed[pos + 1 ..], " ");
            if (lhs_str.len > 0 and rhs_str.len > 0) {
                const lhs = try self.parseExpression(lhs_str);
                const rhs = try self.parseExpression(rhs_str);
                const op_sym = try self.store.sym("-");
                return self.store.apply(op_sym, &.{ lhs, rhs });
            }
        }
        if (plus_pos) |pos| {
            const lhs_str = std.mem.trim(u8, trimmed[0..pos], " ");
            const rhs_str = std.mem.trim(u8, trimmed[pos + 1 ..], " ");
            if (lhs_str.len > 0 and rhs_str.len > 0) {
                const lhs = try self.parseExpression(lhs_str);
                const rhs = try self.parseExpression(rhs_str);
                const op_sym = try self.store.sym("+");
                return self.store.apply(op_sym, &.{ lhs, rhs });
            }
        }

        // Chercher * ou /
        depth = 0;
        i = 0;
        var mul_pos: ?usize = null;
        var div_pos: ?usize = null;
        while (i < trimmed.len) {
            switch (trimmed[i]) {
                '(' => depth += 1,
                ')' => {
                    if (depth == 0) return error.InvalidSyntax;
                    depth -= 1;
                },
                '*' => {
                    if (depth == 0) mul_pos = i;
                },
                '/' => {
                    if (depth == 0) div_pos = i;
                },
                else => {},
            }
            i += 1;
        }
        if (depth != 0) return error.InvalidSyntax;

        if (div_pos) |pos| {
            const lhs_str = std.mem.trim(u8, trimmed[0..pos], " ");
            const rhs_str = std.mem.trim(u8, trimmed[pos + 1 ..], " ");
            if (lhs_str.len > 0 and rhs_str.len > 0) {
                const lhs = try self.parseExpression(lhs_str);
                const rhs = try self.parseExpression(rhs_str);
                const op_sym = try self.store.sym("/");
                return self.store.apply(op_sym, &.{ lhs, rhs });
            }
        }
        if (mul_pos) |pos| {
            const lhs_str = std.mem.trim(u8, trimmed[0..pos], " ");
            const rhs_str = std.mem.trim(u8, trimmed[pos + 1 ..], " ");
            if (lhs_str.len > 0 and rhs_str.len > 0) {
                const lhs = try self.parseExpression(lhs_str);
                const rhs = try self.parseExpression(rhs_str);
                const op_sym = try self.store.sym("*");
                return self.store.apply(op_sym, &.{ lhs, rhs });
            }
        }

        // 4. Sinon → symbole simple
        return self.store.sym(trimmed);
    }

    fn parseSExpr(self: *ExprParser, inner: []const u8) anyerror!Id {
        self.parse_depth += 1;
        defer self.parse_depth -= 1;
        if (self.parse_depth > 500) return error.InvalidInput;
        // Forme infixe `if cond then a else b` : on delegue au parser
        // natif (Lexer + NativeParser) qui sait gerer if/then/else.
        // Sans ceci, parseSExpr tokenize `if`, `then`, `else` comme
        // des identifiers separes et construit un apply a 5 args, ce
        // qui echoue en ArityMismatch a l'eval.
        {
            const t = std.mem.trim(u8, inner, " \t");
            if (std.mem.startsWith(u8, t, "if ") and
                std.mem.indexOf(u8, t, " then ") != null and
                std.mem.indexOf(u8, t, " else ") != null)
            {
                return self.parseExpression(t);
            }
        }

        var tokens: std.ArrayListUnmanaged([]const u8) = .{};
        defer tokens.deinit(self.allocator);

        var depth: usize = 0;
        var start: usize = 0;
        var in_token = false;
        var in_str = false;
        var skip_next = false;
        for (inner, 0..) |ch, idx| {
            if (skip_next) {
                skip_next = false;
                continue;
            }
            if (in_str) {
                if (ch == '\\') {
                    // Bug fix 2026-11-10 : gérer les quotes échappés
                    // dans les strings. Sans ceci, `"\"name\"..."` est
                    // fragmenté au premier `\"`. Cf. cas run_tool avec
                    // body JSON.
                    skip_next = true;
                    continue;
                }
                if (ch == '"') in_str = false;
                continue;
            }
            switch (ch) {
                '"' => {
                    if (depth == 0 and !in_token) {
                        start = idx;
                        in_token = true;
                    }
                    in_str = true;
                },
                '(' => {
                    if (depth == 0 and !in_token) {
                        start = idx;
                        in_token = true;
                    }
                    depth += 1;
                },
                ')' => {
                    // A closing delimiter without an open group is malformed.
                    // Check before decrementing: depth is usize and must never wrap.
                    if (depth == 0) return error.InvalidSyntax;
                    depth -= 1;
                    if (depth == 0 and in_token) {
                        try tokens.append(self.allocator, inner[start .. idx + 1]);
                        in_token = false;
                        start = idx + 1;
                    }
                },
                ' ' => {
                    if (depth == 0 and in_token) {
                        try tokens.append(self.allocator, inner[start..idx]);
                        in_token = false;
                        start = idx + 1;
                    }
                },
                else => {
                    if (depth == 0 and !in_token) {
                        start = idx;
                        in_token = true;
                    }
                },
            }
        }
        // Reject unterminated nested expressions instead of treating them as unit.
        if (depth != 0) return error.InvalidSyntax;
        if (in_token) {
            try tokens.append(self.allocator, inner[start..]);
        }

        if (tokens.items.len == 0) return try self.store.sym("unit");

        if (platform.getenv("HEAVEN_DEBUG") != null) {
            const suspicious = std.mem.startsWith(u8, tokens.items[0], "(");
            if (suspicious) {
                platform.dbg("[PARSE-TOKENS] inner=<{s}> count={d}\\n", .{ inner, tokens.items.len });
                for (tokens.items, 0..) |tok, ti| {
                    platform.dbg("[PARSE-TOKENS] token[{d}]=<{s}>\\n", .{ ti, tok });
                }
            }
        }

        const first = tokens.items[0];
        //platform.dbg("[parseSExpr] first token: '{s}' (len={d})\n", .{ first, first.len });

        // Un trou en position de tête : pas une application.
        if (std.mem.eql(u8, first, "_")) {
            if (tokens.items.len == 1) return self.freshHole();
            return error.InvalidSyntax;
        }

        // Lambda inline multi-token : `\x. body` (body sur 1+ tokens)
        // Cas `["\x.", "x", "+", "1"]` pour `\x. x + 1`.
        // Doit être AVANT la détection infixe (sinon `+` court-circuite).
        if (first.len > 0 and (first[0] == '\\' or std.mem.startsWith(u8, first, "λ"))) {
            if (std.mem.indexOfScalar(u8, first, '.')) |dot_pos| {
                const prefix_len: usize = if (std.mem.startsWith(u8, first, "λ")) 2 else 1;
                if (dot_pos > prefix_len) {
                    const param = first[prefix_len..dot_pos];
                    const body_head = first[dot_pos + 1 ..];
                    var body_buf = std.ArrayListUnmanaged(u8){};
                    defer body_buf.deinit(self.allocator);
                    try body_buf.appendSlice(self.allocator, body_head);
                    for (tokens.items[1..]) |t| {
                        try body_buf.append(self.allocator, ' ');
                        try body_buf.appendSlice(self.allocator, t);
                    }
                    if (body_buf.items.len > 0) {
                        const body_id = try self.parseExpression(body_buf.items);
                        return try self.store.lambdaNative(&.{param}, body_id);
                    }
                }
            }
        }

        // Pre-negation unaire : `(- X)`. Delegue au parser natif qui
        // produit `(- 0 X)` ou le nombre negatif -N.
        if (tokens.items.len == 2 and std.mem.eql(u8, first, "-")) {
            var arena = std.heap.ArenaAllocator.init(self.allocator);
            defer arena.deinit();
            const sexpr = expr.nativeToSExpr(inner, arena.allocator()) catch {
                return error.InvalidSyntax;
            };
            const owned = try self.allocator.dupe(u8, sexpr);
            defer self.allocator.free(owned);
            return self.parseExpression(owned);
        }

        // DÉTECTION INFIXE : un opérateur au milieu → syntaxe infixe
        // (x + 3) → apply(x, [+, 3]) serait faux → déléguer au parser natif
        if (tokens.items.len > 1) {
            for (tokens.items[1..]) |tok| {
                if (isInfixOp(tok)) {
                    var arena = std.heap.ArenaAllocator.init(self.allocator);
                    defer arena.deinit();
                    const sexpr = expr.nativeToSExpr(inner, arena.allocator()) catch {
                        return error.InvalidSyntax;
                    };
                    const owned = try self.allocator.dupe(u8, sexpr);
                    defer self.allocator.free(owned);
                    return self.parseExpression(owned);
                }
            }
        }

        // Cas 1 : le premier token est une sous‑expression entre parenthèses
        if (first.len > 0 and first[0] == '(') {
            const func_id = try self.parseExpression(first);
            var args = std.ArrayListUnmanaged(Id){};
            defer args.deinit(self.allocator);
            for (tokens.items[1..]) |arg_tok| {
                if (std.mem.eql(u8, arg_tok, "_")) {
                    try args.append(self.allocator, try self.freshHole());
                } else {
                    try args.append(self.allocator, try self.parseExpression(arg_tok));
                }
            }
            // Cas trivial : `(X)` sans argument = juste X.
            // Sans ceci, ((1)) devient apply(int(1), []) qui ne s'evalue pas,
            // et ((+ 1 2)) devient apply(int(3), []).
            if (args.items.len == 0) return func_id;
            return self.store.apply(func_id, args.items);
        }

        // ─── Cas "λx.body" en un seul token (pas d'espace après λ) ───
        const is_unicode_lambda = std.mem.startsWith(u8, first, "λ");
        const is_ascii_lambda = first.len > 0 and first[0] == '\\';
        if ((is_unicode_lambda or is_ascii_lambda) and tokens.items.len == 1) {
            if (std.mem.indexOfScalar(u8, first, '.')) |dot_pos| {
                const prefix_len: usize = if (is_unicode_lambda) 2 else 1;
                if (dot_pos > prefix_len) {
                    const param = first[prefix_len..dot_pos];
                    const body_str = first[dot_pos + 1 ..];
                    if (param.len > 0 and body_str.len > 0) {
                        const body_id = try self.parseExpression(body_str);
                        return try self.store.lambdaNative(&.{param}, body_id);
                    }
                }
            }
        }

        // Cas 2 : lambda
        const is_lambda = std.mem.eql(u8, first, "λ") or
            std.mem.eql(u8, first, "\\") or
            std.mem.eql(u8, first, "lambda") or
            std.mem.eql(u8, first, "Lambda");

        if (is_lambda) {
            platform.dbg("[parseSExpr] detected lambda\n", .{});
            if (tokens.items.len < 3) return error.InvalidLambda;
            const body_str = tokens.items[tokens.items.len - 1];
            const body_id = try self.parseExpression(body_str);
            var params = tokens.items[1 .. tokens.items.len - 1];

            // Collecter les parametres AVANT le separateur '->' ou '=>'.
            // Sans ceci, (lambda v k -> body) ne capture que 'v' et
            // laisse 'k' et '->' comme params residuels -> UnboundVariable
            // sur 'k' dans le body.
            var end: usize = params.len;
            for (params, 0..) |p, i| {
                if (std.mem.eql(u8, p, "->") or std.mem.eql(u8, p, "=>") or std.mem.eql(u8, p, ".")) {
                    end = i;
                    break;
                }
                // 2026-10-29 : "y." (point collé au dernier param)
                if (p.len > 1 and p[p.len - 1] == '.') {
                    end = i + 1;
                    break;
                }
            }
            params = params[0..end];
            if (params.len == 0) return error.InvalidLambda;

            var params_list: std.ArrayListUnmanaged([]const u8) = .{};
            defer params_list.deinit(self.allocator);
            for (params) |pname| {
                // Nettoyer "y." → "y"
                if (pname.len > 1 and pname[pname.len - 1] == '.') {
                    try params_list.append(self.allocator, pname[0..pname.len - 1]);
                } else {
                    try params_list.append(self.allocator, pname);
                }
            }

            const result = try self.store.lambdaNative(params_list.items, body_id);
            platform.dbg("[parseSExpr] created lambda id = {d}\n", .{result});
            return result;
        }

        // QTT : let avec multiplicité
        //   (let-linear x v b)       — 1 usage exact
        //   (let-erased x v b)       — 0 usage
        //   (let-many   x v b)       — aucune contrainte
        //   (let linear x = v in b)  — forme "native" injectée en S-expr
        //   (let erased x = v in b)
        //   (let many   x = v in b)
        {
            var kw: ?[]const u8 = null;
            var qtt_name: []const u8 = "";
            var qtt_val: []const u8 = "";
            var qtt_body: ?expr.Id = null;

            if (std.mem.eql(u8, first, "let-linear") and tokens.items.len == 4) {
                kw = "linear";
                qtt_name = tokens.items[1];
                qtt_val = tokens.items[2];
                qtt_body = try self.parseExpression(tokens.items[3]);
            } else if (std.mem.eql(u8, first, "let-erased") and tokens.items.len == 4) {
                kw = "erased";
                qtt_name = tokens.items[1];
                qtt_val = tokens.items[2];
                qtt_body = try self.parseExpression(tokens.items[3]);
            } else if (std.mem.eql(u8, first, "let-many") and tokens.items.len == 4) {
                kw = "many";
                qtt_name = tokens.items[1];
                qtt_val = tokens.items[2];
                qtt_body = try self.parseExpression(tokens.items[3]);
            } else if (std.mem.eql(u8, first, "let") and tokens.items.len >= 7) {
                const k = tokens.items[1];
                const is_kw = std.mem.eql(u8, k, "linear") or std.mem.eql(u8, k, "erased") or std.mem.eql(u8, k, "many");
                if (is_kw and std.mem.eql(u8, tokens.items[3], "=") and std.mem.eql(u8, tokens.items[5], "in")) {
                    kw = k;
                    qtt_name = tokens.items[2];
                    qtt_val = tokens.items[4];

                    var body_buf = std.ArrayListUnmanaged(u8){};
                    defer body_buf.deinit(self.allocator);
                    for (tokens.items[6..], 0..) |t, i| {
                        if (i > 0) try body_buf.append(self.allocator, ' ');
                        try body_buf.appendSlice(self.allocator, t);
                    }
                    qtt_body = try self.parseExpression(body_buf.items);
                }
            }

            // `let x = v in body` sans QTT : au moins 6 tokens.
            if (kw == null and
                std.mem.eql(u8, first, "let") and
                tokens.items.len >= 6 and
                std.mem.eql(u8, tokens.items[2], "=") and
                std.mem.eql(u8, tokens.items[4], "in"))
            {
                const name_tok = tokens.items[1];
                const is_qtt_kw = std.mem.eql(u8, name_tok, "linear") or
                    std.mem.eql(u8, name_tok, "erased") or
                    std.mem.eql(u8, name_tok, "many");
                if (!is_qtt_kw) {
                    var body_buf = std.ArrayListUnmanaged(u8){};
                    defer body_buf.deinit(self.allocator);
                    for (tokens.items[5..], 0..) |t, i| {
                        if (i > 0) try body_buf.append(self.allocator, ' ');
                        try body_buf.appendSlice(self.allocator, t);
                    }
                    const val_id = try self.parseExpression(tokens.items[3]);
                    const body_id = try self.parseExpression(body_buf.items);
                    const name_sym = try self.store.interner.intern(name_tok);
                    return try self.store.bindSymWithBody(name_sym, val_id, body_id);
                }
            }

            if (kw) |k| {
                const b = qtt_body.?;
                const uses = expr.countSymUses(self.store, b, qtt_name);

                const ok = if (std.mem.eql(u8, k, "linear"))
                    uses == 1
                else if (std.mem.eql(u8, k, "erased"))
                    uses == 0
                else
                    true; // many : aucune contrainte

                if (!ok) return error.LinearViolation;

                // Audit 2026-11-09 : la valeur DOIT être parsée avant
                // de décider. `return b` avant parse laissait passer des
                // termes malformés sous `erased` sans erreur.
                const val_id = try self.parseExpression(qtt_val);

                // ERASURE : la valeur est parsée (syntaxe vérifiée),
                // mais pas liée et jamais évaluée au runtime.
                if (std.mem.eql(u8, k, "erased")) {
                    return b;
                }

                const name_sym = try self.store.interner.intern(qtt_name);
                // Représentation Core : bind(name, val, body)
                return try self.store.bindSymWithBody(name_sym, val_id, b);
            }
        }

        // Cas trivial : un seul token sans structure S-expr.
        // Deux sous-cas :
        //   - Litteral (1, 0xff, "hi", 3.14) -> valeur directe
        //   - Identifiant (target_os, foo)   -> appel zero-arg
        //     `(foo)` doit etre `apply(sym("foo"), [])` pour que les
        //     magics (target_os, etc.) s'evaluent.
        // Sans ceci, `(1) == 1` echouait (apply(int(1), []) non
        // evaluable) et `(target_os)` restait un symbole nu.
        if (tokens.items.len == 1) {
            // `first` est un identifiant pur (alphanum + _ + ?) → c'est
            // un appel 0-arg (magic ou fonction). Sinon (ex: "x+1",
            // "2*x"), deleguer a parseExpression qui sait parser
            // l'infixe.
            const is_pure_ident = blk: {
                if (first.len == 0) break :blk false;
                const c0 = first[0];
                if (!((c0 >= 'a' and c0 <= 'z') or
                      (c0 >= 'A' and c0 <= 'Z') or
                      c0 == '_' or c0 == '?')) break :blk false;
                for (first[1..]) |c| {
                    if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '?') {
                        break :blk false;
                    }
                }
                break :blk true;
            };
            if (is_pure_ident) {
                return self.store.apply(try self.store.sym(first), &.{});
            }
            return self.parseExpression(first);
        }

        // Cas 3 : application normale
        const func_id = try self.store.sym(first);
        var args = std.ArrayListUnmanaged(Id){};
        defer args.deinit(self.allocator);
        for (tokens.items[1..]) |arg_tok| {
            if (std.mem.eql(u8, arg_tok, "_")) {
                try args.append(self.allocator, try self.freshHole());
            } else {
                try args.append(self.allocator, try self.parseExpression(arg_tok));
            }
        }
        return self.store.apply(func_id, args.items);
    }

};

fn isInfixOp(tok: []const u8) bool {
    const ops = [_][]const u8{ "+", "-", "*", "/", "^", "%", "==", "!=", "<", ">", "<=", ">=", ">>>", "and", "or" };
    for (ops) |o| {
        if (std.mem.eql(u8, tok, o)) return true;
    }
    return false;
}

test "ExprParser rejects stray closing delimiters in infix scans" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var holes = hole_mod.HoleState.init(allocator);
    defer holes.deinit();
    var last_root: ?Id = null;
    var parser = ExprParser.init(&store, allocator, &holes, &last_root);

    try std.testing.expectError(error.InvalidSyntax, parser.parseExpression("x) + y"));
    try std.testing.expectError(error.InvalidSyntax, parser.parseExpression("x * y)"));
    try std.testing.expectError(error.InvalidSyntax, parser.parseExpression("x + (y"));
    try std.testing.expectError(error.InvalidSyntax, parser.parseExpression("x * (y"));
}

test "ExprParser rejects unbalanced delimiters in S-expression tokenization" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var holes = hole_mod.HoleState.init(allocator);
    defer holes.deinit();
    var last_root: ?Id = null;
    var parser = ExprParser.init(&store, allocator, &holes, &last_root);

    try std.testing.expectError(error.InvalidSyntax, parser.parseSExpr("f )"));
    try std.testing.expectError(error.InvalidSyntax, parser.parseSExpr("(f x"));
}

test "ExprParser parses empty parentheses as the unit literal" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var holes = hole_mod.HoleState.init(allocator);
    defer holes.deinit();
    var last_root: ?Id = null;
    var parser = ExprParser.init(&store, allocator, &holes, &last_root);

    const unit_id = try parser.parseExpression("()");
    try std.testing.expectEqual(expr.Tag.lit, store.get(unit_id).tag);
    try std.testing.expectEqual(@as(usize, 1), store.lits.items.len);
    try std.testing.expect(switch (store.lits.items[0]) {
        .unit => true,
        else => false,
    });
}

