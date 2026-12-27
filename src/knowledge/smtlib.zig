//! Bounded, deterministic SMT-LIB 2 emitter for the QF_LIA fragment.
//! This module serializes an already elaborated constraint graph. It does not
//! parse Heaven source, invoke a solver, or certify solver answers.
const std = @import("std");

pub const MAX_NODES: usize = 4096;
pub const MAX_SYMBOLS: usize = 1024;
pub const MAX_ASSERTIONS: usize = 4096;
pub const MAX_DEPTH: usize = 128;
pub const MAX_VISITS: usize = 100_000;
pub const MAX_SCRIPT_BYTES: usize = 1024 * 1024;

pub const Sort = enum { boolean, integer };

pub const Op = enum {
    bool_const,
    int_const,
    variable,
    not,
    logical_and,
    logical_or,
    implies,
    equal,
    add,
    sub,
    mul_const,
    less,
    less_equal,
};

/// Child indices refer to Problem.nodes. Unused fields are ignored.
pub const Node = struct {
    op: Op,
    sort: Sort,
    lhs: ?usize = null,
    rhs: ?usize = null,
    integer: i64 = 0,
    boolean: bool = false,
    symbol_id: u32 = 0,
};

pub const Symbol = struct {
    id: u32,
    sort: Sort,
};

pub const Problem = struct {
    nodes: []const Node,
    symbols: []const Symbol,
    assertions: []const usize,
};

const Budget = struct {
    visits: usize = 0,

    fn step(self: *Budget) !void {
        if (self.visits >= MAX_VISITS) return error.TraversalBudgetExceeded;
        self.visits += 1;
    }
};

fn child(problem: Problem, index: ?usize) !usize {
    const value = index orelse return error.MissingOperand;
    if (value >= problem.nodes.len) return error.InvalidNodeIndex;
    return value;
}

fn symbolSort(problem: Problem, id: u32) !Sort {
    for (problem.symbols) |symbol| {
        if (symbol.id == id) return symbol.sort;
    }
    return error.UnknownSymbol;
}

fn validateNode(problem: Problem, index: usize, depth: usize, budget: *Budget) anyerror!Sort {
    if (depth > MAX_DEPTH) return error.NestingLimitExceeded;
    try budget.step();
    if (index >= problem.nodes.len) return error.InvalidNodeIndex;
    const node = problem.nodes[index];

    switch (node.op) {
        .bool_const => {
            if (node.sort != .boolean) return error.SortMismatch;
            return .boolean;
        },
        .int_const => {
            if (node.sort != .integer) return error.SortMismatch;
            return .integer;
        },
        .variable => {
            const declared = try symbolSort(problem, node.symbol_id);
            if (node.sort != declared) return error.SortMismatch;
            return declared;
        },
        .not => {
            if (node.sort != .boolean) return error.SortMismatch;
            if (try validateNode(problem, try child(problem, node.lhs), depth + 1, budget) != .boolean)
                return error.SortMismatch;
            return .boolean;
        },
        .logical_and, .logical_or, .implies => {
            if (node.sort != .boolean) return error.SortMismatch;
            const left = try validateNode(problem, try child(problem, node.lhs), depth + 1, budget);
            const right = try validateNode(problem, try child(problem, node.rhs), depth + 1, budget);
            if (left != .boolean or right != .boolean) return error.SortMismatch;
            return .boolean;
        },
        .equal => {
            if (node.sort != .boolean) return error.SortMismatch;
            const left = try validateNode(problem, try child(problem, node.lhs), depth + 1, budget);
            const right = try validateNode(problem, try child(problem, node.rhs), depth + 1, budget);
            if (left != right) return error.SortMismatch;
            return .boolean;
        },
        .add, .sub => {
            if (node.sort != .integer) return error.SortMismatch;
            const left = try validateNode(problem, try child(problem, node.lhs), depth + 1, budget);
            const right = try validateNode(problem, try child(problem, node.rhs), depth + 1, budget);
            if (left != .integer or right != .integer) return error.SortMismatch;
            return .integer;
        },
        .mul_const => {
            if (node.sort != .integer) return error.SortMismatch;
            if (try validateNode(problem, try child(problem, node.lhs), depth + 1, budget) != .integer)
                return error.SortMismatch;
            return .integer;
        },
        .less, .less_equal => {
            if (node.sort != .boolean) return error.SortMismatch;
            const left = try validateNode(problem, try child(problem, node.lhs), depth + 1, budget);
            const right = try validateNode(problem, try child(problem, node.rhs), depth + 1, budget);
            if (left != .integer or right != .integer) return error.SortMismatch;
            return .boolean;
        },
    }
}

fn appendBytes(
    allocator: std.mem.Allocator,
    output: *std.ArrayListUnmanaged(u8),
    bytes: []const u8,
) !void {
    if (output.items.len > MAX_SCRIPT_BYTES or bytes.len > MAX_SCRIPT_BYTES - output.items.len)
        return error.ScriptSizeLimitExceeded;
    try output.appendSlice(allocator, bytes);
}

fn appendFmt(
    allocator: std.mem.Allocator,
    output: *std.ArrayListUnmanaged(u8),
    comptime format: []const u8,
    args: anytype,
) !void {
    const bytes = try std.fmt.allocPrint(allocator, format, args);
    defer allocator.free(bytes);
    try appendBytes(allocator, output, bytes);
}

fn renderNode(
    allocator: std.mem.Allocator,
    output: *std.ArrayListUnmanaged(u8),
    problem: Problem,
    index: usize,
    depth: usize,
    budget: *Budget,
) anyerror!void {
    if (depth > MAX_DEPTH) return error.NestingLimitExceeded;
    try budget.step();
    if (index >= problem.nodes.len) return error.InvalidNodeIndex;
    const node = problem.nodes[index];

    switch (node.op) {
        .bool_const => try appendBytes(allocator, output, if (node.boolean) "true" else "false"),
        .int_const => try appendFmt(allocator, output, "{d}", .{node.integer}),
        .variable => try appendFmt(allocator, output, "h_{d}", .{node.symbol_id}),
        .not => {
            try appendBytes(allocator, output, "(not ");
            try renderNode(allocator, output, problem, try child(problem, node.lhs), depth + 1, budget);
            try appendBytes(allocator, output, ")");
        },
        .logical_and, .logical_or, .implies, .equal, .add, .sub, .less, .less_equal => {
            const operator = switch (node.op) {
                .logical_and => "and",
                .logical_or => "or",
                .implies => "=>",
                .equal => "=",
                .add => "+",
                .sub => "-",
                .less => "<",
                .less_equal => "<=",
                else => unreachable,
            };
            try appendFmt(allocator, output, "({s} ", .{operator});
            try renderNode(allocator, output, problem, try child(problem, node.lhs), depth + 1, budget);
            try appendBytes(allocator, output, " ");
            try renderNode(allocator, output, problem, try child(problem, node.rhs), depth + 1, budget);
            try appendBytes(allocator, output, ")");
        },
        .mul_const => {
            try appendFmt(allocator, output, "(* {d} ", .{node.integer});
            try renderNode(allocator, output, problem, try child(problem, node.lhs), depth + 1, budget);
            try appendBytes(allocator, output, ")");
        },
    }
}

/// Emits a deterministic QF_LIA script. Returned memory belongs to the caller.
pub fn emit(allocator: std.mem.Allocator, problem: Problem) ![]u8 {
    if (problem.nodes.len > MAX_NODES) return error.NodeLimitExceeded;
    if (problem.symbols.len > MAX_SYMBOLS) return error.SymbolLimitExceeded;
    if (problem.assertions.len > MAX_ASSERTIONS) return error.AssertionLimitExceeded;

    for (problem.symbols, 0..) |symbol, index| {
        for (problem.symbols[index + 1 ..]) |other| {
            if (symbol.id == other.id) return error.DuplicateSymbol;
        }
    }

    var output: std.ArrayListUnmanaged(u8) = .{};
    errdefer output.deinit(allocator);
    try appendBytes(allocator, &output, "(set-logic QF_LIA)\n");
    for (problem.symbols) |symbol| {
        try appendFmt(
            allocator,
            &output,
            "(declare-fun h_{d} () {s})\n",
            .{ symbol.id, if (symbol.sort == .boolean) "Bool" else "Int" },
        );
    }

    for (problem.assertions) |root| {
        var validation_budget = Budget{};
        if (try validateNode(problem, root, 0, &validation_budget) != .boolean)
            return error.AssertionMustBeBoolean;
        try appendBytes(allocator, &output, "(assert ");
        var render_budget = Budget{};
        try renderNode(allocator, &output, problem, root, 0, &render_budget);
        try appendBytes(allocator, &output, ")\n");
    }
    try appendBytes(allocator, &output, "(check-sat)\n");
    return try output.toOwnedSlice(allocator);
}

test "QF_LIA emitter is deterministic and declares generated symbols" {
    const nodes = [_]Node{
        .{ .op = .variable, .sort = .integer, .symbol_id = 7 },
        .{ .op = .int_const, .sort = .integer, .integer = 42 },
        .{ .op = .less, .sort = .boolean, .lhs = 0, .rhs = 1 },
    };
    const symbols = [_]Symbol{.{ .id = 7, .sort = .integer }};
    const assertions = [_]usize{2};
    const problem = Problem{ .nodes = &nodes, .symbols = &symbols, .assertions = &assertions };
    const first = try emit(std.testing.allocator, problem);
    defer std.testing.allocator.free(first);
    const second = try emit(std.testing.allocator, problem);
    defer std.testing.allocator.free(second);
    try std.testing.expectEqualStrings(first, second);
    try std.testing.expect(std.mem.indexOf(u8, first, "(declare-fun h_7 () Int)") != null);
    try std.testing.expect(std.mem.indexOf(u8, first, "(assert (< h_7 42))") != null);
    try std.testing.expect(std.mem.endsWith(u8, first, "(check-sat)\n"));
}

test "QF_LIA emitter rejects sort mismatch and unknown symbols" {
    const bad_sort = [_]Node{
        .{ .op = .int_const, .sort = .integer, .integer = 1 },
        .{ .op = .not, .sort = .boolean, .lhs = 0 },
    };
    const root = [_]usize{1};
    try std.testing.expectError(error.SortMismatch, emit(std.testing.allocator, .{
        .nodes = &bad_sort, .symbols = &.{}, .assertions = &root,
    }));

    const unknown = [_]Node{.{ .op = .variable, .sort = .integer, .symbol_id = 999 }};
    const unknown_root = [_]usize{0};
    try std.testing.expectError(error.UnknownSymbol, emit(std.testing.allocator, .{
        .nodes = &unknown, .symbols = &.{}, .assertions = &unknown_root,
    }));
}

test "QF_LIA emitter rejects duplicate symbols and malformed nodes" {
    const nodes = [_]Node{
        .{ .op = .variable, .sort = .integer, .symbol_id = 1 },
        .{ .op = .equal, .sort = .boolean, .lhs = 0, .rhs = 0 },
    };
    const duplicate_symbols = [_]Symbol{
        .{ .id = 1, .sort = .integer },
        .{ .id = 1, .sort = .integer },
    };
    const root = [_]usize{1};
    try std.testing.expectError(error.DuplicateSymbol, emit(std.testing.allocator, .{
        .nodes = &nodes, .symbols = &duplicate_symbols, .assertions = &root,
    }));
    try std.testing.expectError(error.InvalidNodeIndex, emit(std.testing.allocator, .{
        .nodes = &nodes, .symbols = &.{.{ .id = 1, .sort = .integer }}, .assertions = &.{99},
    }));
}

test "QF_LIA emitter rejects assertion that is not boolean" {
    const nodes = [_]Node{.{ .op = .int_const, .sort = .integer, .integer = 1 }};
    try std.testing.expectError(error.AssertionMustBeBoolean, emit(std.testing.allocator, .{
        .nodes = &nodes, .symbols = &.{}, .assertions = &.{0},
    }));
}


test "QF_LIA emitter serializes boolean implication and linear arithmetic" {
    const nodes = [_]Node{
        .{ .op = .variable, .sort = .integer, .symbol_id = 1 },
        .{ .op = .mul_const, .sort = .integer, .lhs = 0, .integer = 2 },
        .{ .op = .int_const, .sort = .integer, .integer = 3 },
        .{ .op = .add, .sort = .integer, .lhs = 1, .rhs = 2 },
        .{ .op = .int_const, .sort = .integer, .integer = 10 },
        .{ .op = .less_equal, .sort = .boolean, .lhs = 3, .rhs = 4 },
        .{ .op = .variable, .sort = .boolean, .symbol_id = 2 },
        .{ .op = .implies, .sort = .boolean, .lhs = 6, .rhs = 5 },
    };
    const symbols = [_]Symbol{
        .{ .id = 2, .sort = .boolean },
        .{ .id = 1, .sort = .integer },
    };
    const script = try emit(std.testing.allocator, .{
        .nodes = &nodes,
        .symbols = &symbols,
        .assertions = &.{7},
    });
    defer std.testing.allocator.free(script);
    try std.testing.expect(std.mem.indexOf(u8, script, "(assert (=> h_2 (<= (+ (* 2 h_1) 3) 10)))") != null);
}

test "QF_LIA emitter rejects cyclic expression graphs by depth bound" {
    const nodes = [_]Node{.{ .op = .not, .sort = .boolean, .lhs = 0 }};
    try std.testing.expectError(error.NestingLimitExceeded, emit(std.testing.allocator, .{
        .nodes = &nodes,
        .symbols = &.{},
        .assertions = &.{0},
    }));
}
