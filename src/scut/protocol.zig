const std = @import("std");
const task_lib = @import("task");

pub const MAGIC: u32 = 0x0B0BCAFE;
pub const VERSION: u8 = 1;

pub const MsgKind = enum(u8) {
    ExecuteTask = 0,
    RPC = 1,
    MatrixSync = 2,
    SwarmQueryProlog = 3,
    SwarmReplyProlog = 4,
    SwarmShareRule = 5,
    EGraphUnion = 6, // Le nouveau type pour synchroniser les e-classes
};

pub const EGraphUnionPayload = extern struct {
    hash_a: u64, // Empreinte de la première expression
    hash_b: u64, // Empreinte de la seconde expression
    rule_id: u32, // ID de la règle de réécriture qui a permis la fusion
};

pub const Incoming = union(enum) {
    handshake: void,
    RawCode: []u8,
    MatrixSync: []u8,
    Signal: []u8,
    Task: task_lib.Task,
    EGraphUnion: EGraphUnionPayload,
};

pub const Header = packed struct {
    magic: u32,
    version: u8,
    kind: MsgKind,
    ttl: u8,
    length: u32,
    msg_id: u64,
    from: u64,
    seq: u32,
    timestamp: i64,
    checksum: u32,
};

pub fn computeChecksum(data: []const u8) u32 {
    var sum: u32 = 0;
    for (data) |b| sum +%= b;
    return sum;
}

pub fn verifyHeader(h: *const Header) bool {
    return h.magic == MAGIC and h.version == VERSION;
}

pub const Position = struct {
    line: u32 = 0,
    character: u32 = 0,
};

pub const Range = struct {
    start: Position = .{},
    end: Position = .{},
};

/// Format a JSON-RPC response. id_json must already be a validated JSON
/// scalar (integer or encoded string), never untrusted raw input.
pub fn formatResponseWithIdJson(allocator: std.mem.Allocator, id_json: []const u8, result: []const u8) ![]u8 {
    return std.fmt.allocPrint(allocator, "{{\"jsonrpc\":\"2.0\",\"id\":{s},\"result\":{s}}}", .{ id_json, result });
}

pub fn formatErrorWithIdJson(allocator: std.mem.Allocator, id_json: []const u8, code: i32, message: []const u8) ![]u8 {
    const encoded = try std.json.Stringify.valueAlloc(allocator, message, .{});
    defer allocator.free(encoded);
    return std.fmt.allocPrint(allocator, "{{\"jsonrpc\":\"2.0\",\"id\":{s},\"error\":{{\"code\":{d},\"message\":{s}}}}}", .{ id_json, code, encoded });
}

pub fn formatDiagnosticsWithVersion(allocator: std.mem.Allocator, uri: []const u8, diag_items: []const u8, version: ?i32) ![]u8 {
    const encoded_uri = try std.json.Stringify.valueAlloc(allocator, uri, .{});
    defer allocator.free(encoded_uri);
    if (version) |v| {
        return std.fmt.allocPrint(allocator, "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{{\"uri\":{s},\"version\":{d},\"diagnostics\":{s}}}}}", .{ encoded_uri, v, diag_items });
    }
    return std.fmt.allocPrint(allocator, "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{{\"uri\":{s},\"diagnostics\":{s}}}}}", .{ encoded_uri, diag_items });
}

pub fn formatDiagnostics(allocator: std.mem.Allocator, uri: []const u8, diag_items: []const u8) ![]u8 {
    return formatDiagnosticsWithVersion(allocator, uri, diag_items, null);
}

/// Emit a server-to-client log notification for malformed client notifications.
/// Notifications have no request id and must never receive JSON-RPC responses.
pub fn formatLogMessage(allocator: std.mem.Allocator, message: []const u8) ![]u8 {
    const encoded = try std.json.Stringify.valueAlloc(allocator, message, .{});
    defer allocator.free(encoded);
    return std.fmt.allocPrint(allocator, "{{\"jsonrpc\":\"2.0\",\"method\":\"window/logMessage\",\"params\":{{\"type\":1,\"message\":{s}}}}}", .{encoded});
}

test "log notifications escape untrusted messages and contain no response id" {
    const allocator = std.testing.allocator;
    const output = try formatLogMessage(allocator, "invalid \"change\"\\payload");
    defer allocator.free(output);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, output, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("window/logMessage", parsed.value.object.get("method").?.string);
    try std.testing.expect(parsed.value.object.get("id") == null);
    try std.testing.expectEqualStrings("invalid \"change\"\\payload", parsed.value.object.get("params").?.object.get("message").?.string);
}

/// Compatibility wrapper for older integer-id call sites.
pub fn formatResponse(allocator: std.mem.Allocator, id: i64, result: []const u8) ![]u8 {
    const id_json = try std.fmt.allocPrint(allocator, "{d}", .{id});
    defer allocator.free(id_json);
    return formatResponseWithIdJson(allocator, id_json, result);
}

test "JSON-RPC response preserves validated string and integer ids" {
    const allocator = std.testing.allocator;
    const integer = try formatResponseWithIdJson(allocator, "42", "null");
    defer allocator.free(integer);
    try std.testing.expectEqualStrings("{\"jsonrpc\":\"2.0\",\"id\":42,\"result\":null}", integer);
    const string_id = try formatResponseWithIdJson(allocator, "\"req-1\"", "[]");
    defer allocator.free(string_id);
    try std.testing.expectEqualStrings("{\"jsonrpc\":\"2.0\",\"id\":\"req-1\",\"result\":[]}", string_id);
}

test "JSON-RPC errors escape messages and preserve ids" {
    const allocator = std.testing.allocator;
    const output = try formatErrorWithIdJson(allocator, "\"x\"", -32602, "bad \"value\"\\n");
    defer allocator.free(output);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, output, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("x", parsed.value.object.get("id").?.string);
    try std.testing.expectEqualStrings("bad \"value\"\\n", parsed.value.object.get("error").?.object.get("message").?.string);
}

test "publish diagnostics escapes URI and includes optional document version" {
    const allocator = std.testing.allocator;
    const output = try formatDiagnosticsWithVersion(allocator, "file:///a\\\"b.hvn", "[]", 7);
    defer allocator.free(output);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, output, .{});
    defer parsed.deinit();
    const params = parsed.value.object.get("params").?.object;
    try std.testing.expectEqualStrings("file:///a\\\"b.hvn", params.get("uri").?.string);
    try std.testing.expectEqual(@as(i64, 7), params.get("version").?.integer);
}
