//! Bounded cumulative-counter continuity tracker.
//! No allocation. A delta is emitted only within one provider contract and
//! one identified clock origin, with explicit sequence continuity.
const std = @import("std");
const contract_mod = @import("provider_contract.zig");
const clock_mod = @import("clock_identity.zig");

pub const ProviderContract = contract_mod.ProviderContract;
pub const ClockIdentity = clock_mod.ClockIdentity;
pub const Window = clock_mod.Window;

pub const DeltaQuality = enum { exact, sampled };

pub const Delta = struct {
    value: u64,
    quality: DeltaQuality,
    wrapped: bool = false,
    /// Elapsed collection interval, present only for bound stream ingestion.
    /// Raw CounterTracker observations have no collection clock and leave it null.
    collection_window: ?Window = null,
};

pub const ObservationResult = union(enum) {
    baseline,
    duplicate,
    delta: Delta,
    continuity_lost,
    counter_discontinuity,
};

pub const TrackerError = error{
    InvalidContract,
    UnsupportedSemantics,
    UnsupportedSampling,
    ClockDomainMismatch,
    ContractChanged,
    ClockOriginChanged,
    SequenceNotIncreasing,
    SequenceConflict,
    SequenceExhausted,
    CounterOutsideWidth,
    CounterRegressed,
    ArithmeticOverflow,
};

pub const CounterTracker = struct {
    initialized: bool = false,
    contract_id: u64 = 0,
    contract_value: ?ProviderContract = null,
    clock: ClockIdentity = .{ .domain = .unavailable, .instance = [_]u8{0} ** 16, .epoch = 0 },
    last_sequence: u64 = 0,
    previous: u64 = 0,

    /// Reset is explicit. The next accepted observation becomes a baseline;
    /// it never produces a delta across the reset boundary.
    pub fn reset(self: *CounterTracker) void {
        self.initialized = false;
        self.contract_id = 0;
        self.contract_value = null;
        self.last_sequence = 0;
        self.previous = 0;
        self.clock = .{ .domain = .unavailable, .instance = [_]u8{0} ** 16, .epoch = 0 };
    }

    /// Observe one cumulative counter value. sequence must strictly increase.
    /// Any sequence gap breaks the interval. Until typed interval evidence
    /// exists, caller assertions cannot authorize a delta across the gap.
    pub fn observe(
        self: *CounterTracker,
        contract: ProviderContract,
        clock: ClockIdentity,
        sequence: u64,
        value: u64,
    ) TrackerError!ObservationResult {
        if (contract.semantics != .cumulative) return error.UnsupportedSemantics;
        contract.validate() catch return error.InvalidContract;
        if (contract.sampling == .multiplexed) return error.UnsupportedSampling;
        if (!clock.isIdentified()) return error.ClockDomainMismatch;
        if (clock.domain != contract.clock_domain) return error.ClockDomainMismatch;
        try validateValueWidth(value, contract.wrap_bits, contract.reset == .wraps);

        const id = contract.computeId();
        if (!self.initialized) {
            self.store(contract, id, clock, sequence, value);
            return .baseline;
        }
        if (id != self.contract_id or self.contract_value == null or !std.meta.eql(contract, self.contract_value.?)) return error.ContractChanged;
        if (!ClockIdentity.sameOrigin(clock, self.clock)) return error.ClockOriginChanged;
        if (sequence == self.last_sequence) {
            if (value == self.previous) return .duplicate;
            return error.SequenceConflict;
        }
        if (sequence < self.last_sequence) return error.SequenceNotIncreasing;
        if (self.last_sequence == std.math.maxInt(u64)) return error.SequenceExhausted;

        const contiguous = sequence == self.last_sequence + 1;
        if (!contiguous) {
            self.store(contract, id, clock, sequence, value);
            return .continuity_lost;
        }

        const quality: DeltaQuality = if (contract.sampling == .sampled) .sampled else .exact;
        if (value >= self.previous) {
            const amount = value - self.previous;
            self.store(contract, id, clock, sequence, value);
            return .{ .delta = .{ .value = amount, .quality = quality } };
        }

        if (contract.reset == .wraps) {
            const amount = try wrappedDelta(self.previous, value, contract.wrap_bits);
            self.store(contract, id, clock, sequence, value);
            return .{ .delta = .{ .value = amount, .quality = quality, .wrapped = true } };
        }

        if (contract.reset == .never) {
            // Reject atomically: preserve the last accepted baseline and
            // sequence. A later accepted sample will expose the skipped
            // sequence as continuity_lost rather than bridging this error.
            return error.CounterRegressed;
        }

        // A decrease under a reset-capable provider is a discontinuity, not a confirmed reset or a delta.
        // Rebase at the new value so subsequent contiguous samples can proceed.
        self.store(contract, id, clock, sequence, value);
        return .counter_discontinuity;
    }

    fn store(self: *CounterTracker, contract: ProviderContract, id: u64, clock: ClockIdentity, sequence: u64, value: u64) void {
        self.initialized = true;
        self.contract_id = id;
        self.contract_value = contract;
        self.clock = clock;
        self.last_sequence = sequence;
        self.previous = value;
    }
};

fn validateValueWidth(value: u64, bits: u8, wrapping: bool) TrackerError!void {
    if (!wrapping) return;
    if (bits == 0 or bits > 64) return error.InvalidContract;
    if (bits < 64 and value >= (@as(u64, 1) << @intCast(bits)))
        return error.CounterOutsideWidth;
}

fn wrappedDelta(previous: u64, current: u64, bits: u8) TrackerError!u64 {
    if (bits == 0 or bits > 64) return error.InvalidContract;
    if (bits == 64) {
        if (current >= previous) return error.CounterOutsideWidth;
        // The mathematical result is <= maxInt(u64) because current < previous.
        return (std.math.maxInt(u64) - previous) + 1 + current;
    }
    const modulus = @as(u64, 1) << @intCast(bits);
    if (previous >= modulus or current >= modulus) return error.CounterOutsideWidth;
    if (current >= previous) return error.CounterOutsideWidth;
    return (modulus - previous) + current;
}

fn fixtureContract() ProviderContract {
    return .{
        .provider_id = [_]u8{0x42} ** 16,
        .provider_version = 1,
        .kind = .instructions,
        .unit = .count,
        .scope = .process,
        .clock_domain = .process_cpu,
        .source = .profiler,
        .semantics = .cumulative,
        .reset = .process_restart,
        .sampling = .exact,
    };
}

test "counter tracker establishes baseline then emits exact deltas" {
    const contract = fixtureContract();
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{1} ** 16, .epoch = 3 };
    var tracker = CounterTracker{};
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .baseline), std.meta.activeTag(try tracker.observe(contract, clock, 1, 100)));
    const next = try tracker.observe(contract, clock, 2, 145);
    try std.testing.expectEqual(@as(u64, 45), next.delta.value);
    try std.testing.expectEqual(DeltaQuality.exact, next.delta.quality);
    try std.testing.expect(next.delta.collection_window == null);
}

test "counter tracker handles explicit wrap width without overflow" {
    var contract = fixtureContract();
    contract.reset = .wraps;
    contract.wrap_bits = 8;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{2} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 10, 250);
    const wrapped = try tracker.observe(contract, clock, 11, 5);
    try std.testing.expectEqual(@as(u64, 11), wrapped.delta.value);
    try std.testing.expect(wrapped.delta.wrapped);
}

test "counter tracker refuses unexplained regression and rebases on reset" {
    const contract = fixtureContract();
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{3} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 1, 900);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .counter_discontinuity), std.meta.activeTag(try tracker.observe(contract, clock, 2, 12)));
    const next = try tracker.observe(contract, clock, 3, 20);
    try std.testing.expectEqual(@as(u64, 8), next.delta.value);

    var never = contract;
    never.reset = .never;
    tracker.reset();
    _ = try tracker.observe(never, clock, 1, 90);
    try std.testing.expectError(error.CounterRegressed, tracker.observe(never, clock, 2, 2));
}

test "rejected never-reset regression preserves the last accepted state" {
    var contract = fixtureContract();
    contract.reset = .never;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{11} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 1, 100);
    try std.testing.expectError(error.CounterRegressed, tracker.observe(contract, clock, 2, 10));
    try std.testing.expect(tracker.initialized);
    try std.testing.expectEqual(@as(u64, 1), tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 100), tracker.previous);
    const recovered = try tracker.observe(contract, clock, 3, 120);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .continuity_lost), std.meta.activeTag(recovered));
    try std.testing.expectEqual(@as(u64, 3), tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 120), tracker.previous);
}

test "counter tracker always breaks continuity on a sequence gap without typed evidence" {
    const contract = fixtureContract();
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{4} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 1, 10);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .continuity_lost), std.meta.activeTag(try tracker.observe(contract, clock, 3, 40)));
    const next = try tracker.observe(contract, clock, 4, 45);
    try std.testing.expectEqual(@as(u64, 5), next.delta.value);

    tracker.reset();
    _ = try tracker.observe(contract, clock, 1, 10);
    const unproven = try tracker.observe(contract, clock, 3, 40);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .continuity_lost), std.meta.activeTag(unproven));
}

test "counter tracker treats exact latest replay as an idempotent duplicate" {
    const contract = fixtureContract();
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{15} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    const first = try tracker.observe(contract, clock, 1, 100);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .baseline), std.meta.activeTag(first));
    const baseline_replay = try tracker.observe(contract, clock, 1, 100);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .duplicate), std.meta.activeTag(baseline_replay));
    const delta = try tracker.observe(contract, clock, 2, 125);
    try std.testing.expectEqual(@as(u64, 25), delta.delta.value);
    const replay = try tracker.observe(contract, clock, 2, 125);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .duplicate), std.meta.activeTag(replay));
    try std.testing.expectEqual(@as(u64, 2), tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 125), tracker.previous);
}

test "counter tracker rejects conflicting and older sequence replays atomically" {
    const contract = fixtureContract();
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{16} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 1, 100);
    _ = try tracker.observe(contract, clock, 2, 120);
    try std.testing.expectError(error.SequenceConflict, tracker.observe(contract, clock, 2, 121));
    try std.testing.expectError(error.SequenceNotIncreasing, tracker.observe(contract, clock, 1, 100));
    try std.testing.expectEqual(@as(u64, 2), tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 120), tracker.previous);
    const next = try tracker.observe(contract, clock, 3, 130);
    try std.testing.expectEqual(@as(u64, 10), next.delta.value);
}

test "counter tracker rejects contract and clock origin changes" {
    const contract = fixtureContract();
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{5} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 1, 10);
    var changed = contract;
    changed.provider_version = 2;
    try std.testing.expectError(error.ContractChanged, tracker.observe(changed, clock, 2, 20));
    var other_clock = clock;
    other_clock.epoch += 1;
    try std.testing.expectError(error.ClockOriginChanged, tracker.observe(contract, other_clock, 2, 20));
}

test "counter tracker rejects unsupported semantics and multiplexed sampling" {
    var contract = fixtureContract();
    contract.semantics = .delta;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{6} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    try std.testing.expectError(error.UnsupportedSemantics, tracker.observe(contract, clock, 1, 10));
    contract.semantics = .cumulative;
    contract.sampling = .multiplexed;
    try std.testing.expectError(error.UnsupportedSampling, tracker.observe(contract, clock, 1, 10));
}

test "counter tracker rejects values outside declared wrap width" {
    var contract = fixtureContract();
    contract.reset = .wraps;
    contract.wrap_bits = 8;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{7} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    try std.testing.expectError(error.CounterOutsideWidth, tracker.observe(contract, clock, 1, 300));
    _ = try tracker.observe(contract, clock, 1, 250);
    try std.testing.expectError(error.CounterOutsideWidth, tracker.observe(contract, clock, 2, 300));
    const valid = try tracker.observe(contract, clock, 2, 4);
    try std.testing.expectEqual(@as(u64, 10), valid.delta.value);
}

test "counter tracker supports full-width 64-bit wrap" {
    var contract = fixtureContract();
    contract.reset = .wraps;
    contract.wrap_bits = 64;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{9} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 1, std.math.maxInt(u64) - 2);
    const wrapped = try tracker.observe(contract, clock, 2, 3);
    try std.testing.expectEqual(@as(u64, 6), wrapped.delta.value);
    try std.testing.expect(wrapped.delta.wrapped);
}

test "counter tracker preserves sampled quality" {
    var contract = fixtureContract();
    contract.sampling = .sampled;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{10} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 1, 10);
    const next = try tracker.observe(contract, clock, 2, 15);
    try std.testing.expectEqual(DeltaQuality.sampled, next.delta.quality);
}



test "counter tracker never infers wrap across a sequence gap" {
    var contract = fixtureContract();
    contract.reset = .wraps;
    contract.wrap_bits = 8;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{12} ** 16, .epoch = 1 };
    var tracker = CounterTracker{};
    _ = try tracker.observe(contract, clock, 1, 250);
    const gap = try tracker.observe(contract, clock, 3, 5);
    try std.testing.expectEqual(
        @as(std.meta.Tag(ObservationResult), .continuity_lost),
        std.meta.activeTag(gap),
    );
    const after_rebase = try tracker.observe(contract, clock, 4, 9);
    try std.testing.expectEqual(@as(u64, 4), after_rebase.delta.value);

    tracker.reset();
    _ = try tracker.observe(contract, clock, 1, 250);
    const adjacent = try tracker.observe(contract, clock, 2, 5);
    try std.testing.expectEqual(@as(u64, 11), adjacent.delta.value);
    try std.testing.expect(adjacent.delta.wrapped);
}
