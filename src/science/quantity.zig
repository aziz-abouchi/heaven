//! Dimension-safe scientific quantities.
//!
//! Scope: SI base dimensions and multiplicative units only. Affine units
//! (for example Celsius), uncertainty propagation and parsing are deliberately
//! outside this first slice. Values are stored in canonical SI units.

const std = @import("std");

pub const DimensionError = error{ DimensionOverflow };
pub const QuantityError = error{
    InvalidScale,
    NonFinite,
    DimensionMismatch,
    DivisionByZero,
} || DimensionError;

pub const Dimension = struct {
    /// SI base order: length, mass, time, electric current,
    /// thermodynamic temperature, amount, luminous intensity.
    exponents: [7]i8 = .{ 0, 0, 0, 0, 0, 0, 0 },

    pub const dimensionless = Dimension{};

    pub fn eql(a: Dimension, b: Dimension) bool {
        return std.mem.eql(i8, &a.exponents, &b.exponents);
    }

    fn combine(a: Dimension, b: Dimension, sign: i8) DimensionError!Dimension {
        var result = a;
        for (0..result.exponents.len) |index| {
            const value: i16 = @as(i16, a.exponents[index]) +
                @as(i16, sign) * @as(i16, b.exponents[index]);
            if (value < std.math.minInt(i8) or value > std.math.maxInt(i8))
                return error.DimensionOverflow;
            result.exponents[index] = @intCast(value);
        }
        return result;
    }

    pub fn mul(a: Dimension, b: Dimension) DimensionError!Dimension {
        return a.combine(b, 1);
    }

    pub fn div(a: Dimension, b: Dimension) DimensionError!Dimension {
        return a.combine(b, -1);
    }
};

pub const Unit = struct {
    symbol: []const u8,
    dimension: Dimension,
    scale_num: u64 = 1,
    scale_den: u64 = 1,

    pub fn validate(self: Unit) error{InvalidScale}!void {
        if (self.scale_num == 0 or self.scale_den == 0) return error.InvalidScale;
    }

    fn scale(self: Unit) f64 {
        return @as(f64, @floatFromInt(self.scale_num)) /
            @as(f64, @floatFromInt(self.scale_den));
    }
};

pub const Quantity = struct {
    /// Canonical SI value. Dimension is part of the value's semantic identity.
    si_value: f64,
    dimension: Dimension,

    pub fn from(value: f64, unit: Unit) QuantityError!Quantity {
        try unit.validate();
        if (!std.math.isFinite(value)) return error.NonFinite;
        const canonical = value * unit.scale();
        if (!std.math.isFinite(canonical)) return error.NonFinite;
        return .{ .si_value = canonical, .dimension = unit.dimension };
    }

    pub fn in(self: Quantity, unit: Unit) QuantityError!f64 {
        try unit.validate();
        if (!self.dimension.eql(unit.dimension)) return error.DimensionMismatch;
        const value = self.si_value / unit.scale();
        if (!std.math.isFinite(value)) return error.NonFinite;
        return value;
    }

    pub fn add(a: Quantity, b: Quantity) QuantityError!Quantity {
        if (!a.dimension.eql(b.dimension)) return error.DimensionMismatch;
        const value = a.si_value + b.si_value;
        if (!std.math.isFinite(value)) return error.NonFinite;
        return .{ .si_value = value, .dimension = a.dimension };
    }

    pub fn sub(a: Quantity, b: Quantity) QuantityError!Quantity {
        if (!a.dimension.eql(b.dimension)) return error.DimensionMismatch;
        const value = a.si_value - b.si_value;
        if (!std.math.isFinite(value)) return error.NonFinite;
        return .{ .si_value = value, .dimension = a.dimension };
    }

    pub fn mul(a: Quantity, b: Quantity) QuantityError!Quantity {
        const value = a.si_value * b.si_value;
        if (!std.math.isFinite(value)) return error.NonFinite;
        return .{ .si_value = value, .dimension = try a.dimension.mul(b.dimension) };
    }

    pub fn div(a: Quantity, b: Quantity) QuantityError!Quantity {
        if (b.si_value == 0) return error.DivisionByZero;
        const value = a.si_value / b.si_value;
        if (!std.math.isFinite(value)) return error.NonFinite;
        return .{ .si_value = value, .dimension = try a.dimension.div(b.dimension) };
    }
};

pub const SI = struct {
    pub const one = Unit{ .symbol = "1", .dimension = .dimensionless };
    pub const metre = Unit{ .symbol = "m", .dimension = .{ .exponents = .{ 1, 0, 0, 0, 0, 0, 0 } } };
    pub const kilometre = Unit{ .symbol = "km", .dimension = metre.dimension, .scale_num = 1000 };
    pub const centimetre = Unit{ .symbol = "cm", .dimension = metre.dimension, .scale_num = 1, .scale_den = 100 };
    pub const kilogram = Unit{ .symbol = "kg", .dimension = .{ .exponents = .{ 0, 1, 0, 0, 0, 0, 0 } } };
    pub const second = Unit{ .symbol = "s", .dimension = .{ .exponents = .{ 0, 0, 1, 0, 0, 0, 0 } } };
    pub const ampere = Unit{ .symbol = "A", .dimension = .{ .exponents = .{ 0, 0, 0, 1, 0, 0, 0 } } };
    pub const kelvin = Unit{ .symbol = "K", .dimension = .{ .exponents = .{ 0, 0, 0, 0, 1, 0, 0 } } };
    pub const mole = Unit{ .symbol = "mol", .dimension = .{ .exponents = .{ 0, 0, 0, 0, 0, 1, 0 } } };
    pub const candela = Unit{ .symbol = "cd", .dimension = .{ .exponents = .{ 0, 0, 0, 0, 0, 0, 1 } } };

    pub const metre_per_second = Unit{
        .symbol = "m/s",
        .dimension = .{ .exponents = .{ 1, 0, -1, 0, 0, 0, 0 } },
    };
    pub const newton = Unit{
        .symbol = "N",
        .dimension = .{ .exponents = .{ 1, 1, -2, 0, 0, 0, 0 } },
    };
};

test "SI conversion uses canonical values and exact scale ratios" {
    const one_km = try Quantity.from(1, SI.kilometre);
    try std.testing.expectApproxEqAbs(@as(f64, 1000), try one_km.in(SI.metre), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 100000), try one_km.in(SI.centimetre), 1e-9);
}

test "addition accepts compatible units and rejects incompatible dimensions" {
    const one_km = try Quantity.from(1, SI.kilometre);
    const five_hundred_m = try Quantity.from(500, SI.metre);
    const sum = try Quantity.add(one_km, five_hundred_m);
    try std.testing.expectApproxEqAbs(@as(f64, 1.5), try sum.in(SI.kilometre), 1e-12);

    const one_second = try Quantity.from(1, SI.second);
    try std.testing.expectError(error.DimensionMismatch, Quantity.add(one_km, one_second));
}

test "multiplication and division compose dimensions" {
    const distance = try Quantity.from(120, SI.metre);
    const duration = try Quantity.from(10, SI.second);
    const speed = try Quantity.div(distance, duration);
    try std.testing.expect(speed.dimension.eql(SI.metre_per_second.dimension));
    try std.testing.expectApproxEqAbs(@as(f64, 12), try speed.in(SI.metre_per_second), 1e-12);

    const mass = try Quantity.from(2, SI.kilogram);
    const acceleration = try Quantity.from(3, Unit{
        .symbol = "m/s^2",
        .dimension = .{ .exponents = .{ 1, 0, -2, 0, 0, 0, 0 } },
    });
    const force = try Quantity.mul(mass, acceleration);
    try std.testing.expect(force.dimension.eql(SI.newton.dimension));
    try std.testing.expectApproxEqAbs(@as(f64, 6), force.si_value, 1e-12);
}

test "invalid scales, zero division, non-finite values and exponent overflow are rejected" {
    const invalid = Unit{ .symbol = "bad", .dimension = .dimensionless, .scale_num = 0 };
    try std.testing.expectError(error.InvalidScale, Quantity.from(1, invalid));

    const one = try Quantity.from(1, SI.one);
    const zero = try Quantity.from(0, SI.one);
    try std.testing.expectError(error.DivisionByZero, Quantity.div(one, zero));
    try std.testing.expectError(error.NonFinite, Quantity.from(std.math.inf(f64), SI.one));

    const maximal = Dimension{ .exponents = .{ std.math.maxInt(i8), 0, 0, 0, 0, 0, 0 } };
    try std.testing.expectError(error.DimensionOverflow, maximal.mul(SI.metre.dimension));
}
