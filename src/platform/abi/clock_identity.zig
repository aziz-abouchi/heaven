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
        return self.domain != .unavailable;
    }

    pub fn sameOrigin(a: ClockIdentity, b: ClockIdentity) bool {
        return a.isIdentified() and b.isIdentified() and
            a.domain == b.domain and a.epoch == b.epoch and
            std.mem.eql(u8, &a.instance, &b.instance);
    }
};

pub const WindowError = error{ ReversedWindow };

/// Half-open interval [start_ns, end_ns) in one identified clock origin.
/// Zero-length windows are valid but contain no elapsed time.
pub const Window = struct {
    clock: ClockIdentity,
    start_ns: u64,
    end_ns: u64,

    pub fn validate(self: Window) WindowError!void {
        if (self.end_ns < self.start_ns) return error.ReversedWindow;
    }

    pub fn durationNs(self: Window) WindowError!u64 {
        try self.validate();
        return self.end_ns - self.start_ns;
    }

    /// Returns null unless both windows share an exact clock origin.
    pub fn compareStart(a: Window, b: Window) ?std.math.Order {
        if (!a.clock.sameOrigin(b.clock)) return null;
        return std.math.order(a.start_ns, b.start_ns);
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
    try std.testing.expect(Window.compareStart(a, b) == null);
}

test "unavailable clock domain never establishes a comparable origin" {
    const unknown = ClockIdentity{ .domain = .unavailable, .instance = [_]u8{0} ** 16, .epoch = 0 };
    try std.testing.expect(!unknown.isIdentified());
    try std.testing.expect(!unknown.sameOrigin(unknown));
}
