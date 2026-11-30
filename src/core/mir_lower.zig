const std = @import("std");
const expr = @import("expr");
const engine_expr = @import("engine_expr");
const platform = @import("platform");
const mir = @import("mir");

const Store = expr.Store;
const MirFunction = mir.MirFunction;
const Reg = mir.Reg;

pub fn isSkippable(line: []const u8) bool {
    const t = std.mem.trim(u8, line, " \t\r");
    if (t.len == 0) return true;
    if (t[0] == '#') return true;
    if (std.mem.startsWith(u8, t, ";;")) return true;
    if (std.mem.startsWith(u8, t, "--")) return true;
    if (std.mem.startsWith(u8, t, "//")) return true;
    return false;
}

/// Point d'entree unique de lowering d'une expression racine vers MIR
/// (partage entre compilation QBE, WebAssembly et futur interpreteur MIR).
pub fn compileRoot(
    alloc: std.mem.Allocator,
    store: *Store,
    engine: *engine_expr.Engine,
    body: expr.Id,
) !MirFunction {
    var mf = MirFunction.initWithStore(alloc, store);
    errdefer mf.deinit();
    mf.engine = engine;

    const skip_std = if (platform.getenv("HEAVEN_NO_STD_FNS")) |v|
        v.len > 0 and !std.mem.eql(u8, v, "0")
    else
        false;
    if (!skip_std) try mf.precompileUserFns();

    // HEAVEN_SCC_FUSION: opt-in gate, default off.
    const scc_infos = if (mir.sccFusionEnabledFromEnv(
        platform.getenv("HEAVEN_SCC_FUSION"),
    ))
        try mf.fuseTailSCCs(mf.allocator)
    else
        &.{};
    defer {
        for (scc_infos) |info| mf.allocator.free(info.members);
        mf.allocator.free(scc_infos);
    }

    const entry = try mf.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(alloc);
    defer locals.deinit();
    var cur_entry = entry;
    const result = try mf.compileExpr(store, body, &cur_entry, locals);
    // Bloc actif (cur_entry) : apres un `if` racine, la valeur sort du bloc de fusion.
    if (mf.blocks.items[cur_entry].terminator == .fallthrough) {
        mf.blocks.items[cur_entry].terminator = .{ .ret = result };
    }
    return mf;
}
