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
    const ArityReport = struct { expected: u32, got: u32 };
    store: *const Store,
    subst: TypeSubst,
    next_var: u32 = 0,
    diags: *DiagnosticList,
    type_env: std.StringHashMapUnmanaged(Type) = .{},
    fn_arity: std.StringHashMapUnmanaged(u32) = .{},
    reported_arity: std.AutoHashMapUnmanaged(Id, ArityReport) = .{},
    msg_pool: std.ArrayListUnmanaged([]const u8) = .{},
    node_positions: ?*const std.AutoHashMapUnmanaged(Id, Position) = null,
    node_end_positions: ?*const std.AutoHashMapUnmanaged(Id, Position) = null,
    allocator: std.mem.Allocator,
    allocation_failed: bool = false,

    pub fn init(allocator: std.mem.Allocator, store: *const Store, diags: *DiagnosticList) Typer {
        var self = Typer{
            .store = store,
            .subst = .{},
            .diags = diags,
            .allocator = allocator,
        };
        self.type_env.put(allocator, "+", 0) catch { self.allocation_failed = true; };
        self.type_env.put(allocator, "-", 0) catch { self.allocation_failed = true; };
        self.type_env.put(allocator, "print", 0) catch { self.allocation_failed = true; };
        return self;
    }

    pub fn deinit(self: *Typer) void {
        self.subst.deinit(self.allocator);
        self.type_env.deinit(self.allocator);
        self.fn_arity.deinit(self.allocator);
        self.reported_arity.deinit(self.allocator);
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
        // An earlier allocation failure invalidates the typing result. Do not
        // continue traversing the Store or emit diagnostics from partial state.
        if (self.allocation_failed or self.diags.allocation_failed) return 0;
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
                    if (self.allocation_failed or self.diags.allocation_failed) break;
                    _ = self.infer(arg);
                }
                if (self.allocation_failed or self.diags.allocation_failed) return 0;
                // Vérif arité : si le func est un .sym connu dans fn_arity,
                // comparer args.len à l'arité attendue.
                if (node.payload < self.store.len()) {
                    const fn_node = self.store.get(node.payload);
                    if (fn_node.tag == .sym) {
                        const fname = self.store.interner.resolve(fn_node.payload);
                        if (self.fn_arity.get(fname)) |expected| {
                            const got: u32 = @intCast(args.len);
                            if (got != expected) {
                                const previous = self.reported_arity.get(id);
                                if (previous) |report| {
                                    if (report.expected == expected and report.got == got) return self.freshVar();
                                }
                                self.reported_arity.put(self.allocator, id, .{ .expected = expected, .got = got }) catch {
                                    self.allocation_failed = true;
                                    return 0;
                                };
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
                if (self.allocation_failed or self.diags.allocation_failed) return 0;
                // bind stocke val en span_a[0] (cf. Store.bind l. 926-932)
                const bind_span = self.store.spanSliceConst(node.span_a);
                if (bind_span.len > 0) {
                    const val_id = bind_span[0];
                    if (val_id != expr.NULL and val_id < self.store.len()) {
                        val_type = self.infer(val_id);
                        if (self.allocation_failed or self.diags.allocation_failed) return 0;
                        const vnode = self.store.get(val_id);
                        if (vnode.tag == .lambda) {
                            const arity = self.countLambdaParams(val_id);
                            self.fn_arity.put(self.allocator, name, arity) catch { self.allocation_failed = true; };
                        }
                    }
                }
                self.type_env.put(self.allocator, name, val_type) catch { self.allocation_failed = true; };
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

    pub fn checkAll(self: *Typer) void {
        const count = self.store.len();
        var i: u32 = 0;
        // Once an allocation failure makes the result incomplete, further
        // inference cannot restore soundness. Stop instead of spending more
        // work and potentially generating more incomplete diagnostics.
        while (i < count and !self.allocation_failed and !self.diags.allocation_failed) : (i += 1) {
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

test "typer reports allocation failure instead of silently dropping bindings" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var backing: [0]u8 = .{};
    var fixed = std.heap.FixedBufferAllocator.init(&backing);
    var typer = Typer.init(fixed.allocator(), &store, &diags);
    defer typer.deinit();

    try std.testing.expect(typer.allocation_failed);
}

test "typer stops inference after an allocation failure" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    const symbol = try store.sym("must_not_be_inferred");
    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();

    typer.allocation_failed = true;
    try std.testing.expectEqual(@as(Type, 0), typer.infer(symbol));
    try std.testing.expectEqual(@as(u32, 0), typer.next_var);

    typer.allocation_failed = false;
    diags.allocation_failed = true;
    try std.testing.expectEqual(@as(Type, 0), typer.infer(symbol));
    try std.testing.expectEqual(@as(u32, 0), typer.next_var);
}
