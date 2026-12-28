const std = @import("std");
const handler = @import("handler.zig");
const document_store = @import("document_store.zig");
const DocumentStore = document_store.DocumentStore;
const ContentChange = document_store.ContentChange;
const Position = document_store.Position;
const Range = document_store.Range;
const platform = @import("platform");
const ts = platform.ts;

pub fn runLsp(allocator: std.mem.Allocator) anyerror!void {
    const parser = ts.ts_parser_new() orelse return;
    defer ts.ts_parser_delete(parser);
    if (!ts.ts_parser_set_language(parser, platform.tree_sitter_heaven())) return;

    var documents = DocumentStore.init(allocator);
    defer documents.deinit();
    var lifecycle: LifecycleState = .uninitialized;
    var input = LspInput{ .reader = .{} };

    while (true) {
        const content = (try input.readMessage(allocator)) orelse break;
        defer allocator.free(content);

        const parsed = std.json.parseFromSlice(std.json.Value, allocator, content, .{}) catch {
            const error_response = handler.handleParseError(allocator) catch break;
            defer allocator.free(error_response);
            if (!writeMessage(error_response)) return;
            continue;
        };
        defer parsed.deinit();
        const root = parsed.value;
        if (root != .object) {
            const error_response = handler.handleInvalidRequest(allocator) catch break;
            defer allocator.free(error_response);
            if (!writeMessage(error_response)) return;
            continue;
        }
        // LSP uses JSON-RPC 2.0. Reject malformed envelopes instead of
        // silently interpreting them as notifications or requests.
        const version = jsonStringField(root, "jsonrpc") orelse {
            const error_response = handler.handleInvalidRequest(allocator) catch break;
            defer allocator.free(error_response);
            if (!writeMessage(error_response)) return;
            continue;
        };
        if (!std.mem.eql(u8, version, "2.0")) {
            const error_response = handler.handleInvalidRequest(allocator) catch break;
            defer allocator.free(error_response);
            if (!writeMessage(error_response)) return;
            continue;
        }

        const method = jsonStringField(root, "method") orelse {
            const error_response = handler.handleInvalidRequest(allocator) catch break;
            defer allocator.free(error_response);
            if (!writeMessage(error_response)) return;
            continue;
        };
        const id_field_present = jsonObjectField(root, "id") != null;
        const id_json = jsonIdJson(allocator, root) catch {
            const error_response = handler.handleInvalidRequest(allocator) catch break;
            defer allocator.free(error_response);
            if (!writeMessage(error_response)) return;
            continue;
        };
        defer if (id_json) |encoded_id| allocator.free(encoded_id);
        const known_notification = isNotificationMethod(method);
        // In JSON-RPC, absence of an id defines a notification, including
        // notifications for methods unknown to this server. Explicit null,
        // boolean, array and object ids are invalid for the LSP profile.
        if ((known_notification and id_field_present) or (id_field_present and id_json == null)) {
            const error_response = handler.handleInvalidRequest(allocator) catch break;
            defer allocator.free(error_response);
            if (!writeMessage(error_response)) return;
            continue;
        }
        const id = id_json orelse "null";

        // A notification has no response channel. Do not execute methods
        // whose LSP contract requires a request id, especially initialize.
        if (!shouldDispatchMethod(method, id_field_present)) continue;

        // Enforce the LSP lifecycle before dispatch. Invalid notifications
        // are ignored; invalid requests receive InvalidRequest with their id.
        if (!lifecycleAllows(lifecycle, method)) {
            if (id_json) |request_id| {
                const error_response = handler.handleInvalidRequestWithId(allocator, request_id) catch break;
                defer allocator.free(error_response);
                if (!writeMessage(error_response)) return;
            }
            continue;
        }

        const response: ?[]u8 = blk: {
            if (std.mem.eql(u8, method, "initialize")) {
                break :blk handler.handleInitialize(allocator, id) catch null;
            } else if (std.mem.eql(u8, method, "initialized")) {
                break :blk null;
            } else if (std.mem.eql(u8, method, "shutdown")) {
                break :blk handler.handleShutdown(allocator, id) catch null;
            } else if (std.mem.eql(u8, method, "exit")) {
                if (lifecycle != .shutdown) return error.ServerExitedWithoutShutdown;
                lifecycle = .exited;
                return;
            } else if (std.mem.eql(u8, method, "textDocument/didOpen")) {
                const params = jsonObjectField(root, "params") orelse break :blk null;
                const uri = parseTextDocumentUri(params) orelse break :blk null;
                const document = jsonObjectField(params, "textDocument") orelse break :blk null;
                const text = jsonStringField(document, "text") orelse break :blk null;
                const document_version = jsonI32Field(document, "version") orelse break :blk null;

                documents.open(uri, text, document_version) catch break :blk null;
                const opened = documents.get(uri) orelse break :blk null;
                break :blk handler.runDiagnostics(allocator, parser, uri, opened.text, opened.version) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/didChange")) {
                const params = jsonObjectField(root, "params") orelse break :blk handler.handleInvalidNotification(allocator, method) catch null;
                const uri = parseTextDocumentUri(params) orelse break :blk handler.handleInvalidNotification(allocator, method) catch null;
                const document = jsonObjectField(params, "textDocument") orelse break :blk handler.handleInvalidNotification(allocator, method) catch null;
                const document_version = jsonI32Field(document, "version") orelse break :blk handler.handleInvalidNotification(allocator, method) catch null;
                const changes = parseContentChanges(allocator, params) catch |err| {
                    if (err == error.OutOfMemory) return err;
                    break :blk handler.handleInvalidNotification(allocator, method) catch null;
                };
                const parsed_changes = changes orelse break :blk handler.handleInvalidNotification(allocator, method) catch null;
                defer allocator.free(parsed_changes);

                documents.changeMany(uri, parsed_changes, document_version) catch break :blk handler.handleInvalidNotification(allocator, method) catch null;
                const changed = documents.get(uri) orelse break :blk handler.handleInvalidNotification(allocator, method) catch null;
                break :blk handler.runDiagnostics(allocator, parser, uri, changed.text, changed.version) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/didClose")) {
                const params = jsonObjectField(root, "params") orelse break :blk null;
                const uri = parseTextDocumentUri(params) orelse break :blk null;
                _ = documents.close(uri);
                // LSP clients must clear diagnostics when a document closes.
                break :blk handler.runDiagnostics(allocator, parser, uri, "", null) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/hover")) {
                const params = jsonObjectField(root, "params") orelse break :blk handler.handleInvalidParams(allocator, id, method) catch null;
                const request = parseTextDocumentPositionParams(params) orelse break :blk handler.handleInvalidParams(allocator, id, method) catch null;
                const opened = documents.get(request.uri) orelse break :blk handler.handleHoverEmpty(allocator, id) catch null;
                break :blk handler.handleHoverWithText(allocator, id, parser, opened.text, request.position.line, request.position.character) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/completion")) {
                const params = jsonObjectField(root, "params") orelse break :blk handler.handleInvalidParams(allocator, id, method) catch null;
                _ = parseTextDocumentPositionParams(params) orelse break :blk handler.handleInvalidParams(allocator, id, method) catch null;
                break :blk handler.handleCompletion(allocator, id) catch null;
            } else if (std.mem.eql(u8, method, "textDocument/documentSymbol")) {
                const params = jsonObjectField(root, "params") orelse break :blk handler.handleInvalidParams(allocator, id, method) catch null;
                const uri = parseTextDocumentUri(params) orelse break :blk handler.handleInvalidParams(allocator, id, method) catch null;
                const opened = documents.get(uri) orelse break :blk handler.handleDocumentSymbols(allocator, id, parser, "") catch null;
                break :blk handler.handleDocumentSymbols(allocator, id, parser, opened.text) catch null;
            } else {
                if (id_json) |request_id| {
                    break :blk handler.handleMethodNotFound(allocator, request_id, method) catch null;
                }
                break :blk null;
            }
        };

        if (response) |resp| {
            defer allocator.free(resp);
            // Notifications never receive JSON-RPC responses, even when a
            // request-oriented handler was reused to execute their method.
            if (!shouldEmitResponse(id_field_present, known_notification)) continue;
            if (!writeMessage(resp)) return;
            // Commit request-driven transitions only after the complete
            // response has been emitted. initialized is a notification.
            if (std.mem.eql(u8, method, "initialize")) lifecycle = .awaiting_initialized;
            if (std.mem.eql(u8, method, "shutdown")) lifecycle = .shutdown;
        } else if (std.mem.eql(u8, method, "initialized")) {
            lifecycle = .initialized;
        }
    }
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

fn isNotificationMethod(method: []const u8) bool {
    return std.mem.eql(u8, method, "initialized") or
        std.mem.eql(u8, method, "exit") or
        std.mem.eql(u8, method, "textDocument/didOpen") or
        std.mem.eql(u8, method, "textDocument/didChange") or
        std.mem.eql(u8, method, "textDocument/didClose");
}

/// These methods are defined as requests and require an id. A JSON-RPC
/// notification carrying one of them must not execute request-side work.
fn isKnownRequestMethod(method: []const u8) bool {
    return std.mem.eql(u8, method, "initialize") or
        std.mem.eql(u8, method, "shutdown") or
        std.mem.eql(u8, method, "textDocument/hover") or
        std.mem.eql(u8, method, "textDocument/completion") or
        std.mem.eql(u8, method, "textDocument/documentSymbol");
}

fn shouldDispatchMethod(method: []const u8, has_id: bool) bool {
    return has_id or !isKnownRequestMethod(method);
}

test "LSP dispatches request methods only when they have request ids" {
    try std.testing.expect(!shouldDispatchMethod("initialize", false));
    try std.testing.expect(!shouldDispatchMethod("shutdown", false));
    try std.testing.expect(!shouldDispatchMethod("textDocument/hover", false));
    try std.testing.expect(shouldDispatchMethod("initialize", true));
    try std.testing.expect(shouldDispatchMethod("textDocument/hover", true));
    try std.testing.expect(shouldDispatchMethod("initialized", false));
    try std.testing.expect(shouldDispatchMethod("textDocument/didOpen", false));
    try std.testing.expect(shouldDispatchMethod("unknown/method", false));
}

test "LSP request methods are not dispatched as notifications" {
    try std.testing.expect(isKnownRequestMethod("initialize"));
    try std.testing.expect(isKnownRequestMethod("shutdown"));
    try std.testing.expect(isKnownRequestMethod("textDocument/hover"));
    try std.testing.expect(isKnownRequestMethod("textDocument/completion"));
    try std.testing.expect(isKnownRequestMethod("textDocument/documentSymbol"));
    try std.testing.expect(!isKnownRequestMethod("initialized"));
    try std.testing.expect(!isKnownRequestMethod("textDocument/didOpen"));
    try std.testing.expect(!isKnownRequestMethod("unknown/method"));
}

/// A request response requires an id. A known LSP notification may still
/// produce an outbound server notification (for example publishDiagnostics).
fn shouldEmitResponse(has_id: bool, known_notification_method: bool) bool {
    return has_id or known_notification_method;
}

test "LSP suppresses responses to id-less requests but preserves diagnostics notifications" {
    try std.testing.expect(!shouldEmitResponse(false, false));
    try std.testing.expect(shouldEmitResponse(false, true));
    try std.testing.expect(shouldEmitResponse(true, false));
    try std.testing.expect(shouldEmitResponse(true, true));
}

test "LSP notification methods are classified explicitly" {
    try std.testing.expect(isNotificationMethod("initialized"));
    try std.testing.expect(isNotificationMethod("exit"));
    try std.testing.expect(isNotificationMethod("textDocument/didOpen"));
    try std.testing.expect(isNotificationMethod("textDocument/didChange"));
    try std.testing.expect(isNotificationMethod("textDocument/didClose"));
    try std.testing.expect(!isNotificationMethod("initialize"));
    try std.testing.expect(!isNotificationMethod("textDocument/hover"));
}

pub const LifecycleState = enum {
    uninitialized,
    awaiting_initialized,
    initialized,
    shutdown,
    exited,
};

/// Methods accepted in each protocol lifecycle state. Unknown methods are
/// rejected here and subsequently reported as MethodNotFound only once the
/// server is initialized.
pub fn lifecycleAllows(state: LifecycleState, method: []const u8) bool {
    if (std.mem.eql(u8, method, "initialize")) return state == .uninitialized;
    if (std.mem.eql(u8, method, "initialized")) return state == .awaiting_initialized;
    if (std.mem.eql(u8, method, "shutdown")) return state == .initialized;
    // exit is accepted in every live state; runLsp returns a failure
    // when it arrives before shutdown, as required by the LSP lifecycle.
    if (std.mem.eql(u8, method, "exit")) return state != .exited;
    if (isNotificationMethod(method) or
        std.mem.eql(u8, method, "textDocument/hover") or
        std.mem.eql(u8, method, "textDocument/completion") or
        std.mem.eql(u8, method, "textDocument/documentSymbol"))
    {
        return state == .initialized;
    }
    return state == .initialized;
}

test "LSP lifecycle enforces initialize initialized shutdown exit order" {
    try std.testing.expect(lifecycleAllows(.uninitialized, "initialize"));
    try std.testing.expect(!lifecycleAllows(.uninitialized, "initialized"));
    try std.testing.expect(!lifecycleAllows(.uninitialized, "textDocument/didOpen"));
    try std.testing.expect(lifecycleAllows(.awaiting_initialized, "initialized"));
    try std.testing.expect(!lifecycleAllows(.awaiting_initialized, "shutdown"));
    try std.testing.expect(lifecycleAllows(.initialized, "textDocument/didOpen"));
    try std.testing.expect(lifecycleAllows(.initialized, "textDocument/hover"));
    try std.testing.expect(!lifecycleAllows(.initialized, "initialize"));
    try std.testing.expect(lifecycleAllows(.initialized, "shutdown"));
    try std.testing.expect(!lifecycleAllows(.shutdown, "textDocument/hover"));
    try std.testing.expect(lifecycleAllows(.uninitialized, "exit"));
    try std.testing.expect(lifecycleAllows(.initialized, "exit"));
    try std.testing.expect(lifecycleAllows(.shutdown, "exit"));
    try std.testing.expect(!lifecycleAllows(.exited, "exit"));
}

fn jsonU32Field(value: std.json.Value, key: []const u8) ?u32 {
    const field = jsonObjectField(value, key) orelse return null;
    if (field != .integer or field.integer < 0) return null;
    if (field.integer > 0xFFFF_FFFF) return null;
    return @intCast(field.integer);
}

fn jsonI32Field(value: std.json.Value, key: []const u8) ?i32 {
    const field = jsonObjectField(value, key) orelse return null;
    if (field != .integer or field.integer < std.math.minInt(i32) or field.integer > std.math.maxInt(i32)) return null;
    return @intCast(field.integer);
}

fn jsonPosition(value: std.json.Value) ?Position {
    const line = jsonU32Field(value, "line") orelse return null;
    const character = jsonU32Field(value, "character") orelse return null;
    return .{ .line = line, .character = character };
}

fn jsonRange(value: std.json.Value) ?Range {
    const start_value = jsonObjectField(value, "start") orelse return null;
    const end_value = jsonObjectField(value, "end") orelse return null;
    const start = jsonPosition(start_value) orelse return null;
    const end = jsonPosition(end_value) orelse return null;
    return .{ .start = start, .end = end };
}

const TextDocumentPositionParams = struct {
    uri: []const u8,
    position: Position,
};

/// Shared structural validation for LSP requests that address a document
/// position. Reject empty/oversized URIs and non-unsigned UTF-16 coordinates.
fn validDocumentUri(uri: []const u8) bool {
    return uri.len > 0 and uri.len <= document_store.MAX_DOCUMENT_URI_BYTES;
}

/// Validate the common TextDocumentIdentifier shape used by notifications
/// and requests. Keep URI bounds consistent at every entry point.
fn parseTextDocumentUri(params: std.json.Value) ?[]const u8 {
    const document = jsonObjectField(params, "textDocument") orelse return null;
    const uri = jsonStringField(document, "uri") orelse return null;
    if (!validDocumentUri(uri)) return null;
    return uri;
}

fn parseTextDocumentPositionParams(params: std.json.Value) ?TextDocumentPositionParams {
    const uri = parseTextDocumentUri(params) orelse return null;
    const position_value = jsonObjectField(params, "position") orelse return null;
    const position = jsonPosition(position_value) orelse return null;
    return .{ .uri = uri, .position = position };
}

test "LSP text document URI parser enforces a shared identifier contract" {
    const allocator = std.testing.allocator;
    const valid_json = "{\"textDocument\":{\"uri\":\"file:///a.hvn\"}}";
    const valid = try std.json.parseFromSlice(std.json.Value, allocator, valid_json, .{});
    defer valid.deinit();
    try std.testing.expectEqualStrings("file:///a.hvn", parseTextDocumentUri(valid.value).?);

    const empty_json = "{\"textDocument\":{\"uri\":\"\"}}";
    const empty = try std.json.parseFromSlice(std.json.Value, allocator, empty_json, .{});
    defer empty.deinit();
    try std.testing.expect(parseTextDocumentUri(empty.value) == null);

    const absent_json = "{\"textDocument\":{}}";
    const absent = try std.json.parseFromSlice(std.json.Value, allocator, absent_json, .{});
    defer absent.deinit();
    try std.testing.expect(parseTextDocumentUri(absent.value) == null);

    const wrong_type_json = "{\"textDocument\":{\"uri\":42}}";
    const wrong_type = try std.json.parseFromSlice(std.json.Value, allocator, wrong_type_json, .{});
    defer wrong_type.deinit();
    try std.testing.expect(parseTextDocumentUri(wrong_type.value) == null);
}

test "LSP text document position params reject malformed URIs and coordinates" {
    const allocator = std.testing.allocator;
    const cases = [_][]const u8{
        \\{"textDocument":{"uri":"file:///a.hvn"},"position":{"line":0,"character":0}}
        ,
        \\{"textDocument":{"uri":""},"position":{"line":0,"character":0}}
        ,
        \\{"textDocument":{"uri":"file:///a.hvn"},"position":{"line":-1,"character":0}}
        ,
        \\{"textDocument":{"uri":"file:///a.hvn"},"position":{"line":0,"character":1.5}}
        ,
        \\{"textDocument":{"uri":"file:///a.hvn"},"position":{"line":0}}
        ,
    };
    for (cases, 0..) |source, index| {
        const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{});
        defer parsed.deinit();
        const result = parseTextDocumentPositionParams(parsed.value);
        if (index == 0) {
            try std.testing.expect(result != null);
            try std.testing.expectEqualStrings("file:///a.hvn", result.?.uri);
            try std.testing.expectEqual(@as(u32, 0), result.?.position.line);
        } else {
            try std.testing.expect(result == null);
        }
    }
}

test "LSP text document position params enforce URI byte limit" {
    const allocator = std.testing.allocator;
    const uri = try allocator.alloc(u8, document_store.MAX_DOCUMENT_URI_BYTES + 1);
    defer allocator.free(uri);
    @memset(uri, 'a');
    try std.testing.expect(!validDocumentUri(uri));
    try std.testing.expect(validDocumentUri("file:///a.hvn"));
    try std.testing.expect(!validDocumentUri(""));
}

pub const MAX_CONTENT_CHANGES: usize = 4096;

fn contentChangesWithinLimit(count: usize) bool {
    return count > 0 and count <= MAX_CONTENT_CHANGES;
}

fn parseContentChanges(allocator: std.mem.Allocator, params: std.json.Value) !?[]ContentChange {
    const changes_value = jsonObjectField(params, "contentChanges") orelse return null;
    if (changes_value != .array or !contentChangesWithinLimit(changes_value.array.items.len)) return null;
    const changes = try allocator.alloc(ContentChange, changes_value.array.items.len);
    errdefer allocator.free(changes);
    for (changes_value.array.items, 0..) |item, index| {
        const text = jsonStringField(item, "text") orelse {
            allocator.free(changes);
            return null;
        };
        const range_value = jsonObjectField(item, "range");
        const range: ?Range = if (range_value) |value| jsonRange(value) orelse {
            allocator.free(changes);
            return null;
        } else null;
        changes[index] = .{ .range = range, .text = text };
    }
    return changes;
}

fn jsonFirstChangeText(params: std.json.Value) ?[]const u8 {
    const changes = jsonObjectField(params, "contentChanges") orelse return null;
    if (changes != .array or changes.array.items.len == 0) return null;
    return jsonStringField(changes.array.items[0], "text");
}

test "LSP contentChanges count is explicitly bounded" {
    try std.testing.expect(!contentChangesWithinLimit(0));
    try std.testing.expect(contentChangesWithinLimit(1));
    try std.testing.expect(contentChangesWithinLimit(MAX_CONTENT_CHANGES));
    try std.testing.expect(!contentChangesWithinLimit(MAX_CONTENT_CHANGES + 1));
}

test "LSP contentChanges parser rejects an actual oversized JSON batch before allocation" {
    const allocator = std.testing.allocator;
    const count = MAX_CONTENT_CHANGES + 1;
    const prefix = "{\"contentChanges\":[";
    const item = "{\"text\":\"x\"}";
    const suffix = "]}";
    const source_len = prefix.len + count * item.len + (count - 1) + suffix.len;
    const source = try allocator.alloc(u8, source_len);
    defer allocator.free(source);

    var offset: usize = 0;
    @memcpy(source[offset .. offset + prefix.len], prefix);
    offset += prefix.len;
    for (0..count) |index| {
        if (index != 0) {
            source[offset] = ',';
            offset += 1;
        }
        @memcpy(source[offset .. offset + item.len], item);
        offset += item.len;
    }
    @memcpy(source[offset .. offset + suffix.len], suffix);
    offset += suffix.len;
    try std.testing.expectEqual(source_len, offset);

    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{});
    defer parsed.deinit();
    try std.testing.expect((try parseContentChanges(allocator, parsed.value)) == null);
}

test "LSP contentChanges parser preserves ordered ranged and full-text edits" {
    const allocator = std.testing.allocator;
    const source =
        \\{"params":{"contentChanges":[{"range":{"start":{"line":0,"character":1},"end":{"line":0,"character":2}},"text":"XY"},{"text":"complete"}]}}
    ;
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{});
    defer parsed.deinit();
    const params = jsonObjectField(parsed.value, "params") orelse return error.TestUnexpectedResult;
    const changes = (try parseContentChanges(allocator, params)) orelse return error.TestUnexpectedResult;
    defer allocator.free(changes);
    try std.testing.expectEqual(@as(usize, 2), changes.len);
    try std.testing.expect(changes[0].range != null);
    try std.testing.expectEqual(@as(u32, 1), changes[0].range.?.start.character);
    try std.testing.expect(changes[1].range == null);
    try std.testing.expectEqualStrings("complete", changes[1].text);
}

test "LSP contentChanges parser rejects malformed ranges" {
    const allocator = std.testing.allocator;
    const source =
        \\{"params":{"contentChanges":[{"range":{"start":{"line":0},"end":{"line":0,"character":2}},"text":"x"}]}}
    ;
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{});
    defer parsed.deinit();
    const params = jsonObjectField(parsed.value, "params") orelse return error.TestUnexpectedResult;
    try std.testing.expect((try parseContentChanges(allocator, params)) == null);
}

test "LSP JSON-RPC envelope requires version 2.0 and distinguishes null ids" {
    const allocator = std.testing.allocator;
    const valid = "{\"jsonrpc\":\"2.0\",\"method\":\"initialized\"}";
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, valid, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("2.0", jsonStringField(parsed.value, "jsonrpc").?);
    try std.testing.expect(jsonObjectField(parsed.value, "id") == null);

    const explicit_null = "{\"jsonrpc\":\"2.0\",\"method\":\"initialized\",\"id\":null}";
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
    const preserved_id = (try jsonIdJson(allocator, parsed.value)).?;
    defer allocator.free(preserved_id);
    try std.testing.expectEqualStrings("\\\"request\\\"", preserved_id);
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
    // Content-Length is one or more decimal digits, without signs or
    // embedded whitespace. Validate before calling the general integer parser.
    for (value) |digit| {
        if (!std.ascii.isDigit(digit)) return .invalid;
    }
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
    try std.testing.expect(parseContentLengthHeader("Content-Length: +42") == .invalid);
    try std.testing.expect(parseContentLengthHeader("Content-Length: -1") == .invalid);
    try std.testing.expect(parseContentLengthHeader("Content-Length: 4 2") == .invalid);
    try std.testing.expect(parseContentLengthHeader("Content-Length: 16777217") == .invalid);
    try std.testing.expect(parseContentLengthHeader("X-Content-Length: 42") == .other);
}

const StdinReader = struct {
    fn read(_: *StdinReader, buffer: []u8) anyerror!usize {
        return platform.readStdin(buffer);
    }
};

/// Buffered framing reader. It reads from the OS in blocks and retains bytes
/// beyond the current message, including the beginning of the next frame.
fn BufferedReader(comptime Reader: type) type {
    return struct {
        reader: Reader,
        buffer: [4096]u8 = undefined,
        start: usize = 0,
        end: usize = 0,

        fn refill(self: *@This()) anyerror!bool {
            const count = try self.reader.read(&self.buffer);
            if (count == 0) return false;
            if (count > self.buffer.len) return error.InvalidReadCount;
            self.start = 0;
            self.end = count;
            return true;
        }

        fn readByte(self: *@This()) anyerror!?u8 {
            if (self.start == self.end and !(try self.refill())) return null;
            const byte = self.buffer[self.start];
            self.start += 1;
            return byte;
        }

        fn readExact(self: *@This(), destination: []u8) anyerror!void {
            var offset: usize = 0;
            while (offset < destination.len) {
                if (self.start == self.end and !(try self.refill())) return error.UnexpectedEof;
                const count = @min(destination.len - offset, self.end - self.start);
                @memcpy(destination[offset .. offset + count], self.buffer[self.start .. self.start + count]);
                self.start += count;
                offset += count;
            }
        }

        fn readMessage(self: *@This(), allocator: std.mem.Allocator) anyerror!?[]u8 {
            var content_len: ?usize = null;
            var header_buf: [256]u8 = undefined;
            var header_len: usize = 0;
            var header_overflow = false;
            var header_total: usize = 0;
            var byte = (try self.readByte()) orelse return null;

            while (true) {
                header_total += 1;
                if (header_total > maxLspHeaderBytes) return error.HeaderTooLarge;
                if (byte == '\n') {
                    const trimmed = std.mem.trim(u8, header_buf[0..header_len], &.{ '\r', '\n', ' ' });
                    if (trimmed.len == 0) break;
                    if (header_overflow) return error.HeaderLineTooLong;
                    switch (parseContentLengthHeader(trimmed)) {
                        .other => {},
                        .invalid => return error.InvalidContentLength,
                        .value => |length| {
                            if (content_len != null) return error.DuplicateContentLength;
                            content_len = length;
                        },
                    }
                    header_len = 0;
                    header_overflow = false;
                } else if (header_len < header_buf.len) {
                    header_buf[header_len] = byte;
                    header_len += 1;
                } else {
                    header_overflow = true;
                }
                byte = (try self.readByte()) orelse return error.TruncatedHeader;
            }

            const message_len = content_len orelse return error.MissingContentLength;
            const message = try allocator.alloc(u8, message_len);
            errdefer allocator.free(message);
            try self.readExact(message);
            return message;
        }
    };
}

const LspInput = BufferedReader(StdinReader);

const TestInputReader = struct {
    data: []const u8,
    offset: usize = 0,
    max_chunk: usize = 4096,

    fn read(self: *TestInputReader, destination: []u8) anyerror!usize {
        if (self.offset >= self.data.len) return 0;
        const count = @min(@min(destination.len, self.max_chunk), self.data.len - self.offset);
        @memcpy(destination[0..count], self.data[self.offset .. self.offset + count]);
        self.offset += count;
        return count;
    }
};

test "LSP buffered input preserves coalesced frames without losing bytes" {
    const allocator = std.testing.allocator;
    const source = "Content-Length: 3\r\n\r\nabcContent-Length: 2\r\n\r\nde";
    var input = BufferedReader(TestInputReader){ .reader = .{ .data = source } };

    const first = (try input.readMessage(allocator)) orelse return error.TestUnexpectedResult;
    defer allocator.free(first);
    const second = (try input.readMessage(allocator)) orelse return error.TestUnexpectedResult;
    defer allocator.free(second);
    try std.testing.expectEqualStrings("abc", first);
    try std.testing.expectEqualStrings("de", second);
    try std.testing.expect((try input.readMessage(allocator)) == null);
}

test "LSP buffered input handles fragmented headers and bodies" {
    const allocator = std.testing.allocator;
    const source = "Content-Length: 5\r\n\r\nhello";
    var input = BufferedReader(TestInputReader){ .reader = .{ .data = source, .max_chunk = 1 } };
    const message = (try input.readMessage(allocator)) orelse return error.TestUnexpectedResult;
    defer allocator.free(message);
    try std.testing.expectEqualStrings("hello", message);
}

test "LSP buffered input rejects duplicate content length headers" {
    const allocator = std.testing.allocator;
    const source = "Content-Length: 1\r\nContent-Length: 1\r\n\r\nx";
    var input = BufferedReader(TestInputReader){ .reader = .{ .data = source } };
    try std.testing.expectError(error.DuplicateContentLength, input.readMessage(allocator));
}

test "LSP buffered input reports truncated message bodies" {
    const allocator = std.testing.allocator;
    const source = "Content-Length: 5\r\n\r\nabc";
    var input = BufferedReader(TestInputReader){ .reader = .{ .data = source } };
    try std.testing.expectError(error.UnexpectedEof, input.readMessage(allocator));
}

test "LSP buffered input distinguishes clean EOF from truncated headers" {
    const allocator = std.testing.allocator;
    var empty = BufferedReader(TestInputReader){ .reader = .{ .data = "" } };
    try std.testing.expect((try empty.readMessage(allocator)) == null);

    var partial = BufferedReader(TestInputReader){ .reader = .{ .data = "Content-Length: 2\r\n" } };
    try std.testing.expectError(error.TruncatedHeader, partial.readMessage(allocator));
}

/// Write every byte through a small writer interface. Keeping this loop
/// independent from stdout makes short writes and transport failures testable.
fn writeAllTo(writer: anytype, bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const remaining = bytes.len - offset;
        const written = try writer.write(bytes[offset..]);
        if (written == 0) return error.WriteZero;
        if (written > remaining) return error.InvalidWriteCount;
        offset += written;
    }
}

const StdoutWriter = struct {
    fn write(_: *StdoutWriter, bytes: []const u8) anyerror!usize {
        return platform.writeStdout(bytes);
    }
};

const TestWriter = struct {
    storage: [64]u8 = undefined,
    len: usize = 0,
    max_chunk: usize = 64,
    fail_after: ?usize = null,
    over_report: bool = false,

    fn write(self: *TestWriter, bytes: []const u8) anyerror!usize {
        if (self.fail_after) |limit| {
            if (self.len >= limit) return error.InjectedWriteFailure;
        }
        if (self.over_report) return bytes.len + 1;
        const count = @min(bytes.len, self.max_chunk);
        if (count == 0) return 0;
        if (count > self.storage.len - self.len) return error.TestBufferFull;
        @memcpy(self.storage[self.len .. self.len + count], bytes[0..count]);
        self.len += count;
        return count;
    }
};

test "LSP transport frame writer retries short writes across header and body" {
    var writer = TestWriter{ .max_chunk = 2 };
    try writeMessageTo(&writer, "body");
    try std.testing.expectEqualStrings("Content-Length: 4\r\n\r\nbody", writer.storage[0..writer.len]);
}

test "LSP transport write-all rejects zero-progress writers" {
    var writer = TestWriter{ .max_chunk = 0 };
    try std.testing.expectError(error.WriteZero, writeAllTo(&writer, "x"));
}

test "LSP transport write-all rejects impossible writer counts" {
    var writer = TestWriter{ .over_report = true };
    try std.testing.expectError(error.InvalidWriteCount, writeAllTo(&writer, "x"));
}

test "LSP transport write-all propagates writer failures after partial output" {
    var writer = TestWriter{ .max_chunk = 2, .fail_after = 4 };
    try std.testing.expectError(error.InjectedWriteFailure, writeAllTo(&writer, "abcdef"));
    try std.testing.expectEqualStrings("abcd", writer.storage[0..writer.len]);
}

fn writeMessageTo(writer: anytype, content: []const u8) !void {
    var header_buf: [64]u8 = undefined;
    const header = try std.fmt.bufPrint(&header_buf, "Content-Length: {d}\r\n\r\n", .{content.len});
    try writeAllTo(writer, header);
    try writeAllTo(writer, content);
}

fn writeMessage(content: []const u8) bool {
    var writer = StdoutWriter{};
    writeMessageTo(&writer, content) catch return false;
    return true;
}
