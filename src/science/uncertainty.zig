//! Conservative interval uncertainty for dimensioned scientific quantities.
//!
//! This models bounded uncertainty, not probability distributions or standard
//! deviations. Bounds are stored in canonical SI units. Floating-point
//! operations are finite-checked; outward rounding is not yet guaranteed.

const std = @import("std");
const q = @import("quantity.zig");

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
