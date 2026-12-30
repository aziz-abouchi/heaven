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

pub fn typeSize(allocator: std.mem.Allocator, store: *const Store, ty: Type) u32 {
    const node = store.get(ty);
    switch (node.tag) {
        .sym => {
            const name = store.interner.resolve(node.payload);
            if (std.mem.eql(u8, name, "Int")) return 8;
            if (std.mem.eql(u8, name, "Bool")) return 1;
            if (std.mem.eql(u8, name, "Float")) return 8;
            if (std.mem.eql(u8, name, "Unit")) return 0;
            if (std.mem.eql(u8, name, "String")) return 16;
            // Les types comme "List", "Tuple", "->" sont des applications, pas des symboles seuls.
            return 1; // fallback pour les symboles inconnus
        },
        .apply => {
            const func_node = store.get(node.payload);
            if (func_node.tag != .sym) return 1;
            const func_name = store.interner.resolve(func_node.payload);
            const args = store.applyArgs(node);

            // Liste : (List elem)
            if (std.mem.eql(u8, func_name, "List")) {
                if (args.len == 1) {
                    const elem_size = typeSize(allocator, store, args[0]);
                    return 8 + elem_size; // estimation : 8 octets pour le pointeur + taille de l'élément
                }
                return 1;
            }

            // Tuple : (Tuple field1 field2 ...)
            if (std.mem.eql(u8, func_name, "Tuple")) {
                var total: u32 = 0;
                for (args) |arg| {
                    total += typeSize(allocator, store, arg);
                }
                return total;
            }

            // Flèche : (-> arg ret) ou (-> param arg ret) selon l'encodage
            if (std.mem.eql(u8, func_name, "->")) {
                // En général, une flèche a 2 ou 3 arguments : paramètre de type, domaine, codomaine
                // On ne prend que le domaine et le codomaine pour la taille
                if (args.len >= 2) {
                    const dom = args[args.len - 2]; // avant-dernier
                    const cod = args[args.len - 1]; // dernier
                    return typeSize(allocator, store, dom) + typeSize(allocator, store, cod);
                }
                return 16; // fallback
            }

            // Autres applications inconnues
            return 1;
        },
        // Autres tags (bind, lambda, etc.) → fallback
        else => return 1,
    }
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
        var it = self.declared.iterator();
        while (it.next()) |e| {
            const name = e.key_ptr.*;
            const expected = e.value_ptr.*;
            const actual = self.usage.get(name) orelse .zero;
            const ok = switch (expected) {
                .zero => actual == .zero,
                .one => actual == .one,
                .many => true,
            };
            if (!ok) return error.LinearViolation;
        }

        // Uses may be recorded before declarations, but every observed use
        // must resolve to a declared resource by the time checking completes.
        var used = self.usage.iterator();
        while (used.next()) |entry| {
            if (!self.declared.contains(entry.key_ptr.*)) return error.LinearViolation;
        }
    }

    pub fn hasErrors(self: *LinearChecker) bool {
        self.check() catch return true;
        return false;
    }

    pub fn formatErrors(self: *LinearChecker, allocator: std.mem.Allocator) ![]u8 {
        var output = std.ArrayListUnmanaged(u8){};
        errdefer output.deinit(allocator);

        // Hash-map iteration order is unspecified. Sort names before emitting
        // diagnostics so identical failures produce byte-identical output.
        const declared_names = try allocator.alloc([]const u8, self.declared.count());
        defer allocator.free(declared_names);
        var declared_it = self.declared.iterator();
        var declared_index: usize = 0;
        while (declared_it.next()) |entry| : (declared_index += 1) {
            declared_names[declared_index] = entry.key_ptr.*;
        }
        std.mem.sort([]const u8, declared_names, {}, struct {
            fn lessThan(_: void, left: []const u8, right: []const u8) bool {
                return std.mem.lessThan(u8, left, right);
            }
        }.lessThan);

        for (declared_names) |name| {
            const expected = self.declared.get(name).?;
            const actual = self.usage.get(name) orelse .zero;
            const satisfied = switch (expected) {
                .zero => actual == .zero,
                .one => actual == .one,
                .many => true,
            };
            if (satisfied) continue;
            const line = try std.fmt.allocPrint(
                allocator,
                "  linearity violation: {s} expects {s} use(s), observed {s}\\n",
                .{ name, expected.format(), actual.format() },
            );
            defer allocator.free(line);
            try output.appendSlice(allocator, line);
        }

        const used_names = try allocator.alloc([]const u8, self.usage.count());
        defer allocator.free(used_names);
        var used_it = self.usage.iterator();
        var used_index: usize = 0;
        while (used_it.next()) |entry| : (used_index += 1) {
            used_names[used_index] = entry.key_ptr.*;
        }
        std.mem.sort([]const u8, used_names, {}, struct {
            fn lessThan(_: void, left: []const u8, right: []const u8) bool {
                return std.mem.lessThan(u8, left, right);
            }
        }.lessThan);

        for (used_names) |name| {
            if (self.declared.contains(name)) continue;
            const line = try std.fmt.allocPrint(
                allocator,
                "  linearity violation: {s} is used but not declared\\n",
                .{name},
            );
            defer allocator.free(line);
            try output.appendSlice(allocator, line);
        }
        if (output.items.len == 0) {
            try output.appendSlice(allocator, "  linearity check failed without a classified declaration\\n");
        }
        return try output.toOwnedSlice(allocator);
    }
};

pub const TypeError = error{
    InvalidExprId,
    UninitializedBinding,
    UnboundVariable,
    TypeMismatch,
    ArityMismatch,
    OutOfMemory,
    ExtensionNotLowered,
    StoreCapacityExceeded,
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

pub const Infer = struct {
    store: *const Store,
    subst: TypeSubst = .{},
    env: TypeEnv,
    schemes: std.StringHashMap(TypeScheme),
    next_var: u32 = 0,
    // Active nested unification transaction. Keys remain owned by subst;
    // the trail only records which insertions must be removed on rollback.
    active_trail: ?*std.ArrayListUnmanaged([]const u8) = null,

    pub fn init(store: *const Store, allocator: std.mem.Allocator) Infer {
        return .{
            .store = store,
            .env = TypeEnv.init(allocator),
            .schemes = std.StringHashMap(TypeScheme).init(allocator),
        };
    }

    fn deinitSubstitution(self: *Infer, substitution: *TypeSubst) void {
        var it = substitution.iterator();
        while (it.next()) |entry| self.env.allocator.free(entry.key_ptr.*);
        substitution.deinit(self.env.allocator);
        substitution.* = .{};
    }

    fn rollbackTrail(self: *Infer, trail: *std.ArrayListUnmanaged([]const u8), checkpoint: usize) void {
        while (trail.items.len > checkpoint) {
            const key = trail.pop().?;
            if (self.subst.fetchRemove(key)) |removed| {
                self.env.allocator.free(removed.key);
            }
        }
    }

    /// Infer one root transactionally. Successful insertions remain in the
    /// substitution; failed roots remove only bindings inserted since entry.
    /// Nested calls share the outer trail and therefore remain rollback-safe.
    pub fn typeOfIsolated(self: *Infer, id: Id) TypeError!Id {
        var local_trail: std.ArrayListUnmanaged([]const u8) = .{};
        const parent_trail = self.active_trail;
        const trail = parent_trail orelse &local_trail;
        const checkpoint = trail.items.len;
        if (parent_trail == null) self.active_trail = trail;
        defer if (parent_trail == null) {
            self.active_trail = null;
            local_trail.deinit(self.env.allocator);
        };
        errdefer self.rollbackTrail(trail, checkpoint);
        return try self.typeOf(id);
    }

    fn deinitScheme(self: *Infer, scheme: *TypeScheme) void {
        for (scheme.quantified) |name| self.env.allocator.free(name);
        self.env.allocator.free(scheme.quantified);
    }

    pub fn deinit(self: *Infer) void {
        var schemes_it = self.schemes.iterator();
        while (schemes_it.next()) |entry| {
            self.env.allocator.free(entry.key_ptr.*);
            self.deinitScheme(entry.value_ptr);
        }
        self.schemes.deinit();
        var it = self.subst.iterator();
        while (it.next()) |entry| self.env.allocator.free(entry.key_ptr.*);
        self.subst.deinit(self.env.allocator);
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

    fn collectTypeVariables(self: *Infer, ty: Id, set: *std.StringHashMap(void)) TypeError!void {
        const resolved = try self.resolveType(ty);
        const node = self.store.get(resolved);
        switch (node.tag) {
            .sym => {
                const name = self.store.interner.resolve(node.payload);
                if (isTypeVariable(name)) try set.put(name, {});
            },
            .apply => {
                try self.collectTypeVariables(node.payload, set);
                for (self.store.applyArgs(node)) |arg|
                    try self.collectTypeVariables(arg, set);
            },
            else => {},
        }
    }

    fn collectEnvironmentVariables(self: *Infer, set: *std.StringHashMap(void)) TypeError!void {
        var env_it = self.env.bindings.iterator();
        while (env_it.next()) |entry|
            try self.collectTypeVariables(entry.value_ptr.*, set);

        var scheme_it = self.schemes.iterator();
        while (scheme_it.next()) |entry| {
            var local = std.StringHashMap(void).init(self.env.allocator);
            defer local.deinit();
            try self.collectTypeVariables(entry.value_ptr.ty, &local);
            for (entry.value_ptr.quantified) |quantified|
                _ = local.remove(quantified);
            var local_it = local.iterator();
            while (local_it.next()) |variable|
                try set.put(variable.key_ptr.*, {});
        }
    }

    fn resolveDeep(self: *Infer, ty: Id) TypeError!Id {
        const resolved = try self.resolveType(ty);
        if (resolved != ty) return try self.resolveDeep(resolved);
        const node = self.store.get(resolved);
        if (node.tag != .apply) return resolved;

        // resolveDeep recursively rebuilds nested applications in this same
        // Store. Own the child IDs before descending so sibling reads cannot
        // outlive a pool reallocation performed by an earlier child.
        const args = try self.store.snapshotArgs(self.env.allocator, self.store.applyArgs(node));
        defer self.env.allocator.free(args);
        const new_func = try self.resolveDeep(node.payload);
        var new_args = std.ArrayListUnmanaged(Id){};
        defer new_args.deinit(self.env.allocator);
        for (args) |arg|
            try new_args.append(self.env.allocator, try self.resolveDeep(arg));
        return @constCast(self.store).apply(new_func, new_args.items) catch |err| return err;
    }

    fn generalize(self: *Infer, ty: Id) TypeError!TypeScheme {
        var type_vars = std.StringHashMap(void).init(self.env.allocator);
        defer type_vars.deinit();
        var env_vars = std.StringHashMap(void).init(self.env.allocator);
        defer env_vars.deinit();
        try self.collectTypeVariables(ty, &type_vars);
        try self.collectEnvironmentVariables(&env_vars);

        // Hash-map iteration order is deliberately unspecified. Sort the
        // candidates before assigning scheme slots so instantiation and
        // diagnostics remain reproducible across process/hash seeds.
        var candidates = std.ArrayListUnmanaged([]const u8){};
        defer candidates.deinit(self.env.allocator);
        var it = type_vars.iterator();
        while (it.next()) |entry| {
            const name = entry.key_ptr.*;
            if (!env_vars.contains(name))
                try candidates.append(self.env.allocator, name);
        }
        std.mem.sort([]const u8, candidates.items, {}, struct {
            fn lessThan(_: void, left: []const u8, right: []const u8) bool {
                return std.mem.lessThan(u8, left, right);
            }
        }.lessThan);

        var quantified = std.ArrayListUnmanaged([]const u8){};
        errdefer {
            for (quantified.items) |name| self.env.allocator.free(name);
            quantified.deinit(self.env.allocator);
        }
        for (candidates.items) |name|
            try quantified.append(self.env.allocator, try self.env.allocator.dupe(u8, name));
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
        const resolved = try self.resolveType(ty);
        const node = self.store.get(resolved);
        switch (node.tag) {
            .sym => {
                const name = self.store.interner.resolve(node.payload);
                if (replacements.get(name)) |replacement| return replacement;
                return resolved;
            },
            .apply => {
                // Recursive substitution may append to the Store. Snapshot
                // siblings before descending into the callee or first operand.
                const source_args = try self.store.snapshotArgs(self.env.allocator, self.store.applyArgs(node));
                defer self.env.allocator.free(source_args);
                const new_func = try self.substituteSchemeType(node.payload, replacements);
                var args = std.ArrayListUnmanaged(Id){};
                defer args.deinit(self.env.allocator);
                for (source_args) |arg|
                    try args.append(self.env.allocator, try self.substituteSchemeType(arg, replacements));
                return @constCast(self.store).apply(new_func, args.items) catch |err| return err;
            },
            else => return resolved,
        }
    }

    fn instantiate(self: *Infer, scheme: TypeScheme) TypeError!Id {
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
        const app_args = try self.store.snapshotArgs(self.env.allocator, self.store.applyArgs(apply_node));
        defer self.env.allocator.free(app_args);
        var current_type = try self.resolveType(try self.typeOf(apply_node.payload));
        if (app_args.len == 0) return current_type;

        for (app_args) |arg| {
            current_type = try self.resolveType(current_type);
            if (current_type >= self.store.len()) return error.ExtensionNotLowered;
            var func_node = self.store.get(current_type);

            // An unknown function remains exploratory; it is not proof of callability.
            if (func_node.tag == .sym) {
                const name = self.store.interner.resolve(func_node.payload);
                if (std.mem.eql(u8, name, "?")) return self.unknown();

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
            const arrow_name = self.store.interner.resolve(arrow_node.payload);
            if (!std.mem.eql(u8, arrow_name, "->")) return error.TypeMismatch;

            const arrow_args = self.store.applyArgs(func_node);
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
        if (ty >= self.store.len()) return error.ExtensionNotLowered;
        const node = self.store.get(ty);
        if (node.tag != .sym) return ty;
        const name = self.store.interner.resolve(node.payload);
        if (!isTypeVariable(name)) return ty;
        if (self.subst.get(name)) |replacement| return try self.resolveType(replacement);
        return ty;
    }

    fn occurs(self: *Infer, variable: []const u8, ty: Id) TypeError!bool {
        const resolved = try self.resolveType(ty);
        const node = self.store.get(resolved);
        switch (node.tag) {
            .sym => return std.mem.eql(u8, self.store.interner.resolve(node.payload), variable),
            .apply => {
                if (try self.occurs(variable, node.payload)) return true;
                for (self.store.applyArgs(node)) |arg| {
                    if (try self.occurs(variable, arg)) return true;
                }
                return false;
            },
            // Type terms are restricted to symbols and applications. A Core
            // expression node (hole/evar/lambda/...) in a type position is
            // not an absent occurrence: reject it rather than silently
            // accepting an incomplete occurs check.
            else => return error.ExtensionNotLowered,
        }
    }

    fn bindTypeVariable(self: *Infer, name: []const u8, ty: Id) TypeError!void {
        const resolved = try self.resolveType(ty);
        const node = self.store.get(resolved);
        if (node.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(node.payload), name))
            return;
        if (try self.occurs(name, resolved)) return error.TypeMismatch;

        const key = try self.env.allocator.dupe(u8, name);
        if (self.active_trail) |trail| {
            // Record ownership before publishing the map entry. If either
            // allocation fails, the enclosing transaction can still unwind.
            trail.append(self.env.allocator, key) catch |err| {
                self.env.allocator.free(key);
                return err;
            };
            self.subst.put(self.env.allocator, key, resolved) catch |err| {
                _ = trail.pop();
                self.env.allocator.free(key);
                return err;
            };
        } else {
            errdefer self.env.allocator.free(key);
            try self.subst.put(self.env.allocator, key, resolved);
        }
    }

    fn unify(self: *Infer, left: Id, right: Id) TypeError!void {
        const a = try self.resolveType(left);
        const b = try self.resolveType(right);
        if (a == b) return;

        const an = self.store.get(a);
        const bn = self.store.get(b);
        if (an.tag == .sym) {
            const name = self.store.interner.resolve(an.payload);
            if (std.mem.eql(u8, name, "?")) return;
            if (isTypeVariable(name)) return self.bindTypeVariable(name, b);
        }
        if (bn.tag == .sym) {
            const name = self.store.interner.resolve(bn.payload);
            if (std.mem.eql(u8, name, "?")) return;
            if (isTypeVariable(name)) return self.bindTypeVariable(name, a);
        }

        if (an.tag != bn.tag) return error.TypeMismatch;
        if (an.tag == .sym) {
            const left_name = self.store.interner.resolve(an.payload);
            const right_name = self.store.interner.resolve(bn.payload);
            if (!std.mem.eql(u8, left_name, right_name)) return error.TypeMismatch;
            return;
        }
        if (an.tag == .apply) {
            try self.unify(an.payload, bn.payload);
            const aa = self.store.applyArgs(an);
            const ba = self.store.applyArgs(bn);
            if (aa.len != ba.len) return error.TypeMismatch;
            for (aa, ba) |x, y| try self.unify(x, y);
            return;
        }
        return error.TypeMismatch;
    }

    fn substInType(self: *Infer, t: Id, var_name: []const u8, replacement: Id) !Id {
        const node = self.store.get(t);
        switch (node.tag) {
            .sym => {
                const name = self.store.interner.resolve(node.payload);
                if (std.mem.eql(u8, name, var_name)) return replacement;
                return t;
            },
            .apply => {
                // Both the callee and its arguments may recursively append
                // nodes/pool entries. Snapshot all source data before descent.
                const func_id = node.payload;
                const args = try self.store.snapshotArgs(self.env.allocator, self.store.applyArgs(node));
                defer self.env.allocator.free(args);
                const new_func = try self.substInType(func_id, var_name, replacement);
                var new_args = std.ArrayListUnmanaged(Id){};
                defer new_args.deinit(self.env.allocator);
                for (args) |arg| {
                    try new_args.append(self.env.allocator, try self.substInType(arg, var_name, replacement));
                }
                return try @constCast(self.store).apply(new_func, new_args.items);
            },
            .bind => {
                const p = self.store.pool.items;
                const children = try self.store.snapshotArgs(self.env.allocator, node.span_a.slice(p));
                defer self.env.allocator.free(children);
                const binding_sym = node.payload;

                if (children.len != 2) return error.ExtensionNotLowered;

                var new_children = std.ArrayListUnmanaged(Id){};
                defer new_children.deinit(self.env.allocator);

                for (children) |child| {
                    try new_children.append(
                        self.env.allocator,
                        try self.substInType(child, var_name, replacement),
                    );
                }

                const sa = try @constCast(self.store).pushSpan(new_children.items);

                return @constCast(self.store).addNode(.{
                    .tag = .bind,
                    .payload = binding_sym,
                    .aux = 0,
                    .span_a = sa,
                    .span_b = expr.Span.EMPTY,
                });
            },
            else => return t,
        }
    }

    pub fn typeOf(self: *Infer, id: Id) TypeError!Id {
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
                const name = self.store.interner.resolve(node.payload);
                // platform.debug.print("sym: looking for '{s}'\n", .{name});
                if (self.schemes.get(name)) |scheme|
                    return try self.instantiate(scheme);
                if (self.env.get(name)) |t| return try self.resolveDeep(t);
                return error.UnboundVariable;
            },
            .lambda => {
                const p = self.store.pool.items;
                const body_span = node.span_a.slice(p);
                if (body_span.len == 0) return self.unknown();
                const body = body_span[body_span.len - 1];
                const param_sym = node.payload;
                const param_name = self.store.interner.resolve(param_sym);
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
                // Opérateurs binaires → Int
                const func_node = self.store.get(node.payload);
                if (func_node.tag == .sym) {
                    const name = self.store.interner.resolve(func_node.payload);
                    if (std.mem.eql(u8, name, "+") or std.mem.eql(u8, name, "-") or
                        std.mem.eql(u8, name, "*") or std.mem.eql(u8, name, "/") or
                        std.mem.eql(u8, name, "%") or std.mem.eql(u8, name, "^"))
                    {
                        const args = self.store.applyArgs(node);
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
                const p = self.store.pool.items;
                const children = node.span_a.slice(p);

                if (children.len != 2) return error.ExtensionNotLowered;
                // The value's inference/generalization may grow Store.pool.
                // Keep the body ID as a scalar before entering that recursion.
                const value_id = children[0];
                const body_id = children[1];
                // typeOf(value_id) may append nodes and reallocate Store.nodes;
                // copy the binding symbol before that recursive mutation too.
                const name_sym = node.payload;

                const val_t = try self.typeOf(value_id);
                const name = self.store.interner.resolve(name_sym);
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

    /// Register a module-level Core binding in this persistent HM engine.
    ///
    /// Store.bind encodes a declaration as [value, body], with Unit as the
    /// default body. A module declaration must register/generalize its value;
    /// treating the whole node as a lexical let would infer only that Unit body.
    ///
    /// The binding is first installed monomorphically so direct self-recursion
    /// can constrain its own type. After inferring the value, the placeholder
    /// is unified and generalized. Declarations must be registered in source
    /// order; mutually recursive top-level groups are not handled by this API.
    pub fn registerTopLevelBinding(self: *Infer, binding_id: Id) TypeError!Id {
        var local_trail: std.ArrayListUnmanaged([]const u8) = .{};
        const parent_trail = self.active_trail;
        const trail = parent_trail orelse &local_trail;
        const checkpoint = trail.items.len;
        if (parent_trail == null) self.active_trail = trail;
        defer if (parent_trail == null) {
            self.active_trail = null;
            local_trail.deinit(self.env.allocator);
        };
        errdefer self.rollbackTrail(trail, checkpoint);
        if (binding_id == expr.NULL or binding_id >= self.store.len())
            return error.InvalidExprId;
        const binding_node = self.store.get(binding_id);
        if (binding_node.tag != .bind) return error.ExtensionNotLowered;

        const children = binding_node.span_a.slice(self.store.pool.items);
        if (children.len != 2) return error.ExtensionNotLowered;
        const value_id = children[0];
        if (value_id == expr.NULL) return error.UninitializedBinding;
        const name = self.store.interner.resolve(binding_node.payload);

        const placeholder = try self.freshTypeVar();
        const mono_quantified = try self.env.allocator.alloc([]const u8, 0);
        var mono = TypeScheme{ .ty = placeholder, .quantified = mono_quantified };
        var mono_owned = true;
        errdefer if (mono_owned) self.deinitScheme(&mono);

        const previous = try self.replaceScheme(name, mono);
        mono_owned = false;
        var temporary_binding_active = true;
        errdefer if (temporary_binding_active) self.restoreScheme(name, previous);

        const value_type = try self.typeOf(value_id);
        try self.unify(placeholder, value_type);

        self.restoreScheme(name, previous);
        temporary_binding_active = false;

        var generalized = try self.generalize(placeholder);
        var generalized_owned = true;
        errdefer if (generalized_owned) self.deinitScheme(&generalized);

        const replaced = try self.replaceScheme(name, generalized);
        generalized_owned = false;
        if (replaced) |old_scheme| {
            var old = old_scheme;
            self.deinitScheme(&old);
        }

        const resolved_placeholder = try self.resolveType(placeholder);
        return resolved_placeholder;
    }

    /// Register a mutually recursive top-level function group as one HM unit.
    ///
    /// Repeated names represent multiple equations/clauses of the same function:
    /// they share one monomorphic placeholder and all clause types are unified.
    /// Distinct names can refer to each other before any body is inferred.
    /// Schemes are generalized once per distinct name after every clause passes.
    ///
    /// The operation restores previous schemes if inference fails. It does not
    /// roll back Store nodes or substitutions created during inference; callers
    /// should discard the Infer engine after an inference error. Final scheme
    /// installation is allocation-atomic.
    pub fn registerTopLevelBindingGroup(self: *Infer, binding_ids: []const Id) TypeError!void {
        if (binding_ids.len == 0) return;
        var local_trail: std.ArrayListUnmanaged([]const u8) = .{};
        const parent_trail = self.active_trail;
        const trail = parent_trail orelse &local_trail;
        const checkpoint = trail.items.len;
        if (parent_trail == null) self.active_trail = trail;
        defer if (parent_trail == null) {
            self.active_trail = null;
            local_trail.deinit(self.env.allocator);
        };
        errdefer self.rollbackTrail(trail, checkpoint);

        const Pending = struct {
            value_id: Id,
            unique_index: usize,
        };
        const Unique = struct {
            name: []const u8,
            placeholder: Id = expr.NULL,
            previous: ?TypeScheme = null,
        };
        const allocator = self.env.allocator;
        const pending = try allocator.alloc(Pending, binding_ids.len);
        defer allocator.free(pending);
        const unique = try allocator.alloc(Unique, binding_ids.len);
        defer allocator.free(unique);
        var unique_count: usize = 0;
        // Interned names remain stable for the Store lifetime, so the index
        // can borrow them without allocating duplicate key strings.
        var unique_indices = std.StringHashMap(usize).init(allocator);
        defer unique_indices.deinit();

        // Validate every member before changing the HM environment. Repeated
        // names are intentional: they encode separate equations for one fn.
        // Hash indexing avoids the previous quadratic scan over unique names.
        for (binding_ids, 0..) |binding_id, index| {
            if (binding_id == expr.NULL or binding_id >= self.store.len())
                return error.InvalidExprId;
            const node = self.store.get(binding_id);
            if (node.tag != .bind) return error.ExtensionNotLowered;
            const children = node.span_a.slice(self.store.pool.items);
            if (children.len != 2) return error.ExtensionNotLowered;
            if (children[0] == expr.NULL) return error.UninitializedBinding;

            const name = self.store.interner.resolve(node.payload);
            const unique_index = unique_indices.get(name) orelse blk: {
                const new_index = unique_count;
                unique[unique_count] = .{ .name = name };
                unique_count += 1;
                try unique_indices.put(name, new_index);
                break :blk new_index;
            };
            pending[index] = .{
                .value_id = children[0],
                .unique_index = unique_index,
            };
        }

        var installed: usize = 0;
        errdefer {
            while (installed > 0) {
                installed -= 1;
                self.restoreScheme(unique[installed].name, unique[installed].previous);
            }
        }

        // Install one monomorphic placeholder per distinct function name.
        for (unique[0..unique_count]) |*item| {
            item.placeholder = try self.freshTypeVar();
            const quantified = try allocator.alloc([]const u8, 0);
            var mono = TypeScheme{ .ty = item.placeholder, .quantified = quantified };
            const previous = self.replaceScheme(item.name, mono) catch |err| {
                self.deinitScheme(&mono);
                return err;
            };
            item.previous = previous;
            installed += 1;
        }

        // Infer every equation against the same recursive environment and
        // constrain all equations of a name to the same function type.
        for (pending) |item| {
            const value_type = try self.typeOf(item.value_id);
            try self.unify(unique[item.unique_index].placeholder, value_type);
        }

        // Restore the outer environment before generalizing the group.
        while (installed > 0) {
            installed -= 1;
            self.restoreScheme(unique[installed].name, unique[installed].previous);
        }

        const generalized = try allocator.alloc(TypeScheme, unique_count);
        defer allocator.free(generalized);
        var generalized_count: usize = 0;
        errdefer {
            for (generalized[0..generalized_count]) |*scheme|
                self.deinitScheme(scheme);
        }
        for (unique[0..unique_count], 0..) |item, index| {
            generalized[index] = try self.generalize(item.placeholder);
            generalized_count += 1;
        }

        // Prepare every allocation before mutating the final scheme map.
        var new_key_count: usize = 0;
        for (unique[0..unique_count]) |item| {
            if (!self.schemes.contains(item.name)) new_key_count += 1;
        }
        try self.schemes.ensureUnusedCapacity(new_key_count);
        const prepared_keys = try allocator.alloc(?[]u8, unique_count);
        @memset(prepared_keys, null);
        defer {
            for (prepared_keys) |maybe_key| {
                if (maybe_key) |key| allocator.free(key);
            }
            allocator.free(prepared_keys);
        }
        for (unique[0..unique_count], 0..) |item, index| {
            prepared_keys[index] = if (self.schemes.contains(item.name))
                null
            else
                try allocator.dupe(u8, item.name);
        }

        // Allocation-free commit: no partially installed group on OOM.
        for (unique[0..unique_count], 0..) |item, index| {
            if (self.schemes.getPtr(item.name)) |slot| {
                var old_scheme = slot.*;
                slot.* = generalized[index];
                self.deinitScheme(&old_scheme);
            } else {
                self.schemes.putAssumeCapacity(prepared_keys[index].?, generalized[index]);
                prepared_keys[index] = null;
            }
            generalized_count -= 1;
        }
    }

    pub fn typeStr(self: *Infer, subst: *const TypeSubst, t: Id, allocator: std.mem.Allocator) ![]u8 {
        if (t >= self.store.len()) return try allocator.dupe(u8, "?");
        const resolved = try self.resolveType(t);
        if (resolved != t) return try self.typeStr(subst, resolved, allocator);
        const node = self.store.get(t);
        // platform.debug.print("typeStr: t={d}, tag={s}\n", .{ t, @tagName(node.tag) });
        switch (node.tag) {
            .sym => {
                if (node.payload >= self.store.interner.list.items.len) {
                    return try allocator.dupe(u8, "?");
                }
                const name = self.store.interner.resolve(node.payload);
                if (isTypeVariable(name)) {
                    return try allocator.dupe(u8, name);
                }
                return try allocator.dupe(u8, name);
            },
            .apply => {
                const p = self.store.pool.items;
                const children = node.span_a.slice(p);
                if (children.len == 0) return try allocator.dupe(u8, "()");
                const op_node = self.store.get(node.payload);
                if (op_node.tag != .sym) {
                    return try allocator.dupe(u8, "(apply ...)");
                }
                const op_name = self.store.interner.resolve(op_node.payload);
                if (std.mem.eql(u8, op_name, "->")) {
                    if (children.len == 3) {
                        // Cas : [sym("->"), arg, ret]
                        const arg_str = try self.typeStr(subst, children[1], allocator);
                        defer allocator.free(arg_str);
                        const ret_str = try self.typeStr(subst, children[2], allocator);
                        defer allocator.free(ret_str);
                        return try std.fmt.allocPrint(allocator, "{s} -> {s}", .{ arg_str, ret_str });
                    } else if (children.len == 2) {
                        // Cas : [arg, ret] (sans le symbole "->" en tête de children)
                        const arg_str = try self.typeStr(subst, children[0], allocator);
                        defer allocator.free(arg_str);
                        const ret_str = try self.typeStr(subst, children[1], allocator);
                        defer allocator.free(ret_str);
                        return try std.fmt.allocPrint(allocator, "{s} -> {s}", .{ arg_str, ret_str });
                    }
                    return try allocator.dupe(u8, "->"); // Fallback de sécurité
                } else {
                    if (children.len == 1) {
                        const arg_str = try self.typeStr(subst, children[0], allocator);
                        defer allocator.free(arg_str);
                        return try std.fmt.allocPrint(allocator, "{s} {s}", .{ op_name, arg_str });
                    }
                    return try std.fmt.allocPrint(allocator, "{s}(...)", .{op_name});
                }
            },
            .bind => {
                const name = self.store.interner.resolve(node.payload);
                const cod = node.aux;
                const cod_str = try self.typeStr(subst, cod, allocator);
                defer allocator.free(cod_str);
                const p = self.store.pool.items;
                const dom_span = node.span_a.slice(p);
                if (dom_span.len > 0) {
                    const dom_str = try self.typeStr(subst, dom_span[0], allocator);
                    defer allocator.free(dom_str);
                    return try std.fmt.allocPrint(allocator, "Π({s}:{s}).{s}", .{ name, dom_str, cod_str });
                }
                return try std.fmt.allocPrint(allocator, "Π({s}:?).{s}", .{ name, cod_str });
            },
            else => {
                return try allocator.dupe(u8, "?");
            },
        }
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

    fn freshTypeVar(self: *Infer) !Id {
        const name = try std.fmt.allocPrint(self.env.allocator, "_t{d}", .{self.next_var});
        defer self.env.allocator.free(name);
        self.next_var += 1;
        const store_mut = @constCast(self.store);
        return try store_mut.sym(name);
    }
};

// ─── Tests ───

test "HM generalization orders quantified variables deterministically" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const first = try store.sym("generalize_first");
    const body = try store.lambdaNative(&.{"generalize_first"}, try store.lambdaNative(&.{"generalize_second"}, first));
    const inferred = try infer.typeOf(body);
    var scheme = try infer.generalize(inferred);
    defer infer.deinitScheme(&scheme);

    try std.testing.expectEqual(@as(usize, 2), scheme.quantified.len);
    try std.testing.expect(std.mem.lessThan(u8, scheme.quantified[0], scheme.quantified[1]));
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

test "LinearChecker diagnostics are deterministic across insertion order" {
    var first = LinearChecker.init(std.testing.allocator);
    defer first.deinit();
    var second = LinearChecker.init(std.testing.allocator);
    defer second.deinit();

    try first.declare("zeta", .one);
    try first.declare("alpha", .one);
    try first.use("zeta");
    try first.use("orphan_z");

    try second.declare("alpha", .one);
    try second.declare("zeta", .one);
    try second.use("orphan_z");
    try second.use("zeta");

    const first_text = try first.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(first_text);
    const second_text = try second.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(second_text);
    try std.testing.expectEqualStrings(first_text, second_text);
    try std.testing.expect(std.mem.indexOf(u8, first_text, "orphan_z is used but not declared") != null);
}

test "LinearChecker rejects used names without declarations" {
    var checker = LinearChecker.init(std.testing.allocator);
    defer checker.deinit();

    // Usage collection may precede declarations; unresolved names fail at check.
    try checker.use("misspelled");
    try std.testing.expectError(error.LinearViolation, checker.check());
    const diagnostics = try checker.formatErrors(std.testing.allocator);
    defer std.testing.allocator.free(diagnostics);
    try std.testing.expect(std.mem.indexOf(u8, diagnostics, "misspelled is used but not declared") != null);

    try checker.declare("misspelled", .one);
    try checker.check();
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


test "HM isolated root inference rolls back only substitutions created by the failed root" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    // A previous successful root may already have constrained variables.
    // A later failing root must preserve that established typing context.
    const established_var = try infer.freshTypeVar();
    const established_int = try infer.int();
    try infer.unify(established_var, established_int);
    try std.testing.expectEqual(@as(usize, 1), infer.subst.count());

    const variable = try store.sym("a");
    const arrow = try store.sym("->");
    const same_type = try store.apply(
        arrow,
        &.{
            variable,
            try store.apply(arrow, &.{ variable, variable }),
        },
    );
    try infer.env.put("same", same_type);

    const bad_call = try store.lowerRec(
        try store.apply(try store.sym("same"), &.{ try store.int(1), try store.boolean(true) }),
    );
    try std.testing.expectError(error.TypeMismatch, infer.typeOfIsolated(bad_call));

    // The failed root must not erase the pre-existing substitution.
    try std.testing.expectEqual(@as(usize, 1), infer.subst.count());
    try std.testing.expectEqual(established_int, try infer.resolveType(established_var));
}

test "HM nested isolated inference keeps successful bindings in parent trail" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try infer.freshTypeVar();
    const integer = try infer.int();
    const identity_type = try store.apply(
        try store.sym("->"),
        &.{ variable, variable },
    );
    try infer.env.put("nested_identity", identity_type);
    const call = try store.lowerRec(
        try store.apply(try store.sym("nested_identity"), &.{integer}),
    );

    var parent_trail: std.ArrayListUnmanaged([]const u8) = .{};
    defer parent_trail.deinit(allocator);
    infer.active_trail = &parent_trail;
    defer infer.active_trail = null;

    _ = try infer.typeOfIsolated(call);
    try std.testing.expectEqual(@as(usize, 1), parent_trail.items.len);
    try std.testing.expectEqual(@as(usize, 1), infer.subst.count());

    // The parent transaction can still roll back the successful nested call.
    infer.rollbackTrail(&parent_trail, 0);
    try std.testing.expectEqual(@as(usize, 0), infer.subst.count());
    try std.testing.expectEqual(@as(usize, 0), parent_trail.items.len);
}

test "HM nested isolated failure rolls back only its own substitutions" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const parent_var = try infer.freshTypeVar();
    const integer = try infer.int();
    const parent_identity = try infer.func(parent_var, parent_var);
    try infer.env.put("parent_identity", parent_identity);
    const parent_call = try store.lowerRec(
        try store.apply(try store.sym("parent_identity"), &.{integer}),
    );

    const nested_var = try infer.freshTypeVar();
    const boolean = try infer.boolType();
    const unit_ty = try infer.unit();
    const nested_fn = try infer.func(nested_var, try infer.func(boolean, unit_ty));
    try infer.env.put("nested_two_arg", nested_fn);
    // The first argument binds nested_var to Int. The second argument then
    // conflicts with Bool, forcing a rollback after a partial unification.
    const failing_call = try store.lowerRec(
        try store.apply(try store.sym("nested_two_arg"), &.{ integer, integer }),
    );

    var parent_trail: std.ArrayListUnmanaged([]const u8) = .{};
    defer parent_trail.deinit(allocator);
    infer.active_trail = &parent_trail;
    defer infer.active_trail = null;

    _ = try infer.typeOfIsolated(parent_call);
    try std.testing.expectEqual(@as(usize, 1), parent_trail.items.len);
    try std.testing.expectEqual(integer, try infer.resolveType(parent_var));

    try std.testing.expectError(error.TypeMismatch, infer.typeOfIsolated(failing_call));
    // The parent substitution survives, while the nested partial binding is
    // removed. The parent can continue using the same inference engine.
    try std.testing.expectEqual(@as(usize, 1), parent_trail.items.len);
    try std.testing.expectEqual(@as(usize, 1), infer.subst.count());
    try std.testing.expectEqual(integer, try infer.resolveType(parent_var));
    try std.testing.expectEqual(nested_var, try infer.resolveType(nested_var));

    const after_var = try infer.freshTypeVar();
    const after_identity = try infer.func(after_var, after_var);
    try infer.env.put("after_nested_failure", after_identity);
    const after_call = try store.lowerRec(
        try store.apply(try store.sym("after_nested_failure"), &.{integer}),
    );
    _ = try infer.typeOfIsolated(after_call);
    try std.testing.expectEqual(@as(usize, 2), parent_trail.items.len);
    try std.testing.expectEqual(integer, try infer.resolveType(after_var));
}

test "HM isolated root inference commits substitutions on success" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const variable = try infer.freshTypeVar();
    const integer = try infer.int();
    const identity_type = try store.apply(
        try store.sym("->"),
        &.{ variable, variable },
    );
    try infer.env.put("identity_for_commit", identity_type);

    const call = try store.lowerRec(
        try store.apply(try store.sym("identity_for_commit"), &.{integer}),
    );
    const inferred = try infer.typeOfIsolated(call);
    try std.testing.expectEqual(integer, try infer.resolveType(inferred));

    // Success commits the new substitution, so a later root observes Int.
    try std.testing.expectEqual(integer, try infer.resolveType(variable));
    try std.testing.expectEqual(@as(usize, 1), infer.subst.count());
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



test "HM registers a top-level polymorphic binding for later declarations" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("x");
    const identity = try store.lambdaNative(&.{"x"}, x);
    const declaration = try store.bind("identity", identity);
    _ = try infer.registerTopLevelBinding(declaration);

    const identity_sym = try store.sym("identity");
    const integer_call = try store.lowerRec(try store.apply(identity_sym, &.{try store.int(7)}));
    const integer_type = try infer.typeOf(integer_call);
    const integer_text = try infer.typeStr(&infer.subst, integer_type, allocator);
    defer allocator.free(integer_text);
    try std.testing.expectEqualStrings("Int", integer_text);

    const boolean_call = try store.lowerRec(try store.apply(identity_sym, &.{try store.boolean(true)}));
    const boolean_type = try infer.typeOf(boolean_call);
    const boolean_text = try infer.typeStr(&infer.subst, boolean_type, allocator);
    defer allocator.free(boolean_text);
    try std.testing.expectEqualStrings("Bool", boolean_text);
}

test "HM top-level binding rejects a later application with the wrong type" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("x");
    const one = try store.int(1);
    const body = try store.binop("+", x, one);
    const increment = try store.lambdaNative(&.{"x"}, body);
    const declaration = try store.bind("increment", increment);
    _ = try infer.registerTopLevelBinding(declaration);

    const increment_sym = try store.sym("increment");
    const invalid_call = try store.lowerRec(try store.apply(increment_sym, &.{try store.boolean(true)}));
    try std.testing.expectError(error.TypeMismatch, infer.typeOf(invalid_call));
}

test "HM top-level registration distinguishes uninitialized bindings from invalid IDs" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();
    const declaration = try store.bind("uninitialized", expr.NULL);
    try std.testing.expectError(error.UninitializedBinding, infer.registerTopLevelBinding(declaration));
}

test "HM top-level registration rejects invalid and non-binding Core IDs" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    try std.testing.expectError(error.InvalidExprId, infer.registerTopLevelBinding(expr.NULL));
    const value = try store.int(1);
    try std.testing.expectError(error.ExtensionNotLowered, infer.registerTopLevelBinding(value));
}



test "HM top-level binding groups support mutual recursion" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x_even = try store.sym("x");
    const odd_ref = try store.sym("odd");
    const even_body = try store.apply(odd_ref, &.{x_even});
    const even_fn = try store.lambdaNative(&.{"x"}, even_body);
    const even_decl = try store.bind("even", even_fn);

    const x_odd = try store.sym("x");
    const even_ref = try store.sym("even");
    const odd_body = try store.apply(even_ref, &.{x_odd});
    const odd_fn = try store.lambdaNative(&.{"x"}, odd_body);
    const odd_decl = try store.bind("odd", odd_fn);

    try infer.registerTopLevelBindingGroup(&.{ even_decl, odd_decl });

    const even_call = try store.lowerRec(try store.apply(try store.sym("even"), &.{try store.int(2)}));
    const even_type = try infer.typeOf(even_call);
    const even_text = try infer.typeStr(&infer.subst, even_type, allocator);
    defer allocator.free(even_text);
    try std.testing.expectEqualStrings("Int", even_text);

    const odd_call = try store.lowerRec(try store.apply(try store.sym("odd"), &.{try store.boolean(false)}));
    const odd_type = try infer.typeOf(odd_call);
    const odd_text = try infer.typeStr(&infer.subst, odd_type, allocator);
    defer allocator.free(odd_text);
    try std.testing.expectEqualStrings("Bool", odd_text);
}

test "HM top-level binding groups restore schemes after inference failure" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const g_ref = try store.sym("group_g");
    const f_decl = try store.bind("group_f", g_ref);

    const one = try store.int(1);
    const truth = try store.boolean(true);
    const bad_body = try store.binop("+", one, truth);
    const g_decl = try store.bind("group_g", bad_body);

    try std.testing.expectError(
        error.TypeMismatch,
        infer.registerTopLevelBindingGroup(&.{ f_decl, g_decl }),
    );
    try std.testing.expect(!infer.schemes.contains("group_f"));
    try std.testing.expect(!infer.schemes.contains("group_g"));
}

test "HM top-level binding groups restore replaced outer schemes on failure" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const x = try store.sym("saved_x");
    const identity = try store.lambdaNative(&.{"saved_x"}, x);
    const original = try store.bind("preserved_name", identity);
    _ = try infer.registerTopLevelBinding(original);

    const g_ref = try store.sym("group_g_restore");
    const replacement = try store.bind("preserved_name", g_ref);
    const one = try store.int(1);
    const truth = try store.boolean(true);
    const invalid = try store.bind("group_g_restore", try store.binop("+", one, truth));

    try std.testing.expectError(
        error.TypeMismatch,
        infer.registerTopLevelBindingGroup(&.{ replacement, invalid }),
    );

    const preserved_call = try store.lowerRec(
        try store.apply(try store.sym("preserved_name"), &.{try store.boolean(false)}),
    );
    const preserved_type = try infer.typeOf(preserved_call);
    const preserved_text = try infer.typeStr(&infer.subst, preserved_type, allocator);
    defer allocator.free(preserved_text);
    try std.testing.expectEqualStrings("Bool", preserved_text);
}

test "HM top-level binding group restores replaced schemes after OOM" {
    const allocator = std.testing.allocator;
    for (0..96) |fail_after| {
        var store = Store.init(allocator);
        defer store.deinit();

        const old_arg = try store.sym("group_old_arg");
        const old_fn = try store.lambdaNative(&.{"group_old_arg"}, old_arg);
        const old_decl = try store.bind("group_replaced_target", old_fn);
        const new_arg = try store.sym("group_new_arg");
        const truth = try store.boolean(true);
        const new_fn = try store.lambdaNative(&.{"group_new_arg"}, truth);
        const new_decl = try store.bind("group_replaced_target", new_fn);
        const one = try store.int(1);
        const other_decl = try store.bind("group_second_target", one);

        var failing = std.testing.FailingAllocator.init(allocator, .{});
        failing.fail_index = std.math.maxInt(usize);
        var infer = Infer.init(&store, failing.allocator());
        defer infer.deinit();
        _ = try infer.registerTopLevelBinding(old_decl);

        failing.fail_index = failing.alloc_index + fail_after;
        const result = infer.registerTopLevelBindingGroup(&.{ new_decl, other_decl });
        const failed = failing.has_induced_failure;
        if (failed) {
            try std.testing.expectError(error.OutOfMemory, result);
        } else {
            try result;
        }

        // Verify the externally visible scheme, not merely map cardinality.
        failing.fail_index = std.math.maxInt(usize);
        const call = try store.lowerRec(
            try store.apply(
                try store.sym("group_replaced_target"),
                &.{try store.int(7)},
            ),
        );
        const inferred = try infer.typeOf(call);
        const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
        defer allocator.free(rendered);
        try std.testing.expectEqualStrings(if (failed) "Int" else "Bool", rendered);
        try std.testing.expectEqual(infer.active_trail, null);
    }
}

test "HM top-level binding group commit remains atomic under allocation failure" {
    for (0..64) |fail_after| {
        const allocator = std.testing.allocator;
        var store = Store.init(allocator);
        defer store.deinit();

        const one = try store.int(1);
        const two = try store.int(2);
        const first = try store.bind("oom_group_first", one);
        const second = try store.bind("oom_group_second", two);

        var failing = std.testing.FailingAllocator.init(allocator, .{});
        failing.fail_index = failing.alloc_index + fail_after;
        var infer = Infer.init(&store, failing.allocator());
        const result = infer.registerTopLevelBindingGroup(&.{ first, second });

        if (failing.has_induced_failure) {
            try std.testing.expectError(error.OutOfMemory, result);
            try std.testing.expectEqual(@as(usize, 0), infer.schemes.count());
            try std.testing.expectEqual(@as(usize, 0), infer.subst.count());
        } else {
            try result;
            try std.testing.expectEqual(@as(usize, 2), infer.schemes.count());
        }
        try std.testing.expect(infer.active_trail == null);
        infer.deinit();
    }
}

test "HM top-level binding groups unify repeated function equations" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const first_arg = try store.sym("equation_first_arg");
    const first = try store.bind(
        "equation_identity",
        try store.lambdaNative(&.{"equation_first_arg"}, first_arg),
    );
    const second_arg = try store.sym("equation_second_arg");
    const second = try store.bind(
        "equation_identity",
        try store.lambdaNative(&.{"equation_second_arg"}, second_arg),
    );

    try infer.registerTopLevelBindingGroup(&.{ first, second });

    const int_call = try store.lowerRec(
        try store.apply(try store.sym("equation_identity"), &.{try store.int(3)}),
    );
    const bool_call = try store.lowerRec(
        try store.apply(try store.sym("equation_identity"), &.{try store.boolean(false)}),
    );
    const int_type = try infer.typeOf(int_call);
    const bool_type = try infer.typeOf(bool_call);
    const int_text = try infer.typeStr(&infer.subst, int_type, allocator);
    defer allocator.free(int_text);
    const bool_text = try infer.typeStr(&infer.subst, bool_type, allocator);
    defer allocator.free(bool_text);
    try std.testing.expectEqualStrings("Int", int_text);
    try std.testing.expectEqualStrings("Bool", bool_text);
}

test "HM top-level binding groups reject incompatible equations" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const first_arg = try store.sym("equation_int_arg");
    const first_body = try store.binop("+", first_arg, try store.int(1));
    const first = try store.bind(
        "equation_conflict",
        try store.lambdaNative(&.{"equation_int_arg"}, first_body),
    );
    const second = try store.bind(
        "equation_conflict",
        try store.lambdaNative(&.{"equation_bool_arg"}, try store.boolean(true)),
    );

    try std.testing.expectError(
        error.TypeMismatch,
        infer.registerTopLevelBindingGroup(&.{ first, second }),
    );
    try std.testing.expect(!infer.schemes.contains("equation_conflict"));
}

test "HM top-level binding groups validate all members before mutation" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);

    const one = try store.int(1);
    const valid = try store.bind("valid_group_member", one);
    try std.testing.expectError(
        error.InvalidExprId,
        infer.registerTopLevelBindingGroup(&.{ valid, expr.NULL }),
    );
    try std.testing.expect(!infer.schemes.contains("valid_group_member"));
    infer.deinit();
}

test "HM top-level registration supports direct self recursion" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var infer = Infer.init(&store, allocator);
    defer infer.deinit();

    const n = try store.sym("n");
    const self_ref = try store.sym("repeat");
    const recursive_body = try store.apply(self_ref, &.{n});
    const recursive_fn = try store.lambdaNative(&.{"n"}, recursive_body);
    const declaration = try store.bind("repeat", recursive_fn);

    _ = try infer.registerTopLevelBinding(declaration);
    const call = try store.lowerRec(try store.apply(self_ref, &.{try store.int(3)}));
    _ = try infer.typeOf(call);
}


test "HM top-level binding registration is atomic under allocation failure" {
    const allocator = std.testing.allocator;
    for (0..64) |fail_after| {
        var store = Store.init(allocator);
        defer store.deinit();

        const argument = try store.sym("singleton_oom_arg");
        const identity = try store.lambdaNative(&.{"singleton_oom_arg"}, argument);
        const declaration = try store.bind("singleton_oom_identity", identity);

        var failing = std.testing.FailingAllocator.init(allocator, .{});
        failing.fail_index = failing.alloc_index + fail_after;
        var infer = Infer.init(&store, failing.allocator());
        const result = infer.registerTopLevelBinding(declaration);

        if (failing.has_induced_failure) {
            try std.testing.expectError(error.OutOfMemory, result);
            try std.testing.expectEqual(@as(usize, 0), infer.schemes.count());
            try std.testing.expectEqual(@as(usize, 0), infer.subst.count());
        } else {
            _ = try result;
            try std.testing.expectEqual(@as(usize, 1), infer.schemes.count());
        }
        try std.testing.expect(infer.active_trail == null);
        infer.deinit();
    }
}


test "HM top-level binding replacement restores previous scheme after OOM" {
    const allocator = std.testing.allocator;
    for (0..64) |fail_after| {
        var store = Store.init(allocator);
        defer store.deinit();

        const old_arg = try store.sym("replacement_old_arg");
        const old_fn = try store.lambdaNative(&.{"replacement_old_arg"}, old_arg);
        const old_decl = try store.bind("replacement_target", old_fn);
        const new_arg = try store.sym("replacement_new_arg");
        const one = try store.int(1);
        const new_fn = try store.lambdaNative(&.{"replacement_new_arg"}, one);
        const new_decl = try store.bind("replacement_target", new_fn);

        var failing = std.testing.FailingAllocator.init(allocator, .{});
        failing.fail_index = std.math.maxInt(usize);
        var infer = Infer.init(&store, failing.allocator());
        _ = try infer.registerTopLevelBinding(old_decl);

        failing.fail_index = failing.alloc_index + fail_after;
        const replacement = infer.registerTopLevelBinding(new_decl);
        const failed = failing.has_induced_failure;
        if (failed) {
            try std.testing.expectError(error.OutOfMemory, replacement);
        } else {
            _ = try replacement;
        }

        // Disable injection while checking the observable scheme.
        failing.fail_index = std.math.maxInt(usize);
        const argument = try store.boolean(true);
        const call = try store.lowerRec(
            try store.apply(try store.sym("replacement_target"), &.{argument}),
        );
        const inferred = try infer.typeOf(call);
        const rendered = try infer.typeStr(&infer.subst, inferred, allocator);
        defer allocator.free(rendered);
        try std.testing.expectEqualStrings(if (failed) "Bool" else "Int", rendered);
        try std.testing.expectEqual(@as(usize, 1), infer.schemes.count());
        try std.testing.expect(infer.active_trail == null);
        infer.deinit();
    }
}
