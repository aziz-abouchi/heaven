//! Independent structural validation for MIR.
//!
//! This pass checks representation invariants only. It deliberately does not
//! claim SSA dominance, type correctness, memory safety, or semantic
//! preservation. Those require separate, explicitly specified validators.

const std = @import("std");
const mir_types = @import("types.zig");
const mir_typed = @import("typed.zig");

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

/// Additional SSA validation. The caller must provide the exact entry
/// parameter registers: MirFunction stores this mapping on FnDef today.
/// This pass is opt-in and never infers parameters from undefined registers.
///
/// V1 rejects unreachable blocks so that every accepted block is covered.
/// Ordinary uses are checked at their instruction position; phi operands are
/// checked on their predecessor edge. Types, QTT, effects, memory safety and
/// semantic preservation remain separate validation obligations.
pub const SsaValidationError = ValidationError || error{
    ValueNotDefined,
    UseBeforeDefinition,
    DefinitionDoesNotDominateUse,
    UnreachableBlock,
    PhiMissingPredecessor,
};

fn hasEdge(block: BasicBlock, target: usize) bool {
    return switch (block.terminator) {
        .jump => |to| @as(usize, to) == target,
        .branch => |branch| @as(usize, branch.then_block) == target or
            @as(usize, branch.else_block) == target,
        .ret, .fallthrough => false,
    };
}

fn instructionDestination(instruction: Instr) ?Reg {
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

fn checkSsaUse(
    reg: Reg,
    use_block: usize,
    use_position: usize,
    definitions: []const usize,
    positions: []const usize,
    dominators: []const bool,
    block_count: usize,
) SsaValidationError!void {
    try checkReg(reg, definitions.len);
    const index: usize = reg;
    const def_block = definitions[index];
    if (def_block == std.math.maxInt(usize)) return error.ValueNotDefined;
    if (def_block == std.math.maxInt(usize) - 1) return; // entry parameter
    if (def_block == use_block) {
        if (positions[index] >= use_position) return error.UseBeforeDefinition;
        return;
    }
    if (!dominators[use_block * block_count + def_block]) {
        return error.DefinitionDoesNotDominateUse;
    }
}

fn checkInstructionSsaUses(
    instruction: Instr,
    block_index: usize,
    position: usize,
    definitions: []const usize,
    positions: []const usize,
    dominators: []const bool,
    block_count: usize,
) SsaValidationError!void {
    switch (instruction) {
        .const_int, .const_str, .load, .alloc, .fn_ref, .phi => {},
        .add => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .sub => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .mul => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .div => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .rem => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .band => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .bor => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .shl => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .shr => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .cmp_lt => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .cmp_eq => |item| {
            try checkSsaUse(item.lhs, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.rhs, block_index, position, definitions, positions, dominators, block_count);
        },
        .store => |item| try checkSsaUse(item.src, block_index, position, definitions, positions, dominators, block_count),
        .load_at => |item| try checkSsaUse(item.base, block_index, position, definitions, positions, dominators, block_count),
        .store_at => |item| {
            try checkSsaUse(item.base, block_index, position, definitions, positions, dominators, block_count);
            try checkSsaUse(item.src, block_index, position, definitions, positions, dominators, block_count);
        },
        .call_user => |item| for (item.args) |arg| {
            try checkSsaUse(arg, block_index, position, definitions, positions, dominators, block_count);
        },
        .extern_call => |item| for (item.args) |arg| {
            try checkSsaUse(arg, block_index, position, definitions, positions, dominators, block_count);
        },
        .call_indirect => |item| {
            try checkSsaUse(item.callee, block_index, position, definitions, positions, dominators, block_count);
            for (item.args) |arg| try checkSsaUse(arg, block_index, position, definitions, positions, dominators, block_count);
        },
        .jump, .branch, .ret => return error.TerminatorInInstructionList,
    }
}

/// Validate classical SSA availability and dominance for a function.
/// The caller supplies the exact entry parameter register list. This is an
/// explicit checker pass and is not part of code generation's hot path.
pub fn validateSsa(function: anytype, parameter_regs: []const Reg) SsaValidationError!void {
    try validate(function);
    const blocks = function.blocks.items;
    const block_count = blocks.len;
    const register_count: usize = function.next_value;
    const allocator = function.allocator;

    const matrix_len = std.math.mul(usize, block_count, block_count) catch return error.OutOfMemory;
    const dominators = try allocator.alloc(bool, matrix_len);
    defer allocator.free(dominators);
    @memset(dominators, false);

    const reachable = try allocator.alloc(bool, block_count);
    defer allocator.free(reachable);
    @memset(reachable, false);
    const queue = try allocator.alloc(usize, block_count);
    defer allocator.free(queue);
    var head: usize = 0;
    var tail: usize = 0;
    reachable[0] = true;
    queue[tail] = 0;
    tail += 1;
    while (head < tail) : (head += 1) {
        const source = queue[head];
        for (0..block_count) |target| {
            if (!reachable[target] and hasEdge(blocks[source], target)) {
                reachable[target] = true;
                queue[tail] = target;
                tail += 1;
            }
        }
    }
    for (reachable) |is_reachable| {
        if (!is_reachable) return error.UnreachableBlock;
    }

    dominators[0] = true;
    for (1..block_count) |block| {
        @memset(dominators[block * block_count ..][0..block_count], true);
    }
    const scratch = try allocator.alloc(bool, block_count);
    defer allocator.free(scratch);
    var changed = true;
    while (changed) {
        changed = false;
        for (1..block_count) |block| {
            @memset(scratch, true);
            var has_predecessor = false;
            for (0..block_count) |predecessor| {
                if (!hasEdge(blocks[predecessor], block)) continue;
                if (!has_predecessor) {
                    @memcpy(scratch, dominators[predecessor * block_count ..][0..block_count]);
                    has_predecessor = true;
                } else {
                    for (0..block_count) |candidate| {
                        scratch[candidate] = scratch[candidate] and dominators[predecessor * block_count + candidate];
                    }
                }
            }
            if (!has_predecessor) @memset(scratch, false);
            scratch[block] = true;
            const row = dominators[block * block_count ..][0..block_count];
            for (0..block_count) |candidate| {
                if (row[candidate] != scratch[candidate]) changed = true;
            }
            @memcpy(row, scratch);
        }
    }

    const definitions = try allocator.alloc(usize, register_count);
    defer allocator.free(definitions);
    const positions = try allocator.alloc(usize, register_count);
    defer allocator.free(positions);
    @memset(definitions, std.math.maxInt(usize));
    @memset(positions, 0);

    for (parameter_regs) |reg| {
        try checkReg(reg, register_count);
        const index: usize = reg;
        if (definitions[index] != std.math.maxInt(usize)) return error.DuplicateDefinition;
        definitions[index] = std.math.maxInt(usize) - 1;
    }
    for (blocks, 0..) |block, block_index| {
        for (block.instrs.items, 0..) |instruction, position| {
            if (instructionDestination(instruction)) |dest| {
                const index: usize = dest;
                if (definitions[index] != std.math.maxInt(usize)) return error.DuplicateDefinition;
                definitions[index] = block_index;
                positions[index] = position;
            }
        }
    }

    for (blocks, 0..) |block, block_index| {
        for (block.instrs.items, 0..) |instruction, position| {
            switch (instruction) {
                .phi => |phi| {
                    var expected_predecessors: usize = 0;
                    for (0..block_count) |predecessor| {
                        if (hasEdge(blocks[predecessor], block_index)) expected_predecessors += 1;
                    }
                    if (phi.incoming.len != expected_predecessors) return error.PhiMissingPredecessor;
                    for (phi.incoming) |incoming| {
                        const predecessor: usize = incoming.block;
                        try checkSsaUse(
                            incoming.value,
                            predecessor,
                            blocks[predecessor].instrs.items.len,
                            definitions,
                            positions,
                            dominators,
                            block_count,
                        );
                    }
                },
                else => try checkInstructionSsaUses(
                    instruction,
                    block_index,
                    position,
                    definitions,
                    positions,
                    dominators,
                    block_count,
                ),
            }
        }
        const terminator_position = block.instrs.items.len;
        switch (block.terminator) {
            .branch => |branch| try checkSsaUse(branch.cond, block_index, terminator_position, definitions, positions, dominators, block_count),
            .ret => |value| try checkSsaUse(value, block_index, terminator_position, definitions, positions, dominators, block_count),
            .jump => {},
            .fallthrough => return error.UnresolvedFallthrough,
        }
    }
}


/// Typed metadata is validated separately from structural SSA validity.
/// This pass checks only invariants that the current additive migration can
/// establish: metadata must refer to an allocated register and its logical
/// type must be resolved. Representation/layout validation belongs to the
/// target-lowering boundary and is intentionally not required here.
pub const TypedMetadataValidationError = error{
    TypedMetadataRegisterOutOfRange,
    InvalidLogicalMetadata,
};

pub fn validateTypedMetadata(function: anytype) TypedMetadataValidationError!void {
    const register_count: usize = function.next_value;
    for (function.typed_values.entries.items, 0..) |maybe_metadata, index| {
        const metadata = maybe_metadata orelse continue;
        if (index >= register_count) return error.TypedMetadataRegisterOutOfRange;
        metadata.validateLogical() catch return error.InvalidLogicalMetadata;
    }
}

fn logicalTypeRefEql(left: mir_typed.LogicalTypeRef, right: mir_typed.LogicalTypeRef) bool {
    return switch (left) {
        .interned => |a| switch (right) { .interned => |b| a == b, else => false },
        .dependent_expr => |a| switch (right) { .dependent_expr => |b| a == b, else => false },
        .inference_var => |a| switch (right) { .inference_var => |b| a == b, else => false },
        .unresolved => switch (right) { .unresolved => true, else => false },
    };
}

pub const TypedSsaMetadataValidationError = TypedMetadataValidationError || error{
    MissingPhiInputMetadata,
    PhiLogicalTypeMismatch,
    PhiQuantityMismatch,
    MissingCallResultMetadata,
    CallResultLogicalTypeMismatch,
    CallResultQuantityMismatch,
    CallArgumentLogicalTypeMismatch,
    CallArgumentQuantityMismatch,
    CallArgumentArityMismatch,
};

fn logicalTypeMatchesDeclaredExpr(reference: mir_typed.LogicalTypeRef, declared: u32) bool {
    return switch (reference) {
        .dependent_expr => |expr_id| expr_id == declared,
        .interned, .inference_var, .unresolved => false,
    };
}

/// Validate one direct call against available parameter and result contracts.
fn validateOneTypedDirectCall(function: anytype, store: anytype, call: anytype) TypedSsaMetadataValidationError!void {
    const signature = store.functionSignature(call.name) orelse return;
    // A direct MIR call must match the declared arity exactly. Silently
    // truncating to the shorter slice would validate a malformed call while
    // ignoring an argument or a missing parameter.
    if (call.args.len != signature.params.len) return error.CallArgumentArityMismatch;

    // Check every argument for which both sides already expose metadata.
    // Missing legacy argument metadata is tolerated during migration; it is
    // never fabricated here.
    const checked_args = call.args.len;
    for (call.args[0..checked_args], signature.params[0..checked_args]) |argument, parameter| {
        if (function.typed_values.get(argument)) |argument_metadata| {
            if (parameter.ty) |parameter_type| {
                if (!logicalTypeMatchesDeclaredExpr(argument_metadata.logical_type, parameter_type))
                    return error.CallArgumentLogicalTypeMismatch;
            }
            if (parameter.quantity) |parameter_quantity| {
                if (argument_metadata.quantity != parameter_quantity)
                    return error.CallArgumentQuantityMismatch;
            }
        }
    }

    const declared_type = signature.return_type;
    const declared_quantity = signature.return_quantity;
    if (declared_type == null and declared_quantity == null) return;
    const metadata = function.typed_values.get(call.dest) orelse {
        if (declared_type != null and declared_quantity != null)
            return error.MissingCallResultMetadata;
        return;
    };
    if (declared_type) |type_id| {
        if (!logicalTypeMatchesDeclaredExpr(metadata.logical_type, type_id))
            return error.CallResultLogicalTypeMismatch;
    }
    if (declared_quantity) |quantity| {
        if (metadata.quantity != quantity)
            return error.CallResultQuantityMismatch;
    }
}

/// Check direct user and external calls against their declared Core contracts.
/// Indirect calls need an independently resolved function-type contract.
pub fn validateTypedCallResults(function: anytype, store: anytype) TypedSsaMetadataValidationError!void {
    for (function.blocks.items) |block| {
        for (block.instrs.items) |instruction| {
            switch (instruction) {
                .call_user => |call| try validateOneTypedDirectCall(function, store, call),
                .extern_call => |call| try validateOneTypedDirectCall(function, store, call),
                else => {},
            }
        }
    }
}

/// Validate metadata transport across SSA phi nodes. This is intentionally
/// conservative: when a destination carries a contract, every incoming edge
/// must carry the exact same resolved logical type and QTT quantity. More
/// expressive subtyping/coercion rules belong to the dependent Core checker.
pub fn validateTypedSsaMetadata(function: anytype) TypedSsaMetadataValidationError!void {
    try validateTypedMetadata(function);
    for (function.blocks.items) |block| {
        for (block.instrs.items) |instruction| {
            switch (instruction) {
                .phi => |phi| {
                    const expected = function.typed_values.get(phi.dest) orelse continue;
                    for (phi.incoming) |incoming| {
                        const actual = function.typed_values.get(incoming.value) orelse
                            return error.MissingPhiInputMetadata;
                        if (!logicalTypeRefEql(expected.logical_type, actual.logical_type))
                            return error.PhiLogicalTypeMismatch;
                        if (expected.quantity != actual.quantity)
                            return error.PhiQuantityMismatch;
                    }
                },
                else => {},
            }
        }
    }
}

test "typed SSA metadata validator rejects a phi with missing incoming contract" {
    const allocator = std.testing.allocator;
    var table = @import("typed.zig").ValueMetadataTable{};
    defer table.deinit(allocator);
    try table.set(allocator, 0, .{ .logical_type = .{ .dependent_expr = 17 }, .quantity = .one });
    try table.set(allocator, 2, .{ .logical_type = .{ .dependent_expr = 17 }, .quantity = .one });
    const incoming = [_]mir_types.PhiEntry{.{ .value = 1, .block = 0 }};
    const instructions = [_]Instr{.{ .phi = .{ .dest = 2, .incoming = &incoming } }};
    const blocks = [_]BasicBlock{.{ .instrs = .{ .items = @constCast(&instructions) }, .terminator = .fallthrough }};
    const fixture = .{ .next_value = @as(u32, 3), .typed_values = table, .blocks = .{ .items = @constCast(&blocks) } };
    try std.testing.expectError(error.MissingPhiInputMetadata, validateTypedSsaMetadata(fixture));
}

test "typed SSA metadata validator rejects a phi logical type mismatch" {
    const allocator = std.testing.allocator;
    var table = @import("typed.zig").ValueMetadataTable{};
    defer table.deinit(allocator);
    try table.set(allocator, 0, .{ .logical_type = .{ .dependent_expr = 17 }, .quantity = .one });
    try table.set(allocator, 1, .{ .logical_type = .{ .dependent_expr = 18 }, .quantity = .one });
    try table.set(allocator, 2, .{ .logical_type = .{ .dependent_expr = 17 }, .quantity = .one });
    const incoming = [_]mir_types.PhiEntry{.{ .value = 1, .block = 0 }};
    const instructions = [_]Instr{.{ .phi = .{ .dest = 2, .incoming = &incoming } }};
    const blocks = [_]BasicBlock{.{ .instrs = .{ .items = @constCast(&instructions) }, .terminator = .fallthrough }};
    const fixture = .{ .next_value = @as(u32, 3), .typed_values = table, .blocks = .{ .items = @constCast(&blocks) } };
    try std.testing.expectError(error.PhiLogicalTypeMismatch, validateTypedSsaMetadata(fixture));
}

test "typed SSA metadata validator rejects a phi quantity mismatch" {
    const allocator = std.testing.allocator;
    var table = @import("typed.zig").ValueMetadataTable{};
    defer table.deinit(allocator);
    try table.set(allocator, 0, .{ .logical_type = .{ .dependent_expr = 17 }, .quantity = .one });
    try table.set(allocator, 1, .{ .logical_type = .{ .dependent_expr = 17 }, .quantity = .omega });
    try table.set(allocator, 2, .{ .logical_type = .{ .dependent_expr = 17 }, .quantity = .one });
    const incoming = [_]mir_types.PhiEntry{.{ .value = 1, .block = 0 }};
    const instructions = [_]Instr{.{ .phi = .{ .dest = 2, .incoming = &incoming } }};
    const blocks = [_]BasicBlock{.{ .instrs = .{ .items = @constCast(&instructions) }, .terminator = .fallthrough }};
    const fixture = .{ .next_value = @as(u32, 3), .typed_values = table, .blocks = .{ .items = @constCast(&blocks) } };
    try std.testing.expectError(error.PhiQuantityMismatch, validateTypedSsaMetadata(fixture));
}

test "typed metadata validator accepts sparse complete logical contracts" {
    const allocator = std.testing.allocator;
    var table = @import("typed.zig").ValueMetadataTable{};
    defer table.deinit(allocator);
    try table.set(allocator, 1, .{
        .logical_type = .{ .dependent_expr = 17 },
        .quantity = .one,
    });
    const fixture = .{ .next_value = @as(u32, 3), .typed_values = table };
    try validateTypedMetadata(fixture);
}

test "typed metadata validator rejects metadata outside allocated registers" {
    const allocator = std.testing.allocator;
    var table = @import("typed.zig").ValueMetadataTable{};
    defer table.deinit(allocator);
    try table.set(allocator, 2, .{
        .logical_type = .{ .interned = 7 },
        .quantity = .omega,
    });
    const fixture = .{ .next_value = @as(u32, 2), .typed_values = table };
    try std.testing.expectError(error.TypedMetadataRegisterOutOfRange, validateTypedMetadata(fixture));
}

test "typed metadata validator rejects unresolved logical types" {
    const allocator = std.testing.allocator;
    var table = @import("typed.zig").ValueMetadataTable{};
    defer table.deinit(allocator);
    try table.set(allocator, 0, .{
        .logical_type = .unresolved,
        .quantity = .omega,
    });
    const fixture = .{ .next_value = @as(u32, 1), .typed_values = table };
    try std.testing.expectError(error.InvalidLogicalMetadata, validateTypedMetadata(fixture));
}


/// Compose the existing structural SSA checks with the independent logical
/// metadata checks. This remains opt-in while legacy MIR producers are migrated.
pub fn validateSsaWithTypedMetadata(
    function: anytype,
    parameter_regs: []const Reg,
) (SsaValidationError || TypedMetadataValidationError)!void {
    try validateSsa(function, parameter_regs);
    try validateTypedMetadata(function);
}


test "typed direct-call validator rejects argument arity mismatch" {
    const std = @import("std");
    const expr_mod = @import("../expr.zig");
    const allocator = std.testing.allocator;
    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    const parameter_name = try store.interner.intern("value");
    const parameters = [_]expr_mod.FunctionParamSignature{.{
        .name = parameter_name,
        .quantity = null,
        .ty = null,
    }};
    try store.setFunctionSignature("one_arg", &parameters, null);
    const function_name = store.interner.lookup("one_arg") orelse return error.TestUnexpectedResult;

    var metadata = mir_typed.ValueMetadataTable{};
    defer metadata.deinit(allocator);
    const arguments = [_]Reg{0, 1};
    const instructions = [_]Instr{.{ .call_user = .{
        .dest = 2,
        .name = function_name,
        .args = &arguments,
    } }};
    const blocks = [_]BasicBlock{.{ .instrs = .{ .items = @constCast(&instructions) }, .terminator = .{ .ret = 2 } }};
    const function = .{
        .next_value = @as(u32, 3),
        .typed_values = metadata,
        .blocks = .{ .items = @constCast(&blocks) },
    };

    try std.testing.expectError(
        error.CallArgumentArityMismatch,
        validateTypedCallResults(function, &store),
    );
}
