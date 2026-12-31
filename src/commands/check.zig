const std = @import("std");
const expr = @import("expr");
const platform = @import("platform");
const ts = platform.ts;

const Scope = @import("../compiler/scope.zig").Scope;
const DiagnosticList = @import("../compiler/diagnostics.zig").DiagnosticList;
const Bridge = @import("../compiler/ast_bridge.zig").Bridge;
const Typer = @import("../compiler/typer.zig").Typer;
const scope_check = @import("../core/scope_check.zig");

pub fn runCheck(allocator: std.mem.Allocator, file_path: []const u8) !void {
    const source = platform.fs.cwd().readFileAlloc(allocator, file_path, 10 * 1024 * 1024) catch |err| {
        platform.debug.print("Error reading {s}: {s}\n", .{ file_path, @errorName(err) });
        return err;
    };
    defer allocator.free(source);

    const parser = ts.ts_parser_new() orelse {
        platform.debug.print("Cannot check {s}: Tree-sitter parser allocation failed\n", .{file_path});
        return error.ParserAllocationFailed;
    };
    defer ts.ts_parser_delete(parser);

    if (!ts.ts_parser_set_language(parser, platform.tree_sitter_heaven())) {
        platform.debug.print("Cannot check {s}: Heaven grammar is unavailable\n", .{file_path});
        return error.GrammarUnavailable;
    }

    const tree = ts.ts_parser_parse_string(parser, null, source.ptr, @intCast(source.len)) orelse {
        platform.debug.print("Cannot check {s}: Tree-sitter returned no syntax tree\n", .{file_path});
        return error.ParseFailed;
    };
    defer ts.ts_tree_delete(tree);

    const root = ts.ts_tree_root_node(tree);
    if (ts.ts_node_has_error(root)) {
        platform.debug.print("Cannot check {s}: source contains syntax errors\n", .{file_path});
        return error.InvalidSyntax;
    }

    // platform.debug.print("ROOT={s} children={d} error={}\n", .{ts.ts_node_type(root), ts.ts_node_child_count(root), ts.ts_node_has_error(root),},);

    var store = expr.Store.init(allocator);
    defer store.deinit();

    var scope = Scope.init(allocator);
    defer scope.deinit();
    if (scope.allocation_failed) return error.OutOfMemory;
    try scope.addBuiltins();

    var diags = DiagnosticList.init(allocator);
    defer diags.deinit();

    var bridge = Bridge.init(allocator, &store, &scope, &diags, source);
    defer bridge.deinitRoots();
    defer bridge.deinitPositions();
    try bridge.buildFile(root);

    var typer = Typer.init(allocator, &store, &diags);
    defer typer.deinit();
    typer.node_positions = &bridge.node_positions;
    typer.node_end_positions = &bridge.node_end_positions;
    typer.checkAll();
    if (typer.allocation_failed or diags.allocation_failed) return error.OutOfMemory;

    // v2 : walker unbound. Opt-in via HEAVEN_CHECK_STRICT=1.
    var unbound: usize = 0;
    if (try std.process.hasEnvVar(allocator, "HEAVEN_CHECK_STRICT")) {
        // Scan source pour les alias d'import (`import "..." as X`).
        // Bridge.buildFile ne traite pas import_decl, donc le walker
        // ne voit jamais les alias sans ce scan. Session 45, fix
        // 2026-11-10.
        var aliases: std.ArrayListUnmanaged([]const u8) = .{};
        defer aliases.deinit(allocator);
        {
            var idx: usize = 0;
            while (std.mem.indexOfPos(u8, source, idx, " as ")) |pos| {
                const start = pos + 4;
                var end = start;
                while (end < source.len and (std.ascii.isAlphanumeric(source[end]) or source[end] == '_')) : (end += 1) {}
                if (end > start) {
                    aliases.append(allocator, source[start..end]) catch return error.OutOfMemory;
                }
                idx = end;
            }
        }
        unbound = try scope_check.checkUnboundV2(allocator, &store, bridge.roots.items, aliases.items, &bridge.node_positions, &diags);
    }

    if (diags.items.items.len > 0 or diags.allocation_failed or unbound > 0) {
        diags.print(file_path);
        return error.HasDiagnostics;
    }
}
