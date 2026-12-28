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
        // LSP uses JSON-RPC 2.0. Reject malformed envelopes instead of
        // silently interpreting them as notifications or requests.
        const version = jsonStringField(root, "jsonrpc") orelse continue;
        if (!std.mem.eql(u8, version, "2.0")) continue;

        const method = jsonStringField(root, "method") orelse continue;
        const id_field_present = jsonObjectField(root, "id") != null;
        const id_json = jsonIdJson(allocator, root) catch continue;
        defer if (id_json) |encoded_id| allocator.free(encoded_id);
        const is_notification = isNotificationMethod(method);
        // Notifications must not carry an id; requests must carry a valid
        // integer or string id. In particular, do not silently drop a
        // request-shaped "initialized"/"exit" message without a response.
        if (is_notification and id_field_present) continue;
        if (!is_notification and id_json == null) continue;
        const id = id_json orelse "null";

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

fn isNotificationMethod(method: []const u8) bool {
    return std.mem.eql(u8, method, "initialized") or
        std.mem.eql(u8, method, "exit") or
        std.mem.eql(u8, method, "textDocument/didOpen") or
        std.mem.eql(u8, method, "textDocument/didChange");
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

fn jsonIdJson(allocator: std.mem.Allocator, value: std.json.Value) !?[]u8 {
    const field = jsonObjectField(value, "id") orelse return null;
    return switch (field) {
        .integer => |number| try std.fmt.allocPrint(allocator, "{d}", .{number}),
        .string => |string| try std.json.Stringify.valueAlloc(allocator, string, .{}),
        else => null,
    };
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

test "LSP notifications cannot carry request identifiers" {
    try std.testing.expect(isNotificationMethod("initialized"));
    try std.testing.expect(isNotificationMethod("textDocument/didOpen"));
    try std.testing.expect(!isNotificationMethod("initialize"));
    try std.testing.expect(!isNotificationMethod("shutdown"));
}

test "LSP JSON-RPC envelope requires version 2.0 and distinguishes null ids" {
    const allocator = std.testing.allocator;
    const valid = "{\\"jsonrpc\\":\\"2.0\\",\\"method\\":\\"initialized\\"}";
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, valid, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("2.0", jsonStringField(parsed.value, "jsonrpc").?);
    try std.testing.expect(jsonObjectField(parsed.value, "id") == null);

    const explicit_null = "{\\"jsonrpc\\":\\"2.0\\",\\"method\\":\\"initialized\\",\\"id\\":null}";
    const null_parsed = try std.json.parseFromSlice(std.json.Value, allocator, explicit_null, .{});
    defer null_parsed.deinit();
    try std.testing.expect(jsonObjectField(null_parsed.value, "id") != null);
    try std.testing.expect((try jsonIdJson(allocator, null_parsed.value)) == null);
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
    try std.testing.expect((try jsonIdJson(allocator, parsed.value)) == null);
    const string_id_source = "{\"id\":\"request-42\"}";
    const string_id_parsed = try std.json.parseFromSlice(std.json.Value, allocator, string_id_source, .{});
    defer string_id_parsed.deinit();
    const encoded_id = (try jsonIdJson(allocator, string_id_parsed.value)).?;
    defer allocator.free(encoded_id);
    try std.testing.expectEqualStrings("\"request-42\"", encoded_id);
    const integer_id_source = "{\"id\":42}";
    const integer_id_parsed = try std.json.parseFromSlice(std.json.Value, allocator, integer_id_source, .{});
    defer integer_id_parsed.deinit();
    const encoded_integer_id = (try jsonIdJson(allocator, integer_id_parsed.value)).?;
    defer allocator.free(encoded_integer_id);
    try std.testing.expectEqualStrings("42", encoded_integer_id);
    const position = jsonObjectField(parsed.value, "position") orelse return error.TestUnexpectedResult;
    try std.testing.expect(jsonU32Field(position, "line") == null);
    try std.testing.expectEqual(@as(u32, 2), jsonU32Field(position, "character").?);
}
const maxLspMessageBytes: usize = 16 * 1024 * 1024;
const maxLspHeaderBytes: usize = 8 * 1024;

const ContentLengthHeader = union(enum) {
    other,
    invalid,
    value: usize,
};

fn parseContentLengthHeader(header: []const u8) ContentLengthHeader {
    const colon = std.mem.indexOfScalar(u8, header, ':') orelse return .invalid;
    const name = std.mem.trim(u8, header[0..colon], " \t");
    if (!std.ascii.eqlIgnoreCase(name, "Content-Length")) return .other;
    const value = std.mem.trim(u8, header[colon + 1 ..], " \t");
    if (value.len == 0) return .invalid;
    const length = std.fmt.parseInt(usize, value, 10) catch return .invalid;
    if (length == 0 or length > maxLspMessageBytes) return .invalid;
    return .{ .value = length };
}

test "LSP Content-Length header parsing distinguishes unrelated and invalid headers" {
    try std.testing.expectEqual(@as(usize, 42), parseContentLengthHeader("Content-Length: 42").value);
    try std.testing.expectEqual(@as(usize, 42), parseContentLengthHeader("content-length: 42").value);
    try std.testing.expectEqual(@as(usize, 42), parseContentLengthHeader(" CONTENT-LENGTH : 42 ").value);
    try std.testing.expect(parseContentLengthHeader("Content-Length: 0") == .invalid);
    try std.testing.expect(parseContentLengthHeader("Content-Length: nope") == .invalid);
    try std.testing.expect(parseContentLengthHeader("Content-Length: 16777217") == .invalid);
    try std.testing.expect(parseContentLengthHeader("X-Content-Length: 42") == .other);
}

fn readMessage(allocator: std.mem.Allocator) ?[]u8 {
    var content_len: ?usize = null;
    var header_buf: [256]u8 = undefined;
    var hi: usize = 0;
    var header_overflow = false;
    var header_total: usize = 0;

    while (true) {
        var byte: [1]u8 = undefined;
        const n = platform.readStdin(&byte) catch return null;
        if (n == 0) return null;
        header_total += 1;
        if (header_total > maxLspHeaderBytes) return null;
        if (byte[0] == '\n') {
            const trimmed = std.mem.trim(u8, header_buf[0..hi], &.{ '\r', '\n', ' ' });
            if (trimmed.len == 0) break;
            if (header_overflow) return null;
            switch (parseContentLengthHeader(trimmed)) {
                .other => {},
                .invalid => return null,
                .value => |length| {
                    if (content_len != null) return null;
                    content_len = length;
                },
            }
            hi = 0;
            header_overflow = false;
        } else if (hi < header_buf.len) {
            header_buf[hi] = byte[0];
            hi += 1;
        } else {
            header_overflow = true;
        }
    }

    const message_len = content_len orelse return null;
    const buf = allocator.alloc(u8, message_len) catch return null;
    var total: usize = 0;
    while (total < message_len) {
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
