const std = @import("std");
const expr_mod = @import("expr");
const engine_mod = @import("engine_expr");
const mir_mod = @import("../mir.zig");

const builtin = @import("builtin");
const platform = @import("platform");
const is_freestanding = builtin.target.os.tag == .freestanding;

inline fn debugPrint(comptime fmt: []const u8, args: anytype) void {
    if (comptime is_freestanding) return;
    platform.debug.print(fmt, args);
}

inline fn tracePrint(comptime fmt: []const u8, args: anytype) void {
    if (comptime is_freestanding) return;
    if (!platform.hasEnvVar("HEAVEN_DEBUG")) return;
    platform.debug.print(fmt, args);
}

const Sym = expr_mod.Sym;
const Store = expr_mod.Store;
const Id = mir_mod.Id;
const Reg = mir_mod.Reg;
const BlockId = mir_mod.BlockId;
const MirError = mir_mod.MirError;
const PhiEntry = mir_mod.PhiEntry;
const CaptureCtx = mir_mod.CaptureCtx;
const Instr = mir_mod.Instr;
const BasicBlock = mir_mod.BasicBlock;
const FnDef = mir_mod.FnDef;
const MirFunction = mir_mod.MirFunction;
const isBuiltinHeapCtor = mir_mod.isBuiltinHeapCtor;

/// Les constructeurs heap historiques sont reconnus par leur nom ;
/// les alias qualifiés utilisent la provenance conservée dans FunctionDef.
fn isHeapTaglessCtor(engine: anytype, name: []const u8) bool {
    if (isBuiltinHeapCtor(name)) return true;
    if (engine.fns.get(name)) |fd| return fd.ctor_heap_tagless;
    return false;
}

fn declaredSignatureBinding(
    store: *const Store,
    name_sym: Sym,
    parameter_names: []const Sym,
    names_are_lowered: bool,
) mir_mod.SignatureBinding {
    const index = store.functionSignatureIndex(name_sym) orelse return .{};
    const signature = store.functionSignatureAt(index) orelse {
        return .{ .signature_index = index, .status = .arity_mismatch };
    };
    if (signature.params.len != parameter_names.len) {
        return .{ .signature_index = index, .status = .arity_mismatch };
    }
    // Desugaring replaces source names with generated locals. In that case
    // positional correspondence is authoritative; otherwise verify identity.
    if (!names_are_lowered) {
        for (signature.params, parameter_names) |parameter, lowered_name| {
            if (parameter.name != lowered_name) {
                return .{ .signature_index = index, .status = .parameter_mismatch };
            }
        }
    }
    return .{ .signature_index = index, .status = .attached };
}

pub fn precompileUserFns(self: *MirFunction) !void {
    const engine = self.engine orelse return;
    const store = self.store orelse return;

    // Passe 1 : repertorier les noms de fonctions utilisateur
    // eligibles.
    var eligible: std.ArrayListUnmanaged([]const u8) = .{};
    defer eligible.deinit(self.allocator);

    var it_names = engine.fns.iterator();
    while (it_names.next()) |entry| {
        const name_str = entry.key_ptr.*;
        const fn_def_user = entry.value_ptr.*;

        if (fn_def_user.ctor_arity != null) continue;
        if (fn_def_user.num_clauses == 0) continue;
        const first_clause = fn_def_user.clauses[0];
        // Les fonctions multi-clauses passent par le désucrage commun.
        // Une clause unique gardée reste éligible sur le chemin direct :
        // needsDesugar l'abaisse avec sa garde, sans l'ignorer.
        if (fn_def_user.num_clauses > 1) {
            if (!self.multiClauseEligible(&fn_def_user)) continue;
            try eligible.append(self.allocator, name_str);
            continue;
        }

        const clause = first_clause;

        var all_syms = true;
        for (0..clause.num_patterns) |i| {
            const pat = store.get(clause.patterns[i]);
            if (pat.tag != .sym) {
                all_syms = false;
                break;
            }
        }
        if (!all_syms and !self.multiClauseEligible(&fn_def_user)) continue;

        try eligible.append(self.allocator, name_str);
    }

    // Passe 1 (suite) : pre-enregistrer les placeholders (fn_mir
    // vide, mais nom dans fn_defs). Indispensable pour que les
    // appels recursifs (fib appelle fib) soient resolus par
    // checkCallUsers a l'emission.
    for (eligible.items) |name_str| {
        const name_sym = store.interner.lookup(name_str) orelse continue;
        if (self.fn_defs.contains(name_sym)) continue;

        const fn_def_user = engine.fns.get(name_str) orelse continue;
        const clause = fn_def_user.clauses[0];

        var fn_mir = MirFunction.init(self.allocator);
        fn_mir.store = store;
        fn_mir.engine = engine;
        fn_mir.lift_root = self.lift_root orelse self;
        errdefer fn_mir.deinit();

        _ = try fn_mir.newBlock();
        const param_regs = try self.allocator.alloc(Reg, clause.num_patterns);
        errdefer self.allocator.free(param_regs);
        const param_names = try self.allocator.alloc(Sym, clause.num_patterns);
        errdefer self.allocator.free(param_names);

        var locals = std.AutoHashMap(u32, Reg).init(self.allocator);
        defer locals.deinit();

        for (0..clause.num_patterns) |i| {
            const pat_node = store.get(clause.patterns[i]);
            const param_sym = if (needsDesugar(store, &fn_def_user))
                try MirFunction.multiParamSym(store, i)
            else
                pat_node.payload;
            const reg = fn_mir.newReg();
            param_regs[i] = reg;
            param_names[i] = param_sym;
            try locals.put(param_sym, reg);
        }

        try self.fn_defs.put(name_sym, .{
            .fn_mir = fn_mir,
            .param_names = param_names,
            .param_regs = param_regs,
            .signature = declaredSignatureBinding(store, name_sym, param_names, needsDesugar(store, &fn_def_user)),
        });
        if (self.fn_defs.getPtr(name_sym)) |def| {
            try def.attachTypedSignatureParameters(store);
        }
    }

    // Passe 2 : compiler les corps. Tous les noms sont deja dans
    // fn_defs, donc les appels recursifs sont resolus.
    for (eligible.items) |name_str| {
        const name_sym = store.interner.lookup(name_str) orelse continue;
        const def = self.fn_defs.getPtr(name_sym) orelse continue;

        // Skip si deja compile (plus dun bloc = corps compile).
        if (def.fn_mir.blocks.items.len > 1) continue;

        const fn_def_user = engine.fns.get(name_str) orelse continue;
        const clause = fn_def_user.clauses[0];

        var locals = std.AutoHashMap(u32, Reg).init(self.allocator);
        defer locals.deinit();
        for (def.param_regs, 0..) |reg, i| {
            try locals.put(def.param_names[i], reg);
        }

        // Le corps est en forme frontend (tags legacy `.call`,
        // `.binary`, etc.). MIR attend du Core (`.apply`, `.lit`,
        // `.sym`). Note : `store.binop(op, a, b)` n'est PAS un
        // tag — c'est un helper qui construit
        // `apply(sym(op), [a, b])`. La conversion legacy → Core
        // se fait en amont via `lower`/`lowerRec` (expr.zig) et
        // le même pipeline que `parseLastExpr` (qbe_cmd/wasm_cmd).
        const lowered_body = (if (needsDesugar(store, &fn_def_user))
            self.desugarClauses(store, &fn_def_user)
        else
            store.lowerRec(clause.body)) catch |err| {
            if (err == error.OutOfMemory) return err;
            debugPrint(
                "[MIR precompile] lowerRec failed: {s}: {s}\\n",
                .{ name_str, @errorName(err) },
            );
            if (self.fn_defs.fetchRemove(name_sym)) |kv| {
                var v = kv.value;
                v.fn_mir.deinit();
                self.allocator.free(v.param_names);
                self.allocator.free(v.param_regs);
            }
            continue;
        };
        var blk_zero: BlockId = 0;
        const result = def.fn_mir.compileExpr(store, lowered_body, &blk_zero, locals) catch |err| {
            if (err == error.OutOfMemory) return err;
            debugPrint(
                "[MIR precompile] compileExpr failed: {s}: {s}\\n",
                .{ name_str, @errorName(err) },
            );
            // 2026-10-30 : skip propre (fetchRemove) au lieu de stub
            // (le stub cassait les phis MIR).
            if (self.fn_defs.fetchRemove(name_sym)) |kv| {
                var v = kv.value;
                v.fn_mir.deinit();
                self.allocator.free(v.param_names);
                self.allocator.free(v.param_regs);
            }
            continue;
        };
        // `ret` va sur le bloc ACTIF (blk_zero) : apres un `if` le corps se
        // termine dans le bloc de fusion, pas dans le bloc 0 (celui-ci finit
        // par cond_br). Poser le ret sur le bloc 0 laissait la fonction sans
        // retour : toute fonction dont le corps est un `if` renvoyait 0.
        if (def.fn_mir.blocks.items[blk_zero].terminator == .fallthrough) {
            def.fn_mir.blocks.items[blk_zero].terminator = .{ .ret = result };
        }
    }

    // Retrait transitif des fonctions orphelines : une fonction dont le
    // corps appelle (call_user) un nom absent de fn_defs ne peut pas etre
    // emise (checkCallUsers la rejette a juste titre, sans stub). Sans ce
    // retrait, UNE fonction non compilable du prelude (ex. sup_restart,
    // multi-clauses a constructeurs) fait echouer TOUT programme.
    // Le root, lui, reste verifie plus tard : un appel reel vers une
    // fonction retiree donne toujours UnsupportedCall (rejet explicite).
    try self.flushLifted();
    try self.pruneOrphanCallers();

    // G.34 fix : migrer str_pool des fn_defs vers root.
    // Pour chaque const_str dans chaque fn_def, on ajoute la
    // string à root.str_pool et on remap l'index. Ainsi mir_qbe
    // peut émettre les data $str_N sans préfixe par fn, et G.31
    // skip ne se déclenche plus (str_pool fn_def vidé).
    var mig_it = self.fn_defs.valueIterator();
    while (mig_it.next()) |def| {
        if (def.fn_mir.str_pool.items.len == 0) continue;
        for (def.fn_mir.blocks.items) |*blk| {
            for (blk.instrs.items) |*inst| {
                switch (inst.*) {
                    .const_str => {
                        const cs_ptr = &inst.*.const_str;
                        const str = def.fn_mir.str_pool.items[cs_ptr.sym];
                        const new_idx: u32 = @intCast(self.str_pool.items.len);
                        try self.str_pool.append(self.allocator, str);
                        cs_ptr.sym = new_idx;
                    },
                    else => {},
                }
            }
        }
        def.fn_mir.str_pool.clearRetainingCapacity();
    }
}


/// Vrai si la fonction nécessite `desugarClauses` (multi-clause ou 1 clause
/// avec pattern non-var). Les 1-clause var-only gardent le chemin direct.
fn needsDesugar(store: *Store, def: *const engine_mod.FunctionDef) bool {
    if (def.num_clauses == 0) return false;
    if (def.num_clauses > 1) return true;
    const c = def.clauses[0];
    if (c.guard != null) return true;
    for (c.patterns[0..c.num_patterns]) |p| {
        if (store.get(p).tag != .sym) return true;
    }
    return false;
}

fn allZeroArity(fd: *const engine_mod.FunctionDef) bool {
    if (fd.num_clauses == 0) return false;
    for (0..fd.num_clauses) |i| {
        if (fd.clauses[i].num_patterns != 0) return false;
    }
    return true;
}

fn firstZeroArityClause(fd: *const engine_mod.FunctionDef) ?usize {
    for (0..fd.num_clauses) |i| {
        const clause = fd.clauses[i];
        if (clause.num_patterns == 0 and clause.guard == null) return i;
    }
    return null;
}

fn reachableEligible(self: *MirFunction, fd: *const engine_mod.FunctionDef) bool {
    if (fd.ctor_arity != null or fd.num_clauses == 0) return false;

    if (fd.num_clauses > 1) {
        if (allZeroArity(fd)) return firstZeroArityClause(fd) != null;
        return self.multiClauseEligible(fd);
    }

    const store = self.store orelse return false;
    const clause = fd.clauses[0];

    // Le chemin atteignable sait désucrer une garde avec paramètres.
    // Les clauses gardées sans paramètre restent exclues ici : le chemin
    // zéro-argument sélectionne une clause nue et ne doit pas perdre la garde.
    if (clause.guard != null and clause.num_patterns == 0) return false;
    if (clause.num_patterns == 0) return true;

    for (0..clause.num_patterns) |i| {
        if (store.get(clause.patterns[i]).tag != .sym) {
            return self.multiClauseEligible(fd);
        }
    }

    return true;
}

fn appendReachableRefs(
    allocator: std.mem.Allocator,
    f: *const MirFunction,
    queue: *std.ArrayListUnmanaged(Sym),
) !void {
    for (f.blocks.items) |*blk| {
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .call_user => |call| try queue.append(allocator, call.name),
                .fn_ref => |ref| try queue.append(allocator, ref.name),
                else => {},
            }
        }
    }
}

fn compileReachableUserFn(
    self: *MirFunction,
    name_sym: Sym,
    name_str: []const u8,
    user_def: engine_mod.FunctionDef,
) !bool {
    const store = self.store orelse return false;
    const engine = self.engine orelse return false;

    var fn_mir = MirFunction.init(self.allocator);
    var transferred = false;
    var param_names: ?[]Sym = null;
    var param_regs: ?[]Reg = null;

    defer {
        if (!transferred) {
            fn_mir.deinit();
            if (param_names) |names| self.allocator.free(names);
            if (param_regs) |regs| self.allocator.free(regs);
        }
    }

    fn_mir.store = store;
    fn_mir.engine = engine;
    fn_mir.lift_root = self;

    const clause_index = if (allZeroArity(&user_def))
        firstZeroArityClause(&user_def) orelse return false
    else
        0;
    const clause = user_def.clauses[clause_index];
    const arity: usize = clause.num_patterns;

    param_names = try self.allocator.alloc(Sym, arity);
    param_regs = try self.allocator.alloc(Reg, arity);

    var locals = std.AutoHashMap(u32, Reg).init(self.allocator);
    defer locals.deinit();

    for (0..arity) |i| {
        const param_sym = if (needsDesugar(store, &user_def))
            try MirFunction.multiParamSym(store, i)
        else
            store.get(clause.patterns[i]).payload;

        const reg = fn_mir.newReg();
        param_names.?[i] = param_sym;
        param_regs.?[i] = reg;
        try locals.put(param_sym, reg);
    }

    const entry = try fn_mir.newBlock();
    var cur_block = entry;

    const lowered = if (needsDesugar(store, &user_def) and !allZeroArity(&user_def)) blk: {
        break :blk self.desugarClauses(store, &user_def) catch |err| {
            if (err == error.OutOfMemory) return err;
            debugPrint(
                "[MIR precompile] desugarClauses failed: {s}: {s}\n",
                .{ name_str, @errorName(err) },
            );
            return false;
        };
    } else blk: {
        break :blk store.lowerRec(clause.body) catch |err| {
            if (err == error.OutOfMemory) return err;
            debugPrint(
                "[MIR precompile] lowerRec failed: {s}: {s}\n",
                .{ name_str, @errorName(err) },
            );
            return false;
        };
    };

    const result = fn_mir.compileExpr(store, lowered, &cur_block, locals) catch |err| {
        if (err == error.OutOfMemory) return err;
        debugPrint(
            "[MIR precompile] compileExpr failed: {s}: {s}\n",
            .{ name_str, @errorName(err) },
        );
        return false;
    };

    if (fn_mir.blocks.items[cur_block].terminator == .fallthrough) {
        fn_mir.blocks.items[cur_block].terminator = .{ .ret = result };
    }

    try self.fn_defs.put(name_sym, .{
        .fn_mir = fn_mir,
        .param_names = param_names.?,
        .param_regs = param_regs.?,
        .signature = declaredSignatureBinding(store, name_sym, param_names.?, needsDesugar(store, &user_def)),
    });
    if (self.fn_defs.getPtr(name_sym)) |def| {
        try def.attachTypedSignatureParameters(store);
    }

    transferred = true;
    return true;
}

/// Compile uniquement les fonctions utilisateur atteignables depuis le MIR racine.
/// Les closures levees sont deja dans fn_defs et sont parcourues comme dependances.
pub fn precompileReachableUserFns(self: *MirFunction) !void {
    const engine = self.engine orelse return;
    const store = self.store orelse return;

    try self.flushLifted();

    var queue: std.ArrayListUnmanaged(Sym) = .{};
    defer queue.deinit(self.allocator);

    var visited = std.AutoHashMap(Sym, void).init(self.allocator);
    defer visited.deinit();

    try appendReachableRefs(self.allocator, self, &queue);

    var cursor: usize = 0;
    while (cursor < queue.items.len) {
        const name_sym = queue.items[cursor];
        cursor += 1;

        const visit = try visited.getOrPut(name_sym);
        if (visit.found_existing) continue;
        visit.value_ptr.* = {};

        // Une closure ou un trampoline deja leve doit etre parcouru,
        // mais ne doit pas etre recompile comme fonction utilisateur.
        if (self.fn_defs.get(name_sym)) |lifted| {
            try appendReachableRefs(self.allocator, &lifted.fn_mir, &queue);
            continue;
        }

        const name_str = store.interner.resolve(name_sym);
        const user_def = engine.fns.get(name_str) orelse {
            tracePrint("[REACHABLE] {s}: ABSENT du registry\\n", .{name_str});
            continue;
        };

        const eligible = reachableEligible(self, &user_def);
        tracePrint(
            "[REACHABLE] {s}: clauses={d} ctor={any} eligible={any}\\n",
            .{ name_str, user_def.num_clauses, user_def.ctor_arity, eligible },
        );
        if (!eligible) continue;

        const compiled_ok = try compileReachableUserFn(
            self,
            name_sym,
            name_str,
            user_def,
        );
        tracePrint("[REACHABLE] {s}: compile={any}\\n", .{ name_str, compiled_ok });

        // Les lambdas levees pendant la compilation rejoignent fn_defs.
        try self.flushLifted();

        if (self.fn_defs.get(name_sym)) |compiled| {
            try appendReachableRefs(self.allocator, &compiled.fn_mir, &queue);
        }
    }

    try self.flushLifted();
    try self.pruneOrphanCallers();

    // Les constantes string des fonctions atteignables sont migrees
    // dans le pool racine, comme dans precompileUserFns.
    var mig_it = self.fn_defs.valueIterator();
    while (mig_it.next()) |def| {
        if (def.fn_mir.str_pool.items.len == 0) continue;

        for (def.fn_mir.blocks.items) |*blk| {
            for (blk.instrs.items) |*inst| {
                switch (inst.*) {
                    .const_str => {
                        const cs_ptr = &inst.*.const_str;
                        const str = def.fn_mir.str_pool.items[cs_ptr.sym];
                        const new_idx: u32 = @intCast(self.str_pool.items.len);
                        try self.str_pool.append(self.allocator, str);
                        cs_ptr.sym = new_idx;
                    },
                    else => {},
                }
            }
        }

        def.fn_mir.str_pool.clearRetainingCapacity();
    }
}

fn emitExternCall(
    mir_fn: *MirFunction,
    store_ref: *Store,
    sym_name: []const u8,
    call_args: []const Id,
    target_block: BlockId,
) !Reg {
    const sym = try store_ref.interner.intern(sym_name);
    const arg_slice = try mir_fn.allocator.alloc(Id, call_args.len);
    errdefer mir_fn.allocator.free(arg_slice);
    @memcpy(arg_slice, call_args);
    const dest = mir_fn.newReg();
    try mir_fn.blocks.items[target_block].instrs.append(mir_fn.allocator, .{
        .extern_call = .{ .dest = dest, .name = sym, .args = arg_slice },
    });
    _ = try mir_fn.attachDeclaredCallResultMetadata(store_ref, sym, dest);
    return dest;
}

/// Alloue un nœud placeholder dans le Store Expr IR pour une valeur MIR
pub fn newReg(self: *MirFunction) Reg {
    const reg = self.next_value;
    self.next_value += 1;
    return reg;
}

pub fn newBlock(self: *MirFunction) !BlockId {
    const id = self.next_block;
    self.next_block += 1;
    try self.blocks.append(self.allocator, .{
        .instrs = .{},
        .terminator = .fallthrough,
    });
    return id;
}

const LamParts = struct { params: [8]Sym = undefined, n: usize = 0, body: Id = 0 };

/// Reconnait une valeur-lambda : `.lambda` imbriques ou `(lambda x corps)` (2 args).
/// La forme a 3 arguments `(lambda x corps valeur)` est un `let`, pas une fonction.
fn asLambda(store: *Store, id: Id) ?LamParts {
    var out = LamParts{};
    var cur = id;
    while (true) {
        const nd = store.get(cur);
        if (nd.tag == .lambda) {
            if (out.n == out.params.len) return null;
            out.params[out.n] = nd.payload;
            out.n += 1;
            const bs = nd.span_a.slice(store.pool.items);
            if (bs.len == 0) return null;
            cur = bs[0];
            continue;
        }
        if (nd.tag == .apply) {
            const fnode = store.get(nd.payload);
            if (fnode.tag == .sym) {
                const nm = store.interner.resolve(fnode.payload);
                if (std.mem.eql(u8, nm, "lambda") or std.mem.eql(u8, nm, "\u{3bb}")) {
                    const raw = nd.span_a.slice(store.pool.items);
                    const a = if (raw.len > 0 and raw[0] == nd.payload) raw[1..] else raw;
                    if (a.len == 2 and store.get(a[0]).tag == .sym and out.n < out.params.len) {
                        out.params[out.n] = store.get(a[0]).payload;
                        out.n += 1;
                        cur = a[1];
                        continue;
                    }
                }
            }
        }
        break;
    }
    if (out.n == 0) return null;
    out.body = cur;
    return out;
}

/// Variable libre d'une lambda : cherchee dans l'environnement englobant. Une capture
/// est une COPIE i64 faite a l'appel (les registres sont immuables). Un nom qui designe
/// une closure ne peut pas etre capture (hors perimetre v0).
pub fn captureSym(self: *MirFunction, sym: Sym) MirError!?Reg {
    const cc = self.capture orelse return null;
    for (cc.syms.items, 0..) |s, i| if (s == sym) return cc.inner_regs.items[i];
    const outer_reg: Reg = cc.outer_locals.get(sym) orelse (try cc.outer.captureSym(sym)) orelse return null;
    if (cc.outer.findClos(outer_reg) != null) return error.UnsupportedExpr;
    const inner = self.newReg();
    try cc.syms.append(self.allocator, sym);
    try cc.outer_regs.append(self.allocator, outer_reg);
    try cc.inner_regs.append(self.allocator, inner);
    return inner;
}

/// Lambda-lifting d'une lambda liee a un nom : fonction MIR `__lamN(params..., captures...)`
/// et registre-marqueur dans `locals`. Les appels `(f args)` deviennent des call_user.
fn bindClosure(
    self: *MirFunction,
    store: *Store,
    lam: LamParts,
    target_block: BlockId,
    locals: std.AutoHashMap(u32, Reg),
) MirError!Reg {
    const root: *MirFunction = self.lift_root orelse if (self.is_root) self else return error.UnsupportedExpr;
    var fn_mir = MirFunction.init(self.allocator);
    fn_mir.store = store;
    fn_mir.engine = self.engine;
    fn_mir.lift_root = root;
    errdefer fn_mir.deinit();
    var outer_locals = locals;
    var cc = CaptureCtx{ .outer = self, .outer_locals = &outer_locals };
    defer cc.deinit(self.allocator);
    fn_mir.capture = &cc;

    var inner_locals = std.AutoHashMap(u32, Reg).init(self.allocator);
    defer inner_locals.deinit();
    var pregs: [8]Reg = undefined;
    for (lam.params[0..lam.n], 0..) |p, i| {
        pregs[i] = fn_mir.newReg();
        try inner_locals.put(p, pregs[i]);
    }
    var cur = try fn_mir.newBlock();
    // Le corps d'une lambda est encore en forme frontend (`x + n` = apply(x,[+,n])) :
    // meme abaissement que les corps de fonctions utilisateur (precompileUserFns).
    const lowered = store.lowerRec(lam.body) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedExpr,
    };
    const res = try fn_mir.compileExpr(store, lowered, &cur, inner_locals);
    if (fn_mir.blocks.items[cur].terminator == .fallthrough) {
        fn_mir.blocks.items[cur].terminator = .{ .ret = res };
    }
    fn_mir.capture = null;

    const ncap = cc.syms.items.len;
    const names = try self.allocator.alloc(Sym, lam.n + ncap);
    errdefer self.allocator.free(names);
    const regs = try self.allocator.alloc(Reg, lam.n + ncap);
    errdefer self.allocator.free(regs);
    for (0..lam.n) |i| {
        names[i] = lam.params[i];
        regs[i] = pregs[i];
    }
    for (0..ncap) |i| {
        names[lam.n + i] = cc.syms.items[i];
        regs[lam.n + i] = cc.inner_regs.items[i];
    }
    const caps = try self.allocator.dupe(Reg, cc.outer_regs.items);
    errdefer self.allocator.free(caps);

    var buf: [24]u8 = undefined;
    const nm = std.fmt.bufPrint(&buf, "__lam{d}", .{root.lam_count}) catch unreachable;
    root.lam_count += 1;
    const fn_sym = try store.interner.intern(nm);

    const marker = self.newReg();
    try self.blocks.items[target_block].instrs.append(self.allocator, .{ .const_int = .{ .dest = marker, .value = 0 } });
    try self.clos.append(self.allocator, .{ .marker = marker, .fn_sym = fn_sym, .caps = caps, .nparams = lam.n });
    try root.pending.append(root.allocator, .{ .sym = fn_sym, .def = .{ .fn_mir = fn_mir, .param_names = names, .param_regs = regs } });
    return marker;
}

/// Trampoline `__clo_<F>(env, p1..pn)` : lit les ncaps captures dans le bloc de closure `env`
/// (offset 24 + 8*i) puis appelle `F(p1..pn, caps...)`. Convention uniforme des closures
/// echappantes : la table `ftab` ne contient que des trampolines (premier argument = env).
fn ensureTrampoline(root: *MirFunction, store: *Store, target: Sym, nparams: usize, ncaps: usize) MirError!Sym {
    var nbuf: [160]u8 = undefined;
    const tname = std.fmt.bufPrint(&nbuf, "__clo_{s}", .{store.interner.resolve(target)}) catch return error.UnsupportedExpr;
    const tsym = try store.interner.intern(tname);
    if (root.fn_defs.contains(tsym)) return tsym;
    for (root.pending.items) |pd| if (pd.sym == tsym) return tsym;
    if (nparams + 1 > 8) return error.UnsupportedExpr;

    var fn_mir = MirFunction.init(root.allocator);
    fn_mir.store = store;
    fn_mir.engine = root.engine;
    fn_mir.lift_root = root;
    errdefer fn_mir.deinit();
    const names = try root.allocator.alloc(Sym, nparams + 1);
    errdefer root.allocator.free(names);
    const regs = try root.allocator.alloc(Reg, nparams + 1);
    errdefer root.allocator.free(regs);
    for (0..nparams + 1) |i| {
        regs[i] = fn_mir.newReg();
        var pb: [16]u8 = undefined;
        names[i] = try store.interner.intern(std.fmt.bufPrint(&pb, "__t{d}", .{i}) catch unreachable);
    }
    const blk = try fn_mir.newBlock();
    const cargs = try root.allocator.alloc(Reg, nparams + ncaps);
    errdefer root.allocator.free(cargs);
    for (0..nparams) |i| cargs[i] = regs[i + 1];
    for (0..ncaps) |i| {
        const d = fn_mir.newReg();
        try fn_mir.blocks.items[blk].instrs.append(root.allocator, .{ .load_at = .{ .dest = d, .base = regs[0], .offset = @intCast(24 + 8 * i) } });
        cargs[nparams + i] = d;
    }
    const res = fn_mir.newReg();
    try fn_mir.blocks.items[blk].instrs.append(root.allocator, .{ .call_user = .{ .dest = res, .name = target, .args = cargs } });
    _ = try fn_mir.attachDeclaredCallResultMetadata(store, target, res);
    fn_mir.blocks.items[blk].terminator = .{ .ret = res };
    try root.pending.append(root.allocator, .{ .sym = tsym, .def = .{ .fn_mir = fn_mir, .param_names = names, .param_regs = regs } });
    return tsym;
}

/// Closure echappante : bloc tas `[fidx, arite, ncaps, cap0, ...]` (mots de 8 octets).
/// `fidx` = indice du trampoline de `fn_sym` dans `ftab` (meme valeur dans les 4 moteurs).
fn materializeClosure(self: *MirFunction, store: *Store, fn_sym: Sym, caps: []const Reg, nparams: usize, target_block: *BlockId) MirError!Reg {
    return materializeBlock(self, store, fn_sym, caps, nparams, target_block, 0);
}

/// Comme materializeClosure, avec `hdr` octets d'en-tete AVANT le bloc de closure (thunk : 16).
/// Retourne l'adresse du bloc ENTIER (en-tete compris) ; la closure commence a `+hdr`.
fn materializeBlock(self: *MirFunction, store: *Store, fn_sym: Sym, caps: []const Reg, nparams: usize, target_block: *BlockId, hdr: u32) MirError!Reg {
    const root: *MirFunction = self.lift_root orelse if (self.is_root) self else return error.UnsupportedExpr;
    const tramp = try ensureTrampoline(root, store, fn_sym, nparams, caps.len);
    const clo = self.newReg();
    const idx = self.newReg();
    const ar = self.newReg();
    const nc = self.newReg();
    const b = target_block.*;
    const ins = &self.blocks.items[b].instrs;
    try ins.append(self.allocator, .{ .alloc = .{ .dest = clo, .size = @intCast(hdr + 24 + 8 * caps.len) } });
    try ins.append(self.allocator, .{ .fn_ref = .{ .dest = idx, .name = tramp } });
    try ins.append(self.allocator, .{ .const_int = .{ .dest = ar, .value = @intCast(nparams) } });
    try ins.append(self.allocator, .{ .const_int = .{ .dest = nc, .value = @intCast(caps.len) } });
    try ins.append(self.allocator, .{ .store_at = .{ .base = clo, .offset = hdr, .src = idx } });
    try ins.append(self.allocator, .{ .store_at = .{ .base = clo, .offset = hdr + 8, .src = ar } });
    try ins.append(self.allocator, .{ .store_at = .{ .base = clo, .offset = hdr + 16, .src = nc } });
    for (caps, 0..) |c, i| {
        try ins.append(self.allocator, .{ .store_at = .{ .base = clo, .offset = @intCast(hdr + 24 + 8 * i), .src = c } });
    }
    try self.clos_vals.append(self.allocator, clo);
    return clo;
}

/// Garde d'arite avant un appel indirect : si arite(closure) != n => `@abort` (echec bruyant,
/// jamais d'appel mal forme). Continue dans un nouveau bloc.
fn emitArityGuard(self: *MirFunction, store: *Store, clo: Reg, n: usize, target_block: *BlockId) MirError!void {
    const ar = self.newReg();
    const nr = self.newReg();
    const eq = self.newReg();
    const cur = target_block.*;
    try self.blocks.items[cur].instrs.append(self.allocator, .{ .load_at = .{ .dest = ar, .base = clo, .offset = 8 } });
    try self.blocks.items[cur].instrs.append(self.allocator, .{ .const_int = .{ .dest = nr, .value = @intCast(n) } });
    try self.blocks.items[cur].instrs.append(self.allocator, .{ .cmp_eq = .{ .dest = eq, .lhs = ar, .rhs = nr } });
    const ok = try self.newBlock();
    const bad = try self.newBlock();
    const ab = try emitExternCall(self, store, "@abort", &.{}, bad);
    self.blocks.items[bad].terminator = .{ .ret = ab };
    self.blocks.items[cur].terminator = .{ .branch = .{ .cond = eq, .then_block = ok, .else_block = bad } };
    target_block.* = ok;
}

/// Appel d'une valeur-fonction (parametre, capture, resultat) : garde d'arite puis
/// `call_indirect ftab[closure.fidx](closure, args...)`.
fn compileIndirectCall(self: *MirFunction, store: *Store, clo: Reg, args: []const Id, target_block: *BlockId, locals: std.AutoHashMap(u32, Reg)) MirError!Reg {
    if (args.len + 1 > 8) return error.UnsupportedExpr;
    var regs = std.ArrayListUnmanaged(Reg){};
    defer regs.deinit(self.allocator);
    try regs.append(self.allocator, clo);
    for (args) |a| try regs.append(self.allocator, try self.compileExpr(store, a, target_block, locals));
    try emitArityGuard(self, store, clo, args.len, target_block);
    const fidx = self.newReg();
    const dest = self.newReg();
    const slice = try self.allocator.dupe(Reg, regs.items);
    errdefer self.allocator.free(slice);
    const ins = &self.blocks.items[target_block.*].instrs;
    try ins.append(self.allocator, .{ .load_at = .{ .dest = fidx, .base = clo, .offset = 0 } });
    try ins.append(self.allocator, .{ .call_indirect = .{ .dest = dest, .callee = fidx, .args = slice } });
    return dest;
}

/// C2 : thunk = bloc tas `[etat, valeur, fidx, arite=0, ncaps, caps...]`.
/// La REFERENCE de thunk est `adresse | (THUNK_TAG << 48)` : `force` teste `v >> 48` sans lire la
/// memoire, donc `force` d'une valeur ordinaire (entier, pointeur d'ADT/chaine) est l'identite,
/// comme dans l'interpreteur AST. Seul un entier dont les 16 bits hauts valent 0x5A5A (fenetre
/// ~2.8e14 vers 6.5e18) serait pris pour un thunk. Hypothese : adresses < 2^48.
/// etat : 0 en attente, 1 force (valeur en +8), 2 en cours (re-entrance => @abort).
const THUNK_TAG: i64 = 0x5A5A;

fn compileDelay(self: *MirFunction, store: *Store, arg: Id, target_block: *BlockId, locals: std.AutoHashMap(u32, Reg)) MirError!Reg {
    const lam = LamParts{ .n = 0, .body = arg };
    const m = try bindClosure(self, store, lam, target_block.*, locals);
    const ci = self.findClos(m).?;
    const t = try materializeBlock(self, store, ci.fn_sym, ci.caps, 0, target_block, 16);
    const z = self.newReg();
    const tag = self.newReg();
    const ref = self.newReg();
    const ins = &self.blocks.items[target_block.*].instrs;
    try ins.append(self.allocator, .{ .const_int = .{ .dest = z, .value = 0 } });
    try ins.append(self.allocator, .{ .store_at = .{ .base = t, .offset = 0, .src = z } });
    try ins.append(self.allocator, .{ .const_int = .{ .dest = tag, .value = THUNK_TAG << 48 } });
    try ins.append(self.allocator, .{ .bor = .{ .dest = ref, .lhs = t, .rhs = tag } });
    try self.clos_vals.append(self.allocator, ref);
    return ref;
}

fn compileForce(self: *MirFunction, store: *Store, arg: Id, target_block: *BlockId, locals: std.AutoHashMap(u32, Reg)) MirError!Reg {
    const v = try self.compileExpr(store, arg, target_block, locals);
    const cur = target_block.*;
    const sh = self.newReg();
    const hi = self.newReg();
    const tagc = self.newReg();
    const is_th = self.newReg();
    {
        const ins = &self.blocks.items[cur].instrs;
        try ins.append(self.allocator, .{ .const_int = .{ .dest = sh, .value = 48 } });
        try ins.append(self.allocator, .{ .shr = .{ .dest = hi, .lhs = v, .rhs = sh } });
        try ins.append(self.allocator, .{ .const_int = .{ .dest = tagc, .value = THUNK_TAG } });
        try ins.append(self.allocator, .{ .cmp_eq = .{ .dest = is_th, .lhs = hi, .rhs = tagc } });
    }
    const b_plain = try self.newBlock();
    const b_th = try self.newBlock();
    const b_done = try self.newBlock();
    const b_chk = try self.newBlock();
    const b_hole = try self.newBlock();
    const b_run = try self.newBlock();
    const merge = try self.newBlock();
    self.blocks.items[cur].terminator = .{ .branch = .{ .cond = is_th, .then_block = b_th, .else_block = b_plain } };
    self.blocks.items[b_plain].terminator = .{ .jump = merge };

    // thunk : adresse = v & (2^48 - 1), etat = [addr]
    const mask = self.newReg();
    const addr = self.newReg();
    const st = self.newReg();
    const one = self.newReg();
    const two = self.newReg();
    const is_done = self.newReg();
    {
        const ins = &self.blocks.items[b_th].instrs;
        try ins.append(self.allocator, .{ .const_int = .{ .dest = mask, .value = (1 << 48) - 1 } });
        try ins.append(self.allocator, .{ .band = .{ .dest = addr, .lhs = v, .rhs = mask } });
        try ins.append(self.allocator, .{ .load_at = .{ .dest = st, .base = addr, .offset = 0 } });
        try ins.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
        try ins.append(self.allocator, .{ .const_int = .{ .dest = two, .value = 2 } });
        try ins.append(self.allocator, .{ .cmp_eq = .{ .dest = is_done, .lhs = st, .rhs = one } });
    }
    self.blocks.items[b_th].terminator = .{ .branch = .{ .cond = is_done, .then_block = b_done, .else_block = b_chk } };

    // deja force : valeur memoisee
    const memo = self.newReg();
    try self.blocks.items[b_done].instrs.append(self.allocator, .{ .load_at = .{ .dest = memo, .base = addr, .offset = 8 } });
    self.blocks.items[b_done].terminator = .{ .jump = merge };

    // en cours : trou noir => @abort ; sinon evaluation
    const is_hole = self.newReg();
    try self.blocks.items[b_chk].instrs.append(self.allocator, .{ .cmp_eq = .{ .dest = is_hole, .lhs = st, .rhs = two } });
    self.blocks.items[b_chk].terminator = .{ .branch = .{ .cond = is_hole, .then_block = b_hole, .else_block = b_run } };
    const ab = try emitExternCall(self, store, "@abort", &.{}, b_hole);
    self.blocks.items[b_hole].terminator = .{ .ret = ab };

    // evaluation : etat := 2 ; r = ftab[fidx](env = addr+16) ; [addr+8] := r ; etat := 1
    const c16 = self.newReg();
    const env = self.newReg();
    const fidx = self.newReg();
    const r = self.newReg();
    {
        const ins = &self.blocks.items[b_run].instrs;
        try ins.append(self.allocator, .{ .store_at = .{ .base = addr, .offset = 0, .src = two } });
        try ins.append(self.allocator, .{ .const_int = .{ .dest = c16, .value = 16 } });
        try ins.append(self.allocator, .{ .add = .{ .dest = env, .lhs = addr, .rhs = c16 } });
        try ins.append(self.allocator, .{ .load_at = .{ .dest = fidx, .base = env, .offset = 0 } });
        const args = try self.allocator.dupe(Reg, &[_]Reg{env});
        errdefer self.allocator.free(args);
        try ins.append(self.allocator, .{ .call_indirect = .{ .dest = r, .callee = fidx, .args = args } });
        try ins.append(self.allocator, .{ .store_at = .{ .base = addr, .offset = 8, .src = r } });
        try ins.append(self.allocator, .{ .store_at = .{ .base = addr, .offset = 0, .src = one } });
    }
    self.blocks.items[b_run].terminator = .{ .jump = merge };

    const out = self.newReg();
    const inc = try self.allocator.dupe(PhiEntry, &[_]PhiEntry{
        .{ .value = v, .block = b_plain },
        .{ .value = memo, .block = b_done },
        .{ .value = r, .block = b_run },
    });
    errdefer self.allocator.free(inc);
    try self.blocks.items[merge].instrs.append(self.allocator, .{ .phi = .{ .dest = out, .incoming = inc } });
    target_block.* = merge;
    return out;
}

pub fn compileLambda(self: *MirFunction, store: *Store, lambda_id: Reg) !FnDef {
    // Déplier les lambdas pour récupérer la liste des paramètres et le corps final
    var params = std.ArrayListUnmanaged(u32){};
    defer params.deinit(self.allocator);
    var current_id = lambda_id;
    var current_node = store.get(current_id);
    while (current_node.tag == .lambda) {
        try params.append(self.allocator, current_node.payload);
        const body_ids = current_node.span_a.slice(store.pool.items);
        if (body_ids.len == 0) return error.UnsupportedExpr;
        current_id = body_ids[0];
        current_node = store.get(current_id);
    }
    // current_id est le corps final
    // Créer un nouveau MirFunction pour la définition
    var fn_mir = MirFunction.init(self.allocator);
    // Allouer des registres pour les paramètres
    var param_regs = std.ArrayListUnmanaged(Id){};
    defer param_regs.deinit(self.allocator);
    var param_map = std.AutoHashMap(Sym, Reg).init(self.allocator);
    defer param_map.deinit();
    for (params.items) |p| {
        const reg = fn_mir.newReg();
        try param_regs.append(self.allocator, reg);
        try param_map.put(p, reg);
    }
    // Compiler le corps dans la nouvelle fonction
    var cur_block = try fn_mir.newBlock();
    const result_reg = try fn_mir.compileExpr(store, current_id, &cur_block, param_map);
    if (fn_mir.blocks.items[cur_block].terminator == .fallthrough) {
        fn_mir.blocks.items[cur_block].terminator = .{ .ret = result_reg };
    }
    // Créer la définition
    return FnDef{
        .fn_mir = fn_mir,
        .param_names = try params.toOwnedSlice(self.allocator),
        .param_regs = try param_regs.toOwnedSlice(self.allocator),
    };
}

pub fn compileExpr(self: *MirFunction, store: *Store, id: Id, target_block: *BlockId, locals: std.AutoHashMap(u32, Reg)) MirError!Reg {
    const node = store.get(id);
    // std.debug.print("[mir-tag] compileExpr tag={any}\n", .{node.tag});
    switch (node.tag) {
        .bind => {
            const sym = node.payload;
            // La valeur est dans node.span_a[0] (ou node.aux ? Vérifier)
            // D'après la construction de bind, le span_a contient [val, body] ? Non, bind est construit avec un seul argument ? Dans Store.bind, on met val et corps par défaut unit.
            // En fait, bind a node.span_a qui contient [val, body] (car on utilise reserveSpan(2)).
            // Donc span_a[0] = valeur, span_a[1] = corps.
            const val_id = node.span_a.slice(store.pool.items)[0];
            const body_id = if (node.span_a.len > 1) node.span_a.slice(store.pool.items)[1] else 0;
            // Valeur-lambda : lambda-lifting (closure statique), pas de registre-valeur.
            if (asLambda(store, val_id)) |lam| {
                const marker = try bindClosure(self, store, lam, target_block.*, locals);
                var cl_locals = try locals.clone();
                defer cl_locals.deinit();
                try cl_locals.put(sym, marker);
                if (body_id != 0) return try self.compileExpr(store, body_id, target_block, cl_locals);
                return marker;
            }
            // Compiler la valeur
            const val_reg = try self.compileExpr(store, val_id, target_block, locals);
            // Si la valeur est un lambda, enregistrer la fonction
            const val_node = store.get(val_id);
            if (val_node.tag == .lambda) {
                var fn_def = try self.compileLambda(store, val_id);
                // A named lambda binding can carry the same declared Core
                // signature contract as a top-level function. Attach only
                // when parameter names/arity match; never infer missing QTT.
                fn_def.signature = declaredSignatureBinding(store, sym, fn_def.param_names, false);
                try fn_def.attachTypedSignatureParameters(store);
                try self.fn_defs.put(sym, fn_def);
            }
            // Ajouter la variable locale
            var new_locals = try locals.clone();
            defer new_locals.deinit();
            try new_locals.put(sym, val_reg);
            // Compiler le corps
            if (body_id != 0) {
                return try self.compileExpr(store, body_id, target_block, new_locals);
            }
            return val_reg;
        },
        .sym => {
            const sym = node.payload;
            const name = store.interner.resolve(sym);
            // Les symboles magiques ont priorité sur Env, comme dans
            // Engine.evaluate. Les bindings lexicaux et captures restent
            // prioritaires sur Env.
            if (locals.get(sym)) |reg| {
                if (self.findClos(reg)) |ci|
                    return try materializeClosure(self, store, ci.fn_sym, ci.caps, ci.nparams, target_block);
                return reg;
            }
            if (try self.captureSym(sym)) |reg| return reg;

            // Engine.evaluate consulte Env avant les booleens, constructeurs
            // et fonctions top-level. Compiler directement l'expression liee
            // conserve cette semantique pour MIR, QBE et WASM.
            if (!engine_mod.isMagicSymbol(name)) {
                if (self.engine) |eng| {
                    if (eng.env.get(sym)) |bound_id| {
                        const bound_node = store.get(bound_id);

                        // Les definitions top-level installent dans Env un
                        // self-alias (nom -> sym(nom)). Store.sym cree un
                        // nouveau noeud a chaque appel : comparer les IDs
                        // ne suffit donc pas. L'alias doit laisser continuer
                        // la resolution normale de la fonction.
                        const is_self_alias =
                            bound_node.tag == .sym and bound_node.payload == sym;

                        if (!is_self_alias) {
                            return try self.compileExpr(store, bound_id, target_block, locals);
                        }
                    }
                }
            }

            // Ctors 0-arity booleens : résoudre en const_int.
            // (fix 2026-11-09 — true/false étaient chargés comme
            // variables non initialisées → 0)
            // true/false AVANT le lookup général : ils ont un ctor_tag
            // de bootstrap (0/1 inversés) qu'il ne faut pas utiliser.
            if (std.mem.eql(u8, name, "true") or std.mem.eql(u8, name, "True")) {
                const dest = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_int = .{ .dest = dest, .value = 1 } });
                return dest;
            }
            if (std.mem.eql(u8, name, "false") or std.mem.eql(u8, name, "False")) {
                const dest = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_int = .{ .dest = dest, .value = 0 } });
                return dest;
            }
            // Ctors 0-arity user (Red, Green, ...) : tag général = position
            // dans le `data` d'origine (2026-11-09).
            if (self.engine) |eng| {
                if (eng.fns.get(name)) |fd| {
                    if (fd.ctor_arity) |arity| {
                        if (arity == 0) {
                            if (fd.ctor_tag) |tag| {
                                const dest = self.newReg();
                                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_int = .{ .dest = dest, .value = @intCast(tag) } });
                                return dest;
                            }
                        }
                    }
                }
            }
            // Une definition top-level sans parametre est une valeur calculee,
            // pas une closure : appeler sa fonction MIR avec zero argument.
            if (self.engine) |eng| {
                if (eng.fns.get(name)) |fd| {
                    if (fd.ctor_arity == null and allZeroArity(&fd) and
                        firstZeroArityClause(&fd) != null)
                    {
                        const args = try self.allocator.alloc(Reg, 0);
                        errdefer self.allocator.free(args);
                        const dest = self.newReg();
                        try self.blocks.items[target_block.*].instrs.append(
                            self.allocator,
                            .{ .call_user = .{ .dest = dest, .name = sym, .args = args } },
                        );
                        _ = try self.attachDeclaredCallResultMetadata(store, sym, dest);
                        return dest;
                    }
                    // C1 : fonction top-level utilisee comme valeur => closure a 0 capture.
                    if (fd.ctor_arity == null and fd.num_clauses > 0) {
                        return try materializeClosure(self, store, sym, &.{}, fd.clauses[0].num_patterns, target_block);
                    }
                }
            }
            const dest = self.newReg();
            try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .load = .{ .dest = dest, .sym = sym } });
            return dest;
        },
        .lit => {
            const l = store.lits.items[node.aux];
            switch (l) {
                .int => |v| {
                    const dest = self.newReg();
                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_int = .{ .dest = dest, .value = v } });
                    return dest;
                },
                .boolean => |b| {
                    const dest = self.newReg();
                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_int = .{ .dest = dest, .value = if (b) 1 else 0 } });
                    return dest;
                },
                .str => |sym| {
                    // 2026-10-30 : strings litterales via const_str.
                    // Sym = index interner, bytes valides tant que
                    // l'interner vit (emitQbe s'exécute avant deinit).
                    const bytes = store.interner.resolve(sym);
                    const pool_idx: u32 = @intCast(self.str_pool.items.len);
                    try self.str_pool.append(self.allocator, bytes);
                    const dest = self.newReg();
                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_str = .{ .dest = dest, .sym = pool_idx } });
                    return dest;
                },
                else => return error.UnsupportedLiteral,
            }
        },
        .apply => {
            if (self.engine) |engine| {
                var curried_args: [8]Id = undefined;
                if (MirFunction.unwindCurriedApply(store, id, &curried_args)) |unwound| {
                    const cname = store.interner.resolve(unwound.head_sym);
                    if (if (isHeapTaglessCtor(engine, cname)) null else engine.fns.get(cname)) |fd| {
                        if (fd.ctor_arity) |arity| {
                            if (arity > 0 and unwound.len == arity) {
                                const tag = fd.ctor_tag orelse return error.UnsupportedExpr;
                                const dest = self.newReg();
                                const total_bytes: u32 = @as(u32, arity + 1) * 8;
                                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                                    .alloc = .{ .dest = dest, .size = total_bytes },
                                });
                                const tag_reg = self.newReg();
                                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                                    .const_int = .{ .dest = tag_reg, .value = @intCast(tag) },
                                });
                                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                                    .store_at = .{ .base = dest, .offset = 0, .src = tag_reg },
                                });
                                for (0..unwound.len) |k| {
                                    const arg_reg = try self.compileExpr(store, curried_args[k], target_block, locals);
                                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                                        .store_at = .{ .base = dest, .offset = @intCast((k + 1) * 8), .src = arg_reg },
                                    });
                                }
                                return dest;
                            }
                        }
                    }
                }
            }
            const apply_func_node = store.get(node.payload);
            if (platform.hasEnvVar("HEAVEN_DEBUG")) {
                const raw = node.span_a.slice(store.pool.items);
                const fn_name = if (apply_func_node.tag == .sym)
                    store.interner.resolve(apply_func_node.payload)
                else
                    "<non-sym>";
                tracePrint(
                    "[MIR-APPLY] id={d} payload={d} func_tag={s} func={s} raw_len={d}\n",
                    .{ id, node.payload, @tagName(apply_func_node.tag), fn_name, raw.len },
                );
                for (raw, 0..) |arg, i| {
                    const an = store.get(arg);
                    if (an.tag == .sym) {
                        tracePrint("[MIR-APPLY] raw[{d}] sym={s}\n", .{ i, store.interner.resolve(an.payload) });
                    } else {
                        tracePrint("[MIR-APPLY] raw[{d}] tag={s} id={d}\n", .{ i, @tagName(an.tag), arg });
                    }
                }
            }
            if (apply_func_node.tag == .lambda) {
                const raw_apply = node.span_a.slice(store.pool.items);
                const arg_slice = if (raw_apply.len > 0 and raw_apply[0] == node.payload)
                    raw_apply[1..]
                else
                    raw_apply;
                const lambda_bodies = apply_func_node.span_a.slice(store.pool.items);
                if (arg_slice.len == 1 and lambda_bodies.len >= 1) {
                    const val_reg = try self.compileExpr(store, arg_slice[0], target_block, locals);
                    var new_locals = try locals.clone();
                    defer new_locals.deinit();
                    try new_locals.put(apply_func_node.payload, val_reg);
                    return try self.compileExpr(store, lambda_bodies[0], target_block, new_locals);
                }
            }
            var unwound_buf: [8]Id = undefined;
            var op_name: []const u8 = undefined;
            var op_sym: Sym = 0;
            var args: []const Id = undefined;
            const func_node = store.get(node.payload);
            if (func_node.tag == .sym) {
                op_sym = func_node.payload;
                op_name = store.interner.resolve(op_sym);
                const raw_args = node.span_a.slice(store.pool.items);
                args = if (raw_args.len > 0 and raw_args[0] == node.payload)
                    raw_args[1..]
                else
                    raw_args;
            } else if (MirFunction.unwindCurriedApply(store, id, &unwound_buf)) |uw| {
                op_sym = uw.head_sym;
                op_name = store.interner.resolve(op_sym);
                args = unwound_buf[0..uw.len];
            } else {
                return error.UnsupportedExpr;
            }

            // `is_str` : REJET explicite (decision validee). Distinguer une chaine d'un entier
            // exige un test de pointeur (valeur >= 4096) : unsound, car un entier >= 4096 serait
            // pris pour une chaine. La representation des valeurs ne change pas pour autant.
            if (std.mem.eql(u8, op_name, "is_str")) return error.UnsupportedExpr;
            // `seq` / `block` : evaluation sequentielle, la valeur est celle du dernier element.
            // Indispensable pour enchainer des effets (ecritures, appels systeme).
            if (std.mem.eql(u8, op_name, "seq") or std.mem.eql(u8, op_name, "block")) {
                if (args.len == 0) return error.UnsupportedExpr;
                var last_reg: Reg = undefined;
                for (args) |a| last_reg = try self.compileExpr(store, a, target_block, locals);
                return last_reg;
            }
            // isEq/isNotEq sur strings : comparer via @strcmp.
            // Cela évite cmp_eq brut sur les adresses des chaînes.
            if (args.len == 2 and
                (std.mem.eql(u8, op_name, "isEq") or std.mem.eql(u8, op_name, "isNotEq")) and
                (isStaticString(store, args[0]) or isStaticString(store, args[1])))
            {
                const cmp = try store.apply(try store.sym("@strcmp"), &.{ args[0], args[1] });
                const zero = try store.int(0);
                const test_expr = if (std.mem.eql(u8, op_name, "isNotEq"))
                    try store.binop("!=", cmp, zero)
                else
                    try store.binop("=", cmp, zero);
                return try self.compileExpr(store, test_expr, target_block, locals);
            }

            // C2 : `delay` / `force` (D12) — builtins, sauf si l'utilisateur les a ombres.
            const shadowed = locals.contains(op_sym) or (if (self.engine) |eng| eng.fns.get(op_name) != null else false);
            if (!shadowed and args.len == 1) {
                if (std.mem.eql(u8, op_name, "delay")) return try compileDelay(self, store, args[0], target_block, locals);
                if (std.mem.eql(u8, op_name, "force")) return try compileForce(self, store, args[0], target_block, locals);
            }
            // Appel d'une closure statique liee localement : call_user vers la fonction lifted,
            // captures passees en arguments supplementaires (copie i64).
            if (locals.get(op_sym) orelse try self.captureSym(op_sym)) |creg| {
                if (self.findClos(creg) == null) return try compileIndirectCall(self, store, creg, args, target_block, locals);
                if (self.findClos(creg)) |ci| {
                    if (args.len != ci.nparams) return error.UnsupportedExpr;
                    var cargs = std.ArrayListUnmanaged(Id){};
                    defer cargs.deinit(self.allocator);
                    for (args) |a| try cargs.append(self.allocator, try self.compileExpr(store, a, target_block, locals));
                    try cargs.appendSlice(self.allocator, ci.caps);
                    const dest = self.newReg();
                    const slice = try self.allocator.dupe(Id, cargs.items);
                    errdefer self.allocator.free(slice);
                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                        .call_user = .{ .dest = dest, .name = ci.fn_sym, .args = slice },
                    });
                    _ = try self.attachDeclaredCallResultMetadata(store, ci.fn_sym, dest);
                    return dest;
                }
            }

            if (std.mem.eql(u8, op_name, "while") and args.len == 2) {
                return try self.compileWhile(store, args[0], args[1], target_block.*, locals);
            }
            if (std.mem.eql(u8, op_name, "if") and args.len == 3) {
                return try self.compileIf(store, args[0], args[1], args[2], target_block.*, target_block, locals);
            }
            if (std.mem.eql(u8, op_name, "break") and args.len == 1) {
                return try self.compileBreak(store, args[0], target_block.*, locals);
            }
            if ((std.mem.eql(u8, op_name, "^") or std.mem.eql(u8, op_name, "pow")) and args.len == 2) {
                return try self.compilePow(store, args[0], args[1], target_block, locals);
            }

            // Support des lambdas inline parsées comme symboles "λ" ou "lambda"
            // Format typique : (λ param_names body) ou (λ param type body)
            if (std.mem.eql(u8, op_name, "λ") or std.mem.eql(u8, op_name, "lambda")) {
                if (platform.hasEnvVar("HEAVEN_DEBUG")) {
                    tracePrint("[MIR] Lambda inline detected, argc={d}\n", .{args.len});
                    for (args, 0..) |arg_id, i| {
                        const arg_node = store.get(arg_id);
                        tracePrint("[MIR]   arg[{d}] tag={s}\n", .{ i, @tagName(arg_node.tag) });
                    }
                }
                // C1 : `(lambda x corps)` en position valeur (argument, resultat) => closure echappante.
                if (asLambda(store, id)) |lam| {
                    const m = try bindClosure(self, store, lam, target_block.*, locals);
                    const ci = self.findClos(m).?;
                    return try materializeClosure(self, store, ci.fn_sym, ci.caps, ci.nparams, target_block);
                }
                // lambda(param, corps, valeur) = lowering du `let` infix top-level.
                // Beta-reduction correcte : lier le parametre AVANT de compiler le corps
                // (miroir de .bind). Sans cela le corps voit un symbole non lie.
                if (args.len == 3 and store.get(args[0]).tag == .sym) {
                    if (asLambda(store, args[2])) |lam| {
                        const marker = try bindClosure(self, store, lam, target_block.*, locals);
                        var cl_locals = try locals.clone();
                        defer cl_locals.deinit();
                        try cl_locals.put(store.get(args[0]).payload, marker);
                        return try self.compileExpr(store, args[1], target_block, cl_locals);
                    }
                    const val_reg = try self.compileExpr(store, args[2], target_block, locals);
                    var new_locals = try locals.clone();
                    defer new_locals.deinit();
                    try new_locals.put(store.get(args[0]).payload, val_reg);
                    return try self.compileExpr(store, args[1], target_block, new_locals);
                }
                if (args.len >= 2) {
                    return try self.compileExpr(store, args[1], target_block, locals);
                }
                return error.UnsupportedExpr;
            }

            // 2026-10-30 : builtins heap (pair, fst, snd, cons, head, tail)
            if (std.mem.eql(u8, op_name, "pair") and args.len == 2) {
                const a = try self.compileExpr(store, args[0], target_block, locals);
                const b = try self.compileExpr(store, args[1], target_block, locals);
                const dest = self.newReg();
                const instrs = &self.blocks.items[target_block.*].instrs;
                try instrs.append(self.allocator, .{ .alloc = .{ .dest = dest, .size = 16 } });
                try instrs.append(self.allocator, .{ .store_at = .{ .base = dest, .offset = 0, .src = a } });
                try instrs.append(self.allocator, .{ .store_at = .{ .base = dest, .offset = 8, .src = b } });
                return dest;
            }
            if (std.mem.eql(u8, op_name, "fst") and args.len == 1) {
                const p_in = try self.compileExpr(store, args[0], target_block, locals);
                const dest = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .load_at = .{ .dest = dest, .base = p_in, .offset = 0 } });
                return dest;
            }
            if (std.mem.eql(u8, op_name, "snd") and args.len == 1) {
                const p_in = try self.compileExpr(store, args[0], target_block, locals);
                const dest = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .load_at = .{ .dest = dest, .base = p_in, .offset = 8 } });
                return dest;
            }
            if (self.engine != null and isHeapTaglessCtor(self.engine.?, op_name) and args.len == 2) {
                const a = try self.compileExpr(store, args[0], target_block, locals);
                const b = try self.compileExpr(store, args[1], target_block, locals);
                const dest = self.newReg();
                const instrs = &self.blocks.items[target_block.*].instrs;
                try instrs.append(self.allocator, .{ .alloc = .{ .dest = dest, .size = 16 } });
                try instrs.append(self.allocator, .{ .store_at = .{ .base = dest, .offset = 0, .src = a } });
                try instrs.append(self.allocator, .{ .store_at = .{ .base = dest, .offset = 8, .src = b } });
                return dest;
            }
            if (std.mem.eql(u8, op_name, "head") and args.len == 1) {
                const p_in = try self.compileExpr(store, args[0], target_block, locals);
                const dest = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .load_at = .{ .dest = dest, .base = p_in, .offset = 0 } });
                return dest;
            }
            if (std.mem.eql(u8, op_name, "tail") and args.len == 1) {
                const p_in = try self.compileExpr(store, args[0], target_block, locals);
                const dest = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .load_at = .{ .dest = dest, .base = p_in, .offset = 8 } });
                return dest;
            }

            // `=` / `!=` : une chaine n'est pour MIR qu'une adresse ; comparer les
            // adresses rendrait faux `(= (string_concat "a" "b") "ab")` (interp :
            // egalite de contenu). Si un operande est statiquement une chaine
            // (litteral, string_concat, int_to_string, string_of_bytes), on
            // compare le contenu. Deux operandes de type inconnu (variables)
            // restent compares comme des entiers : voir _claims_vs_reality T16.
            if (args.len == 2 and (std.mem.eql(u8, op_name, "=") or std.mem.eql(u8, op_name, "==") or std.mem.eql(u8, op_name, "!=") or std.mem.eql(u8, op_name, "eq") or std.mem.eql(u8, op_name, "neq"))) {
                if (isStaticString(store, args[0]) or isStaticString(store, args[1]) or
                    localKind(self, store, args[0], locals) == .str or localKind(self, store, args[1], locals) == .str)
                {
                    const cmp = try store.apply(try store.sym("@strcmp"), &.{ args[0], args[1] });
                    const zero = try store.int(0);
                    const test_expr = if (std.mem.eql(u8, op_name, "!=") or std.mem.eql(u8, op_name, "neq"))
                        try store.binop("!=", cmp, zero)
                    else
                        try store.binop("=", cmp, zero);
                    return try self.compileExpr(store, test_expr, target_block, locals);
                }
            }

            if (args.len == 2 and (std.mem.eql(u8, op_name, "=") or std.mem.eql(u8, op_name, "==") or std.mem.eql(u8, op_name, "!=") or std.mem.eql(u8, op_name, "eq") or std.mem.eql(u8, op_name, "neq"))) {
                if (!eqKnownScalarImpl(self, store, args[0]) and !eqKnownScalarImpl(self, store, args[1]) and
                    localKind(self, store, args[0], locals) != .int and localKind(self, store, args[1], locals) != .int and
                    !self.deepScalar(store, args[0], &locals) and !self.deepScalar(store, args[1], &locals))
                {
                    // Option consciente : comparer comme des entiers (comportement T16 historique).
                    if (!(try platform.getenvEquals("HEAVEN_EQ_AS_INT", "1"))) {
                        platform.debug.print("[MIR] egalite entre deux valeurs de type inconnu refusee (comparaison d'adresses non sure pour chaines et types algebriques). Utilisez (int_eq a b), (str_eq a b), comparez a un litteral, ou HEAVEN_EQ_AS_INT=1 pour comparer comme des entiers.\n", .{});
                        return error.UnsupportedExpr;
                    }
                }
            }

            // `+` avec un operande chaine : l'AST concatene, le MIR additionnerait deux
            // adresses. On compile en `string_concat`.
            if (args.len == 2 and (std.mem.eql(u8, op_name, "+") or std.mem.eql(u8, op_name, "add")) and
                (isStaticString(store, args[0]) or isStaticString(store, args[1]) or
                    self.deepString(store, args[0], &locals) or self.deepString(store, args[1], &locals)))
            {
                const cat = try store.apply(try store.sym("string_concat"), &.{ args[0], args[1] });
                return try self.compileExpr(store, cat, target_block, locals);
            }

            if (args.len == 2 and (std.mem.eql(u8, op_name, "==") or std.mem.eql(u8, op_name, "eq") or
                std.mem.eql(u8, op_name, "!=") or std.mem.eql(u8, op_name, "neq") or
                std.mem.eql(u8, op_name, "lt") or std.mem.eql(u8, op_name, "<") or
                std.mem.eql(u8, op_name, "gt") or std.mem.eql(u8, op_name, ">") or
                std.mem.eql(u8, op_name, "le") or std.mem.eql(u8, op_name, "<=") or
                std.mem.eql(u8, op_name, "ge") or std.mem.eql(u8, op_name, ">=") or
                std.mem.eql(u8, op_name, "add") or std.mem.eql(u8, op_name, "+") or
                std.mem.eql(u8, op_name, "sub") or std.mem.eql(u8, op_name, "-") or
                std.mem.eql(u8, op_name, "mul") or std.mem.eql(u8, op_name, "*") or
                std.mem.eql(u8, op_name, "div") or std.mem.eql(u8, op_name, "/") or
                std.mem.eql(u8, op_name, "rem") or std.mem.eql(u8, op_name, "%") or
                std.mem.eql(u8, op_name, "mod")))
            {
                const lhs = try self.compileExpr(store, args[0], target_block, locals);
                const rhs = try self.compileExpr(store, args[1], target_block, locals);
                const dest = self.newReg();
                const instrs = &self.blocks.items[target_block.*].instrs;
                if (std.mem.eql(u8, op_name, "==") or std.mem.eql(u8, op_name, "eq")) {
                    try instrs.append(self.allocator, .{ .cmp_eq = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else if (std.mem.eql(u8, op_name, "!=") or std.mem.eql(u8, op_name, "neq")) {
                    const eq = self.newReg();
                    try instrs.append(self.allocator, .{ .cmp_eq = .{ .dest = eq, .lhs = lhs, .rhs = rhs } });
                    const one = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
                    try instrs.append(self.allocator, .{ .sub = .{ .dest = dest, .lhs = one, .rhs = eq } });
                } else if (std.mem.eql(u8, op_name, "lt") or std.mem.eql(u8, op_name, "<")) {
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else if (std.mem.eql(u8, op_name, "gt") or std.mem.eql(u8, op_name, ">")) {
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = dest, .lhs = rhs, .rhs = lhs } });
                } else if (std.mem.eql(u8, op_name, "le") or std.mem.eql(u8, op_name, "<=")) {
                    const lt = self.newReg();
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = lt, .lhs = rhs, .rhs = lhs } });
                    const one = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
                    try instrs.append(self.allocator, .{ .sub = .{ .dest = dest, .lhs = one, .rhs = lt } });
                } else if (std.mem.eql(u8, op_name, "ge") or std.mem.eql(u8, op_name, ">=")) {
                    const lt = self.newReg();
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = lt, .lhs = lhs, .rhs = rhs } });
                    const one = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
                    try instrs.append(self.allocator, .{ .sub = .{ .dest = dest, .lhs = one, .rhs = lt } });
                } else if (std.mem.eql(u8, op_name, "add") or std.mem.eql(u8, op_name, "+")) {
                    try instrs.append(self.allocator, .{ .add = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else if (std.mem.eql(u8, op_name, "sub") or std.mem.eql(u8, op_name, "-")) {
                    try instrs.append(self.allocator, .{ .sub = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else if (std.mem.eql(u8, op_name, "mul") or std.mem.eql(u8, op_name, "*")) {
                    try instrs.append(self.allocator, .{ .mul = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else if (std.mem.eql(u8, op_name, "div") or std.mem.eql(u8, op_name, "/")) {
                    try instrs.append(self.allocator, .{ .div = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else if (std.mem.eql(u8, op_name, "rem")) {
                    // reste tronque (signe du dividende), comme @rem
                    try instrs.append(self.allocator, .{ .rem = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else {
                    // `%` / `mod` : reste PLANCHER (signe du diviseur), comme @mod de l'interp.
                    //   r = lhs rem rhs ; ajuste = (r != 0) && (r<0) != (rhs<0) ; dest = r + ajuste*rhs
                    const r = self.newReg();
                    try instrs.append(self.allocator, .{ .rem = .{ .dest = r, .lhs = lhs, .rhs = rhs } });
                    const zero = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = zero, .value = 0 } });
                    const one = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
                    const r_neg = self.newReg();
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = r_neg, .lhs = r, .rhs = zero } });
                    const b_neg = self.newReg();
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = b_neg, .lhs = rhs, .rhs = zero } });
                    const diff = self.newReg();
                    try instrs.append(self.allocator, .{ .sub = .{ .dest = diff, .lhs = r_neg, .rhs = b_neg } });
                    const diff2 = self.newReg();
                    try instrs.append(self.allocator, .{ .mul = .{ .dest = diff2, .lhs = diff, .rhs = diff } });
                    const r_zero = self.newReg();
                    try instrs.append(self.allocator, .{ .cmp_eq = .{ .dest = r_zero, .lhs = r, .rhs = zero } });
                    const nz = self.newReg();
                    try instrs.append(self.allocator, .{ .sub = .{ .dest = nz, .lhs = one, .rhs = r_zero } });
                    const adj = self.newReg();
                    try instrs.append(self.allocator, .{ .mul = .{ .dest = adj, .lhs = nz, .rhs = diff2 } });
                    const adj_b = self.newReg();
                    try instrs.append(self.allocator, .{ .mul = .{ .dest = adj_b, .lhs = adj, .rhs = rhs } });
                    try instrs.append(self.allocator, .{ .add = .{ .dest = dest, .lhs = r, .rhs = adj_b } });
                }
                return dest;
            }

            // band / bor / shl / shr (sur i64). Semantique de l'interp : shl/shr avec un compte
            // hors [0,63] valent 0 ; shr est arithmetique. Les backends masquent le compte
            // a 6 bits : on le garde ici (ok = 0<=b<64, compte masque, resultat * ok).
            if (args.len == 2 and (std.mem.eql(u8, op_name, "band") or std.mem.eql(u8, op_name, "bor") or
                std.mem.eql(u8, op_name, "shl") or std.mem.eql(u8, op_name, "shr")))
            {
                const lhs = try self.compileExpr(store, args[0], target_block, locals);
                const rhs = try self.compileExpr(store, args[1], target_block, locals);
                const instrs = &self.blocks.items[target_block.*].instrs;
                const dest = self.newReg();
                if (std.mem.eql(u8, op_name, "band")) {
                    try instrs.append(self.allocator, .{ .band = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else if (std.mem.eql(u8, op_name, "bor")) {
                    try instrs.append(self.allocator, .{ .bor = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                } else {
                    const zero = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = zero, .value = 0 } });
                    const one = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
                    const c64 = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = c64, .value = 64 } });
                    const c63 = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = c63, .value = 63 } });
                    const lt64 = self.newReg();
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = lt64, .lhs = rhs, .rhs = c64 } });
                    const neg = self.newReg();
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = neg, .lhs = rhs, .rhs = zero } });
                    const nonneg = self.newReg();
                    try instrs.append(self.allocator, .{ .sub = .{ .dest = nonneg, .lhs = one, .rhs = neg } });
                    const ok = self.newReg();
                    try instrs.append(self.allocator, .{ .mul = .{ .dest = ok, .lhs = lt64, .rhs = nonneg } });
                    const cnt = self.newReg();
                    try instrs.append(self.allocator, .{ .band = .{ .dest = cnt, .lhs = rhs, .rhs = c63 } });
                    const sh = self.newReg();
                    if (std.mem.eql(u8, op_name, "shl")) {
                        try instrs.append(self.allocator, .{ .shl = .{ .dest = sh, .lhs = lhs, .rhs = cnt } });
                    } else {
                        try instrs.append(self.allocator, .{ .shr = .{ .dest = sh, .lhs = lhs, .rhs = cnt } });
                    }
                    try instrs.append(self.allocator, .{ .mul = .{ .dest = dest, .lhs = sh, .rhs = ok } });
                }
                return dest;
            }

            if (std.mem.eql(u8, op_name, "__mir_load_at") and (args.len == 2 or args.len == 3)) {
                const p_in = try self.compileExpr(store, args[0], target_block, locals);
                const off_node = store.get(args[1]);
                if (off_node.tag != .lit) return error.UnsupportedExpr;
                const off_val = switch (store.lits.items[off_node.aux]) {
                    .int => |v| v,
                    else => return error.UnsupportedExpr,
                };
                const dest = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                    .load_at = .{ .dest = dest, .base = p_in, .offset = @intCast(off_val) },
                });
                if (args.len == 3) {
                    const kn = store.get(args[2]);
                    if (kn.tag != .lit) return error.UnsupportedExpr;
                    const kv = switch (store.lits.items[kn.aux]) {
                        .int => |v| v,
                        else => return error.UnsupportedExpr,
                    };
                    if (kv == 1 or kv == 2) try self.reg_kinds.put(self.allocator, dest, @enumFromInt(@as(u8, @intCast(kv))));
                }
                return dest;
            }

            // Appel de fonction utilisateur ou constructeur ADT n-aire
            if (self.engine) |engine| {
                if (if (isHeapTaglessCtor(engine, op_name)) null else engine.fns.get(op_name)) |fd| {
                    if (fd.ctor_arity) |arity| {
                        if (arity > 0 and args.len == arity) {
                            const tag = fd.ctor_tag orelse return error.UnsupportedExpr;
                            const dest = self.newReg();
                            const total_bytes: u32 = @as(u32, arity + 1) * 8;
                            try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                                .alloc = .{ .dest = dest, .size = total_bytes },
                            });
                            const tag_reg = self.newReg();
                            try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                                .const_int = .{ .dest = tag_reg, .value = @intCast(tag) },
                            });
                            try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                                .store_at = .{ .base = dest, .offset = 0, .src = tag_reg },
                            });
                            for (args, 0..) |arg, k| {
                                const arg_reg = try self.compileExpr(store, arg, target_block, locals);
                                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                                    .store_at = .{ .base = dest, .offset = @intCast((k + 1) * 8), .src = arg_reg },
                                });
                            }
                            return dest;
                        }
                    }
                }
                if (engine.fns.get(op_name) != null) {
                    var arg_regs = std.ArrayListUnmanaged(Id){};
                    defer arg_regs.deinit(self.allocator);
                    for (args) |arg| {
                        const arg_reg = try self.compileExpr(store, arg, target_block, locals);
                        try arg_regs.append(self.allocator, arg_reg);
                    }
                    const dest = self.newReg();
                    const name_sym = op_sym;
                    const arg_slice = try self.allocator.dupe(Id, arg_regs.items);
                    errdefer self.allocator.free(arg_slice);
                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                        .call_user = .{ .dest = dest, .name = name_sym, .args = arg_slice },
                    });
                    _ = try self.attachDeclaredCallResultMetadata(store, name_sym, dest);
                    return dest;
                }
            }

            // G.32 : magic @argv — lit argv[N] (char*).
            // Charge le global heaven_argv, offset = N*8, load_at 0.
            if (std.mem.eql(u8, op_name, "@argv") and args.len == 1) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                if (self.argv_sym == null) {
                    self.argv_sym = try store_ref.interner.intern("heaven_argv");
                }
                const idx = try self.compileExpr(store, args[0], target_block, locals);
                const instrs = &self.blocks.items[target_block.*].instrs;
                const eight = self.newReg();
                try instrs.append(self.allocator, .{ .const_int = .{ .dest = eight, .value = 8 } });
                const off = self.newReg();
                try instrs.append(self.allocator, .{ .mul = .{ .dest = off, .lhs = idx, .rhs = eight } });
                const argv_ptr = self.newReg();
                try instrs.append(self.allocator, .{ .load = .{ .dest = argv_ptr, .sym = self.argv_sym.? } });
                const ptr = self.newReg();
                try instrs.append(self.allocator, .{ .add = .{ .dest = ptr, .lhs = argv_ptr, .rhs = off } });
                const dest = self.newReg();
                try instrs.append(self.allocator, .{ .load_at = .{ .dest = dest, .base = ptr, .offset = 0 } });
                return dest;
            }

            // Appel externe : convention de nommage `@nom`.
            // Résolu à l'édition de liens (libc, crt).
            if (op_name.len > 0 and op_name[0] == '@') {
                var arg_regs = std.ArrayListUnmanaged(Id){};
                defer arg_regs.deinit(self.allocator);
                for (args) |arg| {
                    const arg_reg = try self.compileExpr(store, arg, target_block, locals);
                    try arg_regs.append(self.allocator, arg_reg);
                }
                const dest = self.newReg();
                const name_sym = op_sym;
                const arg_slice = try self.allocator.dupe(Id, arg_regs.items);
                errdefer self.allocator.free(arg_slice);
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                    .extern_call = .{ .dest = dest, .name = name_sym, .args = arg_slice },
                });
                _ = try self.attachDeclaredCallResultMetadata(store, name_sym, dest);
                return dest;
            }

            if (std.mem.eql(u8, op_name, "string_length") and args.len == 1) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                const arg_reg = try self.compileExpr(store, args[0], target_block, locals);
                return emitExternCall(self, store_ref, "strlen", &.{arg_reg}, target_block.*);
            }
            // `(let nom val)` : forme top-level pour lier une variable globale.
            if (std.mem.eql(u8, op_name, "let") and args.len == 2) {
                const name_node = store.get(args[0]);
                if (name_node.tag == .sym) {
                    const val_reg = try self.compileExpr(store, args[1], target_block, locals);
                    // Émettre un store global pour que l'interpréteur MIR puisse le charger
                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                        .store = .{ .sym = name_node.payload, .src = val_reg },
                    });
                    return val_reg;
                }
            }
            // `(let nom val corps)` : magic de l'interpreteur (forme produite par
            // `f x = let r = v in corps` sans parentheses). Meme abaissement que
            // `((lambda nom corps) val)` : valeur, liaison locale, corps. `let _`
            // (trou) evalue la valeur pour son effet et ne lie rien.
            if (std.mem.eql(u8, op_name, "let") and args.len == 3) {
                const name_node = store.get(args[0]);
                const mid_node = store.get(args[1]);
                const is_eq = mid_node.tag == .sym and std.mem.eql(u8, store.interner.resolve(mid_node.payload), "=");
                
                if (is_eq and name_node.tag == .sym) {
                    // C'est (let x = 10) : forme top-level pour lier une variable globale.
                    const val_reg = try self.compileExpr(store, args[2], target_block, locals);
                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{
                        .store = .{ .sym = name_node.payload, .src = val_reg },
                    });
                    return val_reg;
                }
                
                if (!is_eq and (name_node.tag == .sym or name_node.tag == .hole)) {
                    // C'est (let nom val corps)
                    if (name_node.tag == .sym) if (asLambda(store, args[1])) |lam| {
                        const marker = try bindClosure(self, store, lam, target_block.*, locals);
                        var cl_locals = try locals.clone();
                        defer cl_locals.deinit();
                        try cl_locals.put(name_node.payload, marker);
                        return try self.compileExpr(store, args[2], target_block, cl_locals);
                    };
                    const val_reg = try self.compileExpr(store, args[1], target_block, locals);
                    if (name_node.tag == .hole) {
                        return try self.compileExpr(store, args[2], target_block, locals);
                    }
                    var let_locals = try locals.clone();
                    defer let_locals.deinit();
                    try let_locals.put(name_node.payload, val_reg);
                    return try self.compileExpr(store, args[2], target_block, let_locals);
                }
            }
            // Memoire brute et chaines dynamiques (string_substring de la stdlib).
            // Les trois "unit" (poke_byte, raw_free) rendent 0 en natif.
            const raw_prims = [_]struct { name: []const u8, arity: usize, ext: []const u8 }{
                .{ .name = "raw_alloc", .arity = 1, .ext = "__raw_alloc" },
                .{ .name = "raw_free", .arity = 2, .ext = "__raw_free" },
                .{ .name = "poke_byte", .arity = 3, .ext = "__poke_byte" },
                .{ .name = "memset", .arity = 3, .ext = "__memset" },
                .{ .name = "string_of_bytes", .arity = 2, .ext = "__str_of_bytes" },
            };
            for (raw_prims) |rp| {
                if (std.mem.eql(u8, op_name, rp.name) and args.len == rp.arity) {
                    const store_ref = self.store orelse return error.UnsupportedExpr;
                    var regs: [3]Id = undefined;
                    for (args, 0..) |a, k| regs[k] = try self.compileExpr(store, a, target_block, locals);
                    return emitExternCall(self, store_ref, rp.ext, regs[0..rp.arity], target_block.*);
                }
            }
            // string_ptr : une chaine est deja son adresse en natif -> identite.
            if (std.mem.eql(u8, op_name, "string_ptr") and args.len == 1) {
                return try self.compileExpr(store, args[0], target_block, locals);
            }
            // peek_byte p i : octet non signe a p+i, sans test de borne
            // (meme semantique que l'interpreteur).
            if (std.mem.eql(u8, op_name, "peek_byte") and args.len == 2) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                const p_reg = try self.compileExpr(store, args[0], target_block, locals);
                const i_reg = try self.compileExpr(store, args[1], target_block, locals);
                return emitExternCall(self, store_ref, "__peek_byte", &.{ p_reg, i_reg }, target_block.*);
            }
            // peek_int64 p o : mot 64 bits signe a p + o*8 — index par ELEMENT
            // (comme l'interpreteur engine_expr, pas par octet comme peek_byte).
            // Debloque smap_e_val (core/std/hashmap.hvn).
            if (std.mem.eql(u8, op_name, "peek_int64") and args.len == 2) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                const p_reg = try self.compileExpr(store, args[0], target_block, locals);
                const o_reg = try self.compileExpr(store, args[1], target_block, locals);
                return emitExternCall(self, store_ref, "__peek_int64", &.{ p_reg, o_reg }, target_block.*);
            }
            // poke_int64 p o v : ecrit 8 octets a p + o*8 ; rend 0 (unit),
            // comme poke_byte / raw_free en natif.
            if (std.mem.eql(u8, op_name, "poke_int64") and args.len == 3) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                const p_reg = try self.compileExpr(store, args[0], target_block, locals);
                const o_reg = try self.compileExpr(store, args[1], target_block, locals);
                const v_reg = try self.compileExpr(store, args[2], target_block, locals);
                return emitExternCall(self, store_ref, "__poke_int64", &.{ p_reg, o_reg, v_reg }, target_block.*);
            }
            // raw_syscall6 n a1..a6 : syscall Linux brut (Path A, engine_expr).
            // Les arguments passent par un helper ; hors Linux le prelude reste
            // un rejet honnete (trap WASM, -1 via platform.intrinsics sinon).
            if (std.mem.eql(u8, op_name, "raw_syscall6") and args.len == 7) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                var sc_regs: [7]Id = undefined;
                for (args, 0..) |a, k| sc_regs[k] = try self.compileExpr(store, a, target_block, locals);
                return emitExternCall(self, store_ref, "__raw_syscall6", sc_regs[0..7], target_block.*);
            }
            // raw_syscall n a1 a2 a3 : forme a trois arguments (engine_expr), les
            // trois derniers registres du syscall valent 0. Meme helper que raw_syscall6.
            if (std.mem.eql(u8, op_name, "raw_syscall") and args.len == 4) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                var sc_regs: [7]Id = undefined;
                for (args, 0..) |a, k| sc_regs[k] = try self.compileExpr(store, a, target_block, locals);
                for (4..7) |k| {
                    const z = self.newReg();
                    try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_int = .{ .dest = z, .value = 0 } });
                    sc_regs[k] = z;
                }
                return emitExternCall(self, store_ref, "__raw_syscall6", sc_regs[0..7], target_block.*);
            }
            if (std.mem.eql(u8, op_name, "string_concat") and args.len == 2) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                const a_reg = try self.compileExpr(store, args[0], target_block, locals);
                const b_reg = try self.compileExpr(store, args[1], target_block, locals);
                return emitExternCall(self, store_ref, "__strcat", &.{ a_reg, b_reg }, target_block.*);
            }
            if (std.mem.eql(u8, op_name, "int_to_string") and args.len == 1) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                const n_reg = try self.compileExpr(store, args[0], target_block, locals);
                return emitExternCall(self, store_ref, "__int_to_string", &.{n_reg}, target_block.*);
            }

            // perform "Print" e : effet d'impression compile nativement —
            // write(1) de l'entier puis du "\n". Seul label supporte :
            // fail-closed, les autres labels restent UnsupportedOp (refus
            // explicite, pas d'effet silencieux). Chaine statique refusee
            // (isStaticString) : pas d'echo d'adresse. Rend 0 (~unit),
            // comme le handler interp qui resume unit (core/io.hvn).
            // WASM : pas de cible raw_syscall — skip documente (run.sh).
            if (std.mem.eql(u8, op_name, "perform") and args.len == 2) {
                const lbl_node = store.get(args[0]);
                if (lbl_node.tag != .lit) return error.UnsupportedOp;
                const lbl_lit = store.lits.items[lbl_node.aux];
                switch (lbl_lit) {
                    .str => |sym| {
                        if (!std.mem.eql(u8, store.interner.resolve(sym), "Print")) return error.UnsupportedOp;
                    },
                    else => return error.UnsupportedOp,
                }
                const store_ref = self.store orelse return error.UnsupportedExpr;
                if (isStaticString(store, args[1])) return error.UnsupportedOp;
                const n = try self.compileExpr(store, args[1], target_block, locals);
                const s = try emitExternCall(self, store_ref, "__int_to_string", &.{n}, target_block.*);
                const l = try emitExternCall(self, store_ref, "strlen", &.{s}, target_block.*);
                const w = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_int = .{ .dest = w, .value = 1 } });
                const z = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_int = .{ .dest = z, .value = 0 } });
                _ = try emitExternCall(self, store_ref, "__raw_syscall6", &.{ w, w, s, l, z, z, z }, target_block.*);
                const nl_idx: u32 = @intCast(self.str_pool.items.len);
                try self.str_pool.append(self.allocator, "\n");
                const nl = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .const_str = .{ .dest = nl, .sym = nl_idx } });
                _ = try emitExternCall(self, store_ref, "__raw_syscall6", &.{ w, w, nl, w, z, z, z }, target_block.*);
                return z;
            }
            if (std.mem.eql(u8, op_name, "str_eq") and args.len == 2) {
                const store_ref = self.store orelse return error.UnsupportedExpr;
                const a_reg = try self.compileExpr(store, args[0], target_block, locals);
                const b_reg = try self.compileExpr(store, args[1], target_block, locals);
                return emitExternCall(self, store_ref, "__streq", &.{ a_reg, b_reg }, target_block.*);
            }

            // int_eq a b : egalite d'entiers garantie par le programmeur (cle de table, compteur).
            if (std.mem.eql(u8, op_name, "int_eq") and args.len == 2) {
                const lhs = try self.compileExpr(store, args[0], target_block, locals);
                const rhs = try self.compileExpr(store, args[1], target_block, locals);
                const dest = self.newReg();
                try self.blocks.items[target_block.*].instrs.append(self.allocator, .{ .cmp_eq = .{ .dest = dest, .lhs = lhs, .rhs = rhs } });
                return dest;
            }

            if (args.len == 2) {
                const lhs = try self.compileExpr(store, args[0], target_block, locals);
                const rhs = try self.compileExpr(store, args[1], target_block, locals);
                const dest = self.newReg();
                const op: Instr = if (std.mem.eql(u8, op_name, "+"))
                    .{ .add = .{ .dest = dest, .lhs = lhs, .rhs = rhs } }
                else if (std.mem.eql(u8, op_name, "-"))
                    .{ .sub = .{ .dest = dest, .lhs = lhs, .rhs = rhs } }
                else if (std.mem.eql(u8, op_name, "*"))
                    .{ .mul = .{ .dest = dest, .lhs = lhs, .rhs = rhs } }
                else if (std.mem.eql(u8, op_name, "/"))
                    .{ .div = .{ .dest = dest, .lhs = lhs, .rhs = rhs } }
                else if (std.mem.eql(u8, op_name, "<"))
                    .{ .cmp_lt = .{ .dest = dest, .lhs = lhs, .rhs = rhs } }
                else if (std.mem.eql(u8, op_name, "=") or std.mem.eql(u8, op_name, "=="))
                    .{ .cmp_eq = .{ .dest = dest, .lhs = lhs, .rhs = rhs } }
                else if (std.mem.eql(u8, op_name, "!=")) blk: {
                    const eq = self.newReg();
                    const instrs = &self.blocks.items[target_block.*].instrs;
                    try instrs.append(self.allocator, .{ .cmp_eq = .{ .dest = eq, .lhs = lhs, .rhs = rhs } });
                    const one = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
                    break :blk .{ .sub = .{ .dest = dest, .lhs = one, .rhs = eq } };
                }
                else if (std.mem.eql(u8, op_name, ">"))
                    .{ .cmp_lt = .{ .dest = dest, .lhs = rhs, .rhs = lhs } }
                else if (std.mem.eql(u8, op_name, "<=")) blk: {
                    // x <= y  ≡  not(y < x)  →  1 - cmp_lt(y,x)
                    const lt = self.newReg();
                    const instrs = &self.blocks.items[target_block.*].instrs;
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = lt, .lhs = rhs, .rhs = lhs } });
                    const one = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
                    break :blk .{ .sub = .{ .dest = dest, .lhs = one, .rhs = lt } };
                }
                else if (std.mem.eql(u8, op_name, ">=")) blk: {
                    // x >= y  ≡  not(x < y)
                    const lt = self.newReg();
                    const instrs = &self.blocks.items[target_block.*].instrs;
                    try instrs.append(self.allocator, .{ .cmp_lt = .{ .dest = lt, .lhs = lhs, .rhs = rhs } });
                    const one = self.newReg();
                    try instrs.append(self.allocator, .{ .const_int = .{ .dest = one, .value = 1 } });
                    break :blk .{ .sub = .{ .dest = dest, .lhs = one, .rhs = lt } };
                }
                else {
                    tracePrint("[MIR] UnsupportedOp op={s} argc={d}\n", .{ op_name, args.len });
                    return error.UnsupportedOp;
                };
                try self.blocks.items[target_block.*].instrs.append(self.allocator, op);
                return dest;
            }
            if (platform.hasEnvVar("HEAVEN_DEBUG")) tracePrint("[MIR] UnsupportedExpr call op={s} argc={d}\n", .{ op_name, args.len });
            return error.UnsupportedExpr;
        },
        .lambda => {
            // C1 : lambda en position valeur (corps de fonction, argument) => closure echappante.
            if (asLambda(store, id)) |lam| {
                const m = try bindClosure(self, store, lam, target_block.*, locals);
                const ci = self.findClos(m).?;
                return try materializeClosure(self, store, ci.fn_sym, ci.caps, ci.nparams, target_block);
            }
            return error.UnsupportedExpr;
        },
        else => {
            if (platform.hasEnvVar("HEAVEN_DEBUG")) tracePrint("[MIR] UnsupportedExpr other expr tag={d} ({s}), id={d}\n", .{ @intFromEnum(node.tag), @tagName(node.tag), id });
            return error.UnsupportedExpr;
        },
    }
}

pub fn compileIf(self: *MirFunction, store: *Store, cond_id: Reg, then_id: Reg, else_id: Reg, entry_block: BlockId, current_block: *BlockId, locals: std.AutoHashMap(u32, Reg)) MirError!Id {
    var b_entry = entry_block;
    const cond_val = try self.compileExpr(store, cond_id, &b_entry, locals);
    const then_block = try self.newBlock();
    const else_block = try self.newBlock();
    const merge_block = try self.newBlock();

    self.blocks.items[b_entry].terminator = .{ .branch = .{ .cond = cond_val, .then_block = then_block, .else_block = else_block } };

    var b_then = then_block;
    const then_val = try self.compileExpr(store, then_id, &b_then, locals);
    // Si le bloc courant de la branche then ne s'est pas déjà terminé (par un break/ret), on jump au merge
    if (std.meta.activeTag(self.blocks.items[b_then].terminator) == .fallthrough) {
        self.blocks.items[b_then].terminator = .{ .jump = merge_block };
    }

    var b_else = else_block;
    const else_val = try self.compileExpr(store, else_id, &b_else, locals);
    if (self.blocks.items[b_else].terminator == .fallthrough) {
        self.blocks.items[b_else].terminator = .{ .jump = merge_block };
    }

    const phi_dest = self.newReg();
    // Ne collecter que les blocs terminaux qui jumpent vers merge_block
    var incoming = std.ArrayListUnmanaged(PhiEntry){};
    defer incoming.deinit(self.allocator);

    if (std.meta.activeTag(self.blocks.items[b_then].terminator) == .jump and self.blocks.items[b_then].terminator.jump == merge_block) {
        try incoming.append(self.allocator, .{ .value = then_val, .block = b_then });
    }
    if (std.meta.activeTag(self.blocks.items[b_else].terminator) == .jump and self.blocks.items[b_else].terminator.jump == merge_block) {
        try incoming.append(self.allocator, .{ .value = else_val, .block = b_else });
    }

    // S'il y a au moins un incoming, on crée un phi ; on laisse merge_block en fallthrough
    // pour permettre la poursuite dans une expression englobante.
    if (incoming.items.len > 0) {
        const incoming_copy = try self.allocator.dupe(PhiEntry, incoming.items);
        errdefer self.allocator.free(incoming_copy);
        try self.blocks.items[merge_block].instrs.append(self.allocator, .{ .phi = .{ .dest = phi_dest, .incoming = incoming_copy } });
        _ = try self.propagatePhiMetadata(phi_dest, incoming.items);
    } else {
        try self.blocks.items[merge_block].instrs.append(self.allocator, .{ .const_int = .{ .dest = phi_dest, .value = 0 } });
    }

    current_block.* = merge_block;
    return phi_dest;
}

pub fn compileWhile(self: *MirFunction, store: *Store, cond_id: Reg, body_id: Reg, entry_block: BlockId, locals: std.AutoHashMap(u32, Reg)) MirError!Id {
    const cond_block = try self.newBlock();
    const body_block = try self.newBlock();
    const exit_block = try self.newBlock();

    // Sauvegarder l'état de la boucle parente
    const old_exit = self.loop_exit_block;
    const old_break_values_len = self.break_values.items.len;

    self.loop_exit_block = exit_block;

    self.blocks.items[entry_block].terminator = .{ .jump = cond_block };

    var b_cond = cond_block;
    const cond_val = try self.compileExpr(store, cond_id, &b_cond, locals);

    // Valeur de sortie normale (condition fausse). Doit figurer
    // comme incoming du phi de sortie si des breaks existent : le
    // CFG a un arc cond_block -> exit_block (else du branch), et
    // QBE exige que TOUS les predecesseurs reels d'un bloc
    // apparaissent dans ses phis ("predecessors not matched").
    const normal_exit_reg = self.newReg();
    try self.blocks.items[cond_block].instrs.append(self.allocator, .{ .const_int = .{ .dest = normal_exit_reg, .value = 0 } });

    self.blocks.items[cond_block].terminator = .{ .branch = .{ .cond = cond_val, .then_block = body_block, .else_block = exit_block } };

    var b_body = body_block;
    _ = try self.compileExpr(store, body_id, &b_body, locals);
    // Si le corps ne s'est pas terminé par un break, on reboucle depuis le bloc courant final
    if (self.blocks.items[b_body].terminator == .fallthrough) {
        self.blocks.items[b_body].terminator = .{ .jump = cond_block };
    }

    // Collecter les valeurs de break pour le phi à la sortie
    const break_entries = self.break_values.items[old_break_values_len..];
    const phi_dest = self.newReg();

    if (break_entries.len > 0) {
        // Phi de sortie : tous les breaks + la sortie normale
        // (condition fausse -> 0).
        var incoming = std.ArrayList(PhiEntry).empty;
        defer incoming.deinit(self.allocator);
        try incoming.appendSlice(self.allocator, break_entries);
        try incoming.append(self.allocator, .{ .value = normal_exit_reg, .block = cond_block });

        const incoming_copy = try self.allocator.dupe(PhiEntry, incoming.items);
        errdefer self.allocator.free(incoming_copy);
        try self.blocks.items[exit_block].instrs.append(self.allocator, .{ .phi = .{ .dest = phi_dest, .incoming = incoming_copy } });
        // The normal exit currently contributes an untyped sentinel zero, so
        // propagation succeeds only if every incoming path has a real contract.
        _ = try self.propagatePhiMetadata(phi_dest, incoming.items);
    } else {
        // Pas de break, retourner 0
        try self.blocks.items[exit_block].instrs.append(self.allocator, .{ .const_int = .{ .dest = phi_dest, .value = 0 } });
    }

    self.blocks.items[exit_block].terminator = .{ .ret = phi_dest };

    // Restaurer l'état de la boucle parente
    self.break_values.shrinkRetainingCapacity(old_break_values_len);
    self.loop_exit_block = old_exit;

    return phi_dest;
}

pub fn compileBreak(self: *MirFunction, store: *Store, value_expr_id: Reg, target_block: BlockId, locals: std.AutoHashMap(u32, Reg)) MirError!Id {
    const exit_block = self.loop_exit_block orelse return error.BreakOutsideLoop;
    var b_target = target_block;
    const val_reg = try self.compileExpr(store, value_expr_id, &b_target, locals);

    // Enregistrer la valeur de break pour le phi à la sortie depuis le bloc courant final
    try self.break_values.append(self.allocator, .{ .value = val_reg, .block = b_target });

    // Sauter au bloc de sortie de la boucle
    self.blocks.items[b_target].terminator = .{ .jump = exit_block };
    return val_reg;
}

pub fn compilePow(
    self: *MirFunction,
    store: *Store,
    base_id: Id,
    exp_id: Id,
    current_block: *BlockId,
    locals: std.AutoHashMap(u32, Reg),
) MirError!Reg {
    var b_entry = current_block.*;
    const base_val = try self.compileExpr(store, base_id, &b_entry, locals);
    const exp_val = try self.compileExpr(store, exp_id, &b_entry, locals);

    // Operand compilation may itself create control-flow blocks (for example,
    // an `if` expression). The power loop must start at the final continuation.
    const entry_block = b_entry;
    const acc0 = self.newReg();
    try self.blocks.items[entry_block].instrs.append(self.allocator, .{
        .const_int = .{ .dest = acc0, .value = 1 },
    });

    const hdr_block = try self.newBlock();
    const body_block = try self.newBlock();
    const exit_block = try self.newBlock();

    self.blocks.items[entry_block].terminator = .{ .jump = hdr_block };

    const cur_acc = self.newReg();
    const cur_exp = self.newReg();
    const acc_next = self.newReg();
    const exp_next = self.newReg();

    const hdr_acc_in = try self.allocator.dupe(PhiEntry, &.{
        .{ .value = acc0, .block = entry_block },
        .{ .value = acc_next, .block = body_block },
    });
    errdefer self.allocator.free(hdr_acc_in);
    try self.blocks.items[hdr_block].instrs.append(self.allocator, .{
        .phi = .{ .dest = cur_acc, .incoming = hdr_acc_in },
    });

    const hdr_exp_in = try self.allocator.dupe(PhiEntry, &.{
        .{ .value = exp_val, .block = entry_block },
        .{ .value = exp_next, .block = body_block },
    });
    errdefer self.allocator.free(hdr_exp_in);
    try self.blocks.items[hdr_block].instrs.append(self.allocator, .{
        .phi = .{ .dest = cur_exp, .incoming = hdr_exp_in },
    });

    const zero = self.newReg();
    try self.blocks.items[hdr_block].instrs.append(self.allocator, .{
        .const_int = .{ .dest = zero, .value = 0 },
    });
    const cond = self.newReg();
    try self.blocks.items[hdr_block].instrs.append(self.allocator, .{
        .cmp_lt = .{ .dest = cond, .lhs = zero, .rhs = cur_exp },
    });
    self.blocks.items[hdr_block].terminator = .{ .branch = .{
        .cond = cond,
        .then_block = body_block,
        .else_block = exit_block,
    } };

    try self.blocks.items[body_block].instrs.append(self.allocator, .{
        .mul = .{ .dest = acc_next, .lhs = cur_acc, .rhs = base_val },
    });
    const one = self.newReg();
    try self.blocks.items[body_block].instrs.append(self.allocator, .{
        .const_int = .{ .dest = one, .value = 1 },
    });
    try self.blocks.items[body_block].instrs.append(self.allocator, .{
        .sub = .{ .dest = exp_next, .lhs = cur_exp, .rhs = one },
    });
    self.blocks.items[body_block].terminator = .{ .jump = hdr_block };

    self.blocks.items[exit_block].terminator = .fallthrough;
    // The loop exit is the continuation of the enclosing expression. Keep
    // the caller cursor in sync so later instructions are not appended to
    // the already-terminated entry block and the exit is not left orphaned.
    current_block.* = exit_block;
    return cur_acc;
}


/// Vrai si l'expression est statiquement un scalaire (entier, booleen, constructeur nullaire,
/// resultat d'une operation arithmetique ou d'une comparaison). Comparer un tel operande a
/// n'importe quelle valeur par `cmp_eq` est correct : un scalaire n'est egal qu'a lui-meme.
pub fn eqKnownScalarImpl(self: *MirFunction, store: *Store, id: Id) bool {
    const n = store.get(id);
    switch (n.tag) {
        .lit => return switch (store.lits.items[n.aux]) {
            .int, .boolean => true,
            else => false,
        },
        .true, .false => return true,
        .sym => {
            const eng = self.engine orelse return false;
            const name = store.interner.resolve(n.payload);
            const fd = eng.fns.get(name) orelse return false;
            return (fd.ctor_arity orelse 1) == 0 and fd.ctor_tag != null;
        },
        else => {},
    }
    var buf: [8]Id = undefined;
    const u = MirFunction.unwindCurriedApply(store, id, &buf) orelse return false;
    const h = store.interner.resolve(u.head_sym);
    inline for (.{ "+", "-", "*", "/", "%", "add", "sub", "mul", "div", "rem", "mod", "<", ">", "<=", ">=", "lt", "gt", "le", "ge", "=", "==", "!=", "eq", "neq", "string_length", "peek_byte", "int_eq", "str_eq" }) |name| {
        if (std.mem.eql(u8, h, name)) return true;
    }
    return false;
}

/// Nature statique d'une variable locale liee a un champ de constructeur type
/// (`data D = C Int String`) : `int`, `str`, ou `unknown` pour tout le reste.
/// Les types declares dans un `data` sont crus tels quels (comme le moteur AST).
fn localKind(self: *MirFunction, store: *Store, id: Id, locals: std.AutoHashMap(u32, Reg)) engine_mod.FieldKind {
    const n = store.get(id);
    if (n.tag != .sym) return .unknown;
    const reg = locals.get(n.payload) orelse return .unknown;
    return self.reg_kinds.get(reg) orelse .unknown;
}

/// Vrai si l'expression est statiquement une chaine : litteral, ou appel d'une
/// primitive qui rend une chaine.
pub fn isStaticString(store: *Store, id: Id) bool {
    const n = store.get(id);
    if (n.tag == .lit) return store.lits.items[n.aux] == .str;
    var buf: [8]Id = undefined;
    const u = MirFunction.unwindCurriedApply(store, id, &buf) orelse return false;
    const h = store.interner.resolve(u.head_sym);
    // `a + b` concatene des que l'un des operandes est une chaine (comme l'AST).
    if (u.len == 2 and (std.mem.eql(u8, h, "+") or std.mem.eql(u8, h, "add"))) {
        return isStaticString(store, buf[0]) or isStaticString(store, buf[1]);
    }
    inline for (.{ "string_concat", "int_to_string", "string_of_bytes", "string_substring" }) |name| {
        if (std.mem.eql(u8, h, name)) return true;
    }
    return false;
}
