//! Lowering racine partagee : AST -> MirFunction, pour tous les moteurs.
//!
//! Avant : `compileRoot` etait duplique dans qbe_cmd.zig et wasm_cmd.zig
//! (plan Leibniz-MIR, decision 1, etape 1). Une seule copie = un seul MIR.

const std = @import("std");
const platform = @import("platform");
const expr = @import("expr");
const engine_expr = @import("engine_expr");
const mir = @import("mir");

const Store = expr.Store;
const MirFunction = mir.MirFunction;
const Reg = mir.Reg;

/// Compile une expression unique en MirFunction.
/// Pattern identique a compileRoot() dans test_mir_qbe.zig.
/// Source unique de la lowering racine (compile-qbe, compile-wasm, run-mir).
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

    // Compiler d'abord la racine : elle determine les fonctions atteignables.
    mf.is_root = true;
    const entry = try mf.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(alloc);
    defer locals.deinit();

    var cur_entry = entry;
    const result = try mf.compileExpr(store, body, &cur_entry, locals);

    // Une closure comme resultat final n'est pas une valeur imprimable.
    for (mf.clos_vals.items) |cv| {
        if (cv == result) return error.UnsupportedExpr;
    }

    if (mf.blocks.items[cur_entry].terminator == .fallthrough) {
        mf.blocks.items[cur_entry].terminator = .{ .ret = result };
    }

    // Finaliser les fonctions levees avant de parcourir le graphe.
    try mf.flushLifted();

    // Ne compiler que les fonctions utilisateur atteignables depuis la racine.
    if (!skip_std) try mf.precompileReachableUserFns();

    // La fusion SCC intervient apres la construction du graphe atteignable.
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

    // M1: conservative block-local constant folding is opt-in until
    // differential campaigns and performance baselines justify broader use.
    const enable_const_fold = if (platform.getenv("HEAVEN_MIR_CONST_FOLD")) |value|
        value.len > 0 and !std.mem.eql(u8, value, "0")
    else
        false;
    if (enable_const_fold) {
        _ = try mir.constant_fold.optimize(&mf);
        var optimize_it = mf.fn_defs.iterator();
        while (optimize_it.next()) |entry_fn| {
            _ = try mir.constant_fold.optimize(&entry_fn.value_ptr.fn_mir);
        }
    }

    // Reject incomplete CFGs before any MIR consumer sees them.
    try mir.mir_validate.validate(&mf);
    try mf.validateTypedSsaMetadata();
    var fn_it = mf.fn_defs.iterator();
    while (fn_it.next()) |entry_fn| {
        try mir.mir_validate.validate(&entry_fn.value_ptr.fn_mir);
        try entry_fn.value_ptr.fn_mir.validateTypedSsaMetadata();
    }

    return mf;
}

pub fn isSkippable(line: []const u8) bool {
    const t = std.mem.trim(u8, line, " \t\r");
    if (t.len == 0) return true;
    if (t[0] == '#') return true;
    if (std.mem.startsWith(u8, t, ";;")) return true;
    if (std.mem.startsWith(u8, t, "--")) return true;
    if (std.mem.startsWith(u8, t, "//")) return true;
    return false;
}
