const std = @import("std");
const proof_status = @import("proof_status");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;
const Sym = expr.Sym;
const canon = @import("canon");
const platform = @import("platform");
const engine_expr = @import("engine_expr");

pub const ProofTerm = union(enum) {
    refl: u32,
    sym: *const ProofTerm,
    trans: struct { left: *const ProofTerm, right: *const ProofTerm },
    cong: struct { fn_id: u32, proof: *const ProofTerm },
    beta: struct { lambda: u32, arg: u32 },
    by_eval: struct { lhs: u32, rhs: u32 },
    by_rewrite: struct { rule_name: []const u8, input: u32, output: u32 },
    by_induction: struct {
        variable: []const u8,
        base_case: *const ProofTerm,
        inductive_step: *const ProofTerm,
    },
    assumption: []const u8,
    qed: void,
};

pub const Status = proof_status.Status;

pub const Theorem = struct {
    name: []const u8,
    statement: []const u8,
    lhs: u32,
    rhs: u32,
    proof: ?*const ProofTerm,
    status: Status = .proposed,
};

fn resetAttemptStatus(thm: *Theorem) void {
    switch (thm.status) {
        .axiom, .trusted => {},
        else => thm.status = .proposed,
    }
}

test "failed proof attempts cannot retain stale positive status" {
    var thm = Theorem{
        .name = "t",
        .statement = "1 = 2",
        .lhs = 0,
        .rhs = 1,
        .proof = null,
        .status = .canonically_equivalent,
    };
    resetAttemptStatus(&thm);
    try std.testing.expectEqual(proof_status.Status.proposed, thm.status);
    thm.status = .axiom;
    resetAttemptStatus(&thm);
    try std.testing.expectEqual(proof_status.Status.axiom, thm.status);
}

pub const ProofCore = struct {
    allocator: Allocator,
    theorems: std.StringHashMapUnmanaged(Theorem),
    axioms: std.ArrayListUnmanaged(Theorem),

    pub fn init(allocator: Allocator) ProofCore {
        return .{
            .allocator = allocator,
            .theorems = .{},
            .axioms = .{},
        };
    }

    pub fn deinit(self: *ProofCore) void {
        var it = self.theorems.iterator();
        while (it.next()) |entry| {
            // Le nom est la clé de la map : une seule libération.
            self.allocator.free(entry.value_ptr.statement);
            self.allocator.free(entry.key_ptr.*);
        }
        for (self.axioms.items) |axiom_entry| {
            self.allocator.free(axiom_entry.name);
            self.allocator.free(axiom_entry.statement);
        }

        self.theorems.deinit(self.allocator);
        self.axioms.deinit(self.allocator);
    }

    pub fn axiom(self: *ProofCore, name: []const u8, statement: []const u8, lhs: u32, rhs: u32) !void {
        const owned_name = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(owned_name);
        const owned_stmt = try self.allocator.dupe(u8, statement);
        errdefer self.allocator.free(owned_stmt);
        try self.axioms.append(self.allocator, .{
            .name = owned_name,
            .statement = owned_stmt,
            .lhs = lhs,
            .rhs = rhs,
            .proof = null,
            .status = .axiom,
        });
    }

    pub fn theorem(self: *ProofCore, name: []const u8, statement: []const u8, lhs: u32, rhs: u32) !void {
        if (self.theorems.contains(name)) return error.DuplicateTheorem;

        const owned_name = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(owned_name);
        const owned_stmt = try self.allocator.dupe(u8, statement);
        errdefer self.allocator.free(owned_stmt);
        try self.theorems.put(self.allocator, owned_name, .{
            .name = owned_name,
            .statement = owned_stmt,
            .lhs = lhs,
            .rhs = rhs,
            .proof = null,
            .status = .proposed,
        });
    }

    /// Une expression est close si elle ne contient aucun symbole libre.
    /// Conservateur : .sym → false (pas d'analyse de portée des bind).
    /// Store invariant .apply : payload = function Id and span_a =
    /// [payload, arg0, arg1, ...]. Both representations are validated.
    /// Symbolic function heads are resolved by evaluate(); holes/evars and
    /// malformed references are rejected before evaluation.
    /// NOTE-AUX : bind porte sa valeur dans aux — si aux est un Id
    /// d'expression, l'ajouter au parcours (à confirmer selon l'encodage).
    fn validSpan(store: *const Store, span: expr.Span) bool {
        const start: usize = span.start;
        const len: usize = span.len;
        return start <= store.pool.items.len and len <= store.pool.items.len - start;
    }

    fn exprIsClosed(store: *const Store, id: expr.Id) bool {
        // Treat corrupt references as an open/invalid expression rather than
        // letting Store.get panic while checking a proof candidate.
        if (id >= store.nodes.items.len) return false;
        const node = store.get(id);
        return switch (node.tag) {
            .lit => node.aux < store.lits.items.len and
                validSpan(store, node.span_a) and validSpan(store, node.span_b),
            // An unresolved hole is an outstanding proof obligation, never
            // a closed expression eligible for evaluation-based proof.
            .hole, .sym, .evar => false,
            .apply => blk: {
                // Store invariant: payload is the function Id and span_a is
                // [payload, arg0, arg1, ...]. Validate both representations
                // before slicing or allowing evaluate() to consume the node.
                if (node.payload >= store.nodes.items.len) break :blk false;
                if (!validSpan(store, node.span_a)) break :blk false;
                const all = node.span_a.slice(store.pool.items);
                if (all.len == 0 or all[0] != node.payload) break :blk false;

                // A hole/evar cannot be used as an executable function head.
                // A symbolic head is resolved by evaluate() against builtins,
                // the function registry, and the environment.
                const head = store.get(node.payload);
                switch (head.tag) {
                    .hole, .evar => break :blk false,
                    .sym => {
                        if (head.payload >= store.interner.list.items.len) break :blk false;
                    },
                    else => {
                        if (!exprIsClosed(store, node.payload)) break :blk false;
                    },
                }
                for (all[1..]) |arg| {
                    if (!exprIsClosed(store, arg)) break :blk false;
                }
                break :blk true;
            },
            .bind => blk: {
                // Core layout: payload = interned name, aux = 0,
                // span_a = [value, body], span_b = EMPTY.
                if (node.payload >= store.interner.list.items.len or node.aux != 0) break :blk false;
                if (!validSpan(store, node.span_a) or node.span_a.len != 2) break :blk false;
                if (!validSpan(store, node.span_b) or node.span_b.len != 0) break :blk false;
                for (node.span_a.slice(store.pool.items)) |child| {
                    if (!exprIsClosed(store, child)) break :blk false;
                }
                break :blk true;
            },
            .lambda => blk: {
                if (node.payload != 0 and node.payload >= store.interner.list.items.len) break :blk false;
                if (!validSpan(store, node.span_a) or !validSpan(store, node.span_b)) break :blk false;
                for (node.span_a.slice(store.pool.items)) |child| {
                    if (!exprIsClosed(store, child)) break :blk false;
                }
                for (node.span_b.slice(store.pool.items)) |child| {
                    if (!exprIsClosed(store, child)) break :blk false;
                }
                break :blk true;
            },
            .relation => blk: {
                if (node.payload >= store.interner.list.items.len) break :blk false;
                if (!validSpan(store, node.span_a) or !validSpan(store, node.span_b)) break :blk false;
                for (node.span_a.slice(store.pool.items)) |child| {
                    if (!exprIsClosed(store, child)) break :blk false;
                }
                for (node.span_b.slice(store.pool.items)) |child| {
                    if (!exprIsClosed(store, child)) break :blk false;
                }
                break :blk true;
            },
            // Unknown, extension, and not-yet-lowered tags are not
            // accepted as closed until their binding/semantic rules exist.
            else => false,
        };
    }

    pub fn verifyByEval(self: *ProofCore, name: []const u8, engine: *engine_expr.Engine, env: *engine_expr.Env, store: *Store) !bool {
        const thm = self.theorems.getPtr(name) orelse return false;
        resetAttemptStatus(thm);

        // ── GARDE DE SOUNDNESS ──────────────────────────────────────
        // Preuve par évaluation : expressions closes UNIQUEMENT.
        // evaluate() sur symbole non lié retourne une valeur par défaut
        // silencieuse → toute équation entre variables libres devenait
        // tautologie. Confirmé : « theorem a = b » + prove → ✓.
        // (Le `catch thm.lhs` en aval confond en outre Id d'expression
        // et valeur évaluée.)
        if (!exprIsClosed(store, thm.lhs) or !exprIsClosed(store, thm.rhs)) {
            return false;
        }

        engine.fuel = 1000000;

        const lhs_val = engine_expr.evaluate(store, env, engine, thm.lhs, 0) catch return false;
        const rhs_val = engine_expr.evaluate(store, env, engine, thm.rhs, 0) catch return false;

        const lhs_node = store.get(lhs_val);
        const rhs_node = store.get(rhs_val);
        if (lhs_node.tag == .lit and rhs_node.tag == .lit) {
            const ll = store.lits.items[lhs_node.aux];
            const rl = store.lits.items[rhs_node.aux];
            const same = switch (ll) {
                .int => |a| switch (rl) {
                    .int => |b| a == b,
                    else => false,
                },
                .boolean => |a| switch (rl) {
                    .boolean => |b| a == b,
                    else => false,
                },
                else => false,
            };
            if (same) {
                thm.status = .canonically_equivalent;
                return true;
            }
        }
        if (lhs_val == rhs_val) {
            thm.status = .canonically_equivalent;
            return true;
        }
        return false;
    }

    pub fn verifyBySimplify(self: *ProofCore, name: []const u8, heaven: anytype) !bool {
        const thm = self.theorems.getPtr(name) orelse return false;
        resetAttemptStatus(thm);

        // ── Voie STRUCTURELLE (canonique) ─────────────────────────────
        // Pipeline Id PUR sur les composants (store, math, simplify_eng) :
        // lower → basic → EGRAPH → basic — la même séquence que
        // Heaven.simplifyToId (heaven_expr.zig:2162), sans l'aller-retour
        // chaîne. L'ancienne voie textuelle (comparaison de chaînes +
        // commutativité indexOfAny "+-*") confondait a/b avec b/a, a
        // avec b — « theorem a = b » était PROUVÉ. Supprimée intégralement.
        // ────────────────────────────────────────────────────────────────
        const lhs_rw = try rewriteViaPipeline(heaven, thm.lhs);
        const rhs_rw = try rewriteViaPipeline(heaven, thm.rhs);

        if (expr.structuralEql(heaven.store, lhs_rw, rhs_rw)) {
            // Égalité structurelle après simplification canonique = preuve valide
            // Le kernel Peano est une couche supplémentaire de vérification,
            // mais la convergence vers la même forme canonique suffit.
            thm.status = .canonically_equivalent;
            return true;
        }
        return false;
    }

    fn rewriteViaPipeline(heaven: anytype, id: expr.Id) !expr.Id {
        // ensureLowered
        var current = id;
        var it: u32 = 0;
        while (it < 10) : (it += 1) {
            const node = heaven.store.get(current);
            if (node.tag.isPrimitive()) break;
            current = try heaven.store.lowerRec(current);
        }
        // basic → EGRAPH → basic, ITÉRÉ jusqu'à point fixe
        // OPTIMISATION : early exit si aucun changement dans un round complet
        var round: u32 = 0;
        while (round < 10) : (round += 1) {
            // NB : comparer par Id ne détecte PAS la stabilité -- le
            // pipeline (addExpr/substitute) ré-alloue de nouveaux Ids à
            // chaque passage, arbres identiques compris. La convergence
            // se juge STRUCTURELLEMENT. (Sinon : 10 rounds à fond, 20
            // saturations e-graph, ~1,3s perdus sur t_distrib.)
            const b1 = heaven.math.simplifyBasic(current) catch current;
            if (expr.structuralEql(heaven.store, b1, current)) break;
            const eg = heaven.simplify_eng.simplifyWithEGraph(b1, null, null) catch b1;
            if (expr.structuralEql(heaven.store, eg, b1)) {
                current = b1;
                break;
            }
            const b2 = heaven.math.simplifyBasic(eg) catch eg;
            if (expr.structuralEql(heaven.store, b2, eg)) {
                current = eg;
                break;
            }
            if (expr.structuralEql(heaven.store, b2, current)) break; // cycle
            current = b2;
        }
        return current;
    }

    /// Applique `heaven.simplify` en boucle jusqu'à point fixe, ou jusqu'à
    /// 10 itérations (garde-fou). Le résultat appartient à l'appelant.
    fn simplifyToFixpoint(
        self: *ProofCore,
        heaven: anytype,
        expr_str: []const u8,
    ) ![]u8 {
        _ = self;
        var current = try heaven.allocator.dupe(u8, expr_str);
        var iter: u32 = 0;
        const MAX: u32 = 10;
        while (iter < MAX) : (iter += 1) {
            const next = heaven.simplify(current) catch break;
            if (std.mem.eql(u8, next, current)) {
                heaven.allocator.free(next);
                break;
            }
            heaven.allocator.free(current);
            current = next;
        }
        return current;
    }

    pub fn verifyBySynthesis(self: *ProofCore, name: []const u8, rewriter: anytype) !bool {
        const thm = self.theorems.getPtr(name) orelse return false;
        const max_cost_limit = 1000;
        const result = try rewriter.search(thm.lhs, max_cost_limit);
        if (result) |res| {
            if (res.eclass_id == thm.rhs) {
                thm.status = .canonically_equivalent;
                return true;
            }
            return false;
        }
        return false;
    }

    /// Normalise les noms Nat (Zero/Succ/Add/Mul -> minuscules) ET les
    /// littéraux entiers (0 -> zero, n -> succ^n(zero)). Les deux formes
    /// coexistent : les théorèmes parsés depuis .hvn contiennent `lit(0)`,
    /// tandis que intToPeano produit `sym("zero")`. Sans cette
    /// normalisation, simplifyRec ne peut pas matcher (lit != sym).
    fn normalizeNatNames(store: *Store, allocator: Allocator, id: Id) !Id {
        if (id >= store.len()) return id;
        const node = store.get(id);
        const pool = store.pool.items;

        switch (node.tag) {
            .sym => {
                const name = store.interner.resolve(node.payload);
                if (std.mem.eql(u8, name, "Zero")) return store.sym("zero");
                if (std.mem.eql(u8, name, "Succ")) return store.sym("succ");
                if (std.mem.eql(u8, name, "Add")) return store.sym("add");
                if (std.mem.eql(u8, name, "Mul")) return store.sym("mul");
                return store.sym(name);
            },
            .lit => {
                const l = store.lits.items[node.aux];
                switch (l) {
                    .int => |n| {
                        if (n <= 0) return store.sym("zero");
                        var acc = try store.sym("zero");
                        var i: i64 = 0;
                        while (i < n) : (i += 1) {
                            acc = try store.call("succ", &.{acc});
                        }
                        return acc;
                    },
                    else => return id,
                }
            },
            .apply => {
                // Normalize the function first only after owning the span:
                // a curried function can itself be rebuilt in this Store.
                const all_snap = try allocator.dupe(Id, node.span_a.slice(pool));
                defer allocator.free(all_snap);
                const new_func = try normalizeNatNames(store, allocator, node.payload);
                const args_only: []const Id = if (all_snap.len > 0 and all_snap[0] == node.payload) all_snap[1..] else all_snap;
                var new_args: std.ArrayListUnmanaged(Id) = .{};
                defer new_args.deinit(allocator);
                for (args_only) |arg| {
                    try new_args.append(allocator, try normalizeNatNames(store, allocator, arg));
                }
                return store.apply(new_func, new_args.items);
            },
            else => return id,
        }
    }

    /// Substitution symbolique : remplace toutes les occurrences de `var_id` par `replacement` dans `expr_id`
    /// Substitution symbolique : remplace tout `.sym` dont le payload
    /// égale `var_sym` par `replacement`. Comparaison par **Sym**, pas
    /// par Id (l'Id est propre à chaque nœud, le Sym est l'identité du
    /// nom interné — c'est ce qu'on veut matcher).
    fn substituteVar(store: *Store, allocator: Allocator, expr_id: Id, var_sym: Sym, replacement: Id) !Id {
        if (expr_id >= store.len()) return expr_id;
        const node = store.get(expr_id);
        const pool = store.pool.items;

        switch (node.tag) {
            .sym => {
                if (node.payload == var_sym) return replacement;
                return expr_id;
            },
            .apply => {
                // SNAPSHOT obligatoire AVANT tout appel récursif :
                // substituteVar peut appeler store.apply sur un enfant,
                // ce qui réalloue pool.items. Toute slice prise sur
                // `pool` deviendrait alors dangling (cf. le pattern
                // snapshotArgs dans expr.zig).
                const all_snap = try allocator.dupe(Id, node.span_a.slice(pool));
                defer allocator.free(all_snap);

                const new_func = try substituteVar(store, allocator, node.payload, var_sym, replacement);

                if (all_snap.len < 1) return expr_id;
                const args_only: []const Id = if (all_snap[0] == node.payload) all_snap[1..] else all_snap;
                var new_args: std.ArrayListUnmanaged(Id) = .{};
                defer new_args.deinit(allocator);
                var changed = (new_func != node.payload);
                for (args_only) |arg| {
                    const new_arg = try substituteVar(store, allocator, arg, var_sym, replacement);
                    try new_args.append(allocator, new_arg);
                    if (new_arg != arg) changed = true;
                }
                if (!changed) return expr_id;
                return store.apply(new_func, new_args.items);
            },
            else => return expr_id,
        }
    }

    pub fn verifyByInduction(self: *ProofCore, name: []const u8, variable: []const u8, heaven: anytype, store: *Store) !bool {
        _ = variable;
        _ = heaven;
        _ = store;
        const thm = self.theorems.getPtr(name) orelse return false;
        resetAttemptStatus(thm);

        // Fail closed. The former prototype checked base/step by symbolic
        // rewriting but built a fixed Peano proof for add_comm, not for this
        // theorem. It also did not discharge the induction-hypothesis
        // obligation. Keeping the implementation inert avoids mutating the
        // evaluator environment while no theorem-specific proof exists.
        return false;
    }

    pub fn verifyByRewrite(self: *ProofCore, name: []const u8, heaven: anytype) !bool {
        const thm = self.theorems.getPtr(name) orelse return false;
        resetAttemptStatus(thm);
        const lhs = thm.lhs;
        const rhs = thm.rhs;

        // Tenter de réécrire lhs vers rhs en utilisant les règles de la base
        var current = lhs;
        var iterations: u32 = 0;
        while (iterations < 10) : (iterations += 1) {
            const rewritten = heaven.simplifyRec(current, 0) catch current;
            if (rewritten == current) break;
            current = rewritten;
        }
        const store_ref: *const expr.Store = if (@TypeOf(heaven.store) == expr.Store) &heaven.store else heaven.store;
        const ok = try canon.canonEqStr(store_ref, current, rhs, heaven.allocator);
        if (ok) {
            thm.status = .canonically_equivalent;
        }
        return ok;
    }

    pub fn formatAll(self: *ProofCore, allocator: Allocator) ![]u8 {
        var buf = std.ArrayListUnmanaged(u8){};
        const w = buf.writer(allocator);
        try w.writeAll("  ═══ Axioms ═══\n");
        for (self.axioms.items) |ax| {
            try std.fmt.format(w, "  [AXIOM] axiom {s} : {s}\n", .{ ax.name, ax.statement });
        }
        try w.writeAll("\n  ═══ Theorems ═══\n");
        var it = self.theorems.iterator();
        while (it.next()) |entry| {
            const thm = entry.value_ptr.*;
            try std.fmt.format(w, "  {s} theorem {s} : {s}\n", .{ proof_status.displayLabel(thm.status), thm.name, thm.statement });
        }
        return buf.toOwnedSlice(allocator);
    }

    fn intToPeano(store: *Store, k: i64) !Id {
        if (k <= 0) return store.sym("zero");
        const inner = try intToPeano(store, k - 1);
        return store.call("succ", &.{inner});
    }

    fn collectFreeVars(
        store: *Store,
        id: Id,
        induction_var: []const u8,
        out: *std.StringHashMapUnmanaged(void),
        allocator: std.mem.Allocator,
    ) !void {
        const node = store.get(id);
        const pool = store.pool.items;
        switch (node.tag) {
            .sym => {
                const name = store.interner.resolve(node.payload);
                if (name[0] >= 'a' and name[0] <= 'z' and
                    !std.mem.eql(u8, name, induction_var) and
                    !std.mem.eql(u8, name, "zero") and
                    !std.mem.eql(u8, name, "succ"))
                {
                    try out.put(allocator, name, {});
                }
            },
            .apply => {
                try collectFreeVars(store, node.payload, induction_var, out, allocator);
                for (node.span_a.slice(pool)) |arg| {
                    try collectFreeVars(store, arg, induction_var, out, allocator);
                }
            },
            .bind => {
                const children = node.span_a.slice(pool);
                if (children.len != 2) return error.ExtensionNotLowered;

                for (children) |child| {
                    try collectFreeVars(store, child, induction_var, out, allocator);
                }
            },
            else => {},
        }
    }
};

/// "(add x 0)" → "(+ x 0)" — les règles du KB sont en op natifs.
fn normalizeLoweredOps(input: []const u8, allocator: std.mem.Allocator) ![]const u8 {
    const pairs = [_]struct { from: []const u8, to: []const u8 }{
        .{ .from = "(add ", .to = "(+ " },
        .{ .from = "(sub ", .to = "(- " },
        .{ .from = "(mul ", .to = "(* " },
        .{ .from = "(div ", .to = "(/ " },
    };
    var needed = false;
    for (pairs) |p| {
        if (std.mem.indexOf(u8, input, p.from) != null) {
            needed = true;
            break;
        }
    }
    if (!needed) return input;

    const out = try allocator.alloc(u8, input.len);
    var out_len: usize = 0;
    var i: usize = 0;
    while (i < input.len) {
        var matched = false;
        for (pairs) |p| {
            if (i + p.from.len <= input.len and
                std.mem.eql(u8, input[i .. i + p.from.len], p.from))
            {
                @memcpy(out[out_len .. out_len + p.to.len], p.to);
                out_len += p.to.len;
                i += p.from.len;
                matched = true;
                break;
            }
        }
        if (!matched) {
            out[out_len] = input[i];
            out_len += 1;
            i += 1;
        }
    }
    return out[0..out_len];
}


test "normalizeNatNames snapshots parent application before recursive function normalization" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const add = try store.sym("Add");
    const x = try store.sym("x");
    const zero = try store.int(0);
    const partial = try store.apply(add, &.{x});
    const root = try store.apply(partial, &.{zero});

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const capacity_before = store.pool.capacity;
    const normalized = try ProofCore.normalizeNatNames(&store, allocator, root);

    try std.testing.expectEqual(expr.Tag.apply, store.get(normalized).tag);
    try std.testing.expect(store.pool.capacity > capacity_before);
}

test "ProofCore libère les buffers des axiomes et théorèmes" {
    var core = ProofCore.init(std.testing.allocator);
    try core.axiom("A", "A = A", 1, 1);
    try core.theorem("refl", "1 = 1", 1, 1);
    core.deinit();
}

test "les redéfinitions de théorème sont rejetées sans perdre l'entrée existante" {
    var core = ProofCore.init(std.testing.allocator);
    try core.theorem("same", "1 = 1", 1, 1);
    try std.testing.expectError(error.DuplicateTheorem, core.theorem("same", "2 = 2", 2, 2));
    const theorem_entry = core.theorems.get("same").?;
    try std.testing.expectEqualStrings("same", theorem_entry.name);
    try std.testing.expectEqualStrings("1 = 1", theorem_entry.statement);
    try std.testing.expectEqual(@as(u32, 1), theorem_entry.lhs);
    core.deinit();
}

test "ProofCore.axiom libère les allocations partielles après OOM" {
    // Les trois allocations attendues sont : nom, statement, capacité de liste.
    // Chaque position est injectée séparément pour couvrir tous les errdefer.
    for (0..3) |fail_after| {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
        var core = ProofCore.init(failing.allocator());
        failing.fail_index = failing.alloc_index + fail_after;

        try std.testing.expectError(
            error.OutOfMemory,
            core.axiom("axiom", "A = A", 1, 1),
        );
        try std.testing.expect(failing.has_induced_failure);
        try std.testing.expectEqual(@as(usize, 0), core.axioms.items.len);
        core.deinit();
    }
}

test "ProofCore.theorem libère les allocations partielles après OOM" {
    // Les trois allocations attendues sont : nom, statement, capacité de map.
    for (0..3) |fail_after| {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
        var core = ProofCore.init(failing.allocator());
        failing.fail_index = failing.alloc_index + fail_after;

        try std.testing.expectError(
            error.OutOfMemory,
            core.theorem("theorem", "1 = 1", 1, 1),
        );
        try std.testing.expect(failing.has_induced_failure);
        try std.testing.expectEqual(@as(usize, 0), core.theorems.count());
        core.deinit();
    }
}


test "proof evaluation closure rejects holes and unsupported nodes" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();

    const hole_id = try store.hole(0);
    const universe_id = try store.universe();
    const symbol_id = try store.sym("unbound");

    try std.testing.expect(!ProofCore.exprIsClosed(&store, hole_id));
    try std.testing.expect(!ProofCore.exprIsClosed(&store, universe_id));
    try std.testing.expect(!ProofCore.exprIsClosed(&store, symbol_id));

    const invalid_span_id = try store.addNode(.{
        .tag = .apply,
        .payload = 0,
        .aux = 0,
        .span_a = .{ .start = 1, .len = 1 },
        .span_b = expr.Span.EMPTY,
    });
    try std.testing.expect(!ProofCore.exprIsClosed(&store, invalid_span_id));

    const child_span = try store.reserveSpan(2);
    store.pool.items[child_span.start] = 0; // apply function head
    store.pool.items[child_span.start + 1] = std.math.maxInt(expr.Id);
    const invalid_child_id = try store.addNode(.{
        .tag = .apply,
        .payload = 0,
        .aux = 0,
        .span_a = child_span,
        .span_b = expr.Span.EMPTY,
    });
    try std.testing.expect(!ProofCore.exprIsClosed(&store, std.math.maxInt(expr.Id)));
    try std.testing.expect(!ProofCore.exprIsClosed(&store, invalid_child_id));

    const invalid_head_span = try store.reserveSpan(1);
    store.pool.items[invalid_head_span.start] = 0;
    const invalid_head_id = try store.addNode(.{
        .tag = .apply,
        .payload = std.math.maxInt(expr.Id),
        .aux = 0,
        .span_a = invalid_head_span,
        .span_b = expr.Span.EMPTY,
    });
    try std.testing.expect(!ProofCore.exprIsClosed(&store, invalid_head_id));

    const mismatched_head_id = try store.addNode(.{
        .tag = .apply,
        .payload = universe_id,
        .aux = 0,
        .span_a = child_span,
        .span_b = expr.Span.EMPTY,
    });
    try std.testing.expect(!ProofCore.exprIsClosed(&store, mismatched_head_id));

    const hole_head_span = try store.reserveSpan(1);
    store.pool.items[hole_head_span.start] = hole_id;
    const hole_head_id = try store.addNode(.{
        .tag = .apply,
        .payload = hole_id,
        .aux = 0,
        .span_a = hole_head_span,
        .span_b = expr.Span.EMPTY,
    });
    try std.testing.expect(!ProofCore.exprIsClosed(&store, hole_head_id));

    const invalid_lit_id = try store.addNode(.{
        .tag = .lit,
        .payload = 0,
        .aux = std.math.maxInt(u32),
        .span_a = expr.Span.EMPTY,
        .span_b = expr.Span.EMPTY,
    });
    try std.testing.expect(!ProofCore.exprIsClosed(&store, invalid_lit_id));

    const invalid_bind_id = try store.addNode(.{
        .tag = .bind,
        .payload = std.math.maxInt(u32),
        .aux = 0,
        .span_a = child_span,
        .span_b = expr.Span.EMPTY,
    });
    try std.testing.expect(!ProofCore.exprIsClosed(&store, invalid_bind_id));
}
