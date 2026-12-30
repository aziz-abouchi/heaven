//! Conservative, block-local MIR constant folding.
//!
//! V1 folds only operations whose two operands are integer constants defined
//! earlier in the same basic block. It never propagates across CFG edges,
//! through phi nodes, or across function boundaries. Input definitions remain
//! intact; only the operation is replaced by a same-destination const_int.
//! Every replacement is checked against the independent local rewrite verifier.
const std = @import("std");
const mir_types = @import("types.zig");
const certificate = @import("constant_fold_certificate.zig");

const Instr = mir_types.Instr;
const Reg = mir_types.Reg;
const Op = certificate.Op;

const KnownConstant = struct {
    value: i64,
    position: usize,
};

pub const Stats = struct {
    folded_instructions: usize = 0,
};

const Binary = struct {
    op: Op,
    dest: Reg,
    lhs: Reg,
    rhs: Reg,
};

fn destination(instruction: Instr) ?Reg {
    return switch (instruction) {
        .const_int => |item| item.dest,
        .const_str => |item| item.dest,
        .add => |item| item.dest,
        .sub => |item| item.dest,
        .mul => |item| item.dest,
        .div => |item| item.dest,
        .rem => |item| item.dest,
        .band => |item| item.dest,
        .bor => |item| item.dest,
        .shl => |item| item.dest,
        .shr => |item| item.dest,
        .cmp_lt => |item| item.dest,
        .cmp_eq => |item| item.dest,
        .phi => |item| item.dest,
        .load => |item| item.dest,
        .alloc => |item| item.dest,
        .load_at => |item| item.dest,
        .call_user => |item| item.dest,
        .extern_call => |item| item.dest,
        .fn_ref => |item| item.dest,
        .call_indirect => |item| item.dest,
        .jump, .branch, .ret, .store, .store_at => null,
    };
}

fn binary(instruction: Instr) ?Binary {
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
        else => null,
    };
}

fn foldOne(
    function: anytype,
    block_index: usize,
    instruction_position: usize,
    instruction: Instr,
    known: []const ?KnownConstant,
) ?struct { dest: Reg, value: i64 } {
    const operation = binary(instruction) orelse return null;
    const lhs_index: usize = operation.lhs;
    const rhs_index: usize = operation.rhs;
    if (lhs_index >= known.len or rhs_index >= known.len) return null;
    const lhs = known[lhs_index] orelse return null;
    const rhs = known[rhs_index] orelse return null;

    // MIR lowering currently constrains shift counts to [0, 63]. Do not
    // silently inherit a different target profile by masking invalid counts.
    if ((operation.op == .shift_left or operation.op == .shift_right_arithmetic) and
        (rhs.value < 0 or rhs.value > 63))
    {
        return null;
    }

    const result = certificate.evaluate(operation.op, lhs.value, rhs.value) catch return null;
    const replacement: Instr = .{ .const_int = .{
        .dest = operation.dest,
        .value = result,
    } };
    certificate.verifyMirRewriteAt(
        function,
        block_index,
        lhs.position,
        rhs.position,
        instruction_position,
        replacement,
    ) catch return null;

    return .{ .dest = operation.dest, .value = result };
}

/// Fold eligible operations in-place. Allocation failure is propagated before
/// any rewrite; verifier rejection leaves the corresponding instruction intact.
/// The caller must run structural and typed-SSA validation after this pass.
pub fn optimize(function: anytype) !Stats {
    const known = try function.allocator.alloc(?KnownConstant, function.next_value);
    defer function.allocator.free(known);

    var stats = Stats{};
    for (function.blocks.items, 0..) |*block, block_index| {
        @memset(known, null);
        for (block.instrs.items, 0..) |*instruction, instruction_position| {
            const dest = destination(instruction.*);
            if (dest) |reg| {
                const index: usize = reg;
                if (index < known.len) known[index] = null;
            }

            if (instruction.* == .const_int) {
                const item = instruction.const_int;
                const index: usize = item.dest;
                if (index < known.len) known[index] = .{
                    .value = item.value,
                    .position = instruction_position,
                };
                continue;
            }

            if (foldOne(
                function,
                block_index,
                instruction_position,
                instruction.*,
                known,
            )) |folded| {
                instruction.* = .{ .const_int = .{
                    .dest = folded.dest,
                    .value = folded.value,
                } };
                const index: usize = folded.dest;
                if (index < known.len) known[index] = .{
                    .value = folded.value,
                    .position = instruction_position,
                };
                stats.folded_instructions += 1;
            }
        }
    }
    return stats;
}

test "local constant fold replaces only the pure operation and preserves destination" {
    const allocator = std.testing.allocator;
    const TestFunction = struct {
        allocator: std.mem.Allocator,
        next_value: Reg,
        blocks: std.ArrayListUnmanaged(mir_types.BasicBlock) = .{},
    };
    var function = TestFunction{ .allocator = allocator, .next_value = 3 };
    defer {
        for (function.blocks.items) |*block| block.instrs.deinit(allocator);
        function.blocks.deinit(allocator);
    }
    var block = mir_types.BasicBlock{ .instrs = .{}, .terminator = .{ .ret = 2 } };
    try block.instrs.append(allocator, .{ .const_int = .{ .dest = 0, .value = 20 } });
    try block.instrs.append(allocator, .{ .const_int = .{ .dest = 1, .value = 22 } });
    try block.instrs.append(allocator, .{ .add = .{ .dest = 2, .lhs = 0, .rhs = 1 } });
    try function.blocks.append(allocator, block);

    const stats = try optimize(&function);
    try std.testing.expectEqual(@as(usize, 1), stats.folded_instructions);
    try std.testing.expectEqual(
        Instr{ .const_int = .{ .dest = 2, .value = 42 } },
        function.blocks.items[0].instrs.items[2],
    );
}

test "local constant fold does not propagate constants across basic blocks" {
    const allocator = std.testing.allocator;
    const TestFunction = struct {
        allocator: std.mem.Allocator,
        next_value: Reg,
        blocks: std.ArrayListUnmanaged(mir_types.BasicBlock) = .{},
    };
    var function = TestFunction{ .allocator = allocator, .next_value = 3 };
    defer {
        for (function.blocks.items) |*block| block.instrs.deinit(allocator);
        function.blocks.deinit(allocator);
    }
    var first = mir_types.BasicBlock{ .instrs = .{}, .terminator = .{ .jump = 1 } };
    try first.instrs.append(allocator, .{ .const_int = .{ .dest = 0, .value = 20 } });
    try first.instrs.append(allocator, .{ .const_int = .{ .dest = 1, .value = 22 } });
    try function.blocks.append(allocator, first);
    var second = mir_types.BasicBlock{ .instrs = .{}, .terminator = .{ .ret = 2 } };
    try second.instrs.append(allocator, .{ .add = .{ .dest = 2, .lhs = 0, .rhs = 1 } });
    try function.blocks.append(allocator, second);

    const stats = try optimize(&function);
    try std.testing.expectEqual(@as(usize, 0), stats.folded_instructions);
    try std.testing.expect(function.blocks.items[1].instrs.items[0] == .add);
}

test "local constant fold declines division by zero and invalid shift counts" {
    const allocator = std.testing.allocator;
    const TestFunction = struct {
        allocator: std.mem.Allocator,
        next_value: Reg,
        blocks: std.ArrayListUnmanaged(mir_types.BasicBlock) = .{},
    };
    var function = TestFunction{ .allocator = allocator, .next_value = 8 };
    defer {
        for (function.blocks.items) |*block| block.instrs.deinit(allocator);
        function.blocks.deinit(allocator);
    }
    var block = mir_types.BasicBlock{ .instrs = .{}, .terminator = .{ .ret = 7 } };
    try block.instrs.append(allocator, .{ .const_int = .{ .dest = 0, .value = 9 } });
    try block.instrs.append(allocator, .{ .const_int = .{ .dest = 1, .value = 0 } });
    try block.instrs.append(allocator, .{ .div = .{ .dest = 2, .lhs = 0, .rhs = 1 } });
    try block.instrs.append(allocator, .{ .const_int = .{ .dest = 3, .value = 64 } });
    try block.instrs.append(allocator, .{ .shl = .{ .dest = 4, .lhs = 0, .rhs = 3 } });
    try block.instrs.append(allocator, .{ .const_int = .{ .dest = 5, .value = std.math.minInt(i64) } });
    try block.instrs.append(allocator, .{ .const_int = .{ .dest = 6, .value = -1 } });
    try block.instrs.append(allocator, .{ .rem = .{ .dest = 7, .lhs = 5, .rhs = 6 } });
    try function.blocks.append(allocator, block);

    const stats = try optimize(&function);
    try std.testing.expectEqual(@as(usize, 0), stats.folded_instructions);
    try std.testing.expect(function.blocks.items[0].instrs.items[2] == .div);
    try std.testing.expect(function.blocks.items[0].instrs.items[4] == .shl);
    try std.testing.expect(function.blocks.items[0].instrs.items[7] == .rem);
}
