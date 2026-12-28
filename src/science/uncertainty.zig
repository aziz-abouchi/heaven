//! Conservative interval uncertainty for dimensioned scientific quantities.
//!
//! This models bounded uncertainty, not probability distributions or standard
//! deviations. Bounds are stored in canonical SI units. Floating-point
//! operations are finite-checked; outward rounding is not yet guaranteed.

const std = @import("std");
const q = @import("quantity.zig");
const rational = @import("rational");

pub const IntervalError = q.QuantityError || error{
    InvalidBounds,
    NegativeUncertainty,
    IntervalContainsZero,
};

pub const BoundedQuantity = struct {
    lower_si: f64,
    upper_si: f64,
    dimension: q.Dimension,

    pub fn fromBounds(lower: f64, upper: f64, unit: q.Unit) IntervalError!BoundedQuantity {
        try unit.validate();
        if (!std.math.isFinite(lower) or !std.math.isFinite(upper)) return error.NonFinite;
        if (lower > upper) return error.InvalidBounds;
        const scale = @as(f64, @floatFromInt(unit.scale_num)) /
            @as(f64, @floatFromInt(unit.scale_den));
        const lo = lower * scale;
        const hi = upper * scale;
        if (!std.math.isFinite(lo) or !std.math.isFinite(hi)) return error.NonFinite;
        return .{ .lower_si = lo, .upper_si = hi, .dimension = unit.dimension };
    }

    pub fn around(value: f64, absolute_radius: f64, unit: q.Unit) IntervalError!BoundedQuantity {
        if (!std.math.isFinite(absolute_radius)) return error.NonFinite;
        if (absolute_radius < 0) return error.NegativeUncertainty;
        if (!std.math.isFinite(value)) return error.NonFinite;
        return fromBounds(value - absolute_radius, value + absolute_radius, unit);
    }

    pub fn in(self: BoundedQuantity, unit: q.Unit) IntervalError!struct { lower: f64, upper: f64 } {
        try unit.validate();
        if (!self.dimension.eql(unit.dimension)) return error.DimensionMismatch;
        const scale = @as(f64, @floatFromInt(unit.scale_num)) /
            @as(f64, @floatFromInt(unit.scale_den));
        const lower = self.lower_si / scale;
        const upper = self.upper_si / scale;
        if (!std.math.isFinite(lower) or !std.math.isFinite(upper)) return error.NonFinite;
        return .{ .lower = lower, .upper = upper };
    }

    pub fn add(a: BoundedQuantity, b: BoundedQuantity) IntervalError!BoundedQuantity {
        try sameDimension(a, b);
        return checked(a.lower_si + b.lower_si, a.upper_si + b.upper_si, a.dimension);
    }

    pub fn sub(a: BoundedQuantity, b: BoundedQuantity) IntervalError!BoundedQuantity {
        try sameDimension(a, b);
        return checked(a.lower_si - b.upper_si, a.upper_si - b.lower_si, a.dimension);
    }

    pub fn mul(a: BoundedQuantity, b: BoundedQuantity) IntervalError!BoundedQuantity {
        const dimension = try a.dimension.mul(b.dimension);
        const products = [_]f64{
            a.lower_si * b.lower_si,
            a.lower_si * b.upper_si,
            a.upper_si * b.lower_si,
            a.upper_si * b.upper_si,
        };
        for (products) |value| if (!std.math.isFinite(value)) return error.NonFinite;
        return checked(min4(products), max4(products), dimension);
    }

    pub fn div(a: BoundedQuantity, b: BoundedQuantity) IntervalError!BoundedQuantity {
        if (b.lower_si <= 0 and b.upper_si >= 0) return error.IntervalContainsZero;
        const dimension = try a.dimension.div(b.dimension);
        const quotients = [_]f64{
            a.lower_si / b.lower_si,
            a.lower_si / b.upper_si,
            a.upper_si / b.lower_si,
            a.upper_si / b.upper_si,
        };
        for (quotients) |value| if (!std.math.isFinite(value)) return error.NonFinite;
        return checked(min4(quotients), max4(quotients), dimension);
    }
};

fn sameDimension(a: BoundedQuantity, b: BoundedQuantity) IntervalError!void {
    if (!a.dimension.eql(b.dimension)) return error.DimensionMismatch;
}

fn checked(lower: f64, upper: f64, dimension: q.Dimension) IntervalError!BoundedQuantity {
    if (!std.math.isFinite(lower) or !std.math.isFinite(upper)) return error.NonFinite;
    if (lower > upper) return error.InvalidBounds;
    return .{ .lower_si = lower, .upper_si = upper, .dimension = dimension };
}

fn min4(values: [4]f64) f64 {
    return @min(@min(values[0], values[1]), @min(values[2], values[3]));
}

fn max4(values: [4]f64) f64 {
    return @max(@max(values[0], values[1]), @max(values[2], values[3]));
}

test "bounds convert through canonical SI representation" {
    const distance = try BoundedQuantity.fromBounds(1, 2, q.SI.kilometre);
    const metres = try distance.in(q.SI.metre);
    try std.testing.expectApproxEqAbs(@as(f64, 1000), metres.lower, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 2000), metres.upper, 1e-12);
}

test "symmetric bounded uncertainty and addition preserve enclosure" {
    const a = try BoundedQuantity.around(10, 0.5, q.SI.metre);
    const b = try BoundedQuantity.around(2, 0.25, q.SI.metre);
    const sum = try BoundedQuantity.add(a, b);
    const bounds = try sum.in(q.SI.metre);
    try std.testing.expectApproxEqAbs(@as(f64, 11.25), bounds.lower, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 12.75), bounds.upper, 1e-12);
}

test "subtraction and multiplication use interval extrema" {
    const a = try BoundedQuantity.fromBounds(2, 4, q.SI.metre);
    const b = try BoundedQuantity.fromBounds(3, 5, q.SI.second);
    const product = try BoundedQuantity.mul(a, b);
    try std.testing.expect(product.dimension.eql(try q.SI.metre.dimension.mul(q.SI.second.dimension)));
    try std.testing.expectApproxEqAbs(@as(f64, 6), product.lower_si, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 20), product.upper_si, 1e-12);

    const difference = try BoundedQuantity.sub(a, try BoundedQuantity.fromBounds(1, 3, q.SI.metre));
    const bounds = try difference.in(q.SI.metre);
    try std.testing.expectApproxEqAbs(@as(f64, -1), bounds.lower, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 3), bounds.upper, 1e-12);
}

test "negative interval endpoints preserve multiplication and division extrema" {
    const signed_a = try BoundedQuantity.fromBounds(-2, 3, q.SI.metre);
    const signed_b = try BoundedQuantity.fromBounds(-4, 5, q.SI.second);
    const product = try BoundedQuantity.mul(signed_a, signed_b);
    try std.testing.expectApproxEqAbs(@as(f64, -12), product.lower_si, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 15), product.upper_si, 1e-12);

    const numerator = try BoundedQuantity.fromBounds(4, 8, q.SI.metre);
    const negative_denominator = try BoundedQuantity.fromBounds(-4, -2, q.SI.second);
    const quotient = try BoundedQuantity.div(numerator, negative_denominator);
    try std.testing.expectApproxEqAbs(@as(f64, -4), quotient.lower_si, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, -1), quotient.upper_si, 1e-12);
}

test "division rejects denominator intervals containing zero" {
    const numerator = try BoundedQuantity.fromBounds(4, 8, q.SI.metre);
    const denominator = try BoundedQuantity.fromBounds(1, 2, q.SI.second);
    const ratio = try BoundedQuantity.div(numerator, denominator);
    try std.testing.expectApproxEqAbs(@as(f64, 2), ratio.lower_si, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 8), ratio.upper_si, 1e-12);

    const crossing_zero = try BoundedQuantity.fromBounds(-1, 1, q.SI.second);
    try std.testing.expectError(error.IntervalContainsZero, BoundedQuantity.div(numerator, crossing_zero));
}

test "invalid bounds, negative uncertainty and dimension mismatch are rejected" {
    try std.testing.expectError(error.InvalidBounds, BoundedQuantity.fromBounds(2, 1, q.SI.metre));
    try std.testing.expectError(error.NegativeUncertainty, BoundedQuantity.around(1, -0.1, q.SI.metre));

    const length = try BoundedQuantity.fromBounds(1, 2, q.SI.metre);
    const time = try BoundedQuantity.fromBounds(1, 2, q.SI.second);
    try std.testing.expectError(error.DimensionMismatch, BoundedQuantity.add(length, time));
}


/// Exact interval over bounded rationals. Unlike BoundedQuantity, this type
/// performs no floating-point conversion and makes no outward-rounding claim:
/// each endpoint is an exact rational, subject to Rational's checked bounds.
pub const ExactBoundedQuantityError = q.ExactQuantityError || error{
    InvalidBounds,
    NegativeUncertainty,
    IntervalContainsZero,
};

pub const ExactBoundedQuantity = struct {
    lower_si: rational.Rational,
    upper_si: rational.Rational,
    dimension: q.Dimension,

    pub fn fromBounds(
        lower: rational.Rational,
        upper: rational.Rational,
        unit: q.Unit,
    ) ExactBoundedQuantityError!ExactBoundedQuantity {
        if (lower.compare(upper) == .gt) return error.InvalidBounds;
        const lo = try q.ExactQuantity.from(lower, unit);
        const hi = try q.ExactQuantity.from(upper, unit);
        return .{ .lower_si = lo.si_value, .upper_si = hi.si_value, .dimension = unit.dimension };
    }

    pub fn around(
        value: rational.Rational,
        absolute_radius: rational.Rational,
        unit: q.Unit,
    ) ExactBoundedQuantityError!ExactBoundedQuantity {
        if (absolute_radius.compare(rational.Rational.zero) == .lt)
            return error.NegativeUncertainty;
        return fromBounds(
            try rational.Rational.sub(value, absolute_radius),
            try rational.Rational.add(value, absolute_radius),
            unit,
        );
    }

    pub fn in(
        self: ExactBoundedQuantity,
        unit: q.Unit,
    ) ExactBoundedQuantityError!struct { lower: rational.Rational, upper: rational.Rational } {
        const lower = try (q.ExactQuantity{
            .si_value = self.lower_si,
            .dimension = self.dimension,
        }).in(unit);
        const upper = try (q.ExactQuantity{
            .si_value = self.upper_si,
            .dimension = self.dimension,
        }).in(unit);
        return .{ .lower = lower, .upper = upper };
    }

    /// Inclusive membership test for a value already expressed in canonical SI units.
    /// Use containsIn when the input is expressed in a named unit.
    pub fn contains(self: ExactBoundedQuantity, value_si: rational.Rational) bool {
        return value_si.compare(self.lower_si) != .lt and value_si.compare(self.upper_si) != .gt;
    }

    /// Inclusive membership test with explicit unit conversion and dimension checking.
    pub fn containsIn(
        self: ExactBoundedQuantity,
        value: rational.Rational,
        unit: q.Unit,
    ) ExactBoundedQuantityError!bool {
        const exact_value = try q.ExactQuantity.from(value, unit);
        if (!self.dimension.eql(exact_value.dimension)) return error.DimensionMismatch;
        return self.contains(exact_value.si_value);
    }

    /// Whether two intervals of the same dimension share at least one point.
    /// Touching closed endpoints count as an intersection.
    pub fn intersects(self: ExactBoundedQuantity, other: ExactBoundedQuantity) ExactBoundedQuantityError!bool {
        try exactSameDimension(self, other);
        return self.lower_si.compare(other.upper_si) != .gt and
            other.lower_si.compare(self.upper_si) != .gt;
    }

    /// Exact closed-interval intersection; null denotes disjoint intervals.
    pub fn intersection(self: ExactBoundedQuantity, other: ExactBoundedQuantity) ExactBoundedQuantityError!?ExactBoundedQuantity {
        try exactSameDimension(self, other);
        const lower = if (self.lower_si.compare(other.lower_si) == .gt) self.lower_si else other.lower_si;
        const upper = if (self.upper_si.compare(other.upper_si) == .lt) self.upper_si else other.upper_si;
        if (lower.compare(upper) == .gt) return null;
        return .{ .lower_si = lower, .upper_si = upper, .dimension = self.dimension };
    }

    pub fn add(a: ExactBoundedQuantity, b: ExactBoundedQuantity) ExactBoundedQuantityError!ExactBoundedQuantity {
        try exactSameDimension(a, b);
        return exactChecked(
            try rational.Rational.add(a.lower_si, b.lower_si),
            try rational.Rational.add(a.upper_si, b.upper_si),
            a.dimension,
        );
    }

    pub fn sub(a: ExactBoundedQuantity, b: ExactBoundedQuantity) ExactBoundedQuantityError!ExactBoundedQuantity {
        try exactSameDimension(a, b);
        return exactChecked(
            try rational.Rational.sub(a.lower_si, b.upper_si),
            try rational.Rational.sub(a.upper_si, b.lower_si),
            a.dimension,
        );
    }

    pub fn mul(a: ExactBoundedQuantity, b: ExactBoundedQuantity) ExactBoundedQuantityError!ExactBoundedQuantity {
        const dimension = try a.dimension.mul(b.dimension);
        const products = [_]rational.WideRational{
            rational.Rational.mulWide(a.lower_si, b.lower_si),
            rational.Rational.mulWide(a.lower_si, b.upper_si),
            rational.Rational.mulWide(a.upper_si, b.lower_si),
            rational.Rational.mulWide(a.upper_si, b.upper_si),
        };
        return exactChecked(
            try min4Wide(products).toRational(),
            try max4Wide(products).toRational(),
            dimension,
        );
    }

    pub fn div(a: ExactBoundedQuantity, b: ExactBoundedQuantity) ExactBoundedQuantityError!ExactBoundedQuantity {
        if (b.lower_si.compare(rational.Rational.zero) != .gt and
            b.upper_si.compare(rational.Rational.zero) != .lt)
            return error.IntervalContainsZero;
        const dimension = try a.dimension.div(b.dimension);
        const quotients = [_]rational.WideRational{
            try rational.Rational.divWide(a.lower_si, b.lower_si),
            try rational.Rational.divWide(a.lower_si, b.upper_si),
            try rational.Rational.divWide(a.upper_si, b.lower_si),
            try rational.Rational.divWide(a.upper_si, b.upper_si),
        };
        return exactChecked(
            try min4Wide(quotients).toRational(),
            try max4Wide(quotients).toRational(),
            dimension,
        );
    }
};

fn exactSameDimension(a: ExactBoundedQuantity, b: ExactBoundedQuantity) ExactBoundedQuantityError!void {
    if (!a.dimension.eql(b.dimension)) return error.DimensionMismatch;
}

fn exactChecked(
    lower: rational.Rational,
    upper: rational.Rational,
    dimension: q.Dimension,
) ExactBoundedQuantityError!ExactBoundedQuantity {
    if (lower.compare(upper) == .gt) return error.InvalidBounds;
    return .{ .lower_si = lower, .upper_si = upper, .dimension = dimension };
}

fn min4Wide(values: [4]rational.WideRational) rational.WideRational {
    var result = values[0];
    for (values[1..]) |value| {
        if (value.compare(result) == .lt) result = value;
    }
    return result;
}

fn max4Wide(values: [4]rational.WideRational) rational.WideRational {
    var result = values[0];
    for (values[1..]) |value| {
        if (value.compare(result) == .gt) result = value;
    }
    return result;
}

test "exact intervals preserve rational SI bounds and unit conversions" {
    const one = rational.Rational.one;
    const two = rational.Rational.fromInt(2);
    const interval = try ExactBoundedQuantity.fromBounds(one, two, q.SI.kilometre);
    const metres = try interval.in(q.SI.metre);
    try std.testing.expect(metres.lower.eql(rational.Rational.fromInt(1000)));
    try std.testing.expect(metres.upper.eql(rational.Rational.fromInt(2000)));
}

test "exact interval arithmetic uses endpoint extrema" {
    const a = try ExactBoundedQuantity.fromBounds(
        try rational.Rational.init(-2, 1),
        try rational.Rational.init(3, 1),
        q.SI.metre,
    );
    const b = try ExactBoundedQuantity.fromBounds(
        try rational.Rational.init(-4, 1),
        try rational.Rational.init(5, 1),
        q.SI.second,
    );
    const product = try ExactBoundedQuantity.mul(a, b);
    try std.testing.expect(product.lower_si.eql(rational.Rational.fromInt(-12)));
    try std.testing.expect(product.upper_si.eql(rational.Rational.fromInt(15)));
}

test "exact interval multiplication narrows only final extrema" {
    const p = @as(u64, 1) << 63;
    const a = try ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(-1),
        try rational.Rational.init(-1, p),
        q.SI.one,
    );
    const b = try ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(-1),
        try rational.Rational.init(1, 2),
        q.SI.one,
    );
    const product = try ExactBoundedQuantity.mul(a, b);
    try std.testing.expect(product.lower_si.eql(try rational.Rational.init(-1, 2)));
    try std.testing.expect(product.upper_si.eql(rational.Rational.one));
}

test "exact interval division narrows only final extrema" {
    const p = @as(u64, 1) << 63;
    const a = try ExactBoundedQuantity.fromBounds(
        rational.Rational.zero,
        try rational.Rational.init(1, p),
        q.SI.one,
    );
    const b = try ExactBoundedQuantity.fromBounds(
        rational.Rational.one,
        rational.Rational.fromInt(2),
        q.SI.one,
    );
    const quotient = try ExactBoundedQuantity.div(a, b);
    try std.testing.expect(quotient.lower_si.eql(rational.Rational.zero));
    try std.testing.expect(quotient.upper_si.eql(try rational.Rational.init(1, p)));
}

test "exact interval division rejects zero and handles negative denominator" {
    const numerator = try ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(4), rational.Rational.fromInt(8), q.SI.metre,
    );
    const denominator = try ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(-4), rational.Rational.fromInt(-2), q.SI.second,
    );
    const quotient = try ExactBoundedQuantity.div(numerator, denominator);
    try std.testing.expect(quotient.lower_si.eql(rational.Rational.fromInt(-4)));
    try std.testing.expect(quotient.upper_si.eql(rational.Rational.fromInt(-1)));

    const crosses_zero = try ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(-1), rational.Rational.one, q.SI.second,
    );
    try std.testing.expectError(error.IntervalContainsZero, ExactBoundedQuantity.div(numerator, crosses_zero));
}

test "exact intervals reject invalid order, negative radius and incompatible dimensions" {
    try std.testing.expectError(error.InvalidBounds, ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(2), rational.Rational.one, q.SI.metre,
    ));
    try std.testing.expectError(error.NegativeUncertainty, ExactBoundedQuantity.around(
        rational.Rational.one, try rational.Rational.init(-1, 2), q.SI.metre,
    ));
    const length = try ExactBoundedQuantity.fromBounds(
        rational.Rational.one, rational.Rational.fromInt(2), q.SI.metre,
    );
    const time = try ExactBoundedQuantity.fromBounds(
        rational.Rational.one, rational.Rational.fromInt(2), q.SI.second,
    );
    try std.testing.expectError(error.DimensionMismatch, ExactBoundedQuantity.add(length, time));
}


test "exact interval addition, subtraction and around remain rational" {
    const a = try ExactBoundedQuantity.fromBounds(
        try rational.Rational.init(1, 3),
        try rational.Rational.init(2, 3),
        q.SI.metre,
    );
    const b = try ExactBoundedQuantity.fromBounds(
        try rational.Rational.init(1, 6),
        try rational.Rational.init(1, 2),
        q.SI.metre,
    );
    const sum = try ExactBoundedQuantity.add(a, b);
    try std.testing.expect(sum.lower_si.eql(try rational.Rational.init(1, 2)));
    try std.testing.expect(sum.upper_si.eql(try rational.Rational.init(7, 6)));

    const difference = try ExactBoundedQuantity.sub(a, b);
    try std.testing.expect(difference.lower_si.eql(try rational.Rational.init(-1, 6)));
    try std.testing.expect(difference.upper_si.eql(try rational.Rational.init(1, 2)));

    const around = try ExactBoundedQuantity.around(
        try rational.Rational.init(1, 2),
        try rational.Rational.init(1, 6),
        q.SI.metre,
    );
    try std.testing.expect(around.lower_si.eql(try rational.Rational.init(1, 3)));
    try std.testing.expect(around.upper_si.eql(try rational.Rational.init(2, 3)));
}

test "exact interval arithmetic propagates bounded rational overflow" {
    const maximum = rational.Rational.fromInt(std.math.maxInt(i64));
    const a = try ExactBoundedQuantity.fromBounds(maximum, maximum, q.SI.one);
    const one = try ExactBoundedQuantity.fromBounds(
        rational.Rational.one, rational.Rational.one, q.SI.one,
    );
    try std.testing.expectError(error.Overflow, ExactBoundedQuantity.add(a, one));
}


test "exact interval membership and intersection include closed endpoints" {
    const left = try ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(1),
        rational.Rational.fromInt(3),
        q.SI.metre,
    );
    const touching = try ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(3),
        rational.Rational.fromInt(5),
        q.SI.metre,
    );
    const disjoint = try ExactBoundedQuantity.fromBounds(
        rational.Rational.fromInt(4),
        rational.Rational.fromInt(6),
        q.SI.metre,
    );

    try std.testing.expect(left.contains(rational.Rational.fromInt(1)));
    try std.testing.expect(left.contains(rational.Rational.fromInt(3)));
    try std.testing.expect(!left.contains(rational.Rational.fromInt(4)));
    try std.testing.expect(try left.intersects(touching));
    try std.testing.expect(!(try left.intersects(disjoint)));

    const shared = (try left.intersection(touching)).?;
    try std.testing.expect(shared.lower_si.eql(rational.Rational.fromInt(3)));
    try std.testing.expect(shared.upper_si.eql(rational.Rational.fromInt(3)));
    try std.testing.expect((try left.intersection(disjoint)) == null);
}

test "exact interval membership converts units and rejects dimension mismatch" {
    const interval = try ExactBoundedQuantity.fromBounds(
        rational.Rational.one,
        rational.Rational.fromInt(2),
        q.SI.kilometre,
    );
    try std.testing.expect(try interval.containsIn(rational.Rational.fromInt(1500), q.SI.metre));
    try std.testing.expect(!(try interval.containsIn(rational.Rational.fromInt(3), q.SI.kilometre)));
    try std.testing.expectError(
        error.DimensionMismatch,
        interval.containsIn(rational.Rational.one, q.SI.second),
    );
}

test "exact interval intersection rejects incompatible dimensions" {
    const length = try ExactBoundedQuantity.fromBounds(
        rational.Rational.zero,
        rational.Rational.one,
        q.SI.metre,
    );
    const time = try ExactBoundedQuantity.fromBounds(
        rational.Rational.zero,
        rational.Rational.one,
        q.SI.second,
    );
    try std.testing.expectError(error.DimensionMismatch, length.intersects(time));
    try std.testing.expectError(error.DimensionMismatch, length.intersection(time));
}
