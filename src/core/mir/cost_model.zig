//! Modele de cout abstrait du MIR (R0, docs/spec/_resources_analysis.md §2).
//!
//! UNIQUE source de verite du cout : l'interpreteur MIR l'applique en comptant,
//! une analyse statique future devra utiliser exactement ces memes valeurs.
//!
//! Ressources suivies (unites abstraites, pas des nanosecondes) :
//!   T : instructions MIR executees (phis et terminateurs compris) ;
//!   A : mots de 8 octets demandes par `alloc` (cumul, jamais le pic) ;
//!   D : profondeur maximale de la pile de trames, racine comprise.
//!
//! Modele par defaut : « RAM unitaire », toute instruction coute 1.
//! Un `extern_call` coute 1 aussi, mais son vrai cout est INCONNU (la spec
//! exige un contrat declare par extern) : il est donc compte a part
//! (`externs`) pour que le rapport puisse le signaler.

const std = @import("std");
const types = @import("types.zig");

const Instr = types.Instr;

fn checkedAdd(a: u64, b: u64) error{Overflow}!u64 {
    return std.math.add(u64, a, b) catch return error.Overflow;
}

/// Cout temps d'une instruction (hors phis, comptes a l'entree de bloc).
pub fn instrT(inst: Instr) u64 {
    return switch (inst) {
        // jump/branch/ret ne figurent jamais dans `instrs` (cf. MIR_CONTRACT §2).
        .jump, .branch, .ret => 0,
        else => 1,
    };
}

/// Cout temps d'un terminateur de bloc.
pub const terminator_t: u64 = 1;

/// Cout temps d'un phi (evalue a l'entree du bloc).
pub const phi_t: u64 = 1;

/// Mots de 8 octets alloues par l'instruction (arrondi par exces, minimum 1
/// comme l'interpreteur qui alloue `max(size, 1)` octets).
pub fn instrA(inst: Instr) u64 {
    return switch (inst) {
        .alloc => |a| (@as(u64, @max(a.size, 1)) + 7) / 8,
        else => 0,
    };
}

pub fn isExtern(inst: Instr) bool {
    return inst == .extern_call;
}

pub const FnStats = struct {
    /// Nombre d'appels recus (la racine compte 1).
    calls: u64 = 0,
    t: u64 = 0,
    a: u64 = 0,
};

/// Compteurs d'une execution. La cle est l'adresse stable de la `MirFunction`
/// executee (`root` ou `&fn_defs[nom].fn_mir`).
pub const CostStats = struct {
    allocator: std.mem.Allocator,
    per_fn: std.AutoHashMap(*const anyopaque, FnStats),
    total_t: u64 = 0,
    total_a: u64 = 0,
    max_depth: usize = 0,
    externs: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) CostStats {
        return .{ .allocator = allocator, .per_fn = std.AutoHashMap(*const anyopaque, FnStats).init(allocator) };
    }

    pub fn deinit(self: *CostStats) void {
        self.per_fn.deinit();
    }

    fn slot(self: *CostStats, f: *const anyopaque) !*FnStats {
        const gop = try self.per_fn.getOrPut(f);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        return gop.value_ptr;
    }

    pub fn onInstr(self: *CostStats, f: *const anyopaque, inst: Instr) !void {
        const s = try self.slot(f);
        const t = instrT(inst);
        const a = instrA(inst);
        // Compute all values before publishing any counter: overflow must not
        // leave a partially updated measurement.
        const next_fn_t = try checkedAdd(s.t, t);
        const next_fn_a = try checkedAdd(s.a, a);
        const next_total_t = try checkedAdd(self.total_t, t);
        const next_total_a = try checkedAdd(self.total_a, a);
        const next_externs = if (isExtern(inst)) try checkedAdd(self.externs, 1) else self.externs;
        s.t = next_fn_t;
        s.a = next_fn_a;
        self.total_t = next_total_t;
        self.total_a = next_total_a;
        self.externs = next_externs;
    }

    pub fn onTerminator(self: *CostStats, f: *const anyopaque) !void {
        const s = try self.slot(f);
        const next_fn_t = try checkedAdd(s.t, terminator_t);
        const next_total_t = try checkedAdd(self.total_t, terminator_t);
        s.t = next_fn_t;
        self.total_t = next_total_t;
    }

    pub fn onPhis(self: *CostStats, f: *const anyopaque, n: usize) !void {
        const s = try self.slot(f);
        if (n > std.math.maxInt(u64)) return error.Overflow;
        const cost = std.math.mul(u64, phi_t, @intCast(n)) catch return error.Overflow;
        const next_fn_t = try checkedAdd(s.t, cost);
        const next_total_t = try checkedAdd(self.total_t, cost);
        s.t = next_fn_t;
        self.total_t = next_total_t;
    }

    pub fn onCall(self: *CostStats, f: *const anyopaque, depth: usize) !void {
        const s = try self.slot(f);
        const next_calls = try checkedAdd(s.calls, 1);
        s.calls = next_calls;
        if (depth > self.max_depth) self.max_depth = depth;
    }
};

test "modele : unitaire, alloc arrondi au mot, terminateurs hors instrs" {
    const add: Instr = .{ .add = .{ .dest = 2, .lhs = 0, .rhs = 1 } };
    try std.testing.expectEqual(@as(u64, 1), instrT(add));
    try std.testing.expectEqual(@as(u64, 0), instrA(add));
    try std.testing.expectEqual(@as(u64, 2), instrA(.{ .alloc = .{ .dest = 0, .size = 16 } }));
    try std.testing.expectEqual(@as(u64, 1), instrA(.{ .alloc = .{ .dest = 0, .size = 1 } }));
    try std.testing.expectEqual(@as(u64, 1), instrA(.{ .alloc = .{ .dest = 0, .size = 0 } }));
    try std.testing.expectEqual(@as(u64, 0), instrT(.{ .ret = .{ .value = 0 } }));
    try std.testing.expect(isExtern(.{ .extern_call = .{ .dest = 0, .name = 0, .args = &.{} } }));
}

test "stats : cumul par fonction et profondeur maximale" {
    var cs = CostStats.init(std.testing.allocator);
    defer cs.deinit();
    var k1: u8 = 0;
    var k2: u8 = 0;
    try cs.onCall(&k1, 1);
    try cs.onInstr(&k1, .{ .alloc = .{ .dest = 0, .size = 24 } });
    try cs.onCall(&k2, 2);
    try cs.onInstr(&k2, .{ .const_int = .{ .dest = 0, .value = 1 } });
    try cs.onTerminator(&k2);
    try cs.onPhis(&k2, 2);
    try std.testing.expectEqual(@as(u64, 5), cs.total_t);
    try std.testing.expectEqual(@as(u64, 3), cs.total_a);
    try std.testing.expectEqual(@as(usize, 2), cs.max_depth);
    try std.testing.expectEqual(@as(u64, 4), cs.per_fn.get(&k2).?.t);
}


test "stats reject counter overflow atomically" {
    var cs = CostStats.init(std.testing.allocator);
    defer cs.deinit();
    var key: u8 = 0;
    try cs.onCall(&key, 1);
    const stats = cs.per_fn.getPtr(&key).?;
    stats.t = std.math.maxInt(u64);
    cs.total_t = std.math.maxInt(u64);

    try std.testing.expectError(error.Overflow, cs.onInstr(&key, .{ .const_int = .{ .dest = 0, .value = 1 } }));
    try std.testing.expectEqual(std.math.maxInt(u64), stats.t);
    try std.testing.expectEqual(std.math.maxInt(u64), cs.total_t);
    try std.testing.expectEqual(@as(u64, 0), stats.a);
    try std.testing.expectEqual(@as(u64, 0), cs.total_a);
    try std.testing.expectError(error.Overflow, cs.onCall(&key, 2));
    try std.testing.expectEqual(@as(u64, 1), stats.calls);
    try std.testing.expectEqual(@as(usize, 1), cs.max_depth);

    // Phi and terminator costs must reject overflow without partial writes.
    stats.t = std.math.maxInt(u64);
    cs.total_t = std.math.maxInt(u64);
    try std.testing.expectError(error.Overflow, cs.onPhis(&key, 1));
    try std.testing.expectEqual(std.math.maxInt(u64), stats.t);
    try std.testing.expectEqual(std.math.maxInt(u64), cs.total_t);
    try std.testing.expectError(error.Overflow, cs.onTerminator(&key));
    try std.testing.expectEqual(std.math.maxInt(u64), stats.t);
    try std.testing.expectEqual(std.math.maxInt(u64), cs.total_t);

    // The extern counter is part of the same atomic measurement.
    stats.t = 0;
    cs.total_t = 0;
    cs.externs = std.math.maxInt(u64);
    try std.testing.expectError(
        error.Overflow,
        cs.onInstr(&key, .{ .extern_call = .{ .dest = 0, .name = 0, .args = &.{} } }),
    );
    try std.testing.expectEqual(@as(u64, 0), stats.t);
    try std.testing.expectEqual(std.math.maxInt(u64), cs.externs);
}
