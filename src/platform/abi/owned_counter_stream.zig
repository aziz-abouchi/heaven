//! Ownership-gated cumulative counter stream.
//! This wrapper serializes access logically through Lease; callers must still
//! provide external synchronization for concurrent mutation of the wrapper.
const std = @import("std");
const lease_mod = @import("counter_ownership.zig");
const tracker_mod = @import("counter_tracker.zig");
const contract_mod = @import("provider_contract.zig");
const clock_mod = @import("clock_identity.zig");
const observation_mod = @import("provider_observation.zig");
const envelope_mod = @import("profile_envelope.zig");

pub const Token = lease_mod.Token;
pub const TransferTicket = lease_mod.TransferTicket;
pub const DeltaQuality = tracker_mod.DeltaQuality;
pub const ProviderContract = contract_mod.ProviderContract;
pub const ClockIdentity = clock_mod.ClockIdentity;
pub const Instant = clock_mod.Instant;
pub const Window = clock_mod.Window;

pub const Delta = struct {
    value: u64,
    quality: DeltaQuality,
    wrapped: bool = false,
    /// Collection interval between two accepted bound observations.
    /// Null for raw ingestion, gaps, resets, replays or missing prior instant.
    collection_window: ?Window = null,
};

pub const ObservationResult = union(enum) {
    baseline,
    duplicate,
    delta: Delta,
    continuity_lost,
    counter_discontinuity,
};

fn liftTrackerResult(result: tracker_mod.ObservationResult) ObservationResult {
    return switch (result) {
        .baseline => .baseline,
        .duplicate => .duplicate,
        .delta => |delta| .{ .delta = .{
            .value = delta.value,
            .quality = delta.quality,
            .wrapped = delta.wrapped,
        } },
        .continuity_lost => .continuity_lost,
        .counter_discontinuity => .counter_discontinuity,
    };
}
pub const BoundObservation = observation_mod.BoundObservation;

/// Sequence is paired with its validated observation. The counter clock is
/// stream-owned; the collection clock is bound inside each observation.
pub const BoundCounterSample = struct {
    sequence: u64,
    observation: BoundObservation,
};

pub const StreamError = lease_mod.LeaseError || tracker_mod.TrackerError || observation_mod.BindingError || error{ InvalidContract, UnsupportedObservationQuality, EstimatedCounterValue, UnavailableCounterValue, BoundReplayConflict, BoundReplayIdentityUnavailable, MissingObservationClock, ObservationClockOriginChanged, ObservationTimestampRegressed };

pub const OwnedCounterStream = struct {
    lease: lease_mod.Lease = .{},
    tracker: tracker_mod.CounterTracker = .{},
    contract: ProviderContract,
    clock: ClockIdentity,
    /// Full identity of the last accepted typed observation. Null means the
    /// baseline was created or most recently advanced through the raw API.
    last_bound_observation: ?BoundObservation = null,
    /// Derive the collection instant from the full bound observation instead
    /// of storing a second copy of its clock identity and timestamp.
    fn lastCollectionInstant(self: *const OwnedCounterStream) ?Instant {
        const previous = self.last_bound_observation orelse return null;
        const clock = previous.observation_clock orelse return null;
        return .{ .clock = clock, .timestamp_ns = previous.envelope.observed_at_ns };
    }

    pub fn init(stream_id: [16]u8, owner_id: u64, contract: ProviderContract, clock: ClockIdentity) StreamError!struct { stream: OwnedCounterStream, token: Token } {
        contract.validate() catch return error.InvalidContract;
        if (contract.semantics != .cumulative) return error.UnsupportedSemantics;
        if (contract.sampling == .multiplexed) return error.UnsupportedSampling;
        if (!clock.isIdentified() or clock.domain != contract.clock_domain) return error.ClockDomainMismatch;
        var stream = OwnedCounterStream{ .contract = contract, .clock = clock };
        const token = try stream.lease.claim(stream_id, owner_id);
        return .{ .stream = stream, .token = token };
    }

    /// The lease is checked before any tracker mutation.
    pub fn observe(self: *OwnedCounterStream, token: Token, sequence: u64, value: u64) StreamError!ObservationResult {
        try self.lease.validate(token);
        const tracked = try self.tracker.observe(self.contract, self.clock, sequence, value);
        // The raw path carries no envelope identity or collection interval.
        // Do not retain stale binding metadata from an earlier typed sample.
        self.last_bound_observation = null;
        return liftTrackerResult(tracked);
    }

    /// Preferred typed ingestion path: sequence and validated observation
    /// travel together; clock origin is fixed by this stream's construction.
    pub fn observeSample(self: *OwnedCounterStream, token: Token, sample: BoundCounterSample) StreamError!ObservationResult {
        return self.observeBound(token, sample.sequence, sample.observation);
    }

    /// Validates a contract-bound envelope and its collection-clock identity
    /// before extracting the cumulative value. Quality is never promoted.
    pub fn observeBound(self: *OwnedCounterStream, token: Token, sequence: u64, bound: BoundObservation) StreamError!ObservationResult {
        try self.lease.validate(token);
        try bound.matches(self.contract);
        const observation_clock = bound.observation_clock orelse return error.MissingObservationClock;

        const value = switch (bound.envelope.value) {
            .measured => |measured| measured,
            .estimated => return error.EstimatedCounterValue,
            .unavailable => return error.UnavailableCounterValue,
        };

        const expected_quality: envelope_mod.Quality = switch (self.contract.sampling) {
            .exact => .exact,
            .sampled => .sampled,
            .multiplexed => return error.UnsupportedSampling,
            .unknown => return error.InvalidContract,
        };
        if (bound.envelope.quality != expected_quality)
            return error.UnsupportedObservationQuality;

        // A replay is idempotent only when the complete bound observation is
        // identical. Sequence/value equality alone loses provenance and time.
        if (self.tracker.initialized and sequence == self.tracker.last_sequence) {
            if (value != self.tracker.previous) return error.SequenceConflict;
            const previous_bound = self.last_bound_observation orelse
                return error.BoundReplayIdentityUnavailable;
            if (!std.meta.eql(previous_bound, bound)) return error.BoundReplayConflict;
        } else if (self.lastCollectionInstant()) |previous_instant| {
            const instant = Instant{
                .clock = observation_clock,
                .timestamp_ns = bound.envelope.observed_at_ns,
            };
            try instant.validate();
            if (!previous_instant.clock.sameOrigin(instant.clock))
                return error.ObservationClockOriginChanged;
            if (instant.timestamp_ns < previous_instant.timestamp_ns)
                return error.ObservationTimestampRegressed;
        }

        const previous_instant = self.lastCollectionInstant();
        const tracked = try self.tracker.observe(self.contract, self.clock, sequence, value);
        var result = liftTrackerResult(tracked);
        switch (result) {
            .delta => |delta| {
                var enriched = delta;
                // Only a monotonic collection clock can support an elapsed-time
                // interval. Realtime may jump forward after clock correction;
                // retaining its timestamp must not turn that jump into a rate.
                if (previous_instant) |previous| {
                    if (observation_clock.domain == .monotonic) {
                        enriched.collection_window = .{
                            .clock = observation_clock,
                            .start_ns = previous.timestamp_ns,
                            .end_ns = bound.envelope.observed_at_ns,
                        };
                    }
                }
                result = .{ .delta = enriched };
            },
            else => {},
        }
        switch (result) {
            .duplicate => {},
            .baseline, .delta, .continuity_lost, .counter_discontinuity => {
                self.last_bound_observation = bound;
            },
        }
        return result;
    }

    pub fn beginTransfer(self: *OwnedCounterStream, token: Token, next_owner: u64) StreamError!TransferTicket {
        return self.lease.beginTransfer(token, next_owner);
    }

    pub fn commitTransfer(self: *OwnedCounterStream, ticket: TransferTicket) StreamError!Token {
        return self.lease.commitTransfer(ticket);
    }

    pub fn cancelTransfer(self: *OwnedCounterStream, ticket: TransferTicket) StreamError!Token {
        return self.lease.cancelTransfer(ticket);
    }

    /// Release ownership and erase the local baseline so a later lifecycle
    /// cannot accidentally bridge an unobserved ownership gap.
    pub fn release(self: *OwnedCounterStream, token: Token) StreamError!void {
        try self.lease.release(token);
        self.tracker.reset();
        self.last_bound_observation = null;
    }
};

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

test "owned stream gates observations and preserves tracker on transfer" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{1} ** 16, .epoch = 3 };
    var initialized = try OwnedCounterStream.init([_]u8{9} ** 16, 10, fixtureContract(), clock);
    _ = try initialized.stream.observe(initialized.token, 1, 100);
    const ticket = try initialized.stream.beginTransfer(initialized.token, 11);
    try std.testing.expectError(error.TransferPending, initialized.stream.observe(initialized.token, 2, 110));
    const next = try initialized.stream.commitTransfer(ticket);
    const delta = try initialized.stream.observe(next, 2, 110);
    try std.testing.expectEqual(@as(u64, 10), delta.delta.value);
    try std.testing.expectError(error.StaleToken, initialized.stream.observe(initialized.token, 3, 120));
}

test "cancelled transfer restores access without losing baseline" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{2} ** 16, .epoch = 3 };
    var initialized = try OwnedCounterStream.init([_]u8{8} ** 16, 20, fixtureContract(), clock);
    _ = try initialized.stream.observe(initialized.token, 1, 100);
    const ticket = try initialized.stream.beginTransfer(initialized.token, 21);
    const restored = try initialized.stream.cancelTransfer(ticket);
    const delta = try initialized.stream.observe(restored, 2, 125);
    try std.testing.expectEqual(@as(u64, 25), delta.delta.value);
}

test "failed transfer does not mutate tracker state" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{3} ** 16, .epoch = 3 };
    var initialized = try OwnedCounterStream.init([_]u8{7} ** 16, 30, fixtureContract(), clock);
    _ = try initialized.stream.observe(initialized.token, 1, 100);
    try std.testing.expectError(error.MissingIdentity, initialized.stream.beginTransfer(initialized.token, 0));
    const delta = try initialized.stream.observe(initialized.token, 2, 130);
    try std.testing.expectEqual(@as(u64, 30), delta.delta.value);
}

test "owned stream rejects multiplexed sampling at construction" {
    var contract = fixtureContract();
    contract.sampling = .multiplexed;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{5} ** 16, .epoch = 3 };
    try std.testing.expectError(error.UnsupportedSampling, OwnedCounterStream.init([_]u8{5} ** 16, 50, contract, clock));
}

test "owned stream rejects a zero clock-instance sentinel" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0} ** 16, .epoch = 3 };
    try std.testing.expectError(error.ClockDomainMismatch, OwnedCounterStream.init([_]u8{46} ** 16, 406, fixtureContract(), clock));
}

test "owned stream rejects invalid clock and contract at construction" {
    var contract = fixtureContract();
    contract.semantics = .delta;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{4} ** 16, .epoch = 3 };
    try std.testing.expectError(error.InvalidContract, OwnedCounterStream.init([_]u8{6} ** 16, 40, contract, clock));
}

test "rejected stale release preserves the accepted baseline" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{13} ** 16, .epoch = 3 };
    var initialized = try OwnedCounterStream.init([_]u8{13} ** 16, 70, fixtureContract(), clock);
    _ = try initialized.stream.observe(initialized.token, 1, 100);
    var stale = initialized.token;
    stale.generation += 1;
    try std.testing.expectError(error.StaleToken, initialized.stream.release(stale));
    try std.testing.expect(initialized.stream.tracker.initialized);
    try std.testing.expectEqual(@as(u64, 100), initialized.stream.tracker.previous);
    const delta = try initialized.stream.observe(initialized.token, 2, 110);
    try std.testing.expectEqual(@as(u64, 10), delta.delta.value);
}

test "release during pending transfer is rejected without clearing baseline" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{14} ** 16, .epoch = 3 };
    var initialized = try OwnedCounterStream.init([_]u8{14} ** 16, 80, fixtureContract(), clock);
    _ = try initialized.stream.observe(initialized.token, 1, 200);
    const ticket = try initialized.stream.beginTransfer(initialized.token, 81);
    try std.testing.expectError(error.TransferPending, initialized.stream.release(initialized.token));
    try std.testing.expect(initialized.stream.tracker.initialized);
    try std.testing.expectEqual(@as(u64, 200), initialized.stream.tracker.previous);
    const restored = try initialized.stream.cancelTransfer(ticket);
    const delta = try initialized.stream.observe(restored, 2, 215);
    try std.testing.expectEqual(@as(u64, 15), delta.delta.value);
}

test "release invalidates ownership and clears the counter baseline" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{8} ** 16, .epoch = 3 };
    var initialized = try OwnedCounterStream.init([_]u8{12} ** 16, 60, fixtureContract(), clock);
    _ = try initialized.stream.observe(initialized.token, 1, 100);
    try initialized.stream.release(initialized.token);
    try std.testing.expect(!initialized.stream.tracker.initialized);
    try std.testing.expectError(error.NotOwned, initialized.stream.observe(initialized.token, 2, 120));
}

test "owned stream makes exact observation replay idempotent" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{17} ** 16, .epoch = 3 };
    var initialized = try OwnedCounterStream.init([_]u8{17} ** 16, 90, fixtureContract(), clock);
    _ = try initialized.stream.observe(initialized.token, 1, 100);
    const first = try initialized.stream.observe(initialized.token, 2, 120);
    try std.testing.expectEqual(@as(u64, 20), first.delta.value);
    const replay = try initialized.stream.observe(initialized.token, 2, 120);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .duplicate), std.meta.activeTag(replay));
    try std.testing.expectEqual(@as(u64, 2), initialized.stream.tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 120), initialized.stream.tracker.previous);
    const next = try initialized.stream.observe(initialized.token, 3, 125);
    try std.testing.expectEqual(@as(u64, 5), next.delta.value);
}

fn fixtureBound(contract: ProviderContract, value: @import("profile_envelope.zig").Metric(u64), quality: @import("profile_envelope.zig").Quality) observation_mod.BindingError!BoundObservation {
    const envelope = @import("profile_envelope.zig").Envelope{
        .kind = contract.kind,
        .unit = contract.unit,
        .scope = contract.scope,
        .source = contract.source,
        .value = value,
        .clock_domain = contract.clock_domain,
        .observed_at_ns = 0,
        .window_ns = 10,
        .quality = quality,
        .availability_reason = if (value.isAvailable()) .none else .not_collected,
        .provenance = [_]u8{0x77} ** 32,
    };
    const observation_clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{0x99} ** 16, .epoch = 1 };
    return BoundObservation.initAt(contract, envelope, observation_clock);
}

test "owned stream consumes bound cumulative observations without quality promotion" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{31} ** 16, .epoch = 4 };
    var initialized = try OwnedCounterStream.init([_]u8{31} ** 16, 301, fixtureContract(), clock);
    const first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .baseline), std.meta.activeTag(try initialized.stream.observeBound(initialized.token, 1, first)));
    const second = try fixtureBound(fixtureContract(), .{ .measured = 145 }, .exact);
    const result = try initialized.stream.observeBound(initialized.token, 2, second);
    try std.testing.expectEqual(@as(u64, 45), result.delta.value);
}

test "owned stream rejects bound observation quality and value it cannot preserve" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{32} ** 16, .epoch = 4 };
    var initialized = try OwnedCounterStream.init([_]u8{32} ** 16, 302, fixtureContract(), clock);

    const partial = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .partial);
    try std.testing.expectError(error.UnsupportedObservationQuality, initialized.stream.observeBound(initialized.token, 1, partial));
    try std.testing.expect(!initialized.stream.tracker.initialized);

    const estimated = try fixtureBound(fixtureContract(), .{ .estimated = 100 }, .estimated);
    try std.testing.expectError(error.EstimatedCounterValue, initialized.stream.observeBound(initialized.token, 1, estimated));
    try std.testing.expect(!initialized.stream.tracker.initialized);

    const unavailable = try fixtureBound(fixtureContract(), .unavailable, .partial);
    try std.testing.expectError(error.UnavailableCounterValue, initialized.stream.observeBound(initialized.token, 1, unavailable));
    try std.testing.expect(!initialized.stream.tracker.initialized);
}

test "owned stream rejects bound observations from another provider contract atomically" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{33} ** 16, .epoch = 4 };
    var initialized = try OwnedCounterStream.init([_]u8{33} ** 16, 303, fixtureContract(), clock);
    var other = fixtureContract();
    other.provider_version += 1;
    const bound = try fixtureBound(other, .{ .measured = 100 }, .exact);
    try std.testing.expectError(error.ContractMismatch, initialized.stream.observeBound(initialized.token, 1, bound));
    try std.testing.expect(!initialized.stream.tracker.initialized);
}

test "owned stream preserves sampled quality on bound observations" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{34} ** 16, .epoch = 4 };
    var contract = fixtureContract();
    contract.sampling = .sampled;
    var initialized = try OwnedCounterStream.init([_]u8{34} ** 16, 304, contract, clock);
    const first = try fixtureBound(contract, .{ .measured = 100 }, .sampled);
    _ = try initialized.stream.observeBound(initialized.token, 1, first);
    const second = try fixtureBound(contract, .{ .measured = 125 }, .sampled);
    const result = try initialized.stream.observeBound(initialized.token, 2, second);
    try std.testing.expectEqual(tracker_mod.DeltaQuality.sampled, result.delta.quality);
}

test "owned stream accepts typed bound counter sample" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{35} ** 16, .epoch = 4 };
    var initialized = try OwnedCounterStream.init([_]u8{35} ** 16, 305, fixtureContract(), clock);
    const bound = try fixtureBound(fixtureContract(), .{ .measured = 77 }, .exact);
    const sample = BoundCounterSample{ .sequence = 1, .observation = bound };
    try std.testing.expectEqual(
        @as(std.meta.Tag(ObservationResult), .baseline),
        std.meta.activeTag(try initialized.stream.observeSample(initialized.token, sample)),
    );
}

test "bound replay requires complete observation identity" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{41} ** 16, .epoch = 5 };
    var initialized = try OwnedCounterStream.init([_]u8{41} ** 16, 401, fixtureContract(), clock);
    const first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    _ = try initialized.stream.observeBound(initialized.token, 1, first);

    const replay = try initialized.stream.observeBound(initialized.token, 1, first);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .duplicate), std.meta.activeTag(replay));

    var changed_provenance = first;
    changed_provenance.envelope.provenance[0] +%= 1;
    try std.testing.expectError(error.BoundReplayConflict, initialized.stream.observeBound(initialized.token, 1, changed_provenance));
    try std.testing.expectEqual(@as(u64, 1), initialized.stream.tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 100), initialized.stream.tracker.previous);

    var changed_timestamp = first;
    changed_timestamp.envelope.observed_at_ns = 1;
    try std.testing.expectError(error.BoundReplayConflict, initialized.stream.observeBound(initialized.token, 1, changed_timestamp));
    try std.testing.expectEqual(@as(u64, 1), initialized.stream.tracker.last_sequence);

    const changed_value = try fixtureBound(fixtureContract(), .{ .measured = 101 }, .exact);
    try std.testing.expectError(error.SequenceConflict, initialized.stream.observeBound(initialized.token, 1, changed_value));
    try std.testing.expectEqual(@as(u64, 100), initialized.stream.tracker.previous);
}

test "bound replay with a different collection clock is rejected" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{44} ** 16, .epoch = 5 };
    var initialized = try OwnedCounterStream.init([_]u8{44} ** 16, 404, fixtureContract(), clock);
    const first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    _ = try initialized.stream.observeBound(initialized.token, 1, first);
    var changed_clock = first;
    changed_clock.observation_clock.?.epoch += 1;
    try std.testing.expectError(error.BoundReplayConflict, initialized.stream.observeBound(initialized.token, 1, changed_clock));
    try std.testing.expectEqual(@as(u64, 1), initialized.stream.tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 100), initialized.stream.tracker.previous);
}

test "owned stream rejects legacy bound observations without collection clock" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{45} ** 16, .epoch = 5 };
    var initialized = try OwnedCounterStream.init([_]u8{45} ** 16, 405, fixtureContract(), clock);
    const envelope = @import("profile_envelope.zig").Envelope{ .kind = fixtureContract().kind, .unit = fixtureContract().unit, .scope = fixtureContract().scope, .source = fixtureContract().source, .value = .{ .measured = 100 }, .clock_domain = fixtureContract().clock_domain, .observed_at_ns = 0, .window_ns = 10, .quality = .exact, .availability_reason = .none, .provenance = [_]u8{0x77} ** 32 };
    const legacy = try BoundObservation.init(fixtureContract(), envelope, true);
    try std.testing.expectError(error.MissingObservationClock, initialized.stream.observeBound(initialized.token, 1, legacy));
    try std.testing.expect(!initialized.stream.tracker.initialized);
}

test "bound replay after raw ingestion is rejected without identity" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{42} ** 16, .epoch = 5 };
    var initialized = try OwnedCounterStream.init([_]u8{42} ** 16, 402, fixtureContract(), clock);
    _ = try initialized.stream.observe(initialized.token, 1, 100);
    const bound = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    try std.testing.expectError(error.BoundReplayIdentityUnavailable, initialized.stream.observeBound(initialized.token, 1, bound));
    try std.testing.expectEqual(@as(u64, 1), initialized.stream.tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 100), initialized.stream.tracker.previous);

    const next_bound = try fixtureBound(fixtureContract(), .{ .measured = 120 }, .exact);
    _ = try initialized.stream.observeBound(initialized.token, 2, next_bound);
    _ = try initialized.stream.observe(initialized.token, 3, 130);
    const raw_replay = try fixtureBound(fixtureContract(), .{ .measured = 130 }, .exact);
    try std.testing.expectError(error.BoundReplayIdentityUnavailable, initialized.stream.observeBound(initialized.token, 3, raw_replay));
    try std.testing.expectEqual(@as(u64, 3), initialized.stream.tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 130), initialized.stream.tracker.previous);
}

test "bound replay identity survives transfer and clears on release" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{43} ** 16, .epoch = 5 };
    var initialized = try OwnedCounterStream.init([_]u8{43} ** 16, 403, fixtureContract(), clock);
    const bound = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    _ = try initialized.stream.observeBound(initialized.token, 1, bound);
    const ticket = try initialized.stream.beginTransfer(initialized.token, 404);
    const next = try initialized.stream.commitTransfer(ticket);
    const replay = try initialized.stream.observeBound(next, 1, bound);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .duplicate), std.meta.activeTag(replay));

    try initialized.stream.release(next);
    try std.testing.expect(initialized.stream.last_bound_observation == null);
    try std.testing.expect(!initialized.stream.tracker.initialized);
}


test "collection timestamps must be nondecreasing within one clock origin" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA2} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA2} ** 16, 0xA2, fixtureContract(), clock);
    var first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    first.envelope.observed_at_ns = 100;
    _ = try initialized.stream.observeBound(initialized.token, 1, first);

    var equal_time = try fixtureBound(fixtureContract(), .{ .measured = 110 }, .exact);
    equal_time.envelope.observed_at_ns = 100;
    const equal_result = try initialized.stream.observeBound(initialized.token, 2, equal_time);
    try std.testing.expectEqual(@as(u64, 10), equal_result.delta.value);

    var backwards = try fixtureBound(fixtureContract(), .{ .measured = 120 }, .exact);
    backwards.envelope.observed_at_ns = 99;
    try std.testing.expectError(error.ObservationTimestampRegressed, initialized.stream.observeBound(initialized.token, 3, backwards));
    try std.testing.expectEqual(@as(u64, 2), initialized.stream.tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 110), initialized.stream.tracker.previous);
    try std.testing.expectEqual(@as(u64, 100), initialized.stream.lastCollectionInstant().?.timestamp_ns);
}

test "collection clock origin change is rejected atomically" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA3} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA3} ** 16, 0xA3, fixtureContract(), clock);
    var first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    first.envelope.observed_at_ns = 10;
    _ = try initialized.stream.observeBound(initialized.token, 1, first);

    var changed = try fixtureBound(fixtureContract(), .{ .measured = 110 }, .exact);
    changed.envelope.observed_at_ns = 11;
    changed.observation_clock.?.epoch += 1;
    try std.testing.expectError(error.ObservationClockOriginChanged, initialized.stream.observeBound(initialized.token, 2, changed));
    try std.testing.expectEqual(@as(u64, 1), initialized.stream.tracker.last_sequence);
    try std.testing.expectEqual(@as(u64, 100), initialized.stream.tracker.previous);
    try std.testing.expectEqual(@as(u64, 10), initialized.stream.lastCollectionInstant().?.timestamp_ns);
}

test "counter reset discontinuity rebases collection instant without delta" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA6} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA6} ** 16, 0xA6, fixtureContract(), clock);

    var first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    first.envelope.observed_at_ns = 100;
    _ = try initialized.stream.observeBound(initialized.token, 1, first);

    var reset = try fixtureBound(fixtureContract(), .{ .measured = 5 }, .exact);
    reset.envelope.observed_at_ns = 110;
    const discontinuity = try initialized.stream.observeBound(initialized.token, 2, reset);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .counter_discontinuity), std.meta.activeTag(discontinuity));
    try std.testing.expectEqual(@as(u64, 5), initialized.stream.tracker.previous);
    try std.testing.expectEqual(@as(u64, 110), initialized.stream.lastCollectionInstant().?.timestamp_ns);

    var next = try fixtureBound(fixtureContract(), .{ .measured = 9 }, .exact);
    next.envelope.observed_at_ns = 120;
    const delta = try initialized.stream.observeBound(initialized.token, 3, next);
    try std.testing.expectEqual(@as(u64, 4), delta.delta.value);
    try std.testing.expectEqual(@as(u64, 120), initialized.stream.lastCollectionInstant().?.timestamp_ns);
}

test "bound counter delta carries collection window" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA7} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA7} ** 16, 0xA7, fixtureContract(), clock);

    var first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    first.envelope.observed_at_ns = 100;
    _ = try initialized.stream.observeBound(initialized.token, 1, first);

    var second = try fixtureBound(fixtureContract(), .{ .measured = 125 }, .exact);
    second.envelope.observed_at_ns = 125;
    const result = try initialized.stream.observeBound(initialized.token, 2, second);
    try std.testing.expectEqual(
        Window{ .clock = second.observation_clock.?, .start_ns = 100, .end_ns = 125 },
        result.delta.collection_window.?,
    );
    try std.testing.expectEqual(@as(u64, 25), try result.delta.collection_window.?.durationNs());
}

test "realtime collection clock does not produce elapsed delta window" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA9} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA9} ** 16, 0xA9, fixtureContract(), clock);
    const collection_clock = ClockIdentity{ .domain = .realtime, .instance = [_]u8{0xB9} ** 16, .epoch = 2 };

    var first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    first.observation_clock = collection_clock;
    first.envelope.observed_at_ns = 1_000;
    _ = try initialized.stream.observeBound(initialized.token, 1, first);

    var second = try fixtureBound(fixtureContract(), .{ .measured = 125 }, .exact);
    second.observation_clock = collection_clock;
    second.envelope.observed_at_ns = 9_000_000_000;
    const result = try initialized.stream.observeBound(initialized.token, 2, second);

    try std.testing.expectEqual(@as(u64, 25), result.delta.value);
    try std.testing.expect(result.delta.collection_window == null);
}

test "equal collection timestamps yield an explicit empty delta window" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA8} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA8} ** 16, 0xA8, fixtureContract(), clock);
    var first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    first.envelope.observed_at_ns = 100;
    _ = try initialized.stream.observeBound(initialized.token, 1, first);
    var second = try fixtureBound(fixtureContract(), .{ .measured = 110 }, .exact);
    second.envelope.observed_at_ns = 100;
    const result = try initialized.stream.observeBound(initialized.token, 2, second);
    const window = result.delta.collection_window.?;
    try std.testing.expectEqual(window.start_ns, window.end_ns);
    try std.testing.expectEqual(@as(u64, 0), try window.durationNs());
}

test "sequence gap rebases counter and collection time without bridging delta" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA5} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA5} ** 16, 0xA5, fixtureContract(), clock);

    var first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    first.envelope.observed_at_ns = 100;
    const baseline = try initialized.stream.observeBound(initialized.token, 1, first);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .baseline), std.meta.activeTag(baseline));

    var after_gap = try fixtureBound(fixtureContract(), .{ .measured = 500 }, .exact);
    after_gap.envelope.observed_at_ns = 120;
    const lost = try initialized.stream.observeBound(initialized.token, 3, after_gap);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .continuity_lost), std.meta.activeTag(lost));
    try std.testing.expectEqual(@as(u64, 500), initialized.stream.tracker.previous);
    try std.testing.expectEqual(@as(u64, 120), initialized.stream.lastCollectionInstant().?.timestamp_ns);

    var next = try fixtureBound(fixtureContract(), .{ .measured = 515 }, .exact);
    next.envelope.observed_at_ns = 130;
    const delta = try initialized.stream.observeBound(initialized.token, 4, next);
    try std.testing.expectEqual(@as(u64, 15), delta.delta.value);
    try std.testing.expectEqual(@as(u64, 130), initialized.stream.lastCollectionInstant().?.timestamp_ns);
}

test "raw ingestion clears collection-clock continuity" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA4} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA4} ** 16, 0xA4, fixtureContract(), clock);
    var first = try fixtureBound(fixtureContract(), .{ .measured = 100 }, .exact);
    first.envelope.observed_at_ns = 100;
    _ = try initialized.stream.observeBound(initialized.token, 1, first);
    _ = try initialized.stream.observe(initialized.token, 2, 110);
    try std.testing.expect(initialized.stream.lastCollectionInstant() == null);

    var next = try fixtureBound(fixtureContract(), .{ .measured = 120 }, .exact);
    next.envelope.observed_at_ns = 1;
    const result = try initialized.stream.observeBound(initialized.token, 3, next);
    try std.testing.expectEqual(@as(u64, 10), result.delta.value);
    try std.testing.expect(result.delta.collection_window == null);
    try std.testing.expectEqual(@as(u64, 1), initialized.stream.lastCollectionInstant().?.timestamp_ns);
}

test "deterministic bounded stream replay properties" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{0xA1} ** 16, .epoch = 9 };
    var initialized = try OwnedCounterStream.init([_]u8{0xA1} ** 16, 0xA1, fixtureContract(), clock);
    var sequence: u64 = 1;
    while (sequence <= 64) : (sequence += 1) {
        const value = sequence * 10;
        const bound = try fixtureBound(fixtureContract(), .{ .measured = value }, .exact);
        const result = try initialized.stream.observeBound(initialized.token, sequence, bound);
        if (sequence == 1) {
            try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .baseline), std.meta.activeTag(result));
        } else {
            try std.testing.expectEqual(@as(u64, 10), result.delta.value);
        }
        const replay = try initialized.stream.observeBound(initialized.token, sequence, bound);
        try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .duplicate), std.meta.activeTag(replay));

        var conflict = bound;
        conflict.envelope.provenance[0] ^= 0x01;
        try std.testing.expectError(error.BoundReplayConflict, initialized.stream.observeBound(initialized.token, sequence, conflict));
        try std.testing.expectEqual(sequence, initialized.stream.tracker.last_sequence);
        try std.testing.expectEqual(value, initialized.stream.tracker.previous);
    }
}
