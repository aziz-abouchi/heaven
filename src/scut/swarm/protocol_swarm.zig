const std = @import("std");

/// Types de tâches que le swarm peut résoudre
pub const TaskKind = enum(u8) {
    solve = 1, // Résoudre une équation
    simplify = 2, // Simplifier une expression
    prove = 3, // Prouver une égalité
    derive = 4, // Dériver
    integrate = 5, // Intégrer
    optimize = 6, // Choisir le meilleur algorithme
    fact_query = 7, // Chercher un fait Prolog
    custom = 255, // Tâche custom
};

pub const TaskStatus = enum(u8) {
    pending = 0,
    claimed = 1,
    solved = 2,
    failed = 3,
    timeout = 4,
};

/// Une tâche distribuée dans le swarm
pub const SwarmTask = struct {
    magic: u32 = 0x5441534B, // "TASK"
    id: u64, // ID unique
    kind: TaskKind,
    origin_port: u16, // Bob qui demande
    expr: [256]u8, // Expression à traiter
    expr_len: u16,
    status: TaskStatus,
    timestamp: i64,

    /// Checked constructor for wire-safe use. The legacy init remains for
    /// source compatibility, but callers must not use it for network input.
    pub fn initChecked(kind: TaskKind, origin: u16, expression: []const u8) error{ExpressionTooLong}!SwarmTask {
        if (expression.len > 256) return error.ExpressionTooLong;
        return init(kind, origin, expression);
    }

    pub fn init(kind: TaskKind, origin: u16, expression: []const u8) SwarmTask {
        var task = SwarmTask{
            .id = std.crypto.random.int(u64),
            .kind = kind,
            .origin_port = origin,
            .expr = undefined,
            .expr_len = @intCast(@min(expression.len, 256)),
            .status = .pending,
            .timestamp = std.time.timestamp(),
        };
        @memcpy(task.expr[0..task.expr_len], expression[0..task.expr_len]);
        return task;
    }

    pub fn getExpr(self: *const SwarmTask) []const u8 {
        return self.expr[0..self.expr_len];
    }
};

/// Résultat renvoyé par un Bob qui a résolu
pub const SwarmResult = struct {
    magic: u32 = 0x52455355, // "RESU"
    task_id: u64, // Réfère au SwarmTask.id
    solver_port: u16, // Bob qui a résolu
    result: [256]u8,
    result_len: u16,
    confidence: f32, // 0.0 à 1.0
    status: TaskStatus,

    /// Checked constructor for wire-safe use; rejects rather than truncates.
    pub fn initChecked(task_id: u64, solver: u16, res: []const u8, confidence: f32) error{ResultTooLong, InvalidConfidence}!SwarmResult {
        if (res.len > 256) return error.ResultTooLong;
        if (!(confidence >= 0.0 and confidence <= 1.0)) return error.InvalidConfidence;
        return init(task_id, solver, res, confidence);
    }

    pub fn init(task_id: u64, solver: u16, res: []const u8, confidence: f32) SwarmResult {
        var r = SwarmResult{
            .task_id = task_id,
            .solver_port = solver,
            .result = undefined,
            .result_len = @intCast(@min(res.len, 256)),
            .confidence = confidence,
            .status = .solved,
        };
        @memcpy(r.result[0..r.result_len], res[0..r.result_len]);
        return r;
    }

    pub fn getResult(self: *const SwarmResult) []const u8 {
        return self.result[0..self.result_len];
    }
};

/// Packet swarm pour le transport UDP
pub const SwarmPacket = struct {
    magic: u32 = 0x5357524D, // "SWRM"
    kind: PacketKind,
    payload_len: u16,

    pub const PacketKind = enum(u8) {
        task_broadcast = 1, // Diffuser une tâche
        task_claim = 2, // "Je prends cette tâche"
        task_result = 3, // Résultat
        task_cancel = 4, // Annuler
        heartbeat = 5, // Heartbeat swarm
    };
};

pub const WsSwarmMessage = struct {
    type: []const u8, // "TASK" ou "RESULT"
    task_type: []const u8, // "solve", "simplify", "derive", "prove"
    msg_id: u64,
    origin_bob: u16,
    payload: []const u8,
};


// ─────────────────────────────────────────────────────────────────────────────
// Versioned Swarm wire codec. Never serialize the in-memory structs directly.
// Header: ASCII magic[4], version:u8, kind:u8, payload_len:u16 little-endian.
// Task payload: id:u64, task_kind:u8, origin_port:u16, expr_len:u16,
//               status:u8, timestamp:i64, expr[expr_len].
// Result payload: task_id:u64, solver_port:u16, result_len:u16,
//                 confidence_bits:u32, status:u8, result[result_len].
// ─────────────────────────────────────────────────────────────────────────────
pub const WireError = error{
    InvalidLength,
    InvalidMagic,
    UnsupportedVersion,
    UnexpectedKind,
    InvalidEnum,
    InvalidValue,
};

const wire_magic = "HWSM";
const wire_version: u8 = 1;
const wire_header_len: usize = 8;
const wire_task_kind: u8 = 1;
const wire_result_kind: u8 = 2;
const task_payload_fixed: usize = 22;
const result_payload_fixed: usize = 17;

fn writeWireHeader(out: []u8, kind: u8, payload_len: usize) void {
    @memcpy(out[0..4], wire_magic);
    out[4] = wire_version;
    out[5] = kind;
    std.mem.writeInt(u16, out[6..8], @intCast(payload_len), .little);
}

fn readWirePayload(bytes: []const u8, expected_kind: u8) WireError![]const u8 {
    if (bytes.len < wire_header_len) return error.InvalidLength;
    if (!std.mem.eql(u8, bytes[0..4], wire_magic)) return error.InvalidMagic;
    if (bytes[4] != wire_version) return error.UnsupportedVersion;
    if (bytes[5] != expected_kind) return error.UnexpectedKind;
    const payload_len = std.mem.readInt(u16, bytes[6..8], .little);
    if (@as(usize, payload_len) != bytes.len - wire_header_len) return error.InvalidLength;
    return bytes[wire_header_len..];
}

fn decodeTaskKind(raw: u8) WireError!TaskKind {
    return switch (raw) {
        1 => .solve,
        2 => .simplify,
        3 => .prove,
        4 => .derive,
        5 => .integrate,
        6 => .optimize,
        7 => .fact_query,
        255 => .custom,
        else => error.InvalidEnum,
    };
}

fn decodeTaskStatus(raw: u8) WireError!TaskStatus {
    return switch (raw) {
        0 => .pending,
        1 => .claimed,
        2 => .solved,
        3 => .failed,
        4 => .timeout,
        else => error.InvalidEnum,
    };
}

pub fn encodeTask(allocator: std.mem.Allocator, task: *const SwarmTask) ![]u8 {
    if (task.expr_len > task.expr.len) return error.InvalidLength;
    const payload_len = task_payload_fixed + @as(usize, task.expr_len);
    const out = try allocator.alloc(u8, wire_header_len + payload_len);
    errdefer allocator.free(out);
    writeWireHeader(out, wire_task_kind, payload_len);
    const p = out[wire_header_len..];
    std.mem.writeInt(u64, p[0..8], task.id, .little);
    p[8] = @intFromEnum(task.kind);
    std.mem.writeInt(u16, p[9..11], task.origin_port, .little);
    std.mem.writeInt(u16, p[11..13], task.expr_len, .little);
    p[13] = @intFromEnum(task.status);
    std.mem.writeInt(i64, p[14..22], task.timestamp, .little);
    @memcpy(p[22..], task.expr[0..task.expr_len]);
    return out;
}

pub fn decodeTask(bytes: []const u8) WireError!SwarmTask {
    const p = try readWirePayload(bytes, wire_task_kind);
    if (p.len < task_payload_fixed) return error.InvalidLength;
    const expr_len = std.mem.readInt(u16, p[11..13], .little);
    if (expr_len > 256 or p.len != task_payload_fixed + @as(usize, expr_len)) return error.InvalidLength;
    var task = SwarmTask{
        .id = std.mem.readInt(u64, p[0..8], .little),
        .kind = try decodeTaskKind(p[8]),
        .origin_port = std.mem.readInt(u16, p[9..11], .little),
        .expr = [_]u8{0} ** 256,
        .expr_len = expr_len,
        .status = try decodeTaskStatus(p[13]),
        .timestamp = std.mem.readInt(i64, p[14..22], .little),
    };
    @memcpy(task.expr[0..expr_len], p[22..]);
    return task;
}

pub fn encodeResult(allocator: std.mem.Allocator, result: *const SwarmResult) ![]u8 {
    if (result.result_len > result.result.len) return error.InvalidLength;
    if (!(result.confidence >= 0.0 and result.confidence <= 1.0)) return error.InvalidValue;
    const payload_len = result_payload_fixed + @as(usize, result.result_len);
    const out = try allocator.alloc(u8, wire_header_len + payload_len);
    errdefer allocator.free(out);
    writeWireHeader(out, wire_result_kind, payload_len);
    const p = out[wire_header_len..];
    std.mem.writeInt(u64, p[0..8], result.task_id, .little);
    std.mem.writeInt(u16, p[8..10], result.solver_port, .little);
    std.mem.writeInt(u16, p[10..12], result.result_len, .little);
    std.mem.writeInt(u32, p[12..16], @bitCast(result.confidence), .little);
    p[16] = @intFromEnum(result.status);
    @memcpy(p[17..], result.result[0..result.result_len]);
    return out;
}

pub fn decodeResult(bytes: []const u8) WireError!SwarmResult {
    const p = try readWirePayload(bytes, wire_result_kind);
    if (p.len < result_payload_fixed) return error.InvalidLength;
    const result_len = std.mem.readInt(u16, p[10..12], .little);
    if (result_len > 256 or p.len != result_payload_fixed + @as(usize, result_len)) return error.InvalidLength;
    const confidence: f32 = @bitCast(std.mem.readInt(u32, p[12..16], .little));
    if (!(confidence >= 0.0 and confidence <= 1.0)) return error.InvalidValue;
    var result = SwarmResult{
        .task_id = std.mem.readInt(u64, p[0..8], .little),
        .solver_port = std.mem.readInt(u16, p[8..10], .little),
        .result = [_]u8{0} ** 256,
        .result_len = result_len,
        .confidence = confidence,
        .status = try decodeTaskStatus(p[16]),
    };
    @memcpy(result.result[0..result_len], p[17..]);
    return result;
}

// Golden bytes fix the wire layout independently of host ABI and padding.
test "Swarm task codec has stable little-endian golden bytes" {
    const allocator = std.testing.allocator;
    var task = SwarmTask{
        .id = 0x0102030405060708,
        .kind = .derive,
        .origin_port = 0x1234,
        .expr = [_]u8{0} ** 256,
        .expr_len = 3,
        .status = .pending,
        .timestamp = 0x0102030405060708,
    };
    @memcpy(task.expr[0..3], "x+1");
    const encoded = try encodeTask(allocator, &task);
    defer allocator.free(encoded);
    const expected = [_]u8{
        'H', 'W', 'S', 'M', 1, 1, 25, 0,
        8, 7, 6, 5, 4, 3, 2, 1,
        4, 0x34, 0x12, 3, 0, 0,
        8, 7, 6, 5, 4, 3, 2, 1,
        'x', '+', '1',
    };
    try std.testing.expectEqualSlices(u8, &expected, encoded);
    const decoded = try decodeTask(encoded);
    try std.testing.expectEqual(task.id, decoded.id);
    try std.testing.expectEqual(task.kind, decoded.kind);
    try std.testing.expectEqual(task.origin_port, decoded.origin_port);
    try std.testing.expectEqualSlices(u8, task.getExpr(), decoded.getExpr());
    try std.testing.expectEqual(task.timestamp, decoded.timestamp);
}

test "Swarm result codec round trips and rejects invalid confidence" {
    const allocator = std.testing.allocator;
    var result = SwarmResult{
        .task_id = 42,
        .solver_port = 9001,
        .result = [_]u8{0} ** 256,
        .result_len = 2,
        .confidence = 0.75,
        .status = .solved,
    };
    @memcpy(result.result[0..2], "ok");
    const encoded = try encodeResult(allocator, &result);
    defer allocator.free(encoded);
    const decoded = try decodeResult(encoded);
    try std.testing.expectEqual(result.task_id, decoded.task_id);
    try std.testing.expectEqual(result.solver_port, decoded.solver_port);
    try std.testing.expectEqual(result.confidence, decoded.confidence);
    try std.testing.expectEqualSlices(u8, result.getResult(), decoded.getResult());

    var invalid = result;
    invalid.confidence = @bitCast(@as(u32, 0x7f800000));
    try std.testing.expectError(error.InvalidValue, encodeResult(allocator, &invalid));
}

test "Swarm task decoder rejects every truncated prefix and malformed fields" {
    const allocator = std.testing.allocator;
    const task = try SwarmTask.initChecked(.solve, 7000, "x+1");
    const encoded = try encodeTask(allocator, &task);
    defer allocator.free(encoded);

    for (0..encoded.len) |end| {
        try std.testing.expectError(error.InvalidLength, decodeTask(encoded[0..end]));
    }

    var bad = try allocator.dupe(u8, encoded);
    defer allocator.free(bad);
    bad[4] = 2;
    try std.testing.expectError(error.UnsupportedVersion, decodeTask(bad));
    @memcpy(bad[0..4], "NOPE");
    try std.testing.expectError(error.InvalidMagic, decodeTask(bad));
    @memcpy(bad[0..4], wire_magic);
    bad[4] = wire_version;
    bad[8 + 8] = 99;
    try std.testing.expectError(error.InvalidEnum, decodeTask(bad));
}

test "Swarm checked constructors reject silent truncation" {
    const long = [_]u8{'x'} ** 257;
    try std.testing.expectError(error.ExpressionTooLong, SwarmTask.initChecked(.solve, 1, &long));
    try std.testing.expectError(error.ResultTooLong, SwarmResult.initChecked(1, 1, &long, 0.5));
    try std.testing.expectError(error.InvalidConfidence, SwarmResult.initChecked(1, 1, "ok", 2.0));
}
