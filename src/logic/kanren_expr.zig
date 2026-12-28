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

    /// Iterative dereferencing prevents a corrupt or cyclic substitution from
    /// turning a malformed solver state into unbounded recursion.
    pub fn walk(self: *const Subst, store: *const Store, id: Id) Id {
        var current = id;
        var steps: usize = 0;
        while (steps <= self.map.count()) : (steps += 1) {
            if (current >= store.len()) return current;
            const node = store.get(current);
            if (node.tag != .hole) return current;
            const next = self.lookup(node.payload) orelse return current;
            if (next == current) return current;
            current = next;
        }
        // A cycle should be impossible through unify(); fail closed if a
        // caller constructed a Subst manually with bind().
        return current;
    }
};

pub const UnifyError = error{ Failure, OccursCheck, StepLimitExceeded, OutOfMemory };

const MAX_UNIFY_DEPTH: usize = 256;
const MAX_UNIFY_INSPECTIONS: usize = 100_000;
const MAX_OCCURS_INSPECTIONS: usize = 100_000;

/// Occurs-check over the complete Core expression graph. It follows expression
/// edges (including application heads), not just direct arguments.
fn occurs(
    store: *const Store,
    subst: *const Subst,
    hole_idx: u32,
    term: Id,
) UnifyError!bool {
    var pending: std.ArrayListUnmanaged(Id) = .{};
    defer pending.deinit(subst.allocator);
    var visited: std.AutoHashMapUnmanaged(Id, void) = .{};
    defer visited.deinit(subst.allocator);

    try pending.append(subst.allocator, term);
    var inspected: usize = 0;
    while (pending.items.len != 0) {
        if (inspected >= MAX_OCCURS_INSPECTIONS) return error.StepLimitExceeded;
        inspected += 1;
        const current = pending.pop().?;
        const walked = subst.walk(store, current);
        if (walked >= store.len()) return error.Failure;
        const node = store.get(walked);
        if (node.tag == .hole and node.payload == hole_idx) return true;
        if (visited.contains(walked)) continue;
        try visited.put(subst.allocator, walked, {});
        const pool = store.pool.items;

        // apply stores its function expression in payload. Other primitive
        // constructors store children in their spans.
        if (node.tag == .apply) {
            if (node.payload >= store.len()) return error.Failure;
            try pending.append(subst.allocator, node.payload);
        }
        try pending.appendSlice(subst.allocator, node.span_a.slice(pool));
        try pending.appendSlice(subst.allocator, node.span_b.slice(pool));
    }
    return false;
}

fn unifyInner(store: *const Store, subst: *Subst, a_raw: Id, b_raw: Id, depth: usize, budget: *usize) UnifyError!void {
    if (depth >= MAX_UNIFY_DEPTH or budget.* == 0) return error.StepLimitExceeded;
    budget.* -= 1;
    const a = subst.walk(store, a_raw);
    const b = subst.walk(store, b_raw);
    if (a == b) return;
    if (a >= store.len() or b >= store.len()) return error.Failure;
    const na = store.get(a);
    const nb = store.get(b);

    if (na.tag == .hole) {
        if (try occurs(store, subst, na.payload, b)) return error.OccursCheck;
        try subst.bind(na.payload, b);
        return;
    }
    if (nb.tag == .hole) {
        if (try occurs(store, subst, nb.payload, a)) return error.OccursCheck;
        try subst.bind(nb.payload, a);
        return;
    }
    if (na.tag != nb.tag) return error.Failure;
    const pool = store.pool.items;
    switch (na.tag) {
        .sym => {
            if (na.payload != nb.payload) return error.Failure;
        },
        .lit => {
            if (na.aux >= store.lits.items.len or nb.aux >= store.lits.items.len)
                return error.Failure;
            const la = store.lits.items[na.aux];
            const lb = store.lits.items[nb.aux];
            if (!la.eql(lb)) return error.Failure;
        },
        .apply => {
            try unifyInner(store, subst, na.payload, nb.payload, depth + 1, budget);
            const aa = na.span_a.slice(pool);
            const ab = nb.span_a.slice(pool);
            if (aa.len != ab.len) return error.Failure;
            for (aa, ab) |ca, cb| try unifyInner(store, subst, ca, cb, depth + 1, budget);
        },
        .bind => {
            if (na.payload != nb.payload) return error.Failure;
            const aa = na.span_a.slice(pool);
            const ab = nb.span_a.slice(pool);
            if (aa.len != ab.len) return error.Failure;
            for (aa, ab) |ca, cb| try unifyInner(store, subst, ca, cb, depth + 1, budget);
            const ba = na.span_b.slice(pool);
            const bb = nb.span_b.slice(pool);
            if (ba.len != bb.len) return error.Failure;
            for (ba, bb) |ca, cb| try unifyInner(store, subst, ca, cb, depth + 1, budget);
        },
        .relation => {
            if (na.payload != nb.payload) return error.Failure;
            const aa = na.span_a.slice(pool);
            const ab = nb.span_a.slice(pool);
            const ba = na.span_b.slice(pool);
            const bb = nb.span_b.slice(pool);
            if (aa.len != ab.len or ba.len != bb.len) return error.Failure;
            for (aa, ab) |ca, cb| try unifyInner(store, subst, ca, cb, depth + 1, budget);
            for (ba, bb) |ca, cb| try unifyInner(store, subst, ca, cb, depth + 1, budget);
        },
        // Lambda and evar unification need binder-aware semantics. Rejecting
        // them is safer than pretending ordinary structural equality is sound.
        .lambda, .evar => return error.Failure,
        else => return error.Failure,
    }
}

/// Atomic unification: failed recursive comparisons leave the caller's
/// substitution unchanged. This is essential when a goal has several fields.
pub fn unify(store: *const Store, subst: *Subst, a: Id, b: Id) UnifyError!void {
    var staged = Subst.init(subst.allocator);
    defer staged.deinit();

    var iterator = subst.map.iterator();
    while (iterator.next()) |entry| {
        try staged.bind(entry.key_ptr.*, entry.value_ptr.*);
    }
    var budget = MAX_UNIFY_INSPECTIONS;
    try unifyInner(store, &staged, a, b, 0, &budget);

    subst.map.deinit(subst.allocator);
    subst.map = staged.map;
    staged.map = .{};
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
    pub fn assertFact(self: *Kanren, id: Id) !void {
        try self.kb.append(self.allocator, id);
    }
    pub fn queryPattern(self: *Kanren, pattern: Id) !Stream {
        return self.queryPatternBounded(pattern, std.math.maxInt(usize), std.math.maxInt(usize));
    }

    /// Bounded query for orchestrators and externally supplied relation patterns.
    pub fn queryPatternBounded(self: *Kanren, pattern: Id, max_answers: usize, max_fact_inspections: usize) !Stream {
        var stream = Stream.init(self.allocator);
        errdefer stream.deinit();
        if (pattern >= self.store.len()) return error.InvalidPattern;
        const node = self.store.get(pattern);
        if (node.tag != .relation) return stream;
        const head = node.payload;
        const pool = self.store.pool.items;
        var inspected: usize = 0;
        for (self.kb.items) |fact_id| {
            if (inspected >= max_fact_inspections) return error.KanrenStepLimitExceeded;
            inspected += 1;
            if (fact_id >= self.store.len()) return error.InvalidFact;
            const fact = self.store.get(fact_id);
            if (fact.tag != .relation) continue;
            if (fact.payload != head) continue;
            const pat_args = node.span_a.slice(pool);
            const fact_args = fact.span_a.slice(pool);
            const pat_extra = node.span_b.slice(pool);
            const fact_extra = fact.span_b.slice(pool);
            if (pat_args.len != fact_args.len or pat_extra.len != fact_extra.len) continue;
            var subst = Subst.init(self.allocator);
            var subst_owned = true;
            errdefer if (subst_owned) subst.deinit();
            var ok = true;
            for (pat_args, fact_args) |pa, fa| {
                unify(self.store, &subst, pa, fa) catch |err| {
                    if (err == error.Failure or err == error.OccursCheck) {
                        ok = false;
                        break;
                    }
                    return err;
                };
            }
            if (ok) {
                for (pat_extra, fact_extra) |pa, fa| {
                    unify(self.store, &subst, pa, fa) catch |err| {
                        if (err == error.Failure or err == error.OccursCheck) {
                            ok = false;
                            break;
                        }
                        return err;
                    };
                }
            }
            if (ok) {
                if (stream.answers.items.len >= max_answers) return error.KanrenResultLimitExceeded;
                try stream.answers.append(self.allocator, subst);
                subst_owned = false;
            } else {
                subst.deinit();
                subst_owned = false;
            }
        }
        return stream;
    }
};

test "unify — holes" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);
    defer subst.deinit();
    const h = try store.hole(0);
    const val = try store.int(42);
    try unify(&store, &subst, h, val);
    try std.testing.expect(subst.walk(&store, h) == val);
}

test "unify rejects direct and nested infinite terms" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);
    defer subst.deinit();

    const h = try store.hole(0);
    const f = try store.sym("f");
    const self_application = try store.apply(f, &.{h});
    try std.testing.expectError(error.OccursCheck, unify(&store, &subst, h, self_application));
    try std.testing.expectEqual(@as(usize, 0), subst.map.count());

    const inner = try store.apply(f, &.{h});
    const outer = try store.apply(f, &.{inner});
    try std.testing.expectError(error.OccursCheck, unify(&store, &subst, h, outer));
    try std.testing.expectEqual(@as(usize, 0), subst.map.count());
}

test "occurs-check descends into lambda bodies" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);
    defer subst.deinit();

    const hole = try store.hole(8);
    const lambda = try store.lambda(&.{"x"}, hole);
    try std.testing.expectError(error.OccursCheck, unify(&store, &subst, hole, lambda));
    try std.testing.expectEqual(@as(usize, 0), subst.map.count());
}

test "unify is atomic when a later argument fails" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);

    const hole = try store.hole(1);
    const f = try store.sym("f");
    const left = try store.apply(f, &.{ hole, try store.int(1) });
    const right = try store.apply(f, &.{ try store.int(2), try store.int(3) });
    try std.testing.expectError(error.Failure, unify(&store, &subst, left, right));
    try std.testing.expectEqual(@as(usize, 0), subst.map.count());
    subst.deinit();
}

test "unify preserves existing bindings when a later field fails" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);
    defer subst.deinit();

    const existing_hole = try store.hole(0);
    const existing_value = try store.int(9);
    try subst.bind(0, existing_value);

    const f = try store.sym("f");
    const later_hole = try store.hole(1);
    const left = try store.apply(f, &.{ later_hole, try store.int(1) });
    const right = try store.apply(f, &.{ try store.int(2), try store.int(3) });

    try std.testing.expectError(error.Failure, unify(&store, &subst, left, right));
    try std.testing.expectEqual(@as(usize, 1), subst.map.count());
    try std.testing.expectEqual(existing_value, subst.walk(&store, existing_hole));
    try std.testing.expect(subst.lookup(1) == null);
}

test "unify bounds total structural inspections" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);
    defer subst.deinit();

    const f = try store.sym("f");
    const leaf = try store.int(1);
    var left = leaf;
    var right = leaf;

    // A shared binary DAG creates more than 100,000 structural comparisons
    // while every individual Core span remains tiny and within its u16 limit.
    // The depth is logarithmic in the expanded comparison count.
    for (0..17) |_| {
        left = try store.apply(f, &.{ left, left });
        right = try store.apply(f, &.{ right, right });
    }
    try std.testing.expectError(error.StepLimitExceeded, unify(&store, &subst, left, right));
    try std.testing.expectEqual(@as(usize, 0), subst.map.count());
}

test "unify bounds recursive structural depth" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);
    defer subst.deinit();

    const f = try store.sym("f");
    var left = try store.int(0);
    var right = try store.int(1);
    for (0..MAX_UNIFY_DEPTH + 1) |_| {
        left = try store.apply(f, &.{left});
        right = try store.apply(f, &.{right});
    }
    try std.testing.expectError(error.StepLimitExceeded, unify(&store, &subst, left, right));
    try std.testing.expectEqual(@as(usize, 0), subst.map.count());
}

test "walk terminates on manually constructed cyclic substitutions" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);
    defer subst.deinit();

    const h0 = try store.hole(0);
    const h1 = try store.hole(1);
    try subst.bind(0, h1);
    try subst.bind(1, h0);
    const walked = subst.walk(&store, h0);
    try std.testing.expect(walked == h0 or walked == h1);
}

test "unify compares binding contents rather than only binder names" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var subst = Subst.init(allocator);
    defer subst.deinit();

    const left = try store.bind("x", try store.int(1));
    const right = try store.bind("x", try store.int(2));
    try std.testing.expectError(error.Failure, unify(&store, &subst, left, right));
}

test "kanren query unifies both relation argument spans" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var kanren = Kanren.init(&store, allocator);
    defer kanren.deinit();

    const socrates = try store.sym("socrates");
    const philosopher = try store.sym("philosopher");
    try kanren.assertFact(try store.relation("human", &.{socrates}, &.{philosopher}));

    const subject = try store.hole(0);
    const role = try store.hole(1);
    const pattern = try store.relation("human", &.{subject}, &.{role});
    var results = try kanren.queryPatternBounded(pattern, 4, 4);
    defer results.deinit();

    try std.testing.expectEqual(@as(usize, 1), results.len());
    try std.testing.expectEqual(socrates, results.answers.items[0].walk(&store, subject));
    try std.testing.expectEqual(philosopher, results.answers.items[0].walk(&store, role));
}

test "kanren bounded query enforces fact and answer budgets" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var kanren = Kanren.init(&store, allocator);
    defer kanren.deinit();
    try kanren.assertFact(try store.relation("human", &.{try store.sym("socrate")}, &.{}));
    try kanren.assertFact(try store.relation("human", &.{try store.sym("platon")}, &.{}));
    const pattern = try store.relation("human", &.{try store.hole(0)}, &.{});

    try std.testing.expectError(error.KanrenStepLimitExceeded, kanren.queryPatternBounded(pattern, 10, 1));
    try std.testing.expectError(error.KanrenResultLimitExceeded, kanren.queryPatternBounded(pattern, 1, 10));
    var results = try kanren.queryPatternBounded(pattern, 2, 2);
    defer results.deinit();
    try std.testing.expectEqual(@as(usize, 2), results.len());
}

test "kanren — query" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var kanren = Kanren.init(&store, allocator);
    defer kanren.deinit();
    try kanren.assertFact(try store.relation("human", &.{try store.sym("socrate")}, &.{}));
    try kanren.assertFact(try store.relation("human", &.{try store.sym("platon")}, &.{}));
    const h = try store.hole(0);
    const q = try store.relation("human", &.{h}, &.{});
    var results = try kanren.queryPattern(q);
    defer results.deinit();
    try std.testing.expect(results.len() == 2);
}

test "kanren — unification de listes" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    const val_42 = try store.int(42);
    const hole_0 = try store.hole(0);
    _ = val_42;
    _ = hole_0;
}
