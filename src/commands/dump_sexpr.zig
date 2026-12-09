const std = @import("std");
const heaven_expr = @import("heaven_expr");
const sexpr_dump = @import("../core/sexpr_dump.zig");
const test_runner = @import("../runtime/test_runner.zig");

pub fn runDumpSexpr(allocator: std.mem.Allocator, file_path: []const u8, diag: bool) !void {
    const content = try std.fs.cwd().readFileAlloc(allocator, file_path, 10 * 1024 * 1024);
    defer allocator.free(content);

    var statements: std.ArrayListUnmanaged([]const u8) = .{};
    defer {
        for (statements.items) |st| allocator.free(st);
        statements.deinit(allocator);
    }
    try test_runner.splitStatements(allocator, content, &statements);

    var h = try heaven_expr.Heaven.init(allocator);
    defer h.deinit();

    for (statements.items) |stmt| {
        const t = std.mem.trim(u8, stmt, " \t\r\n");
        if (t.len == 0) continue;
        
        const id = h.parseExpression(t) catch |err| {
            std.debug.print("# ERROR parse: {s} ({s})\n", .{ t, @errorName(err) });
            continue;
        };
        
        if (diag) {
            const node = h.store.get(id);
            std.debug.print("[ID:{d} Tag:{s} SpanA:{d}..{d} SpanB:{d}..{d}] ", .{
                id,
                @tagName(node.tag),
                node.span_a.start,
                node.span_a.start + node.span_a.len,
                node.span_b.start,
                node.span_b.start + node.span_b.len,
            });
        }
        const sexpr = sexpr_dump.formatId(h.store, id, allocator) catch |err| {
            std.debug.print("# ERROR format: {s} ({s})\n", .{ t, @errorName(err) });
            continue;
        };
        defer allocator.free(sexpr);
        std.debug.print("{s}\n", .{sexpr});
    }
}
