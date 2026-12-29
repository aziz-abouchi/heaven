//! Resource budget configuration and evidence-aware accounting.
//!
//! A configured limit is policy, not a measurement. Observations retain
//! their measured/estimated/unavailable precision and an explicit scope.
//! A scope mismatch is rejected rather than silently charged to a task.

const std = @import("std");
const precision_mod = @import("../../platform/abi/precision.zig");

pub const Metric = precision_mod.Metric;
pub const Precision = precision_mod.Precision;

pub const Budget = struct {
    cpu_ns: ?u64 = null,
    memory_bytes: ?usize = null,
    energy_pj: ?u64 = null,
};

/// Accounting scope of an observation. More precise than Profile.ScopeKind.
pub const Scope = enum { task, actor, process, runtime, node, device, hardware_domain };

pub const BudgetStatus = enum { not_configured, unavailable, scope_mismatch, within_budget, exhausted, estimated_within_budget, estimated_exhausted };

/// One observation plus its attribution boundary.
pub const Observation = struct {
    value: Metric(u64) = .unavailable,
    scope: Scope,
};

/// Read model shared by Profiler, resource-budget inspection and Hab.
pub const Evaluation = struct {
    limit: ?u64 = null,
    observation: Observation,
    expected_scope: Scope,
    remaining: ?u64 = null,
    overrun: ?u64 = null,
    status: BudgetStatus,

    pub fn precision(self: Evaluation) Precision {
        return self.observation.value.precision();
    }
};

/// Evaluate one resource dimension without enforcing or changing task state.
pub fn evaluate(limit: ?u64, observation: Observation, expected_scope: Scope) Evaluation {
    if (limit == null) return .{
        .limit = null, .observation = observation, .expected_scope = expected_scope,
        .status = .not_configured,
    };
    if (observation.scope != expected_scope) return .{
        .limit = limit, .observation = observation, .expected_scope = expected_scope,
        .status = .scope_mismatch,
    };
    const used = observation.value.valueOrNull() orelse return .{
        .limit = limit, .observation = observation, .expected_scope = expected_scope,
        .status = .unavailable,
    };
    const allowance = limit.?;
    return .{
        .limit = allowance, .observation = observation, .expected_scope = expected_scope,
        .remaining = if (used >= allowance) 0 else allowance - used,
        .overrun = if (used > allowance) used - allowance else null,
        .status = if (observation.value.precision() == .estimated)\n            (if (used >= allowance) .estimated_exhausted else .estimated_within_budget)\n        else if (used >= allowance) .exhausted else .within_budget,
    };
}

/// Requires genuinely task-attributed CPU. Process profiler metrics are rejected.
pub fn evaluateTaskCpu(budget: Budget, observation: Observation) Evaluation {
    return evaluate(budget.cpu_ns, observation, .task);
}

test "unavailable is not treated as zero" {
    const result = evaluate(100, .{ .scope = .task }, .task);
    try std.testing.expectEqual(BudgetStatus.unavailable, result.status);
    try std.testing.expect(result.remaining == null);
}

test "estimated precision and remaining allowance are preserved" {
    const result = evaluate(100, .{ .value = .{ .estimated = 40 }, .scope = .task }, .task);
    try std.testing.expectEqual(BudgetStatus.estimated_within_budget, result.status);
    try std.testing.expectEqual(Precision.estimated, result.precision());
    try std.testing.expectEqual(@as(?u64, 60), result.remaining);
    try std.testing.expect(result.overrun == null);

    const estimated_at_limit = evaluate(100, .{ .value = .{ .estimated = 100 }, .scope = .task }, .task);
    try std.testing.expectEqual(BudgetStatus.estimated_exhausted, estimated_at_limit.status);
    try std.testing.expectEqual(@as(?u64, 0), estimated_at_limit.remaining);
}

test "exact boundary and overrun are distinguished" {
    const exact = evaluate(100, .{ .value = .{ .measured = 100 }, .scope = .task }, .task);
    try std.testing.expectEqual(BudgetStatus.exhausted, exact.status);
    try std.testing.expectEqual(@as(?u64, 0), exact.remaining);
    try std.testing.expect(exact.overrun == null);
    const over = evaluate(100, .{ .value = .{ .measured = 125 }, .scope = .task }, .task);
    try std.testing.expectEqual(@as(?u64, 25), over.overrun);
}

test "process CPU cannot be charged to a task budget" {
    const result = evaluateTaskCpu(.{ .cpu_ns = 100 }, .{
        .value = .{ .measured = 80 }, .scope = .process,
    });
    try std.testing.expectEqual(BudgetStatus.scope_mismatch, result.status);
    try std.testing.expect(result.remaining == null);
}

test "unconfigured budget does not require an observation" {
    const result = evaluate(null, .{ .scope = .hardware_domain }, .task);
    try std.testing.expectEqual(BudgetStatus.not_configured, result.status);
}
