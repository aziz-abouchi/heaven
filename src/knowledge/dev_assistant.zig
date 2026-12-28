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

const relational: []const reasoning.Engine = &.{ .minikanren, .prolog };
// Typechecking is a mandatory validation gate, not a speculative search adapter.
const type_driven: []const reasoning.Engine = &.{ .minikanren, .prolog };
// External proof assistants are not silently assumed to be installed adapters.
const proof_search: []const reasoning.Engine = &.{ .minikanren, .prolog };
const constraints: []const orchestrator.Capability = &.{ .relational_logic, .constraints };
const theorem: []const orchestrator.Capability = &.{ .relational_logic, .theorem_proving };

/// Build a deterministic engine-selection plan from a typed development task.
/// The query must already be elaborated and bounded by the caller.
pub fn plan(task: Task, query: []const u8) Plan {
    const required: []const orchestrator.Capability = switch (task) {
        .complete_hole, .infer_type, .diagnose_type_error, .discover_instance,
        .derive_api_usage, .synthesize_pattern, .explain_constraint, .plan_refactor,
        => constraints,
        .generate_property => &.{ .relational_logic, .constraints },
        .prove_obligation => theorem,
    };
    const preferred: []const reasoning.Engine = switch (task) {
        .complete_hole, .infer_type, .diagnose_type_error, .discover_instance,
        .derive_api_usage, .synthesize_pattern, .explain_constraint,
        => type_driven,
        .generate_property, .plan_refactor => relational,
        .prove_obligation => proof_search,
    };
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

pub const ContextLimits = struct {
    max_snapshot_id_bytes: usize = 128,
    max_store_nodes: usize = 1_000_000,
    max_locals: usize = 256,
    max_label_count: usize = 64,
    max_label_bytes: usize = 128,
    max_obligations: usize = 256,
};

pub const ContextError = error{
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
    if (context.source_snapshot_id.len > limits.max_snapshot_id_bytes)
        return error.SnapshotIdentityTooLong;
    if (context.store.len() > limits.max_store_nodes) return error.StoreNodeLimitExceeded;
    if (context.hole_expr >= context.store.len()) return error.InvalidHoleReference;
    const hole_node = context.store.get(context.hole_expr);
    if (hole_node.tag != .hole or hole_node.payload != context.hole_id)
        return error.InvalidHoleReference;
    if (context.expected_type >= context.store.len()) return error.InvalidExpectedType;
    if (context.locals.len > limits.max_locals or
        context.obligations.len > limits.max_obligations)
        return error.ContextLimitExceeded;

    for (context.locals, 0..) |binding, index| {
        if (binding.name.len == 0 or binding.name.len > limits.max_label_bytes or
            binding.ty >= context.store.len())
            return error.InvalidLocalBinding;
        for (context.locals[index + 1 ..]) |other| {
            if (std.mem.eql(u8, binding.name, other.name))
                return error.DuplicateLocalBinding;
        }
    }

    if (context.allowed_effects.len > limits.max_label_count or
        context.capabilities.len > limits.max_label_count)
        return error.ContextLimitExceeded;
    for (context.allowed_effects) |effect| {
        if (effect.len == 0 or effect.len > limits.max_label_bytes)
            return error.InvalidEffectLabel;
    }
    for (context.capabilities) |capability| {
        if (capability.len == 0 or capability.len > limits.max_label_bytes)
            return error.InvalidCapabilityLabel;
    }
    for (context.obligations) |obligation| {
        if (obligation >= context.store.len()) return error.InvalidObligation;
    }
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

/// An engine result is never itself permission to modify a program.
/// The caller must report which independent gates actually succeeded.
pub const Validation = struct {
    typechecked: bool = false,
    tests_passed: bool = false,
    kernel_checked: bool = false,

    pub fn accepted(self: Validation, policy: Acceptance) bool {
        return switch (policy) {
            .proposal_only => true,
            .require_typecheck => self.typechecked,
            .require_tests => self.typechecked and self.tests_passed,
            .require_kernel_proof => self.typechecked and self.kernel_checked,
        };
    }
};

test "type-driven hole completion selects relational engines and requires typechecking" {
    const p = plan(.complete_hole, "hole ?h : Vec Nat");
    try std.testing.expectEqualStrings("hole ?h : Vec Nat", p.request.query);
    try std.testing.expectEqual(Acceptance.require_typecheck, p.acceptance);
    try std.testing.expect(!p.may_edit_source);
    try std.testing.expectEqual(@as(usize, 2), p.request.preferred_engines.len);
    try std.testing.expectEqual(reasoning.Engine.minikanren, p.request.preferred_engines[0]);
    try std.testing.expectEqual(reasoning.Engine.prolog, p.request.preferred_engines[1]);
}

test "proof search cannot be accepted without the trusted kernel" {
    const p = plan(.prove_obligation, "goal: theorem commutative_add");
    try std.testing.expectEqual(Acceptance.require_kernel_proof, p.acceptance);
    try std.testing.expect(! (Validation{ .typechecked = true, .tests_passed = true }).accepted(p.acceptance));
    try std.testing.expect(!(Validation{ .kernel_checked = true }).accepted(p.acceptance));
    try std.testing.expect((Validation{ .typechecked = true, .kernel_checked = true }).accepted(p.acceptance));
}

test "test generation requires both typechecking and tests" {
    const p = plan(.generate_property, "property associativity");
    try std.testing.expect(! (Validation{ .typechecked = true }).accepted(p.acceptance));
    try std.testing.expect((Validation{ .typechecked = true, .tests_passed = true }).accepted(p.acceptance));
}
