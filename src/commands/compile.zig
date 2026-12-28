const std = @import("std");
const expr = @import("expr");
const platform = @import("platform");
const parse = @import("parse");
const heaven_expr = @import("heaven_expr");
const codegen = @import("../backend/codegen.zig");

/// Convertit un pointeur C nul-terminé (issu de Tree-sitter) en slice Zig.
pub fn span(ptr: [*c]const u8) []const u8 {
    if (ptr == null) return "";
    return std.mem.span(ptr);
}

pub fn runCompile(allocator: std.mem.Allocator, file_path: []const u8) !void {
    platform.debug.print("[COMPILER] Compilation de {s}...\n", .{file_path});

    // Lecture en flux : la taille totale du source ne détermine plus le pic mémoire.
    // Seule la ligne courante est matérialisée; le buffer de lecture reste fixe.
    const file = try std.fs.cwd().openFile(file_path, .{});
    defer file.close();

    // Pipeline canonique : Heaven (store+engine+env) → Parser → S-expr → Core
    var heaven = heaven_expr.Heaven.init(allocator) catch return error.HeavenInit;
    defer {
        heaven.deinit();
    }

    var parser = parse.Parser.init(heaven.store, &heaven.engine, heaven.env, allocator);
    defer parser.deinit();

    const out_file = try std.fs.cwd().createFile("output.c", .{});
    defer out_file.close();
    try out_file.writeAll("// Code généré par Heaven Compiler\n#include <stdio.h>\n\n");

    var emitter = codegen.CodeGenerator.init(heaven.store);

    // Parser et émettre chaque ligne dès qu'elle est complète.
    // La lecture est bornée en chunks; une ligne longue grandit à la demande.
    var chunk: [16 * 1024]u8 = undefined;
    var line_buffer: std.ArrayListUnmanaged(u8) = .{};
    defer line_buffer.deinit(allocator);

    while (true) {
        const count = try file.read(&chunk);
        if (count == 0) break;

        var start: usize = 0;
        for (chunk[0..count], 0..) |byte, index| {
            if (byte != '\n') continue;
            try line_buffer.appendSlice(allocator, chunk[start..index]);
            const line = line_buffer.items;
            const trimmed = std.mem.trim(u8, line, " \t\r");
            if (trimmed.len != 0 and trimmed[0] != '#' and trimmed[0] != '/') {
                const root_id = try parser.parseSExpr(trimmed);
                try emitter.emitC(out_file, root_id);
                try out_file.writeAll(";\n");
            }
            line_buffer.clearRetainingCapacity();
            start = index + 1;
        }
        if (start < count) try line_buffer.appendSlice(allocator, chunk[start..count]);
    }

    // Traiter la dernière ligne si le fichier ne se termine pas par '\n'.
    if (line_buffer.items.len != 0) {
        const trimmed = std.mem.trim(u8, line_buffer.items, " \t\r");
        if (trimmed.len != 0 and trimmed[0] != '#' and trimmed[0] != '/') {
            const root_id = try parser.parseSExpr(trimmed);
            try emitter.emitC(out_file, root_id);
            try out_file.writeAll(";\n");
        }
    }

    platform.debug.print("[COMPILER] Succès : output.c généré.\n", .{});
}

pub fn emitFnDecl(
    allocator: std.mem.Allocator,
    source: []const u8,
    node: anytype,
    writer: anytype,
    header_writer: anytype,
) !void {
    _ = allocator;
    _ = header_writer;

    // Récupération du morceau de code source correspondant au nœud
    if (@hasField(@TypeOf(node), "start_byte") and @hasField(@TypeOf(node), "end_byte")) {
        const slice = source[node.start_byte..node.end_byte];
        try writer.writeAll(slice);
    } else {
        try writer.writeAll("// fn decl\n");
    }
}

pub fn emitStructDecl(
    source: []const u8,
    node: anytype,
    writer: anytype,
) !void {
    if (@hasField(@TypeOf(node), "start_byte") and @hasField(@TypeOf(node), "end_byte")) {
        const slice = source[node.start_byte..node.end_byte];
        try writer.writeAll(slice);
    } else {
        try writer.writeAll("// struct decl\n");
    }
}

pub fn emitEnumDecl(
    source: []const u8,
    node: anytype,
    writer: anytype,
) !void {
    if (@hasField(@TypeOf(node), "start_byte") and @hasField(@TypeOf(node), "end_byte")) {
        const slice = source[node.start_byte..node.end_byte];
        try writer.writeAll(slice);
    } else {
        try writer.writeAll("// enum decl\n");
    }
}

pub fn emitEffectDecl(
    source: []const u8,
    node: anytype,
    writer: anytype,
) !void {
    if (@hasField(@TypeOf(node), "start_byte") and @hasField(@TypeOf(node), "end_byte")) {
        const slice = source[node.start_byte..node.end_byte];
        try writer.writeAll(slice);
    } else {
        try writer.writeAll("// effect decl\n");
    }
}

pub fn emitTestDecl(
    source: []const u8,
    node: anytype,
    writer: anytype,
) !void {
    if (@hasField(@TypeOf(node), "start_byte") and @hasField(@TypeOf(node), "end_byte")) {
        const slice = source[node.start_byte..node.end_byte];
        try writer.writeAll(slice);
    } else {
        try writer.writeAll("// test decl\n");
    }
}
