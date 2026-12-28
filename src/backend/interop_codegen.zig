//! Backend-neutral ABI descriptor -> WIT and C declarations.
//! This is a deliberately small, lossless scalar ABI subset.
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
    if (std.mem.eql(u8, name, "f32") or std.mem.eql(u8, name, "f64")) return name;
    const allowed = [_][]const u8{
        "bool", "u8", "u16", "u32", "u64", "s8", "s16", "s32", "s64",
    };
    for (allowed) |candidate| {
        if (std.mem.eql(u8, name, candidate)) return name;
    }
    return error.UnsupportedType;
}

fn cType(name: []const u8) ![]const u8 {
    if (std.mem.eql(u8, name, "bool")) return "uint32_t"; // Canonical ABI bool is i32; values are restricted to 0 or 1.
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
    return std.json.parseFromSlice(Value, allocator, source, .{});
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
    for (functions, 0..) |function, function_index| {
        const name = try fieldString(function, "name");
        if (!validKebab(name)) return error.InvalidIdentifier;
        for (functions[0..function_index]) |previous| {
            if (std.mem.eql(u8, name, try fieldString(previous, "name"))) return error.DuplicateFunction;
        }
        const params_value = function.object.get("params") orelse return error.MissingField;
        if (params_value != .array) return error.ExpectedArray;
        for (params_value.array.items, 0..) |param, param_index| {
            const param_name = try fieldString(param, "name");
            const param_type = try fieldString(param, "type");
            if (!validKebab(param_name)) return error.InvalidIdentifier;
            for (params_value.array.items[0..param_index]) |previous| {
                if (std.mem.eql(u8, param_name, try fieldString(previous, "name"))) return error.DuplicateParameter;
            }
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

/// Injective encoding from the accepted WIT kebab-case alphabet to C identifiers.
///
/// The escape marker 'z' is itself escaped as "zz"; '-' becomes "z2d".
/// Therefore the encoded component never contains '_', which remains an
/// unambiguous separator between package/interface/function components.
/// Escaping '-' alone is insufficient because it can collide at boundaries.
fn cIdentifier(allocator: Allocator, name: []const u8) ![]u8 {
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(allocator);
    for (name) |ch| {
        switch (ch) {
            'z' => try result.appendSlice(allocator, "zz"),
            '-' => try result.appendSlice(allocator, "z2d"),
            else => try result.append(allocator, ch),
        }
    }
    return result.toOwnedSlice(allocator);
}

fn cParameterIdentifier(allocator: Allocator, name: []const u8) ![]u8 {
    const encoded = try cIdentifier(allocator, name);
    defer allocator.free(encoded);
    // Parameter names are not part of the C ABI. Prefixing every parameter
    // avoids C/C23 keywords and implementation-reserved identifiers without
    // maintaining a fragile keyword table.
    return std.fmt.allocPrint(allocator, "hvn_arg_{s}", .{encoded});
}

fn firstCFunctionSymbol(header: []const u8) ?[]const u8 {
    const marker = " hvn_";
    const marker_start = std.mem.indexOf(u8, header, marker) orelse return null;
    const start = marker_start + 1;
    const end = std.mem.indexOfScalarPos(u8, header, start, '(') orelse return null;
    return header[start..end];
}

pub fn emitCHeader(allocator: Allocator, source: []const u8) ![]u8 {
    var parsed = try parseManifest(allocator, source);
    defer parsed.deinit();
    const manifest = try manifestFields(parsed.value);
    try validateFunctions(manifest.functions);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const package_colon = std.mem.indexOfScalar(u8, manifest.package, ':').?;
    const namespace = manifest.package[0..package_colon];
    const package_name = manifest.package[package_colon + 1 ..];
    const c_namespace = try cIdentifier(allocator, namespace);
    const c_package_name = try cIdentifier(allocator, package_name);
    const c_interface_name = try cIdentifier(allocator, manifest.interface);
    defer allocator.free(c_namespace);
    defer allocator.free(c_package_name);
    defer allocator.free(c_interface_name);
    const guard = try std.fmt.allocPrint(allocator, "HEAVEN_{s}_{s}_{s}_H", .{ c_namespace, c_package_name, c_interface_name });
    defer allocator.free(guard);
    const upper_guard = try allocator.dupe(u8, guard);
    defer allocator.free(upper_guard);
    for (upper_guard) |*ch| ch.* = std.ascii.toUpper(ch.*);
    try appendFmt(allocator, &out, "/* Generated from WIT package {s}, world {s}, interface {s}; direction: {s}. */\n#ifndef {s}\n#define {s}\n\n#include <stdbool.h>\n#include <stddef.h>\n#include <stdint.h>\n\n", .{
        manifest.package, manifest.world, manifest.interface, manifest.direction, upper_guard, upper_guard,
    });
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
        try appendFmt(allocator, &out, "{s} hvn_{s}_{s}_{s}_{s}(", .{ result_type, c_namespace, c_package_name, c_interface_name, c_name });
        if (params.len == 0) {
            try append(allocator, &out, "void");
        } else {
            for (params, 0..) |param, index| {
                if (index != 0) try append(allocator, &out, ", ");
                const param_name = try fieldString(param, "name");
                const c_param = try cParameterIdentifier(allocator, param_name);
                defer allocator.free(c_param);
                const param_type = try fieldString(param, "type");
                try appendFmt(allocator, &out, "{s} {s}", .{ try cType(param_type), c_param });
            }
        }
        try append(allocator, &out, ");\n");
    }
    try appendFmt(allocator, &out, "\n#ifdef __cplusplus\n}}\n#endif\n\n#endif /* {s} */\n", .{upper_guard});
    return out.toOwnedSlice(allocator);
}


/// Parser for the deliberately bounded WIT scalar subset emitted above.
/// Unsupported WIT constructs are rejected instead of being silently erased.
const WitParser = struct {
    source: []const u8,
    index: usize = 0,

    fn skipSpace(self: *WitParser) !void {
        while (self.index < self.source.len) {
            const ch = self.source[self.index];
            if (std.ascii.isWhitespace(ch)) {
                self.index += 1;
                continue;
            }
            if (ch == '/' and self.index + 1 < self.source.len and self.source[self.index + 1] == '/') {
                self.index += 2;
                while (self.index < self.source.len and self.source[self.index] != '\n') self.index += 1;
                continue;
            }
            if (ch == '/' and self.index + 1 < self.source.len and self.source[self.index + 1] == '*') {
                self.index += 2;
                const end = std.mem.indexOfPos(u8, self.source, self.index, "*/") orelse return error.InvalidWit;
                self.index = end + 2;
                continue;
            }
            break;
        }
    }

    fn next(self: *WitParser) ![]const u8 {
        try self.skipSpace();
        if (self.index >= self.source.len) return "";
        const start = self.index;
        const ch = self.source[self.index];
        if (ch == '-' and self.index + 1 < self.source.len and self.source[self.index + 1] == '>') {
            self.index += 2;
            return self.source[start..self.index];
        }
        if (std.mem.indexOfScalar(u8, ":;{}(),@", ch) != null) {
            self.index += 1;
            return self.source[start..self.index];
        }
        while (self.index < self.source.len) {
            const c = self.source[self.index];
            if (std.ascii.isWhitespace(c) or std.mem.indexOfScalar(u8, ":;{}(),@", c) != null) break;
            if (c == '/' and self.index + 1 < self.source.len and
                (self.source[self.index + 1] == '/' or self.source[self.index + 1] == '*')) break;
            if (!((c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '-'))
                return error.InvalidWit;
            self.index += 1;
        }
        if (self.index == start) return error.InvalidWit;
        return self.source[start..self.index];
    }

    fn peek(self: *WitParser) ![]const u8 {
        const saved = self.index;
        defer self.index = saved;
        return self.next();
    }

    fn expect(self: *WitParser, expected: []const u8) !void {
        const actual = try self.next();
        if (!std.mem.eql(u8, actual, expected)) return error.InvalidWit;
    }

    fn identifier(self: *WitParser) ![]const u8 {
        const value = try self.next();
        if (!validKebab(value)) return error.InvalidIdentifier;
        return value;
    }

    fn witScalar(self: *WitParser) ![]const u8 {
        const value = try self.identifier();
        _ = try witType(value);
        return value;
    }
};

/// Import a WIT package containing exactly one scalar interface and one
/// world import/export. The returned neutral JSON contract is round-trippable
/// through emitWit; unsupported versions, resources and richer types fail.
pub fn importWit(allocator: Allocator, source: []const u8) ![]u8 {
    var parser = WitParser{ .source = source };
    try parser.expect("package");
    const namespace = try parser.identifier();
    try parser.expect(":");
    const package_name = try parser.identifier();
    if (std.mem.eql(u8, try parser.peek(), "@")) return error.UnsupportedPackageVersion;
    try parser.expect(";");
    const package = try std.fmt.allocPrint(allocator, "{s}:{s}", .{ namespace, package_name });
    defer allocator.free(package);
    if (!validPackage(package)) return error.InvalidIdentifier;

    try parser.expect("interface");
    const interface_name = try parser.identifier();
    try parser.expect("{");
    var functions: std.ArrayList(u8) = .empty;
    defer functions.deinit(allocator);
    var function_count: usize = 0;

    while (!std.mem.eql(u8, try parser.peek(), "}")) {
        if (std.mem.eql(u8, try parser.peek(), "")) return error.InvalidWit;
        const function_name = try parser.identifier();
        try parser.expect(":");
        try parser.expect("func");
        try parser.expect("(");
        var params: std.ArrayList(u8) = .empty;
        defer params.deinit(allocator);
        var param_count: usize = 0;
        if (!std.mem.eql(u8, try parser.peek(), ")")) {
            while (true) {
                const param_name = try parser.identifier();
                try parser.expect(":");
                const param_type = try parser.witScalar();
                if (param_count != 0) try append(allocator, &params, ",");
                try appendFmt(allocator, &params, "{{\"name\":\"{s}\",\"type\":\"{s}\"}}", .{ param_name, param_type });
                param_count += 1;
                if (std.mem.eql(u8, try parser.peek(), ",")) {
                    try parser.expect(",");
                    continue;
                }
                break;
            }
        }
        try parser.expect(")");
        var result: ?[]const u8 = null;
        if (std.mem.eql(u8, try parser.peek(), "->")) {
            try parser.expect("->");
            result = try parser.witScalar();
        }
        try parser.expect(";");
        if (function_count != 0) try append(allocator, &functions, ",");
        try appendFmt(allocator, &functions, "{{\"name\":\"{s}\",\"params\":[{s}],\"result\":", .{ function_name, params.items });
        if (result) |result_type| {
            try appendFmt(allocator, &functions, "\"{s}\"", .{result_type});
        } else {
            try append(allocator, &functions, "null");
        }
        try append(allocator, &functions, "}");
        function_count += 1;
    }
    try parser.expect("}");
    if (function_count == 0) return error.ExpectedNonEmptyFunctions;

    try parser.expect("world");
    const world_name = try parser.identifier();
    try parser.expect("{");
    const direction = try parser.next();
    if (!std.mem.eql(u8, direction, "import") and !std.mem.eql(u8, direction, "export"))
        return error.InvalidDirection;
    const world_interface = try parser.identifier();
    if (!std.mem.eql(u8, world_interface, interface_name)) return error.InvalidWit;
    try parser.expect(";");
    try parser.expect("}");
    if (!std.mem.eql(u8, try parser.next(), "")) return error.InvalidWit;

    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(allocator);
    try appendFmt(allocator, &output,
        "{{\"package\":\"{s}\",\"world\":\"{s}\",\"interface\":\"{s}\",\"direction\":\"{s}\",\"functions\":[{s}]}}",
        .{ package, world_name, interface_name, direction, functions.items });
    const contract = try output.toOwnedSlice(allocator);
    errdefer allocator.free(contract);
    try validate(allocator, contract);
    return contract;
}

test "WIT scalar import round-trips the emitted neutral contract" {
    const source =
        \\{"package":"heaven:calculator","world":"calculator","interface":"api","direction":"export","functions":[{"name":"add","params":[{"name":"lhs","type":"s64"},{"name":"rhs","type":"s64"}],"result":"s64"},{"name":"reset","params":[],"result":null}]}
    ;
    const wit = try emitWit(std.testing.allocator, source);
    defer std.testing.allocator.free(wit);
    const imported = try importWit(std.testing.allocator, wit);
    defer std.testing.allocator.free(imported);
    try validate(std.testing.allocator, imported);
    try std.testing.expect(std.mem.indexOf(u8, imported, "\"package\":\"heaven:calculator\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, imported, "\"direction\":\"export\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, imported, "\"result\":\"s64\"") != null);
}

test "WIT import accepts comments and rejects unsupported resources" {
    const commented =
        \\// canonical scalar contract
        \\package heaven:calculator;
        \\interface api {
        \\  // simple operation
        \\  ping: func();
        \\}
        \\world calculator { export api; }
    ;
    const imported = try importWit(std.testing.allocator, commented);
    defer std.testing.allocator.free(imported);
    try std.testing.expect(std.mem.indexOf(u8, imported, "\"name\":\"ping\"") != null);

    const resource_wit =
        \\package heaven:files;
        \\interface api { resource file; }
        \\world files { export api; }
    ;
    try std.testing.expectError(error.InvalidWit, importWit(std.testing.allocator, resource_wit));
}

test "WIT import rejects package versions instead of discarding them" {
    const versioned =
        \\package heaven:calculator@1.2.3;
        \\interface api { ping: func(); }
        \\world calculator { export api; }
    ;
    try std.testing.expectError(error.UnsupportedPackageVersion, importWit(std.testing.allocator, versioned));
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
        \\    {"name":"negate","params":[{"name":"value","type":"s32"}],"result":"s32"},
        \\    {"name":"scale","params":[{"name":"value","type":"f32"}],"result":"f64"},
        \\    {"name":"reset","params":[],"result":null}
        \\  ]
        \\}
    ;
    const wit = try emitWit(std.testing.allocator, source);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "add: func(lhs: s64, rhs: s64) -> s64;") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "scale: func(value: f32) -> f64;") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "export api;") != null);
    const header = try emitCHeader(std.testing.allocator, source);
    defer std.testing.allocator.free(header);
    try std.testing.expect(std.mem.indexOf(u8, header, "int64_t hvn_heaven_calculator_api_add(int64_t hvn_arg_lhs, int64_t hvn_arg_rhs);") != null);
    try std.testing.expect(std.mem.indexOf(u8, header, "int32_t hvn_heaven_calculator_api_negate(int32_t hvn_arg_value);") != null);
    try std.testing.expect(std.mem.indexOf(u8, header, "double hvn_heaven_calculator_api_scale(float hvn_arg_value);") != null);
}

test "C identifier mangling is injective across package component boundaries" {
    const allocator = std.testing.allocator;
    const first = try cIdentifier(allocator, "foo-bar");
    defer allocator.free(first);
    const second = try cIdentifier(allocator, "foo");
    defer allocator.free(second);
    const third = try cIdentifier(allocator, "bar-baz");
    defer allocator.free(third);
    const fourth = try cIdentifier(allocator, "baz");
    defer allocator.free(fourth);

    try std.testing.expectEqualStrings("fooz2dbar", first);
    const escape_marker = try cIdentifier(allocator, "z2d");
    defer allocator.free(escape_marker);
    const encoded_dash = try cIdentifier(allocator, "a-b");
    defer allocator.free(encoded_dash);
    try std.testing.expectEqualStrings("zz2d", escape_marker);
    try std.testing.expectEqualStrings("az2db", encoded_dash);
    try std.testing.expect(!std.mem.eql(u8, escape_marker, encoded_dash));
    try std.testing.expect(!std.mem.eql(u8, first, second));
    try std.testing.expect(!std.mem.eql(u8, third, fourth));

    const a =
        \\{"package":"foo-bar:baz","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[],"result":null}]}
    ;
    const b =
        \\{"package":"foo:bar-baz","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[],"result":null}]}
    ;
    const header_a = try emitCHeader(allocator, a);
    defer allocator.free(header_a);
    const header_b = try emitCHeader(allocator, b);
    defer allocator.free(header_b);

    const symbol_a = firstCFunctionSymbol(header_a) orelse return error.MissingGeneratedSymbol;
    const symbol_b = firstCFunctionSymbol(header_b) orelse return error.MissingGeneratedSymbol;
    try std.testing.expect(!std.mem.eql(u8, symbol_a, symbol_b));

    const ambiguous_a =
        \\{"package":"a:x2d-b","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[],"result":null}]}
    ;
    const ambiguous_b =
        \\{"package":"a-x2d:b","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[],"result":null}]}
    ;
    const header_ambiguous_a = try emitCHeader(allocator, ambiguous_a);
    defer allocator.free(header_ambiguous_a);
    const header_ambiguous_b = try emitCHeader(allocator, ambiguous_b);
    defer allocator.free(header_ambiguous_b);
    const symbol_ambiguous_a = firstCFunctionSymbol(header_ambiguous_a) orelse return error.MissingGeneratedSymbol;
    const symbol_ambiguous_b = firstCFunctionSymbol(header_ambiguous_b) orelse return error.MissingGeneratedSymbol;
    try std.testing.expect(!std.mem.eql(u8, symbol_ambiguous_a, symbol_ambiguous_b));
}

test "C header parameter names cannot collide with C keywords" {
    const source =
        \\{"package":"heaven:demo","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[{"name":"int","type":"s32"},{"name":"bool","type":"bool"}],"result":"s32"}]}
    ;
    const header = try emitCHeader(std.testing.allocator, source);
    defer std.testing.allocator.free(header);
    try std.testing.expect(std.mem.indexOf(u8, header, "hvn_heaven_demo_api_f(int32_t hvn_arg_int, uint32_t hvn_arg_bool);") != null);
}

test "unsupported ABI types are rejected, never approximated" {
    const source =
        \\{"package":"heaven:demo","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[{"name":"x","type":"decimal128"}],"result":null}]}
    ;
    try std.testing.expectError(error.UnsupportedType, emitWit(std.testing.allocator, source));
}

test "duplicate functions and parameters are rejected" {
    const source =
        \\{"package":"heaven:demo","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[{"name":"x","type":"s32"},{"name":"x","type":"s32"}],"result":null}]}
    ;
    try std.testing.expectError(error.DuplicateParameter, validate(std.testing.allocator, source));
}

test "invalid WIT identifiers are rejected" {
    const source =
        \\{"package":"Heaven:demo","world":"demo","interface":"api","direction":"export","functions":[{"name":"f","params":[],"result":null}]}
    ;
    try std.testing.expectError(error.InvalidIdentifier, validate(std.testing.allocator, source));
}
