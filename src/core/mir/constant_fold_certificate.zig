//! Independent checker for local MIR constant-folding certificates.
//!
//! This validates one arithmetic/bitwise rewrite witness. It does not prove
//! that a compiler pass selected the right input instruction or preserved
//! the surrounding program semantics; those require a separate binding proof.
const std = @import("std");

pub const Op = enum {
    add,
    sub,
    mul,
    div_trunc,
    rem,
    bit_and,
    bit_or,
    shift_left,
    shift_right_arithmetic,
    compare_lt,
    compare_eq,
};

pub const Certificate = struct {
    op: Op,
    lhs: i64,
    rhs: i64,
    result: i64,
};

pub const VerifyError = error{
    ArithmeticOverflow,
    DivisionByZero,
    InvalidShift,
    ResultMismatch,
};

/// Recompute the operation under the current MIR i64 profile.
/// Overflow and invalid arithmetic are rejected, never silently wrapped.
pub fn evaluate(op: Op, lhs: i64, rhs: i64) VerifyError!i64 {
    return switch (op) {
        .add => std.math.add(i64, lhs, rhs) catch error.ArithmeticOverflow,
        .sub => std.math.sub(i64, lhs, rhs) catch error.ArithmeticOverflow,
        .mul => std.math.mul(i64, lhs, rhs) catch error.ArithmeticOverflow,
        .div_trunc => blk: {
            if (rhs == 0) return error.DivisionByZero;
            if (lhs == std.math.minInt(i64) and rhs == -1) return error.ArithmeticOverflow;
            break :blk @divTrunc(lhs, rhs);
        },
        .rem => blk: {
            if (rhs == 0) return error.DivisionByZero;
            if (lhs == std.math.minInt(i64) and rhs == -1) return error.ArithmeticOverflow;
            break :blk @rem(lhs, rhs);
        },
        .bit_and => lhs & rhs,
        .bit_or => lhs | rhs,
        .shift_left => blk: {
            if (rhs < 0 or rhs >= 64) return error.InvalidShift;
            break :blk lhs << @as(u6, @intCast(rhs));
        },
        .shift_right_arithmetic => blk: {
            if (rhs < 0 or rhs >= 64) return error.InvalidShift;
            break :blk lhs >> @as(u6, @intCast(rhs));
        },
        .compare_lt => if (lhs < rhs) 1 else 0,
        .compare_eq => if (lhs == rhs) 1 else 0,
    };
}

/// Accept a certificate only when its claimed result matches the independent
/// recomputation. The caller must separately bind this witness to actual IR.
pub fn verify(certificate: Certificate) VerifyError!void {
    const expected = try evaluate(certificate.op, certificate.lhs, certificate.rhs);
    if (expected != certificate.result) return error.ResultMismatch;
}

test "constant-fold certificate accepts exact arithmetic witnesses" {
    try verify(.{ .op = .add, .lhs = 20, .rhs = 22, .result = 42 });
    try verify(.{ .op = .sub, .lhs = 20, .rhs = 22, .result = -2 });
    try verify(.{ .op = .mul, .lhs = -7, .rhs = 6, .result = -42 });
    try verify(.{ .op = .div_trunc, .lhs = -7, .rhs = 3, .result = -2 });
    try verify(.{ .op = .rem, .lhs = -7, .rhs = 3, .result = -1 });
    try verify(.{ .op = .bit_and, .lhs = 0b1100, .rhs = 0b1010, .result = 0b1000 });
    try verify(.{ .op = .bit_or, .lhs = 0b1100, .rhs = 0b1010, .result = 0b1110 });
    try verify(.{ .op = .shift_left, .lhs = 3, .rhs = 4, .result = 48 });
    try verify(.{ .op = .shift_right_arithmetic, .lhs = -32, .rhs = 2, .result = -8 });
    try verify(.{ .op = .compare_lt, .lhs = 1, .rhs = 2, .result = 1 });
    try verify(.{ .op = .compare_eq, .lhs = 2, .rhs = 2, .result = 1 });
}

test "constant-fold certificate rejects a forged result" {
    try std.testing.expectError(error.ResultMismatch, verify(.{
        .op = .add, .lhs = 20, .rhs = 22, .result = 41,
    }));
}

test "constant-fold certificate rejects overflow and invalid arithmetic" {
    try std.testing.expectError(error.ArithmeticOverflow, evaluate(.add, std.math.maxInt(i64), 1));
    try std.testing.expectError(error.ArithmeticOverflow, evaluate(.mul, std.math.maxInt(i64), 2));
    try std.testing.expectError(error.ArithmeticOverflow, evaluate(.div_trunc, std.math.minInt(i64), -1));
    try std.testing.expectError(error.DivisionByZero, evaluate(.div_trunc, 1, 0));
    try std.testing.expectError(error.DivisionByZero, evaluate(.rem, 1, 0));
    try std.testing.expectError(error.InvalidShift, evaluate(.shift_left, 1, 64));
    try std.testing.expectError(error.InvalidShift, evaluate(.shift_right_arithmetic, 1, -1));
}
