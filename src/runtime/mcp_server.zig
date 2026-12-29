// src/runtime/mcp_server.zig — MCP Server pour Heaven
// Expose les capacités du noyau Heaven via Model Context Protocol
// Compatible avec Claude Desktop et tout client MCP
//
// Outils exposés:
//   - heaven_eval: Évaluer une expression Heaven
//   - heaven_derive: Dérivée symbolique
//   - heaven_integrate: Intégrale symbolique
//   - heaven_solve: Résolution d'équations
//   - heaven_expand: Développement algébrique
//   - heaven_simplify: Simplification vérifiée par construction
//   - heaven_prove: Vérification de preuve
//   - heaven_theorems: Liste des théorèmes
//   - mlcpd_parse: Parser du code via MLCPD universal schema
//   - mlcpd_to_heaven: Convertir AST MLCPD → Expr IR
//   - egraph_query: Requêter l'EGraph saturé

const std = @import("std");
const mcp_label = @import("mcp_label.zig");
const mcp_framing = @import("mcp_framing.zig");
const Allocator = std.mem.Allocator;
const platform = @import("platform");
const heaven_expr_mod = @import("heaven_expr");
const mlcpd_mod = @import("mlcpd");
const mlcpd_equiv_mod = @import("mlcpd_equiv");

pub const McpError = error{
    InvalidJson,
    UnknownMethod,
    UnknownTool,
    ToolExecutionFailed,
    OutOfMemory,
    IoError,
};

// ═══════════════════════════════════════════════════════════
// MCP Protocol Types (JSON-RPC 2.0 over stdio)
// ═══════════════════════════════════════════════════════════

pub const JsonRpcRequest = struct {
    jsonrpc: []const u8 = "2.0",
    id: ?std.json.Value = null,
    method: []const u8,
    params: ?std.json.Value = null,
};

pub const McpTool = struct {
    name: []const u8,
    description: []const u8,
    input_schema: []const u8, // JSON Schema string
};

fn jsonValueMatchesSchemaType(value: std.json.Value, schema_type: []const u8) bool {
    if (std.mem.eql(u8, schema_type, "string")) return value == .string;
    if (std.mem.eql(u8, schema_type, "integer")) return value == .integer;
    if (std.mem.eql(u8, schema_type, "number")) return value == .integer or value == .float or value == .number_string;
    if (std.mem.eql(u8, schema_type, "boolean")) return value == .bool;
    if (std.mem.eql(u8, schema_type, "object")) return value == .object;
    if (std.mem.eql(u8, schema_type, "array")) return value == .array;
    if (std.mem.eql(u8, schema_type, "null")) return value == .null;
    return false;
}

const StdoutWriter = struct {
    pub fn write(_: *@This(), bytes: []const u8) !usize {
        return platform.writeStdout(bytes);
    }
};

fn writeAllStdout(bytes: []const u8) !void {
    var writer = StdoutWriter{};
    try mcp_framing.writeAll(&writer, bytes);
}

pub const McpServer = struct {
    allocator: Allocator,
    heaven: ?*heaven_expr_mod.Heaven,
    tools: []const McpTool,
    /// Cache de la sérialisation JSON du registre 16 tools
    /// (`lib/tool_registry.hvn`). Rempli au premier `tools/list`
    /// (700ms), réutilisé ensuite. Libéré dans `deinit`. Session 46.
    registry_json_cache: ?[]u8 = null,

    pub fn init(allocator: Allocator) McpServer {
        return .{
            .allocator = allocator,
            .heaven = null,
            .tools = &mcp_tools,
        };
    }

    pub fn ensureHeaven(self: *McpServer) !void {
        if (self.heaven != null) return;

        const h = heaven_expr_mod.Heaven.init(self.allocator) catch |err| {
            platform.debug.print("[mcp] error: Heaven initialization failed: {s}\n", .{@errorName(err)});
            return error.RegistryUnavailable;
        };
        // Registry bootstrap is authoritative: do not publish a partially
        // initialized evaluator or silently continue with missing tools.
        const registry_import = h.eval("import \"lib/tool_registry.hvn\" as TR") catch |err| {
            platform.debug.print("[mcp] error: tool_registry import failed: {s}\n", .{@errorName(err)});
            h.deinit();
            return error.RegistryUnavailable;
        };
        self.allocator.free(registry_import);

        const tools_import = h.eval("import \"lib/mcp/tools.hvn\" as TT") catch |err| {
            platform.debug.print("[mcp] error: mcp/tools import failed: {s}\n", .{@errorName(err)});
            h.deinit();
            return error.RegistryUnavailable;
        };
        self.allocator.free(tools_import);
        self.heaven = h;
    }

    /// Libère l'état Heaven (store, e-graph, interner).
    /// Sans ceci, le GPA de main rapporte des milliers de leaks au shutdown.
    pub fn deinit(self: *McpServer) void {
        if (self.registry_json_cache) |c| {
            self.allocator.free(c);
            self.registry_json_cache = null;
        }
        if (self.heaven) |h| {
            // Heaven.deinit owns and destroys the Heaven allocation itself.
            h.deinit();
            self.heaven = null;
        }
    }

    /// Boucle principale MCP: assemble les frames JSON-RPC indépendamment
    /// des frontières read(2), avec une limite stricte de 1 MiB par message.
    pub fn run(self: *McpServer) !void {
        var frames = mcp_framing.FrameBuffer.init(self.allocator);
        defer frames.deinit();
        var buf: [65536]u8 = undefined;

        while (true) {
            const bytes_read = platform.readStdin(&buf) catch return error.IoError;
            if (bytes_read == 0) {
                try frames.finish();
                break;
            }
            try frames.append(buf[0..bytes_read]);

            while (try frames.popFrame()) |line| {
                defer self.allocator.free(line);
                if (line.len == 0) continue;

                const response = self.handleMessage(line) catch |err| {
                    const error_response = try self.formatErrorResponse(line, err);
                    defer self.allocator.free(error_response);
                    try writeAllStdout(error_response);
                    try writeAllStdout("\n");
                    continue;
                };

                if (response.len > 0) {
                    defer self.allocator.free(response);
                    try writeAllStdout(response);
                    try writeAllStdout("\n");
                }
            }
        }
    }

    fn handleMessage(self: *McpServer, msg: []const u8) ![]const u8 {
        const parsed = std.json.parseFromSlice(std.json.Value, self.allocator, msg, .{}) catch return error.ParseError;
        defer parsed.deinit();

        const root = parsed.value;
        if (root != .object) return error.InvalidRequest;
        const version = root.object.get("jsonrpc") orelse return error.InvalidRequest;
        if (version != .string or !std.mem.eql(u8, version.string, "2.0")) return error.InvalidRequest;

        const method = root.object.get("method") orelse return error.InvalidRequest;
        if (method != .string) return error.InvalidRequest;
        const method_str = method.string;

        // JSON-RPC notifications have no id and must never receive a response.
        // Notifications are identified by the absence of an ID; a method name
        // alone must not suppress a response to a request carrying an ID.
        const id = root.object.get("id");
        if (id == null) return "";
        if (id.? != .string and id.? != .integer and id.? != .float and id.? != .number_string)
            return error.InvalidRequest;

        // MCP Methods
        if (std.mem.eql(u8, method_str, "initialize")) {
            return try self.formatResponse(id,
                \\{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"heaven-mcp","version":"0.1.0"}}
            );
        }

        if (std.mem.eql(u8, method_str, "tools/list")) {
            return try self.formatToolsList(id);
        }

        if (std.mem.eql(u8, method_str, "tools/call")) {
            const params = root.object.get("params") orelse return error.InvalidParams;
            if (params != .object) return error.InvalidParams;
            const tool_name = params.object.get("name") orelse return error.InvalidParams;
            if (tool_name != .string) return error.InvalidParams;
            const args = params.object.get("arguments");
            return try self.callTool(id, tool_name.string, args);
        }

        return error.UnknownMethod;
    }

    /// Preserve valid JSON-RPC request IDs in protocol error responses.
    fn formatErrorResponse(self: *McpServer, msg: []const u8, err: anyerror) ![]u8 {
        const ErrorInfo = struct { code: i32, message: []const u8 };
        const info: ErrorInfo = switch (err) {
            error.ParseError => .{ .code = -32700, .message = "Parse error" },
            error.InvalidRequest => .{ .code = -32600, .message = "Invalid Request" },
            error.InvalidParams => .{ .code = -32602, .message = "Invalid params" },
            error.InvalidJson => .{ .code = -32603, .message = "Internal error" },
            error.UnknownMethod => .{ .code = -32601, .message = "Method not found" },
            else => .{ .code = -32603, .message = "Internal error" },
        };
        var id_json: []const u8 = "null";
        var owned_id: ?[]u8 = null;
        const parsed = std.json.parseFromSlice(std.json.Value, self.allocator, msg, .{}) catch null;
        if (parsed) |value| {
            defer value.deinit();
            if (value.value == .object) {
                if (value.value.object.get("id")) |id| {
                    if (id == .string or id == .integer or id == .float or id == .number_string) {
                        owned_id = try std.json.Stringify.valueAlloc(self.allocator, id, .{});
                        id_json = owned_id.?;
                    }
                }
            }
        }
        defer if (owned_id) |id| self.allocator.free(id);
        return std.fmt.allocPrint(
            self.allocator,
            "{{\"jsonrpc\":\"2.0\",\"error\":{{\"code\":{d},\"message\":\"{s}\"}},\"id\":{s}}}",
            .{ info.code, info.message, id_json },
        );
    }

    fn formatResponse(self: *McpServer, id: ?std.json.Value, result_json: []const u8) ![]const u8 {
        if (id) |value| {
            if (value == .integer or value == .float or value == .number_string or value == .string) {
                const encoded_id = try std.json.Stringify.valueAlloc(self.allocator, value, .{});
                defer self.allocator.free(encoded_id);
                return std.fmt.allocPrint(self.allocator, "{{\"jsonrpc\":\"2.0\",\"result\":{s},\"id\":{s}}}", .{ result_json, encoded_id });
            }
        }
        return std.fmt.allocPrint(self.allocator, "{{\"jsonrpc\":\"2.0\",\"result\":{s},\"id\":null}}", .{result_json});
    }

    /// Dispatch un tool Heaven (kind=0) via `TT.run_tool`. Construit le
    /// JSON body, l'encode comme chaîne Heaven, puis décode la valeur JSON
    /// retournée par `heaven.eval` avant de l'envelopper dans MCP.
    fn callHeavenTool(self: *McpServer, name: []const u8, args: ?std.json.Value) ![]u8 {
        var h = self.heaven.?;
        var buf = std.ArrayListUnmanaged(u8){};
        defer buf.deinit(self.allocator);
        const w = buf.writer(self.allocator);
        try w.writeAll("{\"name\":\"");
        try w.writeAll(name);
        try w.writeAll("\",\"arguments\":");
        if (args) |a| {
            try writeJsonValue(w, a);
        } else {
            try w.writeAll("{}");
        }
        try w.writeAll("}");

        var escaped = std.ArrayListUnmanaged(u8){};
        defer escaped.deinit(self.allocator);
        try writeHeavenStringContent(escaped.writer(self.allocator), buf.items);

        const expr = try std.fmt.allocPrint(self.allocator, "(TT.run_tool \"{s}\")", .{escaped.items});
        defer self.allocator.free(expr);

        const res = h.eval(expr) catch
            return try self.allocator.dupe(u8, "error: heaven tool call failed");
        defer self.allocator.free(res);

        const decoded = std.json.parseFromSlice(std.json.Value, self.allocator, res, .{}) catch {
            return try self.allocator.dupe(u8, res);
        };
        defer decoded.deinit();
        if (decoded.value == .string) {
            return try self.allocator.dupe(u8, decoded.value.string);
        }
        return try self.allocator.dupe(u8, res);
    }

    /// Charge (ou récupère du cache) le JSON du registre 16 tools.
    /// `heaven.eval("(TR.registry_to_json 0)")` retourne la string quotée
    /// `"{"tools":[...]}"` — on strippe les quotes externes. Les quotes
    /// internes sont bruts (pas échappés) et sont corrects pour JSON.
    fn loadRegistryJson(self: *McpServer) ![]const u8 {
        if (self.registry_json_cache) |c| return c;
        var h = self.heaven.?;
        const raw = h.eval("(TR.registry_to_json 0)") catch |err| {
            platform.debug.print("[mcp] error: authoritative registry export failed: {s}\n", .{@errorName(err)});
            return error.RegistryUnavailable;
        };
        defer self.allocator.free(raw);
        // Prefer normal JSON decoding. Some evaluator paths return a quoted
        // string with unescaped embedded JSON quotes; support that legacy
        // representation by removing only the outer wrapper.
        var body: []const u8 = raw;
        var decoded = std.json.parseFromSlice(std.json.Value, self.allocator, raw, .{}) catch null;
        defer if (decoded) |*parsed| parsed.deinit();
        if (decoded) |parsed| {
            if (parsed.value == .string) body = parsed.value.string;
        } else {
            const trimmed = std.mem.trim(u8, raw, " \t\r\n");
            if (trimmed.len < 2 or trimmed[0] != '"' or trimmed[trimmed.len - 1] != '"') {
                platform.debug.print("[mcp] error: authoritative registry export is not valid JSON\\n", .{});
                return error.InvalidJson;
            }
            body = trimmed[1 .. trimmed.len - 1];
        }
        const validated = std.json.parseFromSlice(std.json.Value, self.allocator, body, .{}) catch |err| {
            platform.debug.print("[mcp] error: decoded registry payload is invalid: {s}\n", .{@errorName(err)});
            return error.InvalidJson;
        };
        defer validated.deinit();
        if (validated.value != .object) return error.InvalidJson;
        const tools = validated.value.object.get("tools") orelse return error.InvalidJson;
        if (tools != .array or tools.array.items.len == 0) return error.InvalidJson;
        const owned = try self.allocator.dupe(u8, body);
        self.registry_json_cache = owned;
        return owned;
    }

    fn formatToolsList(self: *McpServer, id: ?std.json.Value) ![]const u8 {
        try self.ensureHeaven();
        const json = try self.loadRegistryJson();
        return self.formatResponse(id, json);
    }

fn validateToolArguments(self: *McpServer, name: []const u8, args: ?std.json.Value) !?[]u8 {
        const raw = try self.loadRegistryJson();
        const parsed = try std.json.parseFromSlice(std.json.Value, self.allocator, raw, .{});
        defer parsed.deinit();

        if (parsed.value != .object) return error.InvalidJson;
        const tools_value = parsed.value.object.get("tools") orelse return error.InvalidJson;
        if (tools_value != .array) return error.InvalidJson;

        var schema_value: ?std.json.Value = null;
        for (tools_value.array.items) |tool| {
            if (tool != .object) continue;
            const tool_name = tool.object.get("name") orelse continue;
            if (tool_name == .string and std.mem.eql(u8, tool_name.string, name)) {
                schema_value = tool.object.get("inputSchema");
                break;
            }
        }
        // Native Zig tools keep a compiled-in schema as a last-resort source
        // when an older/incomplete registry export omits inputSchema. Registry
        // dispatchability remains the admission gate in callTool; this fallback
        // only validates arguments for tools already present in self.tools.
        var nested_schema: ?std.json.Parsed(std.json.Value) = null;
        defer if (nested_schema) |parsed_schema| parsed_schema.deinit();
        var schema_field = schema_value;
        if (schema_field == null) {
            for (self.tools) |native_tool| {
                if (std.mem.eql(u8, native_tool.name, name)) {
                    nested_schema = try std.json.parseFromSlice(
                        std.json.Value,
                        self.allocator,
                        native_tool.input_schema,
                        .{},
                    );
                    schema_field = nested_schema.?.value;
                    break;
                }
            }
        }
        const schema_value_final = schema_field orelse return try self.allocator.dupe(u8, "tool schema is missing");
        // Accept an already-decoded schema object or decode a string schema
        // before validating its shape.
        const schema: std.json.Value = switch (schema_value_final) {
            .object => schema_value_final,
            .string => blk: {
                nested_schema = try std.json.parseFromSlice(
                    std.json.Value,
                    self.allocator,
                    schema_value_final.string,
                    .{},
                );
                break :blk nested_schema.?.value;
            },
            else => return error.InvalidJson,
        };
        if (schema != .object) return error.InvalidJson;
        const schema_kind = schema.object.get("type") orelse return error.InvalidJson;
        if (schema_kind != .string or !std.mem.eql(u8, schema_kind.string, "object")) return error.InvalidJson;
        const properties = schema.object.get("properties") orelse return error.InvalidJson;
        if (properties != .object) return error.InvalidJson;

        const arg_object: ?std.json.ObjectMap = if (args) |value| blk: {
            if (value != .object) return try self.allocator.dupe(u8, "arguments must be a JSON object");
            break :blk value.object;
        } else null;

        if (schema.object.get("required")) |required| {
            if (required != .array) return error.InvalidJson;
            for (required.array.items) |required_name| {
                if (required_name != .string) return error.InvalidJson;
                const supplied = if (arg_object) |object| object.get(required_name.string) else null;
                if (supplied == null) {
                    return try std.fmt.allocPrint(self.allocator, "missing required argument '{s}'", .{required_name.string});
                }
            }
        }

        if (arg_object) |object| {
            var property_it = properties.object.iterator();
            while (property_it.next()) |entry| {
                const supplied = object.get(entry.key_ptr.*) orelse continue;
                const property_schema = entry.value_ptr.*;
                if (property_schema != .object) return error.InvalidJson;
                const expected = property_schema.object.get("type") orelse return error.InvalidJson;
                if (expected != .string) return error.InvalidJson;
                if (!jsonValueMatchesSchemaType(supplied, expected.string)) {
                    return try std.fmt.allocPrint(self.allocator, "argument '{s}' must be {s}", .{ entry.key_ptr.*, expected.string });
                }
            }
        }
        return null;
    }



    fn formatToolError(self: *McpServer, id: ?std.json.Value, message: []const u8) ![]const u8 {
        const escaped = try escapeJson(self.allocator, message);
        defer self.allocator.free(escaped);
        const result = try std.fmt.allocPrint(
            self.allocator,
            "{{\"content\":[{{\"type\":\"text\",\"text\":\"{s}\"}}],\"isError\":true}}",
            .{escaped},
        );
        defer self.allocator.free(result);
        return self.formatResponse(id, result);
    }

    fn callTool(self: *McpServer, id: ?std.json.Value, name: []const u8, args: ?std.json.Value) ![]const u8 {
        try self.ensureHeaven();
        var h = self.heaven.?;

        // Registry-driven admission. Validate the identifier alphabet before
        // embedding it in an evaluator expression.
        if (!isSafeToolName(name)) {
            return self.formatToolError(id, "invalid tool name");
        }
        const admission_expr = try std.fmt.allocPrint(self.allocator, "(TR.dispatchable_for \"{s}\")", .{name});
        defer self.allocator.free(admission_expr);
        const admission_raw = h.eval(admission_expr) catch {
            return self.formatToolError(id, "tool registry unavailable");
        };
        defer self.allocator.free(admission_raw);
        var admission = std.mem.trim(u8, admission_raw, " \t\r\n");
        if (admission.len >= 2 and admission[0] == '"' and admission[admission.len - 1] == '"') {
            admission = admission[1 .. admission.len - 1];
        }
        if (!std.mem.eql(u8, admission, "true")) {
            return self.formatToolError(id, "tool is unknown or disabled");
        }

        const validation_error = self.validateToolArguments(name, args) catch {
            return self.formatToolError(id, "tool schema unavailable or invalid");
        };
        if (validation_error) |message| {
            defer self.allocator.free(message);
            return self.formatToolError(id, message);
        }

        const result_text = blk: {
            // 5 tools Heaven (kind=0 dans le registre) : dispatch via
            // TT.run_tool (Session 46, B3). Liste fermée = 5 noms, cf.
            // lib/tool_registry.hvn (kind=0).
            if (std.mem.eql(u8, name, "echo") or
                std.mem.eql(u8, name, "time_now") or
                std.mem.eql(u8, name, "time_ms") or
                std.mem.eql(u8, name, "fs_read") or
                std.mem.eql(u8, name, "count_chars"))
            {
                break :blk try self.callHeavenTool(name, args);
            }
            if (std.mem.eql(u8, name, "heaven_eval")) {
                const expr_str = getArgString(args, "expression") orelse break :blk try self.allocator.dupe(u8, "error: missing 'expression'");
                const res = h.eval(expr_str) catch break :blk "error: eval failed";
                defer self.allocator.free(res);
                break :blk try self.allocator.dupe(u8, res);
            } else if (std.mem.eql(u8, name, "heaven_derive")) {
                const expr_str = getArgString(args, "expression") orelse break :blk try self.allocator.dupe(u8, "error: missing 'expression'");
                const var_name = getArgString(args, "variable") orelse "x";
                const res = h.derive(expr_str, var_name) catch break :blk "error: derive failed";
                defer self.allocator.free(res);
                break :blk try self.allocator.dupe(u8, res);
            } else if (std.mem.eql(u8, name, "heaven_integrate")) {
                const expr_str = getArgString(args, "expression") orelse break :blk try self.allocator.dupe(u8, "error: missing 'expression'");
                const var_name = getArgString(args, "variable") orelse "x";
                const res = h.integrate(expr_str, var_name) catch break :blk "error: integrate failed";
                defer self.allocator.free(res);
                break :blk try self.allocator.dupe(u8, res);
            } else if (std.mem.eql(u8, name, "heaven_simplify")) {
                const expr_str = getArgString(args, "expression") orelse break :blk try self.allocator.dupe(u8, "error: missing 'expression'");
                const res = h.simplify(expr_str) catch break :blk "error: simplify failed";
                defer self.allocator.free(res);
                break :blk try self.allocator.dupe(u8, res);
            } else if (std.mem.eql(u8, name, "heaven_expand")) {
                // Désactivé (audit 2026-11-09) : fuite de debug sur stdout rompt JSON-RPC.
                break :blk try self.allocator.dupe(u8, "error: tool disabled (see docs/spec/_tool_audit_2026-11-09.md)");
            } else if (std.mem.eql(u8, name, "heaven_solve")) {
                const expr_str = getArgString(args, "expression") orelse break :blk try self.allocator.dupe(u8, "error: missing 'expression'");
                const var_name = getArgString(args, "variable") orelse "x";
                const res = h.solve(expr_str, var_name) catch break :blk "no solution";
                defer self.allocator.free(res);
                break :blk try self.allocator.dupe(u8, res);
            } else if (std.mem.eql(u8, name, "heaven_theorems")) {
                // Correctif 2d8d8d2 (qui retournait les rewrite rules
                // via describeKB — mauvais type). h.listTheorems() appelle
                // proof_core.formatAll() : '═══ Axioms ═══' + '═══ Theorems ═══'.
                const res = h.listTheorems() catch break :blk "error: theorems failed";
                defer self.allocator.free(res);
                break :blk try self.allocator.dupe(u8, res);
            } else if (std.mem.eql(u8, name, "mlcpd_parse")) {
                const json_data = getArgString(args, "json") orelse break :blk try self.allocator.dupe(u8, "error: missing 'json'");
                var parsed = mlcpd_mod.parseMlcpdJson(self.allocator, json_data) catch break :blk "error: MLCPD parse failed";
                defer parsed.deinit();
                break :blk try std.fmt.allocPrint(self.allocator, "{{\"nodes\":{d},\"language\":\"{s}\"}}", .{
                    parsed.nodeCount(),
                    @tagName(parsed.metadata.language),
                });
            } else if (std.mem.eql(u8, name, "mlcpd_equiv")) {
                const json1 = getArgString(args, "json1") orelse break :blk try self.allocator.dupe(u8, "error: missing 'json1'");
                const json2 = getArgString(args, "json2") orelse break :blk try self.allocator.dupe(u8, "error: missing 'json2'");
                var he = self.heaven.?;

                var p1 = mlcpd_mod.parseMlcpdJson(self.allocator, json1) catch break :blk "error: parse failed for json1";
                defer p1.deinit();
                p1.normalizeParsedFile();

                var p2 = mlcpd_mod.parseMlcpdJson(self.allocator, json2) catch break :blk "error: parse failed for json2";
                defer p2.deinit();
                p2.normalizeParsedFile();

                const id1 = p1.toExprIr(he.store) catch break :blk "error: conversion failed for json1";
                const id2 = p2.toExprIr(he.store) catch break :blk "error: conversion failed for json2";

                var equiv_result = mlcpd_equiv_mod.proveEquivalence(self.allocator, he.store, id1, id2) catch |err| {
                    break :blk try std.fmt.allocPrint(self.allocator, "{{\"error\":\"equivalence proof failed: {}\"}}", .{err});
                };
                defer equiv_result.deinit(self.allocator);

                // Construire la réponse JSON
                var s1_str: []const u8 = "null";
                var s2_str: []const u8 = "null";
                var s1_owned: ?[]u8 = null;
                var s2_owned: ?[]u8 = null;

                if (equiv_result.canon1) |c1| {
                    s1_owned = he.format(c1) catch null;
                    if (s1_owned) |s| s1_str = s;
                }
                if (equiv_result.canon2) |c2| {
                    s2_owned = he.format(c2) catch null;
                    if (s2_owned) |s| s2_str = s;
                }

                defer if (s1_owned) |s| self.allocator.free(s);
                defer if (s2_owned) |s| self.allocator.free(s);

                const proof_available = if (equiv_result.proof != null) "true" else "false";
                break :blk try std.fmt.allocPrint(self.allocator, "{{\"equivalent\":{s},\"strategy\":\"{s}\",\"proof_available\":{s},\"canon1\":\"{s}\",\"canon2\":\"{s}\"}}", .{ if (equiv_result.equivalent) "true" else "false", @tagName(equiv_result.strategy), proof_available, s1_str, s2_str });
            } else if (std.mem.eql(u8, name, "egraph_query")) {
                // Désactivé (audit 2026-11-09) : panic "Invalid free".
                break :blk try self.allocator.dupe(u8, "error: tool disabled (see docs/spec/_tool_audit_2026-11-09.md)");
            } else if (std.mem.eql(u8, name, "heaven_prove")) {
                const stmt = getArgString(args, "statement") orelse break :blk try self.allocator.dupe(u8, "error: missing 'statement'");
                var he = self.heaven.?;

                // 1. Kernel de preuve : syntaxe "prove <name> by { ... }"
                //    (fix 2026-11-10 : fake "Usage" + panic résolus,
                //    préfixe "prove " stripé dans evalProve).
                if (std.mem.indexOf(u8, stmt, " by ") != null) {
                    if (he.evalProve(stmt)) |result| {
                        defer self.allocator.free(result);
                        // evalProve retourne Ok("✓ …") sur succès et
                        // Ok("✗ …") sur échec. Un '✗' ne doit PAS être
                        // traduit en proved:true (faux positif — bug 2026-11-10).
                        const trimmed = std.mem.trim(u8, result, " \t\r\n");
                        const accepted = trimmed.len > 0 and std.mem.startsWith(u8, trimmed, "✓");
                        const kernel_proved = accepted and std.mem.startsWith(u8, trimmed, "✓ [PROOF_STATUS:kernel_certified]");
                        const method_raw = mcp_label.labelFromEvalProve(trimmed);
                        const method_json = try escapeJson(self.allocator, method_raw);
                        defer self.allocator.free(method_json);
                        const message_json = try escapeJson(self.allocator, trimmed);
                        defer self.allocator.free(message_json);
                        break :blk try std.fmt.allocPrint(self.allocator,
                            "{{\"proved\":{s},\"accepted\":{s},\"method\":\"{s}\",\"certified\":{s},\"certificate\":null,\"message\":\"{s}\"}}",
                            .{
                                if (kernel_proved) "true" else "false",
                                if (accepted) "true" else "false",
                                method_json,
                                if (kernel_proved) "true" else "false",
                                message_json,
                            });
                    } else |_| {}
                }

                // 2. Égalité sémantique "a == b" (eval LHS, eval RHS, compare)
                if (std.mem.indexOf(u8, stmt, "==")) |pos| {
                    const lhs_str = std.mem.trim(u8, stmt[0..pos], " \t");
                    const rhs_str = std.mem.trim(u8, stmt[pos + 2 ..], " \t");
                    if (lhs_str.len > 0 and rhs_str.len > 0) {
                        if (he.eval(lhs_str)) |lhs_val| {
                            defer self.allocator.free(lhs_val);
                            if (he.eval(rhs_str)) |rhs_val| {
                                defer self.allocator.free(rhs_val);
                                const eq = std.mem.eql(u8, lhs_val, rhs_val);
                                const lhs_json = try escapeJson(self.allocator, lhs_val);
                                defer self.allocator.free(lhs_json);
                                const rhs_json = try escapeJson(self.allocator, rhs_val);
                                defer self.allocator.free(rhs_json);
                                break :blk try std.fmt.allocPrint(self.allocator,
                                    "{{\"proved\":false,\"accepted\":{s},\"method\":\"semantic\",\"certified\":false,\"certificate\":null,\"lhs\":\"{s}\",\"rhs\":\"{s}\"}}",
                                    .{ if (eq) "true" else "false", lhs_json, rhs_json });
                            } else |_| {}
                        } else |_| {}
                    }
                }

                // 2. Ni kernel, ni ==  → erreur explicite (plus de faux positif)
                break :blk try self.allocator.dupe(u8, "{\"proved\":false,\"error\":\"statement must be 'prove name by { ... }' or an equality 'a == b'\"}");
            } else {
                break :blk try std.fmt.allocPrint(self.allocator, "error: unknown tool '{s}'", .{name});
            }
        };
        defer self.allocator.free(result_text);

        // Formater comme MCP tool result
        const escaped = try escapeJson(self.allocator, result_text);
        defer self.allocator.free(escaped);

        const is_error = std.mem.startsWith(u8, result_text, "error:") or
                        std.mem.startsWith(u8, result_text, "{\"error\":");
        const content = try std.fmt.allocPrint(self.allocator,
            \\{{"content":[{{"type":"text","text":"{s}"}}],"isError":{s}}}
        , .{ escaped, if (is_error) "true" else "false" });
        defer self.allocator.free(content);

        return self.formatResponse(id, content);
    }
};

fn isSafeToolName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |ch| {
        if (!((ch >= 'a' and ch <= 'z') or (ch >= '0' and ch <= '9') or ch == '_')) {
            return false;
        }
    }
    return true;
}

fn getArgString(args: ?std.json.Value, key: []const u8) ?[]const u8 {
    const a = args orelse return null;
    if (a != .object) return null;
    const v = a.object.get(key) orelse return null;
    if (v != .string) return null;
    return v.string;
}

/// Sérialisation JSON minimale, indépendante de `std.json.stringify`
/// (API instable entre Zig 0.13/0.14/0.15). Couvre les variants de
/// `std.json.Value` : null, bool, integer, float, number_string,
/// string, array, object. Utilisée par `callHeavenTool` (Session 46,
/// B3) pour passer les args à `TT.run_tool` via `heaven.eval`.
fn writeHeavenStringContent(w: anytype, value: []const u8) !void {
    // Escape the bytes for a Heaven string literal. The input is already
    // valid JSON; preserve its backslash escapes rather than decoding them.
    for (value) |c| {
        if (c == '\\' or c == '"') try w.writeByte('\\');
        try w.writeByte(c);
    }
}

fn writeJsonString(w: anytype, value: []const u8) !void {
    const hex = "0123456789abcdef";
    try w.writeByte('"');
    for (value) |c| {
        switch (c) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            else => {
                if (c < 0x20) {
                    try w.writeAll("\\u00");
                    try w.writeByte(hex[c >> 4]);
                    try w.writeByte(hex[c & 0x0f]);
                } else {
                    try w.writeByte(c);
                }
            },
        }
    }
    try w.writeByte('"');
}

fn writeJsonValue(w: anytype, v: std.json.Value) !void {
    switch (v) {
        .null => try w.writeAll("null"),
        .bool => |b| try w.writeAll(if (b) "true" else "false"),
        .integer => |i| try w.print("{d}", .{i}),
        .float => |f| try w.print("{d}", .{f}),
        .number_string => |s| try w.writeAll(s),
        .string => |s| try writeJsonString(w, s),
        .array => |arr| {
            try w.writeByte('[');
            for (arr.items, 0..) |item, i| {
                if (i > 0) try w.writeByte(',');
                try writeJsonValue(w, item);
            }
            try w.writeByte(']');
        },
        .object => |obj| {
            try w.writeByte('{');
            var first = true;
            var it = obj.iterator();
            while (it.next()) |entry| {
                if (!first) try w.writeByte(',');
                first = false;
                try writeJsonString(w, entry.key_ptr.*);
                try w.writeAll("\":");
                try writeJsonValue(w, entry.value_ptr.*);
            }
            try w.writeByte('}');
        },
    }
}

fn escapeJson(allocator: Allocator, s: []const u8) ![]const u8 {
    var buf = std.ArrayListUnmanaged(u8){};
    defer buf.deinit(allocator);
    const hex = "0123456789abcdef";
    for (s) |c| {
        switch (c) {
            '"' => try buf.appendSlice(allocator, "\\\""),
            '\\' => try buf.appendSlice(allocator, "\\\\"),
            '\n' => try buf.appendSlice(allocator, "\\n"),
            '\r' => try buf.appendSlice(allocator, "\\r"),
            '\t' => try buf.appendSlice(allocator, "\\t"),
            else => {
                if (c < 0x20) {
                    try buf.appendSlice(allocator, "\\u00");
                    try buf.append(allocator, hex[c >> 4]);
                    try buf.append(allocator, hex[c & 0x0f]);
                } else {
                    try buf.append(allocator, c);
                }
            },
        }
    }
    return buf.toOwnedSlice(allocator);
}

// ═══════════════════════════════════════════════════════════
// Tool Definitions
// ═══════════════════════════════════════════════════════════

const mcp_tools = [_]McpTool{
    .{
        .name = "heaven_eval",
        .description = "Evaluate a Heaven expression (arithmetic, symbolic, function calls)",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"expression\":{\"type\":\"string\",\"description\":\"Heaven expression to evaluate\"}},\"required\":[\"expression\"]}",
    },
    .{
        .name = "heaven_derive",
        .description = "Compute symbolic derivative of an expression",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"expression\":{\"type\":\"string\"},\"variable\":{\"type\":\"string\",\"default\":\"x\"}},\"required\":[\"expression\"]}",
    },
    .{
        .name = "heaven_integrate",
        .description = "WARNING EXPERIMENTAL: currently returns incorrect formulas (e.g. x^2 -> x^2*x instead of x^3/3). Do NOT use for verification. See docs/spec/_integrate_bug.md.",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"expression\":{\"type\":\"string\"},\"variable\":{\"type\":\"string\",\"default\":\"x\"}},\"required\":[\"expression\"]}",
    },
    .{
        .name = "heaven_solve",
        .description = "WARNING EXPERIMENTAL: returns incorrect results (e.g. x+1=0 -> 'tout x'). Do NOT use for verification. See docs/spec/_tool_audit_2026-11-09.md.",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"expression\":{\"type\":\"string\"},\"variable\":{\"type\":\"string\",\"default\":\"x\"}},\"required\":[\"expression\"]}",
    },
    .{
        .name = "heaven_simplify",
        .description = "Simplify expression using verified rewrite rules and EGraph",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"expression\":{\"type\":\"string\"}},\"required\":[\"expression\"]}",
    },
    .{
        .name = "heaven_theorems",
        .description = "SUSPECT (audit 2026-11-09): returns the literal 'theorems' string, not the actual list. Do NOT use.",
        .input_schema = "{\"type\":\"object\",\"properties\":{}}",
    },
    .{
        .name = "mlcpd_parse",
        .description = "Parse code using MLCPD universal AST schema (supports C, C++, Go, Java, JS, Python, Ruby, Scala, TS, C#)",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"json\":{\"type\":\"string\",\"description\":\"MLCPD JSON data\"}},\"required\":[\"json\"]}",
    },
    .{
        .name = "mlcpd_equiv",
        .description = "Check structural equivalence of two MLCPD JSON files via EGraph canonization. Returns true if both normalize to the same canonical form.",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"json1\":{\"type\":\"string\",\"description\":\"First MLCPD JSON\"},\"json2\":{\"type\":\"string\",\"description\":\"Second MLCPD JSON\"}},\"required\":[\"json1\",\"json2\"]}",
    },
    .{
        .name = "heaven_prove",
        .description = "Verify equality via two methods: (1) kernel: 'prove NAME by { tactics }' on registered theorems, using simplification/induction; (2) semantic: 'a == b' comparing evaluated results. See _heaven_prove_kernel_bug.md (fixed 2026-11-10).",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"statement\":{\"type\":\"string\",\"description\":\"Theorem or equivalence to prove\"}},\"required\":[\"statement\"]}",
    },
};


test "MCP JSON string escapes control bytes" {
    const allocator = std.testing.allocator;
    var buf = std.ArrayListUnmanaged(u8){};
    defer buf.deinit(allocator);

    try writeJsonString(buf.writer(allocator), "a\n\t\x01\"\\");
    try std.testing.expectEqualStrings("\"a\\n\\t\\u0001\\\"\\\\\"", buf.items);
}

test "MCP nested Heaven literal preserves JSON backslash escapes" {
    const allocator = std.testing.allocator;
    var buf = std.ArrayListUnmanaged(u8){};
    defer buf.deinit(allocator);

    try writeHeavenStringContent(buf.writer(allocator), "{\"text\":\"line\\nend\"}");
    try std.testing.expectEqualStrings("{\\\"text\\\":\\\"line\\\\nend\\\"}", buf.items);
}


test "MCP JSON response escapes control bytes" {
    const allocator = std.testing.allocator;
    const escaped = try escapeJson(allocator, "a\x01b");
    defer allocator.free(escaped);
    try std.testing.expectEqualStrings("a\\u0001b", escaped);
}


test "MCP JSON schema primitive type matching is strict" {
    try std.testing.expect(jsonValueMatchesSchemaType(.{ .string = "value" }, "string"));
    try std.testing.expect(jsonValueMatchesSchemaType(.{ .integer = 7 }, "integer"));
    try std.testing.expect(!jsonValueMatchesSchemaType(.{ .integer = 7 }, "string"));
    try std.testing.expect(!jsonValueMatchesSchemaType(.{ .string = "7" }, "integer"));
}


test "MCP registry schema accepts valid string arguments and rejects missing or mistyped values" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();
    try server.ensureHeaven();

    // Exercise the same authoritative registry path used by tools/list in
    // this process; never accept an empty fallback as a successful bootstrap.
    const registry_json = try server.loadRegistryJson();
    const registry = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, registry_json, .{});
    defer registry.deinit();
    try std.testing.expect(registry.value == .object);
    const registry_tools = registry.value.object.get("tools") orelse return error.TestUnexpectedResult;
    try std.testing.expect(registry_tools == .array and registry_tools.array.items.len > 0);
    var has_heaven_eval = false;
    for (registry_tools.array.items) |tool| {
        if (tool == .object) {
            if (tool.object.get("name")) |name| {
                if (name == .string and std.mem.eql(u8, name.string, "heaven_eval")) has_heaven_eval = true;
            }
        }
    }
    try std.testing.expect(has_heaven_eval);

    const missing = try server.validateToolArguments("heaven_eval", null);
    try std.testing.expect(missing != null);
    std.testing.allocator.free(missing.?);

    const valid_parsed = try std.json.parseFromSlice(
        std.json.Value,
        std.testing.allocator,
        "{\"expression\":\"1 + 2\"}",
        .{},
    );
    defer valid_parsed.deinit();
    const valid_error = try server.validateToolArguments("heaven_eval", valid_parsed.value);
    try std.testing.expect(valid_error == null);

    const mistyped_parsed = try std.json.parseFromSlice(
        std.json.Value,
        std.testing.allocator,
        "{\"expression\":42}",
        .{},
    );
    defer mistyped_parsed.deinit();
    const mistyped = try server.validateToolArguments("heaven_eval", mistyped_parsed.value);
    try std.testing.expect(mistyped != null);
    std.testing.allocator.free(mistyped.?);

    const scalar_parsed = try std.json.parseFromSlice(
        std.json.Value,
        std.testing.allocator,
        "\"not-an-object\"",
        .{},
    );
    defer scalar_parsed.deinit();
    const scalar = try server.validateToolArguments("heaven_eval", scalar_parsed.value);
    try std.testing.expect(scalar != null);
    std.testing.allocator.free(scalar.?);
}

test "MCP formatResponse preserves string and integer request ids" {
    const allocator = std.testing.allocator;
    var server = McpServer.init(allocator);
    const string_id = try server.formatResponse(.{ .string = "req-\"1" }, "null");
    defer allocator.free(string_id);
    const parsed_string = try std.json.parseFromSlice(std.json.Value, allocator, string_id, .{});
    defer parsed_string.deinit();
    try std.testing.expectEqualStrings("req-\"1", parsed_string.value.object.get("id").?.string);

    const integer_id = try server.formatResponse(.{ .integer = 42 }, "[]");
    defer allocator.free(integer_id);
    const parsed_integer = try std.json.parseFromSlice(std.json.Value, allocator, integer_id, .{});
    defer parsed_integer.deinit();
    try std.testing.expectEqual(@as(i64, 42), parsed_integer.value.object.get("id").?.integer);
}

test "MCP notifications never produce a response" {
    const allocator = std.testing.allocator;
    var server = McpServer.init(allocator);
    const response = try server.handleMessage("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{}}");
    try std.testing.expectEqual(@as(usize, 0), response.len);
}


test "MCP rejects non-object tool-call params without panicking" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();
    try std.testing.expectError(error.InvalidParams, server.handleMessage("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":[]}"));
}

test "MCP notification detection is independent of JSON property order and whitespace" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();
    const response = try server.handleMessage("{ \"params\": {}, \"method\": \"notifications/progress\", \"jsonrpc\": \"2.0\" }");
    try std.testing.expectEqual(@as(usize, 0), response.len);
}



test "MCP error responses preserve valid request IDs" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();
    const string_error = try server.formatErrorResponse(
        "{\"jsonrpc\":\"2.0\",\"id\":\"req-1\",\"method\":\"unknown/method\"}",
        error.UnknownMethod,
    );
    defer std.testing.allocator.free(string_error);
    try std.testing.expect(std.mem.indexOf(u8, string_error, "\"id\":\"req-1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, string_error, "\"code\":-32601") != null);
    const integer_error = try server.formatErrorResponse(
        "{\"jsonrpc\":\"2.0\",\"id\":42,\"method\":\"unknown/method\"}",
        error.UnknownMethod,
    );
    defer std.testing.allocator.free(integer_error);
    try std.testing.expect(std.mem.indexOf(u8, integer_error, "\"id\":42") != null);
    const parse_error = try server.formatErrorResponse("{invalid", error.ParseError);
    defer std.testing.allocator.free(parse_error);
    try std.testing.expect(std.mem.indexOf(u8, parse_error, "\"id\":null") != null);
}


test "MCP rejects missing or unsupported JSON-RPC versions" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();
    try std.testing.expectError(
        error.InvalidRequest,
        server.handleMessage("{\"id\":1,\"method\":\"initialize\"}"),
    );
    try std.testing.expectError(
        error.InvalidRequest,
        server.handleMessage("{\"jsonrpc\":\"1.0\",\"id\":2,\"method\":\"initialize\"}"),
    );
}

test "MCP maps invalid request and params to distinct JSON-RPC errors" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();
    const invalid_request = try server.formatErrorResponse(
        "{\"jsonrpc\":\"2.0\",\"id\":\"bad-version\",\"method\":\"initialize\"}",
        error.InvalidRequest,
    );
    defer std.testing.allocator.free(invalid_request);
    try std.testing.expect(std.mem.indexOf(u8, invalid_request, "\"code\":-32600") != null);
    try std.testing.expect(std.mem.indexOf(u8, invalid_request, "\"id\":\"bad-version\"") != null);

    const invalid_params = try server.formatErrorResponse(
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":[]}",
        error.InvalidParams,
    );
    defer std.testing.allocator.free(invalid_params);
    try std.testing.expect(std.mem.indexOf(u8, invalid_params, "\"code\":-32602") != null);
    try std.testing.expect(std.mem.indexOf(u8, invalid_params, "\"id\":7") != null);
}


test "MCP initialized notification with an ID is not silently discarded" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();
    try std.testing.expectError(
        error.UnknownMethod,
        server.handleMessage("{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"notifications/initialized\"}"),
    );
}
