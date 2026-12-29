//! Immutable-by-convention binding between a provider contract and one metric envelope.
//! Structural binding only: this does not authenticate the provider or observation.
const std = @import("std");
const contract_mod = @import("provider_contract.zig");
const envelope_mod = @import("profile_envelope.zig");
const clock_mod = @import("clock_identity.zig");

pub const ProviderContract = contract_mod.ProviderContract;
pub const Envelope = envelope_mod.Envelope;
pub const ClockIdentity = clock_mod.ClockIdentity;
pub const BindingError = contract_mod.ObservationError || clock_mod.WindowError || error{ ContractIdMismatch, MissingObservationClock, TimestampClockWithoutTimestamp };

pub const BoundObservation = struct {
    contract: ProviderContract,
    contract_id: u64,
    envelope: Envelope,
    timestamp_present: bool,
    /// Clock used for observed_at_ns; distinct from the metric/counter clock.
    observation_clock: ?ClockIdentity = null,

    pub fn init(contract: ProviderContract, envelope: Envelope, timestamp_present: bool) BindingError!BoundObservation {
        try contract.validateObservation(envelope, timestamp_present);
        return .{
            .contract = contract,
            .contract_id = contract.computeId(),
            .envelope = envelope,
            .timestamp_present = timestamp_present,
        };
    }

    /// Strict constructor binding observed_at_ns to its own clock origin.
    /// The metric clock remains the one declared by the provider contract.
    pub fn initAt(contract: ProviderContract, envelope: Envelope, observation_clock: ClockIdentity) BindingError!BoundObservation {
        if (!observation_clock.isIdentified()) return error.UnidentifiedClock;
        var result = try init(contract, envelope, true);
        result.observation_clock = observation_clock;
        try result.validate();
        return result;
    }

    /// Revalidates the full contract snapshot and its relation to the envelope.
    /// The 64-bit ID is an index/check, never the sole equality authority.
    pub fn validate(self: BoundObservation) BindingError!void {
        if (self.contract_id != self.contract.computeId()) return error.ContractIdMismatch;
        try self.contract.validateObservation(self.envelope, self.timestamp_present);
        if (self.observation_clock) |clock| {
            if (!self.timestamp_present) return error.TimestampClockWithoutTimestamp;
            if (!clock.isIdentified()) return error.UnidentifiedClock;
        }
    }

    pub fn matches(self: BoundObservation, contract: ProviderContract) BindingError!void {
        try self.validate();
        try contract.validate();
        if (self.contract_id != contract.computeId() or !std.meta.eql(self.contract, contract))
            return error.ContractMismatch;
    }

    /// Deterministic non-cryptographic identity of the complete binding.
    pub fn computeId(self: BoundObservation) u64 {
        var h = std.hash.Wyhash.init(0);
        hashInt(&h, u64, self.contract_id);
        hashInt(&h, u64, self.envelope.computeId());
        hashInt(&h, u8, @intFromBool(self.timestamp_present));
        if (self.observation_clock) |clock| {
            hashInt(&h, u8, 1);
            hashInt(&h, u8, @intFromEnum(clock.domain));
            h.update(&clock.instance);
            hashInt(&h, u64, clock.epoch);
        } else {
            hashInt(&h, u8, 0);
        }
        return h.final();
    }
};

fn hashInt(h: *std.hash.Wyhash, comptime T: type, value: T) void {
    var bytes: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &bytes, value, .little);
    h.update(&bytes);
}

fn fixtureContract() ProviderContract {
    return .{
        .provider_id = [_]u8{0x41} ** 16,
        .provider_version = 3,
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .process,
        .clock_domain = .process_cpu,
        .source = .profiler,
        .semantics = .cumulative,
        .reset = .process_restart,
        .sampling = .exact,
    };
}

fn fixtureEnvelope() Envelope {
    return .{
        .kind = .cpu_time,
        .unit = .nanoseconds,
        .scope = .process,
        .source = .profiler,
        .value = .{ .measured = 1234 },
        .clock_domain = .process_cpu,
        .observed_at_ns = 0,
        .window_ns = 10,
        .quality = .exact,
        .availability_reason = .none,
        .provenance = [_]u8{0x55} ** 32,
    };
}

test "bound observation validates exact provider contract and envelope fields" {
    const bound = try BoundObservation.init(fixtureContract(), fixtureEnvelope(), true);
    try bound.validate();
    try bound.matches(fixtureContract());
}

test "bound observation rejects kind unit scope clock and source mismatch" {
    const contract = fixtureContract();
    var envelope = fixtureEnvelope();
    envelope.kind = .instructions;
    envelope.unit = .count;
    try std.testing.expectError(error.ContractMismatch, BoundObservation.init(contract, envelope, true));
    envelope = fixtureEnvelope();
    envelope.source = .operating_system;
    try std.testing.expectError(error.ContractMismatch, BoundObservation.init(contract, envelope, true));
}

test "bound observation distinguishes timestamp absence from timestamp zero" {
    var contract = fixtureContract();
    contract.kind = .temperature;
    contract.unit = .millidegrees_celsius;
    contract.scope = .hardware_domain;
    contract.clock_domain = .device;
    contract.source = .hardware_counter;
    contract.semantics = .gauge;
    contract.reset = .not_applicable;
    contract.timestamp_required = true;
    contract.calibration_id = 7;
    var envelope = fixtureEnvelope();
    envelope.kind = .temperature;
    envelope.unit = .millidegrees_celsius;
    envelope.scope = .hardware_domain;
    envelope.clock_domain = .device;
    envelope.source = .hardware_counter;
    envelope.window_ns = 0;
    envelope.observed_at_ns = 0;
    try std.testing.expectError(error.TimestampMissing, BoundObservation.init(contract, envelope, false));
    const bound = try BoundObservation.init(contract, envelope, true);
    try bound.validate();
}

test "bound observation detects mutated contract id and full contract mismatch" {
    const bound = try BoundObservation.init(fixtureContract(), fixtureEnvelope(), true);
    var changed = bound;
    changed.contract.provider_version += 1;
    try std.testing.expectError(error.ContractIdMismatch, changed.validate());
    var other = fixtureContract();
    other.provider_version += 1;
    try std.testing.expectError(error.ContractMismatch, bound.matches(other));
}

test "bound observation identity changes with envelope and timestamp presence" {
    const bound = try BoundObservation.init(fixtureContract(), fixtureEnvelope(), true);
    var changed_envelope = fixtureEnvelope();
    changed_envelope.observed_at_ns = 1;
    const changed = try BoundObservation.init(fixtureContract(), changed_envelope, true);
    try std.testing.expect(bound.computeId() != changed.computeId());
    var timestamp_free_contract = fixtureContract();
    timestamp_free_contract.timestamp_required = false;
    const without_timestamp = try BoundObservation.init(timestamp_free_contract, fixtureEnvelope(), false);
    try std.testing.expect(bound.computeId() != without_timestamp.computeId());
}


test "bound observation separates metric clock from timestamp clock" {
    const contract = fixtureContract();
    var envelope = fixtureEnvelope();
    envelope.observed_at_ns = 0;
    const collection_clock = clock_mod.ClockIdentity{ .domain = .monotonic, .instance = [_]u8{0x91} ** 16, .epoch = 7 };
    const bound = try BoundObservation.initAt(contract, envelope, collection_clock);
    try bound.validate();
    try std.testing.expectEqual(envelope_mod.ClockDomain.process_cpu, bound.envelope.clock_domain);
    try std.testing.expectEqual(clock_mod.ClockDomain.monotonic, bound.observation_clock.?.domain);
    try std.testing.expect(bound.timestamp_present);
}

test "bound observation identity includes collection clock origin" {
    const contract = fixtureContract();
    const envelope = fixtureEnvelope();
    const a_clock = clock_mod.ClockIdentity{ .domain = .monotonic, .instance = [_]u8{1} ** 16, .epoch = 1 };
    var b_clock = a_clock;
    b_clock.epoch += 1;
    const a = try BoundObservation.initAt(contract, envelope, a_clock);
    const b = try BoundObservation.initAt(contract, envelope, b_clock);
    try std.testing.expect(a.computeId() != b.computeId());
    try std.testing.expect(!std.meta.eql(a, b));
}

test "bound observation strict timestamp clock rejects unavailable origin" {
    const clock = clock_mod.ClockIdentity{ .domain = .unavailable, .instance = [_]u8{0} ** 16, .epoch = 0 };
    try std.testing.expectError(error.UnidentifiedClock, BoundObservation.initAt(fixtureContract(), fixtureEnvelope(), clock));
}
