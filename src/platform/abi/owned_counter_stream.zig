//! Ownership-gated cumulative counter stream.
//! This wrapper serializes access logically through Lease; callers must still
//! provide external synchronization for concurrent mutation of the wrapper.
const std = @import("std");
const lease_mod = @import("counter_ownership.zig");
const tracker_mod = @import("counter_tracker.zig");
const contract_mod = @import("provider_contract.zig");
const clock_mod = @import("clock_identity.zig");

pub const Token = lease_mod.Token;
pub const TransferTicket = lease_mod.TransferTicket;
pub const ObservationResult = tracker_mod.ObservationResult;
pub const ProviderContract = contract_mod.ProviderContract;
pub const ClockIdentity = clock_mod.ClockIdentity;

pub const StreamError = lease_mod.LeaseError || tracker_mod.TrackerError || error{InvalidContract};

pub const OwnedCounterStream = struct {
    lease: lease_mod.Lease = .{},
    tracker: tracker_mod.CounterTracker = .{},
    contract: ProviderContract,
    clock: ClockIdentity,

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
        return self.tracker.observe(self.contract, self.clock, sequence, value);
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
