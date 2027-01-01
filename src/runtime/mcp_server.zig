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
    FrameTooLarge,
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

pub const McpServer = struct {
    allocator: Allocator,
    heaven: ?*heaven_expr_mod.Heaven,
    /// Cache de la sérialisation JSON du registre 16 tools
    /// (`lib/tool_registry.hvn`). Rempli au premier `tools/list`
    /// (700ms), réutilisé ensuite. Libéré dans `deinit`. Session 46.
    registry_json_cache: ?[]u8 = null,

    pub fn init(allocator: Allocator) McpServer {
        return .{
            .allocator = allocator,
            .heaven = null,
        };
    }

    pub fn ensureHeaven(self: *McpServer) void {
        if (self.heaven == null) {
            self.heaven = heaven_expr_mod.Heaven.init(self.allocator) catch @panic("Failed to init Heaven");
            // Charger le registre + les tools Heaven une fois (Session 46,
            // B2/B3). Si un import échoue, on log et on continue : les
            // appels concernés retourneront une erreur propre.
            const h = self.heaven.?;
            if (h.eval("import \"lib/tool_registry.hvn\" as TR")) |res| {
                self.allocator.free(res);
            } else |_| {
                platform.debug.print("[mcp] warning: import tool_registry failed\n", .{});
            }
            if (h.eval("import \"lib/mcp/tools.hvn\" as TT")) |res| {
                self.allocator.free(res);
            } else |_| {
                platform.debug.print("[mcp] warning: import mcp/tools failed\n", .{});
            }
        }
    }

    /// Libère l'état Heaven (store, e-graph, interner).
    /// Sans ceci, le GPA de main rapporte des milliers de leaks au shutdown.
    pub fn deinit(self: *McpServer) void {
        if (self.registry_json_cache) |c| {
            self.allocator.free(c);
            self.registry_json_cache = null;
        }
        if (self.heaven) |h| {
            h.deinit();
            self.allocator.destroy(h);
            self.heaven = null;
        }
    }

    /// Boucle principale MCP: lit JSON-RPC sur stdin, répond sur stdout
    pub fn run(self: *McpServer) !void {
        var input: [65536]u8 = undefined;
        var frames = McpFrameBuffer{};
        defer frames.deinit(self.allocator);

        while (true) {
            const bytes_read = try platform.readStdin(&input);
            if (bytes_read == 0) break;
            try frames.feed(self.allocator, input[0..bytes_read], self, processMcpFrame);
        }

        // NDJSON tolère une dernière ligne sans LF, mais uniquement après EOF
        // normal. Une erreur de readStdin a déjà été propagée ci-dessus.
        try frames.finish(self, processMcpFrame);
    }

    fn processLine(self: *McpServer, line: []const u8) !void {
        if (line.len == 0) return;
        const response = self.handleMessage(line) catch |err| {
            // Distinguish malformed JSON from a valid JSON value that is not a
            // valid request. Preserve a usable request ID for error correlation.
            const parsed = std.json.parseFromSlice(std.json.Value, self.allocator, line, .{}) catch {
                try writeStdoutAll("{\"jsonrpc\":\"2.0\",\"error\":{\"code\":-32700,\"message\":\"Parse error\"},\"id\":null}\n");
                return;
            };
            defer parsed.deinit();

            var request_id: ?std.json.Value = null;
            if (parsed.value == .object) {
                if (parsed.value.object.get("id")) |candidate| {
                    if (candidate == .string or candidate == .integer) request_id = candidate;
                }
            }

            const code: i64 = if (err == error.InvalidJson) -32600 else -32603;
            const message = if (err == error.InvalidJson) "Invalid Request" else "Internal error";
            const error_response = try self.formatErrorResponse(request_id, code, message);
            defer self.allocator.free(error_response);
            try writeStdoutAll(error_response);
            try writeStdoutAll("\n");
            return;
        };

        if (response.len > 0) {
            defer self.allocator.free(response);
            try writeStdoutAll(response);
            try writeStdoutAll("\n");
        }
    }

    fn handleMessage(self: *McpServer, msg: []const u8) ![]const u8 {
        const parsed = std.json.parseFromSlice(std.json.Value, self.allocator, msg, .{}) catch return error.InvalidJson;
        defer parsed.deinit();

        const root = parsed.value;
        if (root != .object) return error.InvalidJson;

        const version = root.object.get("jsonrpc") orelse return error.InvalidJson;
        if (version != .string or !std.mem.eql(u8, version.string, "2.0")) return error.InvalidJson;

        const method = root.object.get("method") orelse return error.InvalidJson;
        if (method != .string) return error.InvalidJson;
        const method_str = method.string;

        const id = root.object.get("id");
        // JSON-RPC notifications omit id. If present, MCP request IDs must be
        // strings or integers; null and other JSON values are invalid IDs.
        // Reject malformed IDs before dispatch to avoid ambiguous correlation.
        if (id == null) return "";
        if (id.? != .string and id.? != .integer) return error.InvalidJson;

        // MCP Methods
        if (std.mem.eql(u8, method_str, "initialize")) {
            return try self.formatResponse(id,
                \\{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"heaven-mcp","version":"0.1.0"}}
            );
        }

        if (std.mem.eql(u8, method_str, "notifications/initialized")) {
            // The no-id notification path returned above. This method must not
            // be sent as a request expecting a response.
            return error.InvalidJson;
        }

        if (std.mem.eql(u8, method_str, "tools/list")) {
            return try self.formatToolsList(id);
        }

        if (std.mem.eql(u8, method_str, "tools/call")) {
            const params = root.object.get("params") orelse return error.InvalidJson;
            // JSON-RPC params may be any JSON value at the protocol layer,
            // but this tool endpoint requires an object. Check the tagged
            // union before accessing ObjectMap to reject hostile scalar/array
            // payloads instead of trapping the MCP server.
            if (params != .object) return error.InvalidJson;
            const tool_name = params.object.get("name") orelse return error.InvalidJson;
            if (tool_name != .string) return error.InvalidJson;
            const args = params.object.get("arguments");
            return try self.callTool(id, tool_name.string, args);
        }

        return try self.formatErrorResponse(id, -32601, "Method not found");
    }

    fn formatErrorResponse(self: *McpServer, id: ?std.json.Value, code: i64, message: []const u8) ![]const u8 {
        var id_buf = std.ArrayListUnmanaged(u8){};
        defer id_buf.deinit(self.allocator);
        if (id) |value| {
            try writeJsonValue(id_buf.writer(self.allocator), value);
        } else {
            try id_buf.appendSlice(self.allocator, "null");
        }
        return try std.fmt.allocPrint(
            self.allocator,
            "{{\"jsonrpc\":\"2.0\",\"error\":{{\"code\":{d},\"message\":\"{s}\"}},\"id\":{s}}}",
            .{ code, message, id_buf.items },
        );
    }

    fn formatResponse(self: *McpServer, id: ?std.json.Value, result_json: []const u8) ![]const u8 {
        // JSON-RPC response identifiers must match the request identifier.
        // String IDs are valid and are used by clients correlating concurrent
        // requests; coercing them to null silently breaks that correlation.
        var id_buf = std.ArrayListUnmanaged(u8){};
        defer id_buf.deinit(self.allocator);
        if (id) |value| {
            try writeJsonValue(id_buf.writer(self.allocator), value);
        } else {
            try id_buf.appendSlice(self.allocator, "null");
        }
        return std.fmt.allocPrint(
            self.allocator,
            "{{\"jsonrpc\":\"2.0\",\"result\":{s},\"id\":{s}}}",
            .{ result_json, id_buf.items },
        );
    }

    /// Dispatch un tool Heaven (kind=0) via `TT.run_tool`. Construit le
    /// JSON body `{"name":"<name>","arguments":<args>}`, échappe les `"`
    /// internes, et strippe les quotes externes du résultat (heaven.eval
    /// retourne `"<result>"`). Session 46, B3.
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

        var body = res;
        if (body.len >= 2 and body[0] == '"' and body[body.len - 1] == '"') {
            body = body[1 .. body.len - 1];
        }
        return try self.allocator.dupe(u8, body);
    }

    /// Charge (ou récupère du cache) le JSON du registre 16 tools.
    /// `heaven.eval("(TR.registry_to_json 0)")` retourne la string quotée
    /// `"{"tools":[...]}"` — on strippe les quotes externes. Les quotes
    /// internes sont bruts (pas échappés) et sont corrects pour JSON.
    fn loadRegistryJson(self: *McpServer) ![]const u8 {
        if (self.registry_json_cache) |c| return c;
        var h = self.heaven.?;
        const raw = h.eval("(TR.registry_to_json 0)") catch {
            const empty = try self.allocator.dupe(u8, "{\"tools\":[]}");
            self.registry_json_cache = empty;
            return empty;
        };
        defer self.allocator.free(raw);
        var body = raw;
        if (body.len >= 2 and body[0] == '"' and body[body.len - 1] == '"') {
            body = body[1 .. body.len - 1];
        }
        const owned = try self.allocator.dupe(u8, body);
        self.registry_json_cache = owned;
        return owned;
    }

    fn formatToolsList(self: *McpServer, id: ?std.json.Value) ![]const u8 {
        self.ensureHeaven();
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
        const schema = schema_value orelse return try self.allocator.dupe(u8, "tool schema is missing");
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
        self.ensureHeaven();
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

const mcp_max_frame_bytes: usize = 1024 * 1024;

/// Retains incomplete NDJSON bytes across reads. Complete frames are passed
/// as borrowed slices before compaction, avoiding one allocation per frame.
/// The append can transiently exceed the limit by at most one 64 KiB read.
const McpFrameBuffer = struct {
    pending: std.ArrayListUnmanaged(u8) = .empty,

    fn deinit(self: *McpFrameBuffer, allocator: Allocator) void {
        self.pending.deinit(allocator);
    }

    fn feed(
        self: *McpFrameBuffer,
        allocator: Allocator,
        bytes: []const u8,
        context: anytype,
        comptime process: anytype,
    ) !void {
        try self.pending.appendSlice(allocator, bytes);
        var consumed: usize = 0;
        while (std.mem.indexOfScalar(u8, self.pending.items[consumed..], '\n')) |end| {
            if (end > mcp_max_frame_bytes) return error.FrameTooLarge;
            try process(context, std.mem.trim(u8, self.pending.items[consumed .. consumed + end], " \t\r"));
            consumed += end + 1;
        }
        if (consumed > 0) {
            const remaining = self.pending.items.len - consumed;
            std.mem.copyForwards(u8, self.pending.items[0..remaining], self.pending.items[consumed..]);
            self.pending.items.len = remaining;
        }
        if (self.pending.items.len > mcp_max_frame_bytes) return error.FrameTooLarge;
    }

    fn finish(
        self: *McpFrameBuffer,
        context: anytype,
        comptime process: anytype,
    ) !void {
        if (self.pending.items.len > mcp_max_frame_bytes) return error.FrameTooLarge;
        if (self.pending.items.len > 0) {
            try process(context, std.mem.trim(u8, self.pending.items, " \t\r"));
            self.pending.clearRetainingCapacity();
        }
    }
};

fn writeAllWith(context: anytype, comptime write_fn: anytype, bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const written = try write_fn(context, bytes[offset..]);
        if (written == 0) return error.WriteZero;
        if (written > bytes.len - offset) return error.InvalidWriteCount;
        offset += written;
    }
}

fn writeStdoutAll(bytes: []const u8) !void {
    const StdoutWriter = struct {
        fn write(_: void, remaining: []const u8) !usize {
            return platform.writeStdout(remaining);
        }
    };
    try writeAllWith({}, StdoutWriter.write, bytes);
}

fn processMcpFrame(server: *McpServer, line: []const u8) !void {
    try server.processLine(line);
}

const McpFrameTestCollector = struct {
    frames: std.ArrayListUnmanaged([]u8) = .empty,

    fn capture(self: *McpFrameTestCollector, line: []const u8) !void {
        try self.frames.append(std.testing.allocator, try std.testing.allocator.dupe(u8, line));
    }

    fn deinit(self: *McpFrameTestCollector) void {
        for (self.frames.items) |frame| std.testing.allocator.free(frame);
        self.frames.deinit(std.testing.allocator);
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
    server.ensureHeaven();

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


test "MCP tools/call rejects non-object params without trapping" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();

    const invalid_messages = [_][]const u8{
        \\{"jsonrpc":"2.0","id":1,"method":"tools/call","params":null}
        ,
        \\{"jsonrpc":"2.0","id":1,"method":"tools/call","params":"not-an-object"}
        ,
        \\{"jsonrpc":"2.0","id":1,"method":"tools/call","params":7}
        ,
        \\{"jsonrpc":"2.0","id":1,"method":"tools/call","params":[]}
        ,
        \\{"jsonrpc":"2.0","id":1,"method":"tools/call","params":true}
        ,
    };
    for (invalid_messages) |message| {
        try std.testing.expectError(error.InvalidJson, server.handleMessage(message));
    }
}


test "MCP unknown method error preserves the request id" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();

    const response = try server.handleMessage(
        \\{"jsonrpc":"2.0","id":"req-unknown-7","method":"unknown/method"}
    );
    defer std.testing.allocator.free(response);
    try std.testing.expectEqualStrings(
        "{\"jsonrpc\":\"2.0\",\"error\":{\"code\":-32601,\"message\":\"Method not found\"},\"id\":\"req-unknown-7\"}",
        response,
    );
}

test "MCP JSON-RPC requires version 2.0 and valid request id types" {
    var server = McpServer.init(std.testing.allocator);
    defer server.deinit();

    const invalid_messages = [_][]const u8{
        \\{"id":1,"method":"tools/list"}
        ,
        \\{"jsonrpc":"1.0","id":1,"method":"tools/list"}
        ,
        \\{"jsonrpc":"2.0","id":null,"method":"tools/list"}
        ,
        \\{"jsonrpc":"2.0","id":true,"method":"tools/list"}
        ,
        \\{"jsonrpc":"2.0","id":1.5,"method":"tools/list"}
        ,
        \\{"jsonrpc":"2.0","id":[],"method":"tools/list"}
        ,
        \\{"jsonrpc":"2.0","id":{},"method":"tools/list"}
        ,
    };
    for (invalid_messages) |message| {
        try std.testing.expectError(error.InvalidJson, server.handleMessage(message));
    }

    const notification = try server.handleMessage(
        \\{"jsonrpc":"2.0","method":"notifications/initialized"}
    );
    try std.testing.expectEqualStrings("", notification);

    try std.testing.expectError(
        error.InvalidJson,
        server.handleMessage(
            \\{"jsonrpc":"2.0","id":9,"method":"notifications/initialized"}
        ),
    );
}

test "MCP JSON-RPC response preserves escaped string request id" {
    const allocator = std.testing.allocator;
    var server = McpServer.init(allocator);
    defer server.deinit();

    const response = try server.formatResponse(.{ .string = "req\"7" }, "{}");
    defer allocator.free(response);
    try std.testing.expectEqualStrings(
        "{\"jsonrpc\":\"2.0\",\"result\":{},\"id\":\"req\\\"7\"}",
        response,
    );
}
test "MCP JSON-RPC response preserves numeric request id" {
    const allocator = std.testing.allocator;
    var server = McpServer.init(allocator);
    defer server.deinit();

    const response = try server.formatResponse(.{ .integer = 42 }, "{}");
    defer allocator.free(response);
    try std.testing.expectEqualStrings(
        "{\"jsonrpc\":\"2.0\",\"result\":{},\"id\":42}",
        response,
    );
}

test "MCP NDJSON framing retains fragments and dispatches frames in order" {
    var frames = McpFrameBuffer{};
    defer frames.deinit(std.testing.allocator);
    var captured = McpFrameTestCollector{};
    defer captured.deinit();

    try frames.feed(std.testing.allocator, "{\"json", &captured, McpFrameTestCollector.capture);
    try std.testing.expectEqual(@as(usize, 0), captured.frames.items.len);
    try frames.feed(std.testing.allocator, "rpc\":\"2.0\"}\n{\"id\":2}", &captured, McpFrameTestCollector.capture);
    try std.testing.expectEqual(@as(usize, 1), captured.frames.items.len);
    try frames.finish(&captured, McpFrameTestCollector.capture);

    try std.testing.expectEqual(@as(usize, 2), captured.frames.items.len);
    try std.testing.expectEqualStrings("{\"jsonrpc\":\"2.0\"}", captured.frames.items[0]);
    try std.testing.expectEqualStrings("{\"id\":2}", captured.frames.items[1]);
}

test "MCP NDJSON framing processes multiple frames from one read" {
    var frames = McpFrameBuffer{};
    defer frames.deinit(std.testing.allocator);
    var captured = McpFrameTestCollector{};
    defer captured.deinit();

    try frames.feed(std.testing.allocator, "{\"id\":1}\n{\"id\":2}\n", &captured, McpFrameTestCollector.capture);
    try frames.finish(&captured, McpFrameTestCollector.capture);

    try std.testing.expectEqual(@as(usize, 2), captured.frames.items.len);
    try std.testing.expectEqualStrings("{\"id\":1}", captured.frames.items[0]);
    try std.testing.expectEqualStrings("{\"id\":2}", captured.frames.items[1]);
}

test "MCP NDJSON framing rejects an oversized incomplete frame" {
    var frames = McpFrameBuffer{};
    defer frames.deinit(std.testing.allocator);
    const oversized = try std.testing.allocator.alloc(u8, mcp_max_frame_bytes + 1);
    defer std.testing.allocator.free(oversized);
    @memset(oversized, 'x');
    var captured = McpFrameTestCollector{};
    defer captured.deinit();

    try std.testing.expectError(
        error.FrameTooLarge,
        frames.feed(std.testing.allocator, oversized, &captured, McpFrameTestCollector.capture),
    );
}


test "MCP NDJSON framing rejects an oversized complete frame" {
    var frames = McpFrameBuffer{};
    defer frames.deinit(std.testing.allocator);
    const oversized = try std.testing.allocator.alloc(u8, mcp_max_frame_bytes + 2);
    defer std.testing.allocator.free(oversized);
    @memset(oversized, 'x');
    oversized[oversized.len - 1] = '\n';
    var captured = McpFrameTestCollector{};
    defer captured.deinit();

    try std.testing.expectError(
        error.FrameTooLarge,
        frames.feed(std.testing.allocator, oversized, &captured, McpFrameTestCollector.capture),
    );
    try std.testing.expectEqual(@as(usize, 0), captured.frames.items.len);
}

test "MCP stdout writer retries short writes until the full frame is sent" {
    const ShortWriter = struct {
        bytes: std.ArrayListUnmanaged(u8) = .empty,
        max_chunk: usize,

        fn write(self: *@This(), remaining: []const u8) !usize {
            const count = @min(remaining.len, self.max_chunk);
            try self.bytes.appendSlice(std.testing.allocator, remaining[0..count]);
            return count;
        }
    };

    var writer = ShortWriter{ .max_chunk = 3 };
    defer writer.bytes.deinit(std.testing.allocator);
    try writeAllWith(&writer, ShortWriter.write, "abcdefgh");
    try std.testing.expectEqualStrings("abcdefgh", writer.bytes.items);
}

test "MCP stdout writer rejects an impossible write count" {
    const InvalidWriter = struct {
        fn write(_: void, remaining: []const u8) !usize {
            return remaining.len + 1;
        }
    };
    try std.testing.expectError(
        error.InvalidWriteCount,
        writeAllWith({}, InvalidWriter.write, "response"),
    );
}

test "MCP stdout writer rejects a zero-length write to avoid a silent truncated frame" {
    const ZeroWriter = struct {
        fn write(_: void, _: []const u8) !usize {
            return 0;
        }
    };
    try std.testing.expectError(error.WriteZero, writeAllWith({}, ZeroWriter.write, "response"));
}

test "MCP JSON-RPC notifications without ids produce no response" {
    const allocator = std.testing.allocator;
    var server = McpServer.init(allocator);
    defer server.deinit();

    const response = try server.handleMessage(
        "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/cancelled\"}",
    );
    try std.testing.expectEqualStrings("", response);
}
