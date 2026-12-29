//! Clock-origin identity and bounded temporal windows.
//!
//! This module is an additive contract. It does not reinterpret HVP2 v2
//! timestamps and is not serialized by the v2 codec.
const std = @import("std");
const envelope_mod = @import("profile_envelope.zig");

pub const ClockDomain = envelope_mod.ClockDomain;

/// Identifies one clock instance within one boot/session epoch.
/// A domain tag alone is never sufficient to establish a common origin.
pub const ClockIdentity = struct {
    domain: ClockDomain,
    instance: [16]u8,
    epoch: u64,

    pub fn isIdentified(self: ClockIdentity) bool {
        if (self.domain == .unavailable) return false;
        for (self.instance) |byte| {
            if (byte != 0) return true;
        }
        return false;
    }

    pub fn sameOrigin(a: ClockIdentity, b: ClockIdentity) bool {
        return a.isIdentified() and b.isIdentified() and
            a.domain == b.domain and a.epoch == b.epoch and
            std.mem.eql(u8, &a.instance, &b.instance);
    }
};

pub const WindowError = error{
    ReversedWindow,
    UnidentifiedClock,
};

/// An instant is meaningful only together with the identity of the clock
/// that produced its timestamp. This clock need not be the metric's clock.
pub const Instant = struct {
    clock: ClockIdentity,
    timestamp_ns: u64,

    pub fn validate(self: Instant) WindowError!void {
        if (!self.clock.isIdentified()) return error.UnidentifiedClock;
    }

    /// Returns null when instants come from distinct clock origins.
    pub fn compare(a: Instant, b: Instant) WindowError!?std.math.Order {
        try a.validate();
        try b.validate();
        if (!a.clock.sameOrigin(b.clock)) return null;
        return std.math.order(a.timestamp_ns, b.timestamp_ns);
    }
};

/// Half-open interval [start_ns, end_ns) in one identified clock origin.
/// Zero-length windows are valid but contain no elapsed time.
pub const Window = struct {
    clock: ClockIdentity,
    start_ns: u64,
    end_ns: u64,

    pub fn validate(self: Window) WindowError!void {
        if (!self.clock.isIdentified()) return error.UnidentifiedClock;
        if (self.end_ns < self.start_ns) return error.ReversedWindow;
    }

    pub fn durationNs(self: Window) WindowError!u64 {
        try self.validate();
        return self.end_ns - self.start_ns;
    }

    /// Returns null for distinct origins. Invalid or unidentified windows
    /// return an error rather than yielding a misleading ordering.
    pub fn compareStart(a: Window, b: Window) WindowError!?std.math.Order {
        try a.validate();
        try b.validate();
        if (!a.clock.sameOrigin(b.clock)) return null;
        return std.math.order(a.start_ns, b.start_ns);
    }

    /// Returns null for distinct origins. Half-open adjacent or empty
    /// windows do not overlap. Both operands are validated first.
    pub fn overlaps(a: Window, b: Window) WindowError!?bool {
        try a.validate();
        try b.validate();
        if (!a.clock.sameOrigin(b.clock)) return null;
        return a.start_ns < b.end_ns and b.start_ns < a.end_ns;
    }

    /// Returns the non-empty intersection for compatible clock origins.
    /// null means either distinct origins or an empty intersection; callers
    /// can use compareStart/sameOrigin when that distinction is required.
    pub fn intersection(a: Window, b: Window) WindowError!?Window {
        try a.validate();
        try b.validate();
        if (!a.clock.sameOrigin(b.clock)) return null;
        const start_ns = @max(a.start_ns, b.start_ns);
        const end_ns = @min(a.end_ns, b.end_ns);
        if (end_ns <= start_ns) return null;
        return .{ .clock = a.clock, .start_ns = start_ns, .end_ns = end_ns };
    }
};

test "clock identity requires domain instance and epoch equality" {
    const a = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{1} ** 16, .epoch = 4 };
    try std.testing.expect(a.sameOrigin(a));
    var other = a;
    other.epoch += 1;
    try std.testing.expect(!a.sameOrigin(other));
    other = a;
    other.instance[0] = 2;
    try std.testing.expect(!a.sameOrigin(other));
    other = a;
    other.domain = .realtime;
    try std.testing.expect(!a.sameOrigin(other));
}

test "window duration is checked and zero length is explicit" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{7} ** 16, .epoch = 9 };
    const window = Window{ .clock = clock, .start_ns = 12, .end_ns = 20 };
    try std.testing.expectEqual(@as(u64, 8), try window.durationNs());
    const empty = Window{ .clock = clock, .start_ns = 20, .end_ns = 20 };
    try std.testing.expectEqual(@as(u64, 0), try empty.durationNs());
    const reversed = Window{ .clock = clock, .start_ns = 21, .end_ns = 20 };
    try std.testing.expectError(error.ReversedWindow, reversed.durationNs());
}

test "window comparison refuses different clock origins" {
    const a_clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{1} ** 16, .epoch = 1 };
    var b_clock = a_clock;
    b_clock.epoch = 2;
    const a = Window{ .clock = a_clock, .start_ns = 10, .end_ns = 20 };
    const b = Window{ .clock = b_clock, .start_ns = 1, .end_ns = 2 };
    try std.testing.expect((try Window.compareStart(a, b)) == null);
}

test "window comparison rejects malformed windows before ordering" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{3} ** 16, .epoch = 2 };
    const valid = Window{ .clock = clock, .start_ns = 10, .end_ns = 20 };
    const reversed = Window{ .clock = clock, .start_ns = 30, .end_ns = 20 };
    try std.testing.expectError(error.ReversedWindow, Window.compareStart(reversed, valid));
    try std.testing.expectError(error.ReversedWindow, Window.compareStart(valid, reversed));
}

test "unidentified clock windows cannot produce durations or ordering" {
    const unknown = ClockIdentity{ .domain = .unavailable, .instance = [_]u8{0} ** 16, .epoch = 0 };
    try std.testing.expect(!unknown.isIdentified());
    try std.testing.expect(!unknown.sameOrigin(unknown));
    const window = Window{ .clock = unknown, .start_ns = 1, .end_ns = 2 };
    try std.testing.expectError(error.UnidentifiedClock, window.durationNs());
    try std.testing.expectError(error.UnidentifiedClock, Window.compareStart(window, window));
}

test "window overlap respects half-open boundaries and empty windows" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{4} ** 16, .epoch = 3 };
    const left = Window{ .clock = clock, .start_ns = 0, .end_ns = 10 };
    const adjacent = Window{ .clock = clock, .start_ns = 10, .end_ns = 20 };
    const nested = Window{ .clock = clock, .start_ns = 2, .end_ns = 8 };
    const empty = Window{ .clock = clock, .start_ns = 10, .end_ns = 10 };
    try std.testing.expect((try Window.overlaps(left, adjacent)) == false);
    try std.testing.expect((try Window.overlaps(left, nested)) == true);
    try std.testing.expect((try Window.overlaps(left, empty)) == false);
    try std.testing.expect((try Window.overlaps(empty, empty)) == false);
}

test "window overlap refuses distinct origins and malformed windows" {
    const a_clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{5} ** 16, .epoch = 3 };
    var b_clock = a_clock;
    b_clock.epoch += 1;
    const a = Window{ .clock = a_clock, .start_ns = 0, .end_ns = 10 };
    const b = Window{ .clock = b_clock, .start_ns = 2, .end_ns = 8 };
    try std.testing.expect((try Window.overlaps(a, b)) == null);
    const reversed = Window{ .clock = a_clock, .start_ns = 9, .end_ns = 8 };
    try std.testing.expectError(error.ReversedWindow, Window.overlaps(a, reversed));
}

test "window intersection returns only non-empty common interval" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{6} ** 16, .epoch = 5 };
    const a = Window{ .clock = clock, .start_ns = 0, .end_ns = 10 };
    const b = Window{ .clock = clock, .start_ns = 4, .end_ns = 14 };
    const common = (try Window.intersection(a, b)).?;
    try std.testing.expectEqual(@as(u64, 4), common.start_ns);
    try std.testing.expectEqual(@as(u64, 10), common.end_ns);
    try std.testing.expectEqual(@as(u64, 6), try common.durationNs());
}

test "window intersection is empty for adjacency and distinct origins" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{8} ** 16, .epoch = 5 };
    const a = Window{ .clock = clock, .start_ns = 0, .end_ns = 10 };
    const adjacent = Window{ .clock = clock, .start_ns = 10, .end_ns = 20 };
    try std.testing.expect((try Window.intersection(a, adjacent)) == null);
    var other_clock = clock;
    other_clock.epoch += 1;
    const other = Window{ .clock = other_clock, .start_ns = 2, .end_ns = 8 };
    try std.testing.expect((try Window.intersection(a, other)) == null);
}

test "window intersection validates both operands" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{9} ** 16, .epoch = 5 };
    const valid = Window{ .clock = clock, .start_ns = 0, .end_ns = 10 };
    const reversed = Window{ .clock = clock, .start_ns = 11, .end_ns = 10 };
    try std.testing.expectError(error.ReversedWindow, Window.intersection(valid, reversed));
}

test "window comparison orders starts only for identical clock origin" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{10} ** 16, .epoch = 7 };
    const earlier = Window{ .clock = clock, .start_ns = 1, .end_ns = 5 };
    const same = Window{ .clock = clock, .start_ns = 1, .end_ns = 9 };
    const later = Window{ .clock = clock, .start_ns = 2, .end_ns = 8 };
    try std.testing.expectEqual(std.math.Order.eq, (try Window.compareStart(earlier, same)).?);
    try std.testing.expectEqual(std.math.Order.lt, (try Window.compareStart(earlier, later)).?);
    try std.testing.expectEqual(std.math.Order.gt, (try Window.compareStart(later, earlier)).?);
}

test "window comparison refuses different clock instances and domains" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{11} ** 16, .epoch = 7 };
    const a = Window{ .clock = clock, .start_ns = 1, .end_ns = 5 };
    var other_instance = clock;
    other_instance.instance[0] = 12;
    const b = Window{ .clock = other_instance, .start_ns = 2, .end_ns = 6 };
    try std.testing.expect((try Window.compareStart(a, b)) == null);
    var other_domain = clock;
    other_domain.domain = .realtime;
    const c = Window{ .clock = other_domain, .start_ns = 2, .end_ns = 6 };
    try std.testing.expect((try Window.compareStart(a, c)) == null);
}


test "clock-qualified instants require an identified origin" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{9} ** 16, .epoch = 4 };
    const a = Instant{ .clock = clock, .timestamp_ns = 0 };
    try a.validate();
    const b = Instant{ .clock = clock, .timestamp_ns = 5 };
    try std.testing.expectEqual(std.math.Order.lt, (try Instant.compare(a, b)).?);
    var other = clock;
    other.epoch += 1;
    try std.testing.expect((try Instant.compare(a, .{ .clock = other, .timestamp_ns = 1 })) == null);
    const unknown = Instant{ .clock = .{ .domain = .unavailable, .instance = [_]u8{0} ** 16, .epoch = 0 }, .timestamp_ns = 0 };
    try std.testing.expectError(error.UnidentifiedClock, unknown.validate());
}


test "clock identity rejects an all-zero instance sentinel" {
    const invalid = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{0} ** 16, .epoch = 1 };
    try std.testing.expect(!invalid.isIdentified());
    try std.testing.expectError(error.UnidentifiedClock, (Instant{ .clock = invalid, .timestamp_ns = 0 }).validate());
}
