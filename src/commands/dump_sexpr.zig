//! CLI du dump S-expression canonique.
//!
//! Le format produit est un contrat d'interchange Core : aucune sortie partielle
//! n'est écrite si un statement est invalide ou non représentable.

const std = @import("std");
const heaven_expr = @import("heaven_expr");
const platform = @import("platform");
const sexpr_dump = @import("../core/sexpr_dump.zig");
const test_runner = @import("../runtime/test_runner.zig");

const max_source_bytes = 10 * 1024 * 1024;

/// Reject truncated or unbalanced explicit S-expressions before the permissive
/// surface parser can reinterpret them as symbols.
fn hasBalancedSExprDelimiters(source: []const u8) bool {
    var depth: usize = 0;
    var in_string = false;
    var escaped = false;
    for (source) |c| {
        if (in_string) {
            if (escaped) {
                escaped = false;
            } else if (c == '\\') {
                escaped = true;
            } else if (c == '"') {
                in_string = false;
            }
            continue;
        }
        switch (c) {
            '"' => in_string = true,
            '(' => depth += 1,
            ')' => {
                if (depth == 0) return false;
                depth -= 1;
            },
            else => {},
        }
    }
    return !in_string and depth == 0;
}

fn isUnsupportedDeclaration(statement: []const u8) bool {
    const heads = [_][]const u8{
        "fn ",       "fun ",      "data ",     "import ",
        "test ",     "let ",      "theorem ",  "class ",
        "instance ", "sig ",      "module ",
    };
    for (heads) |head| {
        if (std.mem.startsWith(u8, statement, head)) return true;
    }
    return false;
}

pub fn runDumpSexpr(
    allocator: std.mem.Allocator,
    file_path: []const u8,
    diag: bool,
) anyerror!void {
    if (diag) {
        std.debug.print(
            "heaven dump-sexpr: --diag is not implemented; canonical output only.\n",
            .{},
        );
        return error.InvalidArgs;
    }

    const source = try std.fs.cwd().readFileAlloc(allocator, file_path, max_source_bytes);
    defer allocator.free(source);

    var statements: std.ArrayListUnmanaged([]const u8) = .{};
    defer {
        for (statements.items) |statement| allocator.free(statement);
        statements.deinit(allocator);
    }
    try test_runner.splitStatements(allocator, source, &statements);

    var heaven = try heaven_expr.Heaven.init(allocator);
    defer {
        heaven.deinit();
        allocator.destroy(heaven);
    }

    // Construire toute la sortie avant de toucher stdout : un échec ne doit
    // jamais laisser croire qu'un dump tronqué est un artefact canonique.
    var output: std.ArrayListUnmanaged(u8) = .{};
    defer output.deinit(allocator);

    for (statements.items, 0..) |statement, index| {
        const trimmed = std.mem.trim(u8, statement, " \t\r\n");
        if (trimmed.len == 0) continue;

        if (isUnsupportedDeclaration(trimmed)) {
            std.debug.print(
                "heaven dump-sexpr: {s}: statement {d}: declaration is outside the Core expression dump: {s}\n",
                .{ file_path, index + 1, trimmed },
            );
            return error.UnsupportedDeclaration;
        }

        const is_explicit_sexpr = trimmed[0] == '"' or trimmed[0] == ')' or
            (trimmed[0] == '(' and !std.mem.startsWith(u8, trimmed, "(λ"));
        if (is_explicit_sexpr and !hasBalancedSExprDelimiters(trimmed)) {
            std.debug.print(
                "heaven dump-sexpr: {s}: statement {d}: unbalanced S-expression delimiters: {s}\\n",
                .{ file_path, index + 1, trimmed },
            );
            return error.InvalidInput;
        }

        const id = (if (is_explicit_sexpr)
            heaven.parser.parseSExpr(trimmed)
        else
            heaven.parseExpression(trimmed)) catch |err| {
            std.debug.print(
                "heaven dump-sexpr: {s}: statement {d}: parse failed ({s}): {s}\n",
                .{ file_path, index + 1, @errorName(err), trimmed },
            );
            return error.InvalidInput;
        };

        const formatted = sexpr_dump.formatId(heaven.store, id, allocator) catch |err| {
            std.debug.print(
                "heaven dump-sexpr: {s}: statement {d}: Core expression is not representable ({s}): {s}\n",
                .{ file_path, index + 1, @errorName(err), trimmed },
            );
            return error.UnsupportedExpr;
        };
        defer allocator.free(formatted);

        try output.appendSlice(allocator, formatted);
        try output.append(allocator, '\n');
    }

    var stdout_buffer: [4096]u8 = undefined;
    const stdout = platform.fs.File.stdout().writer(&stdout_buffer);
    try stdout.file.writeAll(output.items);
}
