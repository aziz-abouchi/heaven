//! Bounded single-writer lease state machine for metric streams.
//! Callers must externally serialize mutations; this module is not a lock.
const std = @import("std");

pub const Token = struct {
    stream_id: [16]u8,
    owner_id: u64,
    generation: u64,
};

pub const TransferTicket = struct {
    stream_id: [16]u8,
    from_owner: u64,
    to_owner: u64,
    generation: u64,
    transfer_id: u64,
};

pub const LeaseError = error{
    AlreadyOwned,
    NotOwned,
    StaleToken,
    TransferPending,
    InvalidTransfer,
    GenerationExhausted,
    TransferIdExhausted,
    StreamMismatch,
    MissingIdentity,
};

pub const Lease = struct {
    initialized: bool = false,
    stream_id: [16]u8 = [_]u8{0} ** 16,
    owner_id: u64 = 0,
    generation: u64 = 0,
    transfer_pending: bool = false,
    transfer_to: u64 = 0,
    transfer_serial: u64 = 0,
    active_transfer_id: u64 = 0,

    /// Claim an unowned lease. Generation is never reset on release.
    pub fn claim(self: *Lease, stream_id: [16]u8, owner_id: u64) LeaseError!Token {
        if (self.initialized) return error.AlreadyOwned;
        if (allZero(&stream_id) or owner_id == 0) return error.MissingIdentity;
        if (self.generation == std.math.maxInt(u64)) return error.GenerationExhausted;
        self.generation += 1;
        self.initialized = true;
        self.stream_id = stream_id;
        self.owner_id = owner_id;
        self.transfer_pending = false;
        self.transfer_to = 0;
        self.active_transfer_id = 0;
        return self.makeToken();
    }

    /// Validate the unique current writer. Pending transfer freezes the old owner.
    pub fn validate(self: *const Lease, token: Token) LeaseError!void {
        if (!self.initialized) return error.NotOwned;
        if (self.transfer_pending) return error.TransferPending;
        if (!std.mem.eql(u8, &self.stream_id, &token.stream_id)) return error.StreamMismatch;
        if (self.owner_id != token.owner_id or self.generation != token.generation)
            return error.StaleToken;
    }

    /// Freeze the current owner and create a one-shot transfer ticket.
    pub fn beginTransfer(self: *Lease, token: Token, next_owner: u64) LeaseError!TransferTicket {
        try self.validate(token);
        if (next_owner == 0) return error.MissingIdentity;
        if (next_owner == self.owner_id) return error.InvalidTransfer;
        // Reserve the generation increment before freezing the current owner.
        if (self.generation == std.math.maxInt(u64)) return error.GenerationExhausted;
        if (self.transfer_serial == std.math.maxInt(u64)) return error.TransferIdExhausted;
        self.transfer_serial += 1;
        self.active_transfer_id = self.transfer_serial;
        self.transfer_pending = true;
        self.transfer_to = next_owner;
        return .{
            .stream_id = self.stream_id,
            .from_owner = self.owner_id,
            .to_owner = next_owner,
            .generation = self.generation,
            .transfer_id = self.active_transfer_id,
        };
    }

    /// Commit the exact pending ticket and issue a new generation token.
    pub fn commitTransfer(self: *Lease, ticket: TransferTicket) LeaseError!Token {
        try self.validateTicket(ticket);
        if (self.generation == std.math.maxInt(u64)) return error.GenerationExhausted;
        self.generation += 1;
        self.owner_id = ticket.to_owner;
        self.transfer_pending = false;
        self.transfer_to = 0;
        self.active_transfer_id = 0;
        return self.makeToken();
    }

    /// Abort a pending transfer. The original token becomes valid again.
    pub fn cancelTransfer(self: *Lease, ticket: TransferTicket) LeaseError!Token {
        try self.validateTicket(ticket);
        self.transfer_pending = false;
        self.transfer_to = 0;
        self.active_transfer_id = 0;
        return self.makeToken();
    }

    /// Release ownership and advance generation to invalidate all old tokens.
    pub fn release(self: *Lease, token: Token) LeaseError!void {
        try self.validate(token);
        if (self.generation == std.math.maxInt(u64)) return error.GenerationExhausted;
        self.generation += 1;
        self.initialized = false;
        self.owner_id = 0;
        self.transfer_pending = false;
        self.transfer_to = 0;
        self.active_transfer_id = 0;
    }

    fn validateTicket(self: *const Lease, ticket: TransferTicket) LeaseError!void {
        if (!self.initialized or !self.transfer_pending) return error.InvalidTransfer;
        if (!std.mem.eql(u8, &self.stream_id, &ticket.stream_id)) return error.StreamMismatch;
        if (self.owner_id != ticket.from_owner or self.transfer_to != ticket.to_owner or self.generation != ticket.generation or self.active_transfer_id != ticket.transfer_id)
            return error.InvalidTransfer;
    }

    fn allZero(bytes: []const u8) bool {
        for (bytes) |byte| {
            if (byte != 0) return false;
        }
        return true;
    }

    fn makeToken(self: *const Lease) Token {
        return .{ .stream_id = self.stream_id, .owner_id = self.owner_id, .generation = self.generation };
    }
};

test "lease rejects zero stream and owner identities" {
    var lease = Lease{};
    try std.testing.expectError(error.MissingIdentity, lease.claim([_]u8{0} ** 16, 1));
    try std.testing.expectError(error.MissingIdentity, lease.claim([_]u8{1} ** 16, 0));
}

test "transfer rejects a zero destination owner" {
    var lease = Lease{};
    const token = try lease.claim([_]u8{10} ** 16, 100);
    try std.testing.expectError(error.MissingIdentity, lease.beginTransfer(token, 0));
    try std.testing.expect(!lease.transfer_pending);
}

test "transfer identifier exhaustion leaves the lease writable" {
    var lease = Lease{};
    const token = try lease.claim([_]u8{11} ** 16, 110);
    lease.transfer_serial = std.math.maxInt(u64);
    try std.testing.expectError(error.TransferIdExhausted, lease.beginTransfer(token, 111));
    try lease.validate(token);
    try std.testing.expect(!lease.transfer_pending);
}

test "lease permits one owner and rejects duplicate claims" {
    var lease = Lease{};
    const stream = [_]u8{1} ** 16;
    const token = try lease.claim(stream, 10);
    try lease.validate(token);
    try std.testing.expectError(error.AlreadyOwned, lease.claim(stream, 11));
}

test "transfer freezes old owner and invalidates stale token" {
    var lease = Lease{};
    const token = try lease.claim([_]u8{2} ** 16, 20);
    const ticket = try lease.beginTransfer(token, 21);
    try std.testing.expectError(error.TransferPending, lease.validate(token));
    const next = try lease.commitTransfer(ticket);
    try lease.validate(next);
    try std.testing.expectError(error.StaleToken, lease.validate(token));
}

test "cancel transfer restores original owner token" {
    var lease = Lease{};
    const token = try lease.claim([_]u8{3} ** 16, 30);
    const ticket = try lease.beginTransfer(token, 31);
    const restored = try lease.cancelTransfer(ticket);
    try std.testing.expectEqual(token.generation, restored.generation);
    try lease.validate(token);
}

test "release and reclaim advance generation against replay" {
    var lease = Lease{};
    const stream = [_]u8{4} ** 16;
    const old = try lease.claim(stream, 40);
    try lease.release(old);
    const current = try lease.claim(stream, 40);
    try std.testing.expect(current.generation > old.generation);
    try std.testing.expectError(error.StaleToken, lease.validate(old));
}

test "transfer ticket is one-shot and cannot target another stream or owner" {
    var lease = Lease{};
    const token = try lease.claim([_]u8{5} ** 16, 50);
    const ticket = try lease.beginTransfer(token, 51);
    var altered = ticket;
    altered.to_owner = 52;
    try std.testing.expectError(error.InvalidTransfer, lease.commitTransfer(altered));
    _ = try lease.commitTransfer(ticket);
    try std.testing.expectError(error.InvalidTransfer, lease.commitTransfer(ticket));
}

test "cancelled transfer ticket cannot replay into a later transfer" {
    var lease = Lease{};
    const token = try lease.claim([_]u8{8} ** 16, 80);
    const first = try lease.beginTransfer(token, 81);
    _ = try lease.cancelTransfer(first);
    const second = try lease.beginTransfer(token, 81);
    try std.testing.expectError(error.InvalidTransfer, lease.commitTransfer(first));
    _ = try lease.commitTransfer(second);
}

test "generation exhaustion cannot leave a transfer permanently pending" {
    var lease = Lease{};
    var token = try lease.claim([_]u8{9} ** 16, 90);
    lease.generation = std.math.maxInt(u64);
    token.generation = std.math.maxInt(u64);
    try std.testing.expectError(error.GenerationExhausted, lease.beginTransfer(token, 91));
    try std.testing.expect(!lease.transfer_pending);
}

test "generation exhaustion fails closed" {
    var lease = Lease{ .generation = std.math.maxInt(u64) };
    try std.testing.expectError(error.GenerationExhausted, lease.claim([_]u8{6} ** 16, 60));
}

test "stream mismatch cannot validate a token" {
    var lease = Lease{};
    const token = try lease.claim([_]u8{7} ** 16, 70);
    var altered = token;
    altered.stream_id[0] = 8;
    try std.testing.expectError(error.StreamMismatch, lease.validate(altered));
}
