const std = @import("std");
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;
const Tag = expr.Tag;
const Lit = expr.Lit;

const elab = @import("elab");
const TypeChecker = elab.TypeChecker;
const TypingContext = elab.TypingContext;

// ═══════════════════════════════════════════════════════════════════════════════
// HINDLEY-MILNER TYPE INFERENCE
//
// L'inférence ne manipule que les 6 primitives. Si une extension arrive,
// c'est un bug : elle aurait dû être lowered avant l'appel à typeOf().
//
// Type encoding :
//   int_t      → sym("Int")
//   float_t    → sym("Float")
//   bool_t     → sym("Bool")
//   str_t      → sym("String")
//   unit_t     → sym("Unit")
//   unknown_t  → sym("?")
//   func_t     → apply(sym("->"), [arg_t, ret_t])
//   relation_t → apply(sym("Relation"), [])
//   list_t     → apply(sym("List"), [elem_t])
// ═══════════════════════════════════════════════════════════════════════════════

pub const Type = expr.Id;
pub const TypeSubst = std.StringHashMapUnmanaged(Type);

pub const DependentChecker = struct {
    pub fn init(allocator: std.mem.Allocator) DependentChecker {
        _ = allocator;
        return .{};
    }
    pub fn deinit(self: *DependentChecker) void {
        _ = self;
    }

    // These constructors previously returned the same sentinel (0), which
    // made unsupported dependent-type operations look successful.
    // Fail closed until the representation and checker are implemented.
    pub fn vecType(self: *DependentChecker, n: i64, elem_type: u32) error{ExtensionNotLowered}!u32 {
        _ = self;
        _ = n;
        _ = elem_type;
        return error.ExtensionNotLowered;
    }
    pub fn piType(self: *DependentChecker, param: []const u8, dom: u32, cod: u32) error{ExtensionNotLowered}!u32 {
        _ = self;
        _ = param;
        _ = dom;
        _ = cod;
        return error.ExtensionNotLowered;
    }
    pub fn sigmaType(self: *DependentChecker, param: []const u8, fst: u32, snd: u32) error{ExtensionNotLowered}!u32 {
        _ = self;
        _ = param;
        _ = fst;
        _ = snd;
        return error.ExtensionNotLowered;
    }
    pub fn checkVecAppend(self: *DependentChecker, n: i64, m: i64, elem_type: u32) error{ExtensionNotLowered}!u32 {
        _ = self;
        _ = n;
        _ = m;
        _ = elem_type;
        return error.ExtensionNotLowered;
    }
    pub fn formatJudgment(vt: u32, allocator: std.mem.Allocator) error{ExtensionNotLowered}![]u8 {
        _ = vt;
        _ = allocator;
        return error.ExtensionNotLowered;
    }
};

pub const Quantity = enum {
    zero,
    one,
    many,

    pub fn format(self: Quantity) []const u8 {
        return switch (self) {
            .zero => "0",
            .one => "1",
            .many => "many",
        };
    }
};

test "typeSize counts only actual applied type arguments" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const list = try store.sym("List");
    const string = try store.sym("String");
    const list_string = try store.apply(list, &.{string});
    try std.testing.expectEqual(@as(u32, 24), typeSize(allocator, &store, list_string));

    const tuple = try store.sym("Tuple");
    const int = try store.sym("Int");
    const boolean = try store.sym("Bool");
    const tuple_type = try store.apply(tuple, &.{ int, boolean });
    try std.testing.expectEqual(@as(u32, 9), typeSize(allocator, &store, tuple_type));
}

pub const TypeSizeError = error{
    InvalidExprId,
    InvalidSymbolId,
    InvalidTypeShape,
    CyclicType,
    SizeOverflow,
    ExtensionNotLowered,
    OutOfMemory,
};

/// Calcule la taille structurelle d'un type Core connu.
/// Ce résultat n'est pas une disposition mémoire ABI.
pub fn typeSizeChecked(
    allocator: std.mem.Allocator,
    store: *const Store,
    ty: Type,
) TypeSizeError!u32 {
    const Work = struct {
        id: Id,
        exit: bool = false,
    };
    var pending = std.ArrayListUnmanaged(Work){};
    defer pending.deinit(allocator);
    var active = std.AutoHashMapUnmanaged(Id, void){};
    defer active.deinit(allocator);

    try pending.append(allocator, .{ .id = ty });
    var total: u32 = 0;

    while (pending.items.len != 0) {
        const work = pending.pop().?;
        if (work.exit) {
            _ = active.remove(work.id);
            continue;
        }

        if (work.id == expr.NULL or work.id >= store.len())
            return error.InvalidExprId;
        if (active.contains(work.id))
            return error.CyclicType;

        const node = store.get(work.id);
        switch (node.tag) {
            .sym => {
                if (node.payload >= store.interner.list.items.len)
                    return error.InvalidSymbolId;
                const name = store.interner.resolve(node.payload);
                const size: u32 = if (std.mem.eql(u8, name, "Int")) 8 else if (std.mem.eql(u8, name, "Bool")) 1 else if (std.mem.eql(u8, name, "Float")) 8 else if (std.mem.eql(u8, name, "Unit")) 0 else if (std.mem.eql(u8, name, "String")) 16 else 1;
                total = std.math.add(u32, total, size) catch return error.SizeOverflow;
            },
            .apply => {
                if (node.payload == expr.NULL or node.payload >= store.len())
                    return error.InvalidExprId;
                const func_node = store.get(node.payload);
                if (func_node.tag != .sym)
                    return error.InvalidTypeShape;
                if (func_node.payload >= store.interner.list.items.len)
                    return error.InvalidSymbolId;

                const span_start: usize = node.span_a.start;
                const span_len: usize = node.span_a.len;
                if (span_start > store.pool.items.len or span_len > store.pool.items.len - span_start)
                    return error.InvalidExprId;
                const all_args = store.pool.items[span_start .. span_start + span_len];
                const args = if (all_args.len != 0 and all_args[0] == node.payload) all_args[1..] else all_args;
                const func_name = store.interner.resolve(func_node.payload);

                var children: []const Id = &.{};
                var overhead: u32 = 0;
                if (std.mem.eql(u8, func_name, "List")) {
                    if (args.len != 1) return error.InvalidTypeShape;
                    children = args;
                    overhead = 8;
                } else if (std.mem.eql(u8, func_name, "Tuple")) {
                    children = args;
                } else if (std.mem.eql(u8, func_name, "->")) {
                    if (args.len != 2) return error.InvalidTypeShape;
                    children = args;
                } else {
                    return error.ExtensionNotLowered;
                }

                for (children) |child| {
                    if (child == expr.NULL or child >= store.len())
                        return error.InvalidExprId;
                }
                total = std.math.add(u32, total, overhead) catch return error.SizeOverflow;
                try active.put(allocator, work.id, {});
                errdefer _ = active.remove(work.id);
                try pending.append(allocator, .{ .id = work.id, .exit = true });
                var i = children.len;
                while (i > 0) {
                    i -= 1;
                    try pending.append(allocator, .{ .id = children[i] });
                }
            },
            else => return error.ExtensionNotLowered,
        }
    }
    return total;
}

/// Compatibilité historique : les appelants qui ne peuvent pas propager
/// d'erreur conservent le fallback conservateur 1. Préférer typeSizeChecked.
pub fn typeSize(allocator: std.mem.Allocator, store: *const Store, ty: Type) u32 {
    return typeSizeChecked(allocator, store, ty) catch 1;
}

fn saturatingSizeAdd(left: u32, right: u32) u32 {
    return if (right > std.math.maxInt(u32) - left) std.math.maxInt(u32) else left + right;
}

test "typeSize rejects malformed Core and interner references without panicking" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const bad_symbol = try store.sym("Int");
    var symbol_node = store.get(bad_symbol);
    symbol_node.payload = @intCast(store.interner.list.items.len);
    store.set(bad_symbol, symbol_node);
    try std.testing.expectEqual(@as(u32, 1), typeSize(allocator, &store, bad_symbol));
    try std.testing.expectEqual(@as(u32, 1), typeSize(allocator, &store, 999));
}

test "typeSize traverses deeply nested function types iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const arrow = try store.sym("->");
    const int = try store.sym("Int");
    var nested = int;
    for (0..4096) |_| {
        nested = try store.apply(arrow, &.{ nested, int });
    }
    try std.testing.expectEqual(@as(u32, 32776), typeSize(allocator, &store, nested));
}

test "typeSize terminates on cyclic malformed type graphs" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const tuple = try store.sym("Tuple");
    const int = try store.sym("Int");
    const malformed = try store.apply(tuple, &.{int});
    const node = store.get(malformed);
    const start: usize = node.span_a.start;
    const length: usize = node.span_a.len;
    if (length != 0) store.pool.items[start + length - 1] = malformed;
    try std.testing.expectEqual(@as(u32, 1), typeSize(allocator, &store, malformed));
}

test "typeSizeChecked reports malformed Core and symbol IDs" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    try std.testing.expectError(error.InvalidExprId, typeSizeChecked(allocator, &store, 999));

    const bad_symbol = try store.sym("Int");
    var symbol_node = store.get(bad_symbol);
    symbol_node.payload = @intCast(store.interner.list.items.len);
    store.set(bad_symbol, symbol_node);
    try std.testing.expectError(error.InvalidSymbolId, typeSizeChecked(allocator, &store, bad_symbol));
    try std.testing.expectEqual(@as(u32, 1), typeSize(allocator, &store, bad_symbol));
}

test "typeSizeChecked rejects cycles and malformed application arity" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const tuple = try store.sym("Tuple");
    const int = try store.sym("Int");
    const malformed = try store.apply(tuple, &.{int});
    const node = store.get(malformed);
    const start: usize = node.span_a.start;
    const length: usize = node.span_a.len;
    if (length != 0) store.pool.items[start + length - 1] = malformed;
    try std.testing.expectError(error.CyclicType, typeSizeChecked(allocator, &store, malformed));

    const arrow = try store.sym("->");
    const bad_arrow = try store.apply(arrow, &.{int});
    try std.testing.expectError(error.InvalidTypeShape, typeSizeChecked(allocator, &store, bad_arrow));
}

test "typeSizeChecked rejects out-of-range application spans" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const list = try store.sym("List");
    const int = try store.sym("Int");
    const list_int = try store.apply(list, &.{int});
    var node = store.get(list_int);
    node.span_a = .{
        .start = @intCast(store.pool.items.len + 1),
        .len = 1,
    };
    store.set(list_int, node);
    try std.testing.expectError(error.InvalidExprId, typeSizeChecked(allocator, &store, list_int));
}

test "typeSizeChecked traverses deeply nested function types iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const arrow = try store.sym("->");
    const int = try store.sym("Int");
    var nested = int;
    for (0..4096) |_| {
        nested = try store.apply(arrow, &.{ nested, int });
    }
    try std.testing.expectEqual(@as(u32, 32776), try typeSizeChecked(allocator, &store, nested));
}

pub const LinearChecker = struct {
    usage: std.StringHashMapUnmanaged(Quantity) = .{},
    declared: std.StringHashMapUnmanaged(Quantity) = .{},
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) LinearChecker {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *LinearChecker) void {
        var it1 = self.usage.iterator();
        while (it1.next()) |e| self.allocator.free(e.key_ptr.*);
        self.usage.deinit(self.allocator);

        var it2 = self.declared.iterator();
        while (it2.next()) |e| self.allocator.free(e.key_ptr.*);
        self.declared.deinit(self.allocator);
    }

    pub fn declare(self: *LinearChecker, name: []const u8, qty: Quantity) !void {
        if (self.declared.getPtr(name)) |v| {
            v.* = qty;
            return;
        }
        const key = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(key);
        try self.declared.put(self.allocator, key, qty);
    }

    pub fn use(self: *LinearChecker, name: []const u8) !void {
        if (self.usage.getPtr(name)) |v| {
            v.* = switch (v.*) {
                .zero => .one,
                .one => .many,
                .many => .many,
            };
            return;
        }
        const key = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(key);
        try self.usage.put(self.allocator, key, .one);
    }

    pub fn check(self: *LinearChecker) !void {
        // Uses outside the declared context must never be silently accepted.
        var used = self.usage.iterator();
        while (used.next()) |entry| {
            if (!self.declared.contains(entry.key_ptr.*))
                return error.LinearViolation;
        }

        var declared = self.declared.iterator();
        while (declared.next()) |entry| {
            const expected = entry.value_ptr.*;
            const actual = self.usage.get(entry.key_ptr.*) orelse .zero;
            const ok = switch (expected) {
                .zero => actual == .zero,
                .one => actual == .one,
                .many => true,
            };
            if (!ok) return error.LinearViolation;
        }
    }

    pub fn hasErrors(self: *LinearChecker) bool {
        self.check() catch return true;
        return false;
    }

    pub fn formatErrors(self: *LinearChecker, allocator: std.mem.Allocator) ![]u8 {
        var names = std.ArrayListUnmanaged([]const u8){};
        defer names.deinit(allocator);
        const name_capacity = std.math.add(usize, self.declared.count(), self.usage.count()) catch return error.OutOfMemory;
        try names.ensureTotalCapacity(allocator, name_capacity);

        var declared = self.declared.iterator();
        while (declared.next()) |entry| names.appendAssumeCapacity(entry.key_ptr.*);

        var used = self.usage.iterator();
        while (used.next()) |entry| {
            const name = entry.key_ptr.*;
            if (!self.declared.contains(name)) names.appendAssumeCapacity(name);
        }

        std.mem.sort([]const u8, names.items, {}, struct {
            fn lessThan(_: void, lhs: []const u8, rhs: []const u8) bool {
                return std.mem.lessThan(u8, lhs, rhs);
            }
        }.lessThan);

        var output = std.ArrayListUnmanaged(u8){};
        errdefer output.deinit(allocator);
        for (names.items) |name| {
            const actual = self.usage.get(name) orelse .zero;
            if (self.declared.get(name)) |expected| {
                const satisfied = switch (expected) {
                    .zero => actual == .zero,
                    .one => actual == .one,
                    .many => true,
                };
                if (satisfied) continue;
                {
                    const line = try std.fmt.allocPrint(
                        allocator,
                        "  linearity violation: {s} expects {s} use(s), observed {s}\n",
                        .{ name, expected.format(), actual.format() },
                    );
                    defer allocator.free(line);
                    try output.appendSlice(allocator, line);
                }
            } else {
                {
                    const line = try std.fmt.allocPrint(
                        allocator,
                        "  linearity violation: {s} is used but not declared\n",
                        .{name},
                    );
                    defer allocator.free(line);
                    try output.appendSlice(allocator, line);
                }
            }
        }
        return try output.toOwnedSlice(allocator);
    }
};

pub const TypeError = error{
    InvalidExprId,
    InvalidSymbolId,
    UnboundVariable,
    TypeMismatch,
    ArityMismatch,
    OutOfMemory,
    ExtensionNotLowered,
    StoreCapacityExceeded,
    IncompleteType,
    CyclicType,
};

pub const TypeEnv = struct {
    bindings: std.StringHashMap(Id),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) TypeEnv {
        return .{
            .allocator = allocator,
            .bindings = std.StringHashMap(Id).init(allocator),
        };
    }

    pub fn deinit(self: *TypeEnv) void {
        var it = self.bindings.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
        }
        self.bindings.deinit();
    }

    pub fn put(self: *TypeEnv, name: []const u8, t: Id) !void {
        // Updating an existing lexical binding must not allocate a second key
        // or leak the previous key when StringHashMap replaces its entry.
        if (self.bindings.getPtr(name)) |existing| {
            existing.* = t;
            return;
        }
        const key = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(key);
        try self.bindings.put(key, t);
    }

    pub fn get(self: *const TypeEnv, name: []const u8) ?Id {
        return self.bindings.get(name);
    }

    pub fn remove(self: *TypeEnv, name: []const u8) void {
        if (self.bindings.fetchRemove(name)) |removed| {
            self.allocator.free(removed.key);
        }
    }

    /// Infère une expression Core avec un moteur HM local.
    /// Les bindings fournis par cet environnement sont importés comme
    /// monomorphes : TypeEnv ne transporte pas de schémas HM quantifiés.
    /// La chaîne retournée appartient à l'appelant et doit être libérée.
    pub fn infer(
        self: *TypeEnv,
        store: anytype,
        id: anytype,
    ) ![]const u8 {
        var engine = Infer.init(store, self.allocator);
        defer engine.deinit();

        var bindings = self.bindings.iterator();
        while (bindings.next()) |entry| {
            try engine.env.put(entry.key_ptr.*, entry.value_ptr.*);
        }

        const inferred = try engine.typeOf(@intCast(id));
        return try engine.typeStr(&engine.subst, inferred, self.allocator);
    }
};

pub const TypeScheme = struct {
    ty: Id,
    quantified: [][]const u8,
};

fn typeVariableNameLessThan(lhs: []const u8, rhs: []const u8) bool {
    const common_len = @min(lhs.len, rhs.len);
    for (lhs[0..common_len], rhs[0..common_len]) |a, b| {
        if (a != b) return a < b;
    }
    return lhs.len < rhs.len;
}

pub const Infer = struct {
    store: *const Store,
    subst: TypeSubst = .{},
    env: TypeEnv,
    schemes: std.StringHashMap(TypeScheme),
    next_var: u32 = 0,
    type_of_depth: usize = 0,
    // Keys inserted during the active root inference. Each entry aliases the
    // owned key stored in subst; it is freed only when rollback removes it.
    subst_undo: std.ArrayListUnmanaged([]const u8) = .{},

    pub fn init(store: *const Store, allocator: std.mem.Allocator) Infer {
        return .{
            .store = store,
            .env = TypeEnv.init(allocator),
            .schemes = std.StringHashMap(TypeScheme).init(allocator),
        };
    }

    fn deinitScheme(self: *Infer, scheme: *TypeScheme) void {
        for (scheme.quantified) |name| self.env.allocator.free(name);
        self.env.allocator.free(scheme.quantified);
    }

    fn deinitSubstitution(self: *Infer, substitution: *TypeSubst) void {
        var it = substitution.iterator();
        while (it.next()) |entry| self.env.allocator.free(entry.key_ptr.*);
        substitution.deinit(self.env.allocator);
    }

    pub fn deinit(self: *Infer) void {
        var schemes_it = self.schemes.iterator();
        while (schemes_it.next()) |entry| {
            self.env.allocator.free(entry.key_ptr.*);
            self.deinitScheme(entry.value_ptr);
        }
        self.schemes.deinit();
        self.deinitSubstitution(&self.subst);
        self.subst_undo.deinit(self.env.allocator);
        self.env.deinit();
    }

    fn replaceScheme(self: *Infer, name: []const u8, scheme: TypeScheme) TypeError!?TypeScheme {
        if (self.schemes.getPtr(name)) |slot| {
            const previous = slot.*;
            slot.* = scheme;
            return previous;
        }
        const key = try self.env.allocator.dupe(u8, name);
        errdefer self.env.allocator.free(key);
        try self.schemes.put(key, scheme);
        return null;
    }

    fn restoreScheme(self: *Infer, name: []const u8, previous: ?TypeScheme) void {
        if (previous) |old| {
            if (self.schemes.getPtr(name)) |slot| {
                self.deinitScheme(slot);
                slot.* = old;
            } else unreachable;
        } else if (self.schemes.fetchRemove(name)) |removed| {
            self.env.allocator.free(removed.key);
            var current = removed.value;
            self.deinitScheme(&current);
        }
    }

    fn collectTypeVariablesExcept(
        self: *Infer,
        ty: Id,
        set: *std.StringHashMap(void),
        excluded: []const []const u8,
    ) TypeError!void {
        // Match occurs-check's explicit traversal so generalization is also
        // safe for deeply nested Core type terms.
        const Work = struct { id: Id, exit: bool = false };
        var pending = std.ArrayListUnmanaged(Work){};
        defer pending.deinit(self.env.allocator);
        var active = std.AutoHashMapUnmanaged(Id, void){};
        defer active.deinit(self.env.allocator);
        try pending.append(self.env.allocator, .{ .id = ty });

        while (pending.items.len != 0) {
            const work = pending.pop().?;
            if (work.exit) {
                _ = active.remove(work.id);
                continue;
            }
            const resolved = try self.resolveType(work.id);
            if (active.contains(resolved)) return error.CyclicType;
            try active.put(self.env.allocator, resolved, {});
            try pending.append(self.env.allocator, .{ .id = resolved, .exit = true });
            const node = self.store.get(resolved);
            switch (node.tag) {
                .sym => {
                    const name = try self.symbolName(node.payload);
                    if (!isTypeVariable(name)) continue;
                    var is_excluded = false;
                    for (excluded) |bound| {
                        if (std.mem.eql(u8, name, bound)) {
                            is_excluded = true;
                            break;
                        }
                    }
                    if (!is_excluded) try set.put(name, {});
                },
                .apply => {
                    const args = try self.validatedApplyArgs(node);
                    var i = args.len;
                    while (i > 0) : (i -= 1)
                        try pending.append(self.env.allocator, .{ .id = args[i - 1] });
                    try pending.append(self.env.allocator, .{ .id = node.payload });
                },
                // HM type terms currently consist only of symbols and
                // applications. Other Core terms require dependent-type
                // semantics; reject them instead of silently under-generalizing.
                else => return error.ExtensionNotLowered,
            }
        }
    }

    fn collectTypeVariables(self: *Infer, ty: Id, set: *std.StringHashMap(void)) TypeError!void {
        return self.collectTypeVariablesExcept(ty, set, &.{});
    }

    fn collectEnvironmentVariables(self: *Infer, set: *std.StringHashMap(void)) TypeError!void {
        var env_it = self.env.bindings.iterator();
        while (env_it.next()) |entry|
            try self.collectTypeVariables(entry.value_ptr.*, set);

        // Quantified variables are local to each scheme. Exclude them during
        // traversal instead of allocating and merging one temporary set per
        // binding.
        var scheme_it = self.schemes.iterator();
        while (scheme_it.next()) |entry|
            try self.collectTypeVariablesExcept(entry.value_ptr.ty, set, entry.value_ptr.quantified);
    }

    fn resolveDeep(self: *Infer, ty: Id) TypeError!Id {
        const Frame = struct {
            resolved: Id,
            args: []const Id,
            children: std.ArrayListUnmanaged(Id) = .{},
            next_child: usize = 0,
        };
        var stack = std.ArrayListUnmanaged(Frame){};
        var active = std.AutoHashMapUnmanaged(Id, void){};
        defer active.deinit(self.env.allocator);
        defer {
            for (stack.items) |*frame| {
                if (frame.args.len != 0) self.env.allocator.free(frame.args);
                frame.children.deinit(self.env.allocator);
            }
            stack.deinit(self.env.allocator);
        }

        const pushFrame = struct {
            fn call(
                engine: *Infer,
                frames: *std.ArrayListUnmanaged(Frame),
                active_nodes: *std.AutoHashMapUnmanaged(Id, void),
                id: Id,
            ) TypeError!void {
                const resolved = try engine.resolveType(id);
                if (active_nodes.contains(resolved)) return error.CyclicType;
                try active_nodes.put(engine.env.allocator, resolved, {});
                errdefer _ = active_nodes.remove(resolved);
                const node = engine.store.get(resolved);
                const args = if (node.tag == .apply)
                    try engine.store.snapshotArgs(engine.env.allocator, try engine.validatedApplyArgs(node))
                else
                    &.{};
                errdefer if (args.len != 0) engine.env.allocator.free(args);
                try frames.append(engine.env.allocator, .{
                    .resolved = resolved,
                    .args = args,
                });
            }
        }.call;

        try pushFrame(self, &stack, &active, ty);
        while (stack.items.len != 0) {
            const frame_index = stack.items.len - 1;
            const is_apply = self.store.get(stack.items[frame_index].resolved).tag == .apply;
            const child_count = stack.items[frame_index].args.len + 1;

            if (!is_apply or stack.items[frame_index].next_child == child_count) {
                const completed = stack.pop().?;
                _ = active.remove(completed.resolved);
                var result = completed.resolved;
                if (is_apply) {
                    const node = self.store.get(completed.resolved);
                    var changed = completed.children.items[0] != node.payload;
                    for (completed.args, completed.children.items[1..]) |old_arg, new_arg|
                        changed = changed or old_arg != new_arg;
                    // Preserve the original node when substitutions changed
                    // nothing; rebuilding would grow Store without semantic gain.
                    if (changed) {
                        result = @constCast(self.store).apply(
                            completed.children.items[0],
                            completed.children.items[1..],
                        ) catch |err| {
                            if (completed.args.len != 0) self.env.allocator.free(completed.args);
                            var failed_children = completed.children;
                            failed_children.deinit(self.env.allocator);
                            return err;
                        };
                    }
                }
                if (completed.args.len != 0) self.env.allocator.free(completed.args);
                var finished_children = completed.children;
                finished_children.deinit(self.env.allocator);

                if (stack.items.len == 0) return result;
                const parent = &stack.items[stack.items.len - 1];
                try parent.children.append(self.env.allocator, result);
                parent.next_child += 1;
                continue;
            }

            const child_index = stack.items[frame_index].next_child;
            const child = if (child_index == 0)
                self.store.get(stack.items[frame_index].resolved).payload
            else
                stack.items[frame_index].args[child_index - 1];
            try pushFrame(self, &stack, &active, child);
        }
        unreachable;
    }

    fn generalize(self: *Infer, ty: Id) TypeError!TypeScheme {
        var type_vars = std.StringHashMap(void).init(self.env.allocator);
        defer type_vars.deinit();
        var env_vars = std.StringHashMap(void).init(self.env.allocator);
        defer env_vars.deinit();
        try self.collectTypeVariables(ty, &type_vars);
        try self.collectEnvironmentVariables(&env_vars);

        var quantified = std.ArrayListUnmanaged([]const u8){};
        errdefer {
            for (quantified.items) |name| self.env.allocator.free(name);
            quantified.deinit(self.env.allocator);
        }
        var it = type_vars.iterator();
        while (it.next()) |entry| {
            const name = entry.key_ptr.*;
            if (!env_vars.contains(name)) {
                const owned_name = try self.env.allocator.dupe(u8, name);
                errdefer self.env.allocator.free(owned_name);
                try quantified.append(self.env.allocator, owned_name);
            }
        }

        // HashMap iteration order is not a semantic property. Canonicalize
        // quantified names so scheme instantiation allocates fresh variables
        // in a reproducible order across runs and allocator layouts.
        var i: usize = 1;
        while (i < quantified.items.len) : (i += 1) {
            var j = i;
            while (j > 0 and typeVariableNameLessThan(quantified.items[j], quantified.items[j - 1])) : (j -= 1) {
                std.mem.swap([]const u8, &quantified.items[j], &quantified.items[j - 1]);
            }
        }

        return .{
            .ty = try self.resolveDeep(ty),
            .quantified = try quantified.toOwnedSlice(self.env.allocator),
        };
    }

    fn substituteSchemeType(
        self: *Infer,
        ty: Id,
        replacements: *const std.StringHashMap(Id),
    ) TypeError!Id {
        const Frame = struct {
            resolved: Id,
            replacement: ?Id = null,
            args: []const Id = &.{},
            children: std.ArrayListUnmanaged(Id) = .{},
            next_child: usize = 0,
        };
        var stack = std.ArrayListUnmanaged(Frame){};
        var active = std.AutoHashMapUnmanaged(Id, void){};
        defer active.deinit(self.env.allocator);
        defer {
            for (stack.items) |*frame| {
                if (frame.args.len != 0) self.env.allocator.free(frame.args);
                frame.children.deinit(self.env.allocator);
            }
            stack.deinit(self.env.allocator);
        }

        const pushFrame = struct {
            fn call(
                engine: *Infer,
                frames: *std.ArrayListUnmanaged(Frame),
                active_nodes: *std.AutoHashMapUnmanaged(Id, void),
                id: Id,
                map: *const std.StringHashMap(Id),
            ) TypeError!void {
                const resolved = try engine.resolveType(id);
                if (active_nodes.contains(resolved)) return error.CyclicType;
                try active_nodes.put(engine.env.allocator, resolved, {});
                errdefer _ = active_nodes.remove(resolved);
                const node = engine.store.get(resolved);
                const replacement = if (node.tag == .sym)
                    map.get(try engine.symbolName(node.payload))
                else
                    null;
                const args = if (node.tag == .apply)
                    try engine.store.snapshotArgs(engine.env.allocator, try engine.validatedApplyArgs(node))
                else
                    &.{};
                errdefer if (args.len != 0) engine.env.allocator.free(args);
                try frames.append(engine.env.allocator, .{
                    .resolved = resolved,
                    .replacement = replacement,
                    .args = args,
                });
            }
        }.call;

        try pushFrame(self, &stack, &active, ty, replacements);
        while (stack.items.len != 0) {
            const frame_index = stack.items.len - 1;
            const node = self.store.get(stack.items[frame_index].resolved);
            const is_apply = node.tag == .apply and stack.items[frame_index].replacement == null;
            const child_count = stack.items[frame_index].args.len + 1;

            if (stack.items[frame_index].replacement != null or
                !is_apply or stack.items[frame_index].next_child == child_count)
            {
                const completed = stack.pop().?;
                _ = active.remove(completed.resolved);
                var result = completed.replacement orelse completed.resolved;
                if (is_apply) {
                    const source = self.store.get(completed.resolved);
                    var changed = completed.children.items[0] != source.payload;
                    for (completed.args, completed.children.items[1..]) |old_arg, new_arg|
                        changed = changed or old_arg != new_arg;
                    // Keep the original application if all children are
                    // unchanged, avoiding needless Store growth on instantiation.
                    if (changed) {
                        result = @constCast(self.store).apply(
                            completed.children.items[0],
                            completed.children.items[1..],
                        ) catch |err| {
                            if (completed.args.len != 0) self.env.allocator.free(completed.args);
                            var failed_children = completed.children;
                            failed_children.deinit(self.env.allocator);
                            return err;
                        };
                    }
                }
                if (completed.args.len != 0) self.env.allocator.free(completed.args);
                var finished_children = completed.children;
                finished_children.deinit(self.env.allocator);

                if (stack.items.len == 0) return result;
                const parent = &stack.items[stack.items.len - 1];
                try parent.children.append(self.env.allocator, result);
                parent.next_child += 1;
                continue;
            }

            const child_index = stack.items[frame_index].next_child;
            const child = if (child_index == 0)
                node.payload
            else
                stack.items[frame_index].args[child_index - 1];
            try pushFrame(self, &stack, &active, child, replacements);
        }
        unreachable;
    }

    fn instantiate(self: *Infer, scheme: TypeScheme) TypeError!Id {
        // A monomorphic scheme has no names to replace. Avoid constructing an
        // empty hash table and let resolveDeep handle existing substitutions.
        if (scheme.quantified.len == 0) return self.resolveDeep(scheme.ty);

        var replacements = std.StringHashMap(Id).init(self.env.allocator);
        defer replacements.deinit();
        for (scheme.quantified) |name|
            try replacements.put(name, try self.freshTypeVar());
        return try self.substituteSchemeType(scheme.ty, &replacements);
    }

    /// Restore the lexical binding that existed before entering a binder.
    /// The current binding is updated in place or removed, so this path does
    /// not allocate and remains safe on error unwinding.
    fn restoreBinding(self: *Infer, name: []const u8, previous: ?Id) void {
        if (previous) |old_type| {
            if (self.env.bindings.getPtr(name)) |slot| {
                slot.* = old_type;
            }
        } else {
            self.env.remove(name);
        }
    }

    fn inferApply(self: *Infer, apply_id: Id) !Id {
        const apply_node = self.store.get(apply_id);
        // typeOf/unify may construct fresh type variables and arrows in the
        // Store. Snapshot before even inferring the callee so all operands
        // remain valid across recursive inference.
        const app_args = try self.store.snapshotArgs(self.env.allocator, try self.validatedApplyArgs(apply_node));
        defer self.env.allocator.free(app_args);
        var current_type = try self.resolveType(try self.typeOf(apply_node.payload));
        if (app_args.len == 0) return current_type;

        for (app_args) |arg| {
            current_type = try self.resolveType(current_type);
            if (current_type >= self.store.len()) return error.ExtensionNotLowered;
            var func_node = self.store.get(current_type);

            // An unknown function is incomplete, not evidence of callability.
            if (func_node.tag == .sym) {
                const name = try self.symbolName(func_node.payload);
                if (std.mem.eql(u8, name, "?")) return error.IncompleteType;

                // HM application constrains an unconstrained function variable
                // to a fresh arrow rather than rejecting higher-order programs.
                if (isTypeVariable(name)) {
                    const domain_var = try self.freshTypeVar();
                    const codomain_var = try self.freshTypeVar();
                    const inferred_arrow = try self.func(domain_var, codomain_var);
                    try self.unify(current_type, inferred_arrow);
                    current_type = try self.resolveType(inferred_arrow);
                    func_node = self.store.get(current_type);
                }
            }
            if (func_node.tag != .apply) return error.TypeMismatch;

            const arrow_node = self.store.get(func_node.payload);
            if (arrow_node.tag != .sym) return error.TypeMismatch;
            const arrow_name = try self.symbolName(arrow_node.payload);
            if (!std.mem.eql(u8, arrow_name, "->")) return error.TypeMismatch;

            const arrow_args = try self.validatedApplyArgs(func_node);
            if (arrow_args.len != 2 and arrow_args.len != 3) return error.ExtensionNotLowered;
            const domain = if (arrow_args.len == 2) arrow_args[0] else arrow_args[1];
            const codomain = arrow_args[arrow_args.len - 1];

            const arg_type = try self.typeOf(arg);
            try self.unify(domain, arg_type);
            current_type = try self.resolveType(codomain);
        }
        return current_type;
    }

    fn isTypeVariable(name: []const u8) bool {
        if (!std.mem.startsWith(u8, name, "_t") or name.len <= 2) return false;
        for (name[2..]) |digit| {
            if (digit < '0' or digit > '9') return false;
        }
        return true;
    }

    fn resolveType(self: *Infer, ty: Id) TypeError!Id {
        return self.resolveTypeInSubst(&self.subst, ty);
    }

    fn resolveTypeInSubst(
        self: *Infer,
        subst: *const TypeSubst,
        ty: Id,
    ) TypeError!Id {
        var current = ty;
        var traversed: usize = 0;
        while (true) {
            if (current == expr.NULL or current >= self.store.len()) return error.InvalidExprId;
            const node = self.store.get(current);
            if (node.tag != .sym) return current;
            const name = try self.symbolName(node.payload);
            if (!isTypeVariable(name)) return current;
            const replacement = subst.get(name) orelse return current;

            // Substitution is acyclic by the occurs check. Keep resolution
            // iterative nevertheless: malformed/cyclic tables must fail
            // closed instead of overflowing the native call stack.
            if (traversed >= subst.count()) return error.TypeMismatch;
            traversed += 1;
            current = replacement;
        }
    }

    fn occurs(self: *Infer, variable: []const u8, ty: Id) TypeError!bool {
        // Type terms can be deeply nested (including adversarial Core input).
        // An explicit worklist avoids consuming the native call stack.
        const Work = struct { id: Id, exit: bool = false };
        var pending = std.ArrayListUnmanaged(Work){};
        defer pending.deinit(self.env.allocator);
        var active = std.AutoHashMapUnmanaged(Id, void){};
        defer active.deinit(self.env.allocator);
        try pending.append(self.env.allocator, .{ .id = ty });

        while (pending.items.len != 0) {
            const work = pending.pop().?;
            if (work.exit) {
                _ = active.remove(work.id);
                continue;
            }
            const resolved = try self.resolveType(work.id);
            if (active.contains(resolved)) return error.CyclicType;
            try active.put(self.env.allocator, resolved, {});
            try pending.append(self.env.allocator, .{ .id = resolved, .exit = true });
            const node = self.store.get(resolved);
            switch (node.tag) {
                .sym => {
                    if (std.mem.eql(u8, try self.symbolName(node.payload), variable))
                        return true;
                },
                .apply => {
                    const args = try self.validatedApplyArgs(node);
                    var i = args.len;
                    while (i > 0) : (i -= 1)
                        try pending.append(self.env.allocator, .{ .id = args[i - 1] });
                    try pending.append(self.env.allocator, .{ .id = node.payload });
                },
                // Type terms are restricted to symbols and applications. A
                // Core expression node (hole/evar/lambda/...) in a type position
                // is not an absent occurrence: reject an incomplete occurs check.
                else => return error.ExtensionNotLowered,
            }
        }
        return false;
    }

    fn bindTypeVariable(self: *Infer, name: []const u8, ty: Id) TypeError!void {
        const resolved = try self.resolveType(ty);
        const node = self.store.get(resolved);
        if (node.tag == .sym and std.mem.eql(u8, try self.symbolName(node.payload), name))
            return;
        if (try self.occurs(name, resolved)) return error.TypeMismatch;

        // Reserve the undo entry before mutating subst. The log stores the
        // exact owned map key, so rollback needs no second allocation.
        if (self.type_of_depth != 0)
            try self.subst_undo.ensureUnusedCapacity(self.env.allocator, 1);
        const key = try self.env.allocator.dupe(u8, name);
        errdefer self.env.allocator.free(key);
        try self.subst.put(self.env.allocator, key, resolved);
        if (self.type_of_depth != 0)
            self.subst_undo.appendAssumeCapacity(key);
    }

    fn unify(self: *Infer, left: Id, right: Id) TypeError!void {
        const Constraint = struct { left: Id, right: Id };
        var pending = std.ArrayListUnmanaged(Constraint){};
        defer pending.deinit(self.env.allocator);
        try pending.append(self.env.allocator, .{ .left = left, .right = right });

        // Structural unification can encounter adversarially deep arrows and
        // applications. Process constraints iteratively rather than recursing
        // once per constructor. The worklist is local to this unification;
        // substitutions remain covered by the enclosing inference transaction.
        while (pending.items.len != 0) {
            const constraint = pending.pop().?;
            const a = try self.resolveType(constraint.left);
            const b = try self.resolveType(constraint.right);
            const an = self.store.get(a);
            const bn = self.store.get(b);

            // Check incompleteness before identity: even ? = ? is unfinished.
            if (an.tag == .sym and
                std.mem.eql(u8, try self.symbolName(an.payload), "?"))
                return error.IncompleteType;
            if (bn.tag == .sym and
                std.mem.eql(u8, try self.symbolName(bn.payload), "?"))
                return error.IncompleteType;
            if (a == b) continue;

            if (an.tag == .sym) {
                const name = try self.symbolName(an.payload);
                if (isTypeVariable(name)) {
                    try self.bindTypeVariable(name, b);
                    continue;
                }
            }
            if (bn.tag == .sym) {
                const name = try self.symbolName(bn.payload);
                if (isTypeVariable(name)) {
                    try self.bindTypeVariable(name, a);
                    continue;
                }
            }

            if (an.tag != bn.tag) return error.TypeMismatch;
            switch (an.tag) {
                .sym => {
                    const left_name = try self.symbolName(an.payload);
                    const right_name = try self.symbolName(bn.payload);
                    if (!std.mem.eql(u8, left_name, right_name))
                        return error.TypeMismatch;
                },
                .apply => {
                    const aa = try self.validatedApplyArgs(an);
                    const ba = try self.validatedApplyArgs(bn);
                    if (aa.len != ba.len) return error.TypeMismatch;
                    try pending.append(self.env.allocator, .{
                        .left = an.payload,
                        .right = bn.payload,
                    });
                    for (aa, ba) |x, y| {
                        try pending.append(self.env.allocator, .{ .left = x, .right = y });
                    }
                },
                else => return error.TypeMismatch,
            }
        }
    }

    fn substInType(self: *Infer, t: Id, var_name: []const u8, replacement: Id) !Id {
        const FrameKind = enum { leaf, apply, bind };
        const Frame = struct {
            original: Id,
            kind: FrameKind,
            payload: u32 = 0,
            result: Id = expr.NULL,
            children: []Id = &.{},
            next_child: usize = 0,
            results: std.ArrayListUnmanaged(Id) = .{},
        };
        var stack = std.ArrayListUnmanaged(Frame){};
        defer {
            for (stack.items) |*frame| {
                if (frame.children.len != 0) self.env.allocator.free(frame.children);
                frame.results.deinit(self.env.allocator);
            }
            stack.deinit(self.env.allocator);
        }

        const pushFrame = struct {
            fn call(
                engine: *Infer,
                frames: *std.ArrayListUnmanaged(Frame),
                id: Id,
                variable: []const u8,
                replacement_id: Id,
            ) TypeError!void {
                if (id == expr.NULL or id >= engine.store.len())
                    return error.InvalidExprId;
                const node = engine.store.get(id);
                switch (node.tag) {
                    .sym => {
                        const name = try engine.symbolName(node.payload);
                        const result = if (std.mem.eql(u8, name, variable)) replacement_id else id;
                        try frames.append(engine.env.allocator, .{
                            .original = id,
                            .kind = .leaf,
                            .result = result,
                        });
                    },
                    .apply => {
                        // Snapshot before descending: Store growth can move both
                        // nodes and pool storage while child substitutions run.
                        const args = try engine.store.snapshotArgs(
                            engine.env.allocator,
                            try engine.validatedApplyArgs(node),
                        );
                        const children = engine.env.allocator.alloc(Id, args.len + 1) catch |err| {
                            engine.env.allocator.free(args);
                            return err;
                        };
                        children[0] = node.payload;
                        @memcpy(children[1..], args);
                        engine.env.allocator.free(args);
                        errdefer engine.env.allocator.free(children);
                        try frames.append(engine.env.allocator, .{
                            .original = id,
                            .kind = .apply,
                            .children = children,
                        });
                    },
                    .bind => {
                        _ = try engine.symbolName(node.payload);
                        const span_children = try engine.validateSpan(node.span_a);
                        try engine.validateChildIds(span_children);
                        const children = try engine.store.snapshotArgs(
                            engine.env.allocator,
                            span_children,
                        );
                        errdefer engine.env.allocator.free(children);
                        if (children.len != 2) return error.ExtensionNotLowered;
                        try frames.append(engine.env.allocator, .{
                            .original = id,
                            .kind = .bind,
                            .payload = node.payload,
                            .children = children,
                        });
                    },
                    else => try frames.append(engine.env.allocator, .{
                        .original = id,
                        .kind = .leaf,
                        .result = id,
                    }),
                }
            }
        }.call;

        try pushFrame(self, &stack, t, var_name, replacement);
        while (stack.items.len != 0) {
            const frame_index = stack.items.len - 1;
            if (stack.items[frame_index].next_child < stack.items[frame_index].children.len) {
                const child_index = stack.items[frame_index].next_child;
                const child = stack.items[frame_index].children[child_index];
                try pushFrame(self, &stack, child, var_name, replacement);
                continue;
            }

            const completed = stack.pop().?;
            defer {
                if (completed.children.len != 0) self.env.allocator.free(completed.children);
                var completed_results = completed.results;
                completed_results.deinit(self.env.allocator);
            }
            var result: Id = completed.result;
            switch (completed.kind) {
                .leaf => {},
                .apply => {
                    var changed = false;
                    for (completed.children, completed.results.items) |old, new| {
                        changed = changed or old != new;
                    }
                    if (changed) result = try @constCast(self.store).apply(
                        completed.results.items[0],
                        completed.results.items[1..],
                    ) else result = completed.original;
                },
                .bind => {
                    var changed = false;
                    for (completed.children, completed.results.items) |old, new| {
                        changed = changed or old != new;
                    }
                    if (changed) {
                        const span = try @constCast(self.store).pushSpan(completed.results.items);
                        result = try @constCast(self.store).addNode(.{
                            .tag = .bind,
                            .payload = completed.payload,
                            .aux = 0,
                            .span_a = span,
                            .span_b = expr.Span.EMPTY,
                        });
                    } else result = completed.original;
                },
            }

            if (stack.items.len == 0) return result;
            const parent = &stack.items[stack.items.len - 1];
            try parent.results.append(self.env.allocator, result);
            parent.next_child += 1;
        }
        unreachable;
    }

    /// Infère une liaison récursive monomorphe (restriction HM standard
    /// pendant l'inférence du corps), puis retourne son type résolu.
    /// Le schéma provisoire n'est visible que pendant cette opération et
    /// est restauré même si l'inférence ou l'unification échoue.
    pub fn typeOfRecursiveBinding(self: *Infer, name: []const u8, id: Id) TypeError!Id {
        if (self.type_of_depth != 0) {
            self.type_of_depth += 1;
            defer self.type_of_depth -= 1;
            return self.typeOfRecursiveBindingInner(name, id);
        }

        // The provisional recursive scheme, body inference and final
        // unification form one transaction, not two independent operations.
        const undo_mark = self.subst_undo.items.len;
        const saved_next_var = self.next_var;
        self.type_of_depth = 1;
        defer self.type_of_depth = 0;
        const result = self.typeOfRecursiveBindingInner(name, id);
        if (result) |inferred| {
            self.subst_undo.items.len = undo_mark;
            return inferred;
        } else |err| {
            self.rollbackSubstitutions(undo_mark);
            self.next_var = saved_next_var;
            return err;
        }
    }

    fn typeOfRecursiveBindingInner(self: *Infer, name: []const u8, id: Id) TypeError!Id {
        const provisional = try self.freshTypeVar();
        const quantified = try self.env.allocator.alloc([]const u8, 0);
        const previous = self.replaceScheme(name, .{
            .ty = provisional,
            .quantified = quantified,
        }) catch |err| {
            self.env.allocator.free(quantified);
            return err;
        };
        defer self.restoreScheme(name, previous);

        const inferred = try self.typeOf(id);
        try self.unify(provisional, inferred);
        return try self.resolveDeep(provisional);
    }

    fn rollbackSubstitutions(self: *Infer, undo_mark: usize) void {
        var index = self.subst_undo.items.len;
        while (index > undo_mark) {
            index -= 1;
            const key = self.subst_undo.items[index];
            if (self.subst.fetchRemove(key)) |removed|
                self.env.allocator.free(removed.key);
        }
        self.subst_undo.items.len = undo_mark;
    }

    pub fn typeOf(self: *Infer, id: Id) TypeError!Id {
        // Recursive inference shares one transaction. If the root expression
        // fails after partially unifying earlier operands, restore the prior
        // substitution and fresh-variable counter before this Infer is reused.
        if (self.type_of_depth != 0) {
            self.type_of_depth += 1;
            defer self.type_of_depth -= 1;
            return self.typeOfInner(id);
        }

        const undo_mark = self.subst_undo.items.len;
        const saved_next_var = self.next_var;
        self.type_of_depth = 1;
        defer self.type_of_depth = 0;
        const result = self.typeOfInner(id);
        if (result) |inferred| {
            // Committed map entries remain owned by subst. Forget only their
            // undo records; no map traversal or key duplication is required.
            self.subst_undo.items.len = undo_mark;
            return inferred;
        } else |err| {
            self.rollbackSubstitutions(undo_mark);
            self.next_var = saved_next_var;
            return err;
        }
    }

    fn validateSpan(self: *const Infer, span: expr.Span) TypeError![]const Id {
        const pool_len = self.store.pool.items.len;
        const start: usize = span.start;
        const length: usize = span.len;
        if (start > pool_len or length > pool_len - start)
            return error.InvalidExprId;
        return self.store.pool.items[start .. start + length];
    }

    fn validateChildIds(self: *const Infer, children: []const Id) TypeError!void {
        for (children) |child| {
            if (child == expr.NULL or child >= self.store.len())
                return error.InvalidExprId;
        }
    }

    fn symbolName(self: *const Infer, symbol: expr.Sym) TypeError![]const u8 {
        try self.validateSymbol(symbol);
        return self.store.interner.resolve(symbol);
    }

    fn validatedApplyArgs(self: *const Infer, node: expr.Node) TypeError![]const Id {
        if (node.payload == expr.NULL or node.payload >= self.store.len())
            return error.InvalidExprId;
        const children = try self.validateSpan(node.span_a);
        try self.validateChildIds(children);
        if (children.len != 0 and children[0] == node.payload)
            return children[1..];
        return children;
    }

    fn validateSymbol(self: *const Infer, symbol: expr.Sym) TypeError!void {
        if (symbol >= self.store.interner.list.items.len)
            return error.InvalidSymbolId;
    }

    fn typeOfInner(self: *Infer, id: Id) TypeError!Id {
        if (id == expr.NULL or id >= self.store.len()) return error.InvalidExprId;
        const node = self.store.get(id);

        // Un trou se comporte comme une variable de type inconnue.
        if (node.tag == .hole) return self.unknown();
        // Une evar (métavariable interne) de même : type inconnu à inférer.
        if (node.tag == .evar) return self.unknown();

        // Si ce n'est pas une primitive, c'est une erreur
        const prim = node.tag.asPrimitive() orelse {
            return error.ExtensionNotLowered;
        };

        return switch (prim) {
            .lit => self.litType(id),
            .sym => {
                const name = try self.symbolName(node.payload);
                // platform.debug.print("sym: looking for '{s}'\n", .{name});
                if (self.schemes.get(name)) |scheme|
                    return try self.instantiate(scheme);
                if (self.env.get(name)) |t| return try self.resolveDeep(t);

                // Core list constructors are part of the expression prelude.
                // Give each occurrence fresh type variables, exactly as if
                // their rank-1 schemes had been imported into this engine.
                if (std.mem.eql(u8, name, "nil")) {
                    return try self.list(try self.freshTypeVar());
                }
                if (std.mem.eql(u8, name, "cons")) {
                    const element_type = try self.freshTypeVar();
                    const list_type = try self.list(element_type);
                    const tail_function = try self.func(list_type, list_type);
                    return try self.func(element_type, tail_function);
                }
                return error.UnboundVariable;
            },
            .lambda => {
                const body_span = try self.validateSpan(node.span_a);
                if (body_span.len == 0) return self.unknown();
                const body = body_span[body_span.len - 1];
                if (body == expr.NULL or body >= self.store.len())
                    return error.InvalidExprId;
                const param_sym = node.payload;
                const param_name = try self.symbolName(param_sym);
                const param_type = try self.freshTypeVar();
                const previous = self.schemes.get(param_name);
                const mono_quantified = try self.env.allocator.alloc([]const u8, 0);
                errdefer self.env.allocator.free(mono_quantified);
                const mono_scheme = TypeScheme{
                    .ty = param_type,
                    .quantified = mono_quantified,
                };
                _ = try self.replaceScheme(param_name, mono_scheme);
                defer self.restoreScheme(param_name, previous);
                const body_type = try self.typeOf(body);
                return try self.func(param_type, body_type);
            },
            .apply => {
                // A Core application must reference an existing callee. Do not
                // let malformed imported/deserialized Core reach Store.get's
                // unchecked indexing path.
                if (node.payload == expr.NULL or node.payload >= self.store.len())
                    return error.InvalidExprId;
                const application_children = try self.validateSpan(node.span_a);
                try self.validateChildIds(application_children);
                // Opérateurs binaires → Int
                const func_node = self.store.get(node.payload);
                if (func_node.tag == .sym) {
                    const name = try self.symbolName(func_node.payload);
                    if (std.mem.eql(u8, name, "+") or std.mem.eql(u8, name, "-") or
                        std.mem.eql(u8, name, "*") or std.mem.eql(u8, name, "/") or
                        std.mem.eql(u8, name, "^"))
                    {
                        const args = try self.validatedApplyArgs(node);
                        if (args.len != 2) return error.ArityMismatch;
                        const left_arg = args[0];
                        const right_arg = args[1];
                        const integer_type = try self.int();
                        const left_type = try self.typeOf(left_arg);
                        const right_type = try self.typeOf(right_arg);
                        try self.unify(integer_type, left_type);
                        try self.unify(integer_type, right_type);
                        return integer_type;
                    }
                }
                return try self.inferApply(id);
            },
            .bind => {
                const children = try self.validateSpan(node.span_a);

                if (children.len != 2) return error.ExtensionNotLowered;
                try self.validateChildIds(children);
                // The value's inference/generalization may grow Store.pool.
                // Keep the body ID as a scalar before entering that recursion.
                const value_id = children[0];
                const body_id = children[1];
                // typeOf(value_id) may append nodes and reallocate Store.nodes;
                // copy the binding symbol before that recursive mutation too.
                const name_sym = node.payload;
                try self.validateSymbol(name_sym);

                const val_t = try self.typeOf(value_id);
                const name = try self.symbolName(name_sym);
                var scheme = try self.generalize(val_t);
                var scheme_owned = true;
                errdefer if (scheme_owned) self.deinitScheme(&scheme);
                const previous = try self.replaceScheme(name, scheme);
                scheme_owned = false;
                defer self.restoreScheme(name, previous);
                // HM let-polymorphism is scoped to this bind. Lambda parameters
                // use monomorphic schemes; each identifier occurrence gets a
                // fresh instance of this generalized scheme.
                return try self.typeOf(body_id);
            },
            .relation => self.relation(),
        };
    }

    pub fn typeStr(self: *Infer, subst: *const TypeSubst, t: Id, allocator: std.mem.Allocator) ![]u8 {
        const Task = union(enum) {
            node: Id,
            text: []const u8,
        };
        var pending = std.ArrayListUnmanaged(Task){};
        defer pending.deinit(allocator);
        var output = std.ArrayListUnmanaged(u8){};
        errdefer output.deinit(allocator);
        try pending.append(allocator, .{ .node = t });

        while (pending.items.len != 0) {
            const task = pending.pop().?;
            switch (task) {
                .text => |literal| try output.appendSlice(allocator, literal),
                .node => |id| {
                    if (id >= self.store.len()) {
                        try output.append(allocator, '?');
                        continue;
                    }
                    const resolved = try self.resolveTypeInSubst(subst, id);
                    const node = self.store.get(resolved);
                    switch (node.tag) {
                        .sym => {
                            try self.validateSymbol(node.payload);
                            try output.appendSlice(
                                allocator,
                                try self.symbolName(node.payload),
                            );
                        },
                        .apply => {
                            const children = try self.validateSpan(node.span_a);
                            try self.validateChildIds(children);
                            if (node.payload == expr.NULL or node.payload >= self.store.len())
                                return error.InvalidExprId;
                            if (children.len == 0) {
                                try output.appendSlice(allocator, "()");
                                continue;
                            }
                            const op_node = self.store.get(node.payload);
                            if (op_node.tag != .sym) {
                                try output.appendSlice(allocator, "(apply ...)");
                                continue;
                            }
                            const op_name = try self.symbolName(op_node.payload);
                            if (std.mem.eql(u8, op_name, "->")) {
                                if (children.len == 3) {
                                    try pending.append(allocator, .{ .node = children[2] });
                                    try pending.append(allocator, .{ .text = " -> " });
                                    try pending.append(allocator, .{ .node = children[1] });
                                } else if (children.len == 2) {
                                    try pending.append(allocator, .{ .node = children[1] });
                                    try pending.append(allocator, .{ .text = " -> " });
                                    try pending.append(allocator, .{ .node = children[0] });
                                } else {
                                    try output.appendSlice(allocator, "->");
                                }
                            } else {
                                try output.appendSlice(allocator, op_name);
                                const arg_start: usize = if (children[0] == node.payload) 1 else 0;
                                var i = children.len;
                                while (i > arg_start) {
                                    i -= 1;
                                    try pending.append(allocator, .{ .node = children[i] });
                                    if (i > arg_start)
                                        try pending.append(allocator, .{ .text = " " });
                                }
                            }
                        },
                        .bind => {
                            try self.validateSymbol(node.payload);
                            const domain = try self.validateSpan(node.span_a);
                            try self.validateChildIds(domain);
                            if (node.aux == expr.NULL or node.aux >= self.store.len())
                                return error.InvalidExprId;
                            const name = try self.symbolName(node.payload);
                            if (domain.len > 0) {
                                try output.appendSlice(allocator, "Π(");
                                try output.appendSlice(allocator, name);
                                try output.append(allocator, ':');
                                try pending.append(allocator, .{ .node = node.aux });
                                try pending.append(allocator, .{ .text = ")." });
                                try pending.append(allocator, .{ .node = domain[0] });
                            } else {
                                try output.appendSlice(allocator, "Π(");
                                try output.appendSlice(allocator, name);
                                try output.appendSlice(allocator, ":?).");
                                try pending.append(allocator, .{ .node = node.aux });
                            }
                        },
                        else => try output.append(allocator, '?'),
                    }
                },
            }
        }

        return try output.toOwnedSlice(allocator);
    }

    fn litType(self: *Infer, id: Id) !Id {
        const node = self.store.get(id);
        if (node.tag != .lit) return error.ExtensionNotLowered;
        if (node.aux >= self.store.lits.items.len) {
            // platform.debug.print("litType: invalid aux={d}, lits.len={d}\n", .{ node.aux, self.store.lits.items.len });
            return self.unknown();
        }
        const lit = self.store.lits.items[node.aux];
        return switch (lit) {
            .int => self.int(),
            .float => self.float(),
            .boolean => self.boolType(),
            .str => self.str(),
            .unit => self.unit(),
            .runtime => self.unknown(),
        };
    }

    fn int(self: *Infer) !Id {
        return try @constCast(self.store).sym("Int");
    }
    fn float(self: *Infer) !Id {
        return try @constCast(self.store).sym("Float");
    }
    fn boolType(self: *Infer) !Id {
        return try @constCast(self.store).sym("Bool");
    }
    fn str(self: *Infer) !Id {
        return try @constCast(self.store).sym("String");
    }
    fn unit(self: *Infer) !Id {
        return try @constCast(self.store).sym("Unit");
    }
    fn unknown(self: *Infer) !Id {
        return try @constCast(self.store).sym("?");
    }
    fn func(self: *Infer, arg: Id, ret: Id) !Id {
        const arrow = try @constCast(self.store).sym("->");
        return @constCast(self.store).apply(arrow, &.{ arg, ret });
    }
    fn list(self: *Infer, elem: Id) !Id {
        const list_sym = try @constCast(self.store).sym("List");
        return @constCast(self.store).apply(list_sym, &.{elem});
    }
    fn relation(self: *Infer) !Id {
        return try @constCast(self.store).sym("Relation");
    }

    fn freshTypeVar(self: *Infer) TypeError!Id {
        // User symbols may already occupy the textual _tN namespace. Skip
        // every interned name so a fresh metavariable can never alias one.
        // Commit the counter only after Store.sym succeeds.
        var candidate = self.next_var;
        while (true) {
            const next_var = std.math.add(u32, candidate, 1) catch return error.StoreCapacityExceeded;
            const name = try std.fmt.allocPrint(self.env.allocator, "_t{d}", .{candidate});
            defer self.env.allocator.free(name);
            if (self.store.interner.lookup(name) == null) {
                const id = try @constCast(self.store).sym(name);
                self.next_var = next_var;
                return id;
            }
            candidate = next_var;
        }
    }
};

// ─── Tests ───

test "HM inference rejects invalid symbol interner IDs" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const symbol_id = try store.sym("valid");
    var symbol_node = store.get(symbol_id);
    symbol_node.payload = @intCast(store.interner.list.items.len);
    store.set(symbol_id, symbol_node);
    try std.testing.expectError(error.InvalidSymbolId, infer.typeOf(symbol_id));
}



test "HM substitution rejects malformed bind spans" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const name_id = try store.sym("bound");
    const value = try store.int(1);
    const body = try store.int(2);
    const binding = try store.bindSymWithBody(store.get(name_id).payload, value, body);
    var binding_node = store.get(binding);
    binding_node.span_a = .{ .start = @intCast(store.pool.items.len + 1), .len = 2 };
    store.set(binding, binding_node);

    const replacement = try store.int(3);
    try std.testing.expectError(error.InvalidExprId, infer.substInType(binding, "_t0", replacement));
}

test "HM inference rejects malformed Core spans" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const body = try store.int(1);
    const lambda_id = try store.lambda(&.{"x"}, body);
    var lambda_node = store.get(lambda_id);
    lambda_node.span_a = .{ .start = @intCast(store.pool.items.len + 1), .len = 1 };
    store.set(lambda_id, lambda_node);
    try std.testing.expectError(error.InvalidExprId, infer.typeOf(lambda_id));
}



test "HM inference rejects an application with an invalid callee ID" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    // Store.apply deliberately sanitizes invalid IDs in debug builds.
    // Construct malformed Core directly to exercise Infer's defensive boundary.
    const malformed = try store.push(.{
        .tag = .apply,
        .payload = 999,
        .aux = 0,
        .span_a = .EMPTY,
        .span_b = .EMPTY,
    });
    try std.testing.expectError(error.InvalidExprId, infer.typeOf(malformed));
}



test "HM scheme substitution handles deeply nested types iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const quantified = try store.sym("_t_scheme_deep");
    const int_type = try infer.int();
    var nested = quantified;
    for (0..4096) |_| nested = try infer.func(int_type, nested);

    var replacements = std.StringHashMap(Id).init(allocator);
    defer replacements.deinit();
    try replacements.put("_t_scheme_deep", int_type);
    const instantiated = try infer.substituteSchemeType(nested, &replacements);

    try std.testing.expect(instantiated != nested);
    try std.testing.expect(!(try infer.occurs("_t_scheme_deep", instantiated)));
}

test "HM deep resolution preserves unchanged Store nodes iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const int_type = try infer.int();
    var nested = int_type;
    for (0..4096) |_| nested = try infer.func(int_type, nested);
    const before = store.len();

    const resolved = try infer.resolveDeep(nested);
    try std.testing.expectEqual(nested, resolved);
    try std.testing.expectEqual(before, store.len());
}

test "HM unification handles deeply nested application terms iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const int_type = try infer.int();
    const bool_type = try infer.boolType();
    var left = int_type;
    var right = bool_type;
    for (0..4096) |_| {
        left = try infer.func(int_type, left);
        right = try infer.func(int_type, right);
    }

    try std.testing.expectError(error.TypeMismatch, infer.unify(left, right));
    try std.testing.expectEqual(@as(usize, 0), infer.subst.count());
}

test "HM generalization handles deeply nested type terms iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try store.sym("_t_generalize_deep");
    const int_type = try infer.int();
    var nested = variable;
    for (0..4096) |_| {
        nested = try infer.func(int_type, nested);
    }

    var scheme = try infer.generalize(nested);
    defer infer.deinitScheme(&scheme);
    try std.testing.expectEqual(@as(usize, 1), scheme.quantified.len);
    try std.testing.expectEqualStrings("_t_generalize_deep", scheme.quantified[0]);
}

test "HM occurs check handles deeply nested type terms iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try store.sym("_t_occurs_deep");
    const int_type = try infer.int();
    var nested = variable;
    for (0..4096) |_| {
        nested = try infer.func(int_type, nested);
    }

    try std.testing.expectError(error.TypeMismatch, infer.unify(variable, nested));
    try std.testing.expectEqual(@as(usize, 0), infer.subst.count());
}

test "HM substitution handles deeply nested arrows iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try store.sym("_t_subst_deep");
    const int_type = try infer.int();
    const bool_type = try infer.boolType();
    var nested = variable;
    for (0..4096) |_| nested = try infer.func(int_type, nested);

    const substituted = try infer.substInType(nested, "_t_subst_deep", bool_type);
    try std.testing.expect(substituted != nested);
    try std.testing.expect(!(try infer.occurs("_t_subst_deep", substituted)));

    const before_noop = store.len();
    const unchanged = try infer.substInType(substituted, "_t_absent", bool_type);
    try std.testing.expectEqual(substituted, unchanged);
    try std.testing.expectEqual(before_noop, store.len());
}

test "HM type rendering honors the supplied substitution table" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try store.sym("_t_external");
    const int_type = try infer.int();
    var external = TypeSubst{};
    defer external.deinit(allocator);
    try external.put(allocator, "_t_external", int_type);

    const rendered = try infer.typeStr(&external, variable, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Int", rendered);
    try std.testing.expectEqual(@as(usize, 0), infer.subst.count());
}

test "HM type rendering rejects cyclic supplied substitutions" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const first = try store.sym("_t_cycle_a");
    const second = try store.sym("_t_cycle_b");
    var external = TypeSubst{};
    defer external.deinit(allocator);
    try external.put(allocator, "_t_cycle_a", second);
    try external.put(allocator, "_t_cycle_b", first);

    try std.testing.expectError(error.TypeMismatch, infer.typeStr(&external, first, allocator));
}

test "HM type rendering preserves dependent binder syntax" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const binder = try store.sym("x");
    const int_type = try infer.int();
    const bool_type = try infer.boolType();
    const domain = try store.pushSpan(&.{int_type});
    const dependent = try store.addNode(.{
        .tag = .bind,
        .payload = store.get(binder).payload,
        .aux = bool_type,
        .span_a = domain,
        .span_b = expr.Span.EMPTY,
    });
    const rendered = try infer.typeStr(&infer.subst, dependent, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Π(x:Int).Bool", rendered);
}

test "HM type rendering handles deeply nested arrows iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const int_type = try infer.int();
    var nested = int_type;
    for (0..4096) |_| nested = try infer.func(int_type, nested);

    const rendered = try infer.typeStr(&infer.subst, nested, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqual(@as(usize, 7 * 4096 + 3), rendered.len);
    try std.testing.expect(std.mem.startsWith(u8, rendered, "Int -> Int ->"));
    try std.testing.expect(std.mem.endsWith(u8, rendered, "Int"));
}

test "HM failed inference rolls back partial substitutions" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try store.sym("_t0");
    const bool_type = try infer.boolType();
    const int_type = try infer.int();
    const second_parameter = try infer.func(bool_type, int_type);
    const signature = try infer.func(variable, second_parameter);
    try infer.env.put("f", signature);

    // A pre-existing constraint must survive rollback unchanged.
    const prior_key = try allocator.dupe(u8, "_t9");
    try infer.subst.put(allocator, prior_key, int_type);

    const function = try store.sym("f");
    const boolean = try store.boolean(true);
    const integer = try store.int(7);
    const call = try store.apply(function, &.{ boolean, integer });

    // The first argument binds _t0 to Bool. The second argument then fails
    // against the remaining Bool parameter; neither constraint may leak.
    try std.testing.expectError(error.TypeMismatch, infer.typeOf(call));
    try std.testing.expectEqual(@as(usize, 1), infer.subst.count());
    try std.testing.expectEqual(int_type, infer.subst.get("_t9").?);
    try std.testing.expect(infer.subst.get("_t0") == null);
    try std.testing.expectEqual(@as(usize, 0), infer.subst_undo.items.len);

    // The same Infer remains usable after the failed root transaction.
    const literal_type = try infer.typeOf(integer);
    const rendered = try infer.typeStr(&infer.subst, literal_type, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Int", rendered);
    try std.testing.expectEqual(@as(usize, 0), infer.subst_undo.items.len);
}

test "HM application rejects an unknown callee" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const unknown_callee = try infer.unknown();
    const integer = try store.int(3);
    const application = try store.apply(unknown_callee, &.{integer});
    try std.testing.expectError(error.IncompleteType, infer.typeOf(application));
}

test "HM resolveDeep rebuilds an application after substitution" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try infer.freshTypeVar();
    const boolean = try infer.boolType();
    const function_type = try infer.func(variable, boolean);
    const integer = try infer.int();
    try infer.bindTypeVariable(store.interner.resolve(store.get(variable).payload), integer);

    const resolved = try infer.resolveDeep(function_type);
    try std.testing.expect(resolved != function_type);
    const rendered = try infer.typeStr(&infer.subst, resolved, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Int -> Bool", rendered);
}

test "HM instantiation of a monomorphic arrow does not grow the Store" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const integer = try infer.int();
    const boolean = try infer.boolType();
    const function_type = try infer.func(integer, boolean);
    const scheme = TypeScheme{
        .ty = function_type,
        .quantified = &.{},
    };
    const store_len_before = store.len();

    const instantiated = try infer.instantiate(scheme);
    try std.testing.expectEqual(function_type, instantiated);
    try std.testing.expectEqual(store_len_before, store.len());
}

test "HM resolveDeep preserves an already-resolved application" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const integer = try infer.int();
    const boolean = try infer.boolType();
    const function_type = try infer.func(integer, boolean);
    const store_len_before = store.len();

    const resolved = try infer.resolveDeep(function_type);
    try std.testing.expectEqual(function_type, resolved);
    try std.testing.expectEqual(store_len_before, store.len());
}

test "HM unification rejects an unknown hole as a proof of compatibility" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const hole = try infer.unknown();
    const integer = try infer.int();
    try std.testing.expectError(error.IncompleteType, infer.unify(hole, integer));
    try std.testing.expectError(error.IncompleteType, infer.unify(integer, hole));
    try std.testing.expectError(error.IncompleteType, infer.unify(hole, hole));
}

test "infer — fresh type variable skips interned user names" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    const occupied = try store.sym("_t0");
    var inf = Infer.init(&store, allocator);
    defer inf.deinit();

    const fresh = try inf.freshTypeVar();
    try std.testing.expect(fresh != occupied);
    try std.testing.expectEqualStrings("_t1", store.interner.resolve(store.get(fresh).payload));
    try std.testing.expectEqual(@as(u32, 2), inf.next_var);
}

test "infer — fresh type variable counter rejects overflow without mutation" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var inf = Infer.init(&store, allocator);
    defer inf.deinit();

    inf.next_var = std.math.maxInt(u32);
    const store_len_before = store.len();
    try std.testing.expectError(error.StoreCapacityExceeded, inf.freshTypeVar());
    try std.testing.expectEqual(std.math.maxInt(u32), inf.next_var);
    try std.testing.expectEqual(store_len_before, store.len());
}


test "infer — int literal" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var inf = Infer.init(&store, allocator);
    defer inf.deinit();

    const n = try store.int(42);
    const n_l = try store.lowerRec(n);
    const t = try inf.typeOf(n_l);

    const s = try expr.toString(&store, t, allocator);
    defer allocator.free(s);
    try std.testing.expectEqualStrings("Int", s);
}

test "infer — bool literal" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var inf = Infer.init(&store, allocator);
    defer inf.deinit();

    const b = try store.boolean(true);
    const b_l = try store.lowerRec(b);
    const t = try inf.typeOf(b_l);

    const s = try expr.toString(&store, t, allocator);
    defer allocator.free(s);
    try std.testing.expectEqualStrings("Bool", s);
}

test "infer — arithmetic" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var inf = Infer.init(&store, allocator);
    defer inf.deinit();

    const a = try store.int(1);
    const b = try store.int(2);
    const sum = try store.binop("+", a, b);
    const sum_l = try store.lowerRec(sum);
    const t = try inf.typeOf(sum_l);

    const s = try expr.toString(&store, t, allocator);
    defer allocator.free(s);
    try std.testing.expectEqualStrings("Int", s);
}

test "infer — relation" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var inf = Infer.init(&store, allocator);
    defer inf.deinit();

    const s = try store.sym("socrate");
    const rel = try store.relation("mortal", &.{s}, &.{});
    const rel_l = try store.lowerRec(rel);
    const t = try inf.typeOf(rel_l);

    const str = try expr.toString(&store, t, allocator);
    defer allocator.free(str);
    try std.testing.expectEqualStrings("Relation", str);
}


test "substInType snapshots apply and bind spans across Store growth" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const func_head = try store.sym("f");
    const x = try store.sym("x");
    const replacement = try store.int(1);
    // A nested callee forces substInType to recurse before rebuilding the
    // parent application; the parent's borrowed node must already be copied.
    const func = try store.apply(func_head, &.{x});
    const right = try store.apply(func_head, &.{x});
    const root = try store.apply(func, &.{right});

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    store.nodes.shrinkAndFree(allocator, store.nodes.items.len);
    const apply_pool_capacity = store.pool.capacity;
    const apply_nodes_capacity = store.nodes.capacity;
    const applied = try infer.substInType(root, "x", replacement);
    try std.testing.expectEqual(expr.Tag.apply, store.get(applied).tag);
    const top_args = store.applyArgs(store.get(applied));
    try std.testing.expectEqual(@as(usize, 1), top_args.len);
    const substituted_callee = store.get(store.get(applied).payload);
    try std.testing.expectEqual(expr.Tag.apply, substituted_callee.tag);
    const callee_args = store.applyArgs(substituted_callee);
    try std.testing.expectEqual(replacement, callee_args[0]);
    const nested_args = store.applyArgs(store.get(top_args[0]));
    try std.testing.expectEqual(replacement, nested_args[0]);
    try std.testing.expect(store.pool.capacity > apply_pool_capacity);
    try std.testing.expect(store.nodes.capacity > apply_nodes_capacity);

    const bind_name = try store.sym("y");
    const bind_value = try store.apply(func_head, &.{x});
    const bind_body = try store.apply(func_head, &.{x});
    const bind_root = try store.bindSymWithBody(store.get(bind_name).payload, bind_value, bind_body);
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    store.nodes.shrinkAndFree(allocator, store.nodes.items.len);
    const bind_pool_capacity = store.pool.capacity;
    const bind_nodes_capacity = store.nodes.capacity;
    const bound = try infer.substInType(bind_root, "x", replacement);
    try std.testing.expectEqual(expr.Tag.bind, store.get(bound).tag);
    try std.testing.expectEqual(store.get(bind_name).payload, store.get(bound).payload);
    try std.testing.expect(store.pool.capacity > bind_pool_capacity);
    try std.testing.expect(store.nodes.capacity > bind_nodes_capacity);
}


test "infer lambda restores its parameter binding" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("x");
    const lambda = try store.lambdaNative(&.{"x"}, x);
    const lowered = try store.lowerRec(lambda);
    const inferred = try infer.typeOf(lowered);
    const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
    defer allocator.free(rendered);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "->") != null);

    try std.testing.expectError(error.UnboundVariable, infer.typeOf(x));
}

test "infer bind returns body type and restores shadowed binding" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const old_type = try store.sym("Bool");
    try infer.env.put("x", old_type);

    const value_raw = try store.int(7);
    const value = try store.lowerRec(value_raw);
    const body = try store.sym("x");
    const name = try store.interner.intern("x");
    const binding = try store.bindSymWithBody(name, value, body);
    const inferred = try infer.typeOf(binding);
    const inferred_node = store.get(inferred);
    try std.testing.expectEqual(expr.Tag.sym, inferred_node.tag);
    const inferred_name = store.interner.resolve(inferred_node.payload);
    try std.testing.expectEqualStrings("Int", inferred_name);

    const after = try infer.typeOf(body);
    const after_node = store.get(after);
    try std.testing.expectEqual(expr.Tag.sym, after_node.tag);
    const after_name = store.interner.resolve(after_node.payload);
    try std.testing.expectEqualStrings("Bool", after_name);
}


test "infer application unifies a lambda parameter with its argument" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("x");
    const lambda = try store.lambdaNative(&.{"x"}, x);
    const argument = try store.int(42);
    const application = try store.apply(lambda, &.{argument});
    const lowered = try store.lowerRec(application);
    const inferred = try infer.typeOf(lowered);
    const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Int", rendered);
}

test "infer multi-argument application consumes curried arrows left to right" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const y = try store.sym("y");
    const lambda = try store.lambdaNative(&.{"x", "y"}, y);
    const one = try store.int(1);
    const truth = try store.boolean(true);
    const application = try store.apply(lambda, &.{ one, truth });
    const lowered = try store.lowerRec(application);
    const inferred = try infer.typeOf(lowered);
    const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Bool", rendered);
}

test "infer higher-order application constrains an unknown function parameter" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const f = try store.sym("f");
    const x = try store.sym("x");
    const body = try store.apply(f, &.{x});
    const higher_order = try store.lambdaNative(&.{"f", "x"}, body);
    const y = try store.sym("y");
    const identity = try store.lambdaNative(&.{"y"}, y);
    const integer = try store.int(7);
    const application = try store.apply(higher_order, &.{ identity, integer });
    const lowered = try store.lowerRec(application);
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const capacity_before = store.pool.capacity;
    const inferred = try infer.typeOf(lowered);
    try std.testing.expect(store.pool.capacity > capacity_before);
    const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Int", rendered);
}

test "infer arithmetic rejects incompatible operand types" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const integer = try store.int(1);
    const boolean = try store.boolean(true);
    const addition = try store.binop("+", integer, boolean);
    const lowered = try store.lowerRec(addition);
    try std.testing.expectError(error.TypeMismatch, infer.typeOf(lowered));
}

test "infer occurs check rejects unsupported Core nodes conservatively" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const hole = try store.hole(0);
    try std.testing.expectError(error.ExtensionNotLowered, infer.occurs("_t0", hole));

    const constructor = try store.sym("Box");
    const wrapped_hole = try store.apply(constructor, &.{hole});
    try std.testing.expectError(error.ExtensionNotLowered, infer.occurs("_t0", wrapped_hole));
}

test "infer resolveType follows long substitution chains iteratively" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const chain_len = 256;
    const variables = try allocator.alloc(Id, chain_len);
    defer allocator.free(variables);
    for (variables) |*variable| variable.* = try infer.freshTypeVar();

    for (0..chain_len - 1) |i| {
        const name = store.interner.resolve(store.get(variables[i]).payload);
        try infer.bindTypeVariable(name, variables[i + 1]);
    }
    const integer = try infer.int();
    const last_name = store.interner.resolve(store.get(variables[chain_len - 1]).payload);
    try infer.bindTypeVariable(last_name, integer);

    try std.testing.expectEqual(integer, try infer.resolveType(variables[0]));
}

test "infer resolveType rejects cyclic substitution tables" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const first = try infer.freshTypeVar();
    const second = try infer.freshTypeVar();
    const first_name = store.interner.resolve(store.get(first).payload);
    const second_name = store.interner.resolve(store.get(second).payload);

    try infer.subst.put(allocator, try allocator.dupe(u8, first_name), second);
    try infer.subst.put(allocator, try allocator.dupe(u8, second_name), first);

    try std.testing.expectError(error.TypeMismatch, infer.resolveType(first));
}

test "infer unification rejects infinite types with occurs check" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try infer.freshTypeVar();
    const integer = try infer.int();
    const recursive = try infer.func(variable, integer);
    try std.testing.expectError(error.TypeMismatch, infer.unify(variable, recursive));
}

test "type variable names require a numeric suffix" {
    try std.testing.expect(Infer.isTypeVariable("_t0"));
    try std.testing.expect(Infer.isTypeVariable("_t42"));
    try std.testing.expect(!Infer.isTypeVariable("_text"));
    try std.testing.expect(!Infer.isTypeVariable("_t"));
    try std.testing.expect(!Infer.isTypeVariable("_t1x"));
    try std.testing.expect(!Infer.isTypeVariable("t0"));
}

test "HM let identity is instantiated independently at Int and Bool" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("x");
    const identity = try store.lambdaNative(&.{"x"}, x);
    const id_symbol = try store.sym("id");
    const integer = try store.int(7);
    const boolean = try store.boolean(true);
    const int_call = try store.apply(id_symbol, &.{integer});
    const bool_call = try store.apply(id_symbol, &.{boolean});

    const first_name = try store.interner.intern("first");
    const body = try store.bindSymWithBody(first_name, int_call, bool_call);
    const id_name = try store.interner.intern("id");
    const root = try store.bindSymWithBody(id_name, identity, body);
    const lowered = try store.lowerRec(root);

    const inferred = try infer.typeOf(lowered);
    const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Bool", rendered);
}

test "HM lambda parameters remain monomorphic inside nested let bindings" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const id = try store.sym("id");
    const integer = try store.int(7);
    const boolean = try store.boolean(true);
    const int_call = try store.apply(id, &.{integer});
    const bool_call = try store.apply(id, &.{boolean});
    const first_name = try store.interner.intern("first");
    const body = try store.bindSymWithBody(first_name, int_call, bool_call);
    const lambda = try store.lambdaNative(&.{"id"}, body);
    const lowered = try store.lowerRec(lambda);

    try std.testing.expectError(error.TypeMismatch, infer.typeOf(lowered));
}

test "HM free-variable collection excludes quantified variables per scheme" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try infer.freshTypeVar();
    const variable_name = try allocator.dupe(u8, store.interner.resolve(store.get(variable).payload));
    defer allocator.free(variable_name);

    const quantified_name = try allocator.dupe(u8, variable_name);
    const quantified = try allocator.alloc([]const u8, 1);
    quantified[0] = quantified_name;
    _ = try infer.replaceScheme("poly", .{ .ty = variable, .quantified = quantified });
    _ = try infer.replaceScheme("mono", .{ .ty = variable, .quantified = try allocator.alloc([]const u8, 0) });

    var free_vars = std.StringHashMap(void).init(allocator);
    defer free_vars.deinit();
    try infer.collectEnvironmentVariables(&free_vars);

    // The same variable is bound in one scheme but free in another. Its
    // presence in the environment must be determined per scheme, not globally.
    try std.testing.expect(free_vars.contains(variable_name));
}

test "HM free-variable collection ignores variables quantified by every scheme" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try infer.freshTypeVar();
    const variable_name = try allocator.dupe(u8, store.interner.resolve(store.get(variable).payload));
    defer allocator.free(variable_name);
    const quantified_name = try allocator.dupe(u8, variable_name);
    const quantified = try allocator.alloc([]const u8, 1);
    quantified[0] = quantified_name;
    _ = try infer.replaceScheme("poly", .{ .ty = variable, .quantified = quantified });

    var free_vars = std.StringHashMap(void).init(allocator);
    defer free_vars.deinit();
    try infer.collectEnvironmentVariables(&free_vars);
    try std.testing.expect(!free_vars.contains(variable_name));
}

test "HM does not generalize variables captured from the outer environment" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("x");
    const id = try store.sym("id");
    const integer = try store.int(7);
    const boolean = try store.boolean(true);
    const int_call = try store.apply(id, &.{integer});
    const bool_call = try store.apply(id, &.{boolean});

    const first_name = try store.interner.intern("first");
    const uses = try store.bindSymWithBody(first_name, int_call, bool_call);
    const id_name = try store.interner.intern("id");
    const local_id = try store.bindSymWithBody(id_name, x, uses);
    const lambda = try store.lambdaNative(&.{"x"}, local_id);
    const lowered = try store.lowerRec(lambda);

    try std.testing.expectError(error.TypeMismatch, infer.typeOf(lowered));
}

test "HM restores an outer polymorphic scheme after lexical shadowing" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("x");
    const identity = try store.lambdaNative(&.{"x"}, x);
    const id = try store.sym("id");
    const inner_use = try store.sym("id");
    const integer = try store.int(7);
    const boolean = try store.boolean(true);
    const outer_use = try store.apply(id, &.{boolean});

    const temp_name = try store.interner.intern("temp");
    const after_shadow = try store.bindSymWithBody(temp_name, integer, outer_use);
    const id_name = try store.interner.intern("id");
    const shadowed = try store.bindSymWithBody(id_name, integer, inner_use);
    const sequence_name = try store.interner.intern("sequence");
    const body = try store.bindSymWithBody(sequence_name, shadowed, after_shadow);
    const root = try store.bindSymWithBody(id_name, identity, body);
    const lowered = try store.lowerRec(root);

    const inferred = try infer.typeOf(lowered);
    const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Bool", rendered);
}


test "HM resolveDeep and scheme substitution snapshot sibling arguments across Store growth" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const f = try store.sym("f");
    const x = try store.sym("x");
    const y = try store.sym("y");
    const replacement = try store.int(9);
    const left = try store.apply(f, &.{x});
    const right = try store.apply(f, &.{y});
    const root = try store.apply(f, &.{ left, right });

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const resolve_capacity = store.pool.capacity;
    const resolved = try infer.resolveDeep(root);
    try std.testing.expect(store.pool.capacity > resolve_capacity);
    const resolved_args = store.applyArgs(store.get(resolved));
    try std.testing.expectEqual(@as(usize, 2), resolved_args.len);
    const resolved_left = store.applyArgs(store.get(resolved_args[0]));
    const resolved_right = store.applyArgs(store.get(resolved_args[1]));
    try std.testing.expectEqual(x, resolved_left[0]);
    try std.testing.expectEqual(y, resolved_right[0]);

    var replacements = std.StringHashMap(Id).init(allocator);
    defer replacements.deinit();
    try replacements.put("x", replacement);
    try replacements.put("y", replacement);
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const substitute_capacity = store.pool.capacity;
    const substituted = try infer.substituteSchemeType(root, &replacements);
    try std.testing.expect(store.pool.capacity > substitute_capacity);
    const substituted_args = store.applyArgs(store.get(substituted));
    try std.testing.expectEqual(@as(usize, 2), substituted_args.len);
    const substituted_left = store.applyArgs(store.get(substituted_args[0]));
    const substituted_right = store.applyArgs(store.get(substituted_args[1]));
    try std.testing.expectEqual(replacement, substituted_left[0]);
    try std.testing.expectEqual(replacement, substituted_right[0]);
}

test "HM arithmetic copies operand IDs before recursive inference grows Store" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const plus = try store.sym("+");
    const x = try store.sym("x");
    const lambda = try store.lambdaNative(&.{"x"}, x);
    const integer = try store.int(4);
    const root = try store.apply(plus, &.{ lambda, integer });
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const capacity_before = store.pool.capacity;

    try std.testing.expectError(error.TypeMismatch, infer.typeOf(root));
    try std.testing.expect(store.pool.capacity > capacity_before);
}

test "HM bind preserves body ID when value inference grows Store" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("x");
    const value = try store.lambdaNative(&.{"x"}, x);
    const body = try store.sym("f");
    const name = try store.interner.intern("f");
    const binding = try store.bindSymWithBody(name, value, body);
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    store.nodes.shrinkAndFree(allocator, store.nodes.items.len);
    const pool_capacity_before = store.pool.capacity;
    const nodes_capacity_before = store.nodes.capacity;

    const inferred = try infer.typeOf(binding);
    try std.testing.expect(store.pool.capacity > pool_capacity_before);
    try std.testing.expect(store.nodes.capacity > nodes_capacity_before);
    const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
    defer allocator.free(rendered);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "->") != null);
}


test "LinearChecker enforces zero one and many usage quantities" {
    var checker = LinearChecker.init(std.testing.allocator);
    defer checker.deinit();

    try checker.declare("unused", .zero);
    try checker.declare("once", .one);
    try checker.declare("many", .many);
    try checker.use("once");
    try checker.use("many");
    try checker.use("many");
    try checker.check();
}

test "LinearChecker diagnostics are deterministic across insertion order" {
    var first = LinearChecker.init(std.testing.allocator);
    defer first.deinit();
    var second = LinearChecker.init(std.testing.allocator);
    defer second.deinit();

    try first.declare("zeta", .one);
    try first.declare("alpha", .one);
    try first.use("zeta");
    try first.use("zeta");
    try first.use("orphan");

    try second.declare("alpha", .one);
    try second.declare("zeta", .one);
    try second.use("orphan");
    try second.use("zeta");
    try second.use("zeta");

    const first_diagnostics = try first.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(first_diagnostics);
    const second_diagnostics = try second.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(second_diagnostics);

    try std.testing.expectEqualStrings(first_diagnostics, second_diagnostics);
    const alpha_pos = std.mem.indexOf(u8, first_diagnostics, "alpha");
    const orphan_pos = std.mem.indexOf(u8, first_diagnostics, "orphan");
    try std.testing.expect(alpha_pos != null and orphan_pos != null);
    try std.testing.expect(alpha_pos.? < orphan_pos.?);
}

test "LinearChecker formats a valid context as empty diagnostics" {
    var checker = LinearChecker.init(std.testing.allocator);
    defer checker.deinit();

    try checker.declare("x", .one);
    try checker.use("x");
    try checker.check();

    const diagnostics = try checker.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(diagnostics);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.len);
}

test "LinearChecker redeclaration replaces quantity without leaking keys" {
    var checker = LinearChecker.init(std.testing.allocator);
    defer checker.deinit();

    try checker.declare("resource", .one);
    try checker.declare("resource", .zero);
    try checker.check();

    try checker.declare("resource", .one);
    try std.testing.expectError(error.LinearViolation, checker.check());

    try checker.use("resource");
    try checker.check();
}

test "LinearChecker rejects and reports uses without declarations" {
    var checker = LinearChecker.init(std.testing.allocator);
    defer checker.deinit();

    try checker.use("undeclared");
    try std.testing.expectError(error.LinearViolation, checker.check());
    try std.testing.expect(checker.hasErrors());

    const diagnostics = try checker.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(diagnostics);
    try std.testing.expect(std.mem.endsWith(u8, diagnostics, "undeclared is used but not declared\n"));
    try std.testing.expect(std.mem.indexOfScalar(u8, diagnostics, 92) == null);
}

test "LinearChecker reports a concrete duplicate-use violation" {
    var checker = LinearChecker.init(std.testing.allocator);
    defer checker.deinit();

    try checker.declare("x", .one);
    try checker.use("x");
    try checker.use("x");
    try std.testing.expectError(error.LinearViolation, checker.check());
    const diagnostics = try checker.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(diagnostics);
    try std.testing.expect(std.mem.indexOf(u8, diagnostics, "x expects 1 use(s), observed many") != null);
}

test "LinearChecker distinguishes zero-use violation from satisfied zero quantity" {
    var checker = LinearChecker.init(std.testing.allocator);
    defer checker.deinit();

    try checker.declare("must_be_unused", .zero);
    try checker.declare("must_be_used", .one);
    try checker.use("must_be_unused");
    try checker.use("must_be_used");
    try std.testing.expectError(error.LinearViolation, checker.check());
    const diagnostics = try checker.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(diagnostics);
    try std.testing.expect(std.mem.indexOf(u8, diagnostics, "must_be_unused expects 0 use(s), observed 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, diagnostics, "must_be_used") == null);
}


test "DependentChecker rejects unsupported dependent type constructors" {
    var checker = DependentChecker.init(std.testing.allocator);
    defer checker.deinit();

    try std.testing.expectError(error.ExtensionNotLowered, checker.vecType(3, 1));
    try std.testing.expectError(error.ExtensionNotLowered, checker.piType("x", 1, 1));
    try std.testing.expectError(error.ExtensionNotLowered, checker.sigmaType("x", 1, 1));
    try std.testing.expectError(error.ExtensionNotLowered, checker.checkVecAppend(2, 3, 1));
    try std.testing.expectError(
        error.ExtensionNotLowered,
        DependentChecker.formatJudgment(0, std.testing.allocator),
    );
}


test "HM inference gives core list constructors polymorphic schemes" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const cons_int = try store.apply(
        try store.sym("cons"),
        &.{ try store.int(1), try store.sym("nil") },
    );
    const int_type = try infer.typeOf(try store.lowerRec(cons_int));
    const int_text = try infer.typeStr(&infer.subst, int_type, allocator);
    defer allocator.free(int_text);
    try std.testing.expectEqualStrings("List Int", int_text);

    const string_value = try store.lit(.{ .str = try store.interner.intern("a") });
    const cons_string = try store.apply(
        try store.sym("cons"),
        &.{ string_value, try store.sym("nil") },
    );
    const string_type = try infer.typeOf(try store.lowerRec(cons_string));
    const string_text = try infer.typeStr(&infer.subst, string_type, allocator);
    defer allocator.free(string_text);
    try std.testing.expectEqualStrings("List String", string_text);
}

test "HM inference rejects unbound symbols but preserves explicit holes" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const missing = try store.sym("missing_binding");
    try std.testing.expectError(error.UnboundVariable, infer.typeOf(missing));

    const hole = try store.hole(0);
    const hole_type = try infer.typeOf(hole);
    const rendered = try infer.typeStr(&infer.subst, hole_type, allocator);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("?", rendered);
}

test "HM inference rejects invalid Core expression IDs" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);

    try std.testing.expectError(error.InvalidExprId, infer.typeOf(expr.NULL));
    try std.testing.expectError(error.InvalidExprId, infer.typeOf(0));
}


test "TypeEnv.infer delegates to HM and imports monomorphic bindings" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = TypeEnv.init(allocator);
    defer env.deinit();
    const integer = try store.sym("Int");
    try env.put("external_value", integer);
    const external = try store.sym("external_value");
    const lowered = try store.lowerRec(external);
    const rendered = try env.infer(&store, lowered);
    defer allocator.free(rendered);
    try std.testing.expectEqualStrings("Int", rendered);
}

test "TypeEnv.infer propagates HM type mismatches" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = TypeEnv.init(allocator);
    defer env.deinit();
    const plus = try store.sym("+");
    const integer = try store.int(1);
    const boolean = try store.boolean(true);
    const expression = try store.apply(plus, &.{ integer, boolean });
    const lowered = try store.lowerRec(expression);
    try std.testing.expectError(error.TypeMismatch, env.infer(&store, lowered));
}

test "TypeEnv.infer rejects an unbound symbol" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = TypeEnv.init(allocator);
    defer env.deinit();
    const missing = try store.sym("not_in_environment");
    const lowered = try store.lowerRec(missing);
    try std.testing.expectError(error.UnboundVariable, env.infer(&store, lowered));
}

test "HM generalization releases quantified names across allocation failures" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const variable = try store.sym("_t_generalize_oom");
    const int_type = try store.sym("Int");
    const arrow = try store.sym("->");
    const ty = try store.apply(arrow, &.{ variable, int_type });

    // Sweep successive allocation points. In particular, this reaches the
    // interval after the quantified name is duplicated but before it is
    // appended to the owned slice builder.
    var fail_index: usize = 0;
    while (fail_index < 16) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(allocator, .{});
        failing.fail_index = fail_index;
        var infer = Infer.init(&store, failing.allocator());
        var scheme: ?TypeScheme = null;
        const result = infer.generalize(ty);
        if (result) |value| {
            scheme = value;
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
        }
        if (scheme) |*value| infer.deinitScheme(value);
        infer.deinit();
        if (!failing.has_induced_failure) break;
    }
}

test "HM generalization orders quantified variables deterministically" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const a = try store.sym("_t9");
    const b = try store.sym("_t2");
    const arrow = try store.sym("->");
    const ty = try store.apply(arrow, &.{ a, b });
    var scheme = try infer.generalize(ty);
    defer infer.deinitScheme(&scheme);

    try std.testing.expectEqual(@as(usize, 2), scheme.quantified.len);
    try std.testing.expectEqualStrings("_t2", scheme.quantified[0]);
    try std.testing.expectEqualStrings("_t9", scheme.quantified[1]);
}


test "HM occurs-check and generalization reject cyclic Core type graphs" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const tuple = try store.sym("Tuple");
    const integer = try store.sym("Int");
    const malformed = try store.apply(tuple, &.{integer});
    const node = store.get(malformed);
    const start: usize = node.span_a.start;
    const length: usize = node.span_a.len;
    store.pool.items[start + length - 1] = malformed;

    try std.testing.expectError(error.CyclicType, infer.occurs("_t0", malformed));
    try std.testing.expectError(error.CyclicType, infer.generalize(malformed));
    try std.testing.expectError(error.CyclicType, infer.resolveDeep(malformed));

    var replacements = std.StringHashMap(Id).init(allocator);
    defer replacements.deinit();
    try replacements.put("_t0", integer);
    try std.testing.expectError(error.CyclicType, infer.substituteSchemeType(malformed, &replacements));
}

test "HM graph walkers accept shared acyclic type nodes" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const arrow = try store.sym("->");
    const integer = try store.sym("Int");
    const shared = try store.apply(arrow, &.{ integer, integer });
    const root = try store.apply(arrow, &.{ shared, shared });

    try std.testing.expect(!(try infer.occurs("_t0", root)));
    const resolved = try infer.resolveDeep(root);
    try std.testing.expectEqual(root, resolved);

    var replacements = std.StringHashMap(Id).init(allocator);
    defer replacements.deinit();
    try replacements.put("_t0", integer);
    try std.testing.expectEqual(root, try infer.substituteSchemeType(root, &replacements));
}

test "HM generalization rejects non-type Core terms" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const literal = try store.int(7);
    try std.testing.expectError(error.ExtensionNotLowered, infer.generalize(literal));
}

