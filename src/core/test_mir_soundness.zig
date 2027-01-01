//! Tests unitaires de soundness du MIR, isolés de mir.zig.
//!
//! Raison de l'isolation : les 16 tests historiques dans mir.zig sont
//! endormis (aucun addTest ne les exécute) ET désynchronisés de l'API
//! actuelle (unlower, register, signatures). Les réveiller est une
//! tâche dédiée ; ce fichier n'expose que les tests soundness.
//!
//! Champ accédé : MirFunction.fn_defs est un champ de struct pub ;
//! accessible depuis ce fichier sans modification de mir.zig.

const std = @import("std");
const expr = @import("expr");
const engine_expr = @import("engine_expr");
const mir = @import("mir");
const mir_lower = @import("mir_lower");


fn addReachabilityFn(
    alloc: std.mem.Allocator,
    store: *expr.Store,
    engine: *engine_expr.Engine,
    name: []const u8,
    body: expr.Id,
) !void {
    const key_sym = try store.interner.intern(name);
    const key = store.interner.resolve(key_sym);
    var fd = engine_expr.FunctionDef{
        .clauses = undefined,
        .num_clauses = 0,
    };
    try fd.addClause(&.{}, body, null);
    try engine.fns.put(alloc, key, fd);
}

test "precompileUserFns — clause gardée exclue de fn_defs (soundness)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    // ── Cas témoin : clause NON gardée → doit entrer dans fn_defs ──
    {
        const pat = try store.sym("n");
        const body = try store.int(1);
        const key_sym = try store.interner.intern("f_unguarded");
        const key = store.interner.resolve(key_sym);
        var fd = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
        try fd.addClause(&.{pat}, body, null);
        try engine.fns.put(alloc, key, fd);

        var mf = mir.MirFunction.initWithStore(alloc, &store);
        defer mf.deinit();
        mf.engine = &engine;

        try mf.precompileUserFns();

        const name_sym = store.interner.lookup("f_unguarded").?;
        try std.testing.expect(mf.fn_defs.contains(name_sym));
    }

    // ── Clause GARDÉE avec paramètre : précompilée via desugarClauses ──
    {
        const pat = try store.sym("n");
        const body = try store.int(2);
        const guard = try store.boolean(true);
        const key_sym = try store.interner.intern("f_guarded");
        const key = store.interner.resolve(key_sym);
        var fd = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
        try fd.addClause(&.{pat}, body, null);
        fd.setLastGuard(guard);
        try engine.fns.put(alloc, key, fd);

        var mf = mir.MirFunction.initWithStore(alloc, &store);
        defer mf.deinit();
        mf.engine = &engine;

        try mf.precompileUserFns();

        const name_sym = store.interner.lookup("f_guarded").?;
        try std.testing.expect(mf.fn_defs.contains(name_sym));
        // Le blocage conditionnel est réellement présent dans le MIR :
        // la garde ne sert pas uniquement à autoriser l'éligibilité.
        const compiled = mf.fn_defs.get(name_sym).?;
        try std.testing.expect(compiled.fn_mir.blocks.items.len > 1);
    }
}


test "precompileUserFns — multi-clause sans clause generale compilee avec repli @abort" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    // f 0 = 0 ; f 1 = 1 : aucune clause generale. Pas de valeur par defaut
    // inventee : la chaine se termine par un @abort explicite (echec bruyant si
    // aucun motif ne correspond), ce qui permet de compiler les fonctions
    // exhaustives sans `_` (toks_rev, zlen...). Voir tests/diff/reject.sh.
    const key_sym = try store.interner.intern("f_multi");
    const key = store.interner.resolve(key_sym);
    var fd = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try fd.addClause(&.{try store.int(0)}, try store.int(0), null);
    try fd.addClause(&.{try store.int(1)}, try store.int(1), null);
    try engine.fns.put(alloc, key, fd);

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;
    try mf.precompileUserFns();

    try std.testing.expect(mf.fn_defs.contains(key_sym));
}

test "precompileUserFns — multi-clause entier + clause generale compilee" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    // f 0 = 1 ; f n = 2
    const key_sym = try store.interner.intern("f_eq");
    const key = store.interner.resolve(key_sym);
    var fd = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try fd.addClause(&.{try store.int(0)}, try store.int(1), null);
    try fd.addClause(&.{try store.sym("n")}, try store.int(2), null);
    try engine.fns.put(alloc, key, fd);

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;
    try mf.precompileUserFns();

    try std.testing.expect(mf.fn_defs.contains(key_sym));
}

test "precompileUserFns — motif constructeur present dans fn_defs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    // Enregistrer Box comme constructeur ADT unaire.
    const ctor_sym = try store.interner.intern("Box");
    const ctor_name = store.interner.resolve(ctor_sym);
    const ctor_def = engine_expr.FunctionDef{
        .clauses = undefined,
        .num_clauses = 0,
        .ctor_arity = 1,
        .ctor_tag = 0,
    };
    try engine.fns.put(alloc, ctor_name, ctor_def);

    // Motif Box x : application du constructeur à une variable.
    const ctor = try store.sym("Box");
    const variable = try store.sym("x");
    const ctor_pat = try store.apply(ctor, &.{variable});

    const key_sym = try store.interner.intern("f_pattern");
    const key = store.interner.resolve(key_sym);
    var fd = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try fd.addClause(&.{ctor_pat}, try store.int(1), null);
    try engine.fns.put(alloc, key, fd);

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;
    try mf.precompileUserFns();

    try std.testing.expect(mf.fn_defs.contains(key_sym));
}

test "precompileUserFns — profondeur des motifs bornee pendant l'analyse" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    // Constructeur unaire de test. Chaque couche ajoute exactement un niveau
    // de constructeur au motif.
    const ctor_sym = try store.interner.intern("Deep");
    const ctor_name = store.interner.resolve(ctor_sym);
    const ctor_def = engine_expr.FunctionDef{
        .clauses = undefined,
        .num_clauses = 0,
        .ctor_arity = 1,
        .ctor_tag = 0,
    };
    try engine.fns.put(alloc, ctor_name, ctor_def);

    const ctor = try store.sym("Deep");
    const leaf = try store.sym("x");

    var accepted = leaf;
    for (0..8) |_| accepted = try store.apply(ctor, &.{accepted});
    var accepted_def = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try accepted_def.addClause(&.{accepted}, try store.int(8), null);
    const accepted_sym = try store.interner.intern("f_depth_eight");
    try engine.fns.put(alloc, store.interner.resolve(accepted_sym), accepted_def);

    // Une profondeur hostile doit être rejetée par le sous-ensemble MIR sans
    // parcourir récursivement les milliers de nœuds du motif.
    var too_deep = leaf;
    for (0..4096) |_| too_deep = try store.apply(ctor, &.{too_deep});
    var rejected_def = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try rejected_def.addClause(&.{too_deep}, try store.int(9), null);
    const rejected_sym = try store.interner.intern("f_depth_hostile");
    try engine.fns.put(alloc, store.interner.resolve(rejected_sym), rejected_def);

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;
    try mf.precompileUserFns();

    try std.testing.expect(mf.fn_defs.contains(accepted_sym));
    try std.testing.expect(!mf.fn_defs.contains(rejected_sym));
}


test "precompileUserFns — multi-clause avec garde compilee (gardes + motifs combines)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    const key_sym = try store.interner.intern("f_multi_guarded");
    const key = store.interner.resolve(key_sym);

    var fd = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try fd.addClause(&.{try store.int(0)}, try store.int(10), null);
    fd.setLastGuard(try store.boolean(true));
    try fd.addClause(&.{try store.int(1)}, try store.int(20), null);
    try engine.fns.put(alloc, key, fd);

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;

    try mf.precompileUserFns();

    // desugarClauses combine motifs et garde (tests/diff/18, 24, sonde g1-g9) :
    // la fonction est precompilee, plus exclue.
    try std.testing.expect(mf.fn_defs.contains(key_sym));
}

test "evalFunction — gardes vraies et fausses (interpréteur)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    const arg = try store.int(7);

    // Garde vraie : la première clause doit gagner.
    const true_sym = try store.interner.intern("f_guard_true");
    const true_name = store.interner.resolve(true_sym);
    var true_fd = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try true_fd.addClause(&.{try store.sym("n")}, try store.int(10), null);
    true_fd.setLastGuard(try store.boolean(true));
    try true_fd.addClause(&.{try store.sym("n")}, try store.int(20), null);
    try engine.fns.put(alloc, true_name, true_fd);

    // Garde fausse : la deuxième clause doit être sélectionnée.
    const false_sym = try store.interner.intern("f_guard_false");
    const false_name = store.interner.resolve(false_sym);
    var false_fd = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try false_fd.addClause(&.{try store.sym("n")}, try store.int(10), null);
    false_fd.setLastGuard(try store.boolean(false));
    try false_fd.addClause(&.{try store.sym("n")}, try store.int(20), null);
    try engine.fns.put(alloc, false_name, false_fd);

    // Les fonctions gardées sont précompilées (garde combinée aux motifs).
    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;
    try mf.precompileUserFns();

    // Précompilation sans effet sur l'interpréteur : résultats inchangés.
    const true_result = try engine.evalFunction(env, true_name, &.{arg});
    const true_node = store.get(true_result);
    try std.testing.expectEqual(expr.Tag.lit, true_node.tag);
    try std.testing.expect(store.lits.items[true_node.aux].eql(.{ .int = 10 }));

    const false_result = try engine.evalFunction(env, false_name, &.{arg});
    const false_node = store.get(false_result);
    try std.testing.expectEqual(expr.Tag.lit, false_node.tag);
    try std.testing.expect(store.lits.items[false_node.aux].eql(.{ .int = 20 }));
}


fn runGuardedCall(
    alloc: std.mem.Allocator,
    store: *expr.Store,
    engine: *engine_expr.Engine,
    name: []const u8,
    arg_value: i64,
) !i64 {
    const f_id = try store.sym(name);

    var mf = mir.MirFunction.initWithStore(alloc, store);
    defer mf.deinit();
    mf.engine = engine;
    try mf.precompileUserFns();

    const entry = try mf.newBlock();
    var locals = std.AutoHashMap(u32, mir.Reg).init(alloc);
    defer locals.deinit();

    const root = try store.apply(f_id, &.{try store.int(arg_value)});
    var current = entry;
    const result = try mf.compileExpr(store, root, &current, locals);
    if (mf.blocks.items[current].terminator == .fallthrough) {
        mf.blocks.items[current].terminator = .{ .ret = result };
    }
    return try mf.run(.{});
}

test "MIR E1 — exécution des clauses avec garde dépendant du paramètre" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    const name = "f_mir_guard_threshold";
    const guard = try store.binop(
        ">",
        try store.sym("n"),
        try store.int(5),
    );

    var fd = engine_expr.FunctionDef{
        .clauses = undefined,
        .num_clauses = 0,
    };
    try fd.addClause(
        &.{try store.sym("n")},
        try store.int(10),
        null,
    );
    fd.setLastGuard(guard);
    try fd.addClause(
        &.{try store.sym("n")},
        try store.int(20),
        null,
    );
    try engine.fns.put(alloc, name, fd);

    try std.testing.expectEqual(
        @as(i64, 10),
        try runGuardedCall(alloc, &store, &engine, name, 7),
    );
    try std.testing.expectEqual(
        @as(i64, 20),
        try runGuardedCall(alloc, &store, &engine, name, 2),
    );
}


test "precompileReachableUserFns — chaîne transitive" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    try addReachabilityFn(alloc, &store, &engine, "reach_g", try store.int(42));
    try addReachabilityFn(
        alloc, &store, &engine, "reach_f",
        try store.call("reach_g", &.{}),
    );
    try store.setFunctionSignature("reach_f", &.{}, null);

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;

    const entry = try mf.newBlock();
    const dest = mf.newReg();
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .call_user = .{
            .dest = dest,
            .name = store.interner.lookup("reach_f").?,
            .args = try alloc.alloc(mir.Id, 0),
        },
    });
    mf.blocks.items[entry].terminator = .{ .ret = dest };

    try mf.precompileReachableUserFns();

    try std.testing.expect(mf.fn_defs.contains(store.interner.lookup("reach_f").?));
    try std.testing.expect(mf.fn_defs.contains(store.interner.lookup("reach_g").?));
    const reach_f_def = mf.fn_defs.get(store.interner.lookup("reach_f").?) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(mir.SignatureBindingStatus.attached, reach_f_def.signature.status);
}

test "precompileReachableUserFns — fonction morte exclue" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    try addReachabilityFn(alloc, &store, &engine, "live_f", try store.int(1));
    try addReachabilityFn(alloc, &store, &engine, "dead_h", try store.int(2));

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;

    const entry = try mf.newBlock();
    const dest = mf.newReg();
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .call_user = .{
            .dest = dest,
            .name = store.interner.lookup("live_f").?,
            .args = try alloc.alloc(mir.Id, 0),
        },
    });
    mf.blocks.items[entry].terminator = .{ .ret = dest };

    try mf.precompileReachableUserFns();

    try std.testing.expect(mf.fn_defs.contains(store.interner.lookup("live_f").?));
    try std.testing.expect(!mf.fn_defs.contains(store.interner.lookup("dead_h").?));
}

test "precompileReachableUserFns — cycle termine et compile les deux fonctions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    try addReachabilityFn(
        alloc, &store, &engine, "cycle_f",
        try store.call("cycle_g", &.{}),
    );
    try addReachabilityFn(
        alloc, &store, &engine, "cycle_g",
        try store.call("cycle_f", &.{}),
    );

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;

    const entry = try mf.newBlock();
    const dest = mf.newReg();
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .call_user = .{
            .dest = dest,
            .name = store.interner.lookup("cycle_f").?,
            .args = try alloc.alloc(mir.Id, 0),
        },
    });
    mf.blocks.items[entry].terminator = .{ .ret = dest };

    try mf.precompileReachableUserFns();

    try std.testing.expect(mf.fn_defs.contains(store.interner.lookup("cycle_f").?));
    try std.testing.expect(mf.fn_defs.contains(store.interner.lookup("cycle_g").?));
}


test "precompileReachableUserFns — fn_ref vers trampoline leve" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    try addReachabilityFn(
        alloc, &store, &engine, "closure_target", try store.int(42),
    );

    const target_sym = store.interner.lookup("closure_target").?;
    const lifted_sym = try store.interner.intern("__clo_closure_target");

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;

    // Simule le trampoline produit par ensureTrampoline :
    // il appelle la fonction cible avec zéro argument.
    var lifted = mir.MirFunction.init(alloc);
    lifted.store = &store;
    lifted.engine = &engine;

    const lifted_entry = try lifted.newBlock();
    const lifted_dest = lifted.newReg();

    try lifted.blocks.items[lifted_entry].instrs.append(alloc, .{
        .call_user = .{
            .dest = lifted_dest,
            .name = target_sym,
            .args = try alloc.alloc(@TypeOf(lifted_dest), 0),
        },
    });
    lifted.blocks.items[lifted_entry].terminator = .{ .ret = lifted_dest };

    const no_names = try alloc.alloc(@TypeOf(lifted_sym), 0);
    const no_regs = try alloc.alloc(@TypeOf(lifted_dest), 0);

    // Même transfert que flushLifted : pending -> fn_defs.
    try mf.pending.append(alloc, .{
        .sym = lifted_sym,
        .def = .{
            .fn_mir = lifted,
            .param_names = no_names,
            .param_regs = no_regs,
        },
    });

    // La racine ne connaît le trampoline que par fn_ref.
    const entry = try mf.newBlock();
    const dest = mf.newReg();

    try mf.blocks.items[entry].instrs.append(alloc, .{
        .fn_ref = .{
            .dest = dest,
            .name = lifted_sym,
        },
    });
    mf.blocks.items[entry].terminator = .{ .ret = dest };

    try mf.precompileReachableUserFns();

    // Le trampoline a été transféré et conservé.
    try std.testing.expect(mf.fn_defs.contains(lifted_sym));

    // Sa dépendance call_user a été découverte et compilée.
    try std.testing.expect(mf.fn_defs.contains(target_sym));
}


test "MIR — binding Env prioritaire sur fonction zero-argument homonyme" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    // La fonction homonyme retourne 10.
    try addReachabilityFn(alloc, &store, &engine, "shadowed", try store.int(10));

    // Mais Env lie le même symbole à la valeur 42.
    const name = try store.interner.intern("shadowed");
    const bound_value = try store.int(42);
    try env.put(name, bound_value);

    const root = try store.sym("shadowed");

    // Oracle AST : Engine.evaluate consulte Env avant les fonctions.
    const ast_result = try engine.eval(root);
    try std.testing.expectEqual(bound_value, ast_result);

    // La compilation et l'exécution MIR doivent conserver cette priorité.
    var mf = try mir_lower.compileRoot(alloc, &store, &engine, root);
    defer mf.deinit();

    const mir_result = try mf.run(.{ .env = env });
    try std.testing.expectEqual(@as(i64, 42), mir_result);
}


test "MIR — multi-clause zero-arity choisit la première clause sans garde" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    const name = "zero_multi";
    const key_sym = try store.interner.intern(name);
    const key = store.interner.resolve(key_sym);

    var fd = engine_expr.FunctionDef{
        .clauses = undefined,
        .num_clauses = 0,
    };

    // Première clause : gardée, elle ne doit pas être choisie
    // lors de l'évaluation du symbole nu.
    try fd.addClause(&.{}, try store.int(10), null);
    fd.setLastGuard(try store.boolean(true));

    // Première clause admissible.
    try fd.addClause(&.{}, try store.int(20), null);

    // Une clause admissible ultérieure ne doit pas prendre priorité.
    try fd.addClause(&.{}, try store.int(30), null);

    try engine.fns.put(alloc, key, fd);

    const root = try store.sym(name);

    // Oracle AST : première clause zéro-arity sans garde.
    const ast_result = try engine.eval(root);
    const ast_node = store.get(ast_result);
    try std.testing.expectEqual(expr.Tag.lit, ast_node.tag);
    try std.testing.expect(store.lits.items[ast_node.aux].eql(.{ .int = 20 }));

    // MIR doit sélectionner exactement la même clause.
    var mf = try mir_lower.compileRoot(alloc, &store, &engine, root);
    defer mf.deinit();

    const mir_result = try mf.run(.{ .env = env });
    try std.testing.expectEqual(@as(i64, 20), mir_result);

    // La fonction appelée doit bien avoir été précompilée.
    try std.testing.expect(mf.fn_defs.contains(key_sym));
}


test "MIR validator accepts a structurally valid single-block function" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const block = try mf.newBlock();
    const value = mf.newReg();
    try mf.blocks.items[block].instrs.append(alloc, .{
        .const_int = .{ .dest = value, .value = 42 },
    });
    mf.blocks.items[block].terminator = .{ .ret = value };

    try mir.mir_validate.validate(&mf);
}

test "MIR validator rejects an out-of-range CFG target" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    mf.blocks.items[entry].terminator = .{ .jump = 7 };

    try std.testing.expectError(error.InvalidBlock, mir.mir_validate.validate(&mf));
}

test "MIR validator rejects out-of-range register operands" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const dest = mf.newReg();
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .add = .{ .dest = dest, .lhs = 99, .rhs = 99 },
    });
    mf.blocks.items[entry].terminator = .{ .ret = dest };

    try std.testing.expectError(error.InvalidRegister, mir.mir_validate.validate(&mf));
}

test "MIR validator rejects duplicate instruction definitions" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const dest = mf.newReg();
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .const_int = .{ .dest = dest, .value = 1 },
    });
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .const_int = .{ .dest = dest, .value = 2 },
    });
    mf.blocks.items[entry].terminator = .{ .ret = dest };

    try std.testing.expectError(error.DuplicateDefinition, mir.mir_validate.validate(&mf));
}

test "MIR validator rejects phi inputs from non-predecessors" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const merge = try mf.newBlock();
    const unrelated = try mf.newBlock();
    const value = mf.newReg();

    mf.blocks.items[entry].terminator = .{ .jump = merge };
    mf.blocks.items[unrelated].terminator = .{ .ret = value };
    try mf.blocks.items[merge].instrs.append(alloc, .{
        .phi = .{
            .dest = mf.newReg(),
            .incoming = try alloc.dupe(mir.PhiEntry, &.{.{ .value = value, .block = unrelated }}),
        },
    });
    mf.blocks.items[merge].terminator = .{ .ret = value };

    try std.testing.expectError(error.PhiFromNonPredecessor, mir.mir_validate.validate(&mf));
}


test "MIR validator rejects unresolved fallthrough" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    _ = try mf.newBlock();
    try std.testing.expectError(error.UnresolvedFallthrough, mir.mir_validate.validate(&mf));
}

test "precompileUserFns attaches only matching declared signatures" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const env = try expr.Env.create(alloc);
    var engine = engine_expr.Engine.initTest(alloc, &store, env);

    const matching_name = try store.interner.intern("x");
    const matching_pattern = try store.sym("x");
    const matching_body = try store.int(1);
    var matching_def = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try matching_def.addClause(&.{matching_pattern}, matching_body, null);
    try engine.fns.put(alloc, "typed_matching", matching_def);
    const int_type = try store.sym("Int");
    const matching_signature_param = expr.FunctionParamSignature{
        .name = matching_name,
        .quantity = .one,
        .ty = int_type,
    };
    try store.setFunctionSignature("typed_matching", &.{matching_signature_param}, null);

    const wrong_signature_name = try store.interner.intern("y");
    const mismatch_pattern = try store.sym("x");
    const mismatch_body = try store.int(2);
    var mismatch_def = engine_expr.FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    try mismatch_def.addClause(&.{mismatch_pattern}, mismatch_body, null);
    try engine.fns.put(alloc, "typed_parameter_mismatch", mismatch_def);
    const mismatch_signature_param = expr.FunctionParamSignature{
        .name = wrong_signature_name,
        .quantity = .one,
        .ty = null,
    };
    try store.setFunctionSignature("typed_parameter_mismatch", &.{mismatch_signature_param}, null);

    const arity_body = try store.int(3);
    try addReachabilityFn(alloc, &store, &engine, "typed_arity_mismatch", arity_body);
    try store.setFunctionSignature("typed_arity_mismatch", &.{matching_signature_param}, null);

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    mf.engine = &engine;
    try mf.precompileUserFns();

    const matching = mf.fn_defs.get(store.interner.lookup("typed_matching").?) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(mir.SignatureBindingStatus.attached, matching.signature.status);
    const parameter_binding = matching.signatureParameter(&store, 0) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(usize, 0), parameter_binding.parameter_index);
    try std.testing.expectEqual(matching.param_regs[0], parameter_binding.reg);
    try std.testing.expectEqual(expr.Quantity.one, parameter_binding.quantity.?);
    try std.testing.expectEqual(int_type, parameter_binding.type_expr.?);
    try std.testing.expect(matching.signatureParameter(&store, 1) == null);

    const parameter_mismatch = mf.fn_defs.get(store.interner.lookup("typed_parameter_mismatch").?) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(mir.SignatureBindingStatus.parameter_mismatch, parameter_mismatch.signature.status);
    try std.testing.expect(parameter_mismatch.signatureParameter(&store, 0) == null);

    const arity_mismatch = mf.fn_defs.get(store.interner.lookup("typed_arity_mismatch").?) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(mir.SignatureBindingStatus.arity_mismatch, arity_mismatch.signature.status);
}


test "MIR SSA validator accepts a parameter used in entry and dominated blocks" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const exit = try mf.newBlock();
    const parameter = mf.newReg();
    const result = mf.newReg();
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .const_int = .{ .dest = result, .value = 1 },
    });
    mf.blocks.items[entry].terminator = .{ .jump = exit };
    mf.blocks.items[exit].terminator = .{ .ret = parameter };

    try mir.mir_validate.validateSsa(&mf, &.{parameter});
}

test "MIR SSA validator rejects a use before its local definition" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const lhs = mf.newReg();
    const result = mf.newReg();
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .add = .{ .dest = result, .lhs = lhs, .rhs = lhs },
    });
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .const_int = .{ .dest = lhs, .value = 2 },
    });
    mf.blocks.items[entry].terminator = .{ .ret = result };

    try std.testing.expectError(
        error.UseBeforeDefinition,
        mir.mir_validate.validateSsa(&mf, &.{}),
    );
}

test "MIR SSA validator rejects a definition that does not dominate a use" {
    const alloc = std.testing.allocator;
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const left = try mf.newBlock();
    const right = try mf.newBlock();
    const condition = mf.newReg();
    const value = mf.newReg();
    try mf.blocks.items[entry].instrs.append(alloc, .{
        .const_int = .{ .dest = condition, .value = 1 },
    });
    mf.blocks.items[entry].terminator = .{
        .branch = .{ .cond = condition, .then_block = left, .else_block = right },
    };
    try mf.blocks.items[left].instrs.append(alloc, .{
        .const_int = .{ .dest = value, .value = 42 },
    });
    mf.blocks.items[left].terminator = .{ .ret = value };
    mf.blocks.items[right].terminator = .{ .ret = value };

    try std.testing.expectError(
        error.DefinitionDoesNotDominateUse,
        mir.mir_validate.validateSsa(&mf, &.{}),
    );
}

test "MIR SSA validator accepts complete phi inputs on predecessor edges" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const left = try mf.newBlock();
    const right = try mf.newBlock();
    const merge = try mf.newBlock();
    const condition = mf.newReg();
    const left_value = mf.newReg();
    const right_value = mf.newReg();
    const merged = mf.newReg();

    try mf.blocks.items[entry].instrs.append(alloc, .{
        .const_int = .{ .dest = condition, .value = 1 },
    });
    mf.blocks.items[entry].terminator = .{
        .branch = .{ .cond = condition, .then_block = left, .else_block = right },
    };
    try mf.blocks.items[left].instrs.append(alloc, .{
        .const_int = .{ .dest = left_value, .value = 10 },
    });
    mf.blocks.items[left].terminator = .{ .jump = merge };
    try mf.blocks.items[right].instrs.append(alloc, .{
        .const_int = .{ .dest = right_value, .value = 20 },
    });
    mf.blocks.items[right].terminator = .{ .jump = merge };
    try mf.blocks.items[merge].instrs.append(alloc, .{
        .phi = .{
            .dest = merged,
            .incoming = try alloc.dupe(mir.PhiEntry, &.{
                .{ .value = left_value, .block = left },
                .{ .value = right_value, .block = right },
            }),
        },
    });
    mf.blocks.items[merge].terminator = .{ .ret = merged };

    try mir.mir_validate.validateSsa(&mf, &.{});
}

test "MIR SSA validator rejects a phi missing a predecessor input" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var mf = mir.MirFunction.init(alloc);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const left = try mf.newBlock();
    const right = try mf.newBlock();
    const merge = try mf.newBlock();
    const condition = mf.newReg();
    const left_value = mf.newReg();
    const merged = mf.newReg();

    try mf.blocks.items[entry].instrs.append(alloc, .{
        .const_int = .{ .dest = condition, .value = 1 },
    });
    mf.blocks.items[entry].terminator = .{
        .branch = .{ .cond = condition, .then_block = left, .else_block = right },
    };
    try mf.blocks.items[left].instrs.append(alloc, .{
        .const_int = .{ .dest = left_value, .value = 10 },
    });
    mf.blocks.items[left].terminator = .{ .jump = merge };
    mf.blocks.items[right].terminator = .{ .jump = merge };
    try mf.blocks.items[merge].instrs.append(alloc, .{
        .phi = .{
            .dest = merged,
            .incoming = try alloc.dupe(mir.PhiEntry, &.{
                .{ .value = left_value, .block = left },
            }),
        },
    });
    mf.blocks.items[merge].terminator = .{ .ret = merged };

    try std.testing.expectError(
        error.PhiMissingPredecessor,
        mir.mir_validate.validateSsa(&mf, &.{}),
    );
}


test "MIR compileWhile branches from the final block of a nested if condition" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const condition = try store.apply(
        try store.sym("if"),
        &.{ try store.boolean(true), try store.boolean(false), try store.boolean(true) },
    );
    const body = try store.int(0);
    const loop = try store.apply(try store.sym("while"), &.{ condition, body });

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    var locals = std.AutoHashMap(u32, mir.Reg).init(alloc);
    defer locals.deinit();

    const entry = try mf.newBlock();
    var current = entry;
    _ = try mf.compileExpr(&store, loop, &current, locals);

    // The nested if's merge block contains a phi. It must remain the source
    // of the while branch instead of being orphaned by overwriting cond_block.
    var found_phi_branch = false;
    for (mf.blocks.items) |block| {
        var has_phi = false;
        for (block.instrs.items) |instruction| {
            if (instruction == .phi) has_phi = true;
        }
        if (has_phi and block.terminator == .branch) found_phi_branch = true;
    }
    try std.testing.expect(found_phi_branch);
    try mir.mir_validate.validateSsa(&mf, &.{});
}


test "MIR compilePow preserves the final block of an if operand" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var store = expr.Store.init(alloc);
    const base = try store.apply(
        try store.sym("if"),
        &.{ try store.boolean(true), try store.int(3), try store.int(4) },
    );
    const exponent = try store.int(2);

    var mf = mir.MirFunction.initWithStore(alloc, &store);
    defer mf.deinit();
    var locals = std.AutoHashMap(u32, mir.Reg).init(alloc);
    defer locals.deinit();

    const entry = try mf.newBlock();
    var current = entry;
    const result = try mf.compilePow(&store, base, exponent, &current, locals);
    mf.blocks.items[current].terminator = .{ .ret = result };

    // The returned accumulator is the header phi. Its initial incoming edge
    // must originate at the final block produced by compiling the if operand,
    // not at the original entry block.
    try mir.mir_validate.validateSsa(&mf, &.{});
    var checked_result_phi = false;
    for (mf.blocks.items, 0..) |block, block_index| {
        for (block.instrs.items) |instruction| {
            if (instruction == .phi and instruction.phi.dest == result) {
                try std.testing.expectEqual(@as(usize, 2), instruction.phi.incoming.len);
                const initial_predecessor: usize = instruction.phi.incoming[0].block;
                try std.testing.expect(initial_predecessor < mf.blocks.items.len);
                try std.testing.expect(initial_predecessor != @as(usize, entry));
                switch (mf.blocks.items[initial_predecessor].terminator) {
                    .jump => |target| try std.testing.expectEqual(@as(usize, block_index), @as(usize, @intCast(target))),
                    else => return error.InvalidInitialPhiPredecessor,
                }
                checked_result_phi = true;
            }
        }
    }
    try std.testing.expect(checked_result_phi);
}
