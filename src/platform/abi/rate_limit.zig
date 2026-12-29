//! Exact comparison of typed observed rates against a rate ceiling.
//! This is an average-rate bound, not a sliding-window or cumulative quota.
const std = @import("std");
const derived_mod = @import("derived_rate.zig");
const rate_mod = @import("metric_rate.zig");
const envelope_mod = @import("profile_envelope.zig");

pub const Rate = rate_mod.Rate;
pub const DerivedRate = derived_mod.DerivedRate;
pub const Kind = derived_mod.Kind;
pub const Unit = derived_mod.Unit;
pub const Scope = derived_mod.Scope;

pub const RateDecision = enum { within_limit, exceeded };

pub const QualityPolicy = struct {
    allow_estimated: bool = false,
    allow_sampled: bool = false,
    allow_partial: bool = false,
    allow_gaps: bool = false,
};

pub const RateLimitError = error{ InvalidLimit, MetadataMismatch, QualityRejected } || derived_mod.DerivedRateError;

pub const RateLimit = struct {
    kind: Kind,
    numerator_unit: Unit,
    scope: Scope,
    maximum: Rate,
    quality_policy: QualityPolicy = .{},

    /// Validate the ceiling independently of any observation.
    pub fn validate(self: RateLimit) RateLimitError!void {
        if (self.maximum.duration_ns == 0) return error.InvalidLimit;
        if (!envelope_mod.unitMatches(self.kind, self.numerator_unit)) return error.InvalidLimit;
    }

    /// Compare exact rational values by cross multiplication.
    /// u64 × u64 always fits in u128; no float or rounding is involved.
    pub fn evaluate(self: RateLimit, observed: DerivedRate) RateLimitError!RateDecision {
        try self.validate();
        try observed.validate();
        if (self.kind != observed.kind or self.numerator_unit != observed.numerator_unit or self.scope != observed.scope)
            return error.MetadataMismatch;
        if (observed.precision == .estimated and !self.quality_policy.allow_estimated)
            return error.QualityRejected;
        if (observed.quality.sampled and !self.quality_policy.allow_sampled)
            return error.QualityRejected;
        if (observed.quality.partial and !self.quality_policy.allow_partial)
            return error.QualityRejected;
        if (observed.has_gaps and !self.quality_policy.allow_gaps)
            return error.QualityRejected;

        const observed_scaled = @as(u128, observed.rate.amount) * self.maximum.duration_ns;
        const maximum_scaled = @as(u128, self.maximum.amount) * observed.rate.duration_ns;
        return if (observed_scaled <= maximum_scaled) .within_limit else .exceeded;
    }
};

fn fixtureObserved() DerivedRate {
    const clock = derived_mod.ClockIdentity{ .domain = .monotonic, .instance = [_]u8{0x61} ** 16, .epoch = 3 };
    return .{
        .kind = .instructions, .numerator_unit = .count, .scope = .process, .source = .profiler,
        .method_id = 1, .clock = clock,
        .bounding_window = .{ .clock = clock, .start_ns = 0, .end_ns = 2_000_000_000 },
        .covered_ns = 2_000_000_000, .span_ns = 2_000_000_000, .has_gaps = false,
        .rate = .{ .amount = 20, .duration_ns = 2_000_000_000 },
        .precision = .measured, .quality = .{}, .aggregate_id = 9,
    };
}

test "rate limit compares exact rationals at and below boundary" {
    const observed = fixtureObserved();
    const equal_limit = RateLimit{ .kind = .instructions, .numerator_unit = .count, .scope = .process, .maximum = .{ .amount = 10, .duration_ns = 1_000_000_000 } };
    try std.testing.expectEqual(RateDecision.within_limit, try equal_limit.evaluate(observed));
    var lower = equal_limit;
    lower.maximum.amount = 9;
    try std.testing.expectEqual(RateDecision.exceeded, try lower.evaluate(observed));
}

test "rate limit rejects incompatible metric dimensions and scope" {
    const observed = fixtureObserved();
    var limit = RateLimit{ .kind = .instructions, .numerator_unit = .count, .scope = .process, .maximum = .{ .amount = 10, .duration_ns = 1_000_000_000 } };
    limit.scope = .task;
    try std.testing.expectError(error.MetadataMismatch, limit.evaluate(observed));
    limit.scope = .process;
    limit.kind = .network_bytes;
    limit.numerator_unit = .bytes;
    try std.testing.expectError(error.MetadataMismatch, limit.evaluate(observed));
}

test "rate limit rejects estimated sampled partial and gapped values by default" {
    var observed = fixtureObserved();
    const limit = RateLimit{ .kind = .instructions, .numerator_unit = .count, .scope = .process, .maximum = .{ .amount = 10, .duration_ns = 1_000_000_000 } };
    observed.precision = .estimated;
    observed.quality.estimated = true;
    try std.testing.expectError(error.QualityRejected, limit.evaluate(observed));
    observed = fixtureObserved();
    observed.quality.sampled = true;
    try std.testing.expectError(error.QualityRejected, limit.evaluate(observed));
    observed = fixtureObserved();
    observed.quality.partial = true;
    try std.testing.expectError(error.QualityRejected, limit.evaluate(observed));
    observed = fixtureObserved();
    observed.has_gaps = true;
    observed.covered_ns = 1_000_000_000;
    observed.bounding_window.end_ns = 2_000_000_000;
    observed.rate.duration_ns = 1_000_000_000;
    try std.testing.expectError(error.QualityRejected, limit.evaluate(observed));
}

test "rate limit quality policy can explicitly admit estimated sampled partial data" {
    var observed = fixtureObserved();
    observed.precision = .estimated;
    observed.quality.estimated = true;
    observed.quality.sampled = true;
    observed.quality.partial = true;
    observed.has_gaps = true;
    observed.covered_ns = 1_000_000_000;
    observed.bounding_window.end_ns = 2_000_000_000;
    observed.rate.duration_ns = 1_000_000_000;
    const limit = RateLimit{
        .kind = .instructions, .numerator_unit = .count, .scope = .process,
        .maximum = .{ .amount = 20, .duration_ns = 1_000_000_000 },
        .quality_policy = .{ .allow_estimated = true, .allow_sampled = true, .allow_partial = true, .allow_gaps = true },
    };
    try std.testing.expectEqual(RateDecision.within_limit, try limit.evaluate(observed));
}

test "rate limit rejects zero denominator and handles maximum cross products" {
    const observed = fixtureObserved();
    var limit = RateLimit{ .kind = .instructions, .numerator_unit = .count, .scope = .process, .maximum = .{ .amount = 1, .duration_ns = 0 } };
    try std.testing.expectError(error.InvalidLimit, limit.evaluate(observed));
    limit.maximum = .{ .amount = std.math.maxInt(u64), .duration_ns = std.math.maxInt(u64) };
    try std.testing.expectEqual(RateDecision.within_limit, try limit.evaluate(observed));
}
test "rate limit validates its own unit and denominator" {
    const valid = RateLimit{ .kind = .instructions, .numerator_unit = .count, .scope = .process, .maximum = .{ .amount = 10, .duration_ns = 1_000_000_000 } };
    try valid.validate();
    var invalid = valid;
    invalid.numerator_unit = .bytes;
    try std.testing.expectError(error.InvalidLimit, invalid.validate());
    invalid = valid;
    invalid.maximum.duration_ns = 0;
    try std.testing.expectError(error.InvalidLimit, invalid.validate());
}
