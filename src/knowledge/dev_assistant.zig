//! Development-assistance planning over Heaven's heterogeneous reasoning engines.
//! This module plans bounded queries; it does not edit source or certify candidates.
const std = @import("std");
const orchestrator = @import("knowledge_orchestrator");
const reasoning = @import("knowledge_reasoning");
const expr = @import("expr");

pub const Task = enum {
    complete_hole,
    infer_type,
    diagnose_type_error,
    discover_instance,
    derive_api_usage,
    synthesize_pattern,
    generate_property,
    prove_obligation,
    explain_constraint,
    plan_refactor,
};

pub const Acceptance = enum {
    proposal_only,
    require_typecheck,
    require_tests,
    require_kernel_proof,
};

pub const Plan = struct {
    request: orchestrator.Request,
    acceptance: Acceptance,
    may_edit_source: bool = false,
    requires_source_snapshot: bool = true,
};

// Only currently registered built-in search adapters are selected.
const logic_engines: []const reasoning.Engine = &.{ .minikanren, .prolog };
// Both registered adapters advertise relational_logic. Typechecking and kernel
// checking remain independent validation gates.
const logic_capabilities: []const orchestrator.Capability = &.{.relational_logic};

/// Build a deterministic engine-selection plan from a typed development task.
/// The query must already be elaborated and bounded by the caller.
pub fn plan(task: Task, query: []const u8) Plan {
    const preferred = logic_engines;
    const required = logic_capabilities;
    const acceptance: Acceptance = switch (task) {
        .prove_obligation => .require_kernel_proof,
        .generate_property, .synthesize_pattern, .plan_refactor => .require_tests,
        .complete_hole, .infer_type, .diagnose_type_error, .discover_instance,
        .derive_api_usage, .explain_constraint => .require_typecheck,
    };
    return .{
        .request = .{
            .query = query,
            .required = required,
            .preferred_engines = preferred,
            .max_engines = preferred.len,
            .max_results = 32,
        },
        .acceptance = acceptance,
        .may_edit_source = false,
    };
}

/// Borrowed, immutable typing context captured from one compiler workspace snapshot.
/// All expression IDs refer to the same Core Store and must remain valid for the
/// complete lifetime of the query. No solver may mutate this store.
pub const LocalBinding = struct {
    name: []const u8,
    ty: expr.Id,
    quantity: expr.Quantity,
};

pub const DevelopmentContext = struct {
    source_snapshot_id: []const u8,
    store: *const expr.Store,
    hole_id: u32,
    hole_expr: expr.Id,
    expected_type: expr.Id,
    locals: []const LocalBinding = &.{},
    allowed_effects: []const []const u8 = &.{},
    capabilities: []const []const u8 = &.{},
    obligations: []const expr.Id = &.{},
};

fn validateQuery(query: []const u8, limits: ContextLimits) ContextError!void {
    if (query.len == 0) return error.EmptyQuery;
    if (query.len > @min(limits.max_query_bytes, HARD_MAX_QUERY_BYTES)) return error.QueryTooLarge;
}

/// Derive the hole identity from the actual Core node instead of accepting
/// a caller-supplied numeric ID that could refer to a different metavariable.
pub fn contextForHole(
    source_snapshot_id: []const u8,
    store: *const expr.Store,
    hole_expr: expr.Id,
    expected_type: expr.Id,
    locals: []const LocalBinding,
    allowed_effects: []const []const u8,
    capabilities: []const []const u8,
    obligations: []const expr.Id,
) ContextError!DevelopmentContext {
    if (hole_expr >= store.len()) return error.InvalidHoleReference;
    const node = store.get(hole_expr);
    if (node.tag != .hole) return error.InvalidHoleReference;
    return .{
        .source_snapshot_id = source_snapshot_id,
        .store = store,
        .hole_id = node.payload,
        .hole_expr = hole_expr,
        .expected_type = expected_type,
        .locals = locals,
        .allowed_effects = allowed_effects,
        .capabilities = capabilities,
        .obligations = obligations,
    };
}

const HARD_MAX_SNAPSHOT_ID_BYTES: usize = 128;
const HARD_MAX_QUERY_BYTES: usize = orchestrator.MAX_QUERY_BYTES;
const HARD_MAX_STORE_NODES: usize = 1_000_000;
const HARD_MAX_LOCALS: usize = 256;
const HARD_MAX_LABEL_COUNT: usize = 64;
const HARD_MAX_LABEL_BYTES: usize = 128;
const HARD_MAX_OBLIGATIONS: usize = 256;

pub const ContextLimits = struct {
    max_snapshot_id_bytes: usize = 128,
    max_query_bytes: usize = orchestrator.MAX_QUERY_BYTES,
    max_store_nodes: usize = 1_000_000,
    max_locals: usize = 256,
    max_label_count: usize = 64,
    max_label_bytes: usize = 128,
    max_obligations: usize = 256,
};

pub const ContextError = error{
    EmptyQuery,
    QueryTooLarge,
    MissingSnapshotIdentity,
    SnapshotIdentityTooLong,
    StoreNodeLimitExceeded,
    InvalidHoleReference,
    InvalidExpectedType,
    InvalidLocalBinding,
    DuplicateLocalBinding,
    InvalidEffectLabel,
    InvalidCapabilityLabel,
    InvalidObligation,
    ContextLimitExceeded,
};

/// Validate structural integrity and resource bounds before exposing context
/// to either logic engine. This does not typecheck or prove the context.
pub fn validateContext(context: DevelopmentContext, limits: ContextLimits) ContextError!void {
    if (context.source_snapshot_id.len == 0) return error.MissingSnapshotIdentity;
    if (context.source_snapshot_id.len > @min(limits.max_snapshot_id_bytes, HARD_MAX_SNAPSHOT_ID_BYTES))
        return error.SnapshotIdentityTooLong;
    if (context.store.len() > @min(limits.max_store_nodes, HARD_MAX_STORE_NODES)) return error.StoreNodeLimitExceeded;
    if (context.hole_expr >= context.store.len()) return error.InvalidHoleReference;
    const hole_node = context.store.get(context.hole_expr);
    if (hole_node.tag != .hole or hole_node.payload != context.hole_id)
        return error.InvalidHoleReference;
    if (context.expected_type >= context.store.len()) return error.InvalidExpectedType;
    if (context.locals.len > @min(limits.max_locals, HARD_MAX_LOCALS) or
        context.obligations.len > @min(limits.max_obligations, HARD_MAX_OBLIGATIONS))
        return error.ContextLimitExceeded;

    for (context.locals, 0..) |binding, index| {
        if (binding.name.len == 0 or binding.name.len > @min(limits.max_label_bytes, HARD_MAX_LABEL_BYTES) or
            binding.ty >= context.store.len())
            return error.InvalidLocalBinding;
        for (context.locals[index + 1 ..]) |other| {
            if (std.mem.eql(u8, binding.name, other.name))
                return error.DuplicateLocalBinding;
        }
    }

    if (context.allowed_effects.len > @min(limits.max_label_count, HARD_MAX_LABEL_COUNT) or
        context.capabilities.len > @min(limits.max_label_count, HARD_MAX_LABEL_COUNT))
        return error.ContextLimitExceeded;
    for (context.allowed_effects) |effect| {
        if (effect.len == 0 or effect.len > @min(limits.max_label_bytes, HARD_MAX_LABEL_BYTES))
            return error.InvalidEffectLabel;
    }
    for (context.capabilities) |capability| {
        if (capability.len == 0 or capability.len > @min(limits.max_label_bytes, HARD_MAX_LABEL_BYTES))
            return error.InvalidCapabilityLabel;
    }
    for (context.obligations) |obligation| {
        if (obligation >= context.store.len()) return error.InvalidObligation;
    }
}

test "prepared plans reject empty and oversized queries before dispatch" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(0);
    const nat = try store.sym("Nat");
    const context = DevelopmentContext{
        .source_snapshot_id = "workspace:revision-1",
        .store = &store,
        .hole_id = 0,
        .hole_expr = hole,
        .expected_type = nat,
    };
    try std.testing.expectError(error.EmptyQuery, prepare(.complete_hole, "", context, .{}));
    try std.testing.expectError(error.QueryTooLarge, prepare(.complete_hole, "long query", context, .{ .max_query_bytes = 4 }));
}

test "caller cannot raise hard query or context limits" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(0);
    const nat = try store.sym("Nat");
    const context = DevelopmentContext{
        .source_snapshot_id = "workspace:revision-1",
        .store = &store,
        .hole_id = 0,
        .hole_expr = hole,
        .expected_type = nat,
    };
    const too_long = try std.testing.allocator.alloc(u8, HARD_MAX_QUERY_BYTES + 1);
    defer std.testing.allocator.free(too_long);
    @memset(too_long, 'q');
    try std.testing.expectError(error.QueryTooLarge, prepare(
        .complete_hole,
        too_long,
        context,
        .{ .max_query_bytes = HARD_MAX_QUERY_BYTES + 1 },
    ));
}

test "development context preserves QTT quantities and validates a real Core hole" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(7);
    const nat = try store.sym("Nat");
    const vector = try store.apply(try store.sym("Vec"), &.{nat});
    const locals = [_]LocalBinding{
        .{ .name = "stream", .ty = vector, .quantity = .linear },
        .{ .name = "counter", .ty = nat, .quantity = .omega },
        .{ .name = "proof", .ty = nat, .quantity = .erased },
    };
    const context = DevelopmentContext{
        .source_snapshot_id = "workspace:revision-42",
        .store = &store,
        .hole_id = 7,
        .hole_expr = hole,
        .expected_type = vector,
        .locals = &locals,
        .allowed_effects = &.{"IO"},
        .capabilities = &.{"Network"},
    };
    try validateContext(context, .{});
    try std.testing.expectEqual(expr.Quantity.linear, context.locals[0].quantity);
    try std.testing.expectEqual(expr.Quantity.omega, context.locals[1].quantity);
    try std.testing.expectEqual(expr.Quantity.erased, context.locals[2].quantity);
}

test "prepared development plan validates its source-bound Core context" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(4);
    const nat = try store.sym("Nat");
    const prepared = try prepare(.complete_hole, "complete hole", .{
        .source_snapshot_id = "workspace:revision-9",
        .store = &store,
        .hole_id = 4,
        .hole_expr = hole,
        .expected_type = nat,
    }, .{});
    try std.testing.expectEqualStrings("workspace:revision-9", prepared.context.source_snapshot_id);
    try std.testing.expectEqual(Acceptance.require_typecheck, prepared.plan.acceptance);
}

test "prepareHole derives the hole identity from Core" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(19);
    const nat = try store.sym("Nat");
    const prepared = try prepareHole(
        .complete_hole,
        "fill the hole",
        "workspace:revision-19",
        &store,
        hole,
        nat,
        &.{},
        &.{},
        &.{},
        &.{},
        .{},
    );
    try std.testing.expectEqual(@as(u32, 19), prepared.context.hole_id);
    try std.testing.expectEqual(hole, prepared.context.hole_expr);
}

test "contextForHole rejects non-hole Core expressions" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const nat = try store.sym("Nat");
    try std.testing.expectError(error.InvalidHoleReference, contextForHole(
        "workspace:revision-1",
        &store,
        nat,
        nat,
        &.{},
        &.{},
        &.{},
        &.{},
    ));
}

test "development context rejects a hole from another Core identity" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(2);
    const nat = try store.sym("Nat");
    try std.testing.expectError(error.InvalidHoleReference, validateContext(.{
        .source_snapshot_id = "workspace:revision-1",
        .store = &store,
        .hole_id = 3,
        .hole_expr = hole,
        .expected_type = nat,
    }, .{}));
}

test "development context rejects duplicate names and excessive resources" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(0);
    const nat = try store.sym("Nat");
    const locals = [_]LocalBinding{
        .{ .name = "x", .ty = nat, .quantity = .one },
        .{ .name = "x", .ty = nat, .quantity = .omega },
    };
    const context = DevelopmentContext{
        .source_snapshot_id = "workspace:revision-1",
        .store = &store,
        .hole_id = 0,
        .hole_expr = hole,
        .expected_type = nat,
        .locals = &locals,
    };
    try std.testing.expectError(error.DuplicateLocalBinding, validateContext(context, .{}));
    try std.testing.expectError(error.ContextLimitExceeded, validateContext(context, .{ .max_locals = 1 }));
}

pub const PreparedPlan = struct {
    plan: Plan,
    context: DevelopmentContext,
};

pub fn prepareHole(
    task: Task,
    query: []const u8,
    source_snapshot_id: []const u8,
    store: *const expr.Store,
    hole_expr: expr.Id,
    expected_type: expr.Id,
    locals: []const LocalBinding,
    allowed_effects: []const []const u8,
    capabilities: []const []const u8,
    obligations: []const expr.Id,
    limits: ContextLimits,
) ContextError!PreparedPlan {
    try validateQuery(query, limits);
    const context = try contextForHole(
        source_snapshot_id,
        store,
        hole_expr,
        expected_type,
        locals,
        allowed_effects,
        capabilities,
        obligations,
    );
    try validateContext(context, limits);
    return .{ .plan = plan(task, query), .context = context };
}

/// Validate a real Core context before creating a solver request. The context
/// remains borrowed and must not be mutated while the plan is executing.
pub fn prepare(
    task: Task,
    query: []const u8,
    context: DevelopmentContext,
    limits: ContextLimits,
) ContextError!PreparedPlan {
    try validateQuery(query, limits);
    try validateContext(context, limits);
    return .{
        .plan = plan(task, query),
        .context = context,
    };
}

/// An engine result is never itself permission to modify a program.
/// The caller must report which independent gates actually succeeded.
pub const GateReceipt = struct {
    source_snapshot_id: []const u8,
    candidate_digest: []const u8,
};

/// Validation receipts are bound to both the exact source snapshot and the
/// exact candidate. A green check for a stale candidate cannot authorize this one.
pub const Validation = struct {
    typecheck: ?GateReceipt = null,
    tests: ?GateReceipt = null,
    kernel: ?GateReceipt = null,

    fn sameTarget(a: GateReceipt, b: GateReceipt) bool {
        return a.source_snapshot_id.len != 0 and
            a.candidate_digest.len != 0 and
            std.mem.eql(u8, a.source_snapshot_id, b.source_snapshot_id) and
            std.mem.eql(u8, a.candidate_digest, b.candidate_digest);
    }

    pub fn accepted(self: Validation, policy: Acceptance, expected: GateReceipt) bool {
        if (policy == .proposal_only) return true;
        const typecheck = self.typecheck orelse return false;
        if (!sameTarget(typecheck, expected)) return false;
        return switch (policy) {
            .proposal_only => true,
            .require_typecheck => true,
            .require_tests => blk: {
                const tests = self.tests orelse break :blk false;
                break :blk sameTarget(typecheck, tests);
            },
            .require_kernel_proof => blk: {
                const kernel = self.kernel orelse break :blk false;
                break :blk sameTarget(typecheck, kernel);
            },
        };
    }
};

test "type-driven hole completion selects relational engines and requires typechecking" {
    const p = plan(.complete_hole, "hole ?h : Vec Nat");
    try std.testing.expectEqualStrings("hole ?h : Vec Nat", p.request.query);
    try std.testing.expectEqual(Acceptance.require_typecheck, p.acceptance);
    try std.testing.expectEqual(@as(usize, 1), p.request.required.len);
    try std.testing.expectEqual(orchestrator.Capability.relational_logic, p.request.required[0]);
    try std.testing.expect(!p.may_edit_source);
    try std.testing.expectEqual(@as(usize, 2), p.request.preferred_engines.len);
    try std.testing.expectEqual(reasoning.Engine.minikanren, p.request.preferred_engines[0]);
    try std.testing.expectEqual(reasoning.Engine.prolog, p.request.preferred_engines[1]);
}

test "proof search cannot be accepted without the trusted kernel" {
    const p = plan(.prove_obligation, "goal: theorem commutative_add");
    try std.testing.expectEqual(Acceptance.require_kernel_proof, p.acceptance);
    const target = GateReceipt{ .source_snapshot_id = "snapshot-A", .candidate_digest = "candidate-A" };
    try std.testing.expect(!(Validation{ .tests = target, .kernel = target }).accepted(p.acceptance, target));
    try std.testing.expect(!(Validation{ .typecheck = target, .kernel = .{
        .source_snapshot_id = "snapshot-B",
        .candidate_digest = "candidate-A",
    } }).accepted(p.acceptance, target));
    try std.testing.expect((Validation{ .typecheck = target, .kernel = target }).accepted(p.acceptance, target));
}

test "typecheck receipt must match the requested source and candidate" {
    const p = plan(.complete_hole, "complete hole");
    const expected = GateReceipt{ .source_snapshot_id = "snapshot-new", .candidate_digest = "candidate-new" };
    try std.testing.expect(!(Validation{ .typecheck = .{
        .source_snapshot_id = "snapshot-old",
        .candidate_digest = "candidate-old",
    } }).accepted(p.acceptance, expected));
    try std.testing.expect((Validation{ .typecheck = expected }).accepted(p.acceptance, expected));
}

test "test generation requires both typechecking and tests" {
    const p = plan(.generate_property, "property associativity");
    const target = GateReceipt{ .source_snapshot_id = "snapshot-A", .candidate_digest = "candidate-A" };
    try std.testing.expect(!(Validation{ .typecheck = target }).accepted(p.acceptance, target));
    try std.testing.expect(!(Validation{ .typecheck = target, .tests = .{
        .source_snapshot_id = "snapshot-A",
        .candidate_digest = "candidate-B",
    } }).accepted(p.acceptance, target));
    try std.testing.expect((Validation{ .typecheck = target, .tests = target }).accepted(p.acceptance, target));
}

    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(7);
    const nat = try store.sym("Nat");
    const vector = try store.apply(try store.sym("Vec"), &.{nat});
    const locals = [_]LocalBinding{
        .{ .name = "stream", .ty = vector, .quantity = .linear },
        .{ .name = "counter", .ty = nat, .quantity = .omega },
        .{ .name = "proof", .ty = nat, .quantity = .erased },
    };
    const context = DevelopmentContext{
        .source_snapshot_id = "workspace:revision-42",
        .store = &store,
        .hole_id = 7,
        .hole_expr = hole,
        .expected_type = vector,
        .locals = &locals,
        .allowed_effects = &.{"IO"},
        .capabilities = &.{"Network"},
    };
    try validateContext(context, .{});
    try std.testing.expectEqual(expr.Quantity.linear, context.locals[0].quantity);
    try std.testing.expectEqual(expr.Quantity.omega, context.locals[1].quantity);
    try std.testing.expectEqual(expr.Quantity.erased, context.locals[2].quantity);
}

test "prepared development plan validates its source-bound Core context" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(4);
    const nat = try store.sym("Nat");
    const prepared = try prepare(.complete_hole, "complete hole", .{
        .source_snapshot_id = "workspace:revision-9",
        .store = &store,
        .hole_id = 4,
        .hole_expr = hole,
        .expected_type = nat,
    }, .{});
    try std.testing.expectEqualStrings("workspace:revision-9", prepared.context.source_snapshot_id);
    try std.testing.expectEqual(Acceptance.require_typecheck, prepared.plan.acceptance);
}

test "prepareHole derives the hole identity from Core" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(19);
    const nat = try store.sym("Nat");
    const prepared = try prepareHole(
        .complete_hole,
        "fill the hole",
        "workspace:revision-19",
        &store,
        hole,
        nat,
        &.{},
        &.{},
        &.{},
        &.{},
        .{},
    );
    try std.testing.expectEqual(@as(u32, 19), prepared.context.hole_id);
    try std.testing.expectEqual(hole, prepared.context.hole_expr);
}

test "contextForHole rejects non-hole Core expressions" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const nat = try store.sym("Nat");
    try std.testing.expectError(error.InvalidHoleReference, contextForHole(
        "workspace:revision-1",
        &store,
        nat,
        nat,
        &.{},
        &.{},
        &.{},
        &.{},
    ));
}

test "development context rejects a hole from another Core identity" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(2);
    const nat = try store.sym("Nat");
    try std.testing.expectError(error.InvalidHoleReference, validateContext(.{
        .source_snapshot_id = "workspace:revision-1",
        .store = &store,
        .hole_id = 3,
        .hole_expr = hole,
        .expected_type = nat,
    }, .{}));
}

test "development context rejects duplicate names and excessive resources" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    const hole = try store.hole(0);
    const nat = try store.sym("Nat");
    const locals = [_]LocalBinding{
        .{ .name = "x", .ty = nat, .quantity = .one },
        .{ .name = "x", .ty = nat, .quantity = .omega },
    };
    const context = DevelopmentContext{
        .source_snapshot_id = "workspace:revision-1",
        .store = &store,
        .hole_id = 0,
        .hole_expr = hole,
        .expected_type = nat,
        .locals = &locals,
    };
    try std.testing.expectError(error.DuplicateLocalBinding, validateContext(context, .{}));
    try std.testing.expectError(error.ContextLimitExceeded, validateContext(context, .{ .max_locals = 1 }));
}

pub const PreparedPlan = struct {
    plan: Plan,
    context: DevelopmentContext,
};

pub fn prepareHole(
    task: Task,
    query: []const u8,
    source_snapshot_id: []const u8,
    store: *const expr.Store,
    hole_expr: expr.Id,
    expected_type: expr.Id,
    locals: []const LocalBinding,
    allowed_effects: []const []const u8,
    capabilities: []const []const u8,
    obligations: []const expr.Id,
    limits: ContextLimits,
) ContextError!PreparedPlan {
    try validateQuery(query, limits);
    const context = try contextForHole(
        source_snapshot_id,
        store,
        hole_expr,
        expected_type,
        locals,
        allowed_effects,
        capabilities,
        obligations,
    );
    try validateContext(context, limits);
    return .{ .plan = plan(task, query), .context = context };
}

/// Validate a real Core context before creating a solver request. The context
/// remains borrowed and must not be mutated while the plan is executing.
pub fn prepare(
    task: Task,
    query: []const u8,
    context: DevelopmentContext,
    limits: ContextLimits,
) ContextError!PreparedPlan {
    try validateQuery(query, limits);
    try validateContext(context, limits);
    return .{
        .plan = plan(task, query),
        .context = context,
    };
}

/// An engine result is never itself permission to modify a program.
/// The caller must report which independent gates actually succeeded.
pub const GateReceipt = struct {
    source_snapshot_id: []const u8,
    candidate_digest: []const u8,
};

/// Validation receipts are bound to both the exact source snapshot and the
/// exact candidate. A green check for a stale candidate cannot authorize this one.
pub const Validation = struct {
    typecheck: ?GateReceipt = null,
    tests: ?GateReceipt = null,
    kernel: ?GateReceipt = null,

    fn sameTarget(a: GateReceipt, b: GateReceipt) bool {
        return a.source_snapshot_id.len != 0 and
            a.candidate_digest.len != 0 and
            std.mem.eql(u8, a.source_snapshot_id, b.source_snapshot_id) and
            std.mem.eql(u8, a.candidate_digest, b.candidate_digest);
    }

    pub fn accepted(self: Validation, policy: Acceptance, expected: GateReceipt) bool {
        if (policy == .proposal_only) return true;
        const typecheck = self.typecheck orelse return false;
        if (!sameTarget(typecheck, expected)) return false;
        return switch (policy) {
            .proposal_only => true,
            .require_typecheck => true,
            .require_tests => blk: {
                const tests = self.tests orelse break :blk false;
                break :blk sameTarget(typecheck, tests);
            },
            .require_kernel_proof => blk: {
                const kernel = self.kernel orelse break :blk false;
                break :blk sameTarget(typecheck, kernel);
            },
        };
    }
};

test "type-driven hole completion selects relational engines and requires typechecking" {
    const p = plan(.complete_hole, "hole ?h : Vec Nat");
    try std.testing.expectEqualStrings("hole ?h : Vec Nat", p.request.query);
    try std.testing.expectEqual(Acceptance.require_typecheck, p.acceptance);
    try std.testing.expectEqual(@as(usize, 1), p.request.required.len);
    try std.testing.expectEqual(orchestrator.Capability.relational_logic, p.request.required[0]);
    try std.testing.expect(!p.may_edit_source);
    try std.testing.expectEqual(@as(usize, 2), p.request.preferred_engines.len);
    try std.testing.expectEqual(reasoning.Engine.minikanren, p.request.preferred_engines[0]);
    try std.testing.expectEqual(reasoning.Engine.prolog, p.request.preferred_engines[1]);
}

test "proof search cannot be accepted without the trusted kernel" {
    const p = plan(.prove_obligation, "goal: theorem commutative_add");
    try std.testing.expectEqual(Acceptance.require_kernel_proof, p.acceptance);
    const target = GateReceipt{ .source_snapshot_id = "snapshot-A", .candidate_digest = "candidate-A" };
    try std.testing.expect(!(Validation{ .tests = target, .kernel = target }).accepted(p.acceptance, target));
    try std.testing.expect(!(Validation{ .typecheck = target, .kernel = .{
        .source_snapshot_id = "snapshot-B",
        .candidate_digest = "candidate-A",
    } }).accepted(p.acceptance, target));
    try std.testing.expect((Validation{ .typecheck = target, .kernel = target }).accepted(p.acceptance, target));
}

test "typecheck receipt must match the requested source and candidate" {
    const p = plan(.complete_hole, "complete hole");
    const expected = GateReceipt{ .source_snapshot_id = "snapshot-new", .candidate_digest = "candidate-new" };
    try std.testing.expect(!(Validation{ .typecheck = .{
        .source_snapshot_id = "snapshot-old",
        .candidate_digest = "candidate-old",
    } }).accepted(p.acceptance, expected));
    try std.testing.expect((Validation{ .typecheck = expected }).accepted(p.acceptance, expected));
}

test "test generation requires both typechecking and tests" {
    const p = plan(.generate_property, "property associativity");
    const target = GateReceipt{ .source_snapshot_id = "snapshot-A", .candidate_digest = "candidate-A" };
    try std.testing.expect(!(Validation{ .typecheck = target }).accepted(p.acceptance, target));
    try std.testing.expect(!(Validation{ .typecheck = target, .tests = .{
        .source_snapshot_id = "snapshot-A",
        .candidate_digest = "candidate-B",
    } }).accepted(p.acceptance, target));
    try std.testing.expect((Validation{ .typecheck = target, .tests = target }).accepted(p.acceptance, target));
}
