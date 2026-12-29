//! Exact rate derivation from identified monotonic collection windows.
//! The rational representation is exact; integer projection is floored and checked.
const std = @import("std");
const clock_mod = @import("clock_identity.zig");

pub const Window = clock_mod.Window;
pub const RateError = error{ UnidentifiedClock, NonMonotonicClock, EmptyWindow, ReversedWindow, Overflow };

pub const Rate = struct {
    amount: u64,
    duration_ns: u64,

    pub fn fromWindow(amount: u64, window: Window) RateError!Rate {
        if (!window.clock.isIdentified()) return error.UnidentifiedClock;
        if (window.clock.domain != .monotonic) return error.NonMonotonicClock;
        const duration = window.durationNs() catch |err| switch (err) {
            error.UnidentifiedClock => return error.UnidentifiedClock,
            error.ReversedWindow => return error.ReversedWindow,
        };
        if (duration == 0) return error.EmptyWindow;
        return .{ .amount = amount, .duration_ns = duration };
    }

    /// Integer units per second, rounded down. The rational fields remain exact.
    pub fn floorPerSecond(self: Rate) RateError!u64 {
        // Rate is a public value type; callers can construct it without
        // fromWindow, so defend the divisor at the projection boundary too.
        if (self.duration_ns == 0) return error.EmptyWindow;
        const scaled = @as(u128, self.amount) * std.time.ns_per_s;
        const quotient = scaled / self.duration_ns;
        if (quotient > std.math.maxInt(u64)) return error.Overflow;
        return @intCast(quotient);
    }
};

test "rate preserves exact rational and floors per second explicitly" {
    const clock = clock_mod.ClockIdentity{ .domain = .monotonic, .instance = [_]u8{1} ** 16, .epoch = 7 };
    const rate = try Rate.fromWindow(3, .{ .clock = clock, .start_ns = 100, .end_ns = 2_000_000_100 });
    try std.testing.expectEqual(@as(u64, 3), rate.amount);
    try std.testing.expectEqual(@as(u64, 2_000_000_000), rate.duration_ns);
    try std.testing.expectEqual(@as(u64, 1), try rate.floorPerSecond());
}

test "rate rejects zero duration" {
    const clock = clock_mod.ClockIdentity{ .domain = .monotonic, .instance = [_]u8{2} ** 16, .epoch = 7 };
    try std.testing.expectError(error.EmptyWindow, Rate.fromWindow(1, .{ .clock = clock, .start_ns = 10, .end_ns = 10 }));
}

test "rate rejects reversed and unidentified windows" {
    const clock = clock_mod.ClockIdentity{ .domain = .monotonic, .instance = [_]u8{3} ** 16, .epoch = 7 };
    try std.testing.expectError(error.ReversedWindow, Rate.fromWindow(1, .{ .clock = clock, .start_ns = 11, .end_ns = 10 }));
    const unknown = clock_mod.ClockIdentity{ .domain = .unavailable, .instance = [_]u8{0} ** 16, .epoch = 0 };
    try std.testing.expectError(error.UnidentifiedClock, Rate.fromWindow(1, .{ .clock = unknown, .start_ns = 1, .end_ns = 2 }));
}

test "rate rejects realtime and CPU clocks even when identified" {
    const domains = [_]clock_mod.ClockDomain{ .realtime, .process_cpu, .thread_cpu, .device };
    for (domains, 0..) |domain, i| {
        const clock = clock_mod.ClockIdentity{ .domain = domain, .instance = [_]u8{@intCast(i + 1)} ** 16, .epoch = 7 };
        try std.testing.expectError(error.NonMonotonicClock, Rate.fromWindow(1, .{ .clock = clock, .start_ns = 1, .end_ns = 2 }));
    }
}

test "rate projection rejects manually constructed zero duration" {
    const rate = Rate{ .amount = 7, .duration_ns = 0 };
    try std.testing.expectError(error.EmptyWindow, rate.floorPerSecond());
}

test "rate projection rejects u64 overflow" {
    const rate = Rate{ .amount = std.math.maxInt(u64), .duration_ns = 1 };
    try std.testing.expectError(error.Overflow, rate.floorPerSecond());
}