//! Deterministic versioned interchange for Core module declarations.
const std = @import("std");
const expr = @import("expr");
const engine = @import("engine_expr");
const types = @import("type_registry");
const sexpr = @import("sexpr_dump");

pub const FormatError = error{InvalidClauseCount, InvalidPatternCount, ConstructorMetadataMismatch, OutOfMemory} || sexpr.FormatError;

fn less(_: void, a: []const u8, b: []const u8) bool { return std.mem.lessThan(u8, a, b); }
fn keys(allocator: std.mem.Allocator, map: anytype) std.mem.Allocator.Error![][]const u8 {
    var out = std.ArrayListUnmanaged([]const u8){};
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, map.count());
    var it = map.iterator();
    while (it.next()) |entry| out.appendAssumeCapacity(entry.key_ptr.*);
    std.mem.sort([]const u8, out.items, {}, less);
    return out.toOwnedSlice(allocator);
}
fn quoted(w: anytype, s: []const u8) !void {
    try w.writeByte('"');
    for (s) |c| switch (c) {
        '"' => try w.writeAll("\\\""),
        '\\' => try w.writeAll("\\\\"),
        '\n' => try w.writeAll("\\n"),
        '\r' => try w.writeAll("\\r"),
        '\t' => try w.writeAll("\\t"),
        0...8, 11, 12, 14...0x1f, 0x7f => try w.print("\\x{x:0>2}", .{c}),
        else => try w.writeByte(c),
    };
    try w.writeByte('"');
}
fn expression(w: anytype, store: *const expr.Store, id: expr.Id, allocator: std.mem.Allocator) FormatError!void {
    const s = try sexpr.formatId(store, id, allocator);
    defer allocator.free(s);
    try w.writeAll(s);
}
fn optionalExpression(w: anytype, store: *const expr.Store, value: ?expr.Id, allocator: std.mem.Allocator) FormatError!void {
    if (value) |id| {
        try w.writeAll("(some ");
        try expression(w, store, id, allocator);
        try w.writeByte(')');
    } else try w.writeAll("none");
}

/// Functions are name-sorted; clauses and constructors retain source order.
pub fn formatModule(
    allocator: std.mem.Allocator,
    module_name: []const u8,
    store: *const expr.Store,
    fns: *const std.StringHashMapUnmanaged(engine.FunctionDef),
    registry: *const types.TypeRegistry,
) FormatError![]u8 {
    var out = std.ArrayListUnmanaged(u8){};
    errdefer out.deinit(allocator);
    const w = out.writer(allocator);
    try w.writeAll("(module ");
    try quoted(w, module_name);
    try w.writeAll(" 1\n  (types");

    const type_names = try keys(allocator, registry.types);
    defer allocator.free(type_names);
    for (type_names) |type_name| {
        const info = registry.get(type_name) orelse unreachable;
        try w.writeAll("\n    (type ");
        try quoted(w, info.name);
        try w.writeAll(" (params");
        for (info.params) |param| {
            try w.writeAll(" (param ");
            try quoted(w, param.name);
            try w.writeByte(' ');
            try optionalExpression(w, store, param.ty, allocator);
            try w.writeByte(')');
        }
        try w.writeAll(") (constructors");
        for (info.ctors) |ctor| {
            if (ctor.arg_types.len != ctor.arity) return error.ConstructorMetadataMismatch;
            try w.writeAll(" (constructor ");
            try quoted(w, ctor.name);
            try w.print(" {d} (arg-types", .{ctor.arity});
            for (ctor.arg_types) |arg_ty| {
                try w.writeByte(' ');
                try expression(w, store, arg_ty, allocator);
            }
            try w.writeByte(')');
            const qualified_ctor = try std.fmt.allocPrint(allocator, "{s}.{s}", .{ module_name, ctor.name });
            const ctor_def = fns.get(qualified_ctor) orelse fns.get(ctor.name);
            allocator.free(qualified_ctor);
            const def = ctor_def orelse return error.ConstructorMetadataMismatch;
            if (def.ctor_arity == null or def.ctor_arity.? != ctor.arity or def.num_clauses != 0 or ctor.arity > def.ctor_field_kinds.len)
                return error.ConstructorMetadataMismatch;
            try w.writeAll(" (runtime (tag ");
            if (def.ctor_tag) |tag| try w.print("(some {d})", .{tag}) else try w.writeAll("none");
            try w.print(") (nary {d}) (heap-tagless {s}) (field-kinds", .{ def.ctor_data_nary, if (def.ctor_heap_tagless) "true" else "false" });
            for (def.ctor_field_kinds[0..ctor.arity]) |kind| try w.print(" {s}", .{@tagName(kind)});
            try w.writeAll("))");
            try w.writeByte(')');
        }
        try w.writeAll("))");
    }

    try w.writeAll(")\n  (functions");
    const fn_names = try keys(allocator, fns);
    defer allocator.free(fn_names);
    for (fn_names) |name| {
        const def = fns.get(name) orelse unreachable;
        if (def.ctor_arity != null or def.num_clauses == 0) continue;
        if (def.num_clauses > def.clauses.len) return error.InvalidClauseCount;
        try w.writeAll("\n    (function ");
        try quoted(w, name);
        try w.writeAll(" (clauses");
        for (def.clauses[0..def.num_clauses]) |clause| {
            if (clause.num_patterns > clause.patterns.len) return error.InvalidPatternCount;
            try w.writeAll(" (clause (patterns");
            for (clause.patterns[0..clause.num_patterns]) |pattern| {
                try w.writeByte(' ');
                try expression(w, store, pattern, allocator);
            }
            try w.writeAll(") (guard ");
            try optionalExpression(w, store, clause.guard, allocator);
            try w.writeAll(") (return-type ");
            try optionalExpression(w, store, clause.return_type, allocator);
            try w.writeAll(") (body ");
            try expression(w, store, clause.body, allocator);
            try w.writeAll("))");
        }
        try w.writeAll("))");
    }
    try w.writeAll(")\n)\n");
    return out.toOwnedSlice(allocator);
}

test "module dump is deterministic and preserves declaration order" {
    const a = std.testing.allocator;
    var store = expr.Store.init(a);
    defer store.deinit();
    var fns = std.StringHashMapUnmanaged(engine.FunctionDef){};
    defer { var it = fns.iterator(); while (it.next()) |e| a.free(e.key_ptr.*); fns.deinit(a); }
    var registry = types.TypeRegistry.init(a);
    defer registry.deinit();

    const x = try store.sym("x");
    const y = try store.sym("y");
    const one = try store.int(1);
    const two = try store.int(2);
    var foo = engine.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try foo.addClause(&.{x}, one, null);
    foo.setLastGuard(try store.boolean(true));
    try foo.addClause(&.{y}, two, null);
    try fns.put(a, try a.dupe(u8, "foo"), foo);

    const nat = try store.sym("Nat");
    const params = try a.alloc(types.ParamInfo, 1);
    params[0] = .{ .name = try a.dupe(u8, "n"), .ty = nat };
    const ctors = try a.alloc(types.CtorInfo, 2);
    ctors[0] = .{ .name = try a.dupe(u8, "Nil"), .arity = 0, .arg_types = try a.alloc(expr.Id, 0) };
    ctors[1] = .{ .name = try a.dupe(u8, "Cons"), .arity = 2, .arg_types = try a.dupe(expr.Id, &.{nat, x}) };
    try registry.register(.{ .name = try a.dupe(u8, "Vec"), .params = params, .ctors = ctors });

    const nil_def = engine.FunctionDef{ .clauses = undefined, .num_clauses = 0, .ctor_arity = 0, .ctor_tag = 0 };
    var cons_def = engine.FunctionDef{ .clauses = undefined, .num_clauses = 0, .ctor_arity = 2, .ctor_tag = 1, .ctor_data_nary = 1 };
    cons_def.ctor_field_kinds[0] = .int;
    cons_def.ctor_field_kinds[1] = .unknown;
    try fns.put(a, try a.dupe(u8, "Demo.Nil"), nil_def);
    try fns.put(a, try a.dupe(u8, "Demo.Cons"), cons_def);

    const first = try formatModule(a, "Demo", &store, &fns, &registry);
    defer a.free(first);
    const second = try formatModule(a, "Demo", &store, &fns, &registry);
    defer a.free(second);
    try std.testing.expectEqualStrings(first, second);
    const nil_pos = std.mem.indexOf(u8, first, "(constructor \"Nil\" 0").?;
    const cons_pos = std.mem.indexOf(u8, first, "(constructor \"Cons\" 2").?;
    try std.testing.expect(nil_pos < cons_pos);
    const clause_x = std.mem.indexOf(u8, first, "(clause (patterns x)").?;
    const clause_y = std.mem.indexOf(u8, first, "(clause (patterns y)").?;
    try std.testing.expect(clause_x < clause_y);
}
