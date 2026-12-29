//! Provider-aware metric semantics. Additive metadata; does not alter HVP2 v2.
const std = @import("std");
const envelope = @import("profile_envelope.zig");

pub const ValueSemantics = enum(u8) {
    unknown = 0,
    delta = 1,
    cumulative = 2,
    gauge = 3,
    high_water_mark = 4,
    rate = 5,
};

pub const ResetBehavior = enum(u8) {
    unknown = 0,
    not_applicable = 1,
    never = 2,
    process_restart = 3,
    runtime_restart = 4,
    device_reset = 5,
    wraps = 6,
};

pub const Sampling = enum(u8) {
    unknown = 0,
    exact = 1,
    sampled = 2,
    multiplexed = 3,
};

pub const ProviderContract = struct {
    provider_id: [16]u8,
    provider_version: u32,
    contract_version: u16 = 1,
    kind: envelope.Kind,
    unit: envelope.Unit,
    scope: envelope.Scope,
    clock_domain: envelope.ClockDomain,
    source: envelope.Source,
    semantics: ValueSemantics,
    reset: ResetBehavior,
    sampling: Sampling,
    wrap_bits: u8 = 0,
    timestamp_required: bool = false,
    calibration_id: ?u32 = null,

    pub fn validate(self: ProviderContract) ContractError!void {
        if (allZero(&self.provider_id)) return error.MissingProviderIdentity;
        if (self.provider_version == 0) return error.MissingProviderVersion;
        if (self.contract_version == 0) return error.MissingContractVersion;
        if (!unitMatches(self.kind, self.unit)) return error.UnitMismatch;
        if (self.clock_domain == .unavailable) return error.ClockUnavailable;
        if (!sourceClockCompatible(self.source, self.clock_domain)) return error.SourceClockMismatch;
        if (!scopeClockCompatible(self.scope, self.clock_domain)) return error.ScopeClockMismatch;
        if (self.semantics == .unknown or self.sampling == .unknown or self.reset == .unknown)
            return error.IncompleteSemantics;

        if (!semanticsCompatible(self.kind, self.semantics)) return error.SemanticsMismatch;

        switch (self.semantics) {
            .cumulative => {
                if (self.reset == .not_applicable) return error.ResetPolicyRequired;
                if (self.reset == .wraps) {
                    if (self.wrap_bits == 0 or self.wrap_bits > 64) return error.InvalidWrapWidth;
                } else if (self.wrap_bits != 0) return error.UnexpectedWrapWidth;
            },
            .delta, .gauge, .high_water_mark => {
                // A delta is already an interval quantity, not a raw counter.
                // Reset/wrap rules belong to the upstream counter, not this value.
                if (self.reset != .not_applicable) return error.ResetPolicyMismatch;
                if (self.wrap_bits != 0) return error.UnexpectedWrapWidth;
            },
            .unknown, .rate => unreachable,
        }

        if ((self.kind == .temperature or self.kind == .frequency) and self.calibration_id == null)
            return error.CalibrationRequired;
        if (self.timestamp_required == false and
            (self.kind == .rss or self.kind == .peak_rss or self.kind == .temperature or self.kind == .frequency))
            return error.TimestampRequired;
    }

    /// Stable non-cryptographic identity over the complete declared contract.
    pub fn computeId(self: ProviderContract) u64 {
        var h = std.hash.Wyhash.init(0);
        h.update(&self.provider_id);
        hashInt(&h, u32, self.provider_version);
        hashInt(&h, u16, self.contract_version);
        hashInt(&h, u8, @intFromEnum(self.kind));
        hashInt(&h, u8, @intFromEnum(self.unit));
        hashInt(&h, u8, @intFromEnum(self.scope));
        hashInt(&h, u8, @intFromEnum(self.clock_domain));
        hashInt(&h, u8, @intFromEnum(self.source));
        hashInt(&h, u8, @intFromEnum(self.semantics));
        hashInt(&h, u8, @intFromEnum(self.reset));
        hashInt(&h, u8, @intFromEnum(self.sampling));
        hashInt(&h, u8, self.wrap_bits);
        hashInt(&h, u8, @intFromBool(self.timestamp_required));
        if (self.calibration_id) |id| { hashInt(&h, u8, 1); hashInt(&h, u32, id); } else { hashInt(&h, u8, 0); }
        return h.final();
    }

    /// Timestamp presence is separate from observed_at_ns because zero may be valid.
    pub fn validateObservation(self: ProviderContract, observation: envelope.Envelope, timestamp_present: bool) ObservationError!void {
        try self.validate();
        try observation.validate();
        if (observation.kind != self.kind or observation.unit != self.unit or observation.scope != self.scope or observation.clock_domain != self.clock_domain or observation.source != self.source) return error.ContractMismatch;
        if (!samplingQualityCompatible(self.sampling, observation.quality)) return error.SamplingQualityMismatch;
        if (self.timestamp_required and !timestamp_present) return error.TimestampMissing;
    }
};

pub const ObservationError = ContractError || envelope.ValidationError || error{ ContractMismatch, TimestampMissing, SamplingQualityMismatch };

/// Sampling describes the collection path, while quality also captures other
/// uncertainty. A sampled/multiplexed provider must never publish an exact claim.
fn samplingQualityCompatible(sampling: Sampling, quality: envelope.Quality) bool {
    return switch (sampling) {
        .exact => true,
        .sampled, .multiplexed => quality != .exact,
        .unknown => false,
    };
}

pub const ContractError = error{
    MissingProviderIdentity,
    MissingProviderVersion,
    MissingContractVersion,
    UnitMismatch,
    ClockUnavailable,
    ScopeClockMismatch,
    SourceClockMismatch,
    IncompleteSemantics,
    SemanticsMismatch,
    ResetPolicyRequired,
    ResetPolicyMismatch,
    InvalidWrapWidth,
    UnexpectedWrapWidth,
    CalibrationRequired,
    TimestampRequired,
};

fn sourceClockCompatible(source: envelope.Source, clock: envelope.ClockDomain) bool {
    return switch (source) {
        .engine_counter => clock == .thread_cpu or clock == .process_cpu or clock == .monotonic,
        .profiler, .operating_system => clock == .process_cpu or clock == .monotonic or clock == .realtime,
        .hardware_counter => clock == .device,
        .remote_agent => clock == .monotonic or clock == .realtime,
        .deterministic_test => clock != .unavailable,
    };
}

fn hashInt(h: *std.hash.Wyhash, comptime T: type, value: T) void {
    var bytes: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &bytes, value, .little);
    h.update(&bytes);
}
fn allZero(bytes: []const u8) bool {
    for (bytes) |byte| {
        if (byte != 0) return false;
    }
    return true;
}

fn unitMatches(kind: envelope.Kind, unit: envelope.Unit) bool {
    return switch (kind) {
        .wall_time, .cpu_time => unit == .nanoseconds,
        .rss, .peak_rss, .network_bytes => unit == .bytes,
        .energy => unit == .picojoules,
        .instructions, .allocations => unit == .count,
        .temperature => unit == .millidegrees_celsius,
        .frequency => unit == .hertz,
    };
}

fn scopeClockCompatible(scope: envelope.Scope, clock: envelope.ClockDomain) bool {
    return switch (scope) {
        .task, .actor => clock == .thread_cpu or clock == .monotonic,
        .process => clock == .process_cpu or clock == .monotonic or clock == .realtime,
        .runtime => clock == .monotonic or clock == .process_cpu,
        .node => clock == .monotonic or clock == .realtime,
        .device, .hardware_domain => clock == .device,
    };
}

fn semanticsCompatible(kind: envelope.Kind, semantics: ValueSemantics) bool {
    return switch (kind) {
        .wall_time, .cpu_time, .energy, .instructions, .allocations, .network_bytes =>
            semantics == .delta or semantics == .cumulative,
        .rss, .temperature, .frequency => semantics == .gauge,
        .peak_rss => semantics == .high_water_mark,
    };
}

test "provider contract requires explicit identity and complete semantics" {
    const valid = ProviderContract{
        .provider_id = [_]u8{1} ** 16,
        .provider_version = 1,
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .process,
        .clock_domain = .process_cpu,
        .source = .profiler,
        .semantics = .cumulative,
        .reset = .process_restart,
        .sampling = .exact,
    };
    try valid.validate();

    var missing_id = valid;
    missing_id.provider_id = [_]u8{0} ** 16;
    try std.testing.expectError(error.MissingProviderIdentity, missing_id.validate());

    var unknown = valid;
    unknown.sampling = .unknown;
    try @import("std").testing.expectError(error.IncompleteSemantics, unknown.validate());
}

test "provider contract enforces reset and wraparound declarations" {
    const base = ProviderContract{
        .provider_id = [_]u8{2} ** 16,
        .provider_version = 1,
        .kind = .instructions,
        .unit = .count,
        .scope = .process,
        .clock_domain = .process_cpu,
        .source = .profiler,
        .semantics = .cumulative,
        .reset = .wraps,
        .sampling = .multiplexed,
        .wrap_bits = 48,
    };
    try base.validate();
    var invalid = base;
    invalid.wrap_bits = 0;
    try @import("std").testing.expectError(error.InvalidWrapWidth, invalid.validate());
    invalid = base;
    invalid.wrap_bits = 65;
    try @import("std").testing.expectError(error.InvalidWrapWidth, invalid.validate());
}

test "provider contract requires calibration and timestamp for hardware gauges" {
    const base = ProviderContract{
        .provider_id = [_]u8{3} ** 16,
        .provider_version = 2,
        .kind = .temperature,
        .unit = .millidegrees_celsius,
        .scope = .hardware_domain,
        .clock_domain = .device,
        .source = .hardware_counter,
        .semantics = .gauge,
        .reset = .not_applicable,
        .sampling = .sampled,
        .timestamp_required = true,
        .calibration_id = 7,
    };
    try base.validate();
    var no_calibration = base;
    no_calibration.calibration_id = null;
    try @import("std").testing.expectError(error.CalibrationRequired, no_calibration.validate());
    var no_timestamp = base;
    no_timestamp.timestamp_required = false;
    try @import("std").testing.expectError(error.TimestampRequired, no_timestamp.validate());
}

test "provider contract rejects metric semantics mismatch" {
    const base = ProviderContract{
        .provider_id = [_]u8{4} ** 16,
        .provider_version = 1,
        .kind = .rss,
        .unit = .bytes,
        .scope = .process,
        .clock_domain = .monotonic,
        .source = .engine_counter,
        .semantics = .delta,
        .reset = .never,
        .sampling = .exact,
    };
    try @import("std").testing.expectError(error.SemanticsMismatch, base.validate());
}

test "provider contract rejects incompatible scope and clock families" {
    const base = ProviderContract{
        .provider_id = [_]u8{5} ** 16,
        .provider_version = 1,
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .clock_domain = .thread_cpu,
        .source = .engine_counter,
        .semantics = .delta,
        .reset = .not_applicable,
        .sampling = .exact,
    };
    try base.validate();
    var invalid = base;
    invalid.scope = .process;
    try @import("std").testing.expectError(error.ScopeClockMismatch, invalid.validate());
}

test "provider contract identity is canonical and includes declarations" {
    const base = ProviderContract{ .provider_id = [_]u8{6} ** 16, .provider_version = 1, .kind = .cpu_time, .unit = .nanoseconds, .scope = .process, .clock_domain = .process_cpu, .source = .profiler, .semantics = .cumulative, .reset = .process_restart, .sampling = .exact };
    var same = base;
    try std.testing.expectEqual(base.computeId(), same.computeId());
    same.provider_version = 2;
    try std.testing.expect(base.computeId() != same.computeId());
}

test "provider contract binds observation source and scope" {
    const contract = ProviderContract{ .provider_id = [_]u8{7} ** 16, .provider_version = 1, .kind = .cpu_time, .unit = .nanoseconds, .scope = .process, .clock_domain = .process_cpu, .source = .profiler, .semantics = .cumulative, .reset = .process_restart, .sampling = .exact };
    const observation = envelope.Envelope{ .kind = .cpu_time, .unit = .nanoseconds, .scope = .process, .source = .profiler, .value = .{ .measured = 20 }, .clock_domain = .process_cpu, .window_ns = 10, .quality = .exact, .availability_reason = .none };
    try contract.validateObservation(observation, false);
    var wrong = observation;
    wrong.source = .operating_system;
    try std.testing.expectError(error.ContractMismatch, contract.validateObservation(wrong, false));
}

test "provider contract version is distinct from provider version" {
    const base = ProviderContract{ .provider_id = [_]u8{8} ** 16, .provider_version = 3, .kind = .cpu_time, .unit = .nanoseconds, .scope = .process, .clock_domain = .process_cpu, .source = .profiler, .semantics = .cumulative, .reset = .process_restart, .sampling = .exact };
    var changed = base;
    changed.contract_version = 2;
    try std.testing.expect(base.computeId() != changed.computeId());
    changed = base;
    changed.contract_version = 0;
    try std.testing.expectError(error.MissingContractVersion, changed.validate());
}


test "provider contract separates delta reset semantics from cumulative counters" {
    const delta = ProviderContract{
        .provider_id = [_]u8{0x71} ** 16,
        .provider_version = 1,
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .task,
        .clock_domain = .thread_cpu,
        .source = .engine_counter,
        .semantics = .delta,
        .reset = .not_applicable,
        .sampling = .exact,
    };
    try delta.validate();

    var invalid_delta = delta;
    invalid_delta.reset = .runtime_restart;
    try std.testing.expectError(error.ResetPolicyMismatch, invalid_delta.validate());
    invalid_delta = delta;
    invalid_delta.wrap_bits = 32;
    try std.testing.expectError(error.UnexpectedWrapWidth, invalid_delta.validate());

    var cumulative = delta;
    cumulative.semantics = .cumulative;
    cumulative.reset = .not_applicable;
    try std.testing.expectError(error.ResetPolicyRequired, cumulative.validate());
    cumulative.reset = .wraps;
    cumulative.wrap_bits = 32;
    try cumulative.validate();
}

test "provider sampling and observation quality compatibility matrix" {
    const base = ProviderContract{
        .provider_id = [_]u8{0x61} ** 16,
        .provider_version = 1,
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .process,
        .clock_domain = .process_cpu,
        .source = .profiler,
        .semantics = .cumulative,
        .reset = .process_restart,
        .sampling = .exact,
    };
    const Case = struct {
        sampling: Sampling,
        quality: envelope.Quality,
        accepted: bool,
    };
    const cases = [_]Case{
        .{ .sampling = .exact, .quality = .exact, .accepted = true },
        .{ .sampling = .exact, .quality = .sampled, .accepted = true },
        .{ .sampling = .exact, .quality = .estimated, .accepted = true },
        .{ .sampling = .exact, .quality = .partial, .accepted = true },
        .{ .sampling = .sampled, .quality = .exact, .accepted = false },
        .{ .sampling = .sampled, .quality = .sampled, .accepted = true },
        .{ .sampling = .sampled, .quality = .estimated, .accepted = true },
        .{ .sampling = .sampled, .quality = .partial, .accepted = true },
        .{ .sampling = .multiplexed, .quality = .exact, .accepted = false },
        .{ .sampling = .multiplexed, .quality = .sampled, .accepted = true },
        .{ .sampling = .multiplexed, .quality = .estimated, .accepted = true },
        .{ .sampling = .multiplexed, .quality = .partial, .accepted = true },
    };

    for (cases) |case| {
        var contract = base;
        contract.sampling = case.sampling;
        const observation = envelope.Envelope{
            .kind = .cpu_time,
            .unit = .nanoseconds,
            .scope = .process,
            .source = .profiler,
            .value = if (case.quality == .estimated) .{ .estimated = 100 } else .{ .measured = 100 },
            .clock_domain = .process_cpu,
            .window_ns = 10,
            .quality = case.quality,
            .availability_reason = .none,
            .provenance = [_]u8{0x22} ** 32,
        };
        if (case.accepted) {
            try contract.validateObservation(observation, true);
        } else {
            try std.testing.expectError(error.SamplingQualityMismatch, contract.validateObservation(observation, true));
        }
    }
}
