//! Versioned per-metric evidence envelope. HVP1 Profile serialization remains unchanged.
const std = @import("std");
const precision_mod = @import("precision.zig");
pub const Metric = precision_mod.Metric;
pub const Precision = precision_mod.Precision;
pub const CURRENT_VERSION: u16 = 2;

// Numeric tags are part of the v2 identity/wire contract. Append new tags;
// never reorder or reuse an existing value.
pub const Kind = enum(u8) { wall_time = 0, cpu_time = 1, rss = 2, peak_rss = 3, energy = 4, instructions = 5, allocations = 6, network_bytes = 7, temperature = 8, frequency = 9 };
pub const Unit = enum(u8) { nanoseconds = 0, bytes = 1, picojoules = 2, count = 3, millidegrees_celsius = 4, hertz = 5 };
pub const Scope = enum(u8) { task = 0, actor = 1, process = 2, runtime = 3, node = 4, device = 5, hardware_domain = 6 };
pub const Source = enum(u8) { engine_counter = 0, profiler = 1, operating_system = 2, hardware_counter = 3, remote_agent = 4, deterministic_test = 5 };
pub const ClockDomain = enum(u8) { monotonic = 0, realtime = 1, process_cpu = 2, thread_cpu = 3, device = 4, unavailable = 5 };
pub const Quality = enum(u8) { exact = 0, sampled = 1, estimated = 2, partial = 3 };
pub const AvailabilityReason = enum(u8) { none = 0, unsupported = 1, permission_denied = 2, stale = 3, provider_failed = 4, malformed = 5, not_attributable = 6, not_collected = 7 };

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

/// Conservative attribution assessment. Kept separate from Envelope.validate()
/// so the HVP2 v2 structural contract remains unchanged.
pub const AttributionDecision = enum {
    direct,
    process_scoped,
    hardware_scoped,
    remote_reported,
    unavailable,
    scope_mismatch,
    insufficient_evidence,
    incompatible_source_or_clock,
};

/// Collector/runtime claims, not cryptographic authentication.
pub const AttributionEvidence = struct {
    subject_id: ?u64 = null,
    worker_id: ?u64 = null,
    task_id: ?u64 = null,
    exclusive_window: bool = false,
    worker_task_binding: bool = false,
    actor_membership_bound: bool = false,
    provenance_bound: bool = false,
};

/// Never upgrades process or hardware-domain observations into task/actor scope.
pub fn assessAttribution(
    envelope: Envelope,
    target: Scope,
    evidence: AttributionEvidence,
) AttributionDecision {
    if (envelope.scope != target) return .scope_mismatch;
    if (!envelope.value.isAvailable()) return .unavailable;

    if (envelope.kind == .cpu_time) {
        return switch (target) {
            .task, .actor => blk: {
                if (envelope.source != .engine_counter or envelope.clock_domain != .thread_cpu)
                    break :blk .incompatible_source_or_clock;
                if (envelope.window_ns == 0 or evidence.subject_id == null or
                    evidence.worker_id == null or evidence.task_id == null or
                    !evidence.exclusive_window or !evidence.worker_task_binding or
                    !evidence.provenance_bound)
                    break :blk .insufficient_evidence;
                if (target == .task and evidence.subject_id.? != evidence.task_id.?)
                    break :blk .insufficient_evidence;
                if (target == .actor and !evidence.actor_membership_bound)
                    break :blk .insufficient_evidence;
                break :blk .direct;
            },
            .process => if (envelope.window_ns != 0 and
                (envelope.source == .profiler or envelope.source == .operating_system) and
                envelope.clock_domain == .process_cpu and evidence.provenance_bound)
                .process_scoped
            else
                .incompatible_source_or_clock,
            .node => if (envelope.window_ns != 0 and envelope.source == .remote_agent and
                (envelope.clock_domain == .monotonic or envelope.clock_domain == .realtime) and
                evidence.provenance_bound)
                .remote_reported
            else
                .insufficient_evidence,
            else => .incompatible_source_or_clock,
        };
    }

    if (envelope.kind == .energy) {
        if (target != .hardware_domain) return .incompatible_source_or_clock;
        return if (envelope.window_ns != 0 and envelope.source == .hardware_counter and
            envelope.clock_domain == .device and evidence.subject_id != null and
            evidence.provenance_bound)
            .hardware_scoped
        else
            .insufficient_evidence;
    }

    return .insufficient_evidence;
}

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


test "envelope v2 enum tags are stable" {
    try std.testing.expectEqual(@as(u8, 0), @intFromEnum(Kind.wall_time));
    try std.testing.expectEqual(@as(u8, 9), @intFromEnum(Kind.frequency));
    try std.testing.expectEqual(@as(u8, 0), @intFromEnum(Unit.nanoseconds));
    try std.testing.expectEqual(@as(u8, 6), @intFromEnum(Scope.hardware_domain));
    try std.testing.expectEqual(@as(u8, 5), @intFromEnum(Source.deterministic_test));
    try std.testing.expectEqual(@as(u8, 5), @intFromEnum(ClockDomain.unavailable));
    try std.testing.expectEqual(@as(u8, 3), @intFromEnum(Quality.partial));
    try std.testing.expectEqual(@as(u8, 7), @intFromEnum(AvailabilityReason.not_collected));
}
