//! Independent structural validation for MIR.
//!
//! This pass checks representation invariants only. It deliberately does not
//! claim SSA dominance, type correctness, memory safety, or semantic
//! preservation. Those require separate, explicitly specified validators.

const std = @import("std");
const mir_types = @import("types.zig");

const Reg = mir_types.Reg;
const Instr = mir_types.Instr;
const BasicBlock = mir_types.BasicBlock;

pub const ValidationError = error{
    OutOfMemory,
    EmptyFunction,
    InvalidRegister,
    DuplicateDefinition,
    InvalidBlock,
    TerminatorInInstructionList,
    PhiAfterInstruction,
    PhiFromNonPredecessor,
    DuplicatePhiPredecessor,
    UnresolvedFallthrough,
};

fn checkReg(reg: Reg, register_count: usize) ValidationError!void {
    if (@as(usize, reg) >= register_count) return error.InvalidRegister;
}

fn define(definitions: []bool, reg: Reg) ValidationError!void {
    try checkReg(reg, definitions.len);
    const index: usize = reg;
    if (definitions[index]) return error.DuplicateDefinition;
    definitions[index] = true;
}

fn checkBinary(definitions: []bool, dest: Reg, lhs: Reg, rhs: Reg) ValidationError!void {
    try checkReg(lhs, definitions.len);
    try checkReg(rhs, definitions.len);
    try define(definitions, dest);
}

fn isPredecessor(blocks: []const BasicBlock, source: usize, target: usize) bool {
    return switch (blocks[source].terminator) {
        .jump => |destination| @as(usize, destination) == target,
        .branch => |branch| @as(usize, branch.then_block) == target or @as(usize, branch.else_block) == target,
        .ret, .fallthrough => false,
    };
}

fn checkInstruction(
    instruction: Instr,
    definitions: []bool,
    blocks: []const BasicBlock,
    current_block: usize,
) ValidationError!void {
    switch (instruction) {
        .const_int => |item| try define(definitions, item.dest),
        .const_str => |item| {
            try define(definitions, item.dest);
        },
        .add => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .sub => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .mul => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .div => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .rem => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .band => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .bor => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .shl => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .shr => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .cmp_lt => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .cmp_eq => |item| try checkBinary(definitions, item.dest, item.lhs, item.rhs),
        .jump, .branch, .ret => return error.TerminatorInInstructionList,
        .phi => |item| {
            try define(definitions, item.dest);
            for (item.incoming, 0..) |incoming, index| {
                try checkReg(incoming.value, definitions.len);
                if (@as(usize, incoming.block) >= blocks.len) return error.InvalidBlock;
                if (!isPredecessor(blocks, @intCast(incoming.block), current_block)) {
                    return error.PhiFromNonPredecessor;
                }
                for (item.incoming[0..index]) |previous| {
                    if (previous.block == incoming.block) return error.DuplicatePhiPredecessor;
                }
            }
        },
        .load => |item| try define(definitions, item.dest),
        .store => |item| try checkReg(item.src, definitions.len),
        .alloc => |item| try define(definitions, item.dest),
        .load_at => |item| {
            try checkReg(item.base, definitions.len);
            try define(definitions, item.dest);
        },
        .store_at => |item| {
            try checkReg(item.base, definitions.len);
            try checkReg(item.src, definitions.len);
        },
        .call_user => |item| {
            for (item.args) |arg| try checkReg(arg, definitions.len);
            try define(definitions, item.dest);
        },
        .extern_call => |item| {
            for (item.args) |arg| try checkReg(arg, definitions.len);
            try define(definitions, item.dest);
        },
        .fn_ref => |item| try define(definitions, item.dest),
        .call_indirect => |item| {
            try checkReg(item.callee, definitions.len);
            for (item.args) |arg| try checkReg(arg, definitions.len);
            try define(definitions, item.dest);
        },
    }
}

/// Validate structural MIR invariants without executing or mutating the function.
///
/// Parameter registers are allowed to have no instruction definition. Since
/// MirFunction does not carry its parameter list, V0 cannot distinguish a real
/// parameter from another undefined in-range register. Every instruction-defined
/// register must be in range and have exactly one definition. This is intentionally
/// weaker than a full SSA/dominance proof.
/// String-pool bounds are deliberately excluded: lifted functions can refer
/// to the root function's pool after the compiler migrates their strings.
pub fn validate(function: anytype) ValidationError!void {
    const blocks = function.blocks.items;
    if (blocks.len == 0) return error.EmptyFunction;

    const register_count: usize = function.next_value;
    const allocator = function.allocator;
    const definitions = try allocator.alloc(bool, register_count);
    defer allocator.free(definitions);
    @memset(definitions, false);

    for (blocks, 0..) |block, block_index| {
        var saw_non_phi = false;
        for (block.instrs.items) |instruction| {
            if (instruction == .phi) {
                if (saw_non_phi) return error.PhiAfterInstruction;
            } else {
                saw_non_phi = true;
            }
            try checkInstruction(
                instruction,
                definitions,
                blocks,
                block_index,
            );
        }

        switch (block.terminator) {
            .jump => |target| {
                if (@as(usize, target) >= blocks.len) return error.InvalidBlock;
            },
            .branch => |branch| {
                try checkReg(branch.cond, register_count);
                if (@as(usize, branch.then_block) >= blocks.len or
                    @as(usize, branch.else_block) >= blocks.len)
                {
                    return error.InvalidBlock;
                }
            },
            .ret => |value| try checkReg(value, register_count),
            .fallthrough => return error.UnresolvedFallthrough,
        }
    }
}
