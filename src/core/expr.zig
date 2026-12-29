const std = @import("std");
const platform = @import("platform");
const Allocator = std.mem.Allocator;

pub const Id = u32;
pub const NULL: Id = std.math.maxInt(Id);
pub const Sym = u32;

// HEAVEN:env (A-3b-2e, B2b) — Env ref-compte, heberge dans expr.zig
// pour eviter le cycle de modules. Voir _a3b_resume_strategy.md DESIGN B2.
pub const Env = struct {
    bindings: std.AutoHashMapUnmanaged(Sym, Id) = .{},
    allocator: Allocator,
    refs: u32 = 1,

    /// Alloue un nouvel Env. L'appelant possede 1 ref.
    pub fn create(allocator: Allocator) !*Env {
        const self = try allocator.create(Env);
        self.* = .{ .allocator = allocator };
        return self;
    }

    pub fn ref(self: *Env) void {
        self.refs += 1;
    }

    pub fn unref(self: *Env) void {
        std.debug.assert(self.refs > 0);
        self.refs -= 1;
        if (self.refs == 0) {
            const alloc = self.allocator;
            self.bindings.deinit(alloc);
            alloc.destroy(self);
        }
    }

    pub fn put(self: *Env, s: Sym, val: Id) !void {
        try self.bindings.put(self.allocator, s, val);
    }
    pub fn get(self: *const Env, s: Sym) ?Id {
        return self.bindings.get(s);
    }
    pub fn delete(self: *Env, s: Sym) void {
        _ = self.bindings.remove(s);
    }

    /// Clone profond (D12 laziness v0). Retourne *Env (1 ref).
    pub fn clone(self: *const Env, allocator: Allocator) !*Env {
        const new_env = try Env.create(allocator);
        errdefer new_env.unref();
        const binding_count = self.bindings.count();
        if (binding_count != 0) {
            // Reserve once: cloning must not repeatedly grow/rehash the map
            // as each inherited binding is copied.
            try new_env.bindings.ensureTotalCapacity(allocator, binding_count);
        }
        var it = self.bindings.iterator();
        while (it.next()) |entry| {
            try new_env.bindings.put(allocator, entry.key_ptr.*, entry.value_ptr.*);
        }
        return new_env;
    }
};

pub const Span = struct {
    start: u32,
    len: u16,
    pub const EMPTY: Span = .{ .start = 0, .len = 0 };
    pub fn slice(self: Span, pool: []const Id) []const Id {
        return pool[self.start..][0..self.len];
    }
};

pub const RuntimeRef = union(enum) {
    theorem: u32,
    proof: u32,
    skill: u32,
    agent: u32,
};

pub const Lit = union(enum) {
    int: i64,
    float: f64,
    str: Sym,
    boolean: bool,
    unit,
    runtime: RuntimeRef,

    pub fn eql(a: Lit, b: Lit) bool {
        switch (a) {
            .int => |va| switch (b) {
                .int => |vb| return va == vb,
                else => return false,
            },
            .float => |va| switch (b) {
                .float => |vb| return va == vb,
                else => return false,
            },
            .str => |va| switch (b) {
                .str => |vb| return va == vb,
                else => return false,
            },
            .boolean => |va| switch (b) {
                .boolean => |vb| return va == vb,
                else => return false,
            },
            .unit => switch (b) {
                .unit => return true,
                else => return false,
            },
            .runtime => |va| switch (b) {
                .runtime => |vb| return std.meta.eql(va, vb),
                else => return false,
            },
        }
    }

    pub fn hash(self: Lit) u64 {
        var h: u64 = 0xcbf29ce484222325;
        const prime: u64 = 0x100000001b3;
        switch (self) {
            .int => |v| {
                h ^= 0;
                h *%= prime;
                h ^= @bitCast(v);
            },
            .float => |v| {
                h ^= 1;
                h *%= prime;
                h ^= @bitCast(v);
            },
            .str => |v| {
                h ^= 2;
                h *%= prime;
                h ^= @as(u64, v);
            },
            .boolean => |v| {
                h ^= 3;
                h *%= prime;
                h ^= @intFromBool(v);
            },
            .unit => {
                h ^= 4;
                h *%= prime;
            },
            .runtime => |v| {
                h ^= 5;
                h *%= prime;
                h ^= @intFromEnum(v);
                switch (v) {
                    .theorem => |x| {
                        h ^= @as(u64, x);
                        h *%= prime;
                    },
                    .proof => |x| {
                        h ^= @as(u64, x);
                        h *%= prime;
                    },
                    .skill => |x| {
                        h ^= @as(u64, x);
                        h *%= prime;
                    },
                    .agent => |x| {
                        h ^= @as(u64, x);
                        h *%= prime;
                    },
                }
            },
        }
        return h;
    }
};

/// Les 6 primitives fondamentales du noyau Heaven.
pub const Primitive = enum(u8) {
    lit,
    sym,
    apply,
    bind,
    lambda,
    relation,
};

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    lt,
    eq,
    // ... autres opérateurs binaires
};

pub const Tag = enum(u8) {
    // === 6 primitives fondamentales (noyau) ===
    lit,
    sym,
    apply,
    bind,
    lambda,
    relation,

    // === Frontend / extensions (doivent être lowered) ===
    hole,
    evar, // Métavariable interne (unification, tactics v3.5)
    true,
    false,
    int,
    float,
    string,
    var_tag,
    let,
    letrec,
    fun,
    eq,
    add,
    sub,
    mul,
    div,
    mod,
    and_tag,
    or_tag,
    not,
    cons,
    head,
    tail,
    tuple,
    block,
    seq,
    unit_lit,
    vector,
    vector_lit,
    sum,
    aggregate,

    // === Legacy tags (compatibilité descendante) ===
    source_file,
    block_legacy,
    call,
    binary,
    unary,
    identifier,
    str_legacy,
    bool_lit,
    pi_tag,
    universe_tag,
    ctor,
    data,
    forall,
    exists,
    arrow,
    sigma,
    pair,

    // === Extension: thunk (laziness, D12) ===
    thunk,

    pub fn isPrimitive(self: Tag) bool {
        return switch (self) {
            .lit, .sym, .apply, .bind, .lambda, .relation => true,
            else => false,
        };
    }

    pub fn assertPrimitive(self: Tag) !void {
        if (!self.isPrimitive()) {
            return error.ExtensionNotLowered;
        }
    }

    pub fn asPrimitive(self: Tag) ?Primitive {
        return switch (self) {
            .lit => .lit,
            .sym => .sym,
            .apply => .apply,
            .bind => .bind,
            .lambda => .lambda,
            .relation => .relation,
            else => null,
        };
    }
};

pub const Node = struct {
    tag: Tag,
    payload: u32,
    aux: u32,
    span_a: Span,
    span_b: Span,
};

pub const Quantity = enum(u8) {
    zero,
    one,
    omega,
    linear,
    erased,
};

pub const FunctionParamSignature = struct {
    name: Sym,
    quantity: ?Quantity = null,
    ty: ?Id = null,
};

pub const FunctionSignature = struct {
    name: Sym,
    params: []FunctionParamSignature,
    return_type: ?Id = null,
    /// Quantity contract for the produced result. Null means unspecified;
    /// it is never silently interpreted as unrestricted.
    return_quantity: ?Quantity = null,
};

pub const StringInterner = struct {
    map: std.StringHashMapUnmanaged(Sym),
    list: std.ArrayListUnmanaged([]const u8),
    allocator: Allocator,

    pub fn init(allocator: Allocator) StringInterner {
        return .{ .map = .{}, .list = .{}, .allocator = allocator };
    }

    pub fn deinit(self: *StringInterner) void {
        for (self.list.items) |s| self.allocator.free(s);
        self.list.deinit(self.allocator);
        self.map.deinit(self.allocator);
    }

    pub fn intern(self: *StringInterner, s: []const u8) !Sym {
        if (self.map.get(s)) |id| return id;
        if (self.list.items.len > @as(usize, std.math.maxInt(Sym)))
            return error.StoreCapacityExceeded;

        const owned = try self.allocator.dupe(u8, s);
        errdefer self.allocator.free(owned);

        const id: Sym = @intCast(self.list.items.len);
        try self.map.put(self.allocator, owned, id);
        errdefer _ = self.map.remove(owned);

        try self.list.append(self.allocator, owned);
        return id;
    }

    /// Returns bytes owned by a per-string allocation, not by the resizable
    /// pointer table. The returned slice remains valid across later intern()
    /// calls and map/list capacity growth, until this interner is deinitialized.
    /// Callers must still not retain it beyond Store/StringInterner lifetime.
    pub fn resolve(self: *const StringInterner, id: Sym) []const u8 {
        return self.list.items[id];
    }

    pub fn lookup(self: *const StringInterner, s: []const u8) ?Sym {
        return self.map.get(s);
    }
};

pub const UnloweredKind = union(enum) {
    literal: i64,
    variable: Sym,
    binary_op: struct { op: Sym, lhs: Id, rhs: Id },
    binding: struct { name: Sym, val: Id, body: Id },
    function: struct { param: Sym, body: Id },
    call: struct { func: Id, args: []const Id },
    raw_primitive: Tag,

    // ─── Reconnaissances ajoutees (Option 2, 2026-09-25) ───
    /// apply(sym("if"), [cond, then_, else_]) - arite 3.
    conditional: struct { cond: Id, then_branch: Id, else_branch: Id },
    /// Noeud .letrec conserve tel quel (pas lowered, cf. ligne ~984).
    letrec: struct { name: Sym, val: Id, body: Id },
    /// apply(sym("tuple"), args) - n-aire.
    tuple_lit: []const Id,
    /// apply(sym("block"), args) - n-aire (evaluation sequentielle).
    block_expr: []const Id,
    /// apply(sym("seq"), args) - n-aire (sequence pure).
    seq_expr: []const Id,
};

pub const LowerError = error{
    ExtensionNotLowered,
    OutOfMemory,
    StoreCapacityExceeded,
};

/// Structural hash of a Core expression.
///
/// IMPORTANT:
/// - source spans are deliberately ignored;
/// - node IDs are deliberately ignored;
/// - hashes accelerate structural lookup but never establish equality;
/// - every semantic field of the six Core primitives participates.
///
/// The layout mirrors the Core encoding:
///
///   lit:      aux      -> literal
///   sym:      payload  -> symbol
///   apply:    payload  -> function, span_a -> arguments
///   bind:     payload  -> name,     aux    -> value
///   lambda:   payload  -> parameter, span_a -> body
///   relation: payload  -> head,     span_a -> lhs, span_b -> rhs
pub fn nodeHash(store: *const Store, id: Id) u64 {
    var hasher = std.hash.Wyhash.init(0);
    const node = store.get(id);

    hashTag(&hasher, node.tag);

    switch (node.tag) {
        .lit => {
            const lit = store.lits.items[node.aux];
            hashU64(&hasher, lit.hash());
        },

        .sym => {
            // Hash the interned symbol identity, not its source span.
            hashU32(&hasher, node.payload);
        },

        .apply => {
            hashU64(&hasher, nodeHash(store, node.payload));
            hashSpan(&hasher, store, node.span_a);
        },

        .bind => {
            hashU32(&hasher, node.payload);
            hashU32(&hasher, node.aux);
            hashSpan(&hasher, store, node.span_a);
            hashSpan(&hasher, store, node.span_b);
        },

        .lambda => {
            hashU32(&hasher, node.payload);
            hashSpan(&hasher, store, node.span_a);
            hashSpan(&hasher, store, node.span_b);
        },

        .relation => {
            hashU32(&hasher, node.payload);
            hashSpan(&hasher, store, node.span_a);
            hashSpan(&hasher, store, node.span_b);
        },

        else => {
            // nodeHash is primarily a Core operation. Keeping this
            // deterministic for frontend nodes is useful for diagnostics,
            // but such nodes must not enter the EGraph.
            hashU32(&hasher, node.payload);
            hashU32(&hasher, node.aux);
            hashSpan(&hasher, store, node.span_a);
            hashSpan(&hasher, store, node.span_b);
        },
    }

    return hasher.final();
}

/// Structural equality for Core expressions.
///
/// This is the semantic equality used to disambiguate hash-consing
/// candidates. A hash collision must never imply equality.
///
/// Source spans, node IDs and allocation locations are ignored.
pub fn structuralEql(store: *const Store, a: Id, b: Id) bool {
    if (a >= store.nodes.items.len or b >= store.nodes.items.len) {
        return false;
    }

    const na = store.get(a);
    const nb = store.get(b);

    if (na.tag != nb.tag) return false;

    switch (na.tag) {
        .lit => {
            if (na.aux >= store.lits.items.len or
                nb.aux >= store.lits.items.len)
            {
                return false;
            }

            return store.lits.items[na.aux].eql(store.lits.items[nb.aux]);
        },

        .sym => {
            return na.payload == nb.payload;
        },

        .apply => {
            if (na.payload >= store.nodes.items.len or
                nb.payload >= store.nodes.items.len)
            {
                return false;
            }

            if (!structuralEql(store, na.payload, nb.payload)) {
                return false;
            }

            return structuralSpanEql(store, na.span_a, nb.span_a);
        },

        .bind => {
            if (na.payload != nb.payload) return false;
            if (na.aux != nb.aux) return false;

            return structuralSpanEql(store, na.span_a, nb.span_a) and
                structuralSpanEql(store, na.span_b, nb.span_b);
        },

        .evar => {
            // Les evars sont comparés par identité : deux evars de payload
            // différent ne sont JAMAIS structurellement égaux, même si
            // leurs contextes de création se ressemblent.
            return na.payload == nb.payload;
        },

        .lambda => {
            if (na.payload != nb.payload) return false;

            return structuralSpanEql(store, na.span_a, nb.span_a) and
                structuralSpanEql(store, na.span_b, nb.span_b);
        },

        .relation => {
            if (na.payload != nb.payload) return false;

            return structuralSpanEql(store, na.span_a, nb.span_a) and
                structuralSpanEql(store, na.span_b, nb.span_b);
        },

        else => {
            // Frontend/legacy expressions are not Core identity objects.
            // Still provide deterministic structural equality for callers
            // outside the EGraph.
            if (na.payload != nb.payload or na.aux != nb.aux) {
                return false;
            }

            return structuralSpanEql(store, na.span_a, nb.span_a) and
                structuralSpanEql(store, na.span_b, nb.span_b);
        },
    }
}

fn structuralSpanEql(
    store: *const Store,
    a: Span,
    b: Span,
) bool {
    if (a.len != b.len) return false;

    const aa = a.slice(store.pool.items);
    const bb = b.slice(store.pool.items);

    for (aa, bb) |x, y| {
        if (!structuralEql(store, x, y)) {
            return false;
        }
    }

    return true;
}

fn hashTag(hasher: *std.hash.Wyhash, tag: Tag) void {
    const value: u8 = @intFromEnum(tag);
    hasher.update(std.mem.asBytes(&value));
}

fn hashU32(hasher: *std.hash.Wyhash, value: u32) void {
    hasher.update(std.mem.asBytes(&value));
}

fn hashU64(hasher: *std.hash.Wyhash, value: u64) void {
    hasher.update(std.mem.asBytes(&value));
}

fn hashSpan(
    hasher: *std.hash.Wyhash,
    store: *const Store,
    span: Span,
) void {
    hashU32(hasher, span.len);

    for (span.slice(store.pool.items)) |child| {
        hashU64(hasher, nodeHash(store, child));
    }
}

pub fn toString(store: *const Store, id: Id, allocator: std.mem.Allocator) ![]u8 {
    return store.toString(id, allocator);
}

// WARNING: toStringInfix is an alias of toString, which uses serialize()
// (prefix-only output). Name is misleading. For real infix, use formatInfix
// (commit 81e2bd9). Kept for backward compatibility with 48 call sites.
pub fn toStringInfix(store: *const Store, id: Id, allocator: std.mem.Allocator) ![]u8 {
    return store.toString(id, allocator);
}

pub fn formatInfix(store: *const Store, id: Id, allocator: std.mem.Allocator) ![]u8 {
    return store.formatInfix(id, allocator);
}

/// Decode les sequences d'echappement dans une string litterale :
/// \n -> LF, \r -> CR, \t -> TAB, \\ -> backslash, \" -> quote, \0 -> NUL.
/// Toute autre sequence \x reste inchangee (x litteral).
pub fn decodeEscapes(allocator: std.mem.Allocator, src: []const u8) ![]u8 {
    var out: std.ArrayListUnmanaged(u8) = .{};
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < src.len) {
        if (src[i] == '\\' and i + 1 < src.len) {
            const c = src[i + 1];
            const decoded: u8 = switch (c) {
                'n' => '\n',
                'r' => '\r',
                't' => '\t',
                '\\' => '\\',
                '"' => '"',
                '0' => 0,
                else => c,
            };
            try out.append(allocator, decoded);
            i += 2;
        } else {
            try out.append(allocator, src[i]);
            i += 1;
        }
    }
    return out.toOwnedSlice(allocator);
}

pub const StoreStats = struct {
    nodes_len: usize,
    nodes_capacity: usize,
    pool_len: usize,
    pool_capacity: usize,
    lits_len: usize,
    lits_capacity: usize,
    symbols_len: usize,
    symbols_capacity: usize,
    interner_map_len: usize,
    interner_map_capacity: usize,
    interned_string_bytes: usize,
    function_signatures_len: usize,
    function_signatures_capacity: usize,
    function_params_len: usize,
    used_buffer_bytes: usize,
    reserved_buffer_bytes: usize,
};

fn optionalTypeEql(store: *const Store, a: ?Id, b: ?Id) bool {
    if (a) |left| {
        if (b) |right| return structuralEql(store, left, right);
        return false;
    }
    return b == null;
}

pub const Store = struct {
    allocator: Allocator,
    nodes: std.ArrayListUnmanaged(Node),
    pool: std.ArrayListUnmanaged(Id),
    lits: std.ArrayListUnmanaged(Lit),
    interner: StringInterner,
    function_signatures: std.ArrayListUnmanaged(FunctionSignature) = .{},

    /// Construct a Store without hidden best-effort reservations.
    /// All later growth happens through fallible append/reserve operations.
    pub fn init(allocator: Allocator) Store {
        return .{
            .allocator = allocator,
            .nodes = .{},
            .pool = .{},
            .lits = .{},
            .interner = StringInterner.init(allocator),
            .function_signatures = .{},
        };
    }

    /// Fallible capacity reservation for long-lived/high-throughput Stores.
    /// Unlike the old init-time catch {}, allocation failure is returned to
    /// the caller and no partially initialized Store escapes.
    pub fn initWithCapacity(
        allocator: Allocator,
        node_capacity: usize,
        pool_capacity: usize,
        lit_capacity: usize,
    ) !Store {
        var store = Store.init(allocator);
        errdefer store.deinit();
        try store.nodes.ensureTotalCapacity(allocator, node_capacity);
        try store.pool.ensureTotalCapacity(allocator, pool_capacity);
        try store.lits.ensureTotalCapacity(allocator, lit_capacity);
        return store;
    }

    pub fn deinit(self: *Store) void {
        self.nodes.deinit(self.allocator);
        self.pool.deinit(self.allocator);
        self.lits.deinit(self.allocator);
        for (self.function_signatures.items) |signature| self.allocator.free(signature.params);
        self.function_signatures.deinit(self.allocator);
        self.interner.deinit();
    }

    /// Snapshot d'une slice d'Ids issue de pool.items.
    /// À utiliser AVANT tout appel qui peut réallouer le pool
    /// (apply, pushSpan, reserveSpan, lowerRec, evaluate, etc.).
    ///
    /// Libération : `self.allocator.free(snapshot)`, ou via `defer`.
    pub fn snapshotArgs(self: *const Store, allocator: Allocator, args: []const Id) ![]Id {
        _ = self;
        assertNoDangling(args);
        const copy = try allocator.alloc(Id, args.len);
        @memcpy(copy, args);
        return copy;
    }

    pub fn assertNoDangling(slice: []const Id) void {
        if (!platform.target.is_debug) return;
        for (slice) |id| {
            if (id == 0xAAAAAAAA) {
                @panic("dangling Id in slice — snapshot manquant");
            }
        }
    }

    pub fn addNode(self: *Store, node: Node) !Id {
        // NULL est réservé : il ne peut jamais devenir un Id valide.
        if (self.nodes.items.len >= @as(usize, NULL))
            return error.StoreCapacityExceeded;

        const id: Id = @intCast(self.nodes.items.len);
        try self.nodes.append(self.allocator, node);
        return id;
    }

    pub fn addLit(self: *Store, l: Lit) !u32 {
        if (self.lits.items.len > @as(usize, std.math.maxInt(u32)))
            return error.StoreCapacityExceeded;

        const idx: u32 = @intCast(self.lits.items.len);
        try self.lits.append(self.allocator, l);
        return idx;
    }

    pub fn get(self: *const Store, id: Id) Node {
        // GARDE : attraper TOUT accès à un Id invalide AVEC sa stack !
        if (id >= self.nodes.items.len) {
            platform.debug.print("[GET BUG] id={d} >= len={d} — STACK TRACE MANQUANT\n", .{ id, self.nodes.items.len });
            @panic("invalid Id access"); // crash MAIS avec le message
        }
        return self.nodes.items[id];
    }

    pub fn set(self: *Store, id: Id, node: Node) void {
        self.nodes.items[id] = node;
    }

    /// Duplique le contenu d'un Span dans un ArrayListUnmanaged.
    /// Utiliser AVANT tout appel qui peut réallouer `pool` :
    /// reserveSpan, pushSpan, apply, relation.
    pub fn dupSpan(self: *Store, span: Span) !std.ArrayListUnmanaged(Id) {
        var copy = std.ArrayListUnmanaged(Id){};
        try copy.appendSlice(self.allocator, self.spanSliceConst(span));
        return copy;
    }

    pub fn copyPoolSlice(self: *Store, s: []const Id) ![]Id {
        const copy = try self.allocator.alloc(Id, s.len);
        @memcpy(copy, s);
        return copy;
    }

    pub fn reserveSpan(self: *Store, length: usize) !Span {
        if (length > @as(usize, std.math.maxInt(u16)))
            return error.StoreCapacityExceeded;

        const start_index = self.pool.items.len;
        if (start_index > @as(usize, std.math.maxInt(u32)))
            return error.StoreCapacityExceeded;

        const sum = @addWithOverflow(start_index, length);
        if (sum[1] != 0)
            return error.StoreCapacityExceeded;

        const end_index = sum[0];
        try self.pool.resize(self.allocator, end_index);

        // Zéro-init : un slot oublié donne 0 plutôt qu'une valeur indéfinie.
        @memset(self.pool.items[start_index..end_index], 0);

        return .{
            .start = @intCast(start_index),
            .len = @intCast(length),
        };
    }

    pub fn spanSlice(self: *Store, span: Span) []Id {
        return self.pool.items[span.start..][0..span.len];
    }

    pub fn spanSliceConst(self: *const Store, span: Span) []const Id {
        return self.pool.items[span.start..][0..span.len];
    }

    /// Retourne les **arguments** d'un nœud `.apply`. Convention :
    /// `span_a = [func, arg0, arg1, ...]` avec `span_a[0] == node.payload`.
    /// Le helper skip `[0]` dans ce cas, sinon retourne la slice entière
    /// (nœuds non-apply, formes legacy).
    ///
    /// INVARIANT documenté dans docs/spec/_store_invariants.md.
    pub fn applyArgs(self: *const Store, node: Node) []const Id {
        const all = self.spanSliceConst(node.span_a);
        if (all.len > 0 and all[0] == node.payload) return all[1..];
        return all;
    }

    pub fn len(self: *const Store) usize {
        return self.nodes.items.len;
    }

    /// Instantané des structures mémoire du Store.
    /// Les octets des buffers sont exacts ; les allocations internes
    /// de la HashMap et les métadonnées de l'allocateur sont exclues.
    pub fn stats(self: *const Store) StoreStats {
        var string_bytes: usize = 0;
        for (self.interner.list.items) |str| {
            string_bytes += str.len;
        }

        const nodes_used = self.nodes.items.len * @sizeOf(Node);
        const pool_used = self.pool.items.len * @sizeOf(Id);
        const lits_used = self.lits.items.len * @sizeOf(Lit);
        const symbols_used = self.interner.list.items.len * @sizeOf([]const u8);
        const signatures_used = self.function_signatures.items.len * @sizeOf(FunctionSignature);
        const signatures_reserved = self.function_signatures.capacity * @sizeOf(FunctionSignature);
        var function_params_len: usize = 0;
        var function_params_bytes: usize = 0;
        for (self.function_signatures.items) |signature| {
            function_params_len += signature.params.len;
            function_params_bytes += signature.params.len * @sizeOf(FunctionParamSignature);
        }

        const nodes_reserved = self.nodes.capacity * @sizeOf(Node);
        const pool_reserved = self.pool.capacity * @sizeOf(Id);
        const lits_reserved = self.lits.capacity * @sizeOf(Lit);
        const symbols_reserved = self.interner.list.capacity * @sizeOf([]const u8);

        return .{
            .nodes_len = self.nodes.items.len,
            .nodes_capacity = self.nodes.capacity,
            .pool_len = self.pool.items.len,
            .pool_capacity = self.pool.capacity,
            .lits_len = self.lits.items.len,
            .lits_capacity = self.lits.capacity,
            .symbols_len = self.interner.list.items.len,
            .symbols_capacity = self.interner.list.capacity,
            .interner_map_len = self.interner.map.count(),
            .interner_map_capacity = self.interner.map.capacity(),
            .interned_string_bytes = string_bytes,
            .function_signatures_len = self.function_signatures.items.len,
            .function_signatures_capacity = self.function_signatures.capacity,
            .function_params_len = function_params_len,
            .used_buffer_bytes = nodes_used + pool_used + lits_used + symbols_used +
                signatures_used + function_params_bytes,
            .reserved_buffer_bytes = nodes_reserved + pool_reserved + lits_reserved +
                symbols_reserved + signatures_reserved + function_params_bytes,
        };
    }

    /// Returns true iff the expression node itself belongs to the six-node Core.
    ///
    /// This does not recursively validate children. Use `assertCoreExpr()`
    /// for recursive validation.
    pub fn isCore(self: *const Store, id: Id) bool {
        if (id >= self.nodes.items.len) return false;
        return self.nodes.items[id].tag.isPrimitive();
    }

    fn assertCoreSpan(self: *const Store, span: Span) error{ InvalidExpr, ExtensionNotLowered }!void {
        const children = span.slice(self.pool.items);

        for (children) |child| {
            try self.assertCoreExpr(child);
        }
    }

    pub fn assertCoreExpr(self: *const Store, id: Id) error{ InvalidExpr, ExtensionNotLowered }!void {
        if (id == NULL or id >= self.nodes.items.len) {
            return error.InvalidExpr;
        }

        const node = self.nodes.items[id];

        if (!node.tag.isPrimitive()) {
            return error.ExtensionNotLowered;
        }

        switch (node.tag) {
            .lit => {
                if (node.aux >= self.lits.items.len) {
                    return error.InvalidExpr;
                }

                try self.assertCoreSpan(node.span_a);
                try self.assertCoreSpan(node.span_b);
            },

            .sym => {
                if (node.payload >= self.interner.list.items.len) {
                    return error.InvalidExpr;
                }

                try self.assertCoreSpan(node.span_a);
                try self.assertCoreSpan(node.span_b);
            },

            .apply => {
                if (node.payload >= self.nodes.items.len) {
                    return error.InvalidExpr;
                }

                if (node.span_a.len == 0) {
                    return error.InvalidExpr;
                }

                const children = node.span_a.slice(self.pool.items);

                if (children[0] != node.payload) {
                    return error.InvalidExpr;
                }

                try self.assertCoreSpan(node.span_a);
                try self.assertCoreSpan(node.span_b);
            },

            .bind => {
                // Core invariant:
                //   payload = binding name (Sym)
                //   aux     = 0
                //   span_a  = [value, body]
                //   span_b  = EMPTY

                if (node.payload >= self.interner.list.items.len) {
                    return error.InvalidExpr;
                }

                if (node.aux != 0) {
                    return error.InvalidExpr;
                }

                if (node.span_a.len != 2) {
                    return error.InvalidExpr;
                }

                if (node.span_b.len != 0) {
                    return error.InvalidExpr;
                }

                const children = node.span_a.slice(self.pool.items);

                try self.assertCoreExpr(children[0]); // value
                try self.assertCoreExpr(children[1]); // body
            },

            .lambda => {
                // payload == 0 est actuellement utilisé comme sentinel
                // pour certaines lambdas sans paramètre.
                if (node.payload != 0 and
                    node.payload >= self.interner.list.items.len)
                {
                    return error.InvalidExpr;
                }

                try self.assertCoreSpan(node.span_a);
                try self.assertCoreSpan(node.span_b);
            },

            .relation => {
                if (node.payload >= self.interner.list.items.len) {
                    return error.InvalidExpr;
                }

                try self.assertCoreSpan(node.span_a);
                try self.assertCoreSpan(node.span_b);
            },

            else => unreachable,
        }
    }

    // ═══════════════════════════════════════════════════════════════
    // Méthodes helper frontend (compatibilité descendante)
    // ═══════════════════════════════════════════════════════════════

    pub fn sym(self: *Store, name: []const u8) !Id {
        const s = try self.interner.intern(name);
        return self.addNode(.{ .tag = .sym, .payload = s, .aux = 0, .span_a = Span.EMPTY, .span_b = Span.EMPTY });
    }

    /// Enregistre une signature de fonction dans le même Store que son Core.
    /// Les paramètres sont copiés ; les types sont des Id appartenant à ce Store.
    /// Une seconde déclaration doit être strictement compatible.
    pub fn setFunctionSignature(
        self: *Store,
        name: []const u8,
        params: []const FunctionParamSignature,
        return_type: ?Id,
    ) !void {
        return self.setFunctionSignatureWithReturnQuantity(name, params, return_type, null);
    }

    /// Registers parameter and result quantity contracts without inventing
    /// defaults. Redeclarations must agree on every declared field.
    pub fn setFunctionSignatureWithReturnQuantity(
        self: *Store,
        name: []const u8,
        params: []const FunctionParamSignature,
        return_type: ?Id,
        return_quantity: ?Quantity,
    ) !void {
        const name_sym = try self.interner.intern(name);
        for (self.function_signatures.items) |*existing| {
            if (existing.name != name_sym) continue;
            if (existing.params.len != params.len or
                existing.return_quantity != return_quantity or
                !optionalTypeEql(self, existing.return_type, return_type))
                return error.SignatureConflict;
            for (existing.params, params) |a, b| {
                if (a.name != b.name or a.quantity != b.quantity or
                    !optionalTypeEql(self, a.ty, b.ty))
                    return error.SignatureConflict;
            }
            return;
        }

        const owned_params = try self.allocator.dupe(FunctionParamSignature, params);
        errdefer self.allocator.free(owned_params);
        try self.function_signatures.append(self.allocator, .{
            .name = name_sym,
            .params = owned_params,
            .return_type = return_type,
            .return_quantity = return_quantity,
        });
    }

    pub fn functionSignature(self: *const Store, name: Sym) ?*const FunctionSignature {
        for (self.function_signatures.items) |*signature| {
            if (signature.name == name) return signature;
        }
        return null;
    }

    /// Stable index for a declared function signature. Unlike a pointer into
    /// function_signatures, the index survives ArrayList reallocation.
    pub fn functionSignatureIndex(self: *const Store, name: Sym) ?usize {
        for (self.function_signatures.items, 0..) |signature, index| {
            if (signature.name == name) return index;
        }
        return null;
    }

    pub fn functionSignatureAt(self: *const Store, index: usize) ?*const FunctionSignature {
        if (index >= self.function_signatures.items.len) return null;
        return &self.function_signatures.items[index];
    }

    pub fn symId(self: *Store, s: Sym) !Id {
        return self.addNode(.{ .tag = .sym, .payload = s, .aux = 0, .span_a = Span.EMPTY, .span_b = Span.EMPTY });
    }

    pub fn int(self: *Store, val: i64) !Id {
        return self.lit(.{ .int = val });
    }

    /// Cree un noeud thunk (laziness v0, D12).
    /// `payload` contient l'Id de l'expression non-evaluee.
    pub fn thunk(self: *Store, expr_id: Id) !Id {
        return self.addNode(.{ .tag = .thunk, .payload = expr_id, .aux = 0,
                                .span_a = Span.EMPTY, .span_b = Span.EMPTY });
    }

    pub fn float(self: *Store, val: f64) !Id {
        return self.lit(.{ .float = val });
    }

    pub fn boolean(self: *Store, val: bool) !Id {
        return self.lit(.{ .boolean = val });
    }

    pub fn unitLit(self: *Store) !Id {
        return self.lit(.unit);
    }

    /// Compteur global pour les evars (métavariables internes).
    var evar_counter: u32 = 0;

    /// Crée une nouvelle métavariable, avec un payload unique.
    /// À terme, la substitution associera chaque payload à un Id.
    pub fn mkEvar(self: *Store) !Id {
        evar_counter += 1;
        return self.addNode(.{
            .tag = .evar,
            .payload = evar_counter,
            .aux = 0,
            .span_a = Span.EMPTY,
            .span_b = Span.EMPTY,
        });
    }

    /// Retourne le payload de l'evar, ou null si `id` n'est pas un evar.
    pub fn isEvar(self: *Store, id: Id) ?u32 {
        if (id >= self.len()) return null;
        const node = self.get(id);
        if (node.tag != .evar) return null;
        return @intCast(node.payload);
    }

    pub fn hole(self: *Store, idx: u32) !Id {
        return self.addNode(.{ .tag = .hole, .payload = idx, .aux = 0, .span_a = Span.EMPTY, .span_b = Span.EMPTY });
    }

    pub fn lit(self: *Store, value: Lit) !Id {
        const idx = try self.addLit(value);
        return self.addNode(.{
            .tag = .lit,
            .payload = 0,
            .aux = idx,
            .span_a = Span.EMPTY,
            .span_b = Span.EMPTY,
        }) catch |err| {
            // Pas d'autre mutation entre addLit et addNode.
            self.lits.items.len -= 1;
            return err;
        };
    }

    pub fn universe(self: *Store) !Id {
        return self.addNode(.{ .tag = .universe_tag, .payload = 0, .aux = 0, .span_a = Span.EMPTY, .span_b = Span.EMPTY });
    }

    pub fn bind(self: *Store, name: []const u8, val: Id) !Id {
        const s = try self.interner.intern(name);
        const span = try self.reserveSpan(2);
        self.pool.items[span.start] = val;
        self.pool.items[span.start + 1] = try self.unitLit(); // corps par défaut = unit
        return self.addNode(.{ .tag = .bind, .payload = s, .aux = 0, .span_a = span, .span_b = Span.EMPTY });
    }

    pub fn lambda(self: *Store, params: []const []const u8, body: Id) !Id {
        if (params.len == 0) {
            return self.addNode(.{ .tag = .lambda, .payload = 0, .aux = 0, .span_a = try self.singleSpan(body), .span_b = Span.EMPTY });
        }
        // Curryfication : lambda(x, y, body) -> lambda(x, lambda(y, body))
        var cur = body;
        var i: usize = params.len;
        while (i > 0) {
            i -= 1;
            const s = try self.interner.intern(params[i]);
            const span = try self.singleSpan(cur);
            cur = try self.addNode(.{ .tag = .lambda, .payload = s, .aux = 0, .span_a = span, .span_b = Span.EMPTY });
        }
        return cur;
    }

    pub fn lambdaNative(self: *Store, params: []const []const u8, body: Id) !Id {
        return self.lambda(params, body);
    }

    /// Substitution d'un symbole par une Id dans un AST.
    /// Respecte le shadowing : un lambda/bind qui rebinde `sym` masque
    /// les occurrences dans son corps.
    pub fn substSym(self: *Store, id: Id, target_sym: Sym, replacement: Id) !Id {
        const node = self.get(id);
        switch (node.tag) {
            .sym => {
                if (node.payload == target_sym) return replacement;
                return id;
            },
            .apply => {
                const old_args = try self.copyPoolSlice(self.spanSliceConst(node.span_a));
                defer self.allocator.free(old_args);

                const new_func = try self.substSym(node.payload, target_sym, replacement);
                var any_changed = (new_func != node.payload);

                const new_args = try self.allocator.alloc(Id, old_args.len);
                defer self.allocator.free(new_args);
                for (old_args, 0..) |child, i| {
                    new_args[i] = try self.substSym(child, target_sym, replacement);
                    if (new_args[i] != child) any_changed = true;
                }
                if (!any_changed) return id;
                return self.addNode(.{
                    .tag = .apply,
                    .payload = new_func,
                    .aux = node.aux,
                    .span_a = try self.pushSpan(new_args),
                    .span_b = node.span_b,
                });
            },
            .lambda => {
                // Shadowing : ne pas descendre dans le corps si rebindé
                if (node.payload == target_sym) return id;

                const old_body = try self.copyPoolSlice(self.spanSliceConst(node.span_a));
                defer self.allocator.free(old_body);

                var changed = false;
                const new_body = try self.allocator.alloc(Id, old_body.len);
                defer self.allocator.free(new_body);
                for (old_body, 0..) |child, i| {
                    new_body[i] = try self.substSym(child, target_sym, replacement);
                    if (new_body[i] != child) changed = true;
                }
                if (!changed) return id;
                return self.addNode(.{
                    .tag = .lambda,
                    .payload = node.payload,
                    .aux = node.aux,
                    .span_a = try self.pushSpan(new_body),
                    .span_b = node.span_b,
                });
            },
            .bind => {
                if (node.payload == target_sym) return id;

                const old_a = try self.copyPoolSlice(self.spanSliceConst(node.span_a));
                defer self.allocator.free(old_a);

                var changed = false;
                const new_a = try self.allocator.alloc(Id, old_a.len);
                defer self.allocator.free(new_a);
                for (old_a, 0..) |child, i| {
                    new_a[i] = try self.substSym(child, target_sym, replacement);
                    if (new_a[i] != child) changed = true;
                }
                if (!changed) return id;
                return self.addNode(.{
                    .tag = .bind,
                    .payload = node.payload,
                    .aux = node.aux,
                    .span_a = try self.pushSpan(new_a),
                    .span_b = node.span_b,
                });
            },
            .relation => {
                const old_a = try self.copyPoolSlice(self.spanSliceConst(node.span_a));
                defer self.allocator.free(old_a);
                const old_b = try self.copyPoolSlice(self.spanSliceConst(node.span_b));
                defer self.allocator.free(old_b);

                var changed = false;
                const new_a = try self.allocator.alloc(Id, old_a.len);
                defer self.allocator.free(new_a);
                for (old_a, 0..) |child, i| {
                    new_a[i] = try self.substSym(child, target_sym, replacement);
                    if (new_a[i] != child) changed = true;
                }
                const new_b = try self.allocator.alloc(Id, old_b.len);
                defer self.allocator.free(new_b);
                for (old_b, 0..) |child, i| {
                    new_b[i] = try self.substSym(child, target_sym, replacement);
                    if (new_b[i] != child) changed = true;
                }
                if (!changed) return id;
                return self.addNode(.{
                    .tag = .relation,
                    .payload = node.payload,
                    .aux = node.aux,
                    .span_a = try self.pushSpan(new_a),
                    .span_b = try self.pushSpan(new_b),
                });
            },
            else => return id,
        }
    }

    pub fn relation(
        self: *Store,
        head: []const u8,
        args1: []const Id,
        args2: []const Id,
    ) !Id {
        // Snapshot les DEUX args avant les reserveSpan
        var snap1 = std.ArrayListUnmanaged(Id){};
        defer snap1.deinit(self.allocator);
        try snap1.appendSlice(self.allocator, args1);

        var snap2 = std.ArrayListUnmanaged(Id){};
        defer snap2.deinit(self.allocator);
        try snap2.appendSlice(self.allocator, args2);

        const s = try self.interner.intern(head);

        const span_a = try self.reserveSpan(snap1.items.len);
        @memcpy(self.pool.items[span_a.start .. span_a.start + snap1.items.len], snap1.items);

        const span_b = try self.reserveSpan(snap2.items.len);
        @memcpy(self.pool.items[span_b.start .. span_b.start + snap2.items.len], snap2.items);

        return self.addNode(.{
            .tag = .relation,
            .payload = s,
            .aux = 0,
            .span_a = span_a,
            .span_b = span_b,
        });
    }

    pub fn apply(self: *Store, func: Id, args: []const Id) !Id {
        for (args, 0..) |a, i| {
            if (a == 0xAAAAAAAA) {
                platform.debug.print("[apply CORRUPT] func={d} arg[{d}]=0xAA store.len={d}\n", .{ func, i, self.nodes.items.len });
                @panic("apply received corrupted arg");
            }
        }

        if (platform.target.is_debug and args.len > 0 and args[0] == func) {
            platform.debug.print("[apply DUP] func={d} == args[0] ({d} args total)\n", .{ func, args.len });
        }

        var stack_snapshot: [8]Id = undefined;
        var heap_snapshot: ?[]Id = null;
        defer if (heap_snapshot) |snapshot| self.allocator.free(snapshot);

        var args_snap: []const Id = args;
        var mutable_snapshot: ?[]Id = null;

        // Release fast path: caller-owned arguments are consumed directly.
        // A snapshot is required only when reserveSpan could invalidate an
        // aliased slice into pool.items. Debug builds additionally snapshot
        // every call so the validation path can inspect stable arguments.
        const aliases_pool = if (args.len == 0 or self.pool.items.len == 0)
            false
        else blk: {
            const args_start = @intFromPtr(args.ptr);
            const args_end = args_start + args.len * @sizeOf(Id);
            const pool_start = @intFromPtr(self.pool.items.ptr);
            const pool_end = pool_start + self.pool.items.len * @sizeOf(Id);
            break :blk args_start < pool_end and pool_start < args_end;
        };
        const needs_snapshot = platform.target.is_debug or aliases_pool;

        if (needs_snapshot) {
            const snapshot: []Id = if (args.len <= stack_snapshot.len)
                stack_snapshot[0..args.len]
            else blk: {
                const allocated = try self.allocator.alloc(Id, args.len);
                heap_snapshot = allocated;
                break :blk allocated;
            };

            @memcpy(snapshot, args);
            args_snap = snapshot;
            mutable_snapshot = snapshot;
        }

        var fixed_func = func;

        if (platform.target.is_debug) {
            if (fixed_func >= self.nodes.items.len) {
                platform.debug.print("[apply BUG] func={d} >= {d}\n", .{ fixed_func, self.nodes.items.len });
                fixed_func = 0;
            }

            if (mutable_snapshot) |snapshot| {
                for (snapshot, 0..) |a, i| {
                    if (a >= self.nodes.items.len) {
                        platform.debug.print("[apply BUG] arg[{d}]={d} >= {d}\n", .{ i, a, self.nodes.items.len });
                        snapshot[i] = 0;
                    }
                }
            }
        }

        const span = try self.reserveSpan(1 + args_snap.len);
        self.pool.items[span.start] = fixed_func;
        @memcpy(
            self.pool.items[span.start + 1 .. span.start + 1 + args_snap.len],
            args_snap,
        );

        return self.addNode(.{
            .tag = .apply,
            .payload = fixed_func,
            .aux = 0,
            .span_a = span,
            .span_b = Span.EMPTY,
        });
    }

    pub fn call(self: *Store, name: []const u8, args: []const Id) !Id {
        const func = try self.sym(name);
        return self.apply(func, args);
    }

    pub fn binop(self: *Store, op: []const u8, a: Id, b: Id) !Id {
        const op_sym = try self.sym(op);
        return self.apply(op_sym, &.{ a, b });
    }

    pub fn getBinaryOp(self: Store, id: Id) ?BinaryOp {
        const node = self.get(id);
        // Adaptez la logique ci-dessous selon la structure exacte de vos nœuds binaires/apply :
        if (node.tag == .apply) {
            const span = self.getSpanA(node);
            if (span.len > 0) {
                const op_node = self.get(span[0]);
                // Si l'opérateur est un symbole ou une valeur d'enum dans payload :
                return @enumFromInt(op_node.payload);
            }
        }
        return null;
    }

    pub fn aggregate(self: *Store, op: []const u8, var_name: []const u8, lo: Id, hi: Id, body: Id) !Id {
        const op_sym = try self.sym(op);
        const var_sym = try self.sym(var_name);
        return self.apply(op_sym, &.{ var_sym, lo, hi, body });
    }

    pub fn push(self: *Store, node: Node) !Id {
        return self.addNode(node);
    }

    pub fn pushSpan(self: *Store, items: []const Id) !Span {
        // Snapshot AVANT reserveSpan : items peut aliasing pool
        var snap = std.ArrayListUnmanaged(Id){};
        defer snap.deinit(self.allocator);
        try snap.appendSlice(self.allocator, items);

        // GARDE : les Ids écrits doivent être valides
        for (snap.items, 0..) |it, i| {
            if (it >= self.nodes.items.len) {
                platform.debug.print("[pushSpan BUG] items[{d}]={d} >= {d}\n", .{ i, it, self.nodes.items.len });
            }
        }
        const span = try self.reserveSpan(snap.items.len);
        @memcpy(self.pool.items[span.start .. span.start + snap.items.len], snap.items);
        return span;
    }

    pub fn childPool(self: *const Store, id: Id) []const Id {
        const node = self.get(id);
        return node.span_a.slice(self.pool.items);
    }

    pub fn getLit(self: *const Store, aux: u32) Lit {
        return self.lits.items[aux];
    }

    pub fn getInt(self: Store, id: Id) i64 {
        const node = self.get(id);
        // Adaptez selon votre représentation interne des nœuds littéraux
        return @intCast(node.payload);
    }

    fn singleSpan(self: *Store, id: Id) !Span {
        const span = try self.reserveSpan(1);
        self.pool.items[span.start] = id;
        return span;
    }

    // ═══════════════════════════════════════════════════════════════
    // Lowering mécanique : frontend → 6 primitives
    // ═══════════════════════════════════════════════════════════════

    pub fn lower(self: *Store, id: Id) LowerError!Id {
        const node = self.get(id);
        if (node.tag.isPrimitive()) return id;

        return switch (node.tag) {
            .true => self.makeLit(.{ .boolean = true }),
            .false => self.makeLit(.{ .boolean = false }),
            .int => self.makeLit(self.lits.items[node.aux]),
            .float => self.makeLit(self.lits.items[node.aux]),
            .string => self.makeLit(self.lits.items[node.aux]),
            .unit_lit => self.makeLit(.unit),
            .fun => self.makeNode(.lambda, node.payload, node.aux, node.span_a, node.span_b),
            .let => self.makeNode(.bind, node.payload, node.aux, node.span_a, node.span_b),
            // .letrec n'est pas lowered - il garde son tag pour l'évaluateur
            .eq => self.makeNode(.relation, node.payload, node.aux, node.span_a, node.span_b),
            .add, .sub, .mul, .div, .mod, .and_tag, .or_tag, .cons => blk: {
                const sym_str = switch (node.tag) {
                    .add => "+",
                    .sub => "-",
                    .mul => "*",
                    .div => "/",
                    .mod => "%",
                    .and_tag => "&",
                    .or_tag => "|",
                    .cons => "::",
                    else => unreachable,
                };
                const sym_id = try self.interner.intern(sym_str);
                const sym_node = try self.makeNode(.sym, sym_id, 0, Span.EMPTY, Span.EMPTY);
                const args_src = self.spanSliceConst(node.span_a);
                const args = try self.copyPoolSlice(args_src); // ← snapshot AVANT reserveSpan
                defer self.allocator.free(args);
                const new_span = try self.reserveSpan(1 + args.len);
                self.pool.items[new_span.start] = sym_node;
                @memcpy(self.pool.items[new_span.start + 1 .. new_span.start + 1 + args.len], args);
                break :blk self.makeNode(.apply, sym_node, 0, new_span, Span.EMPTY);
            },
            .not, .head, .tail => blk: {
                const sym_str = switch (node.tag) {
                    .not => "!",
                    .head => "head",
                    .tail => "tail",
                    else => unreachable,
                };
                const sym_id = try self.interner.intern(sym_str);
                const sym_node = try self.makeNode(.sym, sym_id, 0, Span.EMPTY, Span.EMPTY);
                const args_src = self.spanSliceConst(node.span_a);
                const args = try self.copyPoolSlice(args_src); // ← snapshot AVANT reserveSpan
                defer self.allocator.free(args);
                const new_span = try self.reserveSpan(1 + args.len);
                self.pool.items[new_span.start] = sym_node;
                @memcpy(self.pool.items[new_span.start + 1 .. new_span.start + 1 + args.len], args);
                break :blk self.makeNode(.apply, sym_node, 0, new_span, Span.EMPTY);
            },
            .tuple => blk: {
                const sym_id = try self.interner.intern("tuple");
                const sym_node = try self.makeNode(.sym, sym_id, 0, Span.EMPTY, Span.EMPTY);
                const args_src = self.spanSliceConst(node.span_a);
                const args = try self.copyPoolSlice(args_src); // ← snapshot AVANT reserveSpan
                defer self.allocator.free(args);
                const new_span = try self.reserveSpan(1 + args.len);
                self.pool.items[new_span.start] = sym_node;
                @memcpy(self.pool.items[new_span.start + 1 .. new_span.start + 1 + args.len], args);
                break :blk self.makeNode(.apply, sym_node, 0, new_span, Span.EMPTY);
            },
            .block, .seq => blk: {
                const sym_id = try self.interner.intern(if (node.tag == .block) "block" else "seq");
                const sym_node = try self.makeNode(.sym, sym_id, 0, Span.EMPTY, Span.EMPTY);
                const args_src = self.spanSliceConst(node.span_a);
                const args = try self.copyPoolSlice(args_src); // ← snapshot AVANT reserveSpan
                defer self.allocator.free(args);
                const new_span = try self.reserveSpan(1 + args.len);
                self.pool.items[new_span.start] = sym_node;
                @memcpy(self.pool.items[new_span.start + 1 .. new_span.start + 1 + args.len], args);
                break :blk self.makeNode(.apply, sym_node, 0, new_span, Span.EMPTY);
            },
            .var_tag => self.makeNode(.sym, node.payload, 0, Span.EMPTY, Span.EMPTY),
            .hole => id,
            .evar => id, // idempotent : déjà primitif interne
            // --- LOWERING VECTORIEL / LISTES ---

            // 1. Vecteur n-aire : [x1, x2, ...] -> apply(sym("vector"), x1, x2, ...)
            .vector => blk: {
                const sym_id = try self.interner.intern("vector");
                const sym_node = try self.makeNode(.sym, sym_id, 0, Span.EMPTY, Span.EMPTY);
                const args_src = self.spanSliceConst(node.span_a);
                const args = try self.copyPoolSlice(args_src); // ← snapshot AVANT reserveSpan
                defer self.allocator.free(args);
                const new_span = try self.reserveSpan(1 + args.len);
                self.pool.items[new_span.start] = sym_node;
                @memcpy(self.pool.items[new_span.start + 1 .. new_span.start + 1 + args.len], args);
                break :blk self.makeNode(.apply, sym_node, 0, new_span, Span.EMPTY);
            },

            // 2. Chapelet structurel : [x, y] -> apply(Cons, x, apply(Cons, y, Nil))
            .vector_lit => blk: {
                const args_src = self.spanSliceConst(node.span_a);
                const args = try self.copyPoolSlice(args_src);
                defer self.allocator.free(args);

                const nil_sym = try self.interner.intern("Nil");
                const cons_sym_id = try self.interner.intern("Cons");

                var current = try self.makeNode(.sym, nil_sym, 0, Span.EMPTY, Span.EMPTY);
                const cons_node = try self.makeNode(.sym, cons_sym_id, 0, Span.EMPTY, Span.EMPTY);

                var i: usize = args.len;
                while (i > 0) {
                    i -= 1;
                    const elem = try self.lower(args[i]); // args est notre copie → stable

                    const new_span = try self.reserveSpan(3);
                    self.pool.items[new_span.start] = cons_node;
                    self.pool.items[new_span.start + 1] = elem;
                    self.pool.items[new_span.start + 2] = current;

                    current = try self.makeNode(.apply, cons_node, 0, new_span, Span.EMPTY);
                }
                break :blk current;
            },

            // --- LOWERING DES AGRÉGATS MATHÉMATIQUES (Σ / Aggregate) ---

            .sum, .aggregate => blk: {
                // Traduction de Aggregate(op, init, vec) -> apply(sym("foldl"), op, init, vec)
                const sym_id = try self.interner.intern("foldl");
                const sym_node = try self.makeNode(.sym, sym_id, 0, Span.EMPTY, Span.EMPTY);
                const args_src = self.spanSliceConst(node.span_a);
                const args = try self.copyPoolSlice(args_src); // ← snapshot AVANT reserveSpan
                defer self.allocator.free(args);
                const new_span = try self.reserveSpan(1 + args.len);
                self.pool.items[new_span.start] = sym_node;
                @memcpy(self.pool.items[new_span.start + 1 .. new_span.start + 1 + args.len], args);
                break :blk self.makeNode(.apply, sym_node, 0, new_span, Span.EMPTY);
            },
            else => error.ExtensionNotLowered,
        };
    }

    fn makeLit(self: *Store, l: Lit) !Id {
        const aux = try self.addLit(l);
        return self.addNode(.{
            .tag = .lit,
            .payload = 0,
            .aux = aux,
            .span_a = Span.EMPTY,
            .span_b = Span.EMPTY,
        }) catch |err| {
            self.lits.items.len -= 1;
            return err;
        };
    }

    fn makeNode(self: *Store, tag: Tag, payload: u32, aux: u32, span_a: Span, span_b: Span) !Id {
        return self.addNode(.{ .tag = tag, .payload = payload, .aux = aux, .span_a = span_a, .span_b = span_b });
    }

    pub fn lowerRec(self: *Store, id: Id) LowerError!Id {
        const node = self.get(id);
        //platform.dbg("[lowerRec] id={d} tag={s}\n", .{ id, @tagName(node.tag) });

        if (node.tag.isPrimitive()) {
            var new_span_a = node.span_a;
            var new_span_b = node.span_b;
            var new_payload = node.payload;
            var changed = false;

            if (node.span_a.len > 0) {
                // 1. Snapshot AVANT tout appel récursif
                const old_snap = try self.copyPoolSlice(self.spanSliceConst(node.span_a));
                defer self.allocator.free(old_snap);

                // 2. Un seul passage : lower chaque enfant une fois
                const new_args = try self.allocator.alloc(Id, old_snap.len);
                defer self.allocator.free(new_args);

                var any_changed = false;
                for (old_snap, 0..) |child, i| {
                    new_args[i] = try self.lowerRec(child);
                    if (new_args[i] != child) any_changed = true;
                }
                if (any_changed) {
                    new_span_a = try self.pushSpan(new_args); // pushSpan est déjà safe
                    changed = true;
                }
                // Un .apply normalisé stocke son callee dans payload et span_a[0].
                // Si le callee est abaissé, conserver les deux emplacements synchronisés.
                if (node.tag == .apply and old_snap.len > 0 and old_snap[0] == node.payload) {
                    new_payload = new_args[0];
                }
            }

            if (node.span_b.len > 0) {
                const old_snap = try self.copyPoolSlice(self.spanSliceConst(node.span_b));
                defer self.allocator.free(old_snap);

                const new_args = try self.allocator.alloc(Id, old_snap.len);
                defer self.allocator.free(new_args);

                var any_changed = false;
                for (old_snap, 0..) |child, i| {
                    new_args[i] = try self.lowerRec(child);
                    if (new_args[i] != child) any_changed = true;
                }
                if (any_changed) {
                    new_span_b = try self.pushSpan(new_args);
                    changed = true;
                }
            }

            if (!changed) return id;
            return self.addNode(.{
                .tag = node.tag,
                .payload = new_payload,
                .aux = node.aux,
                .span_a = new_span_a,
                .span_b = new_span_b,
            });
        }

        var lowered_children: std.ArrayListUnmanaged(Id) = .{};
        defer lowered_children.deinit(self.allocator);

        if (node.span_a.len > 0) {
            // Snapshot AVANT tout lowerRec (qui peut reserveSpan)
            const old_snap = try self.copyPoolSlice(self.spanSliceConst(node.span_a));
            defer self.allocator.free(old_snap);

            try lowered_children.ensureTotalCapacity(self.allocator, old_snap.len);
            for (old_snap) |child| {
                try lowered_children.append(self.allocator, try self.lowerRec(child));
            }
        }

        const new_span_a = if (lowered_children.items.len > 0) blk: {
            // pushSpan est safe (snapshot interne)
            break :blk try self.pushSpan(lowered_children.items);
        } else Span.EMPTY;

        const temp_id = try self.addNode(.{
            .tag = node.tag,
            .payload = node.payload,
            .aux = node.aux,
            .span_a = new_span_a,
            .span_b = node.span_b,
        });

        return self.lower(temp_id);
    }

    // ═══════════════════════════════════════════════════════════════
    // UnLowering mécanique : frontend → 6 primitives
    // ═══════════════════════════════════════════════════════════════

    pub fn unlower(store: *const Store, id: Id) !UnloweredKind {
        const node = store.get(id);

        switch (node.tag) {
            .lit => {
                const l = store.lits.items[node.aux];
                return switch (l) {
                    .int => |v| .{ .literal = v },
                    else => .{ .raw_primitive = .lit },
                };
            },
            .sym => return .{ .variable = node.payload },
            .bind => {
                const span = node.span_a.slice(store.pool.items);
                if (span.len < 1) return error.InvalidBindNode;
                const val_id = span[0];
                const body_id = if (span.len > 1) span[1] else 0;
                return .{ .binding = .{
                    .name = node.payload,
                    .val = val_id,
                    .body = body_id,
                } };
            },
            .lambda => {
                const span = node.span_a.slice(store.pool.items);
                if (span.len < 1) return error.InvalidLambdaNode;
                return .{ .function = .{
                    .param = node.payload,
                    .body = span[0],
                } };
            },
            .apply => {
                const args = node.span_a.slice(store.pool.items);
                const func_node = store.get(node.payload);

                // Reconnexions par operateur symbolique.
                if (func_node.tag == .sym) {
                    const op_str = store.interner.resolve(func_node.payload);

                    // Binaires arithmetiques : (+ a b), (- a b), (* a b), (/ a b)
                    if (args.len == 2 and
                        (std.mem.eql(u8, op_str, "+") or
                         std.mem.eql(u8, op_str, "-") or
                         std.mem.eql(u8, op_str, "*") or
                         std.mem.eql(u8, op_str, "/")))
                    {
                        return .{ .binary_op = .{
                            .op = func_node.payload,
                            .lhs = args[0],
                            .rhs = args[1],
                        } };
                    }

                    // Conditionnelle : (if cond then else) - arite 3
                    if (args.len == 3 and std.mem.eql(u8, op_str, "if")) {
                        return .{ .conditional = .{
                            .cond = args[0],
                            .then_branch = args[1],
                            .else_branch = args[2],
                        } };
                    }

                    // Tuples, blocks, seqs : n-aires.
                    if (std.mem.eql(u8, op_str, "tuple")) {
                        return .{ .tuple_lit = args };
                    }
                    if (std.mem.eql(u8, op_str, "block")) {
                        return .{ .block_expr = args };
                    }
                    if (std.mem.eql(u8, op_str, "seq")) {
                        return .{ .seq_expr = args };
                    }
                }

                return .{ .call = .{
                    .func = node.payload,
                    .args = args,
                } };
            },
            .letrec => {
                const span = node.span_a.slice(store.pool.items);
                if (span.len < 2) return error.InvalidBindNode;
                return .{ .letrec = .{
                    .name = node.payload,
                    .val = span[0],
                    .body = span[1],
                } };
            },
            .relation => return .{ .raw_primitive = .relation },
            else => return .{ .raw_primitive = node.tag },
        }
    }

    // ═══════════════════════════════════════════════════════════════
    // Sérialisation (compatibilité)
    // ═══════════════════════════════════════════════════════════════

    pub fn toString(self: *const Store, id: Id, allocator: Allocator) Allocator.Error![]u8 {
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(allocator);
        try self.serialize(id, &buf, allocator);
        return buf.toOwnedSlice(allocator);
    }

    pub fn toStringInfix(self: *const Store, id: Id, allocator: Allocator) Allocator.Error![]u8 {
        return self.toString(id, allocator);
    }

    /// Formatter S-expr -> infixe pour operateurs binaires connus.
    /// Distinct de serialize() pour ne pas casser le REPL/JSON/roundtrip.
    /// Utilise par `heaven --dump-infix`.
    pub fn formatInfix(self: *const Store, id: Id, allocator: Allocator) Allocator.Error![]u8 {
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(allocator);
        try buf.ensureTotalCapacity(allocator, 1024);
        try self.formatInfixRec(id, &buf, allocator, 0);
        return buf.toOwnedSlice(allocator);
    }

    fn formatInfixRec(self: *const Store, id: Id, buf: *std.ArrayList(u8), allocator: Allocator, parent_prec: u8) Allocator.Error!void {
        const node = self.get(id);
        switch (node.tag) {
            .apply => {
                const args = node.span_a.slice(self.pool.items);
                if (args.len == 3) {
                    const head_node = self.get(args[0]);
                    if (head_node.tag == .sym) {
                        const op = self.interner.resolve(head_node.payload);
                        if (binaryPrec(op)) |prec| {
                            const is_right_assoc = std.mem.eql(u8, op, "^");
                            const lhs_prec: u8 = if (is_right_assoc) prec + 1 else prec;
                            const rhs_prec: u8 = if (is_right_assoc) prec else prec + 1;
                            const need_parens = prec < parent_prec;
                            if (need_parens) try buf.append(allocator, '(');
                            try self.formatInfixRec(args[1], buf, allocator, lhs_prec);
                            try buf.append(allocator, ' ');
                            try buf.appendSlice(allocator, op);
                            try buf.append(allocator, ' ');
                            try self.formatInfixRec(args[2], buf, allocator, rhs_prec);
                            if (need_parens) try buf.append(allocator, ')');
                            return;
                        }
                    }
                }
                try buf.append(allocator, '(');
                for (args, 0..) |arg, i| {
                    if (i > 0) try buf.append(allocator, ' ');
                    try self.formatInfixRec(arg, buf, allocator, 0);
                }
                try buf.append(allocator, ')');
            },
            else => try self.serialize(id, buf, allocator),
        }
    }

    fn binaryPrec(op: []const u8) ?u8 {
        const eq = std.mem.eql;
        if (eq(u8, op, "implies")) return 1;
        if (eq(u8, op, "within") or eq(u8, op, ">>") or eq(u8, op, ">>=")) return 1;
        if (eq(u8, op, "||") or eq(u8, op, "or")) return 2;
        if (eq(u8, op, "&&") or eq(u8, op, "and")) return 3;
        if (eq(u8, op, "==") or eq(u8, op, "=") or eq(u8, op, "!=")) return 4;
        if (eq(u8, op, "<") or eq(u8, op, ">") or eq(u8, op, "<=") or eq(u8, op, ">=")) return 5;
        if (eq(u8, op, "++") or eq(u8, op, "<>") or eq(u8, op, "∘")) return 6;
        if (eq(u8, op, "+") or eq(u8, op, "-")) return 7;
        if (eq(u8, op, "*") or eq(u8, op, "/") or eq(u8, op, "%") or eq(u8, op, "×") or eq(u8, op, "÷")) return 8;
        if (eq(u8, op, "^")) return 9;
        return null;
    }

    fn serialize(self: *const Store, id: Id, buf: *std.ArrayList(u8), allocator: Allocator) Allocator.Error!void {
        const node = self.get(id);
        switch (node.tag) {
            .lit => {
                const l = self.lits.items[node.aux];
                switch (l) {
                    .int => |v| buf.writer(allocator).print("{d}", .{v}) catch return error.OutOfMemory,
                    .float => |v| buf.writer(allocator).print("{d}", .{v}) catch return error.OutOfMemory,
                    .boolean => |v| buf.appendSlice(allocator, if (v) "true" else "false") catch return error.OutOfMemory,
                    .str => |v| {
                        buf.append(allocator, '"') catch return error.OutOfMemory;
                        buf.appendSlice(allocator, self.interner.resolve(v)) catch return error.OutOfMemory;
                        buf.append(allocator, '"') catch return error.OutOfMemory;
                    },
                    .unit => buf.appendSlice(allocator, "()") catch return error.OutOfMemory,
                    .runtime => buf.appendSlice(allocator, "<runtime>") catch return error.OutOfMemory,
                }
            },
            .sym => {
                buf.appendSlice(allocator, self.interner.resolve(node.payload)) catch return error.OutOfMemory;
            },
            .apply => {
                const args = node.span_a.slice(self.pool.items);
                // Détecter quote/unquote pour affichage lossless
                if (args.len >= 2) {
                    const head_node = self.get(args[0]);
                    if (head_node.tag == .sym) {
                        const head_name = self.interner.resolve(head_node.payload);
                        if (std.mem.eql(u8, head_name, "quote")) {
                            buf.appendSlice(allocator, "(quote ") catch return error.OutOfMemory;
                            try self.serialize(args[1], buf, allocator);
                            buf.append(allocator, ')') catch return error.OutOfMemory;
                            return;
                        }
                        if (std.mem.eql(u8, head_name, "unquote")) {
                            buf.appendSlice(allocator, "(unquote ") catch return error.OutOfMemory;
                            try self.serialize(args[1], buf, allocator);
                            buf.append(allocator, ')') catch return error.OutOfMemory;
                            return;
                        }
                    }
                }
                buf.append(allocator, '(') catch return error.OutOfMemory;
                for (args, 0..) |arg, i| {
                    if (i > 0) buf.append(allocator, ' ') catch return error.OutOfMemory;
                    try self.serialize(arg, buf, allocator);
                }
                buf.append(allocator, ')') catch return error.OutOfMemory;
            },
            .bind => {
                // Le test attend : "x := 42"
                buf.appendSlice(allocator, self.interner.resolve(node.payload)) catch return error.OutOfMemory;
                buf.appendSlice(allocator, " := ") catch return error.OutOfMemory;
                const args = node.span_a.slice(self.pool.items);
                if (args.len > 0) {
                    try self.serialize(args[0], buf, allocator);
                }
            },
            .lambda => {
                buf.appendSlice(allocator, "(lambda ") catch return error.OutOfMemory;
                buf.appendSlice(allocator, self.interner.resolve(node.payload)) catch return error.OutOfMemory;
                buf.append(allocator, ' ') catch return error.OutOfMemory;
                const args = node.span_a.slice(self.pool.items);
                for (args, 0..) |arg, i| {
                    if (i > 0) buf.append(allocator, ' ') catch return error.OutOfMemory;
                    try self.serialize(arg, buf, allocator);
                }
                buf.append(allocator, ')') catch return error.OutOfMemory;
            },
            .relation => {
                buf.append(allocator, '(') catch return error.OutOfMemory;
                buf.appendSlice(allocator, self.interner.resolve(node.payload)) catch return error.OutOfMemory;
                const args = node.span_a.slice(self.pool.items);
                for (args) |arg| {
                    buf.append(allocator, ' ') catch return error.OutOfMemory;
                    try self.serialize(arg, buf, allocator);
                }
                buf.append(allocator, ')') catch return error.OutOfMemory;
            },
            // Legacy tags (au cas où le lowering n'est pas encore appelé)
            .int => buf.writer(allocator).print("{d}", .{self.lits.items[node.aux].int}) catch return error.OutOfMemory,
            .float => buf.writer(allocator).print("{d}", .{self.lits.items[node.aux].float}) catch return error.OutOfMemory,
            .true => buf.appendSlice(allocator, "true") catch return error.OutOfMemory,
            .false => buf.appendSlice(allocator, "false") catch return error.OutOfMemory,
            .unit_lit => buf.appendSlice(allocator, "()") catch return error.OutOfMemory,
            else => buf.appendSlice(allocator, "<?>") catch return error.OutOfMemory,
        }
    }

    pub fn pi(self: *Store, param_name: []const u8, domain: Id, codomain: Id) !Id {
        const binder = try self.bind(param_name, domain);
        return self.call("Pi", &.{ binder, codomain });
    }

    pub fn handle(self: *Store, body: Id, handler: Id) !Id {
        const h = try self.sym("handle");
        return self.apply(h, &.{ body, handler });
    }
    pub fn quote(self: *Store, inner: Id) !Id {
        const q = try self.sym("quote");
        return self.apply(q, &.{inner});
    }
    pub fn unquote(self: *Store, inner: Id) !Id {
        const u = try self.sym("unquote");
        return self.apply(u, &.{inner});
    }
    pub fn perform(self: *Store, name: []const u8, args: []const Id) !Id {
        const p = try self.sym("perform");
        var all: std.ArrayListUnmanaged(Id) = .{};
        defer all.deinit(self.allocator);
        try all.append(self.allocator, try self.sym(name));
        for (args) |a| try all.append(self.allocator, a);
        return self.apply(p, all.items);
    }
    /// Variante de `bind` prenant un `Sym` déjà interné.
    /// Produit un nœud `.bind` avec `span_a = [val, unit]`.
    pub fn bindSym(self: *Store, sym_id: Sym, val: Id) !Id {
        const span = try self.reserveSpan(2);
        self.pool.items[span.start] = val;
        self.pool.items[span.start + 1] = try self.unitLit();
        return self.addNode(.{
            .tag = .bind,
            .payload = sym_id,
            .aux = 0,
            .span_a = span,
            .span_b = Span.EMPTY,
        });
    }

    /// Variante de `letIn` prenant un `Sym` déjà interné.
    /// Produit un nœud `.bind` avec `span_a = [val, body]`.
    pub fn bindSymWithBody(self: *Store, sym_id: Sym, val: Id, body: Id) !Id {
        const span = try self.reserveSpan(2);
        self.pool.items[span.start] = val;
        self.pool.items[span.start + 1] = body;
        return self.addNode(.{
            .tag = .bind,
            .payload = sym_id,
            .aux = 0,
            .span_a = span,
            .span_b = Span.EMPTY,
        });
    }
    pub fn letIn(self: *Store, name: []const u8, rhs: Id, body: Id) !Id {
        const name_sym = try self.interner.intern(name);
        // Snapshot rhs et body AVANT reserveSpan (qui peut réallouer pool)
        const saved_rhs = rhs;
        const saved_body = body;
        const span = try self.reserveSpan(2);
        self.pool.items[span.start] = saved_rhs;
        self.pool.items[span.start + 1] = saved_body;
        return self.addNode(.{
            .tag = .let,
            .payload = name_sym,
            .aux = 0,
            .span_a = span,
            .span_b = Span.EMPTY,
        });
    }
};

// ═══════════════════════════════════════════════════
// Utilitaires Unicode : exposants ⁿ → ^n
// ═══════════════════════════════════════════════════

pub const SuperResult = struct {
    is_minus: bool,
    digit: u8, // valide si !is_minus
    next_pos: usize,
};

/// Détecte un caractère exposant Unicode à la position i.
/// Supporte : ⁰¹²³⁴⁵⁶⁷⁸⁹ et ⁻ (moins).
pub fn superCharAt(s: []const u8, i: usize) ?SuperResult {
    // Séquences 2 bytes (Latin-1) : ¹ = C2 B9, ² = C2 B2, ³ = C2 B3
    if (i + 1 < s.len and s[i] == 0xc2) {
        const d: ?u8 = switch (s[i + 1]) {
            0xb2 => '2',
            0xb3 => '3',
            0xb9 => '1',
            else => null,
        };
        if (d) |digit| return .{ .is_minus = false, .digit = digit, .next_pos = i + 2 };
    }
    // Séquences 3 bytes (U+2070-207F) : ⁰, ⁴-⁹, ⁻
    if (i + 2 < s.len and s[i] == 0xe2 and s[i + 1] == 0x81) {
        if (s[i + 2] == 0xbb) return .{ .is_minus = true, .digit = 0, .next_pos = i + 3 };
        const d: ?u8 = switch (s[i + 2]) {
            0xb0 => '0',
            0xb4 => '4',
            0xb5 => '5',
            0xb6 => '6',
            0xb7 => '7',
            0xb8 => '8',
            0xb9 => '9',
            else => null,
        };
        if (d) |digit| return .{ .is_minus = false, .digit = digit, .next_pos = i + 3 };
    }
    return null;
}

pub fn containsSuperscript(s: []const u8) bool {
    var i: usize = 0;
    while (i < s.len) {
        if (superCharAt(s, i) != null) return true;
        i += 1;
    }
    return false;
}

/// Convertit les exposants Unicode en notation caret :
///   x² → x^2, x¹⁰ → x^10, x²³ → x^23, x⁻³ → x^-3
pub fn normalizeUnicodePowers(input: []const u8, allocator: Allocator) ![]u8 {
    var buf: std.ArrayListUnmanaged(u8) = .{};
    defer buf.deinit(allocator);

    var i: usize = 0;
    while (i < input.len) {
        if (superCharAt(input, i)) |first| {
            // Collecter tous les superscripts consécutifs
            var digits_buf: [24]u8 = undefined;
            var digits_len: usize = 0;
            var has_minus = false;
            var pos = i;

            if (first.is_minus) {
                has_minus = true;
                pos = first.next_pos;
            } else {
                digits_buf[digits_len] = first.digit;
                digits_len += 1;
                pos = first.next_pos;
            }
            while (superCharAt(input, pos)) |r| {
                if (r.is_minus) break; // un seul moins
                if (digits_len < digits_buf.len) {
                    digits_buf[digits_len] = r.digit;
                    digits_len += 1;
                }
                pos = r.next_pos;
            }

            if (digits_len > 0) {
                try buf.append(allocator, '^');
                if (has_minus) try buf.append(allocator, '-');
                try buf.appendSlice(allocator, digits_buf[0..digits_len]);
            } else if (has_minus) {
                try buf.append(allocator, '-');
            }
            i = pos;
        } else {
            try buf.append(allocator, input[i]);
            i += 1;
        }
    }
    return buf.toOwnedSlice(allocator);
}

// ═══════════════════════════════════════════════════
// SYNTAXE NATIVE → S-EXPRESSION
// "2 + 3 * x^2" → "(+ 2 (* 3 (^ x 2)))"
// Appeler normalizeUnicodePowers AVANT si nécessaire.
// ═══════════════════════════════════════════════════

pub const NativeError = error{ InvalidSyntax, OutOfMemory };

const TokKind = enum { num, ident, str, op, lparen, rparen, comma, eof };
const Tok = struct { kind: TokKind, text: []const u8 };

const Lexer = struct {
    src: []const u8,
    pos: usize = 0,

    fn next(self: *Lexer) NativeError!Tok {
        while (self.pos < self.src.len and std.ascii.isWhitespace(self.src[self.pos])) self.pos += 1;
        if (self.pos >= self.src.len) return .{ .kind = .eof, .text = "" };
        const c = self.src[self.pos];

        if (std.ascii.isDigit(c)) {
            const start = self.pos;
            // Hex : 0x... ou 0X... — lire tous les hex digits dans le meme token
            if (c == '0' and self.pos + 1 < self.src.len
                and (self.src[self.pos + 1] == 'x' or self.src[self.pos + 1] == 'X')) {
                self.pos += 2;
                while (self.pos < self.src.len and std.ascii.isHex(self.src[self.pos]))
                    self.pos += 1;
                return .{ .kind = .num, .text = self.src[start..self.pos] };
            }
            while (self.pos < self.src.len and (std.ascii.isDigit(self.src[self.pos]) or self.src[self.pos] == '.'))
                self.pos += 1;
            return .{ .kind = .num, .text = self.src[start..self.pos] };
        }

        if (std.ascii.isAlphabetic(c) or c == '_' or c == '?') {
            const start = self.pos;
            while (self.pos < self.src.len and (std.ascii.isAlphanumeric(self.src[self.pos]) or self.src[self.pos] == '_' or self.src[self.pos] == '?'))
                self.pos += 1;
            // BUG FIX (Bug B) : autoriser les noms qualifies (R.Ok, M.f, ...)
            // dans le lexer. Sans cela nativeToSExpr echoue sur '.', tombe
            // dans le fallback de parseSExpr qui boucle jusqu'au depth
            // limit -> expression entiere remplacee par sym(chaine brute).
            while (self.pos + 1 < self.src.len and self.src[self.pos] == '.' and
                   (std.ascii.isAlphabetic(self.src[self.pos + 1]) or self.src[self.pos + 1] == '_'))
            {
                self.pos += 1;
                while (self.pos < self.src.len and (std.ascii.isAlphanumeric(self.src[self.pos]) or self.src[self.pos] == '_' or self.src[self.pos] == '?'))
                    self.pos += 1;
            }
            return .{ .kind = .ident, .text = self.src[start..self.pos] };
        }

        if (c == '"') {
            const start = self.pos;
            self.pos += 1;
            // G.40 : skip les chars échappés (\\"). Sans ça, la string
            // "a\\"b" est splittée et le check littéral ne matche jamais.
            while (self.pos < self.src.len) {
                if (self.src[self.pos] == '\\') {
                    self.pos += 2;
                    continue;
                }
                if (self.src[self.pos] == '"') break;
                self.pos += 1;
            }
            if (self.pos >= self.src.len) return error.InvalidSyntax;
            self.pos += 1;
            return .{ .kind = .str, .text = self.src[start..self.pos] };
        }
        if (c == '(') {
            self.pos += 1;
            return .{ .kind = .lparen, .text = "(" };
        }
        if (c == ')') {
            self.pos += 1;
            return .{ .kind = .rparen, .text = ")" };
        }
        if (c == ',') {
            self.pos += 1;
            return .{ .kind = .comma, .text = "," };
        }

        // Opérateurs 3 chars
        if (self.pos + 2 < self.src.len) {
            const three = self.src[self.pos .. self.pos + 3];
            if (std.mem.eql(u8, three, ">>>")) {
                self.pos += 3;
                return .{ .kind = .op, .text = three };
            }
        }

        // Opérateurs 2 chars
        if (self.pos + 1 < self.src.len) {
            const two = self.src[self.pos .. self.pos + 2];
            const two_ops = [_][]const u8{ "==", "!=", "<=", ">=", "&&", "||", "->" };
            for (two_ops) |o| {
                if (std.mem.eql(u8, two, o)) {
                    self.pos += 2;
                    return .{ .kind = .op, .text = two };
                }
            }
        }
        // Opérateurs 1 char
        const one_ops = "+-*/%^<>!=";
        if (std.mem.indexOfScalar(u8, one_ops, c) != null) {
            const t = self.src[self.pos .. self.pos + 1];
            self.pos += 1;
            return .{ .kind = .op, .text = t };
        }
        return error.InvalidSyntax;
    }

    fn peek(self: *Lexer) NativeError!Tok {
        const saved = self.pos;
        defer self.pos = saved;
        return self.next();
    }
};

const NativeParser = struct {
    lex: *Lexer,
    allocator: Allocator,

    fn eq(a: []const u8, b: []const u8) bool {
        return std.mem.eql(u8, a, b);
    }

    fn prec(op: []const u8) u8 {
        if (eq(op, ">>>")) return 0xFE;
        if (eq(op, "||") or eq(op, "or")) return 1;
        if (eq(op, "&&") or eq(op, "and")) return 2;
        if (eq(op, "==") or eq(op, "=") or eq(op, "!=")) return 3;
        if (eq(op, "<") or eq(op, ">") or eq(op, "<=") or eq(op, ">=")) return 4;
        if (eq(op, "+") or eq(op, "-")) return 5;
        if (eq(op, "*") or eq(op, "/") or eq(op, "%")) return 6;
        if (eq(op, "^")) return 8;
        return 0;
    }

    /// Pratt parser : précédence minimale min_prec.
    fn parseExpr(self: *NativeParser, min_prec: u8) NativeError![]u8 {
        var lhs = try self.parseUnary();
        while (true) {
            const t = try self.lex.peek();
            var op_text: []const u8 = undefined;
            var p: u8 = 0;
            switch (t.kind) {
                .op => {
                    op_text = t.text;
                    p = prec(t.text);
                    if (p == 0 or p < min_prec) break;
                },
                .ident => {
                    if (eq(t.text, "and")) {
                        op_text = "&&";
                        p = 2;
                    } else if (eq(t.text, "or")) {
                        op_text = "||";
                        p = 1;
                    } else break;
                    if (p < min_prec) break;
                },
                else => break,
            }
            _ = try self.lex.next(); // consommer l'opérateur
            // ^ right-assoc : min = p ; les autres : min = p+1
            const next_min: u8 = if (eq(op_text, "^")) p else p + 1;
            const rhs = try self.parseExpr(next_min);
            const sym = if (eq(op_text, "&&")) "and"
                else if (eq(op_text, "||")) "or"
                else if (eq(op_text, "==")) "="
                else op_text;
            lhs = try std.fmt.allocPrint(self.allocator, "({s} {s} {s})", .{ sym, lhs, rhs });
        }
        return lhs;
    }

    fn parseUnary(self: *NativeParser) NativeError![]u8 {
        const t = try self.lex.peek();
        // Prefix dispatch : if/let/lambda au niveau expression, pas atome.
        // Casse le cycle parse_atom -> parse_if -> parse_add -> ... -> parse_atom
        // (voir docs/spec/_cascade_if_bug.md, pattern 3).
        if (t.kind == .ident) {
            if (eq(t.text, "if")) {
                _ = try self.lex.next();
                return self.parseIfExpr();
            }
            if (eq(t.text, "let")) {
                _ = try self.lex.next();
                return self.parseLetExpr();
            }
            if (eq(t.text, "lambda")) {
                _ = try self.lex.next();
                return self.parseLambdaExpr();
            }
        }
        if (t.kind == .op and eq(t.text, "-")) {
            _ = try self.lex.next();
            // Nombre négatif direct : -5
            const nxt = try self.lex.peek();
            if (nxt.kind == .num) {
                _ = try self.lex.next();
                return std.fmt.allocPrint(self.allocator, "-{s}", .{nxt.text});
            }
            const operand = try self.parseUnary();
            return std.fmt.allocPrint(self.allocator, "(- 0 {s})", .{operand});
        }
        if ((t.kind == .op and eq(t.text, "!")) or (t.kind == .ident and eq(t.text, "not"))) {
            _ = try self.lex.next();
            const operand = try self.parseUnary();
            return std.fmt.allocPrint(self.allocator, "(! {s})", .{operand});
        }
        return self.parsePostfix();
    }

    fn parsePostfix(self: *NativeParser) NativeError![]u8 {
        const base = try self.parsePrimary();

        // Collecte les arguments en position juxtaposée ou parenthésée.
        // f(a, b) c d → (f a b c d)
        var args: std.ArrayListUnmanaged([]const u8) = .{};
        defer {
            for (args.items) |a| self.allocator.free(a);
            args.deinit(self.allocator);
        }

        while (true) {
            const t = try self.lex.peek();
            if (t.kind == .lparen) {
                _ = try self.lex.next(); // (
                const first = try self.lex.peek();
                if (first.kind == .rparen) {
                    _ = try self.lex.next();
                    continue;
                }
                // HEAVEN:POSTFIX_PREFIX_PAREN — si le premier token
                // interieur est un prefix-op (`.op` ou ident-op connu),
                // ce `(` ouvre une forme prefixe `(- n 1)` (pas une
                // liste d'arguments). On delegue a parsePrimary-like
                // logique pour produire un seul argument.
                const is_prefix_inner = (first.kind == .op) or
                    (first.kind == .ident and
                     (eq(first.text, "eq") or eq(first.text, "neq") or
                      eq(first.text, "lt") or eq(first.text, "gt") or
                      eq(first.text, "le") or eq(first.text, "ge") or
                      eq(first.text, "add") or eq(first.text, "sub") or
                      eq(first.text, "mul") or eq(first.text, "div") or
                      eq(first.text, "mod") or eq(first.text, "and") or
                      eq(first.text, "or")  or eq(first.text, "not")));
                if (is_prefix_inner) {
                    _ = try self.lex.next(); // consomme l'operateur
                    const op_text = first.text;
                    var inner_args = std.ArrayListUnmanaged([]const u8){};
                    defer {
                        for (inner_args.items) |a| self.allocator.free(a);
                        inner_args.deinit(self.allocator);
                    }
                    while (true) {
                        const t2 = try self.lex.peek();
                        if (t2.kind == .rparen or t2.kind == .eof) break;
                        const a = try self.parsePrimary();
                        try inner_args.append(self.allocator, a);
                    }
                    const close = try self.lex.next();
                    if (close.kind != .rparen) return error.InvalidSyntax;
                    var ibuf: std.ArrayListUnmanaged(u8) = .{};
                    defer ibuf.deinit(self.allocator);
                    try ibuf.append(self.allocator, '(');
                    try ibuf.appendSlice(self.allocator, op_text);
                    for (inner_args.items) |a| {
                        try ibuf.append(self.allocator, ' ');
                        try ibuf.appendSlice(self.allocator, a);
                    }
                    try ibuf.append(self.allocator, ')');
                    const single = try ibuf.toOwnedSlice(self.allocator);
                    try args.append(self.allocator, single);
                    continue;
                }
                while (true) {
                    const arg = try self.parseExpr(0);
                    try args.append(self.allocator, arg);
                    const sep = try self.lex.next();
                    if (sep.kind == .comma) continue;
                    if (sep.kind == .rparen) break;
                    return error.InvalidSyntax;
                }
            } else if (t.kind == .ident or t.kind == .num or t.kind == .str) {
                // Mots-cles qui terminent une application : `then`,
                // `else`, `in` ne sont jamais des arguments juxtaposes.
                if (t.kind == .ident and
                    (eq(t.text, "then") or eq(t.text, "else") or eq(t.text, "in") or
                     eq(t.text, "and") or eq(t.text, "or")))
                {
                    // Logical infix keywords belong to parseExpr's Pratt
                    // loop, never to juxtaposed function arguments.
                    break;
                }
                const arg = try self.parsePrimary();
                try args.append(self.allocator, arg);
            } else {
                break;
            }
        }

        if (args.items.len == 0) return base;

        var buf: std.ArrayListUnmanaged(u8) = .{};
        defer buf.deinit(self.allocator);
        try buf.append(self.allocator, '(');
        try buf.appendSlice(self.allocator, base);
        for (args.items) |a| {
            try buf.append(self.allocator, ' ');
            try buf.appendSlice(self.allocator, a);
        }
        try buf.append(self.allocator, ')');
        return try buf.toOwnedSlice(self.allocator);
    }

    /// `lambda x body` -> `(lambda x body)`.
    fn parseLambdaExpr(self: *NativeParser) NativeError![]u8 {
        const name_tok = try self.lex.next();
        if (name_tok.kind != .ident) return error.InvalidSyntax;
        // Accepter `->` optionnel (style Haskell/ML, utilisé dans le livre).
        const maybe_arrow = try self.lex.peek();
        if (maybe_arrow.kind == .op and eq(maybe_arrow.text, "->")) {
            _ = try self.lex.next();
        }
        const body = try self.parseExpr(0);
        return std.fmt.allocPrint(self.allocator, "(lambda {s} {s})", .{ name_tok.text, body });
    }

    /// `let x = v in body` -> `((lambda x body) v)`.
    /// `let linear|erased|many x = v in body` -> `(let-<kw> x v body)`
    /// (forme S-expr QTT reconnue par ExprParser.parseSExpr, qui applique
    /// les verifications d'usage). Un identifiant nomme `many`/`linear`/
    /// `erased` suivi directement de `=` reste un nom de variable ordinaire.
    fn parseLetExpr(self: *NativeParser) NativeError![]u8 {
        const first_tok = try self.lex.next();
        if (first_tok.kind != .ident) return error.InvalidSyntax;
        var name = first_tok.text;
        var qtt: ?[]const u8 = null;
        var next_tok = try self.lex.next();
        const is_qtt_kw = eq(first_tok.text, "linear") or
            eq(first_tok.text, "erased") or
            eq(first_tok.text, "many");
        if (is_qtt_kw and next_tok.kind == .ident) {
            qtt = first_tok.text;
            name = next_tok.text;
            next_tok = try self.lex.next();
        }
        if (next_tok.kind != .op or !eq(next_tok.text, "=")) return error.InvalidSyntax;
        const val = try self.parseExpr(0);
        const in_tok = try self.lex.next();
        if (in_tok.kind != .ident or !eq(in_tok.text, "in")) return error.InvalidSyntax;
        const body = try self.parseExpr(0);
        if (qtt) |kw| {
            return std.fmt.allocPrint(self.allocator, "(let-{s} {s} {s} {s})", .{ kw, name, val, body });
        }
        return std.fmt.allocPrint(self.allocator, "((lambda {s} {s}) {s})", .{ name, body, val });
    }

    /// `if cond then a else b` -> `(if cond a b)`.
    fn parseIfExpr(self: *NativeParser) NativeError![]u8 {
        const cond = try self.parseExpr(0);
        const then_tok = try self.lex.next();
        if (then_tok.kind != .ident or !eq(then_tok.text, "then")) return error.InvalidSyntax;
        const then_branch = try self.parseExpr(0);
        const else_tok = try self.lex.next();
        if (else_tok.kind != .ident or !eq(else_tok.text, "else")) return error.InvalidSyntax;
        const else_branch = try self.parseExpr(0);
        return std.fmt.allocPrint(self.allocator, "(if {s} {s} {s})", .{ cond, then_branch, else_branch });
    }

    fn parsePrimary(self: *NativeParser) NativeError![]u8 {
        const t = try self.lex.next();
        switch (t.kind) {
            .num, .str => return self.allocator.dupe(u8, t.text),
            .ident => {
                // if/let/lambda sont dispatches au niveau parseUnary
                // (prefix expression). Les garder ici recree le cycle
                // parse_atom -> parse_if -> parse_add -> ... -> parse_atom.
                return self.allocator.dupe(u8, t.text);
            },
            .lparen => {
                // Forme prefixe `(op arg1 arg2 ...)` : si le prochain
                // token est un operateur (symbole .op ou mot-cle .ident
                // d'operateur connu), on construit `(op arg1 arg2 ...)`.
                const next = try self.lex.peek();
                if (next.kind == .rparen) {
                    _ = try self.lex.next();
                    return try self.allocator.dupe(u8, "unit");
                }
                // HEAVEN:IF_SEXPR_FIX — `(if ...)` : deux formes.
                // (a) S-expr pur : (if c a b)       -- pas de `then`.
                // (b) keyword-in-parens : (if c then a else b).
                // Detection : apres avoir parse cond, peek est `then` ?
                // Appeler parsePrimary (pas parseExpr) sur chaque arg
                // pour eviter que `c` colle `a b` ensemble.
                if (next.kind == .ident and eq(next.text, "if")) {
                    _ = try self.lex.next(); // consomme 'if'
                    const if_cond = try self.parsePrimary();
                    const after_cond = try self.lex.peek();
                    var if_then: []const u8 = undefined;
                    var if_else: []const u8 = undefined;
                    if (after_cond.kind == .ident and eq(after_cond.text, "then")) {
                        _ = try self.lex.next(); // consomme 'then'
                        if_then = try self.parsePrimary();
                        const else_tok = try self.lex.next();
                        if (else_tok.kind != .ident or !eq(else_tok.text, "else"))
                            return error.InvalidSyntax;
                        if_else = try self.parsePrimary();
                    } else {
                        if_then = try self.parsePrimary();
                        if_else = try self.parsePrimary();
                    }
                    const if_close = try self.lex.next();
                    if (if_close.kind != .rparen) return error.InvalidSyntax;
                    return std.fmt.allocPrint(
                        self.allocator,
                        "(if {s} {s} {s})",
                        .{ if_cond, if_then, if_else },
                    );
                }
                const is_prefix_op = (next.kind == .op) or
                    (next.kind == .ident and
                     (eq(next.text, "eq") or eq(next.text, "neq") or
                      eq(next.text, "lt") or eq(next.text, "gt") or
                      eq(next.text, "le") or eq(next.text, "ge") or
                      eq(next.text, "add") or eq(next.text, "sub") or
                      eq(next.text, "mul") or eq(next.text, "div") or
                      eq(next.text, "mod") or eq(next.text, "and") or
                      eq(next.text, "or")  or eq(next.text, "not")));
                if (is_prefix_op) {
                    _ = try self.lex.next(); // consomme l'operateur
                    const op_text = next.text;
                    var args = std.ArrayListUnmanaged([]const u8){};
                    defer {
                        for (args.items) |arg| self.allocator.free(arg);
                        args.deinit(self.allocator);
                    }
                    while (true) {
                        const t2 = try self.lex.peek();
                        if (t2.kind == .rparen or t2.kind == .eof) break;
                        const arg = try self.parsePrimary();
                        try args.append(self.allocator, arg);
                    }
                    const close = try self.lex.next();
                    if (close.kind != .rparen) return error.InvalidSyntax;
                    var buf: std.ArrayListUnmanaged(u8) = .{};
                    defer buf.deinit(self.allocator);
                    try buf.append(self.allocator, '(');
                    try buf.appendSlice(self.allocator, op_text);
                    for (args.items) |arg| {
                        try buf.append(self.allocator, ' ');
                        try buf.appendSlice(self.allocator, arg);
                    }
                    try buf.append(self.allocator, ')');
                    return try buf.toOwnedSlice(self.allocator);
                }
                const inner = try self.parseExpr(0);
                const close = try self.lex.next();
                if (close.kind != .rparen) return error.InvalidSyntax;
                return inner;
            },
            else => return error.InvalidSyntax,
        }
    }
};

/// Convertit la syntaxe native en S-expression (chaîne).
pub fn nativeToSExpr(input: []const u8, allocator: std.mem.Allocator) NativeError![]const u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var lex = Lexer{ .src = input };
    var p = NativeParser{ .lex = &lex, .allocator = a };

    const result = try p.parseExpr(0);
    const t = try lex.next();
    if (t.kind != .eof) return error.InvalidSyntax; // tokens en trop
    return allocator.dupe(u8, result); // copie hors de l'arène
}

/// Saturating addition for usage counts. maxInt is the conservative
/// "unknown/unsupported shape" sentinel and must never wrap to zero.
fn addUsageCounts(a: usize, b: usize) usize {
    const unknown = std.math.maxInt(usize);
    if (a == unknown or b == unknown or b > unknown - a) return unknown;
    return a + b;
}

pub const UsageRange = struct {
    min: usize = 0,
    max: usize = 0,

    pub const ZERO: UsageRange = .{ .min = 0, .max = 0 };

    fn sequential(a: UsageRange, b: UsageRange) error{UsageCountOverflow}!UsageRange {
        const min_sum = @addWithOverflow(a.min, b.min);
        const max_sum = @addWithOverflow(a.max, b.max);
        if (min_sum[1] != 0 or max_sum[1] != 0) return error.UsageCountOverflow;
        return .{ .min = min_sum[0], .max = max_sum[0] };
    }

    fn alternative(a: UsageRange, b: UsageRange) UsageRange {
        return .{ .min = @min(a.min, b.min), .max = @max(a.max, b.max) };
    }
};

/// Analyze a variable's syntactic use count without silently undercounting
/// unsupported Core forms. Branches of the primitive `if` are alternatives,
/// while function/argument evaluation is sequential.
///
/// Nested closures that capture the variable and recursive bindings that may
/// capture it are rejected: their dynamic invocation count is not determined
/// by a local syntax walk. This is an analysis primitive, not yet a complete
/// QTT checker.
pub fn analyzeSymbolUsage(store: *const Store, id: Id, name: []const u8) anyerror!UsageRange {
    const node = store.get(id);
    switch (node.tag) {
        .sym => {
            const symbol = store.interner.resolve(node.payload);
            return if (std.mem.eql(u8, symbol, name))
                .{ .min = 1, .max = 1 }
            else
                UsageRange.ZERO;
        },
        .lit, .true, .false, .int, .float, .string, .unit_lit, .bool_lit, .str_legacy => return UsageRange.ZERO,
        .apply => {
            const args = store.applyArgs(node);
            const fn_node = store.get(node.payload);
            if (fn_node.tag == .sym) {
                const constructor = store.interner.resolve(fn_node.payload);
                if (std.mem.eql(u8, constructor, "if")) {
                    if (args.len != 3) return error.MalformedConditional;
                    const condition = try analyzeSymbolUsage(store, args[0], name);
                    const left = try analyzeSymbolUsage(store, args[1], name);
                    const right = try analyzeSymbolUsage(store, args[2], name);
                    return try UsageRange.sequential(condition, UsageRange.alternative(left, right));
                }
                if (std.mem.eql(u8, constructor, "match") or
                    std.mem.eql(u8, constructor, "case") or
                    std.mem.eql(u8, constructor, "and") or
                    std.mem.eql(u8, constructor, "or") or
                    std.mem.eql(u8, constructor, "&&") or
                    std.mem.eql(u8, constructor, "||"))
                    return error.UnsupportedControlFlow;

                const is_qpi = std.mem.eql(u8, constructor, "QPi");
                const is_dependent_binder = is_qpi or
                    std.mem.eql(u8, constructor, "Pi") or
                    std.mem.eql(u8, constructor, "Sigma");
                if (is_dependent_binder) {
                    if ((is_qpi and args.len != 3) or (!is_qpi and args.len != 2))
                        return error.MalformedDependentBinder;
                    const binder_index: usize = if (is_qpi) 1 else 0;
                    const codomain_index: usize = if (is_qpi) 2 else 1;
                    const binder = store.get(args[binder_index]);
                    if (binder.tag != .bind) return error.MalformedDependentBinder;
                    const binder_children = store.spanSliceConst(binder.span_a);
                    if (binder_children.len != 2) return error.MalformedDependentBinder;
                    const domain_usage = try analyzeSymbolUsage(store, binder_children[0], name);
                    const binder_name = store.interner.resolve(binder.payload);
                    if (std.mem.eql(u8, binder_name, name)) return domain_usage;
                    const codomain_usage = try analyzeSymbolUsage(store, args[codomain_index], name);
                    return try UsageRange.sequential(domain_usage, codomain_usage);
                }
            }

            var total = try analyzeSymbolUsage(store, node.payload, name);
            for (args) |arg| {
                total = try UsageRange.sequential(total, try analyzeSymbolUsage(store, arg, name));
            }
            return total;
        },
        .lambda => {
            const binder = store.interner.resolve(node.payload);
            if (std.mem.eql(u8, binder, name)) return UsageRange.ZERO;
            var body_usage = UsageRange.ZERO;
            for (store.spanSliceConst(node.span_a)) |child| {
                body_usage = try UsageRange.sequential(body_usage, try analyzeSymbolUsage(store, child, name));
            }
            if (body_usage.max == 0) return UsageRange.ZERO;
            return error.UnsupportedClosureCapture;
        },
        .bind, .let => {
            const children = store.spanSliceConst(node.span_a);
            if (children.len != 2) return error.MalformedBinding;
            const value_usage = try analyzeSymbolUsage(store, children[0], name);
            const binder = store.interner.resolve(node.payload);
            if (std.mem.eql(u8, binder, name)) return value_usage;
            return try UsageRange.sequential(value_usage, try analyzeSymbolUsage(store, children[1], name));
        },
        .letrec => {
            const binder = store.interner.resolve(node.payload);
            if (std.mem.eql(u8, binder, name)) return UsageRange.ZERO;
            const children = store.spanSliceConst(node.span_a);
            if (children.len != 2) return error.MalformedBinding;
            const value_usage = try analyzeSymbolUsage(store, children[0], name);
            const body_usage = try analyzeSymbolUsage(store, children[1], name);
            if (value_usage.max == 0 and body_usage.max == 0) return UsageRange.ZERO;
            return error.UnsupportedRecursiveCapture;
        },
        .relation => return error.UnsupportedUsageForm,
        else => return error.UnsupportedUsageForm,
    }
}

/// Check only the quantities whose usage semantics are currently explicit.
/// The distinct `linear` and `erased` tags are intentionally not identified
/// with `one` and `zero` until their separate rules are specified.
pub fn validateSymbolQuantity(store: *const Store, id: Id, name: []const u8, quantity: Quantity) anyerror!UsageRange {
    const usage = try analyzeSymbolUsage(store, id, name);
    switch (quantity) {
        .zero => if (usage.max != 0) return error.QuantityViolation,
        .one => if (usage.min != 1 or usage.max != 1) return error.QuantityViolation,
        .omega => {},
        .linear, .erased => return error.UnsupportedQuantitySemantics,
    }
    return usage;
}

/// Counts free occurrences of `name` in the primitive Core subset.
/// Unsupported/unlowered tags return maxInt(usize), a fail-closed sentinel:
/// QTT callers comparing the count with 0 or 1 will reject instead of
/// silently accepting a term whose usages were not traversed.
pub fn countSymUses(store: *const Store, id: Id, name: []const u8) usize {
    if (id >= store.len()) return std.math.maxInt(usize);
    const node = store.get(id);
    switch (node.tag) {
        .sym => {
            const n = store.interner.resolve(node.payload);
            return if (std.mem.eql(u8, n, name)) 1 else 0;
        },
        .lit => return 0,
        .apply => {
            const head = store.get(node.payload);
            if (head.tag == .sym) {
                const constructor = store.interner.resolve(head.payload);
                const is_qpi = std.mem.eql(u8, constructor, "QPi");
                const is_dependent_binder = is_qpi or
                    std.mem.eql(u8, constructor, "Pi") or
                    std.mem.eql(u8, constructor, "Sigma");
                if (is_dependent_binder) {
                    // Apply nodes store the callee in span_a[0]; use the
                    // canonical accessor so binder arity excludes that header.
                    const args = store.applyArgs(node);
                    if ((is_qpi and args.len != 3) or (!is_qpi and args.len != 2))
                        return std.math.maxInt(usize);
                    const binder_index: usize = if (is_qpi) 1 else 0;
                    const codomain_index: usize = if (is_qpi) 2 else 1;
                    if (is_qpi) {
                        const quantity_node = store.get(args[0]);
                        if (quantity_node.tag != .sym) return std.math.maxInt(usize);
                        const quantity_name = store.interner.resolve(quantity_node.payload);
                        const valid_quantity = std.mem.eql(u8, quantity_name, "Q0") or
                            std.mem.eql(u8, quantity_name, "Q1") or
                            std.mem.eql(u8, quantity_name, "Qomega") or
                            std.mem.eql(u8, quantity_name, "Qlinear") or
                            std.mem.eql(u8, quantity_name, "Qerased");
                        if (!valid_quantity) return std.math.maxInt(usize);
                    }
                    const binder = store.get(args[binder_index]);
                    if (binder.tag != .bind) return std.math.maxInt(usize);
                    const binder_children = store.spanSliceConst(binder.span_a);
                    if (binder_children.len != 2) return std.math.maxInt(usize);

                    // The binder's domain is outside its scope; its name
                    // shadows only the codomain. QPi's quantity is metadata.
                    var total = countSymUses(store, binder_children[0], name);
                    const bound = store.interner.resolve(binder.payload);
                    if (!std.mem.eql(u8, bound, name)) {
                        total = addUsageCounts(
                            total,
                            countSymUses(store, args[codomain_index], name),
                        );
                    }
                    return total;
                }
            }
            var total = countSymUses(store, node.payload, name);
            for (store.spanSliceConst(node.span_a)) |child| {
                total = addUsageCounts(total, countSymUses(store, child, name));
            }
            return total;
        },
        .lambda => {
            const children = store.spanSliceConst(node.span_a);
            if (children.len != 1) return std.math.maxInt(usize);
            const bound = store.interner.resolve(node.payload);
            if (std.mem.eql(u8, bound, name)) return 0;
            var total: usize = 0;
            for (children) |child| {
                total = addUsageCounts(total, countSymUses(store, child, name));
            }
            // A free occurrence inside a nested closure is a capture. Its
            // dynamic use count depends on closure multiplicity and invocation,
            // which this syntax-local traversal cannot establish. Reject it
            // instead of treating one captured occurrence as one resource use.
            return if (total == 0) 0 else std.math.maxInt(usize);
        },
        .bind => {
            const children = store.spanSliceConst(node.span_a);
            if (children.len != 2) return std.math.maxInt(usize);
            var total = countSymUses(store, children[0], name);
            const bound = store.interner.resolve(node.payload);
            if (!std.mem.eql(u8, bound, name)) {
                for (children[1..]) |child| {
                    total = addUsageCounts(total, countSymUses(store, child, name));
                }
            }
            return total;
        },
        .relation => {
            var total: usize = 0;
            for (store.spanSliceConst(node.span_a)) |child| {
                total = addUsageCounts(total, countSymUses(store, child, name));
            }
            for (store.spanSliceConst(node.span_b)) |child| {
                total = addUsageCounts(total, countSymUses(store, child, name));
            }
            return total;
        },
        else => return std.math.maxInt(usize),
    }
}

test "native parser — precedence and associativity" {
    const cases = .{
        .{ "2 + 3 * x^2", "(+ 2 (* 3 (^ x 2)))" },
        .{ "a - b - c", "(- (- a b) c)" },
        .{ "a ^ b ^ c", "(^ a (^ b c))" },
        .{ "(a + b) * c", "(* (+ a b) c)" },
        .{ "x == 0 && y != 1", "(and (= x 0) (!= y 1))" },
    };

    inline for (cases) |case| {
        const result = try nativeToSExpr(case[0], std.testing.allocator);
        defer std.testing.allocator.free(result);
        try std.testing.expectEqualStrings(case[1], result);
    }
}

test "native parser — application and unary expressions" {
    const cases = .{
        .{ "f x + y", "(+ (f x) y)" },
        .{ "f (x + y)", "(f (+ x y))" },
        .{ "f(x, y)", "(f x y)" },
        .{ "-x", "(- 0 x)" },
        .{ "-5", "-5" },
        .{ "!ready", "(! ready)" },
    };

    inline for (cases) |case| {
        const result = try nativeToSExpr(case[0], std.testing.allocator);
        defer std.testing.allocator.free(result);
        try std.testing.expectEqualStrings(case[1], result);
    }
}

test "native parser — lambda let and if expressions" {
    const cases = .{
        .{ "lambda x -> x + 1", "(lambda x (+ x 1))" },
        .{ "lambda x x * 2", "(lambda x (* x 2))" },
        .{ "let x = 1 in x + 2", "((lambda x (+ x 2)) 1)" },
        .{ "if x == 0 then 1 else 2", "(if (= x 0) 1 2)" },
        .{ "if ready then left + 1 else right * 2", "(if ready (+ left 1) (* right 2))" },
    };

    inline for (cases) |case| {
        const result = try nativeToSExpr(case[0], std.testing.allocator);
        defer std.testing.allocator.free(result);
        try std.testing.expectEqualStrings(case[1], result);
    }
}

test "native parser — rejects malformed syntax and trailing tokens" {
    const cases = .{
        "",
        "1 +",
        "(x + 1",
        "if x then 1",
        "let = 1 in x",
        "x )",
        "x @",
    };

    inline for (cases) |source| {
        try std.testing.expectError(
            error.InvalidSyntax,
            nativeToSExpr(source, std.testing.allocator),
        );
    }
}

test "applyArgs — skip func dans span_a[0]" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const plus = try store.sym("+");
    const a = try store.int(1);
    const b = try store.int(2);
    const applied = try store.apply(plus, &.{ a, b });

    const args = store.applyArgs(store.get(applied));
    try std.testing.expectEqual(@as(usize, 2), args.len);
    try std.testing.expectEqual(a, args[0]);
    try std.testing.expectEqual(b, args[1]);
}

test "applyArgs — noeud non-apply : retourne span_a entier" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const body = try store.sym("y");
    const lam = try store.lambda(&.{"x"}, body);

    const args = store.applyArgs(store.get(lam));
    // lambda : span_a = [body], pas de func en tête
    try std.testing.expectEqual(@as(usize, 1), args.len);
    try std.testing.expectEqual(body, args[0]);
}

test "Store.apply — snapshot protège les arguments issus du pool" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const f = try store.sym("f");
    const a = try store.int(10);
    const b = try store.int(20);
    const source = try store.apply(f, &.{ a, b });

    store.pool.shrinkAndFree(store.allocator, store.pool.items.len);
    const source_args = store.applyArgs(store.get(source));
    const copied = try store.apply(f, source_args);

    const copied_args = store.applyArgs(store.get(copied));
    try std.testing.expectEqual(@as(usize, 2), copied_args.len);
    try std.testing.expectEqual(a, copied_args[0]);
    try std.testing.expectEqual(b, copied_args[1]);
}

test "Store.apply — snapshot heap au-delà de huit arguments" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const f = try store.sym("f");
    var values: [9]Id = undefined;
    for (&values, 0..) |*value, i| {
        value.* = try store.int(@intCast(i + 1));
    }

    const applied = try store.apply(f, &values);
    const result = store.applyArgs(store.get(applied));

    try std.testing.expectEqual(values.len, result.len);
    for (values, result) |expected, actual| {
        try std.testing.expectEqual(expected, actual);
    }
}

test "Store.apply — snapshot heap protège un alias pool de plus de huit arguments" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const f = try store.sym("f");
    var values: [9]Id = undefined;
    for (&values, 0..) |*value, i| {
        value.* = try store.int(@intCast(i + 1));
    }

    const source = try store.apply(f, &values);
    store.pool.shrinkAndFree(store.allocator, store.pool.items.len);

    const source_args = store.applyArgs(store.get(source));
    const copied = try store.apply(f, source_args);
    const copied_args = store.applyArgs(store.get(copied));

    try std.testing.expectEqual(values.len, copied_args.len);
    for (values, copied_args) |expected, actual| {
        try std.testing.expectEqual(expected, actual);
    }
}

test "formatInfix — preserve right-nested subtraction" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const x = try store.sym("x");
    const y = try store.sym("y");
    const z = try store.sym("z");

    const inner = try store.binop("-", y, z);
    const expr = try store.binop("-", x, inner);

    const formatted = try store.formatInfix(expr, std.testing.allocator);
    defer std.testing.allocator.free(formatted);

    try std.testing.expectEqualStrings("x - (y - z)", formatted);
}

test "formatInfix — preserve equality and logical precedence" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const x = try store.sym("x");
    const y = try store.sym("y");
    const z = try store.sym("z");

    const inner = try store.binop("||", y, z);
    const expr = try store.binop("=", x, inner);

    const formatted = try store.formatInfix(expr, std.testing.allocator);
    defer std.testing.allocator.free(formatted);

    try std.testing.expectEqualStrings("x = (y || z)", formatted);
}

test "core invariant — lowered expression contains only six primitives" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const x = try store.sym("x");
    const zero = try store.int(0);

    const expr = try store.binop("+", x, zero);

    const lowered = try store.lowerRec(expr);

    try store.assertCoreExpr(lowered);

    try std.testing.expect(
        store.get(lowered).tag.isPrimitive(),
    );
}

test "core structural hash distinguishes bind names" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);

    const a = try store.bind("x", one);
    const b = try store.bind("y", one);

    try std.testing.expect(!structuralEql(&store, a, b));
    try std.testing.expect(nodeHash(&store, a) != nodeHash(&store, b));
}

test "core structural hash distinguishes lambda parameters" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const body = try store.int(1);

    const a = try store.lambda(&.{"x"}, body);
    const b = try store.lambda(&.{"y"}, body);

    try std.testing.expect(!structuralEql(&store, a, b));
    try std.testing.expect(nodeHash(&store, a) != nodeHash(&store, b));
}

test "core structural equality includes relation rhs" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const lhs = try store.int(1);
    const rhs_a = try store.int(2);
    const rhs_b = try store.int(3);

    const a = try store.relation(
        "R",
        &.{lhs},
        &.{rhs_a},
    );

    const b = try store.relation(
        "R",
        &.{lhs},
        &.{rhs_b},
    );

    try std.testing.expect(!structuralEql(&store, a, b));
}

test "core structural equality includes relation head" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const lhs = try store.int(1);
    const rhs = try store.int(2);

    const a = try store.relation(
        "R",
        &.{lhs},
        &.{rhs},
    );

    const b = try store.relation(
        "S",
        &.{lhs},
        &.{rhs},
    );

    try std.testing.expect(!structuralEql(&store, a, b));
}

test "core structural equality ignores source spans" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);

    const a = try store.sym("x");
    const b = try store.sym("x");

    // Different NodeIds but identical semantic symbols.
    try std.testing.expect(a != b);
    try std.testing.expect(structuralEql(&store, a, b));
    try std.testing.expectEqual(
        nodeHash(&store, a),
        nodeHash(&store, b),
    );

    _ = one;
}

test "core structural equality is recursive for apply" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const f1 = try store.sym("f");
    const f2 = try store.sym("f");

    const x1 = try store.int(1);
    const x2 = try store.int(1);

    const a = try store.apply(f1, &.{x1});
    const b = try store.apply(f2, &.{x2});

    try std.testing.expect(structuralEql(&store, a, b));
    try std.testing.expectEqual(
        nodeHash(&store, a),
        nodeHash(&store, b),
    );
}

test "core expressions satisfy structural hash/equality contract" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const f = try store.sym("f");

    const expressions = [_]Id{
        one,
        two,
        f,
        try store.apply(f, &.{one}),
        try store.bind("x", one),
        try store.lambda(&.{"x"}, one),
        try store.relation("R", &.{one}, &.{two}),
    };

    for (expressions) |a| {
        try std.testing.expect(store.isCore(a));

        for (expressions) |b| {
            if (structuralEql(&store, a, b)) {
                try std.testing.expectEqual(
                    nodeHash(&store, a),
                    nodeHash(&store, b),
                );
            }
        }
    }
}

test "lowering is idempotent" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);

    const expr = try store.binop("+", one, two);

    const lowered = try store.lowerRec(expr);
    const lowered_again = try store.lowerRec(lowered);

    try std.testing.expectEqual(lowered, lowered_again);
    try store.assertCoreExpr(lowered);
    try store.assertCoreExpr(lowered_again);
}

test "lowering preserves Core expressions" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);

    const f = try store.sym("f");
    const application = try store.apply(f, &.{one});

    const lowered = try store.lowerRec(application);

    try std.testing.expectEqual(application, lowered);
    try store.assertCoreExpr(lowered);
}

test "StringInterner — identité, déduplication et résolution" {
    var interner = StringInterner.init(std.testing.allocator);
    defer interner.deinit();

    const x0 = try interner.intern("x");
    const x1 = try interner.intern("x");
    const y = try interner.intern("y");

    try std.testing.expectEqual(x0, x1);
    try std.testing.expect(x0 != y);
    try std.testing.expectEqual(@as(?Sym, x0), interner.lookup("x"));
    try std.testing.expectEqual(@as(?Sym, null), interner.lookup("absent"));
    try std.testing.expectEqualStrings("x", interner.resolve(x0));
    try std.testing.expectEqualStrings("y", interner.resolve(y));
    try std.testing.expectEqual(@as(usize, 2), interner.list.items.len);
}

test "StringInterner — resolved slices survive map and pointer-table growth" {
    const allocator = std.testing.allocator;
    var interner = StringInterner.init(allocator);
    defer interner.deinit();

    const stable_id = try interner.intern("stable-interned-payload");
    const stable_slice = interner.resolve(stable_id);

    var i: usize = 0;
    while (i < 4096) : (i += 1) {
        const value = try std.fmt.allocPrint(allocator, "growth-{d}", .{i});
        defer allocator.free(value);
        _ = try interner.intern(value);
    }

    try std.testing.expectEqualStrings("stable-interned-payload", stable_slice);
    try std.testing.expectEqualStrings("stable-interned-payload", interner.resolve(stable_id));
    try std.testing.expectEqual(@as(usize, 4097), interner.list.items.len);
}

test "StringInterner — interning a borrowed substring preserves its source" {
    const allocator = std.testing.allocator;
    var interner = StringInterner.init(allocator);
    defer interner.deinit();

    const source_id = try interner.intern("prefix:payload:suffix");
    const source = interner.resolve(source_id);
    const payload = source["prefix:".len .. source.len - ":suffix".len];
    const payload_id = try interner.intern(payload);

    var i: usize = 0;
    while (i < 512) : (i += 1) {
        const value = try std.fmt.allocPrint(allocator, "alias-growth-{d}", .{i});
        defer allocator.free(value);
        _ = try interner.intern(value);
    }

    try std.testing.expectEqualStrings("prefix:payload:suffix", source);
    try std.testing.expectEqualStrings("payload", interner.resolve(payload_id));
}

test "Store.reserveSpan — refuse une longueur hors capacité sans mutation" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const pool_len_before = store.pool.items.len;
    const too_long = @as(usize, std.math.maxInt(u16)) + 1;

    try std.testing.expectError(
        error.StoreCapacityExceeded,
        store.reserveSpan(too_long),
    );
    try std.testing.expectEqual(pool_len_before, store.pool.items.len);
}

test "Store literals — rollback si addNode échoue" {
    const FailingAllocator = std.testing.FailingAllocator;

    // lit()
    {
        var failing = FailingAllocator.init(std.testing.allocator, .{});
        var store = Store.init(failing.allocator());
        defer store.deinit();

        // Forcer la prochaine croissance de nodes à échouer.
        store.nodes.deinit(store.allocator);
        store.nodes = .{};
        failing.fail_index = failing.alloc_index;

        const lits_before = store.lits.items.len;
        try std.testing.expectError(
            error.OutOfMemory,
            store.lit(.{ .int = 42 }),
        );
        try std.testing.expectEqual(lits_before, store.lits.items.len);
        try std.testing.expect(failing.has_induced_failure);
    }

    // makeLit()
    {
        var failing = FailingAllocator.init(std.testing.allocator, .{});
        var store = Store.init(failing.allocator());
        defer store.deinit();

        store.nodes.deinit(store.allocator);
        store.nodes = .{};
        failing.fail_index = failing.alloc_index;

        const lits_before = store.lits.items.len;
        try std.testing.expectError(
            error.OutOfMemory,
            store.makeLit(.{ .int = 99 }),
        );
        try std.testing.expectEqual(lits_before, store.lits.items.len);
        try std.testing.expect(failing.has_induced_failure);
    }
}

test "bindSym produces a valid bind node" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const s = try store.interner.intern("x");
    const val = try store.int(42);
    const node_id = try store.bindSym(s, val);

    const node = store.get(node_id);
    try std.testing.expectEqual(Tag.bind, node.tag);
    try std.testing.expectEqual(s, node.payload);

    const args = node.span_a.slice(store.pool.items);
    try std.testing.expectEqual(@as(usize, 2), args.len);
    try std.testing.expectEqual(val, args[0]);

    const body_node = store.get(args[1]);
    try std.testing.expectEqual(Tag.lit, body_node.tag);
    try std.testing.expect(store.lits.items[body_node.aux] == .unit);
}

test "bindSymWithBody stores both val and body" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const s = try store.interner.intern("x");
    const val = try store.int(1);
    const body = try store.int(2);
    const node_id = try store.bindSymWithBody(s, val, body);

    const node = store.get(node_id);
    try std.testing.expectEqual(Tag.bind, node.tag);
    try std.testing.expectEqual(s, node.payload);

    const args = node.span_a.slice(store.pool.items);
    try std.testing.expectEqual(@as(usize, 2), args.len);
    try std.testing.expectEqual(val, args[0]);
    try std.testing.expectEqual(body, args[1]);
}

test "countSymUses — compte la valeur avant shadowing" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x = try store.interner.intern("x");

    // bind x = 1 in (bind x = x + 1 in x)
    const outer_value = try store.int(1);
    const outer_x = try store.symId(x);
    const one = try store.int(1);
    const inner_value = try store.binop("+", outer_x, one);
    const inner_body = try store.symId(x);

    const inner = try store.bindSymWithBody(x, inner_value, inner_body);

    // La valeur intérieure référence le x extérieur une fois.
    try std.testing.expectEqual(@as(usize, 1), countSymUses(&store, inner, "x"));

    const outer = try store.bindSymWithBody(x, outer_value, inner);

    // Le binding extérieur masque les occurrences dans son corps.
    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, outer, "x"));
}

test "countSymUses — bind masque le nom du binding" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x = try store.interner.intern("x");
    const y = try store.interner.intern("y");

    // body = (+ (+ y y) x)
    const y1 = try store.symId(y);
    const y2 = try store.symId(y);
    const inner_x = try store.symId(x);
    const body = try store.binop("+", try store.binop("+", y1, y2), inner_x);

    const b = try store.bindSymWithBody(x, try store.int(5), body);

    // "x" est masqué par le bind → 0 occurrence visible
    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, b, "x"));
    // "y" n'est pas masqué → 2 occurrences
    try std.testing.expectEqual(@as(usize, 2), countSymUses(&store, b, "y"));
}

test "countSymUses — shadowing via bind" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x = try store.interner.intern("x");
    const one = try store.int(1);
    const body_inner = try store.symId(x); // sym("x") référence le x interne
    const inner = try store.bindSymWithBody(x, try store.int(2), body_inner);
    const outer = try store.bindSymWithBody(x, one, inner);

    // On cherche "x" à l'extérieur : le nom est masqué par le bind extérieur,
    // donc 0 occurrence visible.
    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, outer, "x"));
}

test "countSymUses — bind n'affecte pas les autres noms" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x = try store.interner.intern("x");
    const y = try store.interner.intern("y");

    // bind("x", [y, (+ y y)]) → deux occurrences de "y"
    const y1 = try store.symId(y);
    const y2 = try store.symId(y);
    const body = try store.binop("+", y1, y2);
    const b = try store.bindSymWithBody(x, try store.int(0), body);

    try std.testing.expectEqual(@as(usize, 2), countSymUses(&store, b, "y"));
    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, b, "x"));
}

test "countSymUses respects dependent QPi binder scope" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const qpi = try store.sym("QPi");
    const qone = try store.sym("Q1");
    const nat = try store.sym("Nat");
    const free_y = try store.sym("y");
    const binder = try store.bind("x", nat);
    const type_term = try store.apply(qpi, &.{ qone, binder, free_y });

    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, type_term, "x"));
    try std.testing.expectEqual(@as(usize, 1), countSymUses(&store, type_term, "y"));

    const pi = try store.sym("Pi");
    const sigma = try store.sym("Sigma");
    const pi_type = try store.apply(pi, &.{ binder, free_y });
    const sigma_type = try store.apply(sigma, &.{ binder, free_y });
    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, pi_type, "x"));
    try std.testing.expectEqual(@as(usize, 1), countSymUses(&store, pi_type, "y"));
    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, sigma_type, "x"));
    try std.testing.expectEqual(@as(usize, 1), countSymUses(&store, sigma_type, "y"));

    const vec = try store.sym("Vec");
    const domain_y = try store.apply(vec, &.{free_y});
    const binder_with_y = try store.bind("x", domain_y);
    const dependent_y = try store.apply(qpi, &.{ qone, binder_with_y, free_y });
    try std.testing.expectEqual(@as(usize, 2), countSymUses(&store, dependent_y, "y"));
}

test "countSymUses rejects malformed dependent binders" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const qpi = try store.sym("QPi");
    const bogus_quantity = try store.sym("unrestricted-ish");
    const nat = try store.sym("Nat");
    const binder = try store.bind("x", nat);
    const codomain = try store.sym("x");
    const malformed_quantity = try store.apply(qpi, &.{ bogus_quantity, binder, codomain });
    try std.testing.expectEqual(std.math.maxInt(usize), countSymUses(&store, malformed_quantity, "x"));

    const malformed_arity = try store.apply(qpi, &.{ bogus_quantity, binder });
    try std.testing.expectEqual(std.math.maxInt(usize), countSymUses(&store, malformed_arity, "x"));
}

test "countSymUses fails closed on unsupported Core tags" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const unknown = try store.hole(0);
    try std.testing.expectEqual(std.math.maxInt(usize), countSymUses(&store, unknown, "x"));
    try std.testing.expectEqual(
        std.math.maxInt(usize),
        countSymUses(&store, @intCast(store.len()), "x"),
    );

    const x = try store.sym("x");
    const wrapped = try store.apply(x, &.{unknown});
    try std.testing.expectEqual(std.math.maxInt(usize), countSymUses(&store, wrapped, "x"));
}

test "countSymUses fails closed on malformed bind and lambda scopes" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const x = try store.interner.intern("x");
    const value = try store.int(1);
    const only_value = try store.singleSpan(value);
    const malformed_bind = try store.addNode(.{
        .tag = .bind,
        .payload = x,
        .aux = 0,
        .span_a = only_value,
        .span_b = Span.EMPTY,
    });
    try std.testing.expectEqual(
        std.math.maxInt(usize),
        countSymUses(&store, malformed_bind, "x"),
    );

    const malformed_lambda = try store.addNode(.{
        .tag = .lambda,
        .payload = x,
        .aux = 0,
        .span_a = Span.EMPTY,
        .span_b = Span.EMPTY,
    });
    try std.testing.expectEqual(
        std.math.maxInt(usize),
        countSymUses(&store, malformed_lambda, "x"),
    );
}

test "countSymUses fails closed on nested closure captures" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const captured_body = try store.sym("x");
    const closure = try store.lambda(&.{"f"}, captured_body);
    try std.testing.expectEqual(std.math.maxInt(usize), countSymUses(&store, closure, "x"));

    const noncapturing = try store.lambda(&.{"f"}, try store.int(1));
    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, noncapturing, "x"));

    const shadowed = try store.lambda(&.{"x"}, try store.sym("x"));
    try std.testing.expectEqual(@as(usize, 0), countSymUses(&store, shadowed, "x"));
}

test "countSymUses saturates instead of wrapping unsupported usage to zero" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const unknown = try store.hole(0);
    const x = try store.sym("x");
    const wrapped = try store.apply(x, &.{ unknown, unknown });
    try std.testing.expectEqual(std.math.maxInt(usize), countSymUses(&store, wrapped, "x"));
}

test "evar — mkEvar crée des payloads uniques" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const e0 = try store.mkEvar();
    const e1 = try store.mkEvar();
    try std.testing.expect(e0 != e1);
    try std.testing.expect(store.isEvar(e0) != null);
    try std.testing.expect(store.isEvar(e1) != null);
    try std.testing.expectEqual(store.isEvar(e0).?, store.isEvar(e0).?);
    try std.testing.expect(store.isEvar(e0).? != store.isEvar(e1).?);
}

test "evar — structuralEql par identité" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const e0 = try store.mkEvar();
    const e1 = try store.mkEvar();

    // e0 == e0
    try std.testing.expect(structuralEql(&store, e0, e0));
    // e0 != e1 (identité, pas structure)
    try std.testing.expect(!structuralEql(&store, e0, e1));

    // evar != un symbole
    const s = try store.sym("x");
    try std.testing.expect(!structuralEql(&store, e0, s));
}

test "evar — isEvar rejette les non-evar" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const s = try store.sym("x");
    try std.testing.expect(store.isEvar(s) == null);

    const i = try store.int(42);
    try std.testing.expect(store.isEvar(i) == null);
}

test "formatInfix — preserve right-associative power" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const pow_op = try store.sym("^");
    const a = try store.sym("a");
    const b = try store.sym("b");
    const c = try store.sym("c");

    const right_nested = try store.apply(pow_op, &.{ a, try store.apply(pow_op, &.{ b, c }) });
    const right_fmt = try store.formatInfix(right_nested, std.testing.allocator);
    defer std.testing.allocator.free(right_fmt);
    try std.testing.expectEqualStrings("a ^ b ^ c", right_fmt);

    const left_nested = try store.apply(pow_op, &.{ try store.apply(pow_op, &.{ a, b }), c });
    const left_fmt = try store.formatInfix(left_nested, std.testing.allocator);
    defer std.testing.allocator.free(left_fmt);
    try std.testing.expectEqualStrings("(a ^ b) ^ c", left_fmt);
}

test "formatInfix — extended grammar binary operators" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const cat_op = try store.sym("++");
    const a = try store.sym("a");
    const b = try store.sym("b");
    const c = try store.sym("c");

    const expr = try store.apply(cat_op, &.{ try store.apply(cat_op, &.{ a, b }), c });
    const fmt = try store.formatInfix(expr, std.testing.allocator);
    defer std.testing.allocator.free(fmt);
    try std.testing.expectEqualStrings("a ++ b ++ c", fmt);
}

test "Store.stats — longueurs, capacités et mémoire des buffers" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const before = store.stats();
    try std.testing.expectEqual(@as(usize, 0), before.nodes_len);
    try std.testing.expectEqual(@as(usize, 0), before.pool_len);
    try std.testing.expectEqual(@as(usize, 0), before.lits_len);
    try std.testing.expectEqual(@as(usize, 0), before.symbols_len);
    try std.testing.expectEqual(@as(usize, 0), before.interner_map_len);
    try std.testing.expectEqual(@as(usize, 0), before.nodes_capacity);
    try std.testing.expectEqual(@as(usize, 0), before.pool_capacity);
    try std.testing.expectEqual(@as(usize, 0), before.lits_capacity);

    _ = try store.int(42);
    _ = try store.sym("heaven");
    _ = try store.sym("heaven");

    const after = store.stats();
    try std.testing.expectEqual(@as(usize, 3), after.nodes_len);
    try std.testing.expectEqual(@as(usize, 1), after.lits_len);
    try std.testing.expectEqual(@as(usize, 1), after.symbols_len);
    try std.testing.expectEqual(@as(usize, 1), after.interner_map_len);
    try std.testing.expectEqual(@as(usize, 6), after.interned_string_bytes);
    try std.testing.expect(after.nodes_capacity >= after.nodes_len);
    try std.testing.expect(after.lits_capacity >= after.lits_len);

    try std.testing.expectEqual(
        after.nodes_len * @sizeOf(Node) +
            after.pool_len * @sizeOf(Id) +
            after.lits_len * @sizeOf(Lit) +
            after.symbols_len * @sizeOf([]const u8) +
            after.function_signatures_len * @sizeOf(FunctionSignature) +
            after.function_params_len * @sizeOf(FunctionParamSignature),
        after.used_buffer_bytes,
    );
    try std.testing.expect(after.reserved_buffer_bytes >= after.used_buffer_bytes);
}


test "Store function signatures preserve optional result quantities" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const result_ty = try store.sym("Result");
    const x_sym = try store.interner.intern("x");
    const params = [_]FunctionParamSignature{.{
        .name = x_sym,
        .quantity = .one,
        .ty = result_ty,
    }};

    try store.setFunctionSignatureWithReturnQuantity("produce", &params, result_ty, .linear);
    const name = store.interner.lookup("produce") orelse return error.MissingSymbol;
    const signature = store.functionSignature(name) orelse return error.MissingSignature;
    try std.testing.expectEqual(Quantity.linear, signature.return_quantity.?);

    try std.testing.expectError(
        error.SignatureConflict,
        store.setFunctionSignature("produce", &params, result_ty),
    );
    try std.testing.expectError(
        error.SignatureConflict,
        store.setFunctionSignatureWithReturnQuantity("produce", &params, result_ty, .omega),
    );
}

test "Store function signatures own parameter metadata and reject conflicts" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const int_ty = try store.sym("Int");
    const x_sym = try store.interner.intern("x");
    const params = [_]FunctionParamSignature{.{
        .name = x_sym,
        .quantity = .linear,
        .ty = int_ty,
    }};

    try store.setFunctionSignature("consume", &params, int_ty);
    const consume_sym = store.interner.lookup("consume") orelse return error.MissingSymbol;
    const signature = store.functionSignature(consume_sym) orelse return error.MissingSignature;
    try std.testing.expectEqual(@as(usize, 1), signature.params.len);
    try std.testing.expectEqual(Quantity.linear, signature.params[0].quantity.?);
    try std.testing.expectEqual(int_ty, signature.params[0].ty.?);
    try std.testing.expectEqual(int_ty, signature.return_type.?);

    // Des Id distincts représentant le même type logique restent compatibles.
    const int_ty_again = try store.sym("Int");
    const equivalent_params = [_]FunctionParamSignature{.{
        .name = x_sym,
        .quantity = .linear,
        .ty = int_ty_again,
    }};
    try store.setFunctionSignature("consume", &equivalent_params, int_ty_again);

    var conflicting = params;
    conflicting[0].quantity = .omega;
    try std.testing.expectError(
        error.SignatureConflict,
        store.setFunctionSignature("consume", &conflicting, int_ty),
    );
}


test "Env.clone reserves and preserves an independent binding snapshot" {
    const allocator = std.testing.allocator;
    const source = try Env.create(allocator);
    defer source.unref();

    for (0..96) |i| {
        try source.put(@intCast(i + 1), @intCast(i + 1000));
    }
    const snapshot = try source.clone(allocator);
    defer snapshot.unref();

    try std.testing.expectEqual(@as(usize, 96), snapshot.bindings.count());
    for (0..96) |i| {
        const key: Sym = @intCast(i + 1);
        const expected: Id = @intCast(i + 1000);
        try std.testing.expectEqual(@as(?Id, expected), snapshot.get(key));
    }

    try snapshot.put(1, 9999);
    snapshot.delete(2);
    try std.testing.expectEqual(@as(?Id, 1000), source.get(1));
    try std.testing.expectEqual(@as(?Id, 1001), source.get(2));
    try std.testing.expectEqual(@as(?Id, 9999), snapshot.get(1));
    try std.testing.expectEqual(@as(?Id, null), snapshot.get(2));
}


test "Store.init does not hide failed best-effort reservations" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    try std.testing.expectEqual(@as(usize, 0), store.nodes.capacity);
    try std.testing.expectEqual(@as(usize, 0), store.pool.capacity);
    try std.testing.expectEqual(@as(usize, 0), store.lits.capacity);
}

test "Store.initWithCapacity reserves all requested buffers" {
    var store = try Store.initWithCapacity(std.testing.allocator, 32, 64, 16);
    defer store.deinit();
    try std.testing.expect(store.nodes.capacity >= 32);
    try std.testing.expect(store.pool.capacity >= 64);
    try std.testing.expect(store.lits.capacity >= 16);
}


test "lowerRec updates apply payload when a non-primitive callee is lowered" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const arg = try store.int(1);
    const tuple = try store.addNode(.{
        .tag = .tuple,
        .payload = 0,
        .aux = 0,
        .span_a = try store.singleSpan(arg),
        .span_b = Span.EMPTY,
    });
    const outer = try store.apply(tuple, &.{arg});

    const lowered = try store.lowerRec(outer);
    const node = store.get(lowered);
    try std.testing.expectEqual(Tag.apply, node.tag);
    const all = store.spanSliceConst(node.span_a);
    try std.testing.expectEqual(@as(usize, 2), all.len);
    try std.testing.expectEqual(all[0], node.payload);
    try std.testing.expectEqual(Tag.apply, store.get(node.payload).tag);
    const args = store.applyArgs(node);
    try std.testing.expectEqual(@as(usize, 1), args.len);
    try std.testing.expectEqual(arg, args[0]);
}


test "QTT usage analysis rejects interval arithmetic overflow" {
    const max = std.math.maxInt(usize);
    try std.testing.expectError(
        error.UsageCountOverflow,
        UsageRange.sequential(
            .{ .min = max, .max = max },
            .{ .min = 1, .max = 1 },
        ),
    );
}

test "QTT usage analysis validates zero and unrestricted omega quantities" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const resource = try store.sym("resource");
    const other = try store.sym("other");

    try std.testing.expectError(
        error.QuantityViolation,
        validateSymbolQuantity(&store, resource, "resource", .zero),
    );
    const absent = try validateSymbolQuantity(&store, other, "resource", .zero);
    try std.testing.expectEqual(@as(usize, 0), absent.min);
    try std.testing.expectEqual(@as(usize, 0), absent.max);

    const unrestricted = try validateSymbolQuantity(&store, resource, "resource", .omega);
    try std.testing.expectEqual(@as(usize, 1), unrestricted.min);
    try std.testing.expectEqual(@as(usize, 1), unrestricted.max);
}

test "QTT usage analysis treats conditional branches as alternatives" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const condition = try store.sym("condition");
    const left = try store.sym("resource");
    const right = try store.sym("resource");
    const if_fn = try store.sym("if");
    const conditional = try store.apply(if_fn, &.{ condition, left, right });
    const usage = try analyzeSymbolUsage(&store, conditional, "resource");
    try std.testing.expectEqual(@as(usize, 1), usage.min);
    try std.testing.expectEqual(@as(usize, 1), usage.max);
    _ = try validateSymbolQuantity(&store, conditional, "resource", .one);
}

test "QTT usage analysis rejects a use missing on one branch" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const condition = try store.sym("condition");
    const left = try store.sym("resource");
    const right = try store.sym("other");
    const if_fn = try store.sym("if");
    const conditional = try store.apply(if_fn, &.{ condition, left, right });
    const usage = try analyzeSymbolUsage(&store, conditional, "resource");
    try std.testing.expectEqual(@as(usize, 0), usage.min);
    try std.testing.expectEqual(@as(usize, 1), usage.max);
    try std.testing.expectError(error.QuantityViolation,
        validateSymbolQuantity(&store, conditional, "resource", .one));
}

test "QTT usage analysis counts sequential application operands" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const fn_id = try store.sym("consume_pair");
    const first = try store.sym("resource");
    const second = try store.sym("resource");
    const call = try store.apply(fn_id, &.{ first, second });
    const usage = try analyzeSymbolUsage(&store, call, "resource");
    try std.testing.expectEqual(@as(usize, 2), usage.min);
    try std.testing.expectEqual(@as(usize, 2), usage.max);
    try std.testing.expectError(error.QuantityViolation,
        validateSymbolQuantity(&store, call, "resource", .one));
}

test "QTT usage analysis respects QPi binder scope and domain use" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();

    const binder_name = try store.interner.intern("resource");
    const domain = try store.sym("resource");
    const binder_body = try store.sym("resource");
    const binder = try store.bindSymWithBody(binder_name, domain, binder_body);
    const q1 = try store.sym("Q1");
    const codomain = try store.sym("resource");
    const qpi_fn = try store.sym("QPi");
    const qpi = try store.apply(qpi_fn, &.{ q1, binder, codomain });

    const usage = try analyzeSymbolUsage(&store, qpi, "resource");
    // The binder scopes the codomain but not its own domain.
    try std.testing.expectEqual(@as(usize, 1), usage.min);
    try std.testing.expectEqual(@as(usize, 1), usage.max);
}

test "QTT usage analysis rejects dynamic closure captures" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const binder = try store.interner.intern("captured");
    const body = try store.sym("resource");
    const span = try store.pushSpan(&.{body});
    const closure = try store.addNode(.{
        .tag = .lambda, .payload = binder, .aux = 0,
        .span_a = span, .span_b = Span.EMPTY,
    });
    try std.testing.expectError(error.UnsupportedClosureCapture,
        analyzeSymbolUsage(&store, closure, "resource"));
}

test "QTT usage analysis respects lambda shadowing" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const binder = try store.interner.intern("resource");
    const body = try store.sym("resource");
    const span = try store.pushSpan(&.{body});
    const closure = try store.addNode(.{
        .tag = .lambda, .payload = binder, .aux = 0,
        .span_a = span, .span_b = Span.EMPTY,
    });
    const usage = try analyzeSymbolUsage(&store, closure, "resource");
    try std.testing.expectEqual(@as(usize, 0), usage.min);
    try std.testing.expectEqual(@as(usize, 0), usage.max);
}

test "QTT usage analysis keeps linear and erased distinct" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const resource = try store.sym("resource");
    try std.testing.expectError(error.UnsupportedQuantitySemantics,
        validateSymbolQuantity(&store, resource, "resource", .linear));
    try std.testing.expectError(error.UnsupportedQuantitySemantics,
        validateSymbolQuantity(&store, resource, "resource", .erased));
}

test "QTT usage analysis rejects unmodeled pattern and short-circuit control flow" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const match_fn = try store.sym("match");
    const resource = try store.sym("resource");
    const other = try store.sym("other");
    const match_expr = try store.apply(match_fn, &.{ resource, other });
    try std.testing.expectError(error.UnsupportedControlFlow,
        analyzeSymbolUsage(&store, match_expr, "resource"));
}

test "QTT usage analysis rejects proposition relations pending proof-use rules" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const left = try store.sym("resource");
    const right = try store.sym("resource");
    const relation = try store.relation("Eq", &.{left}, &.{right});
    try std.testing.expectError(error.UnsupportedUsageForm,
        analyzeSymbolUsage(&store, relation, "resource"));
}

test "QTT usage analysis rejects unsupported expression tags" {
    var store = Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.addNode(.{
        .tag = .hole, .payload = 0, .aux = 0,
        .span_a = Span.EMPTY, .span_b = Span.EMPTY,
    });
    try std.testing.expectError(error.UnsupportedUsageForm,
        analyzeSymbolUsage(&store, hole, "resource"));
}
