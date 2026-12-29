//! Opaque, caller-storage-backed API for owned counter streams.
//! This hides mutable stream internals from ordinary typed callers and performs
//! no allocation. It is not a security boundary against unsafe pointer casts.
const std = @import("std");
const stream_mod = @import("owned_counter_stream.zig");

const MAGIC: u64 = 0x4845_4156_454E_5354;

const State = struct {
    magic: u64,
    stream: stream_mod.OwnedCounterStream,
};

pub const STORAGE_SIZE: usize = @sizeOf(State);
pub const STORAGE_ALIGNMENT: usize = @alignOf(State);

pub const Token = stream_mod.Token;
pub const TransferTicket = stream_mod.TransferTicket;
pub const BoundCounterSample = stream_mod.BoundCounterSample;
pub const ObservationResult = stream_mod.ObservationResult;
pub const ProviderContract = stream_mod.ProviderContract;
pub const ClockIdentity = stream_mod.ClockIdentity;

pub const HandleError = stream_mod.StreamError || error{
    StorageTooSmall,
    StorageMisaligned,
    InvalidHandle,
    LeaseNotActive,
    LeaseStillActive,
};

/// Opaque handle. The caller owns the backing storage for the full handle
/// lifetime and must not copy, move, overlap, or free it while the handle lives.
pub const OwnedCounterStreamHandle = opaque {
    /// Initializes exactly one handle in caller-owned storage.
    /// Precondition: this storage does not currently contain a live handle.
    pub fn init(
        storage: []u8,
        stream_id: [16]u8,
        owner_id: u64,
        contract: ProviderContract,
        clock: ClockIdentity,
    ) HandleError!struct { handle: *OwnedCounterStreamHandle, token: Token } {
        if (storage.len < STORAGE_SIZE) return error.StorageTooSmall;
        if (@intFromPtr(storage.ptr) % STORAGE_ALIGNMENT != 0) return error.StorageMisaligned;

        const initialized = try stream_mod.OwnedCounterStream.init(stream_id, owner_id, contract, clock);
        const state: *State = @ptrCast(@alignCast(storage.ptr));
        state.* = .{
            .magic = MAGIC,
            .stream = initialized.stream,
        };
        return .{ .handle = @ptrCast(state), .token = initialized.token };
    }

    fn getState(self: *OwnedCounterStreamHandle) HandleError!*State {
        const state: *State = @ptrCast(@alignCast(self));
        if (state.magic != MAGIC) return error.InvalidHandle;
        return state;
    }

    pub fn observeSample(
        self: *OwnedCounterStreamHandle,
        token: Token,
        sample: BoundCounterSample,
    ) HandleError!ObservationResult {
        const state = try self.getState();
        return state.stream.observeSample(token, sample);
    }

    pub fn observeBound(
        self: *OwnedCounterStreamHandle,
        token: Token,
        sequence: u64,
        observation: stream_mod.BoundObservation,
    ) HandleError!ObservationResult {
        const state = try self.getState();
        return state.stream.observeBound(token, sequence, observation);
    }

    pub fn beginTransfer(
        self: *OwnedCounterStreamHandle,
        token: Token,
        next_owner: u64,
    ) HandleError!TransferTicket {
        const state = try self.getState();
        return state.stream.beginTransfer(token, next_owner);
    }

    pub fn commitTransfer(
        self: *OwnedCounterStreamHandle,
        ticket: TransferTicket,
    ) HandleError!Token {
        const state = try self.getState();
        return state.stream.commitTransfer(ticket);
    }

    pub fn cancelTransfer(
        self: *OwnedCounterStreamHandle,
        ticket: TransferTicket,
    ) HandleError!Token {
        const state = try self.getState();
        return state.stream.cancelTransfer(ticket);
    }

    pub fn release(self: *OwnedCounterStreamHandle, token: Token) HandleError!void {
        const state = try self.getState();
        try state.stream.release(token);
    }

    /// Releases an active lease with its current token, then invalidates the
    /// handle. A failed release leaves the handle live and retryable.
    pub fn destroy(self: *OwnedCounterStreamHandle, token: Token) HandleError!void {
        const state = try self.getState();
        if (!state.stream.lease.initialized) return error.LeaseNotActive;
        try state.stream.release(token);
        state.magic = 0;
    }

    /// Ends the storage lifetime after the caller has explicitly released the
    /// lease. No token is accepted here: a stale token cannot authorize destroy.
    pub fn destroyReleased(self: *OwnedCounterStreamHandle) HandleError!void {
        const state = try self.getState();
        if (state.stream.lease.transfer_pending) return error.TransferPending;
        if (state.stream.lease.initialized) return error.LeaseStillActive;
        state.magic = 0;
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

test "opaque handle uses caller storage without hidden allocation" {
    var storage: [STORAGE_SIZE]u8 align(STORAGE_ALIGNMENT) = undefined;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{1} ** 16, .epoch = 1 };
    const initialized = try OwnedCounterStreamHandle.init(storage[0..], [_]u8{7} ** 16, 7, fixtureContract(), clock);
    try std.testing.expectError(error.LeaseStillActive, initialized.handle.destroyReleased());
    var stale = initialized.token;
    stale.owner_id = 70;
    try std.testing.expectError(error.StaleToken, initialized.handle.destroy(stale));
    const bound = try stream_mod.BoundObservation.initAt(
        fixtureContract(),
        .{
            .kind = .instructions,
            .unit = .count,
            .scope = .process,
            .source = .profiler,
            .value = .{ .measured = 100 },
            .clock_domain = .process_cpu,
            .observed_at_ns = 0,
            .window_ns = 0,
            .quality = .exact,
            .availability_reason = .none,
            .provenance = [_]u8{9} ** 32,
        },
        .{ .domain = .monotonic, .instance = [_]u8{2} ** 16, .epoch = 1 },
    );
    const result = try initialized.handle.observeBound(initialized.token, 1, bound);
    try std.testing.expectEqual(@as(std.meta.Tag(ObservationResult), .baseline), std.meta.activeTag(result));
    try initialized.handle.destroy(initialized.token);
    try std.testing.expectError(error.InvalidHandle, initialized.handle.destroy(initialized.token));
}

test "opaque handle cannot destroy while transfer is pending" {
    var storage: [STORAGE_SIZE]u8 align(STORAGE_ALIGNMENT) = undefined;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{34} ** 16, .epoch = 1 };
    const initialized = try OwnedCounterStreamHandle.init(storage[0..], [_]u8{12} ** 16, 12, fixtureContract(), clock);
    _ = try initialized.handle.beginTransfer(initialized.token, 13);
    try std.testing.expectError(error.TransferPending, initialized.handle.destroy(initialized.token));
    try std.testing.expectError(error.TransferPending, initialized.handle.destroyReleased());
}

test "opaque handle transfer preserves lease checks" {
    var storage: [STORAGE_SIZE]u8 align(STORAGE_ALIGNMENT) = undefined;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{6} ** 16, .epoch = 1 };
    const initialized = try OwnedCounterStreamHandle.init(storage[0..], [_]u8{11} ** 16, 11, fixtureContract(), clock);
    const ticket = try initialized.handle.beginTransfer(initialized.token, 12);
    try std.testing.expectError(error.TransferPending, initialized.handle.beginTransfer(initialized.token, 13));
    const next = try initialized.handle.commitTransfer(ticket);
    try std.testing.expectError(error.StaleToken, initialized.handle.beginTransfer(initialized.token, 13));
    try initialized.handle.destroy(next);
}

test "opaque handle can be destroyed after explicit release" {
    var storage: [STORAGE_SIZE]u8 align(STORAGE_ALIGNMENT) = undefined;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{5} ** 16, .epoch = 1 };
    const initialized = try OwnedCounterStreamHandle.init(storage[0..], [_]u8{10} ** 16, 10, fixtureContract(), clock);
    try initialized.handle.release(initialized.token);
    try std.testing.expectError(error.LeaseNotActive, initialized.handle.destroy(initialized.token));
    try initialized.handle.destroyReleased();
    try std.testing.expectError(error.InvalidHandle, initialized.handle.release(initialized.token));
}

test "opaque handle rejects undersized storage before writing" {
    var storage: [STORAGE_SIZE - 1]u8 align(STORAGE_ALIGNMENT) = [_]u8{0xAA} ** (STORAGE_SIZE - 1);
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{3} ** 16, .epoch = 1 };
    try std.testing.expectError(
        error.StorageTooSmall,
        OwnedCounterStreamHandle.init(storage[0..], [_]u8{8} ** 16, 8, fixtureContract(), clock),
    );
    for (storage) |byte| try std.testing.expectEqual(@as(u8, 0xAA), byte);
}

test "opaque handle rejects misaligned storage before writing" {
    if (STORAGE_ALIGNMENT <= 1) return error.SkipZigTest;
    var storage: [STORAGE_SIZE + STORAGE_ALIGNMENT]u8 align(1) = [_]u8{0xBB} ** (STORAGE_SIZE + STORAGE_ALIGNMENT);
    const base = @intFromPtr(&storage);
    const offset: usize = if (base % STORAGE_ALIGNMENT == 0) 1 else 0;
    try std.testing.expect(base + offset < base + STORAGE_ALIGNMENT);
    const before = storage;
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{4} ** 16, .epoch = 1 };
    try std.testing.expectError(
        error.StorageMisaligned,
        OwnedCounterStreamHandle.init(storage[offset..], [_]u8{9} ** 16, 9, fixtureContract(), clock),
    );
    try std.testing.expectEqualSlices(u8, &before, &storage);
}
