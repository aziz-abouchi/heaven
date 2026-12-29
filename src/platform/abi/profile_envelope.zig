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
    timestamp_present: bool = false,
};

/// Never upgrades process or hardware-domain observations into task/actor scope.
pub fn assessAttribution(
    envelope: Envelope,
    target: Scope,
    evidence: AttributionEvidence,
) AttributionDecision {
    // RSS and hardware readings have fixed attribution families. A request
    // to relabel them to another scope is intrinsically incompatible; for
    // multi-scope families, a different declared scope is a scope mismatch.
    if (envelope.scope != target) {
        return switch (envelope.kind) {
            .rss, .peak_rss, .energy, .temperature, .frequency => .incompatible_source_or_clock,
            else => .scope_mismatch,
        };
    }
    if (!envelope.value.isAvailable()) return .unavailable;

    return switch (envelope.kind) {
        .cpu_time, .allocations => assessCounter(envelope, target, evidence),
        // Instruction counters are provider-specific (multiplexing, sampling,
        // privilege filters and reset semantics); v2 evidence is insufficient.
        .instructions => .insufficient_evidence,
        .wall_time => assessWallTime(envelope, target, evidence),
        .rss, .peak_rss => assessProcessGauge(envelope, target, evidence),
        .energy, .temperature, .frequency => assessHardwareMetric(envelope, target, evidence),
        // Network byte counters need direction, interface/socket identity and
        // retransmission/framing semantics before they can be safely attributed.
        .network_bytes => .insufficient_evidence,
    };
}

fn assessCounter(envelope: Envelope, target: Scope, evidence: AttributionEvidence) AttributionDecision {
    const expected_clock: ClockDomain = switch (envelope.kind) {
        .cpu_time, .instructions => if (target == .task or target == .actor) .thread_cpu else .process_cpu,
        .allocations => .monotonic,
        else => return .incompatible_source_or_clock,
    };

    if (target == .task or target == .actor) {
        if (envelope.source != .engine_counter or envelope.clock_domain != expected_clock)
            return .incompatible_source_or_clock;
        if (envelope.window_ns == 0 or evidence.subject_id == null or
            evidence.worker_id == null or evidence.task_id == null or
            !evidence.exclusive_window or !evidence.worker_task_binding or
            !evidence.provenance_bound)
            return .insufficient_evidence;
        if (target == .task and evidence.subject_id.? != evidence.task_id.?)
            return .insufficient_evidence;
        if (target == .actor and !evidence.actor_membership_bound)
            return .insufficient_evidence;
        return .direct;
    }
    if (target == .process) {
        if (envelope.window_ns != 0 and
            (envelope.source == .profiler or envelope.source == .operating_system) and
            envelope.clock_domain == expected_clock and evidence.provenance_bound)
            return .process_scoped;
        return .insufficient_evidence;
    }
    if (target == .node and envelope.source == .remote_agent and
        envelope.window_ns != 0 and
        (envelope.clock_domain == .monotonic or envelope.clock_domain == .realtime) and
        evidence.provenance_bound)
        return .remote_reported;
    return .incompatible_source_or_clock;
}

fn assessWallTime(envelope: Envelope, target: Scope, evidence: AttributionEvidence) AttributionDecision {
    if (envelope.window_ns == 0) return .insufficient_evidence;
    if (target == .process and
        (envelope.source == .profiler or envelope.source == .operating_system) and
        (envelope.clock_domain == .monotonic or envelope.clock_domain == .realtime) and
        evidence.provenance_bound)
        return .process_scoped;
    if (target == .node and envelope.source == .remote_agent and
        (envelope.clock_domain == .monotonic or envelope.clock_domain == .realtime) and
        evidence.provenance_bound)
        return .remote_reported;
    return .incompatible_source_or_clock;
}

fn assessProcessGauge(envelope: Envelope, target: Scope, evidence: AttributionEvidence) AttributionDecision {
    if (target != .process) return .incompatible_source_or_clock;
    if ((envelope.source != .operating_system and envelope.source != .profiler) or
        envelope.clock_domain != .monotonic)
        return .incompatible_source_or_clock;
    if (evidence.timestamp_present and envelope.window_ns == 0 and
        evidence.subject_id != null and evidence.provenance_bound)
        return .process_scoped;
    return .insufficient_evidence;
}

fn assessHardwareMetric(envelope: Envelope, target: Scope, evidence: AttributionEvidence) AttributionDecision {
    if (target != .hardware_domain and target != .device) return .incompatible_source_or_clock;
    if (envelope.source != .hardware_counter or envelope.clock_domain != .device)
        return .incompatible_source_or_clock;
    if (evidence.subject_id != null and evidence.provenance_bound) {
        // Energy is an interval delta; temperature/frequency are point samples.
        // Point samples need an explicit timestamp; energy carries a non-empty window.
        if ((envelope.kind == .energy and envelope.window_ns == 0) or
            (envelope.kind != .energy and
                (envelope.window_ns != 0 or !evidence.timestamp_present)))
            return .insufficient_evidence;
        return .hardware_scoped;
    }
    return .insufficient_evidence;
}

pub fn unitMatches(kind: Kind, unit: Unit) bool {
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


test "attribution accepts process wall time and rejects incompatible clocks" {
    const evidence = AttributionEvidence{ .subject_id = 7, .provenance_bound = true };
    const wall = Envelope{
        .kind = .wall_time, .unit = .nanoseconds, .scope = .process,
        .source = .profiler, .value = .{ .measured = 25 },
        .clock_domain = .monotonic, .window_ns = 25,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.process_scoped, assessAttribution(wall, .process, evidence));
    var invalid = wall;
    invalid.clock_domain = .thread_cpu;
    try std.testing.expectEqual(AttributionDecision.incompatible_source_or_clock, assessAttribution(invalid, .process, evidence));
}

test "attribution accepts process RSS gauges only as point-in-time process observations" {
    const evidence = AttributionEvidence{ .subject_id = 9, .provenance_bound = true, .timestamp_present = true };
    const rss = Envelope{
        .kind = .rss, .unit = .bytes, .scope = .process,
        .source = .operating_system, .value = .{ .measured = 4096 },
        .clock_domain = .monotonic, .observed_at_ns = 100, .window_ns = 0,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.process_scoped, assessAttribution(rss, .process, evidence));
    var invalid = rss;
    invalid.window_ns = 1;
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(invalid, .process, evidence));
    try std.testing.expectEqual(AttributionDecision.incompatible_source_or_clock, assessAttribution(rss, .task, evidence));
}

test "attribution accepts hardware temperature and frequency without process relabeling" {
    const evidence = AttributionEvidence{ .subject_id = 3, .provenance_bound = true, .timestamp_present = true };
    const temperature = Envelope{
        .kind = .temperature, .unit = .millidegrees_celsius, .scope = .hardware_domain,
        .source = .hardware_counter, .value = .{ .measured = 65000 },
        .clock_domain = .device, .observed_at_ns = 100, .window_ns = 0,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.hardware_scoped, assessAttribution(temperature, .hardware_domain, evidence));
    try std.testing.expectEqual(AttributionDecision.incompatible_source_or_clock, assessAttribution(temperature, .process, evidence));
    var frequency = temperature;
    frequency.kind = .frequency;
    frequency.unit = .hertz;
    try std.testing.expectEqual(AttributionDecision.hardware_scoped, assessAttribution(frequency, .hardware_domain, evidence));
    var undated_evidence = evidence;
    undated_evidence.timestamp_present = false;
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(temperature, .hardware_domain, undated_evidence));
    var zero_timestamp = temperature;
    zero_timestamp.observed_at_ns = 0;
    try std.testing.expectEqual(AttributionDecision.hardware_scoped, assessAttribution(zero_timestamp, .hardware_domain, evidence));
    var interval_sample = temperature;
    interval_sample.window_ns = 10;
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(interval_sample, .hardware_domain, evidence));

    const energy_without_window = Envelope{
        .kind = .energy, .unit = .picojoules, .scope = .hardware_domain,
        .source = .hardware_counter, .value = .{ .measured = 100 },
        .clock_domain = .device, .observed_at_ns = 100, .window_ns = 0,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(energy_without_window, .hardware_domain, evidence));
}

test "attribution accepts task allocation counters only with exclusive worker binding" {
    const evidence = AttributionEvidence{
        .subject_id = 12, .worker_id = 2, .task_id = 12,
        .exclusive_window = true, .worker_task_binding = true, .provenance_bound = true,
    };
    const allocations = Envelope{
        .kind = .allocations, .unit = .count, .scope = .task,
        .source = .engine_counter, .value = .{ .measured = 8 },
        .clock_domain = .monotonic, .observed_at_ns = 100, .window_ns = 10,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.direct, assessAttribution(allocations, .task, evidence));
    var unbound = evidence;
    unbound.exclusive_window = false;
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(allocations, .task, unbound));
}

test "allocation counters use monotonic windows rather than CPU clocks" {
    const evidence = AttributionEvidence{
        .subject_id = 12, .worker_id = 2, .task_id = 12,
        .exclusive_window = true, .worker_task_binding = true, .provenance_bound = true,
    };
    const allocations = Envelope{
        .kind = .allocations, .unit = .count, .scope = .task,
        .source = .engine_counter, .value = .{ .measured = 8 },
        .clock_domain = .monotonic, .observed_at_ns = 100, .window_ns = 10,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.direct, assessAttribution(allocations, .task, evidence));
    var invalid = allocations;
    invalid.clock_domain = .thread_cpu;
    try std.testing.expectEqual(AttributionDecision.incompatible_source_or_clock, assessAttribution(invalid, .task, evidence));
}

test "RSS attribution requires an identified observation time" {
    const evidence = AttributionEvidence{ .subject_id = 9, .provenance_bound = true, .timestamp_present = true };
    const rss = Envelope{
        .kind = .rss, .unit = .bytes, .scope = .process,
        .source = .operating_system, .value = .{ .measured = 4096 },
        .clock_domain = .monotonic, .observed_at_ns = 100, .window_ns = 0,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.process_scoped, assessAttribution(rss, .process, evidence));
    var undated_evidence = evidence;
    undated_evidence.timestamp_present = false;
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(rss, .process, undated_evidence));
    var zero_timestamp = rss;
    zero_timestamp.observed_at_ns = 0;
    try std.testing.expectEqual(AttributionDecision.process_scoped, assessAttribution(zero_timestamp, .process, evidence));
    var unidentified = rss;
    unidentified.clock_domain = .unavailable;
    try std.testing.expectEqual(AttributionDecision.incompatible_source_or_clock, assessAttribution(unidentified, .process, evidence));
}

test "instruction counters remain unavailable for attribution without provider semantics" {
    const evidence = AttributionEvidence{
        .subject_id = 5, .worker_id = 2, .task_id = 5,
        .exclusive_window = true, .worker_task_binding = true, .provenance_bound = true,
    };
    const instructions = Envelope{
        .kind = .instructions, .unit = .count, .scope = .process,
        .source = .operating_system, .value = .{ .measured = 1000 },
        .clock_domain = .process_cpu, .window_ns = 20,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(instructions, .process, evidence));
    var task = instructions;
    task.scope = .task;
    task.source = .engine_counter;
    task.clock_domain = .thread_cpu;
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(task, .task, evidence));
}

test "attribution accepts remote wall time only as node scoped report" {
    const evidence = AttributionEvidence{ .subject_id = 88, .provenance_bound = true };
    const wall = Envelope{
        .kind = .wall_time, .unit = .nanoseconds, .scope = .node,
        .source = .remote_agent, .value = .{ .measured = 40 },
        .clock_domain = .monotonic, .window_ns = 40,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.remote_reported, assessAttribution(wall, .node, evidence));
    try std.testing.expectEqual(AttributionDecision.scope_mismatch, assessAttribution(wall, .process, evidence));
}

test "attribution keeps network byte counters rejected without direction metadata" {
    const evidence = AttributionEvidence{ .subject_id = 3, .provenance_bound = true };
    const network = Envelope{
        .kind = .network_bytes, .unit = .bytes, .scope = .node,
        .source = .remote_agent, .value = .{ .measured = 100 },
        .clock_domain = .monotonic, .window_ns = 10,
        .quality = .exact, .availability_reason = .none,
    };
    try std.testing.expectEqual(AttributionDecision.insufficient_evidence, assessAttribution(network, .node, evidence));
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
