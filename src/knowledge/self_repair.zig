//! Fail-closed transaction policy for Heaven's future self-repair engine.
//! This module authorizes a candidate only after independent, snapshot-bound
//! verification. It deliberately does not write source files or claim proof.
const std = @import("std");

pub const Digest = [32]u8;

pub const Check = enum(u3) {
    typecheck,
    unit_tests,
    differential,
    security,
    kernel_proof,
    performance,
};

pub const Objective = enum {
    correctness_fix,
    performance_optimization,
    resource_optimization,
    semantics_preserving_refactor,
};

pub const Scope = enum {
    heaven_self,
    generated_code,
    submitted_code,
};

pub const State = enum {
    prepared,
    verified,
    authorized,
    rejected,
    aborted,
};

pub const Policy = struct {
    // These four gates are mandatory and cannot be disabled by a caller.
    // Kernel proof is required only when the change claims a formal proof.
    require_kernel_proof: bool = false,
    allow_heaven_self: bool = true,
    allow_generated_code: bool = true,
    allow_submitted_code: bool = true,

    fn allows(self: Policy, scope: Scope) bool {
        return switch (scope) {
            .heaven_self => self.allow_heaven_self,
            .generated_code => self.allow_generated_code,
            .submitted_code => self.allow_submitted_code,
        };
    }

    fn requires(self: Policy, check: Check, objective: Objective) bool {
        return switch (check) {
            .typecheck, .unit_tests, .differential, .security => true,
            .kernel_proof => self.require_kernel_proof,
            .performance => objective == .performance_optimization or objective == .resource_optimization,
        };
    }
};

/// Bounded, owned explanatory text. Copying an Explanation copies its
/// contents, so a transaction never depends on mutable caller-owned slices.
pub const ExplanationText = struct {
    bytes: [512]u8 = [_]u8{0} ** 512,
    len: u16 = 0,

    pub fn init(value: []const u8) error{EmptyExplanation, ExplanationFieldTooLong}!ExplanationText {
        if (value.len == 0) return error.EmptyExplanation;
        if (value.len > 512) return error.ExplanationFieldTooLong;
        var result = ExplanationText{};
        @memcpy(result.bytes[0..value.len], value);
        result.len = @intCast(value.len);
        return result;
    }

    pub fn slice(self: *const ExplanationText) []const u8 {
        return self.bytes[0..self.len];
    }

    fn valid(self: ExplanationText) bool {
        return self.len > 0 and self.len <= self.bytes.len;
    }
};

pub const EvidenceKind = enum(u8) {
    observed_fact,
    inference_support,
    hypothesis_support,
    formal_certificate,
    test_result,
    differential_result,
    benchmark_result,
    source_reference,
    alternative_analysis,
    risk_analysis,
};

pub const ExplanationEvidence = struct {
    kind: EvidenceKind,
    claim_digest: Digest,
    artifact_digest: Digest,
};

/// Explanation is part of the change proposal and is copied into the
/// transaction. Claims are separated by epistemic status.
pub const Explanation = struct {
    problem_or_goal: ExplanationText = .{},
    observed_facts: ExplanationText = .{},
    inferences: ExplanationText = .{},
    hypotheses: ExplanationText = .{},
    formal_guarantees: ExplanationText = .{},
    rationale: ExplanationText = .{},
    alternatives: ExplanationText = .{},
    expected_effects: ExplanationText = .{},
    risks: ExplanationText = .{},
    validation_plan: ExplanationText = .{},
    evidence_digest: Digest = [_]u8{0} ** 32,
    evidence_links: [16]?ExplanationEvidence = [_]?ExplanationEvidence{null} ** 16,
    evidence_count: u8 = 0,
    decision_digest: Digest = [_]u8{0} ** 32,

    pub fn computeDecisionDigest(self: Explanation) Digest {
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        hasher.update("heaven.change-explanation.v1\x00");
        const fields = [_]ExplanationText{
            self.problem_or_goal,
            self.observed_facts,
            self.inferences,
            self.hypotheses,
            self.formal_guarantees,
            self.rationale,
            self.alternatives,
            self.expected_effects,
            self.risks,
            self.validation_plan,
        };
        for (fields) |field| {
            const len = [_]u8{
                @truncate(field.len >> 8),
                @truncate(field.len),
            };
            hasher.update(&len);
            hasher.update(field.slice());
        }
        hasher.update(&self.evidence_digest);
        hasher.update(&[_]u8{self.evidence_count});
        for (self.evidence_links, 0..) |link_opt, i| {
            if (i >= @as(usize, self.evidence_count)) break;
            if (link_opt) |link| {
                hasher.update(&[_]u8{1});
                hasher.update(&[_]u8{@intFromEnum(link.kind)});
                hasher.update(&link.claim_digest);
                hasher.update(&link.artifact_digest);
            } else {
                hasher.update(&[_]u8{0});
            }
        }
        var result: Digest = undefined;
        hasher.final(&result);
        return result;
    }

    pub fn seal(self: *Explanation) void {
        self.decision_digest = self.computeDecisionDigest();
    }

    fn hasValidEvidenceLinks(self: Explanation) bool {
        for (self.evidence_links, 0..) |link_opt, i| {
            if (i < @as(usize, self.evidence_count)) {
                const link = link_opt orelse return false;
                if (std.mem.eql(u8, &link.claim_digest, &([_]u8{0} ** 32)) or
                    std.mem.eql(u8, &link.artifact_digest, &([_]u8{0} ** 32)))
                    return false;
            } else if (link_opt != null) {
                return false;
            }
        }
        return true;
    }

    pub fn isComplete(self: Explanation) bool {
        return self.problem_or_goal.valid() and
            self.observed_facts.valid() and
            self.inferences.valid() and
            self.hypotheses.valid() and
            self.formal_guarantees.valid() and
            self.rationale.valid() and
            self.alternatives.valid() and
            self.expected_effects.valid() and
            self.risks.valid() and
            self.validation_plan.valid() and
            self.evidence_count > 0 and
            @as(usize, self.evidence_count) <= self.evidence_links.len and
            self.hasValidEvidenceLinks() and
            !std.mem.eql(u8, &self.evidence_digest, &([_]u8{0} ** 32)) and
            digestEqual(self.decision_digest, self.computeDecisionDigest());
    }
};

pub const Proposal = struct {
    source_digest: Digest,
    candidate_digest: Digest,
    base_revision: u64,
    scope: Scope = .heaven_self,
    objective: Objective = .correctness_fix,
    explanation: Explanation = .{},
    patch_bytes: usize,
    max_patch_bytes: usize = 1024 * 1024,
    max_verification_steps: u64 = 1_000_000,
};

pub const MetricDirection = enum { lower_is_better, higher_is_better };

/// Metric identity prevents a scalar benchmark from being misrepresented as
/// evidence for an unrelated resource or performance objective.
pub const Metric = enum {
    wall_time_ns,
    cpu_time_ns,
    latency_p99_ns,
    throughput_ops_sec,
    peak_memory_bytes,
    allocated_bytes,
    allocation_count,
    energy_microjoules,
    network_bytes,
    io_bytes,

    fn supportsPerformance(self: Metric) bool {
        return switch (self) {
            .wall_time_ns, .cpu_time_ns, .latency_p99_ns, .throughput_ops_sec => true,
            else => false,
        };
    }

    fn supportsResources(self: Metric) bool {
        return switch (self) {
            .peak_memory_bytes, .allocated_bytes, .allocation_count,
            .energy_microjoules, .network_bytes, .io_bytes => true,
            else => false,
        };
    }

    /// Direction is part of metric semantics, never caller-controlled.
    pub fn preferredDirection(self: Metric) MetricDirection {
        return switch (self) {
            .throughput_ops_sec => .higher_is_better,
            else => .lower_is_better,
        };
    }
};

const metric_count = @typeInfo(Metric).@"enum".fields.len;

/// A candidate's comparable objective vector. All candidates in one
/// Pareto comparison must report exactly the same metric dimensions.
pub const ParetoRelation = enum {
    dominates,
    dominated,
    equivalent,
    incomparable,
};

pub const MetricVector = struct {
    values: [metric_count]?u64 = [_]?u64{null} ** metric_count,

    pub fn set(self: *MetricVector, metric: Metric, value: u64) void {
        self.values[@intFromEnum(metric)] = value;
    }

    pub fn compare(a: MetricVector, b: MetricVector) ParetoRelation {
        var any_metric = false;
        var a_better = false;
        var b_better = false;
        for (a.values, b.values, 0..) |av, bv, i| {
            if (av == null and bv == null) continue;
            if (av == null or bv == null) return .incomparable;
            any_metric = true;
            const metric: Metric = @enumFromInt(i);
            const lower = metric.preferredDirection() == .lower_is_better;
            if (av.? == bv.?) continue;
            if (lower) {
                if (av.? < bv.?) a_better = true else b_better = true;
            } else {
                if (av.? > bv.?) a_better = true else b_better = true;
            }
            if (a_better and b_better) return .incomparable;
        }
        if (!any_metric) return .incomparable;
        if (a_better) return .dominates;
        if (b_better) return .dominated;
        return .equivalent;
    }
};

/// Hard guardrail for a metric vector. Cost metrics impose an upper
/// bound; throughput imposes a lower bound. Missing evidence fails closed.
pub const MetricVectorBounds = struct {
    max_wall_time_ns: ?u64 = null,
    max_cpu_time_ns: ?u64 = null,
    max_latency_p99_ns: ?u64 = null,
    min_throughput_ops_sec: ?u64 = null,
    max_peak_memory_bytes: ?u64 = null,
    max_allocated_bytes: ?u64 = null,
    max_allocation_count: ?u64 = null,
    max_energy_microjoules: ?u64 = null,
    max_network_bytes: ?u64 = null,
    max_io_bytes: ?u64 = null,

    pub fn accepts(self: MetricVectorBounds, vector: MetricVector) bool {
        const Bound = struct { metric: Metric, limit: ?u64 };
        const bounds = [_]Bound{
            .{ .metric = .wall_time_ns, .limit = self.max_wall_time_ns },
            .{ .metric = .cpu_time_ns, .limit = self.max_cpu_time_ns },
            .{ .metric = .latency_p99_ns, .limit = self.max_latency_p99_ns },
            .{ .metric = .throughput_ops_sec, .limit = self.min_throughput_ops_sec },
            .{ .metric = .peak_memory_bytes, .limit = self.max_peak_memory_bytes },
            .{ .metric = .allocated_bytes, .limit = self.max_allocated_bytes },
            .{ .metric = .allocation_count, .limit = self.max_allocation_count },
            .{ .metric = .energy_microjoules, .limit = self.max_energy_microjoules },
            .{ .metric = .network_bytes, .limit = self.max_network_bytes },
            .{ .metric = .io_bytes, .limit = self.max_io_bytes },
        };
        for (bounds) |bound| {
            if (bound.limit) |limit| {
                const actual = vector.values[@intFromEnum(bound.metric)] orelse return false;
                const accepted = switch (bound.metric.preferredDirection()) {
                    .lower_is_better => actual <= limit,
                    .higher_is_better => actual >= limit,
                };
                if (!accepted) return false;
            }
        }
        return true;
    }
};

pub const Measurement = struct {
    metric: Metric,
    baseline_value: u64,
    candidate_value: u64,
    direction: MetricDirection,
};

pub const Receipt = struct {
    check: Check,
    source_digest: Digest,
    candidate_digest: Digest,
    verifier_id: [64]u8,
    verifier_id_len: u8,
    passed: bool,
    measurement: ?Measurement = null,

    pub fn init(
        check: Check,
        source_digest: Digest,
        candidate_digest: Digest,
        verifier: []const u8,
        passed: bool,
    ) error{InvalidVerifier}!Receipt {
        if (verifier.len == 0 or verifier.len > 64) return error.InvalidVerifier;
        var id = [_]u8{0} ** 64;
        @memcpy(id[0..verifier.len], verifier);
        return .{
            .check = check,
            .source_digest = source_digest,
            .candidate_digest = candidate_digest,
            .verifier_id = id,
            .verifier_id_len = @intCast(verifier.len),
            .passed = passed,
        };
    }

    pub fn initPerformance(
        source_digest: Digest,
        candidate_digest: Digest,
        verifier: []const u8,
        metric: Metric,
        baseline_value: u64,
        candidate_value: u64,
        direction: MetricDirection,
    ) error{InvalidVerifier}!Receipt {
        if (verifier.len == 0 or verifier.len > 64) return error.InvalidVerifier;
        var id = [_]u8{0} ** 64;
        @memcpy(id[0..verifier.len], verifier);
        return .{
            .check = .performance,
            .source_digest = source_digest,
            .candidate_digest = candidate_digest,
            .verifier_id = id,
            .verifier_id_len = @intCast(verifier.len),
            .passed = switch (direction) {
                .lower_is_better => candidate_value < baseline_value,
                .higher_is_better => candidate_value > baseline_value,
            },
            .measurement = .{
                .metric = metric,
                .baseline_value = baseline_value,
                .candidate_value = candidate_value,
                .direction = direction,
            },
        };
    }

    fn sameVerifier(a: Receipt, b: Receipt) bool {
        return a.verifier_id_len == b.verifier_id_len and
            std.mem.eql(u8, a.verifier_id[0..a.verifier_id_len], b.verifier_id[0..b.verifier_id_len]);
    }
};

pub const CommitAuthorization = struct {
    source_digest: Digest,
    candidate_digest: Digest,
    explanation_digest: Digest,
    expected_revision: u64,
    // This is an authorization token for a separate transactional applier.
    // It is not evidence that the source tree has already been modified.
};

pub const RepairError = error{
    InvalidProposal,
    InvalidExplanation,
    ExplanationChanged,
    ScopeNotAuthorized,
    PatchBudgetExceeded,
    VerificationBudgetExceeded,
    WrongState,
    StaleSource,
    ReceiptForDifferentCandidate,
    DuplicateReceipt,
    FailedVerification,
    MissingRequiredCheck,
    NonIndependentVerifiers,
    MissingPerformanceMeasurement,
    InvalidPerformanceMetric,
    InvalidMeasurement,
};

pub const Transaction = struct {
    proposal: Proposal,
    policy: Policy,
    bound_explanation_digest: Digest,
    state: State = .prepared,
    receipts: [6]?Receipt = [_]?Receipt{null} ** 6,
    verification_steps: u64 = 0,

    pub fn init(proposal: Proposal, policy: Policy) RepairError!Transaction {
        if (!policy.allows(proposal.scope)) return error.ScopeNotAuthorized;
        if (!proposal.explanation.isComplete()) return error.InvalidExplanation;
        if (proposal.max_patch_bytes == 0 or
            proposal.max_verification_steps == 0)
            return error.InvalidProposal;
        if (proposal.patch_bytes > proposal.max_patch_bytes)
            return error.PatchBudgetExceeded;
        if (std.mem.eql(u8, proposal.source_digest[0..], proposal.candidate_digest[0..]))
            return error.InvalidProposal;
        return .{
            .proposal = proposal,
            .policy = policy,
            .bound_explanation_digest = proposal.explanation.decision_digest,
        };
    }

    pub fn consumeVerificationSteps(self: *Transaction, amount: u64) RepairError!void {
        if (self.state != .prepared) return error.WrongState;
        if (amount > self.proposal.max_verification_steps -| self.verification_steps)
            return error.VerificationBudgetExceeded;
        self.verification_steps += amount;
    }

    pub fn record(self: *Transaction, receipt: Receipt) RepairError!void {
        if (self.state != .prepared) return error.WrongState;
        if (!self.explanationIntact()) {
            self.state = .rejected;
            return error.ExplanationChanged;
        }
        if (!std.mem.eql(u8, receipt.source_digest[0..], self.proposal.source_digest[0..]) or
            !std.mem.eql(u8, receipt.candidate_digest[0..], self.proposal.candidate_digest[0..]))
            return error.ReceiptForDifferentCandidate;
        if (receipt.check == .performance) {
            const measurement = receipt.measurement orelse return error.MissingPerformanceMeasurement;
            const metric_valid = switch (self.proposal.objective) {
                .performance_optimization => measurement.metric.supportsPerformance(),
                .resource_optimization => measurement.metric.supportsResources(),
                .correctness_fix, .semantics_preserving_refactor => false,
            };
            if (!metric_valid) return error.InvalidPerformanceMetric;
            if (measurement.direction != measurement.metric.preferredDirection())
                return error.InvalidMeasurement;
            const improves = switch (measurement.direction) {
                .lower_is_better => measurement.candidate_value < measurement.baseline_value,
                .higher_is_better => measurement.candidate_value > measurement.baseline_value,
            };
            if (!improves or !receipt.passed) {
                self.state = .rejected;
                return error.FailedVerification;
            }
        }
        const index: usize = @intFromEnum(receipt.check);
        if (self.receipts[index] != null) return error.DuplicateReceipt;
        if (!receipt.passed) {
            self.state = .rejected;
            return error.FailedVerification;
        }
        for (self.receipts) |existing_opt| {
            if (existing_opt) |existing| {
                if (existing.sameVerifier(receipt)) return error.NonIndependentVerifiers;
            }
        }
        self.receipts[index] = receipt;
    }

    fn has(self: *const Transaction, check: Check) bool {
        return self.receipts[@intFromEnum(check)] != null;
    }

    fn explanationIntact(self: *const Transaction) bool {
        return self.proposal.explanation.isComplete() and
            digestEqual(self.bound_explanation_digest, self.proposal.explanation.computeDecisionDigest());
    }

    pub fn verify(self: *Transaction) RepairError!void {
        if (self.state != .prepared) return error.WrongState;
        if (!self.explanationIntact()) {
            self.state = .rejected;
            return error.ExplanationChanged;
        }
        inline for ([_]Check{ .typecheck, .unit_tests, .differential, .security, .kernel_proof, .performance }) |check| {
            if (self.policy.requires(check, self.proposal.objective) and !self.has(check)) return error.MissingRequiredCheck;
        }
        self.state = .verified;
    }

    pub fn authorizeCommit(self: *Transaction, current_revision: u64) RepairError!CommitAuthorization {
        if (self.state != .verified) return error.WrongState;
        if (!self.explanationIntact()) {
            self.state = .rejected;
            return error.ExplanationChanged;
        }
        if (current_revision != self.proposal.base_revision) {
            self.state = .rejected;
            return error.StaleSource;
        }
        self.state = .authorized;
        return .{
            .source_digest = self.proposal.source_digest,
            .candidate_digest = self.proposal.candidate_digest,
            .explanation_digest = self.bound_explanation_digest,
            .expected_revision = self.proposal.base_revision,
        };
    }

    pub fn abort(self: *Transaction) RepairError!void {
        if (self.state == .authorized) return error.WrongState;
        if (self.state == .aborted) return error.WrongState;
        self.state = .aborted;
    }
};

fn testExplanation() Explanation {
    var explanation = Explanation{
        .problem_or_goal = ExplanationText.init("Resolve a reproducible test fixture.") catch unreachable,
        .observed_facts = ExplanationText.init("The fixture records a stable failing input.") catch unreachable,
        .inferences = ExplanationText.init("The failure is consistent with the targeted invariant.") catch unreachable,
        .hypotheses = ExplanationText.init("The suspected cause remains to be independently confirmed.") catch unreachable,
        .formal_guarantees = ExplanationText.init("No formal theorem is claimed by this fixture.") catch unreachable,
        .rationale = ExplanationText.init("The candidate is the smallest scoped transformation.") catch unreachable,
        .alternatives = ExplanationText.init("A broader rewrite was rejected as unnecessarily risky.") catch unreachable,
        .expected_effects = ExplanationText.init("The regression fixture should pass after the change.") catch unreachable,
        .risks = ExplanationText.init("Uncovered behavior may still regress.") catch unreachable,
        .validation_plan = ExplanationText.init("Run typecheck, unit, differential and security gates.") catch unreachable,
        .evidence_digest = digest(3),
        .evidence_count = 1,
    };
    explanation.evidence_links[0] = .{
        .kind = .test_result,
        .claim_digest = digest(5),
        .artifact_digest = digest(6),
    };
    explanation.seal();
    return explanation;
}

fn digest(byte: u8) Digest {
    return [_]u8{byte} ** 32;
}

fn digestEqual(a: Digest, b: Digest) bool {
    return std.mem.eql(u8, &a, &b);
}

fn complete(tx: *Transaction) !void {
    try tx.record(try Receipt.init(.typecheck, tx.proposal.source_digest, tx.proposal.candidate_digest, "typechecker", true));
    try tx.record(try Receipt.init(.unit_tests, tx.proposal.source_digest, tx.proposal.candidate_digest, "unit-tests", true));
    try tx.record(try Receipt.init(.differential, tx.proposal.source_digest, tx.proposal.candidate_digest, "differential", true));
    try tx.record(try Receipt.init(.security, tx.proposal.source_digest, tx.proposal.candidate_digest, "security-audit", true));
}

test "self-repair rejects a missing explanation" {
    try std.testing.expectError(error.InvalidExplanation, Transaction.init(.{
        .source_digest = digest(1),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 64,
    }, .{}));
}

test "explanation text is bounded and non-empty" {
    try std.testing.expectError(error.EmptyExplanation, ExplanationText.init(""));
    const too_long = [_]u8{'x'} ** 513;
    try std.testing.expectError(error.ExplanationFieldTooLong, ExplanationText.init(&too_long));
    const valid = try ExplanationText.init("Observed fact.");
    try std.testing.expectEqualStrings("Observed fact.", valid.slice());
}

test "explanation requires explicit evidence links" {
    var explanation = testExplanation();
    explanation.evidence_count = 0;
    explanation.seal();
    try std.testing.expect(!explanation.isComplete());
    explanation.evidence_count = 1;
    explanation.evidence_links[0] = null;
    explanation.seal();
    try std.testing.expect(!explanation.isComplete());
}

test "explanation digest binds evidence link identity and artifact" {
    var explanation = testExplanation();
    try std.testing.expect(explanation.isComplete());
    var link = explanation.evidence_links[0].?;
    link.artifact_digest = digest(7);
    explanation.evidence_links[0] = link;
    try std.testing.expect(!explanation.isComplete());
    explanation.seal();
    try std.testing.expect(explanation.isComplete());
}

test "explanation digest binds every explanatory field and evidence digest" {
    var explanation = testExplanation();
    try std.testing.expect(explanation.isComplete());
    explanation.risks = try ExplanationText.init("A different risk assessment.");
    try std.testing.expect(!explanation.isComplete());
    explanation.seal();
    try std.testing.expect(explanation.isComplete());
}

test "self-repair rejects explanation mutation after proposal creation" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 64,
    }, .{});
    tx.proposal.explanation.risks = try ExplanationText.init("The explanation was rewritten after proposal creation.");
    tx.proposal.explanation.seal();
    try std.testing.expectError(error.ExplanationChanged, tx.verify());
    try std.testing.expectEqual(State.rejected, tx.state);
}

test "self-repair rejects explanation mutation between verify and commit" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 64,
    }, .{});
    try complete(&tx);
    try tx.verify();
    tx.proposal.explanation.expected_effects = try ExplanationText.init("The expected effect was changed after verification.");
    tx.proposal.explanation.seal();
    try std.testing.expectError(error.ExplanationChanged, tx.authorizeCommit(7));
    try std.testing.expectEqual(State.rejected, tx.state);
}

test "commit authorization carries the explanation decision digest" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 64,
    }, .{});
    try complete(&tx);
    try tx.verify();
    const authorization = try tx.authorizeCommit(7);
    try std.testing.expectEqualSlices(u8, &tx.proposal.explanation.decision_digest, &authorization.explanation_digest);
}

test "self-repair requires all independent mandatory gates" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 128,
    }, .{});
    try complete(&tx);
    try tx.verify();
    const authorization = try tx.authorizeCommit(7);
    try std.testing.expectEqual(@as(u64, 7), authorization.expected_revision);
    try std.testing.expectEqual(State.authorized, tx.state);
}

test "self-repair rejects stale source after verification" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 128,
    }, .{});
    try complete(&tx);
    try tx.verify();
    try std.testing.expectError(error.StaleSource, tx.authorizeCommit(8));
    try std.testing.expectEqual(State.rejected, tx.state);
}

test "self-repair rejects receipts bound to another candidate" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 128,
    }, .{});
    const receipt = try Receipt.init(.typecheck, digest(1), digest(3), "typechecker", true);
    try std.testing.expectError(error.ReceiptForDifferentCandidate, tx.record(receipt));
}

test "self-repair rejects failed checks and cannot resume" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 128,
    }, .{});
    const receipt = try Receipt.init(.typecheck, digest(1), digest(2), "typechecker", false);
    try std.testing.expectError(error.FailedVerification, tx.record(receipt));
    try std.testing.expectEqual(State.rejected, tx.state);
    try std.testing.expectError(error.WrongState, tx.verify());
}

test "self-repair rejects duplicate and non-independent verifier receipts" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 128,
    }, .{});
    const first = try Receipt.init(.typecheck, digest(1), digest(2), "same-engine", true);
    const second = try Receipt.init(.unit_tests, digest(1), digest(2), "same-engine", true);
    try tx.record(first);
    try std.testing.expectError(error.NonIndependentVerifiers, tx.record(second));
    try std.testing.expectError(error.DuplicateReceipt, tx.record(first));
}

test "self-repair enforces patch and verification budgets" {
    try std.testing.expectError(error.PatchBudgetExceeded, Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 129,
        .max_patch_bytes = 128,
    }, .{}));
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 64,
        .max_verification_steps = 10,
    }, .{});
    try tx.consumeVerificationSteps(8);
    try std.testing.expectError(error.VerificationBudgetExceeded, tx.consumeVerificationSteps(3));
}

test "self-repair requires proof receipt only when policy requests it" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 64,
    }, .{ .require_kernel_proof = true });
    try complete(&tx);
    try std.testing.expectError(error.MissingRequiredCheck, tx.verify());
    try tx.record(try Receipt.init(.kernel_proof, digest(1), digest(2), "proof-kernel", true));
    try tx.verify();
}

test "self-repair abort is terminal and authorized transactions cannot abort" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .patch_bytes = 64,
    }, .{});
    try tx.abort();
    try std.testing.expectEqual(State.aborted, tx.state);
    try std.testing.expectError(error.WrongState, tx.verify());
}

test "self-repair applies one verification protocol to all code origins" {
    const scopes = [_]Scope{ .heaven_self, .generated_code, .submitted_code };
    for (scopes) |scope| {
        var tx = try Transaction.init(.{
            .source_digest = digest(1),
            .explanation = testExplanation(),
            .candidate_digest = digest(2),
            .base_revision = 7,
            .scope = scope,
            .patch_bytes = 64,
        }, .{});
        try complete(&tx);
        try tx.verify();
        _ = try tx.authorizeCommit(7);
        try std.testing.expectEqual(State.authorized, tx.state);
    }
}

test "self-repair policy can deny mutation by code origin without denying analysis" {
    const proposal = Proposal{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .scope = .submitted_code,
        .patch_bytes = 64,
    };
    try std.testing.expectError(error.ScopeNotAuthorized, Transaction.init(proposal, .{
        .allow_submitted_code = false,
    }));
    // Analysis/proposal generation is outside this commit authorization gate:
    // a denied write scope does not imply that submitted code cannot be inspected.
}

fn completeOptimization(tx: *Transaction) !void {
    try complete(tx);
    try tx.record(try Receipt.initPerformance(tx.proposal.source_digest, tx.proposal.candidate_digest, "benchmark-harness", .peak_memory_bytes, 100, 90, .lower_is_better));
}

test "optimization uses the same transaction but requires independent performance evidence" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .objective = .performance_optimization,
        .patch_bytes = 96,
    }, .{});
    try complete(&tx);
    try std.testing.expectError(error.MissingRequiredCheck, tx.verify());
    try tx.record(try Receipt.initPerformance(
        digest(1),
        digest(2),
        "benchmark-harness",
        .wall_time_ns,
        100,
        90,
        .lower_is_better,
    ));
    try tx.verify();
    _ = try tx.authorizeCommit(7);
    try std.testing.expectEqual(State.authorized, tx.state);
}

test "resource optimization requires measured resource evidence" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .objective = .resource_optimization,
        .patch_bytes = 96,
    }, .{});
    try completeOptimization(&tx);
    try tx.verify();
}

test "optimization rejects forged passing receipt with regressing values" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .objective = .performance_optimization,
        .patch_bytes = 96,
    }, .{});
    var forged = try Receipt.initPerformance(
        digest(1), digest(2), "benchmark-harness", .wall_time_ns, 100, 110, .lower_is_better,
    );
    forged.passed = true;
    try std.testing.expectError(error.FailedVerification, tx.record(forged));
    try std.testing.expectEqual(State.rejected, tx.state);
}

test "optimization rejects caller-forged direction for an intrinsically lower metric" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .objective = .resource_optimization,
        .patch_bytes = 96,
    }, .{});
    const forged = try Receipt.initPerformance(
        digest(1), digest(2), "benchmark-harness", .peak_memory_bytes,
        100, 120, .higher_is_better,
    );
    try std.testing.expectError(error.InvalidMeasurement, tx.record(forged));
    try std.testing.expectEqual(State.prepared, tx.state);
}

test "throughput is intrinsically higher-is-better" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .objective = .performance_optimization,
        .patch_bytes = 96,
    }, .{});
    const valid = try Receipt.initPerformance(
        digest(1), digest(2), "benchmark-harness", .throughput_ops_sec,
        100, 120, .higher_is_better,
    );
    try tx.record(valid);
    try std.testing.expect(tx.has(.performance));
}

test "optimization rejects evidence for the wrong metric family" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .objective = .resource_optimization,
        .patch_bytes = 96,
    }, .{});
    const wrong_metric = try Receipt.initPerformance(
        digest(1), digest(2), "benchmark-harness", .wall_time_ns, 100, 90, .lower_is_better,
    );
    try std.testing.expectError(error.InvalidPerformanceMetric, tx.record(wrong_metric));
    try std.testing.expectEqual(State.prepared, tx.state);
}

test "performance receipt rejects missing or regressing measurements" {
    var tx = try Transaction.init(.{
        .source_digest = digest(1),
        .explanation = testExplanation(),
        .candidate_digest = digest(2),
        .base_revision = 7,
        .objective = .performance_optimization,
        .patch_bytes = 96,
    }, .{});
    try std.testing.expectError(error.MissingPerformanceMeasurement, tx.record(
        try Receipt.init(.performance, digest(1), digest(2), "benchmark-harness", true),
    ));
    const regression = try Receipt.initPerformance(digest(1), digest(2), "benchmark-harness", .wall_time_ns, 100, 105, .lower_is_better);
    try std.testing.expectError(error.FailedVerification, tx.record(regression));
    try std.testing.expectEqual(State.rejected, tx.state);
}

test "metric vector hard bounds reject regressions and missing evidence" {
    var vector = MetricVector{};
    vector.set(.peak_memory_bytes, 96);
    vector.set(.throughput_ops_sec, 1200);
    const bounds = MetricVectorBounds{
        .max_peak_memory_bytes = 100,
        .min_throughput_ops_sec = 1100,
    };
    try std.testing.expect(bounds.accepts(vector));
    vector.set(.peak_memory_bytes, 101);
    try std.testing.expect(!bounds.accepts(vector));
    vector.set(.peak_memory_bytes, 96);
    vector.set(.throughput_ops_sec, 1099);
    try std.testing.expect(!bounds.accepts(vector));
    try std.testing.expect(!(MetricVectorBounds{
        .max_peak_memory_bytes = 100,
        .max_cpu_time_ns = 50,
    }).accepts(vector));
}

test "empty metric bounds accept any vector" {
    try std.testing.expect((MetricVectorBounds{}).accepts(MetricVector{}));
}

test "Pareto comparison rejects incomplete vectors and preserves tradeoffs" {
    var a = MetricVector{};
    var b = MetricVector{};
    a.set(.wall_time_ns, 90);
    a.set(.peak_memory_bytes, 120);
    b.set(.wall_time_ns, 100);
    b.set(.peak_memory_bytes, 100);
    try std.testing.expectEqual(ParetoRelation.incomparable, MetricVector.compare(a, b));

    b.set(.peak_memory_bytes, 130);
    try std.testing.expectEqual(ParetoRelation.dominates, MetricVector.compare(a, b));

    var incomplete = MetricVector{};
    incomplete.set(.wall_time_ns, 100);
    try std.testing.expectEqual(ParetoRelation.incomparable, MetricVector.compare(a, incomplete));
}

test "Pareto comparison maximizes throughput and detects equivalence" {
    var a = MetricVector{};
    var b = MetricVector{};
    a.set(.throughput_ops_sec, 1200);
    a.set(.cpu_time_ns, 90);
    b.set(.throughput_ops_sec, 1100);
    b.set(.cpu_time_ns, 100);
    try std.testing.expectEqual(ParetoRelation.dominates, MetricVector.compare(a, b));
    try std.testing.expectEqual(ParetoRelation.equivalent, MetricVector.compare(a, a));
}

