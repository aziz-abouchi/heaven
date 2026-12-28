//! Development-assistance planning over Heaven's heterogeneous reasoning engines.
//! This module plans bounded queries; it does not edit source or certify candidates.
const std = @import("std");
const orchestrator = @import("knowledge_orchestrator");
const reasoning = @import("knowledge_reasoning");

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
const type_driven: []const reasoning.Engine = &.{ .minikanren, .prolog, .typechecker };
const proof_search: []const reasoning.Engine = &.{ .minikanren, .prolog, .lean, .rocq };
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
    try std.testing.expectEqual(@as(usize, 3), p.request.preferred_engines.len);
    try std.testing.expectEqual(reasoning.Engine.minikanren, p.request.preferred_engines[0]);
    try std.testing.expectEqual(reasoning.Engine.prolog, p.request.preferred_engines[1]);
    try std.testing.expectEqual(reasoning.Engine.typechecker, p.request.preferred_engines[2]);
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
