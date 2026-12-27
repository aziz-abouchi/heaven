//! Independent checker for local MIR constant-folding certificates.
//!
//! This validates one arithmetic/bitwise rewrite witness. It does not prove
//! that a compiler pass selected the right input instruction or preserved
//! the surrounding program semantics; those require a separate binding proof.
const std = @import("std");
const mir_types = @import("types.zig");
const Instr = mir_types.Instr;
const Reg = mir_types.Reg;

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
    ResultMismatch,
    UnsupportedInstruction,
    RegisterMismatch,
};

/// Recompute the operation under the current MIR i64 profile.
/// Add/sub/mul wrap modulo 2^64. Division errors are rejected; shift counts are masked to six bits.
pub fn evaluate(op: Op, lhs: i64, rhs: i64) VerifyError!i64 {
    return switch (op) {
        .add => lhs +% rhs,
        .sub => lhs -% rhs,
        .mul => lhs *% rhs,
        .div_trunc => blk: {
            if (rhs == 0) return error.DivisionByZero;
            if (lhs == std.math.minInt(i64) and rhs == -1) return error.ArithmeticOverflow;
            break :blk @divTrunc(lhs, rhs);
        },
        .rem => blk: {
            if (rhs == 0) return error.DivisionByZero;
            if (lhs == std.math.minInt(i64) and rhs == -1) break :blk 0;
            break :blk @rem(lhs, rhs);
        },
        .bit_and => lhs & rhs,
        .bit_or => lhs | rhs,
        .shift_left => lhs << @as(u6, @truncate(@as(u64, @bitCast(rhs)))),
        .shift_right_arithmetic => lhs >> @as(u6, @truncate(@as(u64, @bitCast(rhs)))),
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

test "constant-fold certificate follows modulo-2^64 MIR arithmetic" {
    try std.testing.expectEqual(std.math.minInt(i64), try evaluate(.add, std.math.maxInt(i64), 1));
    try std.testing.expectEqual(std.math.maxInt(i64), try evaluate(.sub, std.math.minInt(i64), 1));
    try std.testing.expectEqual(@as(i64, -2), try evaluate(.mul, std.math.maxInt(i64), 2));
    try std.testing.expectError(error.ArithmeticOverflow, evaluate(.div_trunc, std.math.minInt(i64), -1));
    try std.testing.expectEqual(@as(i64, 0), try evaluate(.rem, std.math.minInt(i64), -1));
    try std.testing.expectError(error.DivisionByZero, evaluate(.div_trunc, 1, 0));
    try std.testing.expectError(error.DivisionByZero, evaluate(.rem, 1, 0));
    // MIR masks shift counts to six bits, matching the interpreter and targets.
    try std.testing.expectEqual(@as(i64, 1), try evaluate(.shift_left, 1, 64));
    try std.testing.expectEqual(std.math.minInt(i64), try evaluate(.shift_left, 1, -1));
    try std.testing.expectEqual(@as(i64, -16), try evaluate(.shift_right_arithmetic, -32, 65));
}


pub const MirRewriteCertificate = struct {
    left_definition: Instr,
    right_definition: Instr,
    operation: Instr,
    replacement: Instr,
};

const BinaryInstruction = struct {
    op: Op,
    dest: Reg,
    lhs: Reg,
    rhs: Reg,
};

fn constantDefinition(instruction: Instr) VerifyError!struct { dest: Reg, value: i64 } {
    return switch (instruction) {
        .const_int => |item| .{ .dest = item.dest, .value = item.value },
        else => error.UnsupportedInstruction,
    };
}

fn binaryInstruction(instruction: Instr) VerifyError!BinaryInstruction {
    return switch (instruction) {
        .add => |item| .{ .op = .add, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .sub => |item| .{ .op = .sub, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .mul => |item| .{ .op = .mul, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .div => |item| .{ .op = .div_trunc, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .rem => |item| .{ .op = .rem, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .band => |item| .{ .op = .bit_and, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .bor => |item| .{ .op = .bit_or, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .shl => |item| .{ .op = .shift_left, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .shr => |item| .{ .op = .shift_right_arithmetic, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .cmp_lt => |item| .{ .op = .compare_lt, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        .cmp_eq => |item| .{ .op = .compare_eq, .dest = item.dest, .lhs = item.lhs, .rhs = item.rhs },
        else => error.UnsupportedInstruction,
    };
}

/// Verify a local MIR rewrite from two constant definitions and one binary
/// instruction to a constant definition. This binds the arithmetic witness
/// to the exact register identities and opcode in the supplied instructions.
pub fn verifyMirRewrite(rewrite: MirRewriteCertificate) VerifyError!void {
    const left = try constantDefinition(rewrite.left_definition);
    const right = try constantDefinition(rewrite.right_definition);
    const operation = try binaryInstruction(rewrite.operation);
    const replacement = try constantDefinition(rewrite.replacement);
    if (operation.lhs != left.dest or operation.rhs != right.dest or
        operation.dest != replacement.dest)
    {
        return error.RegisterMismatch;
    }
    // A single SSA register cannot denote two different constant values.
    if (left.dest == right.dest and left.value != right.value)
        return error.RegisterMismatch;
    try verify(.{
        .op = operation.op,
        .lhs = left.value,
        .rhs = right.value,
        .result = replacement.value,
    });
}

test "MIR rewrite certificate binds constants, opcode and destination register" {
    try verifyMirRewrite(.{
        .left_definition = .{ .const_int = .{ .dest = 2, .value = 20 } },
        .right_definition = .{ .const_int = .{ .dest = 3, .value = 22 } },
        .operation = .{ .add = .{ .dest = 4, .lhs = 2, .rhs = 3 } },
        .replacement = .{ .const_int = .{ .dest = 4, .value = 42 } },
    });
}

test "MIR rewrite certificate rejects mismatched registers and wrong result" {
    try std.testing.expectError(error.RegisterMismatch, verifyMirRewrite(.{
        .left_definition = .{ .const_int = .{ .dest = 2, .value = 20 } },
        .right_definition = .{ .const_int = .{ .dest = 3, .value = 22 } },
        .operation = .{ .add = .{ .dest = 4, .lhs = 2, .rhs = 9 } },
        .replacement = .{ .const_int = .{ .dest = 4, .value = 42 } },
    }));
    try std.testing.expectError(error.ResultMismatch, verifyMirRewrite(.{
        .left_definition = .{ .const_int = .{ .dest = 2, .value = 20 } },
        .right_definition = .{ .const_int = .{ .dest = 3, .value = 22 } },
        .operation = .{ .add = .{ .dest = 4, .lhs = 2, .rhs = 3 } },
        .replacement = .{ .const_int = .{ .dest = 4, .value = 41 } },
    }));
}


test "MIR rewrite certificate rejects conflicting aliases for one input register" {
    try std.testing.expectError(error.RegisterMismatch, verifyMirRewrite(.{
        .left_definition = .{ .const_int = .{ .dest = 2, .value = 20 } },
        .right_definition = .{ .const_int = .{ .dest = 2, .value = 22 } },
        .operation = .{ .add = .{ .dest = 4, .lhs = 2, .rhs = 2 } },
        .replacement = .{ .const_int = .{ .dest = 4, .value = 42 } },
    }));
}

test "MIR rewrite certificate preserves modulo-2^64 overflow behavior" {
    try verifyMirRewrite(.{
        .left_definition = .{ .const_int = .{ .dest = 2, .value = std.math.maxInt(i64) } },
        .right_definition = .{ .const_int = .{ .dest = 3, .value = 1 } },
        .operation = .{ .add = .{ .dest = 4, .lhs = 2, .rhs = 3 } },
        .replacement = .{ .const_int = .{ .dest = 4, .value = std.math.minInt(i64) } },
    });
}
