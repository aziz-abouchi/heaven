const std = @import("std");
const platform = @import("platform");
const expr = @import("expr");
const types_mod = @import("types");
const Type = types_mod.Type;
const TypeSubst = types_mod.TypeSubst;
const Store = expr.Store;
const Id = expr.Id;
const Scope = @import("scope.zig").Scope;
const DiagnosticList = @import("diagnostics.zig").DiagnosticList;
const Position = @import("diagnostics.zig").Position;

pub const Typer = struct {
    store: *const Store,
    subst: TypeSubst,
    next_var: u32 = 0,
    diags: *DiagnosticList,
    type_env: std.StringHashMapUnmanaged(Type) = .{},
    fn_arity: std.StringHashMapUnmanaged(u32) = .{},
    msg_pool: std.ArrayListUnmanaged([]const u8) = .{},
    node_positions: ?*const std.AutoHashMapUnmanaged(Id, Position) = null,
    node_end_positions: ?*const std.AutoHashMapUnmanaged(Id, Position) = null,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator, store: *const Store, diags: *DiagnosticList) Typer {
        var self = Typer{
            .store = store,
            .subst = .{},
            .diags = diags,
            .allocator = allocator,
        };
        self.type_env.put(allocator, "+", 0) catch {};
        self.type_env.put(allocator, "-", 0) catch {};
        self.type_env.put(allocator, "print", 0) catch {};
        return self;
    }

    pub fn deinit(self: *Typer) void {
        self.subst.deinit(self.allocator);
        self.type_env.deinit(self.allocator);
        self.fn_arity.deinit(self.allocator);
        for (self.msg_pool.items) |m| self.allocator.free(m);
        self.msg_pool.deinit(self.allocator);
    }

    pub fn freshVar(self: *Typer) Type {
        const v = self.next_var;
        self.next_var += 1;
        return v;
    }

    /// Compte les params d'une lambda curryfiée : lambda(x, lambda(y, body)) -> 2
    fn countLambdaParams(self: *Typer, id: Id) u32 {
        var count: u32 = 0;
        var cur = id;
        while (cur != expr.NULL and cur < self.store.len()) {
            const n = self.store.get(cur);
            if (n.tag != .lambda) break;
            const body_slice = self.store.spanSliceConst(n.span_a);
            if (body_slice.len == 0) break;
            count += 1;
            const body_id = body_slice[0];
            // Continuer seulement si le body est encore une lambda (curryfiage)
            if (body_id < self.store.len() and self.store.get(body_id).tag == .lambda) {
                cur = body_id;
            } else {
                break;
            }
        }
        return count;
    }

    pub fn infer(self: *Typer, id: Id) Type {
        if (id == expr.NULL) return 0;
        if (id >= self.store.len()) return 0;
        // Inference depends on the mutable type_env and fn_arity maps.
        // A node-ID-only cache is unsound: the same Store node can be visited
        // under different bindings (including shadowing or incremental LSP
        // updates). Recompute until the cache key includes a stable typing
        // context and substitution version.
        return self.inferUncached(id);
    }

    fn inferUncached(self: *Typer, id: Id) Type {
        const node = self.store.get(id);
        switch (node.tag) {
            .lit => {
                const l = self.store.lits.items[node.aux];
                return switch (l) {
                    .int => 1, // Stub : on renvoie un ID de type arbitraire
                    .float => 2,
                    .str => 3,
                    .boolean => 4,
                    .unit => 0,
                    .runtime => 5,
                };
            },
            .sym => {
                const name = self.store.interner.resolve(node.payload);
                if (self.type_env.get(name)) |t| return t;
                return self.freshVar();
            },
            .apply => {
                // Typer ne peut pas muter le Store (référence const) :
                // la récursion ci-dessous ne peut donc pas invalider cette vue.
                const args = self.store.applyArgs(node);
                for (args) |arg| {
                    _ = self.infer(arg);
                }
                // Vérif arité : si le func est un .sym connu dans fn_arity,
                // comparer args.len à l'arité attendue.
                if (node.payload < self.store.len()) {
                    const fn_node = self.store.get(node.payload);
                    if (fn_node.tag == .sym) {
                        const fname = self.store.interner.resolve(fn_node.payload);
                        if (self.fn_arity.get(fname)) |expected| {
                            const got: u32 = @intCast(args.len);
                            if (got != expected) {
                                const pos: Position = if (self.node_positions) |map|
                                    map.get(id) orelse .{ .line = 0, .col = 0 }
                                else
                                    .{ .line = 0, .col = 0 };
                                const end_pos: Position = if (self.node_end_positions) |map|
                                    map.get(id) orelse pos
                                else
                                    pos;
                                const m_opt = std.fmt.allocPrint(
                                    self.allocator,
                                    "L'appel de '{s}' fournit {d} argument(s), alors que sa définition en exige {d}.",
                                    .{ fname, got, expected },
                                ) catch null;
                                var msg: []const u8 = "Nombre d'arguments incorrect : la fonction reçoit un nombre différent de celui attendu.";
                                if (m_opt) |allocated| {
                                    var retained = true;
                                    self.msg_pool.append(self.allocator, allocated) catch {
                                        retained = false;
                                        self.allocator.free(allocated);
                                    };
                                    if (retained) msg = allocated;
                                }
                                const help = if (got < expected)
                                    "Ajoutez les arguments manquants dans cet appel."
                                else
                                    "Retirez les arguments en trop ou vérifiez la définition de la fonction.";
                                self.diags.errDetailed(
                                    pos.line,
                                    pos.col,
                                    end_pos.line,
                                    end_pos.col,
                                    "E1002",
                                    msg,
                                    help,
                                );
                            }
                        }
                    }
                }
                return self.freshVar();
            },
            .bind => {
                const name = self.store.interner.resolve(node.payload);
                var val_type: Type = self.infer(node.aux);
                // bind stocke val en span_a[0] (cf. Store.bind l. 926-932)
                const bind_span = self.store.spanSliceConst(node.span_a);
                if (bind_span.len > 0) {
                    const val_id = bind_span[0];
                    if (val_id != expr.NULL and val_id < self.store.len()) {
                        val_type = self.infer(val_id);
                        const vnode = self.store.get(val_id);
                        if (vnode.tag == .lambda) {
                            const arity = self.countLambdaParams(val_id);
                            self.fn_arity.put(self.allocator, name, arity) catch {};
                        }
                    }
                }
                self.type_env.put(self.allocator, name, val_type) catch {};
                return val_type;
            },
            .relation => return 0,
            .hole => return self.freshVar(),
            // Tags ajoutés par ast_bridge pour eq_decl, fn_decl, var_decl, etc.
            .lambda => {
                _ = self.infer(node.aux); // inférer le body
                return self.freshVar();
            },
            .let, .letrec => {
                _ = self.infer(node.aux);
                return self.freshVar();
            },
            .fun => return self.freshVar(),
            // Littéraux alternatifs (post-lowering)
            .int, .float, .string, .true, .false, .var_tag => return self.freshVar(),
            // Fallback safe : pas de panic, juste un type frais.
            // Un tag inconnu ne doit pas tuer le check.
            else => return self.freshVar(),
        }
    }

    pub fn unify(self: *Typer, a: Type, b: Type) bool {
        if (a.eql(b)) return true;
        switch (a) {
            .var_t => |v| {
                self.subst.bind(v, b) catch {};
                return true;
            },
            else => {},
        }
        switch (b) {
            .var_t => |v| {
                self.subst.bind(v, a) catch {};
                return true;
            },
            else => {},
        }
        return false;
    }

    /// Run the HM engine over source roots in declaration order.
    /// Complete Core signatures are imported first; only builtins without
    /// authoritative contracts retain the explicit unknown type.
    fn isLambdaBinding(self: *Typer, id: Id) bool {
        if (id == expr.NULL or id >= self.store.len()) return false;
        const node = self.store.get(id);
        if (node.tag != .bind) return false;
        const children = node.span_a.slice(self.store.pool.items);
        if (children.len != 2) return false;
        const value_id = children[0];
        return value_id != expr.NULL and
            value_id < self.store.len() and
            self.store.get(value_id).tag == .lambda;
    }

    fn reportHmError(self: *Typer, err: anyerror, root_id: Id) void {
        const pos = if (self.node_positions) |map|
            map.get(root_id) orelse .{ .line = 0, .col = 0 }
        else
            .{ .line = 0, .col = 0 };
        const end_pos = if (self.node_end_positions) |map|
            map.get(root_id) orelse pos
        else
            pos;
        const code: []const u8 = switch (err) {
            error.UnboundVariable => "E2001",
            error.TypeMismatch => "E2002",
            error.ArityMismatch => "E2003",
            error.InvalidExprId => "E2004",
            error.UninitializedBinding => "E2005",
            else => "E2099",
        };
        const message = switch (err) {
            error.UnboundVariable => "Symbole non lié dans cette portée.",
            error.TypeMismatch => "Incompatibilité de types dans cette expression.",
            error.ArityMismatch => "Nombre d'arguments incompatible avec la fonction.",
            error.InvalidExprId => "Identifiant d'expression Core invalide.",
            error.UninitializedBinding => "Déclaration sans initialiseur : le type ne peut pas être inféré par le pont actuel.",
            error.ExtensionNotLowered => "Construction Core non prise en charge par l'inférence HM.",
            error.OutOfMemory => "Mémoire insuffisante pendant l'inférence HM.",
            error.StoreCapacityExceeded => "Capacité du Store Core dépassée pendant l'inférence HM.",
            else => "Erreur interne pendant l'inférence HM.",
        };
        self.diags.errDetailed(pos.line, pos.col, end_pos.line, end_pos.col, code, message, null);
    }

    pub fn checkRoots(self: *Typer, roots: []const Id) void {
        var engine = types_mod.Infer.init(self.store, self.allocator);
        defer engine.deinit();

        const unknown_type = @constCast(self.store).sym("?") catch {
            self.diags.err(0, 0, "Impossible d'initialiser les types des fonctions natives.");
            return;
        };
        for (Scope.builtin_names) |name| {
            engine.env.put(name, unknown_type) catch {
                self.diags.err(0, 0, "Mémoire insuffisante pendant l'initialisation des types natifs.");
                return;
            };
        }

        const arrow_sym = @constCast(self.store).sym("->") catch {
            self.diags.err(0, 0, "Impossible de construire le constructeur de fonction.");
            return;
        };

        // Import authoritative Core signatures into the HM environment.
        // A missing parameter or result type means the signature is partial:
        // do not manufacture a type for it. QTT quantities remain in the
        // Core signature and are not erased or reinterpreted by HM.
        for (self.store.function_signatures.items) |signature| {
            const function_name = self.store.interner.resolve(signature.name);
            const result_ty = signature.return_type orelse {
                // A declared but incomplete native contract must not inherit
                // the permissive unknown placeholder from builtin_names.
                engine.env.remove(function_name);
                continue;
            };
            var complete = true;
            for (signature.params) |parameter| {
                if (parameter.ty == null) {
                    complete = false;
                    break;
                }
            }
            if (!complete) {
                engine.env.remove(function_name);
                continue;
            }

            var function_ty = result_ty;
            var index = signature.params.len;
            while (index > 0) {
                index -= 1;
                const parameter_ty = signature.params[index].ty.?;
                function_ty = @constCast(self.store).apply(
                    arrow_sym,
                    &.{ parameter_ty, function_ty },
                ) catch {
                    self.diags.err(0, 0, "Impossible de construire une signature HM depuis Core.");
                    return;
                };
            }
            engine.env.put(function_name, function_ty) catch {
                self.diags.err(0, 0, "Mémoire insuffisante pendant l'import des signatures Core.");
                return;
            };
        }

        // These three builtins have fixed, first-order Boolean contracts.
        // Keep the remaining native surface explicitly unknown until its
        // runtime implementation and arity have an authoritative signature.
        const bool_ty = @constCast(self.store).sym("Bool") catch {
            self.diags.err(0, 0, "Impossible de construire le type Bool.");
            return;
        };
        const bool_to_bool = @constCast(self.store).apply(arrow_sym, &.{ bool_ty, bool_ty }) catch {
            self.diags.err(0, 0, "Impossible de construire la signature native de not.");
            return;
        };
        if (engine.env.get("not") == unknown_type) {
            engine.env.put("not", bool_to_bool) catch {
                self.diags.err(0, 0, "Mémoire insuffisante pendant l'enregistrement de not.");
                return;
            };
        }
        const bool_to_bool_to_bool = @constCast(self.store).apply(arrow_sym, &.{ bool_ty, bool_to_bool }) catch {
            self.diags.err(0, 0, "Impossible de construire la signature native des opérateurs booléens.");
            return;
        };
        if (engine.env.get("and") == unknown_type) {
            engine.env.put("and", bool_to_bool_to_bool) catch {
                self.diags.err(0, 0, "Mémoire insuffisante pendant l'enregistrement de and.");
                return;
            };
        }
        if (engine.env.get("or") == unknown_type) {
            engine.env.put("or", bool_to_bool_to_bool) catch {
                self.diags.err(0, 0, "Mémoire insuffisante pendant l'enregistrement de or.");
                return;
            };
        }
        // Core lowering emits symbolic operators, not the source-level
        // builtin names. Register both spellings against the same contracts.
        if (engine.env.get("!") == null) {
            engine.env.put("!", bool_to_bool) catch {
                self.diags.err(0, 0, "Mémoire insuffisante pendant l'enregistrement de !.");
                return;
            };
        }
        if (engine.env.get("&") == null) {
            engine.env.put("&", bool_to_bool_to_bool) catch {
                self.diags.err(0, 0, "Mémoire insuffisante pendant l'enregistrement de &.");
                return;
            };
        }
        if (engine.env.get("|") == null) {
            engine.env.put("|", bool_to_bool_to_bool) catch {
                self.diags.err(0, 0, "Mémoire insuffisante pendant l'enregistrement de |.");
                return;
            };
        }

        var root_index: usize = 0;
        while (root_index < roots.len) {
            const root_id = roots[root_index];
            if (root_id == expr.NULL or root_id >= self.store.len()) {
                self.reportHmError(error.InvalidExprId, root_id);
                root_index += 1;
                continue;
            }

            const root_tag = self.store.get(root_id).tag;
            // Type/effect/actor declarations are marker symbols, not values.
            if (root_tag != .bind and root_tag != .apply) {
                root_index += 1;
                continue;
            }

            if (root_tag == .bind and self.isLambdaBinding(root_id)) {
                // Consecutive top-level function equations form one recursive
                // HM group. Values and non-function roots remain sequencing
                // boundaries; this avoids accidentally making the whole module
                // monomorphic during inference.
                var group_end = root_index + 1;
                while (group_end < roots.len and self.isLambdaBinding(roots[group_end])) : (group_end += 1) {}

                engine.registerTopLevelBindingGroup(roots[root_index..group_end]) catch |err| {
                    self.reportHmError(err, root_id);
                };
                root_index = group_end;
                continue;
            }

            const result = if (root_tag == .bind)
                engine.registerTopLevelBinding(root_id)
            else
                engine.typeOfIsolated(root_id);

            result catch |err| self.reportHmError(err, root_id);
            root_index += 1;
        }
    }

    pub fn checkAll(self: *Typer) void {
        const count = self.store.len();
        var i: u32 = 0;
        while (i < count) : (i += 1) {
            _ = self.infer(i);
        }
    }

    pub fn typeOf(self: *Typer, id: Id) []const u8 {
        const t = self.infer(id);
        return switch (t) {
            .int_t => "i64",
            .float_t => "f64",
            .bool_t => "Bool",
            .string_t => "String",
            .unit_t => "()",
            .var_t => "?",
            .arrow => "fn",
            .forall => "∀",
        };
    }
};

test "typer reports arity mismatch on apply and inside bind body" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    const body_ok = try store.int(1);
    const fn_lam = try store.lambda(&.{ "x", "y" }, body_ok);
    _ = try store.bind("add2", fn_lam);

    const a1 = try store.int(10);
    const a2 = try store.int(20);
    const bad_call = try store.apply(try store.sym("add2"), &.{ a1 });
    _ = try store.bind("caller", bad_call);
    _ = try store.apply(try store.sym("add2"), &.{ a1, a2 });

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();
    typer.checkAll();

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E1002", diags.items.items[0].code);
    try std.testing.expect(diags.items.items[0].help != null);
}

test "typer uses node_positions for arity mismatch diagnostics" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var positions = std.AutoHashMapUnmanaged(Id, Position){};
    defer positions.deinit(allocator);
    var end_positions = std.AutoHashMapUnmanaged(Id, Position){};
    defer end_positions.deinit(allocator);

    const fn_lam = try store.lambda(&.{ "x" }, try store.int(0));
    _ = try store.bind("id1", fn_lam);
    const call_id = try store.apply(try store.sym("id1"), &.{});
    try positions.put(allocator, call_id, .{ .line = 11, .col = 4 });
    try end_positions.put(allocator, call_id, .{ .line = 11, .col = 12 });

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();
    typer.node_positions = &positions;
    typer.node_end_positions = &end_positions;
    typer.checkAll();

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqual(@as(u32, 11), diags.items.items[0].start.line);
    try std.testing.expectEqual(@as(u32, 4), diags.items.items[0].start.col);
    try std.testing.expectEqual(@as(u32, 12), diags.items.items[0].end.col);
}

test "typer checkAll deduplicates arity mismatch inside bind body" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    const fn_lam = try store.lambda(&.{ "x", "y" }, try store.int(0));
    _ = try store.bind("add2", fn_lam);
    const bad_call = try store.apply(try store.sym("add2"), &.{ try store.int(1) });
    _ = try store.bind("bad", bad_call);

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();
    typer.checkAll();

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E1002", diags.items.items[0].code);
    try std.testing.expect(diags.items.items[0].help != null);
}
test "typer checkAll deduplicates repeated references with node_positions" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var positions = std.AutoHashMapUnmanaged(Id, Position){};
    defer positions.deinit(allocator);

    const fn_lam = try store.lambda(&.{ "x", "y" }, try store.int(0));
    _ = try store.bind("add2", fn_lam);

    const bad_call = try store.apply(try store.sym("add2"), &.{ try store.int(1) });
    try positions.put(allocator, bad_call, .{ .line = 7, .col = 9 });

    _ = try store.bind("first_use", bad_call);
    _ = try store.bind("second_use", bad_call);

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();
    typer.node_positions = &positions;
    typer.checkAll();

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqual(@as(u32, 7), diags.items.items[0].start.line);
    try std.testing.expectEqual(@as(u32, 9), diags.items.items[0].start.col);
}


test "typer does not reuse a node type across mutable environments" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    const symbol = try store.sym("contextual_value");
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    try typer.type_env.put(allocator, "contextual_value", 41);
    try std.testing.expectEqual(@as(Type, 41), typer.infer(symbol));

    // Rebind the same symbol node. A cache keyed only by node ID would return
    // 41 here, despite the typing environment now assigning 73.
    try typer.type_env.put(allocator, "contextual_value", 73);
    try std.testing.expectEqual(@as(Type, 73), typer.infer(symbol));
}


test "Typer checkRoots uses persistent HM bindings and reports type errors" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const x = try store.sym("x");
    const one = try store.int(1);
    const increment_body = try store.binop("+", x, one);
    const increment_fn = try store.lambdaNative(&.{"x"}, increment_body);
    const declaration = try store.bind("increment", increment_fn);

    const increment_sym = try store.sym("increment");
    const invalid_call = try store.lowerRec(try store.apply(increment_sym, &.{try store.boolean(true)}));
    const roots = [_]Id{ declaration, invalid_call };

    typer.checkRoots(&roots);

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E2002", diags.items.items[0].code);
}

 
test "Typer checkRoots infers mutually recursive top-level function groups" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const even_arg = try store.sym("even_arg");
    const odd_ref = try store.sym("odd_group");
    const even_body = try store.apply(odd_ref, &.{even_arg});
    const even_fn = try store.lambdaNative(&.{"even_arg"}, even_body);
    const even_decl = try store.bind("even_group", even_fn);

    const odd_arg = try store.sym("odd_arg");
    const odd_body = try store.sym("odd_arg");
    const odd_fn = try store.lambdaNative(&.{"odd_arg"}, odd_body);
    const odd_decl = try store.bind("odd_group", odd_fn);

    const even_int = try store.lowerRec(
        try store.apply(try store.sym("even_group"), &.{try store.int(1)}),
    );
    const odd_bool = try store.lowerRec(
        try store.apply(try store.sym("odd_group"), &.{try store.boolean(true)}),
    );
    const roots = [_]Id{ even_decl, odd_decl, even_int, odd_bool };

    typer.checkRoots(&roots);

    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
}


 
 
test "Typer checkRoots accepts multiple equations for one function" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const first_arg = try store.sym("equation_x");
    const first = try store.bind(
        "equation_id",
        try store.lambdaNative(&.{"equation_x"}, first_arg),
    );
    const second_arg = try store.sym("equation_y");
    const second = try store.bind(
        "equation_id",
        try store.lambdaNative(&.{"equation_y"}, second_arg),
    );
    const int_call = try store.lowerRec(
        try store.apply(try store.sym("equation_id"), &.{try store.int(5)}),
    );
    const bool_call = try store.lowerRec(
        try store.apply(try store.sym("equation_id"), &.{try store.boolean(false)}),
    );
    const roots = [_]Id{ first, second, int_call, bool_call };

    typer.checkRoots(&roots);

    try std.testing.expectEqual(@as(usize, 0), diags.items.items.len);
}


test "Typer checkRoots reports type errors inside recursive function groups" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const f_arg = try store.sym("group_f_arg");
    const f_body = try store.binop("+", f_arg, try store.int(1));
    const f_fn = try store.lambdaNative(&.{"group_f_arg"}, f_body);
    const f_decl = try store.bind("group_f", f_fn);

    const f_call = try store.apply(try store.sym("group_f"), &.{try store.boolean(true)});
    const g_fn = try store.lambdaNative(&.{"group_g_arg"}, f_call);
    const g_decl = try store.bind("group_g", g_fn);

    const roots = [_]Id{ f_decl, g_decl };
    typer.checkRoots(&roots);

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E2002", diags.items.items[0].code);
}


test "Typer checkRoots imports complete Core function signatures" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const bool_ty = try store.sym("Bool");
    const parameter_name = try store.interner.intern("value");
    try store.setFunctionSignature(
        "native_checked",
        &.{.{ .name = parameter_name, .ty = bool_ty }},
        bool_ty,
    );

    const true_value = try store.boolean(true);
    const integer = try store.int(1);
    const valid_call = try store.apply(try store.sym("native_checked"), &.{true_value});
    const invalid_call = try store.apply(try store.sym("native_checked"), &.{integer});
    const roots = [_]Id{ valid_call, invalid_call };

    typer.checkRoots(&roots);

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E2002", diags.items.items[0].code);
}

test "Typer checkRoots imports multi-parameter Core signatures as curried arrows" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const bool_ty = try store.sym("Bool");
    const first_name = try store.interner.intern("first");
    const second_name = try store.interner.intern("second");
    try store.setFunctionSignature(
        "native_select",
        &.{
            .{ .name = first_name, .ty = bool_ty },
            .{ .name = second_name, .ty = bool_ty },
        },
        bool_ty,
    );

    const yes = try store.boolean(true);
    const no = try store.boolean(false);
    const integer = try store.int(0);
    const valid = try store.apply(try store.sym("native_select"), &.{ yes, no });
    const invalid_second = try store.apply(try store.sym("native_select"), &.{ yes, integer });
    const roots = [_]Id{ valid, invalid_second };

    typer.checkRoots(&roots);

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E2002", diags.items.items[0].code);
}

test "Typer checkRoots does not invent types for partial Core signatures" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const parameter_name = try store.interner.intern("value");
    const bool_ty = try store.sym("Bool");
    try store.setFunctionSignature(
        "print",
        &.{.{ .name = parameter_name, .ty = null }},
        bool_ty,
    );

    const argument = try store.boolean(true);
    const call = try store.apply(try store.sym("print"), &.{argument});
    typer.checkRoots(&.{call});

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E2001", diags.items.items[0].code);
}

test "Typer checkRoots enforces known Boolean builtin signatures" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const true_value = try store.boolean(true);
    const false_value = try store.boolean(false);
    const integer = try store.int(1);
    const valid_not = try store.apply(try store.sym("not"), &.{true_value});
    const invalid_not = try store.apply(try store.sym("not"), &.{integer});
    const valid_and = try store.apply(try store.sym("and"), &.{ true_value, false_value });
    const invalid_and = try store.apply(try store.sym("and"), &.{ true_value, integer });
    const valid_or = try store.apply(try store.sym("or"), &.{ false_value, true_value });
    const invalid_or = try store.apply(try store.sym("or"), &.{ integer, true_value });
    const roots = [_]Id{ valid_not, invalid_not, valid_and, invalid_and, valid_or, invalid_or };

    typer.checkRoots(&roots);

    try std.testing.expectEqual(@as(usize, 3), diags.items.items.len);
    for (diags.items.items) |diagnostic|
        try std.testing.expectEqualStrings("E2002", diagnostic.code);
}

test "Typer checkRoots enforces lowered symbolic Boolean operators" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const yes = try store.boolean(true);
    const no = try store.boolean(false);
    const integer = try store.int(1);

    const valid_not = try store.apply(try store.sym("!"), &.{yes});
    const invalid_not = try store.apply(try store.sym("!"), &.{integer});
    const valid_and = try store.apply(try store.sym("&"), &.{ yes, no });
    const invalid_and = try store.apply(try store.sym("&"), &.{ integer, no });
    const valid_or = try store.apply(try store.sym("|"), &.{ no, yes });
    const invalid_or = try store.apply(try store.sym("|"), &.{ yes, integer });

    typer.checkRoots(&.{ valid_not, invalid_not, valid_and, invalid_and, valid_or, invalid_or });

    try std.testing.expectEqual(@as(usize, 3), diags.items.items.len);
    for (diags.items.items) |diagnostic|
        try std.testing.expectEqualStrings("E2002", diagnostic.code);
}

test "Typer checkRoots types modulo as an integer operator" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const boolean = try store.boolean(true);
    const valid = try store.apply(try store.sym("%"), &.{ one, two });
    const invalid = try store.apply(try store.sym("%"), &.{ one, boolean });

    typer.checkRoots(&.{ valid, invalid });

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E2002", diags.items.items[0].code);
}

test "Typer checkRoots reports uninitialized declarations distinctly" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();
    const declaration = try store.bind("pending", expr.NULL);
    typer.checkRoots(&.{declaration});
    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E2005", diags.items.items[0].code);
}

test "Typer checkRoots reports unbound symbols instead of inventing a type" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    const missing = try store.sym("not_declared");
    const declaration = try store.bind("uses_missing", missing);
    typer.checkRoots(&.{declaration});

    try std.testing.expectEqual(@as(usize, 1), diags.items.items.len);
    try std.testing.expectEqualStrings("E2001", diags.items.items[0].code);
}
