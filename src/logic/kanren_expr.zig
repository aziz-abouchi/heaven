const std = @import("std");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;

pub const Subst = struct {
    map: std.AutoHashMapUnmanaged(u32, Id) = .{},
    allocator: Allocator,

    pub fn init(allocator: Allocator) Subst {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Subst) void {
        self.map.deinit(self.allocator);
    }

    pub fn bind(self: *Subst, hole_idx: u32, id: Id) !void {
        try self.map.put(self.allocator, hole_idx, id);
    }

    pub fn lookup(self: *const Subst, hole_idx: u32) ?Id {
        return self.map.get(hole_idx);
    }

    /// Résolution itérative, protégée contre les cycles accidentels.
    pub fn walk(self: *const Subst, store: *const Store, id: Id) Id {
        var current = id;
        var remaining = self.map.count() + 1;

        while (remaining > 0) : (remaining -= 1) {
            const node = store.get(current);
            if (node.tag != .hole) return current;

            const next = self.lookup(node.payload) orelse return current;
            if (next == current) return current;
            current = next;
        }

        // Une substitution cyclique ne doit jamais provoquer de récursion infinie.
        return current;
    }
};

pub const UnifyError = error{ Failure, OccursCheck, OutOfMemory };

fn occursIn(
    store: *const Store,
    subst: *const Subst,
    hole_idx: u32,
    raw_id: Id,
    visited: *std.AutoHashMapUnmanaged(Id, void),
    allocator: Allocator,
) UnifyError!bool {
    const id = subst.walk(store, raw_id);
    const node = store.get(id);

    if (node.tag == .hole) return node.payload == hole_idx;

    if (visited.contains(id)) return false;
    visited.put(allocator, id, {}) catch return error.OutOfMemory;

    switch (node.tag) {
        .apply => {
            if (try occursIn(store, subst, hole_idx, node.payload, visited, allocator))
                return true;

            for (store.applyArgs(node)) |child| {
                if (try occursIn(store, subst, hole_idx, child, visited, allocator))
                    return true;
            }
        },
        .bind, .lambda => {
            for (store.spanSliceConst(node.span_a)) |child| {
                if (try occursIn(store, subst, hole_idx, child, visited, allocator))
                    return true;
            }
            for (store.spanSliceConst(node.span_b)) |child| {
                if (try occursIn(store, subst, hole_idx, child, visited, allocator))
                    return true;
            }
        },
        .relation => {
            for (store.spanSliceConst(node.span_a)) |child| {
                if (try occursIn(store, subst, hole_idx, child, visited, allocator))
                    return true;
            }
            for (store.spanSliceConst(node.span_b)) |child| {
                if (try occursIn(store, subst, hole_idx, child, visited, allocator))
                    return true;
            }
        },
        else => {},
    }

    return false;
}

fn bindChecked(
    store: *const Store,
    subst: *Subst,
    hole_idx: u32,
    value: Id,
) UnifyError!void {
    var visited: std.AutoHashMapUnmanaged(Id, void) = .{};
    defer visited.deinit(subst.allocator);

    if (try occursIn(store, subst, hole_idx, value, &visited, subst.allocator))
        return error.OccursCheck;

    try subst.bind(hole_idx, value);
}

fn unifySpan(
    store: *const Store,
    subst: *Subst,
    a: []const Id,
    b: []const Id,
) UnifyError!void {
    if (a.len != b.len) return error.Failure;

    for (a, b) |left, right| {
        try unifyInner(store, subst, left, right);
    }
}

fn unifyInner(
    store: *const Store,
    subst: *Subst,
    a_raw: Id,
    b_raw: Id,
) UnifyError!void {
    const a = subst.walk(store, a_raw);
    const b = subst.walk(store, b_raw);

    if (a == b) return;

    const na = store.get(a);
    const nb = store.get(b);

    if (na.tag == .hole) {
        return bindChecked(store, subst, na.payload, b);
    }
    if (nb.tag == .hole) {
        return bindChecked(store, subst, nb.payload, a);
    }

    if (na.tag != nb.tag) return error.Failure;

    switch (na.tag) {
        .sym => {
            if (na.payload != nb.payload) return error.Failure;
        },
        .lit => {
            if (na.aux >= store.lits.items.len or nb.aux >= store.lits.items.len)
                return error.Failure;
            if (!store.lits.items[na.aux].eql(store.lits.items[nb.aux]))
                return error.Failure;
        },
        .apply => {
            try unifyInner(store, subst, na.payload, nb.payload);
            try unifySpan(
                store,
                subst,
                store.applyArgs(na),
                store.applyArgs(nb),
            );
        },
        .bind => {
            // Pour .bind, payload est le symbole ; val et body
            // sont stockés dans span_a. aux n'est pas un Id.
            if (na.payload != nb.payload)
                return error.Failure;
            try unifySpan(
                store,
                subst,
                store.spanSliceConst(na.span_a),
                store.spanSliceConst(nb.span_a),
            );
            try unifySpan(
                store,
                subst,
                store.spanSliceConst(na.span_b),
                store.spanSliceConst(nb.span_b),
            );
        },
        .relation => {
            if (na.payload != nb.payload) return error.Failure;
            try unifySpan(
                store,
                subst,
                store.spanSliceConst(na.span_a),
                store.spanSliceConst(nb.span_a),
            );
            try unifySpan(
                store,
                subst,
                store.spanSliceConst(na.span_b),
                store.spanSliceConst(nb.span_b),
            );
        },
        // Les lambdas et evars demandent une sémantique dédiée.
        else => return error.Failure,
    }
}

/// Unification transactionnelle : un échec ne modifie jamais subst.
pub fn unify(
    store: *const Store,
    subst: *Subst,
    a: Id,
    b: Id,
) UnifyError!void {
    var working = Subst{
        .map = subst.map.clone(subst.allocator) catch return error.OutOfMemory,
        .allocator = subst.allocator,
    };
    defer working.deinit();

    try unifyInner(store, &working, a, b);

    subst.map.deinit(subst.allocator);
    subst.map = working.map;
    working.map = .{};
}

pub const Stream = struct {
    answers: std.ArrayListUnmanaged(Subst) = .{},
    allocator: Allocator,

    pub fn init(allocator: Allocator) Stream {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Stream) void {
        for (self.answers.items) |*s| s.deinit();
        self.answers.deinit(self.allocator);
    }

    pub fn len(self: *const Stream) usize {
        return self.answers.items.len;
    }
};

pub const Kanren = struct {
    store: *Store,
    allocator: Allocator,
    kb: std.ArrayListUnmanaged(Id) = .{},

    pub fn init(store: *Store, allocator: Allocator) Kanren {
        return .{ .store = store, .allocator = allocator };
    }

    pub fn deinit(self: *Kanren) void {
        self.kb.deinit(self.allocator);
    }

    /// Insère un fait une seule fois.
    /// La comparaison structurelle passe par unify : aucun hash ni
    /// aucune égalité superficielle d'Id ne peut créer de faux doublon.
    pub fn assertFact(self: *Kanren, id: Id) !void {
        for (self.kb.items) |existing| {
            var subst = Subst.init(self.allocator);
            const result = unify(self.store, &subst, existing, id);

            result catch |err| {
                subst.deinit();
                switch (err) {
                    error.Failure, error.OccursCheck => continue,
                    error.OutOfMemory => return error.OutOfMemory,
                }
            };

            const duplicate = subst.map.count() == 0;
            subst.deinit();

            if (duplicate) return;
        }

        try self.kb.append(self.allocator, id);
    }

    pub fn queryPattern(self: *Kanren, pattern: Id) !Stream {
        var stream = Stream.init(self.allocator);
        errdefer stream.deinit();

        const node = self.store.get(pattern);
        if (node.tag != .relation) return stream;

        for (self.kb.items) |fact_id| {
            const fact = self.store.get(fact_id);
            if (fact.tag != .relation) continue;

            var subst = Subst.init(self.allocator);

            unify(self.store, &subst, pattern, fact_id) catch |err| {
                subst.deinit();
                switch (err) {
                    error.Failure, error.OccursCheck => continue,
                    error.OutOfMemory => return error.OutOfMemory,
                }
            };

            stream.answers.append(self.allocator, subst) catch |err| {
                subst.deinit();
                return err;
            };
        }

        return stream;
    }
};

test "unify — hole vers valeur" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var subst = Subst.init(allocator);
    defer subst.deinit();

    const h = try store.hole(0);
    const val = try store.int(42);

    try unify(&store, &subst, h, val);
    try std.testing.expectEqual(val, subst.walk(&store, h));
}

test "unify — apply compare fonction et arguments" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var subst = Subst.init(allocator);
    defer subst.deinit();

    const f1 = try store.sym("f");
    const f2 = try store.sym("f");
    const g = try store.sym("g");
    const one = try store.int(1);
    const two = try store.int(2);

    try unify(&store, &subst, try store.apply(f1, &.{one}), try store.apply(f2, &.{one}));
    try std.testing.expectError(
        error.Failure,
        unify(&store, &subst, try store.apply(f1, &.{one}), try store.apply(g, &.{one})),
    );
    try std.testing.expectError(
        error.Failure,
        unify(&store, &subst, try store.apply(f1, &.{one}), try store.apply(f2, &.{two})),
    );
}

test "unify — bind compare valeur et corps" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var subst = Subst.init(allocator);
    defer subst.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const body_a = try store.sym("body_a");
    const body_b = try store.sym("body_b");

    const a = try store.bindSymWithBody(try store.interner.intern("x"), one, body_a);
    const b = try store.bindSymWithBody(try store.interner.intern("x"), one, body_a);
    const c = try store.bindSymWithBody(try store.interner.intern("x"), two, body_a);
    const d = try store.bindSymWithBody(try store.interner.intern("x"), one, body_b);

    try unify(&store, &subst, a, b);
    try std.testing.expectError(error.Failure, unify(&store, &subst, a, c));
    try std.testing.expectError(error.Failure, unify(&store, &subst, a, d));
}

test "unify — bind résout les trous de valeur et de corps" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var subst = Subst.init(allocator);
    defer subst.deinit();

    const name = try store.interner.intern("x");
    const value_hole = try store.hole(10);
    const body_hole = try store.hole(11);
    const one = try store.int(1);
    const body = try store.sym("body");

    const pattern = try store.bindSymWithBody(name, value_hole, body_hole);
    const fact = try store.bindSymWithBody(name, one, body);

    try unify(&store, &subst, pattern, fact);

    try std.testing.expectEqual(one, subst.walk(&store, value_hole));
    try std.testing.expectEqual(body, subst.walk(&store, body_hole));
}

test "unify — relation compare LHS et RHS" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var subst = Subst.init(allocator);
    defer subst.deinit();

    const a = try store.sym("a");
    const b = try store.sym("b");
    const c = try store.sym("c");

    const r1 = try store.relation("R", &.{a}, &.{b});
    const r2 = try store.relation("R", &.{a}, &.{b});
    const r3 = try store.relation("R", &.{a}, &.{c});
    const r4 = try store.relation("S", &.{a}, &.{b});

    try unify(&store, &subst, r1, r2);
    try std.testing.expectError(error.Failure, unify(&store, &subst, r1, r3));
    try std.testing.expectError(error.Failure, unify(&store, &subst, r1, r4));
}

test "unify — occurs check direct" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var subst = Subst.init(allocator);
    defer subst.deinit();

    const h = try store.hole(0);
    const f = try store.sym("f");
    const term = try store.apply(f, &.{h});

    try std.testing.expectError(error.OccursCheck, unify(&store, &subst, h, term));
    try std.testing.expect(subst.lookup(0) == null);
}

test "unify — occurs check indirect" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var subst = Subst.init(allocator);
    defer subst.deinit();

    const h0 = try store.hole(0);
    const h1 = try store.hole(1);
    const f = try store.sym("f");

    try unify(&store, &subst, h0, h1);
    try std.testing.expectError(
        error.OccursCheck,
        unify(&store, &subst, h1, try store.apply(f, &.{h0})),
    );
}

test "unify — rollback après échec structurel" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var subst = Subst.init(allocator);
    defer subst.deinit();

    const h = try store.hole(7);
    const f = try store.sym("f");
    const one = try store.int(1);
    const two = try store.int(2);
    const three = try store.int(3);

    const left = try store.apply(f, &.{ h, one });
    const right = try store.apply(f, &.{ two, three });

    try std.testing.expectError(error.Failure, unify(&store, &subst, left, right));
    try std.testing.expect(subst.lookup(7) == null);
}

test "kanren — assertFact déduplique les faits structurellement identiques" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var kanren = Kanren.init(&store, allocator);
    defer kanren.deinit();

    const socrate1 = try store.sym("socrate");
    const socrate2 = try store.sym("socrate");
    const platon = try store.sym("platon");

    const first = try store.relation("human", &.{socrate1}, &.{});
    const duplicate = try store.relation("human", &.{socrate2}, &.{});
    const other = try store.relation("human", &.{platon}, &.{});

    try std.testing.expect(first != duplicate);

    try kanren.assertFact(first);
    try kanren.assertFact(duplicate);
    try kanren.assertFact(other);

    try std.testing.expectEqual(@as(usize, 2), kanren.kb.items.len);

    const hole = try store.hole(0);
    const pattern = try store.relation("human", &.{hole}, &.{});

    var results = try kanren.queryPattern(pattern);
    defer results.deinit();

    try std.testing.expectEqual(@as(usize, 2), results.len());
}

test "kanren — query conserve les substitutions indépendantes" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var kanren = Kanren.init(&store, allocator);
    defer kanren.deinit();

    const socrate = try store.sym("socrate");
    const platon = try store.sym("platon");

    try kanren.assertFact(try store.relation("human", &.{socrate}, &.{}));
    try kanren.assertFact(try store.relation("human", &.{platon}, &.{}));

    const h = try store.hole(0);
    const q = try store.relation("human", &.{h}, &.{});

    var results = try kanren.queryPattern(q);
    defer results.deinit();

    try std.testing.expectEqual(@as(usize, 2), results.len());
    try std.testing.expectEqual(socrate, results.answers.items[0].walk(&store, h));
    try std.testing.expectEqual(platon, results.answers.items[1].walk(&store, h));
}

test "kanren — query vérifie aussi le RHS" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var kanren = Kanren.init(&store, allocator);
    defer kanren.deinit();

    const a = try store.sym("a");
    const b = try store.sym("b");
    const c = try store.sym("c");

    try kanren.assertFact(try store.relation("R", &.{a}, &.{b}));
    try kanren.assertFact(try store.relation("R", &.{a}, &.{c}));

    const q = try store.relation("R", &.{a}, &.{b});
    var results = try kanren.queryPattern(q);
    defer results.deinit();

    try std.testing.expectEqual(@as(usize, 1), results.len());
}
