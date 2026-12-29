//! Typed rate projection preserving aggregate semantics and evidence dimensions.
//! The scalar Rate remains the sole arithmetic implementation.
const std = @import("std");
const aggregate_mod = @import("metric_aggregate.zig");
const rate_mod = @import("metric_rate.zig");
const precision_mod = @import("precision.zig");
const envelope_mod = @import("profile_envelope.zig");
const clock_mod = @import("clock_identity.zig");

pub const Rate = rate_mod.Rate;
pub const Precision = precision_mod.Precision;
pub const QualitySummary = aggregate_mod.QualitySummary;
pub const AggregateResult = aggregate_mod.AggregateResult;
pub const BatchAggregateResult = aggregate_mod.BatchAggregateResult;
pub const Kind = envelope_mod.Kind;
pub const Unit = envelope_mod.Unit;
pub const Scope = envelope_mod.Scope;
pub const Source = envelope_mod.Source;
pub const ClockIdentity = clock_mod.ClockIdentity;
pub const Window = clock_mod.Window;

pub const DerivedRateError = error{
    InvalidAggregate,
    UnavailableValue,
    NonMonotonicClock,
    EmptyCoverage,
    InvalidCoverage,
} || rate_mod.RateError;

/// A typed rate view over an aggregate. `rate.duration_ns` is covered time,
/// not the bounding span when the aggregate contains gaps.
pub const DerivedRate = struct {
    kind: Kind,
    numerator_unit: Unit,
    scope: Scope,
    source: Source,
    method_id: u32,
    clock: ClockIdentity,
    bounding_window: Window,
    covered_ns: u64,
    span_ns: u64,
    has_gaps: bool,
    rate: Rate,
    precision: Precision,
    quality: QualitySummary,
    aggregate_id: u64,

    pub fn fromAggregate(value: AggregateResult) DerivedRateError!DerivedRate {
        return fromParts(
            value.kind, value.unit, value.scope, value.source, value.method_id,
            value.clock, value.window, value.covered_ns, value.span_ns, value.has_gaps,
            value.value, value.quality, value.computeId(),
        );
    }

    pub fn fromBatch(value: BatchAggregateResult) DerivedRateError!DerivedRate {
        if (value.input_count == 0 or value.input_count > aggregate_mod.MAX_BATCH_SAMPLES)
            return error.InvalidAggregate;
        return fromParts(
            value.kind, value.unit, value.scope, value.source, value.method_id,
            value.clock, value.window, value.covered_ns, value.span_ns, value.has_gaps,
            value.value, value.quality, value.computeId(),
        );
    }

    /// Stable non-cryptographic identity; it is not an authenticity proof.
    pub fn validate(self: DerivedRate) DerivedRateError!void {
        self.bounding_window.validate() catch return error.InvalidAggregate;
        if (!envelope_mod.unitMatches(self.kind, self.numerator_unit)) return error.InvalidAggregate;
        if (!self.clock.sameOrigin(self.bounding_window.clock)) return error.InvalidAggregate;
        if (self.clock.domain != .monotonic) return error.NonMonotonicClock;
        const span = self.bounding_window.durationNs() catch return error.InvalidAggregate;
        if (span == 0 or self.covered_ns == 0) return error.EmptyCoverage;
        if (span != self.span_ns or self.covered_ns > self.span_ns) return error.InvalidCoverage;
        if (self.has_gaps != (self.covered_ns != self.span_ns)) return error.InvalidCoverage;
        if (self.rate.duration_ns != self.covered_ns) return error.InvalidCoverage;
        if (self.precision == .unavailable) return error.UnavailableValue;
        if (self.quality.estimated != (self.precision == .estimated)) return error.InvalidAggregate;
    }

    /// Stable non-cryptographic identity; it is not an authenticity proof.
    pub fn computeId(self: DerivedRate) u64 {
        var h = std.hash.Wyhash.init(0);
        // Include semantic fields directly as well as the source aggregate ID:
        // a collision in that non-cryptographic ID must not erase distinctions
        // visible in this derived value.
        hashU64(&h, self.aggregate_id);
        hashU64(&h, @intFromEnum(self.kind));
        hashU64(&h, @intFromEnum(self.numerator_unit));
        hashU64(&h, @intFromEnum(self.scope));
        hashU64(&h, @intFromEnum(self.source));
        hashU64(&h, self.method_id);
        hashU64(&h, @intFromEnum(self.clock.domain));
        h.update(&self.clock.instance);
        hashU64(&h, self.clock.epoch);
        hashU64(&h, self.bounding_window.start_ns);
        hashU64(&h, self.bounding_window.end_ns);
        hashU64(&h, self.covered_ns);
        hashU64(&h, self.span_ns);
        h.update(&[_]u8{
            @intFromBool(self.has_gaps),
            @intFromEnum(self.precision),
            @intFromBool(self.quality.sampled),
            @intFromBool(self.quality.estimated),
            @intFromBool(self.quality.partial),
        });
        hashU64(&h, self.rate.amount);
        hashU64(&h, self.rate.duration_ns);
        return h.final();
    }
};

fn fromParts(
    kind: Kind,
    numerator_unit: Unit,
    scope: Scope,
    source: Source,
    method_id: u32,
    clock: ClockIdentity,
    window: Window,
    covered_ns: u64,
    span_ns: u64,
    has_gaps: bool,
    metric: precision_mod.Metric(u64),
    quality: QualitySummary,
    aggregate_id: u64,
) DerivedRateError!DerivedRate {
    window.validate() catch return error.InvalidAggregate;
    if (!clock.sameOrigin(window.clock)) return error.InvalidAggregate;
    if (clock.domain != .monotonic) return error.NonMonotonicClock;
    const span = window.durationNs() catch return error.InvalidAggregate;
    if (span == 0 or covered_ns == 0) return error.EmptyCoverage;
    if (span != span_ns or covered_ns > span_ns) return error.InvalidCoverage;
    if (has_gaps != (covered_ns != span_ns)) return error.InvalidCoverage;
    const amount = metric.valueOrNull() orelse return error.UnavailableValue;
    const exact_rate = Rate{ .amount = amount, .duration_ns = covered_ns };
    const derived: DerivedRate = .{
        .kind = kind,
        .numerator_unit = numerator_unit,
        .scope = scope,
        .source = source,
        .method_id = method_id,
        .clock = clock,
        .bounding_window = window,
        .covered_ns = covered_ns,
        .span_ns = span_ns,
        .has_gaps = has_gaps,
        .rate = exact_rate,
        .precision = metric.precision(),
        .quality = quality,
        .aggregate_id = aggregate_id,
    };
    try derived.validate();
    return derived;
}

fn hashU64(h: *std.hash.Wyhash, value: u64) void {
    const bytes = [8]u8{
        @truncate(value), @truncate(value >> 8), @truncate(value >> 16), @truncate(value >> 24),
        @truncate(value >> 32), @truncate(value >> 40), @truncate(value >> 48), @truncate(value >> 56),
    };
    h.update(&bytes);
}

fn fixtureAggregate() AggregateResult {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{0x71} ** 16, .epoch = 4 };
    return .{
        .kind = .instructions, .unit = .count, .scope = .process, .source = .profiler,
        .method_id = 17, .clock = clock,
        .window = .{ .clock = clock, .start_ns = 100, .end_ns = 2_000_000_100 },
        .covered_ns = 2_000_000_000, .span_ns = 2_000_000_000, .has_gaps = false,
        .value = .{ .measured = 3 }, .quality = .{}, .input_ids = .{ 11, 12 },
    };
}

test "derived rate preserves aggregate semantics and exact rational" {
    const derived = try DerivedRate.fromAggregate(fixtureAggregate());
    try std.testing.expectEqual(Kind.instructions, derived.kind);
    try std.testing.expectEqual(Unit.count, derived.numerator_unit);
    try std.testing.expectEqual(Scope.process, derived.scope);
    try std.testing.expectEqual(Source.profiler, derived.source);
    try std.testing.expectEqual(Precision.measured, derived.precision);
    try std.testing.expectEqual(@as(u64, 3), derived.rate.amount);
    try std.testing.expectEqual(@as(u64, 2_000_000_000), derived.rate.duration_ns);
    try std.testing.expectEqual(@as(u64, 1), try derived.rate.floorPerSecond());
}

test "derived rate uses covered time and preserves gaps" {
    var aggregate = fixtureAggregate();
    aggregate.window.end_ns = 3_000_000_100;
    aggregate.span_ns = 3_000_000_000;
    aggregate.covered_ns = 2_000_000_000;
    aggregate.has_gaps = true;
    const derived = try DerivedRate.fromAggregate(aggregate);
    try std.testing.expect(derived.has_gaps);
    try std.testing.expectEqual(@as(u64, 2_000_000_000), derived.rate.duration_ns);
    try std.testing.expectEqual(@as(u64, 3_000_000_000), derived.span_ns);
}

test "derived rate preserves estimated precision and partial quality" {
    var aggregate = fixtureAggregate();
    aggregate.value = .{ .estimated = 9 };
    aggregate.quality = .{ .sampled = true, .estimated = true, .partial = true };
    const derived = try DerivedRate.fromAggregate(aggregate);
    try std.testing.expectEqual(Precision.estimated, derived.precision);
    try std.testing.expect(derived.quality.sampled);
    try std.testing.expect(derived.quality.partial);
}

test "derived rate rejects nonmonotonic clock and unavailable value" {
    var aggregate = fixtureAggregate();
    aggregate.clock.domain = .realtime;
    aggregate.window.clock.domain = .realtime;
    try std.testing.expectError(error.NonMonotonicClock, DerivedRate.fromAggregate(aggregate));
    aggregate = fixtureAggregate();
    aggregate.value = .unavailable;
    try std.testing.expectError(error.UnavailableValue, DerivedRate.fromAggregate(aggregate));
}

test "derived rate rejects malformed batch input count before identity" {
    var aggregate: BatchAggregateResult = undefined;
    aggregate.input_ids = [_]u64{0} ** aggregate_mod.MAX_BATCH_SAMPLES;
    aggregate.input_count = std.math.maxInt(u8);
    aggregate.kind = .instructions;
    aggregate.unit = .count;
    aggregate.scope = .process;
    aggregate.source = .profiler;
    aggregate.method_id = 1;
    aggregate.clock = .{ .domain = .monotonic, .instance = [_]u8{1} ** 16, .epoch = 1 };
    aggregate.window = .{ .clock = aggregate.clock, .start_ns = 0, .end_ns = 1 };
    aggregate.covered_ns = 1;
    aggregate.span_ns = 1;
    aggregate.has_gaps = false;
    aggregate.value = .{ .measured = 1 };
    aggregate.quality = .{};
    try std.testing.expectError(error.InvalidAggregate, DerivedRate.fromBatch(aggregate));
}

test "derived rate accepts canonical batch aggregate" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{0x72} ** 16, .epoch = 5 };
    var ids = [_]u64{0} ** aggregate_mod.MAX_BATCH_SAMPLES;
    ids[0] = 77;
    const batch = BatchAggregateResult{
        .kind = .instructions,
        .unit = .count,
        .scope = .process,
        .source = .profiler,
        .method_id = 18,
        .clock = clock,
        .window = .{ .clock = clock, .start_ns = 0, .end_ns = 1_000_000_000 },
        .covered_ns = 1_000_000_000,
        .span_ns = 1_000_000_000,
        .has_gaps = false,
        .value = .{ .measured = 42 },
        .quality = .{ .sampled = true },
        .input_ids = ids,
        .input_count = 1,
    };
    const derived = try DerivedRate.fromBatch(batch);
    try std.testing.expectEqual(@as(u64, 42), derived.rate.amount);
    try std.testing.expectEqual(@as(u64, 1_000_000_000), derived.rate.duration_ns);
    try std.testing.expect(derived.quality.sampled);
}

test "derived rate can be validated after transport or direct construction" {
    var derived = try DerivedRate.fromAggregate(fixtureAggregate());
    try derived.validate();
    derived.rate.duration_ns += 1;
    try std.testing.expectError(error.InvalidCoverage, derived.validate());
}

test "derived rate identity includes semantic quality metadata" {
    const base = try DerivedRate.fromAggregate(fixtureAggregate());
    var changed = fixtureAggregate();
    changed.quality.sampled = true;
    const sampled = try DerivedRate.fromAggregate(changed);
    try std.testing.expect(base.computeId() != sampled.computeId());
}

test "derived rate rejects inconsistent estimated quality and precision" {
    var aggregate = fixtureAggregate();
    aggregate.value = .{ .estimated = 9 };
    aggregate.quality.estimated = false;
    try std.testing.expectError(error.InvalidAggregate, DerivedRate.fromAggregate(aggregate));

    aggregate = fixtureAggregate();
    aggregate.quality.estimated = true;
    try std.testing.expectError(error.InvalidAggregate, DerivedRate.fromAggregate(aggregate));
}

test "derived rate rejects incompatible numerator unit after direct construction" {
    var derived = try DerivedRate.fromAggregate(fixtureAggregate());
    derived.numerator_unit = .bytes;
    try std.testing.expectError(error.InvalidAggregate, derived.validate());
}

test "derived rate rejects inconsistent coverage metadata" {
    var aggregate = fixtureAggregate();
    aggregate.covered_ns -= 1;
    try std.testing.expectError(error.InvalidCoverage, DerivedRate.fromAggregate(aggregate));
}