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
    mf.is_root = true;
    // Precompiler les fonctions utilisateur (fn name(args) = body)
    // en fn_defs MIR. Necessaire pour resoudre les call_user (et
    // passer checkCallUsers a l'emission).
    // Spike 2026-10-30 : HEAVEN_NO_STD_FNS=1 skip les std fns (test pipeline).
    const skip_std = if (platform.getenv("HEAVEN_NO_STD_FNS")) |v|
        v.len > 0 and !std.mem.eql(u8, v, "0")
    else
        false;
    if (!skip_std) try mf.precompileUserFns();
    // HEAVEN_SCC_FUSION: opt-in gate, default off.
    // Historique : ce gate citait une « broken wrapper ABI » (claim #5
    // Update 3). Update 5 RETRACTE ce diagnostic : l'ABI wrapper/corps
    // etait coherente ; le bug reel etait le shallow-copy de
    // cloneFunction, corrige en 464a344.
    // Etat 2026-11-17 : niveaux 1/2/3a/3b PROUVES — even(2_000_000) == 1
    // en binaire natif QBE (suite 457/458, seul skip = lower_test range).
    // Le gate reste OFF par prudence : la bascule par defaut est une
    // decision separee, pas un effet de bord de ce commentaire.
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
    // Une closure comme resultat FINAL n'est pas une valeur imprimable (on afficherait une
    // adresse) : rejet explicite, jamais de valeur inventee.
    for (mf.clos_vals.items) |cv| if (cv == result) return error.UnsupportedExpr;
    // bloc ACTIF (cur_entry) : apres un `if` racine, la valeur sort du bloc de fusion.
    if (mf.blocks.items[cur_entry].terminator == .fallthrough) {
        mf.blocks.items[cur_entry].terminator = .{ .ret = result };
    }
    try mf.flushLifted();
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
