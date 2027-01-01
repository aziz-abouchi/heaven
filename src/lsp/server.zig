const std = @import("std");
const handler = @import("handler.zig");
const platform = @import("platform");
const ts = platform.ts;

pub fn runLsp(allocator: std.mem.Allocator) anyerror!void {
    // platform.debug.print("Heaven LSP starting...\n", .{});

    const parser = ts.ts_parser_new() orelse {
        platform.debug.print("LSP startup failed: Tree-sitter parser allocation failed\n", .{});
        return error.ParserAllocationFailed;
    };
    defer ts.ts_parser_delete(parser);
    if (!ts.ts_parser_set_language(parser, platform.tree_sitter_heaven())) {
        platform.debug.print("LSP startup failed: Heaven grammar is unavailable\n", .{});
        return error.GrammarUnavailable;
    }

    var doc_text: ?[]u8 = null;
    defer if (doc_text) |t| allocator.free(t);

    while (true) {
        const content = readMessage(allocator) orelse break;
        defer allocator.free(content);

        const id = extractId(content);
        const method = extractString(content, "method");

        if (method == null) continue;
        const m = method.?;

        const response: ?[]u8 = blk: {
            if (std.mem.eql(u8, m, "initialize")) {
                break :blk handler.handleInitialize(allocator, id) catch null;
            } else if (std.mem.eql(u8, m, "initialized")) {
                break :blk null;
            } else if (std.mem.eql(u8, m, "shutdown")) {
                break :blk handler.handleShutdown(allocator, id) catch null;
            } else if (std.mem.eql(u8, m, "exit")) {
                return;
            } else if (std.mem.eql(u8, m, "textDocument/didOpen") or std.mem.eql(u8, m, "textDocument/didChange")) {
                const uri = extractString(content, "uri") orelse break :blk null;
                const text = extractText(content) orelse break :blk null;

                if (doc_text) |t| allocator.free(t);
                doc_text = allocator.dupe(u8, text) catch break :blk null;
                break :blk handler.runDiagnostics(allocator, parser, uri, doc_text.?) catch null;
            } else if (std.mem.eql(u8, m, "textDocument/hover")) {
                if (doc_text) |text| {
                    const line = extractLine(content);
                    const col = extractChar(content);
                    break :blk handler.handleHoverWithText(allocator, id, parser, text, line, col) catch null;
                }
                break :blk handler.handleHover(allocator, id) catch null;
            } else if (std.mem.eql(u8, m, "textDocument/completion")) {
                break :blk handler.handleCompletion(allocator, id) catch null;
            } else if (std.mem.eql(u8, m, "textDocument/documentSymbol")) {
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

const MAX_LSP_MESSAGE_BYTES: usize = 16 * 1024 * 1024;
const MAX_LSP_HEADER_LINE_BYTES: usize = 256;
const MAX_LSP_HEADER_BYTES: usize = 8 * 1024;

fn headerBudgetAllowsNextByte(consumed: usize) bool {
    return consumed < MAX_LSP_HEADER_BYTES;
}

fn stripHeaderCarriageReturn(line: []const u8) ?[]const u8 {
    if (line.len == 0 or line[line.len - 1] != '\r') return null;
    return line[0 .. line.len - 1];
}

fn readMessage(allocator: std.mem.Allocator) ?[]u8 {
    var content_len: ?usize = null;
    var header_buf: [MAX_LSP_HEADER_LINE_BYTES]u8 = undefined;
    var hi: usize = 0;
    var header_bytes: usize = 0;
    var header_overflow = false;

    while (true) {
        var byte: [1]u8 = undefined;
        const n = platform.readStdin(&byte) catch return null;
        if (n == 0) return null;
        if (!headerBudgetAllowsNextByte(header_bytes)) return null;
        header_bytes += 1;

        if (byte[0] == '\n') {
            if (header_overflow) return null;
            const line = stripHeaderCarriageReturn(header_buf[0..hi]) orelse return null;
            if (line.len == 0) break;

            parseHeaderLine(line, &content_len) catch return null;

            hi = 0;
            header_overflow = false;
        } else if (!header_overflow) {
            if (hi == header_buf.len) {
                header_overflow = true;
            } else {
                header_buf[hi] = byte[0];
                hi += 1;
            }
        }
    }

    const body_len = content_len orelse return null;
    const buf = allocator.alloc(u8, body_len) catch return null;
    var total: usize = 0;
    while (total < body_len) {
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

fn parseHeaderLine(line: []const u8, content_len: *?usize) error{MalformedHeader, DuplicateContentLength, InvalidContentLength, MessageTooLarge}!void {
    const colon = std.mem.indexOfScalar(u8, line, ':') orelse return error.MalformedHeader;
    const name = line[0..colon];
    if (name.len == 0) return error.MalformedHeader;
    for (name) |ch| {
        if (ch <= 0x20 or ch >= 0x7f or ch == ':') return error.MalformedHeader;
    }
    if (!std.ascii.eqlIgnoreCase(name, "Content-Length")) return;

    if (content_len.* != null) return error.DuplicateContentLength;
    const value = std.mem.trim(u8, line[colon + 1 ..], &.{ ' ', '\t' });
    if (value.len == 0) return error.InvalidContentLength;
    for (value) |digit| {
        if (digit < '0' or digit > '9') return error.InvalidContentLength;
    }
    const parsed = std.fmt.parseInt(usize, value, 10) catch return error.InvalidContentLength;
    if (parsed == 0) return error.InvalidContentLength;
    if (parsed > MAX_LSP_MESSAGE_BYTES) return error.MessageTooLarge;
    content_len.* = parsed;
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

test "LSP framing requires CRLF header line endings" {
    try std.testing.expectEqualStrings("Content-Length: 1", stripHeaderCarriageReturn("Content-Length: 1\\r") orelse "");
    try std.testing.expectEqualStrings("", stripHeaderCarriageReturn("\\r") orelse "not-empty");
    try std.testing.expect(stripHeaderCarriageReturn("Content-Length: 1") == null);
}

test "LSP header budget accepts the last byte and rejects overflow" {
    try std.testing.expect(headerBudgetAllowsNextByte(MAX_LSP_HEADER_BYTES - 1));
    try std.testing.expect(!headerBudgetAllowsNextByte(MAX_LSP_HEADER_BYTES));
}

test "LSP Content-Length accepts case-insensitive header and surrounding whitespace" {
    var content_len: ?usize = null;
    try parseHeaderLine(" content-length : 42 \t", &content_len);
    try std.testing.expectEqual(@as(?usize, 42), content_len);
}

test "LSP Content-Length rejects duplicate declarations" {
    var content_len: ?usize = null;
    try parseHeaderLine("Content-Length: 1", &content_len);
    try std.testing.expectError(error.DuplicateContentLength, parseHeaderLine("content-length: 2", &content_len));
}

test "LSP Content-Length rejects malformed, empty, zero and non-decimal values" {
    var content_len: ?usize = null;
    try std.testing.expectError(error.MalformedHeader, parseHeaderLine("not-a-header", &content_len));
    try std.testing.expectError(error.MalformedHeader, parseHeaderLine(": 2", &content_len));
    try std.testing.expectError(error.InvalidContentLength, parseHeaderLine("Content-Length:", &content_len));
    try std.testing.expectError(error.InvalidContentLength, parseHeaderLine("Content-Length: 0", &content_len));
    try std.testing.expectError(error.InvalidContentLength, parseHeaderLine("Content-Length: -1", &content_len));
    try std.testing.expectError(error.InvalidContentLength, parseHeaderLine("Content-Length: +1", &content_len));
    try std.testing.expectError(error.MalformedHeader, parseHeaderLine("Content-Length : 1", &content_len));
    try std.testing.expectError(error.InvalidContentLength, parseHeaderLine("Content-Length: nope", &content_len));
}

test "LSP Content-Length rejects payloads above the allocation ceiling" {
    var content_len: ?usize = null;
    const oversized = try std.fmt.allocPrint(std.testing.allocator, "Content-Length: {d}", .{MAX_LSP_MESSAGE_BYTES + 1});
    defer std.testing.allocator.free(oversized);
    try std.testing.expectError(error.MessageTooLarge, parseHeaderLine(oversized, &content_len));
}
