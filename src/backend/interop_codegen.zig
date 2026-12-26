//! Backend-neutral ABI descriptor -> WIT and C declarations.
//! This is a deliberately small, lossless scalar/byte-slice ABI subset.
//! It does not claim to emit a WebAssembly Component binary.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Value = std.json.Value;

const Manifest = struct {
    package: []const u8,
    world: []const u8,
    interface: []const u8,
    direction: []const u8,
    functions: []const Value,
};

fn fieldString(value: Value, key: []const u8) ![]const u8 {
    if (value != .object) return error.ExpectedObject;
    const field = value.object.get(key) orelse return error.MissingField;
    if (field != .string) return error.ExpectedString;
    return field.string;
}

fn validKebab(name: []const u8) bool {
    if (name.len == 0 or name[0] == '-' or name[name.len - 1] == '-') return false;
    var previous_dash = false;
    for (name) |ch| {
        if (ch == '-') {
            if (previous_dash) return false;
            previous_dash = true;
        } else {
            previous_dash = false;
            if (!((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9'))) return false;
        }
    }
    return true;
}

fn validPackage(name: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, name, ':') orelse return false;
    if (colon == 0 or colon + 1 >= name.len) return false;
    if (std.mem.indexOfScalarPos(u8, name, colon + 1, ':') != null) return false;
    return validKebab(name[0..colon]) and validKebab(name[colon + 1 ..]);
}

fn witType(name: []const u8) ![]const u8 {
    const allowed = [_][]const u8{
        "bool", "u8", "u16", "u32", "u64", "s8", "s16", "s32", "s64",
        "f32", "f64", "string", "bytes",
    };
    for (allowed) |candidate| {
        if (std.mem.eql(u8, name, candidate)) return if (std.mem.eql(u8, name, "bytes")) "list<u8>" else name;
    }
    return error.UnsupportedType;
}

fn cType(name: []const u8) ![]const u8 {
    if (std.mem.eql(u8, name, "bool")) return "bool";
    if (std.mem.eql(u8, name, "u8")) return "uint8_t";
    if (std.mem.eql(u8, name, "u16")) return "uint16_t";
    if (std.mem.eql(u8, name, "u32")) return "uint32_t";
    if (std.mem.eql(u8, name, "u64")) return "uint64_t";
    if (std.mem.eql(u8, name, "s8")) return "int8_t";
    if (std.mem.eql(u8, name, "s16")) return "int16_t";
    if (std.mem.eql(u8, name, "s32")) return "int32_t";
    if (std.mem.eql(u8, name, "s64")) return "int64_t";
    if (std.mem.eql(u8, name, "f32")) return "float";
    if (std.mem.eql(u8, name, "f64")) return "double";
    if (std.mem.eql(u8, name, "string")) return "heaven_string_t";
    if (std.mem.eql(u8, name, "bytes")) return "heaven_bytes_t";
    return error.UnsupportedType;
}

fn append(allocator: Allocator, out: *std.ArrayList(u8), bytes: []const u8) !void {
    try out.appendSlice(allocator, bytes);
}

fn appendFmt(allocator: Allocator, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
    const rendered = try std.fmt.allocPrint(allocator, fmt, args);
    defer allocator.free(rendered);
    try append(allocator, out, rendered);
}

fn parseManifest(allocator: Allocator, source: []const u8) !std.json.Parsed(Value) {
    return std.json.parseFromSlice(Value, allocator, source, .{ .allocate = .alloc_always });
}

fn manifestFields(root: Value) !Manifest {
    const package = try fieldString(root, "package");
    const world = try fieldString(root, "world");
    const interface = try fieldString(root, "interface");
    const direction = try fieldString(root, "direction");
    if (!validPackage(package) or !validKebab(world) or !validKebab(interface)) return error.InvalidIdentifier;
    if (!std.mem.eql(u8, direction, "import") and !std.mem.eql(u8, direction, "export")) return error.InvalidDirection;
    if (root != .object) return error.ExpectedObject;
    const functions_value = root.object.get("functions") orelse return error.MissingField;
    if (functions_value != .array or functions_value.array.items.len == 0) return error.ExpectedNonEmptyFunctions;
    return .{
        .package = package,
        .world = world,
        .interface = interface,
        .direction = direction,
        .functions = functions_value.array.items,
    };
}

fn validateFunctions(functions: []const Value) !void {
    for (functions) |function| {
        const name = try fieldString(function, "name");
        if (!validKebab(name)) return error.InvalidIdentifier;
        const params_value = function.object.get("params") orelse return error.MissingField;
        if (params_value != .array) return error.ExpectedArray;
        for (params_value.array.items) |param| {
            const param_name = try fieldString(param, "name");
            const param_type = try fieldString(param, "type");
            if (!validKebab(param_name)) return error.InvalidIdentifier;
            _ = try witType(param_type);
        }
        if (function.object.get("result")) |result| {
            if (result != .null) {
                if (result != .string) return error.ExpectedString;
                _ = try witType(result.string);
            }
        }
    }
}

pub fn validate(allocator: Allocator, source: []const u8) !void {
    var parsed = try parseManifest(allocator, source);
    defer parsed.deinit();
    const manifest = try manifestFields(parsed.value);
    try validateFunctions(manifest.functions);
}

pub fn emitWit(allocator: Allocator, source: []const u8) ![]u8 {
    var parsed = try parseManifest(allocator, source);
    defer parsed.deinit();
    const manifest = try manifestFields(parsed.value);
    try validateFunctions(manifest.functions);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try appendFmt(allocator, &out, "package {s};\n\ninterface {s} {{\n", .{ manifest.package, manifest.interface });
    for (manifest.functions) |function| {
        const name = try fieldString(function, "name");
        const params = function.object.get("params").?.array.items;
        try appendFmt(allocator, &out, "  {s}: func(", .{name});
        for (params, 0..) |param, index| {
            if (index != 0) try append(allocator, &out, ", ");
            const param_name = try fieldString(param, "name");
            const param_type = try fieldString(param, "type");
            try appendFmt(allocator, &out, "{s}: {s}", .{ param_name, try witType(param_type) });
        }
        try append(allocator, &out, ")");
        if (function.object.get("result")) |result| {
            if (result == .string) try appendFmt(allocator, &out, " -> {s}", .{try witType(result.string)});
        }
        try append(allocator, &out, ";\n");
    }
    try appendFmt(allocator, &out, "}}\n\nworld {s} {{\n  {s} {s};\n}}\n", .{
        manifest.world,
        manifest.direction,
        manifest.interface,
    });
    return out.toOwnedSlice(allocator);
}

fn cIdentifier(allocator: Allocator, name: []const u8) ![]u8 {
    const result = try allocator.dupe(u8, name);
    for (result) |*ch| if (ch.* == '-') {
        ch.* = '_';
    };
    return result;
}

pub fn emitCHeader(allocator: Allocator, source: []const u8) ![]u8 {
    var parsed = try parseManifest(allocator, source);
    defer parsed.deinit();
    const manifest = try manifestFields(parsed.value);
    try validateFunctions(manifest.functions);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try append(allocator, &out,
        "#ifndef HEAVEN_INTEROP_GENERATED_H\n#define HEAVEN_INTEROP_GENERATED_H\n\n#include <stdbool.h>\n#include <stddef.h>\n#include <stdint.h>\n\n",
    );
    var needs_string = false;
    var needs_bytes = false;
    for (manifest.functions) |function| {
        const params = function.object.get("params").?.array.items;
        for (params) |param| {
            const ty = try fieldString(param, "type");
            if (std.mem.eql(u8, ty, "string")) needs_string = true;
            if (std.mem.eql(u8, ty, "bytes")) needs_bytes = true;
        }
        if (function.object.get("result")) |result| if (result == .string) {
            if (std.mem.eql(u8, result.string, "string")) needs_string = true;
            if (std.mem.eql(u8, result.string, "bytes")) needs_bytes = true;
        };
    }
    if (needs_string) try append(allocator, &out, "typedef struct { const uint8_t *ptr; size_t len; } heaven_string_t;\n");
    if (needs_bytes) try append(allocator, &out, "typedef struct { const uint8_t *ptr; size_t len; } heaven_bytes_t;\n");
    if (needs_string or needs_bytes) try append(allocator, &out, "\n");
    try append(allocator, &out, "#ifdef __cplusplus\nextern \"C\" {\n#endif\n\n");

    for (manifest.functions) |function| {
        const name = try fieldString(function, "name");
        const c_name = try cIdentifier(allocator, name);
        defer allocator.free(c_name);
        const params = function.object.get("params").?.array.items;
        var result_type: []const u8 = "void";
        if (function.object.get("result")) |result| {
            if (result == .string) result_type = try cType(result.string);
        }
        try appendFmt(allocator, &out, "{s} heaven_{s}(", .{ result_type, c_name });
        if (params.len == 0) {
            try append(allocator, &out, "void");
        } else {
            for (params, 0..) |param, index| {
                if (index != 0) try append(allocator, &out, ", ");
                const param_name = try fieldString(param, "name");
                const c_param = try cIdentifier(allocator, param_name);
                defer allocator.free(c_param);
                const param_type = try fieldString(param, "type");
                try appendFmt(allocator, &out, "{s} {s}", .{ try cType(param_type), c_param });
            }
        }
        try append(allocator, &out, ");\n");
    }
    try append(allocator, &out, "\n#ifdef __cplusplus\n}\n#endif\n\n#endif /* HEAVEN_INTEROP_GENERATED_H */\n");
    return out.toOwnedSlice(allocator);
}

test "WIT and C emitters share a validated scalar contract" {
    const source =
        \\{
        \\  "package": "heaven:calculator",
        \\  "world": "calculator",
        \\  "interface": "api",
        \\  "direction": "export",
        \\  "functions": [
        \\    {"name":"add","params":[{"name":"lhs","type":"s64"},{"name":"rhs","type":"s64"}],"result":"s64"},
        \\    {"name":"label","params":[{"name":"id","type":"u32"}],"result":"string"},
        \\    {"name":"reset","params":[],"result":null}
        \\  ]
        \\}
    ;
    const wit = try emitWit(std.testing.allocator, source);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "add: func(lhs: s64, rhs: s64) -> s64;") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "export api;") != null);
    const header = try emitCHeader(std.testing.allocator, source);
    defer std.testing.allocator.free(header);
    try std.testing.expect(std.mem.indexOf(u8, header, "int64_t heaven_add(int64_t lhs, int64_t rhs);") != null);
    try std.testing.expect(std.mem.indexOf(u8, header, "heaven_string_t heaven_label(uint32_t id);") != null);
}

test "unsupported ABI types are rejected, never approximated" {
    const source =
        \\{"package":"heaven:demo","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[{"name":"x","type":"decimal128"}],"result":null}]}
    ;
    try std.testing.expectError(error.UnsupportedType, emitWit(std.testing.allocator, source));
}

test "invalid WIT identifiers are rejected" {
    const source =
        \\{"package":"Heaven:demo","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[],"result":null}]}
    ;
    try std.testing.expectError(error.InvalidIdentifier, validate(std.testing.allocator, source));
}
