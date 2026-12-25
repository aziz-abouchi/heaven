//! ═══════════════════════════════════════════════════════════
//! HEAVEN KERNEL — Noyau logique auto-hébergé
//! ═══════════════════════════════════════════════════════════
//! Minimal type checker for a simplified Calculus of Inductive Constructions.
//! This is the TRUSTED CORE: everything else can be wrong, but if this
//! says "ok", the proof is valid.
//!
//! Design principles:
//! - No dependencies on engine_expr, heaven_expr, or any evaluation logic
//! - Owns its own Term representation (independent from Store/Expr)
//! - Current implementation is larger than the intended minimal TCB; do not claim a 500-line kernel.
//! - Every public function is documented with its typing rule

const std = @import("std");
const Allocator = std.mem.Allocator;
const MAX_TERM_COUNT: usize = 100_000;
const MAX_SYMBOL_NAME_BYTES: usize = 256;
const MAX_VERIFICATION_FUEL: u64 = 1_000_000;
const MAX_TERM_DEPTH: u16 = 512;
const MAX_UNIVERSE_LEVEL: u32 = 1024;
const platform = @import("platform");

// ═══════════════════════════════════════════════════════════
// TERM REPRESENTATION
// ═══════════════════════════════════════════════════════════

pub const TermTag = enum(u8) {
    var_, // De Bruijn variable
    app, // Application
    lam, // Lambda abstraction
    pi, // Dependent product (Π-type / forall)
    type_, // Universe Type(i)
    ref, // Named reference (axiom/theorem/definition)
    nat_zero, // Peano zero (built-in for efficiency)
    nat_succ, // Peano succ (built-in for efficiency)
    eq, // Equality type Eq(a, b)
    refl, // Reflexivity proof refl : Eq(a, a)
};

pub const Term = struct {
    tag: TermTag,
    /// Payload depends on tag:
    /// - var_: De Bruijn index (u32)
    /// - app: index into term pool (first arg), second arg stored separately
    /// - lam/pi: type index, body index
    /// - type_: universe level (u32)
    /// - ref: interned symbol id (u32)
    /// - nat_succ: argument index
    /// - eq: lhs index, rhs index
    payload: u64,
    /// Secondary payload for two-child nodes
    payload2: u64,
};

/// Pool internals are intentionally opaque to callers. Untrusted callers
/// may construct terms through the checked builders, but cannot inject axioms
/// or alter reduction rules by mutating public slices/maps.
const AxiomEntry = struct {
    symbol_id: u32,
    type_idx: u32,
};

const DeltaScheme = enum {
    peano_add,
    peano_mul,
};

const TermPoolState = struct {
    terms: std.ArrayListUnmanaged(Term),
    axioms: std.ArrayListUnmanaged(AxiomEntry),
    delta_schemes: std.AutoHashMapUnmanaged(u32, DeltaScheme),
    symbols: std.ArrayListUnmanaged([]const u8),
    symbol_index: std.StringHashMapUnmanaged(u32),
    allocator: Allocator,
    fuel_remaining: u64,
    budget_active: bool,
};

pub const TermPool = opaque {
    // The pointer is the private TermPoolState allocation itself. Callers
    // cannot forge a pool value or mutate its signature/reduction internals.
    pub fn init(allocator: Allocator) !*TermPool {
        const state = try allocator.create(TermPoolState);
        state.* = .{
            .terms = .{},
            .axioms = .{},
            .delta_schemes = .{},
            .symbols = .{},
            .symbol_index = .{},
            .allocator = allocator,
            .fuel_remaining = MAX_VERIFICATION_FUEL,
            .budget_active = false,
        };
        return @ptrCast(state);
    }

    fn inner(self: *TermPool) *TermPoolState {
        return @ptrCast(@alignCast(self));
    }

    fn innerConst(self: *const TermPool) *const TermPoolState {
        return @ptrCast(@alignCast(self));
    }

    pub fn deinit(self: *TermPool) void {
        const state = self.inner();
        state.terms.deinit(state.allocator);
        state.axioms.deinit(state.allocator);
        state.delta_schemes.deinit(state.allocator);
        state.symbol_index.deinit(state.allocator);
        for (state.symbols.items) |name| state.allocator.free(name);
        state.symbols.deinit(state.allocator);
        const allocator = state.allocator;
        allocator.destroy(state);
    }

    /// Intern a symbol by exact byte equality. References never use hashes
    /// as logical identities, so a hash collision cannot alias two axioms.
    fn internSymbol(self: *TermPool, name: []const u8) !u32 {
        if (name.len == 0 or name.len > MAX_SYMBOL_NAME_BYTES) return error.InvalidSymbolName;
        if (self.inner().symbol_index.get(name)) |id| return id;
        if (self.inner().symbols.items.len >= MAX_TERM_COUNT) return error.SymbolTableLimitExceeded;
        const owned = try self.inner().allocator.dupe(u8, name);
        errdefer self.inner().allocator.free(owned);
        const id: u32 = @intCast(self.inner().symbols.items.len);
        try self.inner().symbols.append(self.inner().allocator, owned);
        errdefer _ = self.inner().symbols.pop();
        try self.inner().symbol_index.put(self.inner().allocator, owned, id);
        return id;
    }

    fn registerDelta(self: *TermPool, name: []const u8, scheme: DeltaScheme) !void {
        // Resolve the declaration before checking the permitted reduction
        // binding. Unknown names must never be reported as binding errors.
        const symbol_id = self.inner().symbol_index.get(name) orelse return error.UnknownDeltaAxiom;
        if (self.lookupAxiom(symbol_id) == null) return error.UnknownDeltaAxiom;
        const allowed = switch (scheme) {
            .peano_add => std.mem.eql(u8, name, "add"),
            .peano_mul => std.mem.eql(u8, name, "mul"),
        };
        if (!allowed) return error.InvalidDeltaBinding;
        try self.inner().delta_schemes.put(self.inner().allocator, symbol_id, scheme);
    }

    /// Declare an axiom under an exact interned name. Conflicting redeclarations
    /// are rejected rather than silently shadowing the previous type.
    fn declareAxiom(self: *TermPool, name: []const u8, type_idx: u32) !u32 {
        if (type_idx >= self.inner().terms.items.len) return error.InvalidAxiomType;
        if (!try validatePool(self, type_idx, type_idx)) return error.InvalidAxiomType;
        const owns_budget = beginBudget(self);
        defer endBudget(self, owns_budget);
        var ctx = Context.init(self.inner().allocator);
        defer ctx.deinit();
        checkIsType(self, &ctx, type_idx) catch return error.InvalidAxiomType;

        const symbol_id = try self.internSymbol(name);
        for (self.inner().axioms.items) |axiom| {
            if (axiom.symbol_id == symbol_id) {
                if (axiom.type_idx == type_idx) return symbol_id;
                return error.DuplicateAxiom;
            }
        }
        try self.inner().axioms.append(self.inner().allocator, .{ .symbol_id = symbol_id, .type_idx = type_idx });
        return symbol_id;
    }

    /// Resolve an axiom by its collision-free interned symbol identity.
    fn lookupAxiom(self: *const TermPool, symbol_id: u32) ?u32 {
        for (self.innerConst().axioms.items) |axiom| {
            if (axiom.symbol_id == symbol_id) return axiom.type_idx;
        }
        return null;
    }

    fn alloc(self: *TermPool, tag: TermTag, payload: u64, payload2: u64) !u32 {
        if (self.inner().terms.items.len >= MAX_TERM_COUNT) {
            return error.TermPoolLimitExceeded;
        }
        const idx = @as(u32, @intCast(self.inner().terms.items.len));
        try self.inner().terms.append(self.inner().allocator, .{ .tag = tag, .payload = payload, .payload2 = payload2 });
        return idx;
    }

    fn get(self: *const TermPool, idx: u32) Term {
        return self.innerConst().terms.items[idx];
    }

    pub fn len(self: *const TermPool) u32 {
        return @as(u32, @intCast(self.innerConst().terms.items.len));
    }

    // ── Constructors ──

    pub fn mkVar(self: *TermPool, db_index: u32) !u32 {
        return self.alloc(.var_, db_index, 0);
    }

    pub fn mkApp(self: *TermPool, func: u32, arg: u32) !u32 {
        return self.alloc(.app, func, arg);
    }

    pub fn mkLam(self: *TermPool, ty: u32, body: u32) !u32 {
        return self.alloc(.lam, ty, body);
    }

    pub fn mkPi(self: *TermPool, ty: u32, body: u32) !u32 {
        return self.alloc(.pi, ty, body);
    }

    pub fn mkType(self: *TermPool, level: u32) !u32 {
        return self.alloc(.type_, level, 0);
    }

    pub fn mkRef(self: *TermPool, name: []const u8) !u32 {
        const symbol_id = try self.internSymbol(name);
        return self.alloc(.ref, symbol_id, 0);
    }

    pub fn mkZero(self: *TermPool) !u32 {
        return self.alloc(.nat_zero, 0, 0);
    }

    pub fn mkSucc(self: *TermPool, arg: u32) !u32 {
        return self.alloc(.nat_succ, arg, 0);
    }

    pub fn mkEq(self: *TermPool, lhs: u32, rhs: u32) !u32 {
        return self.alloc(.eq, lhs, rhs);
    }

    pub fn mkRefl(self: *TermPool, value: u32) !u32 {
        return self.alloc(.refl, value, 0);
    }
};

fn beginBudget(pool: *TermPool) bool {
    const state = pool.inner();
    if (state.budget_active) return false;
    state.budget_active = true;
    state.fuel_remaining = MAX_VERIFICATION_FUEL;
    return true;
}

fn endBudget(pool: *TermPool, owns_budget: bool) void {
    if (owns_budget) pool.inner().budget_active = false;
}

fn consumeFuel(pool: *TermPool) KernelError!void {
    const state = pool.inner();
    if (state.fuel_remaining == 0) return KernelError.ReductionFuelExceeded;
    state.fuel_remaining -= 1;
}

// ═══════════════════════════════════════════════════════════
// CONTEXT (typing environment)
// ═══════════════════════════════════════════════════════════

pub const KernelError = error{
    NotAType,
    NotAFunction,
    TypeMismatch,
    UnboundVariable,
    InvalidAxiom,
    UniverseLimitExceeded,
    ReductionDepthExceeded,
    ReductionFuelExceeded,
    InvalidShift,
    TermPoolLimitExceeded,
    SymbolTableLimitExceeded,
    InvalidSymbolName,
    OutOfMemory,
};

// ═══════════════════════════════════════════════════════════
// CONTEXT (typing environment)
// ═══════════════════════════════════════════════════════════

pub const CtxEntry = struct {
    name_hash: u64,
    type_idx: u32,
};

pub const Context = struct {
    entries: std.ArrayList(CtxEntry),
    allocator: Allocator,

    pub fn init(allocator: Allocator) Context {
        return .{
            .entries = .empty,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Context) void {
        self.entries.deinit(self.allocator);
    }

    pub fn push(self: *Context, name_hash: u64, type_idx: u32) !void {
        try self.entries.append(self.allocator, .{ .name_hash = name_hash, .type_idx = type_idx });
    }

    pub fn pop(self: *Context) void {
        _ = self.entries.pop();
    }

    pub fn lookup(self: *const Context, db_index: u32) ?CtxEntry {
        if (db_index >= self.entries.items.len) return null;
        return self.entries.items[self.entries.items.len - 1 - db_index];
    }

    pub fn depth(self: *const Context) u32 {
        return @as(u32, @intCast(self.entries.items.len));
    }
};

// ═══════════════════════════════════════════════════════════
// REDUCTION (βιζ-normalization)
// ═══════════════════════════════════════════════════════════

/// Evaluate a term to weak head normal form.
/// Returns a NEW term index in the pool (never mutates existing terms).
fn eval(pool: *TermPool, term_idx: u32) !u32 {
    const owns_budget = beginBudget(pool);
    defer endBudget(pool, owns_budget);
    return evalAtDepth(pool, term_idx, 0);
}

fn evalAtDepth(pool: *TermPool, term_idx: u32, depth: u16) !u32 {
    try consumeFuel(pool);
    if (depth > MAX_TERM_DEPTH) return error.ReductionDepthExceeded;
    const t = pool.get(term_idx);
    switch (t.tag) {
        .var_, .type_, .ref, .nat_zero, .refl => return term_idx, // Already WHNF

        .nat_succ => {
            const inner = try evalAtDepth(pool, @as(u32, @intCast(t.payload)), depth + 1);
            if (inner == t.payload) return term_idx;
            return pool.mkSucc(inner);
        },

        .eq => {
            const lhs = try evalAtDepth(pool, @as(u32, @intCast(t.payload)), depth + 1);
            const rhs = try evalAtDepth(pool, @as(u32, @intCast(t.payload2)), depth + 1);
            if (lhs == t.payload and rhs == t.payload2) return term_idx;
            return pool.mkEq(lhs, rhs);
        },

        .lam => return term_idx, // Lambda is already WHNF

        .pi => {
            const ty = try evalAtDepth(pool, @as(u32, @intCast(t.payload)), depth + 1);
            const body = try evalAtDepth(pool, @as(u32, @intCast(t.payload2)), depth + 1);
            if (ty == t.payload and body == t.payload2) return term_idx;
            return pool.mkPi(ty, body);
        },

        .app => {
            const func_whnf = try evalAtDepth(pool, @as(u32, @intCast(t.payload)), depth + 1);
            const arg_idx = @as(u32, @intCast(t.payload2));
            const func = pool.get(func_whnf);

            // δ-reduction: règles de calcul pour add
            // add(zero, n) → n
            // add(succ(k), n) → succ(add(k, n))
            if (func.tag == .app) {
                const inner_func = pool.get(@as(u32, @intCast(func.payload)));
                const first_arg = @as(u32, @intCast(func.payload2));
                if (inner_func.tag == .ref and inner_func.payload <= std.math.maxInt(u32)) {
                    if (pool.inner().delta_schemes.get(@intCast(inner_func.payload))) |scheme| {
                        switch (scheme) {
                            .peano_add => {
                                const first_arg_nf = try evalAtDepth(pool, first_arg, depth + 1);
                                const fa = pool.get(first_arg_nf);
                                if (fa.tag == .nat_zero) {
                                    // add(zero, n) → n
                                    return evalAtDepth(pool, arg_idx, depth + 1);
                                }
                                // No shortcut for add(n, zero): it is a theorem,
                                // not a definitional reduction of this recursion.
                                if (fa.tag == .nat_succ) {
                                    // add(succ(k), n) → succ(add(k, n))
                                    const k = @as(u32, @intCast(fa.payload));
                                    const add_k_n = try pool.mkApp(try pool.mkApp(try pool.mkRef("add"), k), arg_idx);
                                    const reduced = try evalAtDepth(pool, add_k_n, depth + 1);
                                    return pool.mkSucc(reduced);
                                }
                            },
                            .peano_mul => {
                                const x_nf = try evalAtDepth(pool, first_arg, depth + 1);
                                const xa = pool.get(x_nf);
                                if (xa.tag == .nat_zero) return pool.mkZero();
                                if (xa.tag == .nat_succ) {
                                    const k = @as(u32, @intCast(xa.payload));
                                    const mul_ref = try pool.mkRef("mul");
                                    const add_ref = try pool.mkRef("add");
                                    const mul_k_n = try pool.mkApp(try pool.mkApp(mul_ref, k), arg_idx);
                                    const add_n_mul_kn = try pool.mkApp(try pool.mkApp(add_ref, arg_idx), mul_k_n);
                                    return evalAtDepth(pool, add_n_mul_kn, depth + 1);
                                }
                                // No shortcut for mul(n, zero): derive it by induction.
                            },
                            // autres schémas à venir
                        }
                    }
                }
            }

            // β-reduction: (λx:T. body) arg → body[x := arg]
            if (func.tag == .lam) {
                const body = @as(u32, @intCast(func.payload2));
                const substituted = try subst(pool, body, 0, arg_idx);
                return evalAtDepth(pool, substituted, depth + 1); // Continue reducing
            }

            // Not a lambda → stuck application
            // Short-circuit : si func_whnf == original func, rien n'a bougé
            if (func_whnf == t.payload) return term_idx;
            return pool.mkApp(func_whnf, arg_idx);
        },
    }
}

/// Substitute term `replacement` for De Bruijn index `target` in `expr`.
/// Shifts free variables appropriately.
fn subst(pool: *TermPool, expr: u32, target: u32, replacement: u32) !u32 {
    try consumeFuel(pool);
    const t = pool.get(expr);
    switch (t.tag) {
        .var_ => {
            const idx = @as(u32, @intCast(t.payload));
            if (idx == target) return replacement;
            if (idx > target) return pool.mkVar(idx - 1); // Shift down past removed binder
            return expr; // Below target, unchanged
        },
        .app => {
            const f = try subst(pool, @as(u32, @intCast(t.payload)), target, replacement);
            const a = try subst(pool, @as(u32, @intCast(t.payload2)), target, replacement);
            if (f == @as(u32, @intCast(t.payload)) and a == @as(u32, @intCast(t.payload2))) return expr;
            return pool.mkApp(f, a);
        },
        .lam, .pi => {
            const ty = try subst(pool, @as(u32, @intCast(t.payload)), target, replacement);
            // Under binder: shift target up, shift replacement up
            const shifted_replacement = try shift(pool, replacement, 0, 1);
            const body = try subst(pool, @as(u32, @intCast(t.payload2)), target + 1, shifted_replacement);
            if (ty == @as(u32, @intCast(t.payload)) and body == @as(u32, @intCast(t.payload2))) return expr;
            if (t.tag == .lam) return pool.mkLam(ty, body);
            return pool.mkPi(ty, body);
        },
        .nat_succ => {
            const inner = try subst(pool, @as(u32, @intCast(t.payload)), target, replacement);
            return pool.mkSucc(inner);
        },
        .eq => {
            const lhs = try subst(pool, @as(u32, @intCast(t.payload)), target, replacement);
            const rhs = try subst(pool, @as(u32, @intCast(t.payload2)), target, replacement);
            return pool.mkEq(lhs, rhs);
        },
        .refl => {
            const val = try subst(pool, @as(u32, @intCast(t.payload)), target, replacement);
            return pool.mkRefl(val);
        },
        .type_, .ref, .nat_zero => return expr,
    }
}

/// Shift all free De Bruijn indices >= cutoff by delta.
fn shift(pool: *TermPool, expr: u32, cutoff: u32, delta: i32) !u32 {
    try consumeFuel(pool);
    const t = pool.get(expr);
    switch (t.tag) {
        .var_ => {
            const idx = @as(u32, @intCast(t.payload));
            if (idx >= cutoff) {
                const shifted = @as(i64, @intCast(idx)) + delta;
                if (shifted < 0 or shifted > @as(i64, MAX_TERM_DEPTH)) return error.InvalidShift;
                return pool.mkVar(@intCast(shifted));
            }
            return expr;
        },
        .app => {
            const f = try shift(pool, @as(u32, @intCast(t.payload)), cutoff, delta);
            const a = try shift(pool, @as(u32, @intCast(t.payload2)), cutoff, delta);
            if (f == @as(u32, @intCast(t.payload)) and a == @as(u32, @intCast(t.payload2))) return expr;
            return pool.mkApp(f, a);
        },
        .lam, .pi => {
            const ty = try shift(pool, @as(u32, @intCast(t.payload)), cutoff, delta);
            const body = try shift(pool, @as(u32, @intCast(t.payload2)), cutoff + 1, delta);
            if (ty == @as(u32, @intCast(t.payload)) and body == @as(u32, @intCast(t.payload2))) return expr;
            if (t.tag == .lam) return pool.mkLam(ty, body);
            return pool.mkPi(ty, body);
        },
        .nat_succ => {
            const inner = try shift(pool, @as(u32, @intCast(t.payload)), cutoff, delta);
            if (inner == @as(u32, @intCast(t.payload))) return expr;
            return pool.mkSucc(inner);
        },
        .eq => {
            const lhs = try shift(pool, @as(u32, @intCast(t.payload)), cutoff, delta);
            const rhs = try shift(pool, @as(u32, @intCast(t.payload2)), cutoff, delta);
            if (lhs == @as(u32, @intCast(t.payload)) and rhs == @as(u32, @intCast(t.payload2))) return expr;
            return pool.mkEq(lhs, rhs);
        },
        .refl => {
            const val = try shift(pool, @as(u32, @intCast(t.payload)), cutoff, delta);
            if (val == @as(u32, @intCast(t.payload))) return expr;
            return pool.mkRefl(val);
        },
        .type_, .ref, .nat_zero => return expr,
    }
}

// ═══════════════════════════════════════════════════════════
// CONVERSIONAL EQUALITY
// ═══════════════════════════════════════════════════════════

/// Check if two terms are convertible (equal after reduction + α-equivalence).
fn convertible(pool: *TermPool, a: u32, b: u32) KernelError!bool {
    const owns_budget = beginBudget(pool);
    defer endBudget(pool, owns_budget);
    return try structuralEq(pool, a, b);
}

/// Structural equality on normalized terms (α-equivalence via De Bruijn).
/// Reduces sub-terms before comparison to handle δ-rules inside Eq, App, etc.
fn structuralEq(pool: *TermPool, a: u32, b: u32) KernelError!bool {
    try consumeFuel(pool);
    if (a == b) return true;
    // Reduce both sides before comparing
    const a_nf = try eval(pool, a);
    const b_nf = try eval(pool, b);
    if (a_nf == b_nf) return true;
    const ta = pool.get(a_nf);
    const tb = pool.get(b_nf);
    if (ta.tag != tb.tag) return false;

    switch (ta.tag) {
        .var_ => return ta.payload == tb.payload,
        .type_ => return ta.payload == tb.payload,
        .ref => return ta.payload == tb.payload,
        .nat_zero => return true,
        .app => {
            return (try structuralEq(pool, @as(u32, @intCast(ta.payload)), @as(u32, @intCast(tb.payload)))) and
                (try structuralEq(pool, @as(u32, @intCast(ta.payload2)), @as(u32, @intCast(tb.payload2))));
        },
        .lam, .pi => {
            // Types must be equal, bodies must be equal (De Bruijn handles α)
            return (try structuralEq(pool, @as(u32, @intCast(ta.payload)), @as(u32, @intCast(tb.payload)))) and
                (try structuralEq(pool, @as(u32, @intCast(ta.payload2)), @as(u32, @intCast(tb.payload2))));
        },
        .nat_succ => {
            return try structuralEq(pool, @as(u32, @intCast(ta.payload)), @as(u32, @intCast(tb.payload)));
        },
        .eq => {
            return (try structuralEq(pool, @as(u32, @intCast(ta.payload)), @as(u32, @intCast(tb.payload)))) and
                (try structuralEq(pool, @as(u32, @intCast(ta.payload2)), @as(u32, @intCast(tb.payload2))));
        },
        .refl => {
            return try structuralEq(pool, @as(u32, @intCast(ta.payload)), @as(u32, @intCast(tb.payload)));
        },
    }
}

// ═══════════════════════════════════════════════════════════
// TYPE INFERENCE & CHECKING
// ═══════════════════════════════════════════════════════════

fn infer(pool: *TermPool, ctx: *Context, term_idx: u32) KernelError!u32 {
    const owns_budget = beginBudget(pool);
    defer endBudget(pool, owns_budget);
    try consumeFuel(pool);
    const t = pool.get(term_idx);

    switch (t.tag) {
        .type_ => {
            const u = @as(u32, @intCast(t.payload));
            if (u >= MAX_UNIVERSE_LEVEL) return KernelError.UniverseLimitExceeded;
            return pool.mkType(u + 1) catch return KernelError.OutOfMemory;
        },

        .var_ => {
            const db_idx = @as(u32, @intCast(t.payload));
            if (ctx.lookup(db_idx)) |entry| {
                // entry.type_idx est valide dans le prefixe du ctx (invariant 1).
                // Dans le ctx courant, il faut shifter de (db_idx + 1) pour que
                // les variables libres pointent toujours sur les memes binders.
                const shift_amt: i32 = @intCast(db_idx + 1);
                return shift(pool, entry.type_idx, 0, shift_amt) catch return KernelError.OutOfMemory;
            }
            return KernelError.UnboundVariable;
        },

        .ref => {
            if (t.payload > std.math.maxInt(u32)) return KernelError.InvalidAxiom;
            if (pool.lookupAxiom(@intCast(t.payload))) |type_idx| {
                return type_idx;
            }
            return KernelError.InvalidAxiom;
        },

        .pi => {
            const dom_ty = @as(u32, @intCast(t.payload));
            const body_ty = @as(u32, @intCast(t.payload2));

            // 1. Validation du domaine A : Type(i)
            const dom_type_idx = try infer(pool, ctx, dom_ty);
            const dom_type_whnf = eval(pool, dom_type_idx) catch return KernelError.NotAType;
            const dom_type_node = pool.get(dom_type_whnf);
            if (dom_type_node.tag != .type_) return KernelError.NotAType;
            const i = @as(u32, @intCast(dom_type_node.payload));

            // 2. Extension du contexte par empilement
            ctx.push(0, dom_ty) catch return KernelError.OutOfMemory;
            defer ctx.pop();

            // 3. Validation du corps B : Type(j)
            const body_type_idx = try infer(pool, ctx, body_ty);
            const body_type_whnf = eval(pool, body_type_idx) catch return KernelError.NotAType;
            const body_type_node = pool.get(body_type_whnf);
            if (body_type_node.tag != .type_) return KernelError.NotAType;
            const j = @as(u32, @intCast(body_type_node.payload));

            // 4. (Π x:A. B) : Type(max(i, j))
            return pool.mkType(@max(i, j)) catch return KernelError.OutOfMemory;
        },

        .lam => {
            const dom_ty = @as(u32, @intCast(t.payload));
            const body = @as(u32, @intCast(t.payload2));

            // Vérification que le type de domaine est valide
            const dom_type_idx = try infer(pool, ctx, dom_ty);
            const dom_type_whnf = eval(pool, dom_type_idx) catch return KernelError.NotAType;
            if (pool.get(dom_type_whnf).tag != .type_) return KernelError.NotAType;

            // Inférence du corps sous le contexte étendu
            ctx.push(0, dom_ty) catch return KernelError.OutOfMemory;
            defer ctx.pop();

            const body_type = try infer(pool, ctx, body);

            // Type de λ x:A. b → Π x:A. B
            return pool.mkPi(dom_ty, body_type) catch return KernelError.OutOfMemory;
        },

        .app => {
            const func = @as(u32, @intCast(t.payload));
            const arg = @as(u32, @intCast(t.payload2));

            const fn_type_idx = try infer(pool, ctx, func);
            const fn_type_whnf = eval(pool, fn_type_idx) catch return KernelError.NotAFunction;
            const fn_node = pool.get(fn_type_whnf);

            if (fn_node.tag != .pi) return KernelError.NotAFunction;
            const pi_dom = @as(u32, @intCast(fn_node.payload));
            const pi_body = @as(u32, @intCast(fn_node.payload2));

            const arg_type_idx = try infer(pool, ctx, arg);

            if (!try convertible(pool, arg_type_idx, pi_dom)) {
                return KernelError.TypeMismatch;
            }

            // Substitution B[x := arg]
            return subst(pool, pi_body, 0, arg) catch return KernelError.OutOfMemory;
        },

        .nat_zero => {
            return pool.mkRef("Nat") catch return KernelError.OutOfMemory;
        },

        .nat_succ => {
            const inner = @as(u32, @intCast(t.payload));
            const inner_type = try infer(pool, ctx, inner);
            const nat_ref = pool.mkRef("Nat") catch return KernelError.OutOfMemory;

            if (!try convertible(pool, inner_type, nat_ref)) {
                return KernelError.TypeMismatch;
            }
            return nat_ref;
        },

        .eq => {
            const lhs = @as(u32, @intCast(t.payload));
            const rhs = @as(u32, @intCast(t.payload2));

            const lhs_type = try infer(pool, ctx, lhs);
            const rhs_type = try infer(pool, ctx, rhs);
            if (!try convertible(pool, lhs_type, rhs_type)) return KernelError.TypeMismatch;

            // Equality lives in the universe containing A. If A itself
            // is a universe (e.g. A = Type(0)), its inferred type is one
            // universe higher, but Eq A x y must inhabit A's own universe.
            // For ordinary types such as Nat, infer(A) gives that universe.
            const lhs_type_nf = eval(pool, lhs_type) catch return KernelError.NotAType;
            if (pool.get(lhs_type_nf).tag == .type_) return lhs_type;
            const lhs_sort = try infer(pool, ctx, lhs_type);
            const lhs_sort_nf = eval(pool, lhs_sort) catch return KernelError.NotAType;
            if (pool.get(lhs_sort_nf).tag != .type_) return KernelError.NotAType;
            return lhs_sort;
        },

        .refl => {
            const val = @as(u32, @intCast(t.payload));
            const val_type = try infer(pool, ctx, val);
            const val_sort = try infer(pool, ctx, val_type);
            const val_sort_nf = eval(pool, val_sort) catch return KernelError.NotAType;
            if (pool.get(val_sort_nf).tag != .type_) return KernelError.NotAType;
            return pool.mkEq(val, val) catch return KernelError.OutOfMemory;
        },
    }
}

// ═══════════════════════════════════════════════════════════
// TYPE INFERENCE & CHECKING (helpers)
// ═══════════════════════════════════════════════════════════

/// Check that term has the expected type (up to conversion).
fn check(pool: *TermPool, ctx: *Context, term_idx: u32, expected_type: u32) KernelError!void {
    const owns_budget = beginBudget(pool);
    defer endBudget(pool, owns_budget);
    // A caller may not supply an ill-formed expected type as an oracle.
    try checkIsType(pool, ctx, expected_type);
    const inferred = try infer(pool, ctx, term_idx);
    const ok = try convertible(pool, inferred, expected_type);
    if (!ok) return KernelError.TypeMismatch;
}

/// Verify that a term is a type (i.e., its type is some Type(i)).
fn checkIsType(pool: *TermPool, ctx: *Context, term_idx: u32) KernelError!void {
    const owns_budget = beginBudget(pool);
    defer endBudget(pool, owns_budget);
    const ty = try infer(pool, ctx, term_idx);
    const ty_nf = try eval(pool, ty);
    const t = pool.get(ty_nf);
    if (t.tag != .type_) return KernelError.NotAType;
}

// ═══════════════════════════════════════════════════════════
// PUBLIC API
// ═══════════════════════════════════════════════════════════

/// ═══ BASE DE CONFIANCE — inventaire des affirmations non prouvées ═══
/// Ce que le kernel accepte SANS preuve (chaque entrée = une décision) :
///
/// - Nat, zero, succ, add, mul : primitifs du fragment arithmétique.
/// - δ-règles add : add(zero,n)→n et add(succ k,n)→succ(add k,n)
///   sont DÉFINITIONNELS (c'est la sémantique de add) — sains.
/// - add(n,zero)→n : NOT a computation rule. This theorem must be
///   derived from nat_ind; it is deliberately absent from eval().
/// - nat_ind: eliminator for Nat. Its typing rule and universe behavior
///   remain part of the trusted kernel audit.
/// - nat_ind : éliminateur de Nat, typage vérifié (indices De Bruijn
///   audités 2026-09-28). Confiance standard (approche no-Inductive).
/// - add_zero_right : RETIRÉ (2026-09-29). Dérivable (delta + nat_ind).
/// - add_succ_right : RETIRÉ (2026-09-29). Dérivable via nat_ind,
///   proof term construit par mkAddSuccRightProof.
/// ═════════════════════════════════════════════════════════════════════
pub fn initNatAxioms(pool: *TermPool) !void {
    const type0 = try pool.mkType(0);
    const nat_ref = try pool.mkRef("Nat");

    // Nat : Type(0)
    _ = try pool.declareAxiom("Nat", type0);

    // zero : Nat
    _ = try pool.declareAxiom("zero", nat_ref);

    // succ : Nat → Nat
    const nat_to_nat = try pool.mkPi(nat_ref, nat_ref);
    _ = try pool.declareAxiom("succ", nat_to_nat);

    // add : Nat → Nat → Nat
    const nat_to_nat_to_nat = try pool.mkPi(nat_ref, try pool.mkPi(nat_ref, nat_ref));
    _ = try pool.declareAxiom("add", nat_to_nat_to_nat);
    try pool.registerDelta("add", .peano_add);

    // mul : Nat → Nat → Nat
    _ = try pool.declareAxiom("mul", nat_to_nat_to_nat);
    try pool.registerDelta("mul", .peano_mul);

    // ═══ nat_ind : Π(P:Nat→Type). P(zero) → (Πk:Nat. P(k)→P(succ k)) → Πn:Nat. P(n) ═══
    // De Bruijn levels (0 = innermost binder):
    //   Level 0: P (bound by outermost Π)
    //   Dans P(zero) : P appliqué à zero → app(var(0), zero)
    //   Dans Πk:Nat. P(k)→P(succ k) :
    //     Level 0: k, Level 1: P
    //     P(k) = app(var(1), var(0))
    //     P(succ k) = app(var(1), succ(var(0)))
    //   Dans Πn:Nat. P(n) :
    //     Level 0: n, Level 1: P
    //     P(n) = app(var(1), var(0))

    // P : Nat → Type(0)  [sera var(0) dans le corps du Π externe]
    const nat_to_type = try pool.mkPi(nat_ref, type0);

    // P(zero) : app(var(0), zero)
    const p_zero = try pool.mkApp(try pool.mkVar(0), try pool.mkZero());

    // Πk:Nat. P(k) → P(succ k)
    // Sous le Πk       : var(0)=k, var(1)=base, var(2)=P
    // Sous le Π(_:P k) : var(0)=h, var(1)=k, var(2)=base, var(3)=P
    const p_k = try pool.mkApp(try pool.mkVar(2), try pool.mkVar(0)); // P(k)
    const p_succ_k = try pool.mkApp(try pool.mkVar(3), try pool.mkSucc(try pool.mkVar(1))); // P(succ k)
    const step_body = try pool.mkPi(p_k, p_succ_k);
    const step_type = try pool.mkPi(nat_ref, step_body);

    // Πn:Nat. P(n)
    // Contexte à l'entrée du codomaine : [P, base, step]
    // Sous le Πn : var(0)=n, var(1)=step, var(2)=base, var(3)=P
    const p_n = try pool.mkApp(try pool.mkVar(3), try pool.mkVar(0)); // P(n)
    const result_type = try pool.mkPi(nat_ref, p_n);

    // Assemblage complet :
    // nat_ind : Π(P:Nat→Type). P(zero) → step_type → result_type
    const after_step = try pool.mkPi(step_type, result_type);
    const after_base = try pool.mkPi(p_zero, after_step);
    const nat_ind_type = try pool.mkPi(nat_to_type, after_base);

    _ = try pool.declareAxiom("nat_ind", nat_ind_type);


    // eq_rect_nat : Pi P:Nat->Type. Pi a b:Nat. Eq(a,b) -> P(a) -> P(b)
    // J-eliminator restreint a Nat. Primitif (remplace a terme les
    // axiomes cong_succ, cong_add_l/r, sym, trans - a degraisser
    // progressivement).
    // Contexte : [P, a, b, h, pa]
    //   Sous Pi P    : var(0)=P
    //   Sous Pi a    : var(0)=a, var(1)=P
    //   Sous Pi b    : var(0)=b, var(1)=a, var(2)=P
    //   Sous Pi h    : var(0)=h, var(1)=b, var(2)=a, var(3)=P
    //   Sous Pi pa   : var(0)=pa, var(1)=h, var(2)=b, var(3)=a, var(4)=P
    const nat_to_type2 = try pool.mkPi(nat_ref, type0);
    // Le domaine de h est évalué avant d'introduire h : sous [P,a,b],
    // a=var(1), b=var(0), donc Eq(a,b) = Eq(var(1),var(0)).
    // Sous [P,a,b,h,pa] : P=var(4), b=var(2), donc P(b)=app(var(4),var(2)).
    const eq_rect_nat_type = try pool.mkPi(nat_to_type2,
        try pool.mkPi(nat_ref,
            try pool.mkPi(nat_ref,
                try pool.mkPi(
                    try pool.mkEq(try pool.mkVar(1), try pool.mkVar(0)),
                    try pool.mkPi(
                        try pool.mkApp(try pool.mkVar(3), try pool.mkVar(2)),
                        try pool.mkApp(try pool.mkVar(4), try pool.mkVar(2)))))));
    _ = try pool.declareAxiom("eq_rect_nat", eq_rect_nat_type);
}

/// Construit un proof term pour add_succ_right :
///   Pi n m. Eq(add n (succ m), succ(add n m))
/// nat_ind(P, base, step) n m.
pub fn mkAddSuccRightProof(pool: *TermPool, n: u32, m: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const nat_ind_ref = try pool.mkRef("nat_ind");

    const P_body = try pool.mkPi(nat_ref,
        try pool.mkEq(
            try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(1)), try pool.mkSucc(try pool.mkVar(0))),
            try pool.mkSucc(try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(1)), try pool.mkVar(0)))));
    const P = try pool.mkLam(nat_ref, P_body);

    const base = try pool.mkLam(nat_ref, try pool.mkRefl(try pool.mkSucc(try pool.mkVar(0))));

    const add_k_succ_m = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(2)), try pool.mkSucc(try pool.mkVar(0)));
    const succ_add_k_m = try pool.mkSucc(try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(2)), try pool.mkVar(0)));
    const ih_m = try pool.mkApp(try pool.mkVar(1), try pool.mkVar(0));
    const step_inner = try mkCongSuccProof(pool, add_k_succ_m, succ_add_k_m, ih_m);
    const ih_type = try pool.mkApp(P, try pool.mkVar(0));
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(ih_type,
            try pool.mkLam(nat_ref, step_inner)));

    return pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step),
            n),
        m);
}


/// Construit un proof term pour add_assoc :
///   Pi a b c. Eq(add (add a b) c, add a (add b c))
/// nat_ind(P, base, step) a b c.
pub fn mkAddAssocProof(pool: *TermPool, a: u32, b: u32, c: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const nat_ind_ref = try pool.mkRef("nat_ind");

    // P = La. Pi b c. Eq(add (add a b) c, add a (add b c))
    const P_body = try pool.mkPi(nat_ref,
        try pool.mkPi(nat_ref,
            try pool.mkEq(
                try pool.mkApp(try pool.mkApp(add_ref,
                    try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(2)), try pool.mkVar(1))),
                    try pool.mkVar(0)),
                try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(2)),
                    try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(1)), try pool.mkVar(0))))));
    const P = try pool.mkLam(nat_ref, P_body);

    // base = Lb. Lc. refl(add b c)
    const base = try pool.mkLam(nat_ref,
        try pool.mkLam(nat_ref,
            try pool.mkRefl(try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(1)), try pool.mkVar(0)))));

    // step = Lk. Lih:P(k). Lb. Lc. cong_succ(add (add k b) c, add k (add b c), ih b c)
    const add_add_k_b_c = try pool.mkApp(try pool.mkApp(add_ref,
        try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(3)), try pool.mkVar(1))),
        try pool.mkVar(0));
    const add_k_add_b_c = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(3)),
        try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(1)), try pool.mkVar(0)));
    const ih_b_c = try pool.mkApp(try pool.mkApp(try pool.mkVar(2), try pool.mkVar(1)), try pool.mkVar(0));
    const step_inner = try mkCongSuccProof(pool, add_add_k_b_c, add_k_add_b_c, ih_b_c);
    const ih_type = try pool.mkApp(P, try pool.mkVar(0));
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(ih_type,
            try pool.mkLam(nat_ref,
                try pool.mkLam(nat_ref, step_inner))));

    const proof_term = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step);

    return pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(proof_term, a), b),
        c);
}






/// Derive cong_add_r via eq_rect_nat :
///   mkCongAddRProof(a, b, h) : Pi c. Eq(add a c, add b c)
/// Construit Lc. eq_rect_nat(Lx. Eq(add x c, add b c), a, b, h,
///                            refl(add a c)).
pub fn mkCongAddRProof(pool: *TermPool, a: u32, b: u32, h: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const eq_rect_ref = try pool.mkRef("eq_rect_nat");

    // Sous [c] : var(0)=c. a, b, h shiftes +1.
    const a_sh = try shift(pool, a, 0, 1);
    const b_sh = try shift(pool, b, 0, 1);
    const h_sh = try shift(pool, h, 0, 1);

    // P = Lx. Eq(add a c, add x c)
    // Sous [c, x] : var(0)=x, var(1)=c. a shift +2, c = var(1).
    const a_sh2 = try shift(pool, a, 0, 2);
    const c_here = try pool.mkVar(1);
    const add_a_c = try pool.mkApp(try pool.mkApp(add_ref, a_sh2), c_here);
    const add_x_c = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), c_here);
    const P = try pool.mkLam(nat_ref, try pool.mkEq(add_a_c, add_x_c));

    // refl(add a c) sous [c] : Eq(add a_sh c, add a_sh c), c = var(0)
    const add_a_c_here = try pool.mkApp(try pool.mkApp(add_ref, a_sh), try pool.mkVar(0));
    const rfl = try pool.mkRefl(add_a_c_here);

    // eq_rect_nat(P, a_sh, b_sh, h_sh, rfl) : P(b_sh) = Eq(add a c, add b c)
    const body = try pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(
                try pool.mkApp(try pool.mkApp(eq_rect_ref, P), a_sh),
                b_sh),
            h_sh),
        rfl);

    return pool.mkLam(nat_ref, body);
}

/// Derive cong_add_l via eq_rect_nat :
///   mkCongAddLProof(b, c, h) : Pi a. Eq(add a b, add a c)
/// Construit La. eq_rect_nat(Lx. Eq(add a b, add a x), b, c, h,
///                            refl(add a b)).
pub fn mkCongAddLProof(pool: *TermPool, b: u32, c: u32, h: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const eq_rect_ref = try pool.mkRef("eq_rect_nat");

    // Sous [a] : var(0) = a. b, c, h shiftes +1.
    const b_sh = try shift(pool, b, 0, 1);
    const c_sh = try shift(pool, c, 0, 1);
    const h_sh = try shift(pool, h, 0, 1);

    // P = Lx. Eq(add a b, add a x)
    // Sous [a, x] : var(0) = x, var(1) = a. b est shift +2.
    const b_sh2 = try shift(pool, b, 0, 2);
    const a_here = try pool.mkVar(1);
    const add_a_b = try pool.mkApp(try pool.mkApp(add_ref, a_here), b_sh2);
    const add_a_x = try pool.mkApp(try pool.mkApp(add_ref, a_here), try pool.mkVar(0));
    const P = try pool.mkLam(nat_ref, try pool.mkEq(add_a_b, add_a_x));

    // refl(add a b) sous [a] : Eq(add a b_sh, add a b_sh), a = var(0)
    const add_a_b_here = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), b_sh);
    const rfl = try pool.mkRefl(add_a_b_here);

    // eq_rect_nat(P, b_sh, c_sh, h_sh, rfl) : P(c_sh) = Eq(add a b, add a c)
    const body = try pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(
                try pool.mkApp(try pool.mkApp(eq_rect_ref, P), b_sh),
                c_sh),
            h_sh),
        rfl);

    return pool.mkLam(nat_ref, body);
}



/// Derive trans via eq_rect_nat :
///   mkTransProof(a, b, c, h1, h2) : Eq(a, c)
/// ou h1 : Eq(a, b), h2 : Eq(b, c).
/// Construction : eq_rect_nat(Lx. Eq(a, x), b, c, h2, h1).
pub fn mkTransProof(pool: *TermPool, a: u32, b: u32, c: u32, h1: u32, h2: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const eq_rect_ref = try pool.mkRef("eq_rect_nat");

    // P = Lx. Eq(a, x) -- sous le Lx, a est shift +1.
    const a_sh = try shift(pool, a, 0, 1);
    const P = try pool.mkLam(nat_ref,
        try pool.mkEq(a_sh, try pool.mkVar(0)));

    // eq_rect_nat(P, b, c, h2, h1) : P(c) = Eq(a, c)
    return pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(
                try pool.mkApp(try pool.mkApp(eq_rect_ref, P), b),
                c),
            h2),
        h1);
}

/// Derive sym via eq_rect_nat :
///   mkSymProof(a, b, h) : Eq(b, a)
/// Construction : eq_rect_nat(Lx. Eq(x, a), a, b, h, refl(a)).
pub fn mkSymProof(pool: *TermPool, a: u32, b: u32, h: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const eq_rect_ref = try pool.mkRef("eq_rect_nat");

    // P = Lx. Eq(x, a) -- sous le Lx, a est shift +1.
    const a_sh = try shift(pool, a, 0, 1);
    const P = try pool.mkLam(nat_ref,
        try pool.mkEq(try pool.mkVar(0), a_sh));

    // refl(a) : Eq(a, a) = P(a)
    const rfl = try pool.mkRefl(a);

    // eq_rect_nat(P, a, b, h, rfl) : P(b) = Eq(b, a)
    return pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(
                try pool.mkApp(try pool.mkApp(eq_rect_ref, P), a),
                b),
            h),
        rfl);
}

/// Derive cong_succ via eq_rect_nat :
///   cong_succ(a, b, h) : Eq(succ a, succ b)
/// Construction : eq_rect_nat(Lx. Eq(succ a, succ x), a, b, h, refl(succ a))
pub fn mkCongSuccProof(pool: *TermPool, a: u32, b: u32, h: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const eq_rect_ref = try pool.mkRef("eq_rect_nat");

    // P = Lx. Eq(succ a, succ x)
    // Sous Lx : var(0)=x. a doit etre shifte +1.
    const a_sh = try shift(pool, a, 0, 1);
    const succ_a_sh = try pool.mkSucc(a_sh);
    const P_body = try pool.mkEq(succ_a_sh, try pool.mkSucc(try pool.mkVar(0)));
    const P = try pool.mkLam(nat_ref, P_body);

    // refl(succ a) : Eq(succ a, succ a) = P(a)
    const rfl = try pool.mkRefl(try pool.mkSucc(a));

    // eq_rect_nat(P, a, b, h, rfl) : P(b) = Eq(succ a, succ b)
    return pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(
                try pool.mkApp(try pool.mkApp(eq_rect_ref, P), a),
                b),
            h),
        rfl);
}

/// Construit un proof term pour add_comm :
///   Pi n m. Eq(add n m, add m n)
/// Prove add(n, zero) = n by induction. This is intentionally a proof
/// term, not a reduction rule in eval().
pub fn mkAddZeroRightProof(pool: *TermPool, n: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const nat_ind_ref = try pool.mkRef("nat_ind");
    const zero = try pool.mkZero();

    // P(n) = Eq(add(n, zero), n)
    const P = try pool.mkLam(nat_ref,
        try pool.mkEq(
            try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), zero),
            try pool.mkVar(0)));

    // Base: add(zero, zero) reduces definitionally to zero.
    const base = try pool.mkRefl(zero);

    // Step under [ih, k]: add(succ(k), zero) reduces to succ(add(k,zero)).
    const add_k_zero = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(1)), zero);
    const k = try pool.mkVar(1);
    const ih = try pool.mkVar(0);
    const step_inner = try mkCongSuccProof(pool, add_k_zero, k, ih);
    // The domain of the inner lambda is formed under [k] alone:
    // k is var(0) there, not var(1) from the body context [k, ih].
    const ih_type = try pool.mkApp(P, try pool.mkVar(0));
    const step = try pool.mkLam(nat_ref, try pool.mkLam(ih_type, step_inner));

    const proof = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base),
        step);
    return pool.mkApp(proof, n);
}

pub fn mkAddCommProof(pool: *TermPool, n: u32, m_arg: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const nat_ind_ref = try pool.mkRef("nat_ind");

    // P = Ln. Pi m. Eq(add n m, add m n)
    const P_body = try pool.mkPi(nat_ref,
        try pool.mkEq(
            try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(1)), try pool.mkVar(0)),
            try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), try pool.mkVar(1))));
    const P = try pool.mkLam(nat_ref, P_body);

    // Base: add(0,m) reduces to m; symmetry of the inductively
    // derived add(m,0)=m supplies the other direction.
    const zero = try pool.mkZero();
    const add_m_zero = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), zero);
    const add_m_zero_proof = try mkAddZeroRightProof(pool, try pool.mkVar(0));
    const base_inner = try mkSymProof(pool, add_m_zero, try pool.mkVar(0), add_m_zero_proof);
    const base = try pool.mkLam(nat_ref, base_inner);

    // step = Lk. Lih:P(k). Lm. trans(...)
    // Sous Lk,Lih,Lm : var(0)=m, var(1)=ih, var(2)=k
    const add_k_m = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(2)), try pool.mkVar(0));
    const add_m_k = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), try pool.mkVar(2));
    const succ_add_k_m = try pool.mkSucc(add_k_m);
    const succ_add_m_k = try pool.mkSucc(add_m_k);
    const add_m_succ_k = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), try pool.mkSucc(try pool.mkVar(2)));

    const ih_m = try pool.mkApp(try pool.mkVar(1), try pool.mkVar(0));
    const p1 = try mkCongSuccProof(pool, add_k_m, add_m_k, ih_m);
    const asr = try mkAddSuccRightProof(pool, try pool.mkVar(0), try pool.mkVar(2));
    const p2 = try mkSymProof(pool, add_m_succ_k, succ_add_m_k, asr);
    const step_inner = try mkTransProof(pool, succ_add_k_m, succ_add_m_k, add_m_succ_k, p1, p2);

    const ih_type = try pool.mkApp(P, try pool.mkVar(0));
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(ih_type,
            try pool.mkLam(nat_ref, step_inner)));

    const proof_term = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step);

    return pool.mkApp(try pool.mkApp(proof_term, n), m_arg);
}


/// Construit un proof term pour mul_zero_right :
///   Pi n. Eq(mul n zero, zero)
pub fn mkMulZeroRightProof(pool: *TermPool, n: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const mul_ref = try pool.mkRef("mul");
    const nat_ind_ref = try pool.mkRef("nat_ind");
    const zero = try pool.mkZero();

    // P = Ln. Eq(mul n zero, zero)
    const P_body = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(0)), zero),
        zero);
    const P = try pool.mkLam(nat_ref, P_body);

    // base = refl(zero)
    const base = try pool.mkRefl(zero);

    // Under [ih, k], ih : Eq(mul(k,0), 0). The recursive delta
    // rule gives mul(succ(k),0) = add(0,mul(k,0)), which reduces
    // definitionally to mul(k,0); the induction step is exactly ih.
    const ih = try pool.mkVar(0);
    const ih_type = try pool.mkApp(P, try pool.mkVar(0));
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(ih_type, ih));

    const proof_term = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step);

    return pool.mkApp(proof_term, n);
}



/// Construit un proof term pour distrib :
///   Pi a b c. Eq(mul a (add b c), add (mul a b) (mul a c))
/// Induction sur b.
pub fn mkDistribProof(pool: *TermPool, a_arg: u32, b_arg: u32, c_arg: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const mul_ref = try pool.mkRef("mul");
    const nat_ind_ref = try pool.mkRef("nat_ind");

    // P = Lb. Pi a. Pi c. Eq(mul a (add b c), add (mul a b) (mul a c))
    // Sous Lb : var(0)=b
    // Sous Pi a : var(0)=a, var(1)=b
    // Sous Pi c : var(0)=c, var(1)=a, var(2)=b
    const P_body = try pool.mkPi(nat_ref,
        try pool.mkPi(nat_ref,
            try pool.mkEq(
                try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(1)),
                    try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(2)), try pool.mkVar(0))),
                try pool.mkApp(try pool.mkApp(add_ref,
                    try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(1)), try pool.mkVar(2))),
                    try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(1)), try pool.mkVar(0))))));
    const P = try pool.mkLam(nat_ref, P_body);

    // base = La. Lc. refl(mul a c)
    // Sous La : var(0)=a. Sous Lc : var(0)=c, var(1)=a
    const base = try pool.mkLam(nat_ref,
        try pool.mkLam(nat_ref,
            try pool.mkRefl(try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(1)), try pool.mkVar(0)))));

    // step : Lb. Lih:P(b). La. Lc. ...
    // Sous Lb,Lih,La,Lc : var(0)=c, var(1)=a, var(2)=ih, var(3)=b
    const b = try pool.mkVar(3);
    const a = try pool.mkVar(1);
    const c = try pool.mkVar(0);
    const X = try pool.mkApp(try pool.mkApp(mul_ref, a), b);
    const Y = try pool.mkApp(try pool.mkApp(mul_ref, a), c);
    const add_b_c = try pool.mkApp(try pool.mkApp(add_ref, b), c);
    const succ_add_b_c = try pool.mkSucc(add_b_c);
    const mul_a_succ_add_b_c = try pool.mkApp(try pool.mkApp(mul_ref, a), succ_add_b_c);
    const mul_a_add_b_c = try pool.mkApp(try pool.mkApp(mul_ref, a), add_b_c);
    const add_mul_a_add_b_c_a = try pool.mkApp(try pool.mkApp(add_ref, mul_a_add_b_c), a);
    const add_X_Y = try pool.mkApp(try pool.mkApp(add_ref, X), Y);
    const add_add_X_Y_a = try pool.mkApp(try pool.mkApp(add_ref, add_X_Y), a);
    const add_X_add_Y_a = try pool.mkApp(try pool.mkApp(add_ref, X), try pool.mkApp(try pool.mkApp(add_ref, Y), a));
    const add_Y_a = try pool.mkApp(try pool.mkApp(add_ref, Y), a);
    const add_a_Y = try pool.mkApp(try pool.mkApp(add_ref, a), Y);
    const add_X_add_a_Y = try pool.mkApp(try pool.mkApp(add_ref, X), add_a_Y);
    const add_add_X_a_Y = try pool.mkApp(try pool.mkApp(add_ref, try pool.mkApp(try pool.mkApp(add_ref, X), a)), Y);
    const add_X_a = try pool.mkApp(try pool.mkApp(add_ref, X), a);
    const mul_a_succ_b = try pool.mkApp(try pool.mkApp(mul_ref, a), try pool.mkSucc(b));
    const add_mul_a_succ_b_Y = try pool.mkApp(try pool.mkApp(add_ref, mul_a_succ_b), Y);

    // 1. h_lhs = mkMulSuccRightProof(a, add b c)
    const h_lhs = try mkMulSuccRightProof(pool, a, add_b_c);

    // 2. h_ih = cong_add_r(mul a (add b c), add X Y, ih a c, a)
    // ih a c = app(app(var(2), a), c)
    const ih_ac = try pool.mkApp(try pool.mkApp(try pool.mkVar(2), a), c);
    const h_ih = try pool.mkApp(
        try mkCongAddRProof(pool, mul_a_add_b_c, add_X_Y, ih_ac),
        a);

    // 3. h_lhs' = trans(mul_a_succ_add_b_c, add_mul_a_add_b_c_a, add_add_X_Y_a, h_lhs, h_ih)
    const h_lhs_p = try mkTransProof(pool, mul_a_succ_add_b_c, add_mul_a_add_b_c_a, add_add_X_Y_a, h_lhs, h_ih);

    // 4. add (add X Y) a -> add (add X a) Y
    //   h_assoc1 = mkAddAssocProof(X, Y, a) : Eq(add (add X Y) a, add X (add Y a))
    //   h_comm = mkAddCommProof(Y, a) : Eq(add Y a, add a Y)
    //   h_cong_c = cong_add_l(add Y a, add a Y, h_comm, X)
    //             : Eq(add X (add Y a), add X (add a Y))
    //   h_assoc2 = sym(mkAddAssocProof(X, a, Y))
    //             : Eq(add X (add a Y), add (add X a) Y)
    const h_assoc1 = try mkAddAssocProof(pool, X, Y, a);
    const h_comm = try mkAddCommProof(pool, Y, a);
    const h_cong_c = try pool.mkApp(
        try mkCongAddLProof(pool, add_Y_a, add_a_Y, h_comm),
        X);
    const h_assoc2_raw = try mkAddAssocProof(pool, X, a, Y);
    const h_assoc2 = try mkSymProof(pool, add_add_X_a_Y, add_X_add_a_Y, h_assoc2_raw);

    // h_mid = trans(add_add_X_Y_a, add_X_add_Y_a, add_X_add_a_Y, h_assoc1, h_cong_c)
    const h_mid = try mkTransProof(pool, add_add_X_Y_a, add_X_add_Y_a, add_X_add_a_Y, h_assoc1, h_cong_c);

    // h_mid2 = trans(add_add_X_Y_a, add_X_add_a_Y, add_add_X_a_Y, h_mid, h_assoc2)
    const h_mid2 = try mkTransProof(pool, add_add_X_Y_a, add_X_add_a_Y, add_add_X_a_Y, h_mid, h_assoc2);

    // h_lhs'' = trans(mul_a_succ_add_b_c, add_add_X_Y_a, add_add_X_a_Y, h_lhs_p, h_mid2)
    const h_lhs_pp = try mkTransProof(pool, mul_a_succ_add_b_c, add_add_X_Y_a, add_add_X_a_Y, h_lhs_p, h_mid2);

    // 5. add (add X a) Y -> add (mul a (succ b)) Y
    //   h_msr = mkMulSuccRightProof(a, b) : Eq(mul a (succ b), add X a)
    //   h_msr_sym = sym(h_msr) : Eq(add X a, mul a (succ b))
    //   h_cong2 = cong_add_l(add X a, mul a (succ b), h_msr_sym, Y)
    const h_msr = try mkMulSuccRightProof(pool, a, b);
    const h_msr_sym = try mkSymProof(pool, mul_a_succ_b, add_X_a, h_msr);
    const h_cong2 = try pool.mkApp(
        try mkCongAddRProof(pool, add_X_a, mul_a_succ_b, h_msr_sym),
        Y);

    // h_final = trans(mul_a_succ_add_b_c, add_add_X_a_Y, add_mul_a_succ_b_Y, h_lhs_pp, h_cong2)
    const h_final = try mkTransProof(pool, mul_a_succ_add_b_c, add_add_X_a_Y, add_mul_a_succ_b_Y, h_lhs_pp, h_cong2);

    // ih_type : sous [b] seul, b = var(0)
    const ih_type = try pool.mkApp(P, try pool.mkVar(0));
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(ih_type,
            try pool.mkLam(nat_ref,
                try pool.mkLam(nat_ref, h_final))));

    const proof_term = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step);

    // L'ordre de P est Pi b. Pi a. Pi c. donc appliquer b puis a puis c.
    return pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(proof_term, b_arg), a_arg),
        c_arg);
}

/// Construit un proof term pour mul_comm :
///   Pi n m. Eq(mul n m, mul m n)
pub fn mkMulCommProof(pool: *TermPool, n: u32, m_arg: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const mul_ref = try pool.mkRef("mul");
    const add_ref = try pool.mkRef("add");
    const nat_ind_ref = try pool.mkRef("nat_ind");

    // P = Ln. Pi m. Eq(mul n m, mul m n)
    const P_body = try pool.mkPi(nat_ref,
        try pool.mkEq(
            try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(1)), try pool.mkVar(0)),
            try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(0)), try pool.mkVar(1))));
    const P = try pool.mkLam(nat_ref, P_body);

    // base = Lm. sym(mkMulZeroRightProof(m))
    //   : Eq(zero, mul m zero)
    //   ≡ Eq(mul zero m, mul m zero) par delta sur LHS
    const m_var = try pool.mkVar(0);
    const zero_proof = try mkMulZeroRightProof(pool, m_var);
    const mul_m_zero = try pool.mkApp(try pool.mkApp(mul_ref, m_var), try pool.mkZero());
    const zero_term = try pool.mkZero();
    const base_body = try mkSymProof(pool, mul_m_zero, zero_term, zero_proof);
    const base = try pool.mkLam(nat_ref, base_body);

    // step = Lk. Lih:P(k). Lm. trans(...)
    // Sous Lk,Lih,Lm : var(0)=m, var(1)=ih, var(2)=k
    const k = try pool.mkVar(2);
    const m = try pool.mkVar(0);
    const mul_k_m = try pool.mkApp(try pool.mkApp(mul_ref, k), m);
    const mul_m_k = try pool.mkApp(try pool.mkApp(mul_ref, m), k);
    const add_m_mul_k_m = try pool.mkApp(try pool.mkApp(add_ref, m), mul_k_m);
    const add_m_mul_m_k = try pool.mkApp(try pool.mkApp(add_ref, m), mul_m_k);
    const add_mul_m_k_m = try pool.mkApp(try pool.mkApp(add_ref, mul_m_k), m);
    const mul_m_succ_k = try pool.mkApp(try pool.mkApp(mul_ref, m), try pool.mkSucc(k));

    // h1 = cong_add_l(mul k m, mul m k, ih m, m)
    const ih_m = try pool.mkApp(try pool.mkVar(1), m);
    const h1 = try pool.mkApp(
        try mkCongAddLProof(pool, mul_k_m, mul_m_k, ih_m),
        m);

    // hcomm = mkAddCommProof(m, mul m k) : Eq(add m (mul m k), add (mul m k) m)
    const hcomm = try mkAddCommProof(pool, m, mul_m_k);

    // pre = trans(add_m_mul_k_m, add_m_mul_m_k, add_mul_m_k_m, h1, hcomm)
    const pre = try mkTransProof(pool, add_m_mul_k_m, add_m_mul_m_k, add_mul_m_k_m, h1, hcomm);

    // asr = mkMulSuccRightProof(m, k) : Eq(mul m (succ k), add (mul m k) m)
    const asr = try mkMulSuccRightProof(pool, m, k);
    const asr_sym = try mkSymProof(pool, mul_m_succ_k, add_mul_m_k_m, asr);

    // step_inner = trans(add_m_mul_k_m, add_mul_m_k_m, mul_m_succ_k, pre, asr_sym)
    //   : Eq(add m (mul k m), mul m (succ k))
    //   ≡ Eq(mul (succ k) m, mul m (succ k)) par delta
    const step_inner = try mkTransProof(pool, add_m_mul_k_m, add_mul_m_k_m, mul_m_succ_k, pre, asr_sym);

    // ih_type : sous [k] seul, k = var(0)
    const ih_type = try pool.mkApp(P, try pool.mkVar(0));
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(ih_type,
            try pool.mkLam(nat_ref, step_inner)));

    const proof_term = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step);

    return pool.mkApp(try pool.mkApp(proof_term, n), m_arg);
}

/// Construit un proof term pour mul_succ_right :
///   Pi n m. Eq(mul n (succ m), add (mul n m) n)
pub fn mkMulSuccRightProof(pool: *TermPool, n: u32, m_arg: u32) !u32 {
    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const mul_ref = try pool.mkRef("mul");
    const nat_ind_ref = try pool.mkRef("nat_ind");

    // P = Ln. Pi m. Eq(mul n (succ m), add (mul n m) n)
    const P_body = try pool.mkPi(nat_ref,
        try pool.mkEq(
            try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(1)), try pool.mkSucc(try pool.mkVar(0))),
            try pool.mkApp(try pool.mkApp(add_ref,
                try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(1)), try pool.mkVar(0))),
                try pool.mkVar(1))));
    const P = try pool.mkLam(nat_ref, P_body);

    // base = Lm. refl(zero)
    const zero = try pool.mkZero();
    const base = try pool.mkLam(nat_ref, try pool.mkRefl(zero));

    // step : Lk. Lih:P(k). Lm. ...
    // Sous Lk,Lih,Lm : var(0)=m, var(1)=ih, var(2)=k
    const k = try pool.mkVar(2);
    const m = try pool.mkVar(0);
    const X = try pool.mkApp(try pool.mkApp(mul_ref, k), m);
    const mul_k_succ_m = try pool.mkApp(try pool.mkApp(mul_ref, k), try pool.mkSucc(m));
    const add_X_k = try pool.mkApp(try pool.mkApp(add_ref, X), k);
    const add_m_mul_k_succ_m = try pool.mkApp(try pool.mkApp(add_ref, m), mul_k_succ_m);
    const add_m_add_X_k = try pool.mkApp(try pool.mkApp(add_ref, m), add_X_k);
    const succ_add_m_mul_k_succ_m = try pool.mkSucc(add_m_mul_k_succ_m);
    const succ_add_m_add_X_k = try pool.mkSucc(add_m_add_X_k);
    const add_m_X_k = try pool.mkApp(try pool.mkApp(add_ref, m), X);
    const add_add_m_X_k = try pool.mkApp(try pool.mkApp(add_ref, add_m_X_k), k);
    const succ_add_add_m_X_k = try pool.mkSucc(add_add_m_X_k);

    const ih_m = try pool.mkApp(try pool.mkVar(1), m);
    const h1 = try pool.mkApp(
        try mkCongAddLProof(pool, mul_k_succ_m, add_X_k, ih_m),
        m);
    const h1_prime = try mkCongSuccProof(pool, add_m_mul_k_succ_m, add_m_add_X_k, h1);

    const assoc_m = try mkAddAssocProof(pool, m, X, k);
    const sym_assoc = try mkSymProof(pool, add_add_m_X_k, add_m_add_X_k, assoc_m);
    const h2 = try mkCongSuccProof(pool, add_m_add_X_k, add_add_m_X_k, sym_assoc);

    const step_inner_23 = try mkTransProof(pool, succ_add_m_mul_k_succ_m, succ_add_m_add_X_k, succ_add_add_m_X_k, h1_prime, h2);

    const add_add_m_X_succ_k = try pool.mkApp(
        try pool.mkApp(add_ref, add_m_X_k), try pool.mkSucc(k));
    const asr_proof = try mkAddSuccRightProof(pool, add_m_X_k, k);
    const h3 = try mkSymProof(pool, add_add_m_X_succ_k, succ_add_add_m_X_k, asr_proof);

    const step_inner = try mkTransProof(pool, succ_add_m_mul_k_succ_m, succ_add_add_m_X_k, add_add_m_X_succ_k, step_inner_23, h3);

    // ih_type : sous [k] seulement, k = var(0)
    const ih_type = try pool.mkApp(P, try pool.mkVar(0));
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(ih_type,
            try pool.mkLam(nat_ref, step_inner)));

    const proof_term = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step);

    return pool.mkApp(try pool.mkApp(proof_term, n), m_arg);
}

/// Validate the complete pool before the trusted verifier traverses it.
///
/// Pool construction is append-only: every child must have a smaller index
/// than its parent. This gives an acyclic graph and permits a linear-time
/// depth check without recursive traversal. The bound also protects the
/// recursive evaluator/type checker from adversarially deep terms.
fn validatePool(pool: *const TermPool, proof_term: u32, theorem_type: u32) KernelError!bool {
    const terms = pool.innerConst().terms.items;
    if (terms.len == 0 or terms.len > MAX_TERM_COUNT) return false;
    if (proof_term >= terms.len or theorem_type >= terms.len) return false;

    const depths = pool.innerConst().allocator.alloc(u16, terms.len) catch return KernelError.OutOfMemory;
    defer pool.innerConst().allocator.free(depths);

    for (terms, 0..) |term, i| {
        const index: u32 = @intCast(i);
        var child_depth: u16 = 0;

        const check_child = struct {
            fn run(raw: u64, parent: u32, all_depths: []const u16, max_depth: *u16) bool {
                if (raw > std.math.maxInt(u32)) return false;
                const child: u32 = @intCast(raw);
                if (child >= parent) return false;
                max_depth.* = @max(max_depth.*, all_depths[child]);
                return true;
            }
        }.run;

        switch (term.tag) {
            .app, .lam, .pi, .eq => {
                if (!check_child(term.payload, index, depths, &child_depth)) return false;
                if (!check_child(term.payload2, index, depths, &child_depth)) return false;
            },
            .nat_succ, .refl => {
                if (!check_child(term.payload, index, depths, &child_depth)) return false;
            },
            .var_ => {
                // A De Bruijn index cannot exceed the accepted term/context depth.
                if (term.payload > MAX_TERM_DEPTH) return false;
            },
            .type_ => {
                if (term.payload >= MAX_UNIVERSE_LEVEL) return false;
            },
            .ref => {
                if (term.payload > std.math.maxInt(u32)) return false;
                if (term.payload >= pool.innerConst().symbols.items.len) return false;
            },
            .nat_zero => {},
        }

        const depth = child_depth + 1;
        if (depth > MAX_TERM_DEPTH) return false;
        depths[i] = depth;
    }

    const state = pool.innerConst();
    if (state.symbol_index.count() != state.symbols.items.len) return false;
    for (state.symbols.items, 0..) |name, i| {
        if (name.len == 0 or name.len > MAX_SYMBOL_NAME_BYTES) return false;
        const indexed_id = state.symbol_index.get(name) orelse return false;
        if (indexed_id != @as(u32, @intCast(i))) return false;
    }

    for (pool.innerConst().axioms.items, 0..) |axiom, i| {
        if (axiom.type_idx >= terms.len) return false;
        if (axiom.symbol_id >= pool.innerConst().symbols.items.len) return false;
        for (pool.innerConst().axioms.items[i + 1 ..]) |later| {
            if (axiom.symbol_id == later.symbol_id) return false;
        }
    }

    var delta_it = pool.innerConst().delta_schemes.iterator();
    while (delta_it.next()) |entry| {
        const symbol_id = entry.key_ptr.*;
        if (symbol_id >= pool.innerConst().symbols.items.len) return false;
        if (pool.lookupAxiom(symbol_id) == null) return false;
        const name = pool.innerConst().symbols.items[symbol_id];
        const binding_ok = switch (entry.value_ptr.*) {
            .peano_add => std.mem.eql(u8, name, "add"),
            .peano_mul => std.mem.eql(u8, name, "mul"),
        };
        if (!binding_ok) return false;
    }
    return true;
}

/// Top-level verification: check that `proof_term` has type `theorem_type`.
/// The complete term pool is validated before any unchecked internal access.
pub fn verify(pool: *TermPool, proof_term: u32, theorem_type: u32) KernelError!bool {
    if (!try validatePool(pool, proof_term, theorem_type)) return false;
    const owns_budget = beginBudget(pool);
    defer endBudget(pool, owns_budget);
    var ctx = Context.init(pool.inner().allocator);
    defer ctx.deinit();
    for (pool.inner().axioms.items) |axiom| {
        checkIsType(pool, &ctx, axiom.type_idx) catch |err| {
            if (err == KernelError.ReductionFuelExceeded or err == KernelError.OutOfMemory) return err;
            return false;
        };
    }
    check(pool, &ctx, proof_term, theorem_type) catch |err| {
        if (err == KernelError.ReductionFuelExceeded or err == KernelError.OutOfMemory) return err;
        return false;
    };
    return true;
}

test "kernel sanity" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const type0 = try pool.mkType(0);
    const pi_id = try pool.mkPi(type0, type0);
    const inferred = try infer(pool, &ctx, pi_id);
    const node = pool.inner().terms.items[inferred];
    try std.testing.expectEqual(@as(u64, 1), node.payload);
}

test "Pi rule: Type(i) x Type(j) : Type(max(i,j)+1)" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const t0 = try pool.mkType(0);
    const t3 = try pool.mkType(3);
    const t7 = try pool.mkType(7);

    // Π(Type(0), Type(0)) : Type(1)
    {
        const pi = try pool.mkPi(t0, t0);
        const inferred = try infer(pool, &ctx, pi);
        const node = pool.inner().terms.items[inferred];
        try std.testing.expectEqual(TermTag.type_, node.tag);
        try std.testing.expectEqual(@as(u64, 1), node.payload);
    }

    // Π(Type(3), Type(7)) : Type(8) — pas Type(0)
    {
        const pi = try pool.mkPi(t3, t7);
        const inferred = try infer(pool, &ctx, pi);
        const node = pool.inner().terms.items[inferred];
        try std.testing.expectEqual(TermTag.type_, node.tag);
        try std.testing.expectEqual(@as(u64, 8), node.payload);
    }
}

test "refl: Eq(Type(0), Type(0)) accepted" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const t0 = try pool.mkType(0);
    const refl_t0 = try pool.mkRefl(t0);
    const eq_t0_t0 = try pool.mkEq(t0, t0);

    try check(pool, &ctx, refl_t0, eq_t0_t0);
    try std.testing.expect(try verify(pool, refl_t0, eq_t0_t0));
}

test "type mismatch: refl(Type(0)) rejected against Eq(Type(0), Type(1))" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const t0 = try pool.mkType(0);
    const t1 = try pool.mkType(1);
    const refl_t0 = try pool.mkRefl(t0);
    const eq_t0_t1 = try pool.mkEq(t0, t1);

    try std.testing.expectError(
        KernelError.TypeMismatch,
        check(pool, &ctx, refl_t0, eq_t0_t1),
    );
    try std.testing.expect(!try verify(pool, refl_t0, eq_t0_t1));
}

test "lam: λx:Type(0). x : Π(x:Type(0)). Type(0)" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const t0 = try pool.mkType(0);
    const v0 = try pool.mkVar(0);
    const lam = try pool.mkLam(t0, v0);
    const inferred = try infer(pool, &ctx, lam);
    const node = pool.inner().terms.items[inferred];
    try std.testing.expectEqual(TermTag.pi, node.tag);
}

test "impredicativity closed: Π(Type(0), Type(0)) is not Type(0)" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const t0 = try pool.mkType(0);
    const pi = try pool.mkPi(t0, t0);
    const inferred = try infer(pool, &ctx, pi);
    const node = pool.inner().terms.items[inferred];
    try std.testing.expect(node.tag == .type_);
    try std.testing.expect(node.payload != 0); // doit être > 0
}

test "Eq : Type(0)" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const t0 = try pool.mkType(0);
    const eq = try pool.mkEq(t0, t0);
    const inferred = try infer(pool, &ctx, eq);
    const node = pool.inner().terms.items[inferred];
    try std.testing.expectEqual(TermTag.type_, node.tag);
    // Eq(Type(0), Type(0)) lives in Type(1), not Type(0).
    try std.testing.expectEqual(@as(u64, 1), node.payload);
}

test "Kernel - Allocation et conversion élémentaire" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();

    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    // Type(0)
    const type0 = try pool.mkType(0);

    // Vérification de la conversion Type(0) == Type(0)
    const is_conv = try convertible(pool, type0, type0);
    try std.testing.expect(is_conv);
}

test "Kernel - Inférence du type d'un Univers" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();

    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    // Type(0) a pour type Type(1)
    const type0 = try pool.mkType(0);
    const inferred_ty = try infer(pool, &ctx, type0);

    const ty_obj = pool.get(inferred_ty);
    try std.testing.expectEqual(TermTag.type_, ty_obj.tag);
    try std.testing.expectEqual(@as(u64, 1), ty_obj.payload);
}

test "Kernel - Échec de typage (TypeMismatch)" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();

    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const type0 = try pool.mkType(0);

    // On s'attend à TypeMismatch si on vérifie Type(0) contre Type(0) alors qu'il vaut Type(1)
    const result = check(pool, &ctx, type0, type0);
    try std.testing.expectError(KernelError.TypeMismatch, result);
}
test "add_comm via nat_ind" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const zero = try pool.mkZero();

    const proof = try mkAddCommProof(pool, zero, zero);
    const expected = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref, zero), zero),
        try pool.mkApp(try pool.mkApp(add_ref, zero), zero));
    const ok = try verify(pool, proof, expected);
    std.debug.print("[SANITY] add_comm: type_check={}\n", .{ok});
    try std.testing.expect(ok);
}

test "add_zero_right derivable (delta + nat_ind)" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const nat_ind_ref = try pool.mkRef("nat_ind");
    const zero = try pool.mkZero();

    // P = Lm n. Eq(add n zero, n)
    const P_body = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), zero),
        try pool.mkVar(0));
    const P = try pool.mkLam(nat_ref, P_body);

    // base = refl(zero) : Eq(zero,zero) convertible a Eq(add zero zero, zero)
    const base = try pool.mkRefl(zero);

    // step = Lk. Lih:P(k). refl(succ k)
    // Sous Lk,Lih : var(0)=ih, var(1)=k
    // P(succ k) = Eq(add(succ k) zero, succ k) -delta-> Eq(succ k, succ k)
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(try pool.mkApp(P, try pool.mkVar(0)),
            try pool.mkRefl(try pool.mkSucc(try pool.mkVar(1)))));

    const proof_term = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step);

    // theorem_type = Pi n. Eq(add n zero, n)
    const theorem_type = try pool.mkPi(nat_ref,
        try pool.mkEq(
            try pool.mkApp(try pool.mkApp(add_ref, try pool.mkVar(0)), zero),
            try pool.mkVar(0)));

    const ok = try verify(pool, proof_term, theorem_type);
    std.debug.print("[SANITY] add_zero_right: type_check={}\n", .{ok});
    try std.testing.expect(ok);
}
test "add_succ_right derivable via nat_ind" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const zero = try pool.mkZero();

    const proof = try mkAddSuccRightProof(pool, zero, zero);
    const expected = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref, zero), try pool.mkSucc(zero)),
        try pool.mkSucc(try pool.mkApp(try pool.mkApp(add_ref, zero), zero)));
    const ok = try verify(pool, proof, expected);
    std.debug.print("[SANITY] add_succ_right: type_check={}\n", .{ok});
    try std.testing.expect(ok);
}

test "mul_zero_right derivable via nat_ind" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const nat_ref = try pool.mkRef("Nat");
    const mul_ref = try pool.mkRef("mul");
    const nat_ind_ref = try pool.mkRef("nat_ind");
    const zero = try pool.mkZero();

    // P = Lm n. Eq(mul n zero, zero)
    const P_body = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(0)), zero),
        zero);
    const P = try pool.mkLam(nat_ref, P_body);

    // base = refl(zero)
    const base = try pool.mkRefl(zero);

    // step = Lk. Lih:P(k). ih
    // Sous Lk,Lih : var(0)=ih, var(1)=k
    const step = try pool.mkLam(nat_ref,
        try pool.mkLam(try pool.mkApp(P, try pool.mkVar(0)),
            try pool.mkVar(0)));

    const proof_term = try pool.mkApp(
        try pool.mkApp(try pool.mkApp(nat_ind_ref, P), base), step);

    const theorem_type = try pool.mkPi(nat_ref,
        try pool.mkEq(
            try pool.mkApp(try pool.mkApp(mul_ref, try pool.mkVar(0)), zero),
            zero));

    const ok = try verify(pool, proof_term, theorem_type);
    std.debug.print("[SANITY] mul_zero_right: type_check={}\n", .{ok});
    try std.testing.expect(ok);
}


test "mul delta-reduction: 2*3 = 6" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const mul_ref = try pool.mkRef("mul");
    const zero = try pool.mkZero();
    const one = try pool.mkSucc(zero);
    const two = try pool.mkSucc(one);
    const three = try pool.mkSucc(two);
    // 6 = succ^3(three)
    const six = try pool.mkSucc(try pool.mkSucc(try pool.mkSucc(three)));

    const expr = try pool.mkApp(try pool.mkApp(mul_ref, two), three);
    const result = try eval(pool, expr);
    const expected = try eval(pool, six);
    const ok = try convertible(pool, result, expected);
    try std.testing.expect(ok);
}


test "add_assoc derivable via nat_ind" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const zero = try pool.mkZero();

    // proof = mkAddAssocProof(zero, zero, zero)
    // -> Eq(add (add zero zero) zero, add zero (add zero zero))
    //    convertible a Eq(zero, zero) par delta
    const proof = try mkAddAssocProof(pool, zero, zero, zero);

    const expected = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref,
            try pool.mkApp(try pool.mkApp(add_ref, zero), zero)), zero),
        try pool.mkApp(try pool.mkApp(add_ref, zero),
            try pool.mkApp(try pool.mkApp(add_ref, zero), zero)));

    const ok = try verify(pool, proof, expected);
    std.debug.print("[SANITY] add_assoc: type_check={}\n", .{ok});
    try std.testing.expect(ok);
}

test "mul_succ_right derivable via nat_ind" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const mul_ref = try pool.mkRef("mul");
    const zero = try pool.mkZero();

    const proof = try mkMulSuccRightProof(pool, zero, zero);
    const expected = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(mul_ref, zero), try pool.mkSucc(zero)),
        try pool.mkApp(try pool.mkApp(add_ref,
            try pool.mkApp(try pool.mkApp(mul_ref, zero), zero)),
            zero));

    const ok = try verify(pool, proof, expected);
    std.debug.print("[SANITY] mul_succ_right: type_check={}\n", .{ok});
    try std.testing.expect(ok);
}


test "mul_comm derivable via nat_ind" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const mul_ref = try pool.mkRef("mul");
    const zero = try pool.mkZero();

    const proof = try mkMulCommProof(pool, zero, zero);
    const expected = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(mul_ref, zero), zero),
        try pool.mkApp(try pool.mkApp(mul_ref, zero), zero));
    const ok = try verify(pool, proof, expected);
    std.debug.print("[SANITY] mul_comm: type_check={}\n", .{ok});
    try std.testing.expect(ok);
}


test "distrib derivable via nat_ind" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const mul_ref = try pool.mkRef("mul");
    const zero = try pool.mkZero();

    const proof = try mkDistribProof(pool, zero, zero, zero);
    const expected = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(mul_ref, zero),
            try pool.mkApp(try pool.mkApp(add_ref, zero), zero)),
        try pool.mkApp(try pool.mkApp(add_ref,
            try pool.mkApp(try pool.mkApp(mul_ref, zero), zero)),
            try pool.mkApp(try pool.mkApp(mul_ref, zero), zero)));

    const ok = try verify(pool, proof, expected);
    std.debug.print("[SANITY] distrib: type_check={}\n", .{ok});
    try std.testing.expect(ok);
}


test "e2e proofs on concrete naturals" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const mul_ref = try pool.mkRef("mul");
    const zero = try pool.mkZero();
    const one = try pool.mkSucc(zero);
    const two = try pool.mkSucc(one);
    const three = try pool.mkSucc(two);
    const four = try pool.mkSucc(three);

    // 1. add_comm(2, 3) : Eq(add 2 3, add 3 2)
    {
        const proof = try mkAddCommProof(pool, two, three);
        const expected = try pool.mkEq(
            try pool.mkApp(try pool.mkApp(add_ref, two), three),
            try pool.mkApp(try pool.mkApp(add_ref, three), two));
        const ok = try verify(pool, proof, expected);
        std.debug.print("[E2E] add_comm(2,3): {}\n", .{ok});
        try std.testing.expect(ok);
    }

    // 2. mul_comm(2, 3) : Eq(mul 2 3, mul 3 2)
    {
        const proof = try mkMulCommProof(pool, two, three);
        const expected = try pool.mkEq(
            try pool.mkApp(try pool.mkApp(mul_ref, two), three),
            try pool.mkApp(try pool.mkApp(mul_ref, three), two));
        const ok = try verify(pool, proof, expected);
        std.debug.print("[E2E] mul_comm(2,3): {}\n", .{ok});
        try std.testing.expect(ok);
    }

    // 3. distrib(2, 3, 4) : Eq(mul 2 (add 3 4), add (mul 2 3) (mul 2 4))
    {
        const proof = try mkDistribProof(pool, two, three, four);
        const expected = try pool.mkEq(
            try pool.mkApp(try pool.mkApp(mul_ref, two),
                try pool.mkApp(try pool.mkApp(add_ref, three), four)),
            try pool.mkApp(try pool.mkApp(add_ref,
                try pool.mkApp(try pool.mkApp(mul_ref, two), three)),
                try pool.mkApp(try pool.mkApp(mul_ref, two), four)));
        const ok = try verify(pool, proof, expected);
        std.debug.print("[E2E] distrib(2,3,4): {}\n", .{ok});
        try std.testing.expect(ok);
    }

    // 4. add_assoc(2, 3, 4) : Eq(add (add 2 3) 4, add 2 (add 3 4))
    {
        const proof = try mkAddAssocProof(pool, two, three, four);
        const expected = try pool.mkEq(
            try pool.mkApp(try pool.mkApp(add_ref,
                try pool.mkApp(try pool.mkApp(add_ref, two), three)), four),
            try pool.mkApp(try pool.mkApp(add_ref, two),
                try pool.mkApp(try pool.mkApp(add_ref, three), four)));
        const ok = try verify(pool, proof, expected);
        std.debug.print("[E2E] add_assoc(2,3,4): {}\n", .{ok});
        try std.testing.expect(ok);
    }
}


test "eq_rect_nat sanity" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const nat_ref = try pool.mkRef("Nat");
    const eq_rect_ref = try pool.mkRef("eq_rect_nat");
    const zero = try pool.mkZero();
    const rfl = try pool.mkRefl(zero);

    // P = Lx. Eq(x, zero)
    const P = try pool.mkLam(nat_ref,
        try pool.mkEq(try pool.mkVar(0), zero));

    // proof = eq_rect_nat(P, zero, zero, refl(zero), refl(zero))
    const proof = try pool.mkApp(
        try pool.mkApp(
            try pool.mkApp(
                try pool.mkApp(try pool.mkApp(eq_rect_ref, P), zero),
                zero),
            rfl),
        rfl);

    const expected = try pool.mkEq(zero, zero);
    const ok = try verify(pool, proof, expected);
    std.debug.print("[ER] eq_rect_nat zero: {}\n", .{ok});
    try std.testing.expect(ok);
}


test "cong_succ derivable via eq_rect_nat" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const zero = try pool.mkZero();
    const rfl = try pool.mkRefl(zero);

    // mkCongSuccProof(zero, zero, refl(zero)) : Eq(succ zero, succ zero)
    const proof = try mkCongSuccProof(pool, zero, zero, rfl);
    const expected = try pool.mkEq(try pool.mkSucc(zero), try pool.mkSucc(zero));
    const ok = try verify(pool, proof, expected);
    std.debug.print("[CS-DER] cong_succ(zero,zero,rfl): {}\n", .{ok});
    try std.testing.expect(ok);

    // Test non-clos : sous [Nat], mkCongSuccProof(var0, var0, refl var0)
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();
    const nat_ref = try pool.mkRef("Nat");
    try ctx.push(0, nat_ref);
    const v0 = try pool.mkVar(0);
    const rfl_v0 = try pool.mkRefl(v0);
    const proof2 = try mkCongSuccProof(pool, v0, v0, rfl_v0);
    const expected2 = try pool.mkEq(try pool.mkSucc(v0), try pool.mkSucc(v0));
    try check(pool, &ctx, proof2, expected2);
    std.debug.print("[CS-DER2] cong_succ(var0,var0,rfl v0): OK\n", .{});
}


test "cong_add_l derivable via eq_rect_nat" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const zero = try pool.mkZero();
    const rfl = try pool.mkRefl(zero);

    // mkCongAddLProof(zero, zero, refl zero) : Pi a. Eq(add a zero, add a zero)
    const proof = try mkCongAddLProof(pool, zero, zero, rfl);
    const applied = try pool.mkApp(proof, zero);
    const expected = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref, zero), zero),
        try pool.mkApp(try pool.mkApp(add_ref, zero), zero));
    const ok = try verify(pool, applied, expected);
    std.debug.print("[CAL-DER] cong_add_l(0,0,rfl)(0): {}\n", .{ok});
    try std.testing.expect(ok);

    // Non-clos : sous [Nat], mkCongAddLProof(var0,var0,rfl var0)(var0)
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();
    const nat_ref = try pool.mkRef("Nat");
    try ctx.push(0, nat_ref);
    const v0 = try pool.mkVar(0);
    const rfl_v0 = try pool.mkRefl(v0);
    const proof2 = try mkCongAddLProof(pool, v0, v0, rfl_v0);
    const applied2 = try pool.mkApp(proof2, v0);
    const expected2 = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref, v0), v0),
        try pool.mkApp(try pool.mkApp(add_ref, v0), v0));
    try check(pool, &ctx, applied2, expected2);
    std.debug.print("[CAL-DER2] cong_add_l non-close: OK\n", .{});
}

test "cong_add_r derivable via eq_rect_nat" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const nat_ref = try pool.mkRef("Nat");
    const zero = try pool.mkZero();
    const rfl = try pool.mkRefl(zero);

    // Clos
    const proof = try mkCongAddRProof(pool, zero, zero, rfl);
    const applied = try pool.mkApp(proof, zero);
    const expected = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref, zero), zero),
        try pool.mkApp(try pool.mkApp(add_ref, zero), zero));
    const ok = try verify(pool, applied, expected);
    std.debug.print("[CAR-DER] clos: {}\n", .{ok});
    try std.testing.expect(ok);

    // Non-clos
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();
    try ctx.push(0, nat_ref);
    const v0 = try pool.mkVar(0);
    const rfl_v0 = try pool.mkRefl(v0);
    const proof2 = try mkCongAddRProof(pool, v0, v0, rfl_v0);
    const applied2 = try pool.mkApp(proof2, v0);
    const expected2 = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref, v0), v0),
        try pool.mkApp(try pool.mkApp(add_ref, v0), v0));
    try check(pool, &ctx, applied2, expected2);
    std.debug.print("[CAR-DER2] non-clos: OK\n", .{});
}


test "sym derivable via eq_rect_nat" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const zero = try pool.mkZero();
    const rfl = try pool.mkRefl(zero);

    // Clos : sym(zero, zero, refl zero) : Eq(zero, zero)
    const proof = try mkSymProof(pool, zero, zero, rfl);
    const expected = try pool.mkEq(zero, zero);
    const ok = try verify(pool, proof, expected);
    std.debug.print("[SYM] clos: {}\n", .{ok});
    try std.testing.expect(ok);

    // Non-trivial : sous [n], h : Eq(add n zero, add zero n)
    // sym(add n zero, add zero n, h) : Eq(add zero n, add n zero)
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();
    try ctx.push(0, nat_ref);
    const n = try pool.mkVar(0);
    const h = try mkAddCommProof(pool, n, zero);
    const add_n_zero = try pool.mkApp(try pool.mkApp(add_ref, n), zero);
    const add_zero_n = try pool.mkApp(try pool.mkApp(add_ref, zero), n);
    const proof2 = try mkSymProof(pool, add_n_zero, add_zero_n, h);
    // Type attendu : Eq(add zero n, add n zero)
    const expected2 = try pool.mkEq(add_zero_n, add_n_zero);
    try check(pool, &ctx, proof2, expected2);
    std.debug.print("[SYM2] non-trivial (h = add_comm n 0): OK\n", .{});
}


test "trans derivable via eq_rect_nat" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const nat_ref = try pool.mkRef("Nat");
    const add_ref = try pool.mkRef("add");
    const zero = try pool.mkZero();
    const rfl = try pool.mkRefl(zero);

    // Clos : trans(zero, zero, zero, refl zero, refl zero) : Eq(zero, zero)
    const proof = try mkTransProof(pool, zero, zero, zero, rfl, rfl);
    const expected = try pool.mkEq(zero, zero);
    const ok = try verify(pool, proof, expected);
    std.debug.print("[TR] clos: {}\n", .{ok});
    try std.testing.expect(ok);

    // Non-trivial : sous [n],
    //   h1 : Eq(add n zero, add zero n)  (add_comm n 0)
    //   h2 : Eq(add zero n, add n zero)  (sym h1)
    //   trans(...) : Eq(add n zero, add n zero)
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();
    try ctx.push(0, nat_ref);
    const n = try pool.mkVar(0);
    const add_n_zero = try pool.mkApp(try pool.mkApp(add_ref, n), zero);
    const add_zero_n = try pool.mkApp(try pool.mkApp(add_ref, zero), n);
    const h1 = try mkAddCommProof(pool, n, zero);       // Eq(add n zero, add zero n)
    const h2 = try mkSymProof(pool, add_n_zero, add_zero_n, h1); // Eq(add zero n, add n zero)
    const proof2 = try mkTransProof(pool, add_n_zero, add_zero_n, add_n_zero, h1, h2);
    const expected2 = try pool.mkEq(add_n_zero, add_n_zero);
    try check(pool, &ctx, proof2, expected2);
    std.debug.print("[TR2] non-trivial (h1+h2 = add_comm puis sym): OK\n", .{});
}

test "verify rejects out-of-range child indices without panicking" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const nat_ref = try pool.mkRef("Nat");
    const malformed = try pool.alloc(.nat_succ, 0xffff, 0);
    try std.testing.expect(!(try verify(pool, malformed, nat_ref)));
}

test "verify rejects cyclic or forward term references" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const nat_ref = try pool.mkRef("Nat");
    // pool.len() is the index that alloc will assign, so this is a self-cycle.
    const malformed = try pool.alloc(.nat_succ, pool.len(), 0);
    // A child index must precede its parent. Forward/self references are invalid.
    try std.testing.expect(!(try verify(pool, malformed, nat_ref)));
}

test "verify rejects term graphs deeper than the evaluator limit" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const nat_ref = try pool.mkRef("Nat");
    var term = try pool.mkZero();
    for (0..(@as(usize, MAX_TERM_DEPTH) + 1)) |_| term = try pool.mkSucc(term);
    try std.testing.expect(!(try verify(pool, term, nat_ref)));
}

test "interned symbol identity uses exact equality and stable IDs" {
    const pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    const first = try pool.internSymbol("alpha");
    const same = try pool.internSymbol("alpha");
    const distinct = try pool.internSymbol("Alpha");
    try std.testing.expectEqual(first, same);
    try std.testing.expect(first != distinct);
}

test "axiom identities use exact interned names, not hashes" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();

    const type0 = try pool.mkType(0);
    const type1 = try pool.mkType(1);
    const alpha_id = try pool.declareAxiom("alpha", type0);
    const beta_id = try pool.internSymbol("beta");
    try std.testing.expect(alpha_id != beta_id);
    try std.testing.expectEqual(@as(?u32, type0), pool.lookupAxiom(alpha_id));
    try std.testing.expectEqual(@as(?u32, null), pool.lookupAxiom(beta_id));

    try std.testing.expectError(error.DuplicateAxiom, pool.declareAxiom("alpha", type1));
    try std.testing.expectEqual(alpha_id, try pool.declareAxiom("alpha", type0));
}

test "delta rules cannot be registered for undeclared symbols" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try std.testing.expectError(error.UnknownDeltaAxiom, pool.registerDelta("not_declared", .peano_add));
}

test "verify accepts reflexivity at universe types without general elimination" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const type0 = try pool.mkType(0);
    const equality = try pool.mkEq(type0, type0);
    const refl = try pool.mkRefl(type0);
    try std.testing.expect(try verify(pool, refl, equality));
}

test "verify rejects an ill-formed expected type" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const zero = try pool.mkZero();
    const unbound_type = try pool.mkVar(0);
    const refl = try pool.mkRefl(zero);
    try std.testing.expect(!(try verify(pool, refl, unbound_type)));
}

test "add(n, zero) is proved by nat_ind without a reduction shortcut" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const add_ref = try pool.mkRef("add");
    const zero = try pool.mkZero();
    const one = try pool.mkSucc(zero);
    const two = try pool.mkSucc(one);
    const proof = try mkAddZeroRightProof(pool, two);
    const theorem_type = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(add_ref, two), zero),
        two,
    );
    const pool_valid = try validatePool(pool, proof, theorem_type);
    std.debug.print("[ADD-ZERO-DEBUG] validatePool={}\n", .{pool_valid});
    var debug_ctx = Context.init(std.testing.allocator);
    defer debug_ctx.deinit();
    for (pool.inner().axioms.items, 0..) |axiom, index| {
        checkIsType(pool, &debug_ctx, axiom.type_idx) catch |err| {
            std.debug.print("[ADD-ZERO-DEBUG] axiom {} failed: {s}\n", .{ index, @errorName(err) });
            try std.testing.expect(false);
            return;
        };
    }
    check(pool, &debug_ctx, proof, theorem_type) catch |err| {
        std.debug.print("[ADD-ZERO-DEBUG] proof check failed: {s}\n", .{@errorName(err)});
        try std.testing.expect(false);
        return;
    };
    try std.testing.expect(try verify(pool, proof, theorem_type));
}

test "verify rejects references to unknown symbol IDs" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const nat_ref = try pool.mkRef("Nat");
    const unknown_ref = try pool.alloc(.ref, 0xffff, 0);
    try std.testing.expect(!(try verify(pool, unknown_ref, nat_ref)));
}

test "mul(n, zero) is proved by nat_ind without a reduction shortcut" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);

    const mul_ref = try pool.mkRef("mul");
    const zero = try pool.mkZero();
    const one = try pool.mkSucc(zero);
    const two = try pool.mkSucc(one);
    const proof = try mkMulZeroRightProof(pool, two);
    const theorem_type = try pool.mkEq(
        try pool.mkApp(try pool.mkApp(mul_ref, two), zero),
        zero,
    );
    try std.testing.expect(try verify(pool, proof, theorem_type));
}

test "axiom registry rejects terms that are not types" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const zero = try pool.mkZero();
    try std.testing.expectError(error.InvalidAxiomType, pool.declareAxiom("bad_axiom", zero));
}

test "verify rejects universe levels beyond the kernel bound" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const excessive_type = try pool.mkType(MAX_UNIVERSE_LEVEL);
    const proof = try pool.mkRefl(try pool.mkZero());
    try std.testing.expect(!(try verify(pool, proof, excessive_type)));
}

test "evaluator rejects excessive reduction depth" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    var term = try pool.mkZero();
    for (0..(@as(usize, MAX_TERM_DEPTH) + 1)) |_| term = try pool.mkSucc(term);
    try std.testing.expectError(error.ReductionDepthExceeded, eval(pool, term));
}

test "verify rejects excessive De Bruijn indices" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const bad_var = try pool.mkVar(std.math.maxInt(u32));
    const nat_ref = try pool.mkRef("Nat");
    try std.testing.expect(!(try verify(pool, bad_var, nat_ref)));
}

test "equality over Nat has type Type0" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    var ctx = Context.init(std.testing.allocator);
    defer ctx.deinit();

    const zero = try pool.mkZero();
    const eq = try pool.mkEq(zero, zero);
    const eq_type = try infer(pool, &ctx, eq);
    const expected = try pool.mkType(0);
    try std.testing.expect(try convertible(pool, eq_type, expected));
    try checkIsType(pool, &ctx, eq);
}

test "shift rejects negative De Bruijn indices without trapping" {
    const pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    const variable = try pool.mkVar(0);
    try std.testing.expectError(error.InvalidShift, shift(pool, variable, 0, -1));
}

test "reduction evaluator fails closed when shared fuel is exhausted" {
    const pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    const zero = try pool.mkZero();
    const app = try pool.mkApp(zero, zero);
    pool.inner().fuel_remaining = 1;
    try std.testing.expectError(error.ReductionFuelExceeded, evalAtDepth(pool, app, 0));
}

test "symbol table rejects empty and oversized names" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try std.testing.expectError(error.InvalidSymbolName, pool.mkRef(""));
    const oversized = try std.testing.allocator.alloc(u8, MAX_SYMBOL_NAME_BYTES + 1);
    defer std.testing.allocator.free(oversized);
    @memset(oversized, 'x');
    try std.testing.expectError(error.InvalidSymbolName, pool.mkRef(oversized));
}

test "verify rejects duplicate symbol identities injected into the pool" {
    var pool = try TermPool.init(std.testing.allocator);
    defer pool.deinit();
    try initNatAxioms(pool);
    const zero = try pool.mkZero();
    const equality = try pool.mkEq(zero, zero);
    const proof = try pool.mkRefl(zero);
    const duplicate = try std.testing.allocator.dupe(u8, "Nat");
    try pool.inner().symbols.append(pool.inner().allocator, duplicate);
    try std.testing.expect(!(try verify(pool, proof, equality)));
}
