//! Exact reduced rational arithmetic for compile-time and scientific domains.
//!
//! Numerators use i64 and denominators use positive u64. Operations cancel
//! common factors before multiplication and report overflow rather than
//! silently rounding. This is a bounded exact domain, not arbitrary precision.

const std = @import("std");

pub const RationalError = error{
    DivisionByZero,
    Overflow,
};

pub const Rational = struct {
    numerator: i64,
    denominator: u64,

    pub const zero = Rational{ .numerator = 0, .denominator = 1 };
    pub const one = Rational{ .numerator = 1, .denominator = 1 };

    pub fn init(numerator: i64, denominator: u64) RationalError!Rational {
        if (denominator == 0) return error.DivisionByZero;
        if (numerator == 0) return zero;
        const divisor = gcd(magnitude(numerator), denominator);
        return .{
            .numerator = divideSigned(numerator, divisor),
            .denominator = denominator / divisor,
        };
    }

    pub fn fromInt(value: i64) Rational {
        return .{ .numerator = value, .denominator = 1 };
    }

    pub fn eql(a: Rational, b: Rational) bool {
        return a.numerator == b.numerator and a.denominator == b.denominator;
    }

    pub fn compare(a: Rational, b: Rational) std.math.Order {
        const left = @as(i128, a.numerator) * @as(i128, b.denominator);
        const right = @as(i128, b.numerator) * @as(i128, a.denominator);
        return if (left < right) .lt else if (left > right) .gt else .eq;
    }

    pub fn add(a: Rational, b: Rational) RationalError!Rational {
        const common = gcd(a.denominator, b.denominator);
        const a_factor = b.denominator / common;
        const b_factor = a.denominator / common;
        const left = @as(i128, a.numerator) * @as(i128, a_factor);
        const right = @as(i128, b.numerator) * @as(i128, b_factor);
        const sum = std.math.add(i128, left, right) catch return error.Overflow;
        const denominator = @as(u128, a.denominator) * @as(u128, a_factor);
        return normalizeWide(sum, denominator);
    }

    pub fn sub(a: Rational, b: Rational) RationalError!Rational {
        const common = gcd(a.denominator, b.denominator);
        const a_factor = b.denominator / common;
        const b_factor = a.denominator / common;
        const left = @as(i128, a.numerator) * @as(i128, a_factor);
        const right = @as(i128, b.numerator) * @as(i128, b_factor);
        const difference = std.math.sub(i128, left, right) catch return error.Overflow;
        const denominator = @as(u128, a.denominator) * @as(u128, a_factor);
        return normalizeWide(difference, denominator);
    }

    pub fn mul(a: Rational, b: Rational) RationalError!Rational {
        if (a.numerator == 0 or b.numerator == 0) return zero;
        const cancel_a = gcd(magnitude(a.numerator), b.denominator);
        const cancel_b = gcd(magnitude(b.numerator), a.denominator);
        const a_num = divideSigned(a.numerator, cancel_a);
        const b_num = divideSigned(b.numerator, cancel_b);
        const a_den = a.denominator / cancel_b;
        const b_den = b.denominator / cancel_a;
        const numerator = try checkedI64(@as(i128, a_num) * @as(i128, b_num));
        const denominator = try checkedU64(@as(u128, a_den) * @as(u128, b_den));
        return init(numerator, denominator);
    }

    pub fn div(a: Rational, b: Rational) RationalError!Rational {
        if (b.numerator == 0) return error.DivisionByZero;
        if (a.numerator == 0) return zero;
        const cancel_num = gcd(magnitude(a.numerator), magnitude(b.numerator));
        const cancel_den = gcd(a.denominator, b.denominator);
        const a_num = divideSigned(a.numerator, cancel_num);
        const b_num_magnitude = magnitude(b.numerator) / cancel_num;
        const b_den = b.denominator / cancel_den;
        const a_den = a.denominator / cancel_den;
        var numerator = @as(i128, a_num) * @as(i128, b_den);
        if (b.numerator < 0) numerator = -numerator;
        const denominator = try checkedU64(@as(u128, a_den) * @as(u128, b_num_magnitude));
        return init(try checkedI64(numerator), denominator);
    }

    /// Exact wide product for algorithms that must compare candidates before
    /// deciding which bounded endpoints survive.
    pub fn mulWide(a: Rational, b: Rational) WideRational {
        return .{
            .numerator = @as(i128, a.numerator) * @as(i128, b.numerator),
            .denominator = @as(u128, a.denominator) * @as(u128, b.denominator),
        };
    }

    /// Exact wide quotient. The denominator is positive and non-zero.
    pub fn divWide(a: Rational, b: Rational) RationalError!WideRational {
        if (b.numerator == 0) return error.DivisionByZero;
        var numerator = @as(i128, a.numerator) * @as(i128, b.denominator);
        if (b.numerator < 0) numerator = -numerator;
        return .{
            .numerator = numerator,
            .denominator = @as(u128, a.denominator) * @as(u128, magnitude(b.numerator)),
        };
    }

    pub fn neg(self: Rational) RationalError!Rational {
        if (self.numerator == std.math.minInt(i64)) return error.Overflow;
        return .{ .numerator = -self.numerator, .denominator = self.denominator };
    }

    pub fn toF64(self: Rational) f64 {
        return @as(f64, @floatFromInt(self.numerator)) /
            @as(f64, @floatFromInt(self.denominator));
    }
};


/// Intermediate exact fraction. It intentionally permits wider bounds than
/// Rational so callers can select extrema before narrowing the final result.
pub const WideRational = struct {
    numerator: i128,
    denominator: u128,

    pub fn compare(a: WideRational, b: WideRational) std.math.Order {
        if (a.numerator < 0 and b.numerator >= 0) return .lt;
        if (a.numerator >= 0 and b.numerator < 0) return .gt;
        const order = comparePositiveFractions(
            magnitude128(a.numerator), a.denominator,
            magnitude128(b.numerator), b.denominator,
        );
        return if (a.numerator < 0) reverseOrder(order) else order;
    }

    pub fn toRational(self: WideRational) RationalError!Rational {
        return normalizeWide(self.numerator, self.denominator);
    }
};

fn reverseOrder(order: std.math.Order) std.math.Order {
    return switch (order) {
        .lt => .gt,
        .eq => .eq,
        .gt => .lt,
    };
}

/// Compare non-negative fractions without cross multiplication, which would
/// require a wider integer type than the u128 operands.
fn comparePositiveFractions(
    left_n: u128,
    left_d: u128,
    right_n: u128,
    right_d: u128,
) std.math.Order {
    var ln = left_n;
    var ld = left_d;
    var rn = right_n;
    var rd = right_d;
    var reversed = false;
    while (true) {
        const lq = ln / ld;
        const rq = rn / rd;
        if (lq != rq) {
            const order: std.math.Order = if (lq < rq) .lt else .gt;
            return if (reversed) reverseOrder(order) else order;
        }
        const lr = ln % ld;
        const rr = rn % rd;
        if (lr == 0 or rr == 0) {
            const order: std.math.Order = if (lr == rr) .eq else if (lr == 0) .lt else .gt;
            return if (reversed) reverseOrder(order) else order;
        }
        ln = ld;
        ld = lr;
        rn = rd;
        rd = rr;
        reversed = !reversed;
    }
}

fn magnitude(value: i64) u64 {
    if (value >= 0) return @intCast(value);
    return @as(u64, @intCast(-(value + 1))) + 1;
}

fn divideSigned(value: i64, divisor: u64) i64 {
    const quotient = magnitude(value) / divisor;
    if (value >= 0) return @intCast(quotient);
    if (quotient == (@as(u64, 1) << 63)) return std.math.minInt(i64);
    return -@as(i64, @intCast(quotient));
}

fn gcd(a: u64, b: u64) u64 {
    var x = a;
    var y = b;
    while (y != 0) {
        const remainder = x % y;
        x = y;
        y = remainder;
    }
    return if (x == 0) 1 else x;
}

fn magnitude128(value: i128) u128 {
    if (value >= 0) return @intCast(value);
    return @as(u128, @intCast(-(value + 1))) + 1;
}

fn gcd128(a: u128, b: u128) u128 {
    var x = a;
    var y = b;
    while (y != 0) {
        const remainder = x % y;
        x = y;
        y = remainder;
    }
    return if (x == 0) 1 else x;
}

fn divideSigned128(value: i128, divisor: u128) i128 {
    const quotient = magnitude128(value) / divisor;
    if (value >= 0) return @intCast(quotient);
    if (quotient == (@as(u128, 1) << 127)) return std.math.minInt(i128);
    return -@as(i128, @intCast(quotient));
}

/// Reduce in the wide domain before checking the public i64/u64 representation.
/// This accepts results whose unreduced intermediate numerator/denominator are
/// outside the public bounds but whose canonical fraction fits.
fn normalizeWide(numerator: i128, denominator: u128) RationalError!Rational {
    if (denominator == 0) return error.DivisionByZero;
    if (numerator == 0) return Rational.zero;
    const divisor = gcd128(magnitude128(numerator), denominator);
    const reduced_numerator = divideSigned128(numerator, divisor);
    const reduced_denominator = denominator / divisor;
    return .{
        .numerator = try checkedI64(reduced_numerator),
        .denominator = try checkedU64(reduced_denominator),
    };
}

fn checkedI64(value: i128) RationalError!i64 {
    if (value < std.math.minInt(i64) or value > std.math.maxInt(i64)) return error.Overflow;
    return @intCast(value);
}

fn checkedU64(value: u128) RationalError!u64 {
    if (value > std.math.maxInt(u64)) return error.Overflow;
    return @intCast(value);
}

test "rational normalization and exact comparisons" {
    const half = try Rational.init(2, 4);
    try std.testing.expect(half.eql(try Rational.init(1, 2)));
    try std.testing.expectEqual(std.math.Order.lt, half.compare(Rational.one));
    try std.testing.expect((try Rational.init(-6, 9)).eql(try Rational.init(-2, 3)));
}

test "addition reduces wide intermediates before checking canonical bounds" {
    const x = try Rational.init(std.math.maxInt(i64), @as(u64, 1) << 63);
    const doubled = try Rational.add(x, x);
    try std.testing.expect(doubled.eql(try Rational.init(std.math.maxInt(i64), @as(u64, 1) << 62)));
}

test "subtraction reduces wide intermediates before checking canonical bounds" {
    const x = try Rational.init(std.math.maxInt(i64), @as(u64, 1) << 63);
    const negative_x = try Rational.neg(x);
    const doubled = try Rational.sub(x, negative_x);
    try std.testing.expect(doubled.eql(try Rational.init(std.math.maxInt(i64), @as(u64, 1) << 62)));
}

test "wide rational compares fractions without cross multiplication" {
    const tiny = Rational.mulWide(
        try Rational.init(-1, @as(u64, 1) << 63),
        try Rational.init(1, 2),
    );
    const half = Rational.mulWide(Rational.fromInt(-1), try Rational.init(1, 2));
    try std.testing.expectEqual(std.math.Order.gt, tiny.compare(half));
    try std.testing.expectEqual(std.math.Order.lt, half.compare(tiny));
}

test "wide rational narrows only after interval extrema are selected" {
    const p = @as(u64, 1) << 63;
    const a = try Rational.init(-1, 1);
    const a_hi = try Rational.init(-1, p);
    const b_hi = try Rational.init(1, 2);
    const non_extreme = Rational.mulWide(a_hi, b_hi);
    const minimum = Rational.mulWide(a, b_hi);
    try std.testing.expectError(error.Overflow, non_extreme.toRational());
    const minimum_rational = try minimum.toRational();
    try std.testing.expect(minimum_rational.eql(try Rational.init(-1, 2)));
}

test "wide rational comparison agrees with exact small cross products" {
    var an: i64 = -12;
    while (an <= 12) : (an += 1) {
        var ad: u64 = 1;
        while (ad <= 12) : (ad += 1) {
            var bn: i64 = -12;
            while (bn <= 12) : (bn += 1) {
                var bd: u64 = 1;
                while (bd <= 12) : (bd += 1) {
                    const left = WideRational{
                        .numerator = an,
                        .denominator = ad,
                    };
                    const right = WideRational{
                        .numerator = bn,
                        .denominator = bd,
                    };
                    const lhs = an * @as(i64, @intCast(bd));
                    const rhs = bn * @as(i64, @intCast(ad));
                    const expected: std.math.Order =
                        if (lhs < rhs) .lt else if (lhs > rhs) .gt else .eq;
                    try std.testing.expectEqual(expected, left.compare(right));
                }
            }
        }
    }
}

test "wide rational division keeps sign and delays narrowing" {
    const quotient = try Rational.divWide(
        try Rational.init(-1, @as(u64, 1) << 63),
        try Rational.init(-1, 2),
    );
    const narrowed = try quotient.toRational();
    try std.testing.expect(narrowed.eql(try Rational.init(2, @as(u64, 1) << 63)));
}

test "rational addition and subtraction stay exact" {
    const third = try Rational.init(1, 3);
    const sixth = try Rational.init(1, 6);
    try std.testing.expect((try Rational.add(third, sixth)).eql(try Rational.init(1, 2)));
    try std.testing.expect((try Rational.sub(third, sixth)).eql(try Rational.init(1, 6)));
    try std.testing.expect((try Rational.add(third, try Rational.init(-1, 3))).eql(Rational.zero));
}

test "rational multiplication and division cancel before overflow" {
    const product = try Rational.mul(try Rational.init(2, 3), try Rational.init(9, 4));
    try std.testing.expect(product.eql(try Rational.init(3, 2)));
    const quotient = try Rational.div(try Rational.init(-3, 5), try Rational.init(9, 10));
    try std.testing.expect(quotient.eql(try Rational.init(-2, 3)));
}

test "rational handles the minimum signed numerator" {
    const minimum = Rational.fromInt(std.math.minInt(i64));
    try std.testing.expect(minimum.eql(try Rational.init(std.math.minInt(i64), 1)));
    try std.testing.expectError(error.Overflow, minimum.neg());

    const half = try Rational.init(std.math.minInt(i64), 2);
    try std.testing.expect(half.eql(Rational.fromInt(-4_611_686_018_427_387_904)));
}

test "rational rejects zero denominator and checked overflow" {
    try std.testing.expectError(error.DivisionByZero, Rational.init(1, 0));
    try std.testing.expectError(error.DivisionByZero, Rational.div(Rational.one, Rational.zero));
    try std.testing.expectError(error.Overflow, Rational.add(
        Rational.fromInt(std.math.maxInt(i64)),
        Rational.one,
    ));
    try std.testing.expectError(error.Overflow, Rational.mul(
        Rational.fromInt(std.math.maxInt(i64)),
        Rational.fromInt(2),
    ));
}
