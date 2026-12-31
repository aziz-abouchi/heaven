const std = @import("std");
const expr = @import("expr");
const engine_expr = @import("engine_expr");
const platform = @import("platform");
const mir = @import("mir");

const Store = expr.Store;
const MirFunction = mir.MirFunction;
const Reg = mir.Reg;

fn envFlagEnabled(value: ?[]const u8) bool {
    const raw = value orelse return false;
    return raw.len > 0 and !std.mem.eql(u8, raw, "0");
}

test "MIR strict SSA validation is opt-in" {
    try std.testing.expect(!envFlagEnabled(null));
    try std.testing.expect(!envFlagEnabled(""));
    try std.testing.expect(!envFlagEnabled("0"));
    try std.testing.expect(envFlagEnabled("1"));
    try std.testing.expect(envFlagEnabled("true"));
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

    const skip_std_env = try platform.getenvOwned(alloc, "HEAVEN_NO_STD_FNS");
    defer if (skip_std_env) |value| alloc.free(value);
    const skip_std = envFlagEnabled(skip_std_env);

    // Le root doit etre identifie avant compileExpr pour que les closures
    // et trampolines soient leves dans le bon MIR.
    mf.is_root = true;

    const entry = try mf.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(alloc);
    defer locals.deinit();

    var cur_entry = entry;
    const result = try mf.compileExpr(store, body, &cur_entry, locals);

    if (mf.blocks.items[cur_entry].terminator == .fallthrough) {
        mf.blocks.items[cur_entry].terminator = .{ .ret = result };
    }

    // Meme avec HEAVEN_NO_STD_FNS, les closures de la racine doivent
    // etre integrees au graphe MIR.
    try mf.flushLifted();

    if (!skip_std) {
        try mf.precompileReachableUserFns();
    }

    // Les SCC sont fusionnees apres la construction du graphe atteignable.
    const scc_fusion_env = try platform.getenvOwned(alloc, "HEAVEN_SCC_FUSION");
    defer if (scc_fusion_env) |value| alloc.free(value);
    const scc_infos = if (mir.sccFusionEnabledFromEnv(scc_fusion_env))
        try mf.fuseTailSCCs(mf.allocator)
    else
        &.{};
    defer {
        for (scc_infos) |info| mf.allocator.free(info.members);
        mf.allocator.free(scc_infos);
    }

    // No backend or MIR interpreter may assign an implicit zero result to
    // an unterminated block. Validate the root and every lifted function
    // after all CFG-rewriting passes have completed.
    try mir.mir_validate.validate(&mf);
    try mf.validateTypedSsaMetadata();
    var fn_it = mf.fn_defs.iterator();
    while (fn_it.next()) |entry| {
        try mir.mir_validate.validate(&entry.value_ptr.fn_mir);
        try entry.value_ptr.fn_mir.validateTypedSsaMetadata();
    }

    // V1 dominance/use-def validation is deliberately opt-in until the full
    // compiler corpus has been audited for unreachable blocks and legacy CFGs.
    // Parameter registers come from FnDef's canonical lowering metadata; never
    // infer them from undefined registers. The root expression has no formals.
    const validate_ssa_env = try platform.getenvOwned(alloc, "HEAVEN_VALIDATE_MIR_SSA");
    defer if (validate_ssa_env) |value| alloc.free(value);
    if (envFlagEnabled(validate_ssa_env)) {
        try mir.mir_validate.validateSsa(&mf, &.{});
        fn_it = mf.fn_defs.iterator();
        while (fn_it.next()) |entry| {
            try mir.mir_validate.validateSsa(
                &entry.value_ptr.fn_mir,
                entry.value_ptr.param_regs,
            );
        }
    }

    return mf;
}
