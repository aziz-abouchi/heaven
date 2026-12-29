//! Resource budget configuration and dimension- and scope-aware accounting.
//! A configured limit is policy, not a measurement; evaluation never enforces.

const std = @import("std");
const precision_mod = @import("../../platform/abi/precision.zig");

pub const Metric = precision_mod.Metric;
pub const Precision = precision_mod.Precision;

pub const Budget = struct {
    cpu_ns: ?u64 = null,
    memory_bytes: ?usize = null,
    energy_pj: ?u64 = null,
};

/// Unit-bearing identity. Equal integers from different dimensions are not comparable.
pub const ResourceKind = enum { cpu_time_ns, memory_bytes, energy_pj };

/// Accounting scope of an observation. More precise than Profile.ScopeKind.
pub const Scope = enum { task, actor, process, runtime, node, device, hardware_domain };

pub const BudgetStatus = enum {
    not_configured,
    unavailable,
    scope_mismatch,
    dimension_mismatch,
    within_budget,
    exhausted,
    estimated_within_budget,
    estimated_exhausted,
};

/// One observation plus its dimension and attribution boundary.
pub const Observation = struct {
    value: Metric(u64) = .unavailable,
    kind: ResourceKind,
    scope: Scope,
};

/// Read model shared by Profiler, resource-budget inspection and Hab.
pub const Evaluation = struct {
    limit: ?u64 = null,
    observation: Observation,
    expected_scope: Scope,
    expected_kind: ResourceKind,
    remaining: ?u64 = null,
    overrun: ?u64 = null,
    status: BudgetStatus,

    pub fn precision(self: Evaluation) Precision {
        return self.observation.value.precision();
    }
};

/// Evaluate one resource dimension without enforcing or changing task state.
pub fn evaluate(limit: ?u64, observation: Observation, expected_scope: Scope, expected_kind: ResourceKind) Evaluation {
    if (limit == null) return .{
        .limit = null, .observation = observation, .expected_scope = expected_scope,
        .expected_kind = expected_kind, .status = .not_configured,
    };
    if (observation.kind != expected_kind) return .{
        .limit = limit, .observation = observation, .expected_scope = expected_scope,
        .expected_kind = expected_kind, .status = .dimension_mismatch,
    };
    if (observation.scope != expected_scope) return .{
        .limit = limit, .observation = observation, .expected_scope = expected_scope,
        .expected_kind = expected_kind, .status = .scope_mismatch,
    };
    const used = observation.value.valueOrNull() orelse return .{
        .limit = limit, .observation = observation, .expected_scope = expected_scope,
        .expected_kind = expected_kind, .status = .unavailable,
    };
    const allowance = limit.?;
    return .{
        .limit = allowance, .observation = observation, .expected_scope = expected_scope,
        .expected_kind = expected_kind,
        .remaining = if (used >= allowance) 0 else allowance - used,
        .overrun = if (used > allowance) used - allowance else null,
        .status = if (observation.value.precision() == .estimated)
            (if (used >= allowance) .estimated_exhausted else .estimated_within_budget)
        else if (used >= allowance) .exhausted else .within_budget,
    };
}

/// Requires genuinely task-attributed CPU. Process profiler metrics are rejected.
pub fn evaluateTaskCpu(budget: Budget, observation: Observation) Evaluation {
    return evaluate(budget.cpu_ns, observation, .task, .cpu_time_ns);
}

/// Memory budget helper; the observation must describe the same byte metric.
pub fn evaluateTaskMemory(budget: Budget, observation: Observation) Evaluation {
    const limit: ?u64 = if (budget.memory_bytes) |bytes| @intCast(bytes) else null;
    return evaluate(limit, observation, .task, .memory_bytes);
}

/// Energy budget helper expects picojoules and task-attributed energy.
/// Hardware package joules are not convertible into task energy by this helper.
pub fn evaluateTaskEnergy(budget: Budget, observation: Observation) Evaluation {
    return evaluate(budget.energy_pj, observation, .task, .energy_pj);
}

test "unavailable is not treated as zero" {
    const result = evaluate(100, .{ .scope = .task, .kind = .cpu_time_ns }, .task, .cpu_time_ns);
    try std.testing.expectEqual(BudgetStatus.unavailable, result.status);
    try std.testing.expect(result.remaining == null);
}

test "estimated precision and remaining allowance are preserved" {
    const result = evaluate(100, .{ .value = .{ .estimated = 40 }, .scope = .task, .kind = .cpu_time_ns }, .task, .cpu_time_ns);
    try std.testing.expectEqual(BudgetStatus.estimated_within_budget, result.status);
    try std.testing.expectEqual(Precision.estimated, result.precision());
    try std.testing.expectEqual(@as(?u64, 60), result.remaining);
    try std.testing.expect(result.overrun == null);
    const estimated_at_limit = evaluate(100, .{ .value = .{ .estimated = 100 }, .scope = .task, .kind = .cpu_time_ns }, .task, .cpu_time_ns);
    try std.testing.expectEqual(BudgetStatus.estimated_exhausted, estimated_at_limit.status);
    try std.testing.expectEqual(@as(?u64, 0), estimated_at_limit.remaining);
}

test "exact boundary and overrun are distinguished" {
    const exact = evaluate(100, .{ .value = .{ .measured = 100 }, .scope = .task, .kind = .cpu_time_ns }, .task, .cpu_time_ns);
    try std.testing.expectEqual(BudgetStatus.exhausted, exact.status);
    try std.testing.expectEqual(@as(?u64, 0), exact.remaining);
    try std.testing.expect(exact.overrun == null);
    const over = evaluate(100, .{ .value = .{ .measured = 125 }, .scope = .task, .kind = .cpu_time_ns }, .task, .cpu_time_ns);
    try std.testing.expectEqual(@as(?u64, 25), over.overrun);
}

test "process CPU cannot be charged to a task budget" {
    const result = evaluateTaskCpu(.{ .cpu_ns = 100 }, .{
        .value = .{ .measured = 80 }, .scope = .process, .kind = .cpu_time_ns,
    });
    try std.testing.expectEqual(BudgetStatus.scope_mismatch, result.status);
    try std.testing.expect(result.remaining == null);
}

test "resource dimensions cannot be mixed even when their numeric values match" {
    const cpu_as_memory = evaluateTaskMemory(.{ .memory_bytes = 100 }, .{
        .value = .{ .measured = 80 }, .scope = .task, .kind = .cpu_time_ns,
    });
    try std.testing.expectEqual(BudgetStatus.dimension_mismatch, cpu_as_memory.status);
    try std.testing.expect(cpu_as_memory.remaining == null);
}

test "task memory and energy helpers preserve dimensions and boundaries" {
    const memory = evaluateTaskMemory(.{ .memory_bytes = 100 }, .{
        .value = .{ .measured = 100 }, .scope = .task, .kind = .memory_bytes,
    });
    try std.testing.expectEqual(BudgetStatus.exhausted, memory.status);
    const energy = evaluateTaskEnergy(.{ .energy_pj = 500 }, .{
        .value = .{ .measured = 250 }, .scope = .task, .kind = .energy_pj,
    });
    try std.testing.expectEqual(BudgetStatus.within_budget, energy.status);
}

test "unconfigured budget does not require an observation" {
    const result = evaluate(null, .{ .scope = .hardware_domain, .kind = .energy_pj }, .task, .cpu_time_ns);
    try std.testing.expectEqual(BudgetStatus.not_configured, result.status);
}
