//! Typed, bounded continuity evidence for metric streams.
//! Structural validation only: this record is not an authentication proof.
const std = @import("std");
const clock_mod = @import("clock_identity.zig");
const contract_mod = @import("provider_contract.zig");

pub const ClockIdentity = clock_mod.ClockIdentity;
pub const ProviderContract = contract_mod.ProviderContract;

pub const CURRENT_VERSION: u16 = 1;

pub const Method = enum(u8) {
    contiguous_sequence = 0,
    collector_loss_accounting = 1,
    transport_acknowledgement = 2,
    replay_log = 3,
};

pub const EvidenceLevel = enum(u8) {
    local_observation = 0,
    collector_assertion = 1,
    verification_claim = 2,
};

pub const Authentication = enum(u8) {
    not_present = 0,
    pending = 1,
    verified_claim = 2,
    failed = 3,
};

pub const DropReason = enum(u8) {
    none = 0,
    collector_drop = 1,
    transport_loss = 2,
    buffer_overflow = 3,
    unknown = 4,
};

pub const ResetEvent = enum(u8) {
    none = 0,
    observed = 1,
    confirmed = 2,
};

pub const Evidence = struct {
    version: u16 = CURRENT_VERSION,
    provider_contract_id: u64,
    contract_snapshot: ProviderContract,
    provider_id: [16]u8,
    provider_version: u32,
    clock: ClockIdentity,
    first_sequence: u64,
    last_sequence: u64,
    boundary_samples_present: bool,
    observed_count: u64,
    missing_count: u64,
    collector_id: [16]u8,
    collector_epoch: u64,
    loss_count: u64,
    drop_reason: DropReason,
    reset_event: ResetEvent = .none,
    method: Method,
    level: EvidenceLevel,
    authentication: Authentication = .not_present,
    verifier_id: ?[16]u8 = null,
    authentication_ref: ?[32]u8 = null,

    pub fn validate(self: Evidence) EvidenceError!void {
        if (self.version != CURRENT_VERSION) return error.UnsupportedVersion;
        if (allZero(&self.provider_id) or allZero(&self.collector_id))
            return error.MissingIdentity;
        if (self.provider_version == 0) return error.MissingProviderVersion;
        self.contract_snapshot.validate() catch return error.ContractMismatch;
        if (self.provider_contract_id != self.contract_snapshot.computeId() or
            !std.mem.eql(u8, &self.provider_id, &self.contract_snapshot.provider_id) or
            self.provider_version != self.contract_snapshot.provider_version)
            return error.ContractMismatch;
        if (!self.clock.isIdentified()) return error.UnidentifiedClock;
        if (self.clock.domain != self.contract_snapshot.clock_domain) return error.ClockOriginMismatch;
        if (!self.boundary_samples_present) return error.BoundarySamplesMissing;
        if (self.authentication == .failed) return error.AuthenticationFailed;
        if (self.last_sequence <= self.first_sequence) return error.InvalidSequenceRange;

        const distance = self.last_sequence - self.first_sequence;
        if (distance == std.math.maxInt(u64)) return error.CountOverflow;
        const total = distance + 1;
        if (self.observed_count < 2 or self.observed_count > total)
            return error.InconsistentCounts;
        if (self.missing_count != total - self.observed_count)
            return error.InconsistentCounts;
        if (self.loss_count != self.missing_count)
            return error.InconsistentLossCount;

        if (self.missing_count == 0) {
            if (self.drop_reason != .none) return error.UnexpectedDropReason;
            if (self.method != .contiguous_sequence) return error.MethodMismatch;
        } else {
            if (self.drop_reason == .none) return error.MissingDropReason;
            if (self.method == .contiguous_sequence) return error.MethodMismatch;
        }

        if (self.reset_event != .none) return error.ResetBoundary;

        switch (self.level) {
            .local_observation => {
                if (self.authentication != .not_present or self.verifier_id != null or self.authentication_ref != null)
                    return error.AuthenticationConflict;
            },
            .collector_assertion => {
                if (self.authentication == .verified_claim_claim or self.verifier_id != null or self.authentication_ref != null)
                    return error.AuthenticationConflict;
            },
            .verification_claim => {
                if (self.authentication != .verified_claim_claim or self.verifier_id == null or self.authentication_ref == null)
                    return error.AuthenticationRequired;
                if (allZero(&self.verifier_id.?) or allZero(&self.authentication_ref.?))
                    return error.AuthenticationRequired;
            },
        }
    }

    /// Bind the record to the exact provider contract and clock origin.
    pub fn matches(self: Evidence, contract: ProviderContract, clock: ClockIdentity) EvidenceError!void {
        try self.validate();
        contract.validate() catch return error.ContractMismatch;
        if (self.provider_contract_id != contract.computeId() or
            !std.meta.eql(self.contract_snapshot, contract) or
            !std.mem.eql(u8, &self.provider_id, &contract.provider_id) or
            self.provider_version != contract.provider_version)
            return error.ContractMismatch;
        if (!self.clock.sameOrigin(clock)) return error.ClockOriginMismatch;
        if (self.clock.domain != contract.clock_domain) return error.ClockOriginMismatch;
    }

    /// Structural eligibility only. The caller must still authenticate the
    /// verifier/reference against a trusted verification service before use.
    pub fn describesGap(self: Evidence) EvidenceError!bool {
        try self.validate();
        return self.missing_count != 0 and self.level != .local_observation;
    }
};

pub const EvidenceError = error{
    UnsupportedVersion,
    MissingIdentity,
    MissingProviderVersion,
    UnidentifiedClock,
    InvalidSequenceRange,
    CountOverflow,
    InconsistentCounts,
    InconsistentLossCount,
    UnexpectedDropReason,
    MissingDropReason,
    MethodMismatch,
    ResetBoundary,
    AuthenticationConflict,
    AuthenticationRequired,
    AuthenticationFailed,
    ContractMismatch,
    ClockOriginMismatch,
    BoundarySamplesMissing,
};

fn allZero(bytes: []const u8) bool {
    for (bytes) |byte| if (byte != 0) return false;
    return true;
}

fn fixture() Evidence {
    const contract = ProviderContract{
        .provider_id = [_]u8{1} ** 16,
        .provider_version = 2,
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .clock_domain = .thread_cpu,
        .source = .engine_counter,
        .semantics = .cumulative,
        .reset = .process_restart,
        .sampling = .exact,
    };
    return .{
        .provider_contract_id = contract.computeId(),
        .contract_snapshot = contract,
        .provider_id = contract.provider_id,
        .provider_version = contract.provider_version,
        .clock = .{ .domain = .thread_cpu, .instance = [_]u8{2} ** 16, .epoch = 9 },
        .first_sequence = 10,
        .last_sequence = 14,
        .boundary_samples_present = true,
        .observed_count = 4,
        .missing_count = 1,
        .collector_id = [_]u8{3} ** 16,
        .collector_epoch = 4,
        .loss_count = 1,
        .drop_reason = .transport_loss,
        .method = .transport_acknowledgement,
        .level = .collector_assertion,
    };
}

test "continuity evidence validates bounded sequence and loss accounting" {
    const evidence = fixture();
    try evidence.validate();
    try std.testing.expect(try evidence.describesGap());
}

test "continuity evidence rejects inconsistent counts and loss" {
    var evidence = fixture();
    evidence.observed_count = 3;
    try std.testing.expectError(error.InconsistentCounts, evidence.validate());
    evidence = fixture();
    evidence.loss_count = 0;
    try std.testing.expectError(error.InconsistentLossCount, evidence.validate());
}

test "continuity evidence rejects absent identity and unidentified clock" {
    var evidence = fixture();
    evidence.collector_id = [_]u8{0} ** 16;
    try std.testing.expectError(error.MissingIdentity, evidence.validate());
    evidence = fixture();
    evidence.clock.domain = .unavailable;
    try std.testing.expectError(error.UnidentifiedClock, evidence.validate());
}

test "continuity evidence requires both boundary samples" {
    var evidence = fixture();
    evidence.boundary_samples_present = false;
    try std.testing.expectError(error.BoundarySamplesMissing, evidence.validate());
}

test "continuity evidence rejects reversed, duplicate and overflowing ranges" {
    var evidence = fixture();
    evidence.last_sequence = evidence.first_sequence;
    try std.testing.expectError(error.InvalidSequenceRange, evidence.validate());
    evidence.first_sequence = 0;
    evidence.last_sequence = std.math.maxInt(u64);
    try std.testing.expectError(error.CountOverflow, evidence.validate());
}

test "continuity evidence requires a reason and compatible method for gaps" {
    var evidence = fixture();
    evidence.drop_reason = .none;
    try std.testing.expectError(error.MissingDropReason, evidence.validate());
    evidence = fixture();
    evidence.method = .contiguous_sequence;
    try std.testing.expectError(error.MethodMismatch, evidence.validate());
}

test "contiguous evidence has no loss and uses contiguous method" {
    var evidence = fixture();
    evidence.observed_count = 5;
    evidence.missing_count = 0;
    evidence.loss_count = 0;
    evidence.drop_reason = .none;
    evidence.method = .contiguous_sequence;
    evidence.level = .local_observation;
    try evidence.validate();
    try std.testing.expect(!(try evidence.describesGap()));
}

test "reset boundary cannot be used to bridge a counter interval" {
    var evidence = fixture();
    evidence.reset_event = .observed;
    try std.testing.expectError(error.ResetBoundary, evidence.validate());
}

test "authenticated claim requires explicit verifier and reference" {
    var evidence = fixture();
    evidence.level = .verification_claim;
    try std.testing.expectError(error.AuthenticationRequired, evidence.validate());
    evidence.authentication = .verified_claim_claim;
    evidence.verifier_id = [_]u8{4} ** 16;
    evidence.authentication_ref = [_]u8{5} ** 32;
    try evidence.validate();
}

test "authentication failure is never structurally accepted" {
    var evidence = fixture();
    evidence.authentication = .failed;
    try std.testing.expectError(error.AuthenticationFailed, evidence.validate());
}

test "collector assertion is not promoted to authenticated proof" {
    var evidence = fixture();
    try evidence.validate();
    try std.testing.expect(try evidence.describesGap());
    evidence.level = .verification_claim;
    evidence.authentication = .verified_claim;
    evidence.verifier_id = [_]u8{6} ** 16;
    evidence.authentication_ref = [_]u8{7} ** 32;
    try evidence.validate();
}

test "continuity evidence rejects contract hash collision or snapshot mismatch" {
    var evidence = fixture();
    evidence.contract_snapshot.provider_version += 1;
    try std.testing.expectError(error.ContractMismatch, evidence.validate());
}

test "continuity evidence binds exact provider contract and clock origin" {
    const evidence = fixture();
    const contract = ProviderContract{
        .provider_id = [_]u8{1} ** 16,
        .provider_version = 2,
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .clock_domain = .thread_cpu,
        .source = .engine_counter,
        .semantics = .cumulative,
        .reset = .process_restart,
        .sampling = .exact,
    };
    try evidence.matches(contract, evidence.clock);
    var changed = contract;
    changed.provider_version = 3;
    try std.testing.expectError(error.ContractMismatch, evidence.matches(changed, evidence.clock));
    var other_clock = evidence.clock;
    other_clock.epoch += 1;
    try std.testing.expectError(error.ClockOriginMismatch, evidence.matches(contract, other_clock));
}
