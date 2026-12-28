const std = @import("std");
const handler = @import("handler.zig");
const platform = @import("platform");
const ts = platform.ts;

pub fn runLsp(allocator: std.mem.Allocator) anyerror!void {
    const parser = ts.ts_parser_new() orelse return;
    defer ts.ts_parser_delete(parser);
    if (!ts.ts_parser_set_language(parser, platform.tree_sitter_heaven())) return;

    var doc_text: ?[]u8 = null;
    defer if (doc_text) |t| allocator.free(t);

    while (true) {
        const content = readMessage(allocator) orelse break;
        defer allocator.free(content);

        const parsed = std.json.parseFromSlice(std.json.Value, allocator, content, .{}) catch continue;
        defer parsed.deinit();
        const root = parsed.value;
        if (root != .object) continue;

        const method = jsonStringField(root, "method") orelse continue;
        const id = jsonIntegerField(root, "id") orelse 0;

        const response: ?[]u8 = blk: {
            if (std.mem.eql(u8, method, "initialize")) {
                break :blk handler.handleInitialize(allocator, id) catch null;
            } else if (std.mem.eql(u8, method, "initialized")) {
                break :blk null;
            } else if (std.mem.eql(u8, method, "shutdown")) {
                break :blk handler.handleShutdown(allocator, id) catch null;
            } else if (std.mem.eql(u8, method, "exit")) {
                return;
            } else if (std.mem.eql(u8, method, "textDocument/didOpen")) {
                const params = jsonObjectField(root, "params") orelse break :blk null;
                const document = jsonObjectField(params, "textDocument") orelse break :blk null;
                const uri = jsonStringField(document, "uri") orelse break :blk null;
                const text = jsonStringField(document, "text") orelse break :blk null;

                const owned_text = replaceDocumentText(allocator, &doc_text, text) catch break :blk null;
                break :blk handler.runDiagnostics(allocator, parser, uri, owned_text) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/didChange")) {
                const params = jsonObjectField(root, "params") orelse break :blk null;
                const document = jsonObjectField(params, "textDocument") orelse break :blk null;
                const uri = jsonStringField(document, "uri") orelse break :blk null;
                const text = jsonFirstChangeText(params) orelse break :blk null;

                const owned_text = replaceDocumentText(allocator, &doc_text, text) catch break :blk null;
                break :blk handler.runDiagnostics(allocator, parser, uri, owned_text) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/hover")) {
                if (doc_text) |text| {
                    const params = jsonObjectField(root, "params") orelse break :blk handler.handleHover(allocator, id) catch null;
                    const position = jsonObjectField(params, "position") orelse break :blk handler.handleHover(allocator, id) catch null;
                    const line = jsonU32Field(position, "line") orelse break :blk handler.handleHover(allocator, id) catch null;
                    const col = jsonU32Field(position, "character") orelse break :blk handler.handleHover(allocator, id) catch null;
                    break :blk handler.handleHoverWithText(allocator, id, parser, text, line, col) catch null;
                }
                break :blk handler.handleHover(allocator, id) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/completion")) {
                break :blk handler.handleCompletion(allocator, id) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/documentSymbol")) {
                if (doc_text) |text| {
                    break :blk handler.handleDocumentSymbols(allocator, id, parser, text) catch null;
                }
                break :blk null;
            } else {
                break :blk null;
            }
        };

        if (response) |resp| {
            defer allocator.free(resp);
            writeMessage(resp);
        }
    }
}

/// Replace the owned document buffer transactionally: allocation must succeed
/// before the old buffer is released, so an OOM leaves the current document valid.
fn replaceDocumentText(allocator: std.mem.Allocator, current: *?[]u8, text: []const u8) ![]u8 {
    const replacement = try allocator.dupe(u8, text);
    if (current.*) |previous| allocator.free(previous);
    current.* = replacement;
    return replacement;
}

test "LSP document text replacement preserves ownership across updates" {
    const allocator = std.testing.allocator;
    var current: ?[]u8 = null;
    defer if (current) |owned| allocator.free(owned);

    const first = try replaceDocumentText(allocator, &current, "first");
    try std.testing.expectEqualStrings("first", first);
    const second = try replaceDocumentText(allocator, &current, "second");
    try std.testing.expectEqualStrings("second", second);
    try std.testing.expectEqualStrings("second", current.?);
}

fn jsonObjectField(value: std.json.Value, key: []const u8) ?std.json.Value {
    if (value != .object) return null;
    return value.object.get(key);
}

fn jsonStringField(value: std.json.Value, key: []const u8) ?[]const u8 {
    const field = jsonObjectField(value, key) orelse return null;
    if (field != .string) return null;
    return field.string;
}

fn jsonIntegerField(value: std.json.Value, key: []const u8) ?i64 {
    const field = jsonObjectField(value, key) orelse return null;
    if (field != .integer) return null;
    return field.integer;
}

fn jsonU32Field(value: std.json.Value, key: []const u8) ?u32 {
    const field = jsonObjectField(value, key) orelse return null;
    if (field != .integer or field.integer < 0) return null;
    if (field.integer > 0xFFFF_FFFF) return null;
    return @intCast(field.integer);
}

fn jsonFirstChangeText(params: std.json.Value) ?[]const u8 {
    const changes = jsonObjectField(params, "contentChanges") orelse return null;
    if (changes != .array or changes.array.items.len == 0) return null;
    return jsonStringField(changes.array.items[0], "text");
}

test "LSP JSON-RPC parser decodes document text escapes" {
    const allocator = std.testing.allocator;
    const source =
        \\{"method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///tmp/a.hvn","text":"line one\\nline two\\t\\\"quoted\\\" \\\\ 😀"}}}
    ;
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{});
    defer parsed.deinit();

    const params = jsonObjectField(parsed.value, "params") orelse return error.TestUnexpectedResult;
    const document = jsonObjectField(params, "textDocument") orelse return error.TestUnexpectedResult;
    const uri = jsonStringField(document, "uri") orelse return error.TestUnexpectedResult;
    const text = jsonStringField(document, "text") orelse return error.TestUnexpectedResult;

    try std.testing.expectEqualStrings("file:///tmp/a.hvn", uri);
    try std.testing.expectEqualStrings("line one\nline two\t\"quoted\" \\ 😀", text);
}

test "LSP JSON-RPC parser reads full document change payload" {
    const allocator = std.testing.allocator;
    const source =
        \\{"params":{"textDocument":{"uri":"file:///tmp/a.hvn"},"contentChanges":[{"text":"x\\ny"}]}}
    ;
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{});
    defer parsed.deinit();

    const params = jsonObjectField(parsed.value, "params") orelse return error.TestUnexpectedResult;
    const text = jsonFirstChangeText(params) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("x\ny", text);
}

test "LSP JSON-RPC fields reject wrong types and negative positions" {
    const allocator = std.testing.allocator;
    const source =
        \\{"method":7,"id":"request","position":{"line":-1,"character":2}}
    ;
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{});
    defer parsed.deinit();

    try std.testing.expect(jsonStringField(parsed.value, "method") == null);
    try std.testing.expect(jsonIntegerField(parsed.value, "id") == null);
    const position = jsonObjectField(parsed.value, "position") orelse return error.TestUnexpectedResult;
    try std.testing.expect(jsonU32Field(position, "line") == null);
    try std.testing.expectEqual(@as(u32, 2), jsonU32Field(position, "character").?);
}
fn readMessage(allocator: std.mem.Allocator) ?[]u8 {
    var content_len: usize = 0;
    var header_buf: [256]u8 = undefined;
    var hi: usize = 0;

    while (true) {
        var byte: [1]u8 = undefined;
        const n = platform.readStdin(&byte) catch return null;
        if (n == 0) return null;
        if (byte[0] == '\n') {
            const trimmed = std.mem.trim(u8, header_buf[0..hi], &.{ '\r', '\n', ' ' });
            if (trimmed.len == 0) break;
            if (std.mem.startsWith(u8, trimmed, "Content-Length: ")) {
                content_len = std.fmt.parseInt(usize, trimmed["Content-Length: ".len..], 10) catch 0;
            }
            hi = 0;
        } else {
            if (hi < header_buf.len) {
                header_buf[hi] = byte[0];
                hi += 1;
            }
        }
    }

    if (content_len == 0) return null;

    const buf = allocator.alloc(u8, content_len) catch return null;
    var total: usize = 0;
    while (total < content_len) {
        const n = platform.readStdin(buf[total..]) catch {
            allocator.free(buf);
            return null;
        };
        if (n == 0) {
            allocator.free(buf);
            return null;
        }
        total += n;
    }
    return buf;
}

fn writeMessage(content: []const u8) void {
    var header_buf: [64]u8 = undefined;
    const header = std.fmt.bufPrint(&header_buf, "Content-Length: {d}\r\n\r\n", .{content.len}) catch return;
    _ = platform.writeStdout(header) catch {};
    _ = platform.writeStdout(content) catch {};
}

fn extractId(json: []const u8) i64 {
    const needle = [_]u8{ '"', 'i', 'd', '"', ':' };
    const pos = std.mem.indexOf(u8, json, &needle) orelse return 0;
    const rest = json[pos + needle.len ..];
    const trimmed = std.mem.trim(u8, rest[0..@min(rest.len, 20)], &.{ ' ', '\t' });
    var end: usize = 0;
    while (end < trimmed.len and ((trimmed[end] >= '0' and trimmed[end] <= '9') or trimmed[end] == '-')) {
        end += 1;
    }
    if (end == 0) return 0;
    return std.fmt.parseInt(i64, trimmed[0..end], 10) catch 0;
}

fn extractString(json: []const u8, field: []const u8) ?[]const u8 {
    var search_buf: [64]u8 = undefined;
    search_buf[0] = '"';
    @memcpy(search_buf[1..][0..field.len], field);
    search_buf[1 + field.len] = '"';
    const search = search_buf[0 .. field.len + 2];

    const key_pos = std.mem.indexOf(u8, json, search) orelse return null;
    const after_key = json[key_pos + search.len ..];

    const colon = std.mem.indexOf(u8, after_key, ":") orelse return null;
    const after_colon = after_key[colon + 1 ..];

    var i: usize = 0;
    while (i < after_colon.len and after_colon[i] != '"') : (i += 1) {}
    if (i >= after_colon.len) return null;
    const rest = after_colon[i + 1 ..];
    var j: usize = 0;
    while (j < rest.len and rest[j] != '"') : (j += 1) {}
    if (j == 0) return null;
    return rest[0..j];
}

fn extractText(json: []const u8) ?[]const u8 {
    const needle = [_]u8{ '"', 't', 'e', 'x', 't', '"', ':', '"' };
    const pos = std.mem.indexOf(u8, json, &needle) orelse return null;
    const rest = json[pos + needle.len ..];

    var end: usize = 0;
    var escaped = false;
    while (end < rest.len) {
        if (escaped) {
            escaped = false;
        } else if (rest[end] == '\\') {
            escaped = true;
        } else if (rest[end] == '"') {
            break;
        }
        end += 1;
    }
    return rest[0..end];
}

fn extractLine(json: []const u8) u32 {
    const needle = [_]u8{ '"', 'l', 'i', 'n', 'e', '"', ':' };
    const pos = std.mem.indexOf(u8, json, &needle) orelse return 0;
    const rest = json[pos + needle.len ..];
    var end: usize = 0;
    while (end < rest.len and rest[end] >= '0' and rest[end] <= '9') : (end += 1) {}
    return std.fmt.parseInt(u32, rest[0..end], 10) catch 0;
}

fn extractChar(json: []const u8) u32 {
    const needle = [_]u8{ '"', 'c', 'h', 'a', 'r', 'a', 'c', 't', 'e', 'r', '"', ':' };
    const pos = std.mem.indexOf(u8, json, &needle) orelse return 0;
    const rest = json[pos + needle.len ..];
    var end: usize = 0;
    while (end < rest.len and rest[end] >= '0' and rest[end] <= '9') : (end += 1) {}
    return std.fmt.parseInt(u32, rest[0..end], 10) catch 0;
}
