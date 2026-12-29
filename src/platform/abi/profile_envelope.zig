//! Versioned per-metric evidence envelope. HVP1 Profile serialization remains unchanged.
const std = @import("std");
const precision_mod = @import("precision.zig");
pub const Metric = precision_mod.Metric;
pub const Precision = precision_mod.Precision;
pub const CURRENT_VERSION: u16 = 2;

pub const Kind = enum(u8) { wall_time, cpu_time, rss, peak_rss, energy, instructions, allocations, network_bytes, temperature, frequency };
pub const Unit = enum(u8) { nanoseconds, bytes, picojoules, count, millidegrees_celsius, hertz };
pub const Scope = enum(u8) { task, actor, process, runtime, node, device, hardware_domain };
pub const Source = enum(u8) { engine_counter, profiler, operating_system, hardware_counter, remote_agent, deterministic_test };
pub const ClockDomain = enum(u8) { monotonic, realtime, process_cpu, thread_cpu, device, unavailable };
pub const Quality = enum(u8) { exact, sampled, estimated, partial };
pub const AvailabilityReason = enum(u8) { none, unsupported, permission_denied, stale, provider_failed, malformed, not_attributable, not_collected };

pub const Envelope = struct {
    version: u16 = CURRENT_VERSION,
    kind: Kind,
    unit: Unit,
    scope: Scope,
    source: Source,
    value: Metric(u64) = .unavailable,
    method_id: u32 = 0,
    clock_domain: ClockDomain = .unavailable,
    observed_at_ns: u64 = 0,
    window_ns: u64 = 0,
    quality: Quality = .partial,
    availability_reason: AvailabilityReason = .not_collected,
    provenance: [32]u8 = [_]u8{0} ** 32,

    pub fn validate(self: Envelope) ValidationError!void {
        if (self.version != CURRENT_VERSION) return error.UnsupportedVersion;
        if (!unitMatches(self.kind, self.unit)) return error.UnitMismatch;
        if (self.value.isAvailable()) {
            if (self.availability_reason != .none) return error.AvailabilityConflict;
            if (self.clock_domain == .unavailable and self.kind != .rss and self.kind != .peak_rss and self.kind != .allocations and self.kind != .instructions) return error.ClockUnavailable;
        } else if (self.availability_reason == .none) return error.MissingAvailabilityReason;
        if (self.quality == .exact and self.value.precision() != .measured) return error.QualityPrecisionMismatch;
        if (self.quality == .estimated and self.value.precision() != .estimated) return error.QualityPrecisionMismatch;
        // An unavailable value has no sampling result to qualify. Keep the
        // canonical unavailable representation explicitly partial.
        if (!self.value.isAvailable() and self.quality != .partial) return error.QualityPrecisionMismatch;
    }

    /// Content identity uses explicit little-endian scalar encoding, never native struct layout.
    pub fn computeId(self: Envelope) u64 {
        var h = std.hash.Wyhash.init(0);
        hashInt(&h, u16, self.version);
        hashInt(&h, u8, @intFromEnum(self.kind));
        hashInt(&h, u8, @intFromEnum(self.unit));
        hashInt(&h, u8, @intFromEnum(self.scope));
        hashInt(&h, u8, @intFromEnum(self.source));
        hashInt(&h, u32, self.method_id);
        hashInt(&h, u8, @intFromEnum(self.clock_domain));
        hashInt(&h, u64, self.observed_at_ns);
        hashInt(&h, u64, self.window_ns);
        hashInt(&h, u8, @intFromEnum(self.quality));
        hashInt(&h, u8, @intFromEnum(self.availability_reason));
        switch (self.value) {
            .measured => |v| { hashInt(&h, u8, 1); hashInt(&h, u64, v); },
            .estimated => |v| { hashInt(&h, u8, 2); hashInt(&h, u64, v); },
            .unavailable => hashInt(&h, u8, 0),
        }
        h.update(&self.provenance);
        return h.final();
    }
};
pub const ValidationError = error{ UnsupportedVersion, UnitMismatch, AvailabilityConflict, MissingAvailabilityReason, ClockUnavailable, QualityPrecisionMismatch };

fn unitMatches(kind: Kind, unit: Unit) bool {
    return switch (kind) {
        .wall_time, .cpu_time => unit == .nanoseconds,
        .rss, .peak_rss, .network_bytes => unit == .bytes,
        .energy => unit == .picojoules,
        .instructions, .allocations => unit == .count,
        .temperature => unit == .millidegrees_celsius,
        .frequency => unit == .hertz,
    };
}
fn hashInt(h: *std.hash.Wyhash, comptime T: type, value: T) void {
    var bytes: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &bytes, value, .little);
    h.update(&bytes);
}

test "envelope validates unit availability and precision" {
    const good = Envelope{ .kind = .cpu_time, .unit = .nanoseconds, .scope = .task, .source = .profiler, .value = .{ .measured = 120 }, .clock_domain = .thread_cpu, .quality = .exact, .availability_reason = .none };
    try good.validate();
    var wrong = good; wrong.unit = .bytes;
    try std.testing.expectError(error.UnitMismatch, wrong.validate());
    var missing = good; missing.value = .unavailable;
    try std.testing.expectError(error.MissingAvailabilityReason, missing.validate());
    var false_exact = good; false_exact.value = .{ .estimated = 120 };
    try std.testing.expectError(error.QualityPrecisionMismatch, false_exact.validate());
}

test "envelope identity includes scope window and provenance" {
    const base = Envelope{ .kind = .cpu_time, .unit = .nanoseconds, .scope = .task, .source = .profiler, .value = .{ .measured = 120 }, .clock_domain = .thread_cpu, .observed_at_ns = 1000, .window_ns = 10, .quality = .exact, .availability_reason = .none };
    var other = base;
    try std.testing.expectEqual(base.computeId(), other.computeId());
    other.scope = .process;
    try std.testing.expect(base.computeId() != other.computeId());
    other = base; other.window_ns = 11;
    try std.testing.expect(base.computeId() != other.computeId());
    other = base; other.provenance[0] = 1;
    try std.testing.expect(base.computeId() != other.computeId());
}

test "envelope unavailable is distinct from measured zero" {
    const unavailable = Envelope{ .kind = .cpu_time, .unit = .nanoseconds, .scope = .task, .source = .profiler, .value = .unavailable, .availability_reason = .not_attributable };
    try unavailable.validate();
    var invalid_unavailable = unavailable;
    invalid_unavailable.quality = .exact;
    try std.testing.expectError(error.QualityPrecisionMismatch, invalid_unavailable.validate());
    invalid_unavailable.quality = .estimated;
    try std.testing.expectError(error.QualityPrecisionMismatch, invalid_unavailable.validate());

    var zero = unavailable; zero.value = .{ .measured = 0 }; zero.clock_domain = .thread_cpu; zero.quality = .exact; zero.availability_reason = .none;
    try zero.validate();
    try std.testing.expect(unavailable.computeId() != zero.computeId());
}
