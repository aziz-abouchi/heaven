//! MIR → QBE IL : émetteur (jalon M3 — docs/BACKENDS.md).
//! Contrat : docs/MIR_CONTRACT.md. Lecture seule de MirFunction.
//! call_user hors fn_defs → error.UnsupportedCall (jamais de repli
//! silencieux sur l'interprète). Le wrapper $main printf le résultat
//! (exit code = 8 bits, insuffisant pour un i64).

const std = @import("std");
const platform = @import("platform");
const platform = @import("platform");

const mir = @import("mir");

const MirFunction = mir.MirFunction;
const FnDef = mir.FnDef;
const Instr = mir.Instr;
const BlockId = mir.BlockId;
const Reg = mir.Reg;
const BasicBlock = mir.BasicBlock;

/// Émet l'IL complet : globals, une fonction par fn_def (locales),
/// $heaven_main (le MIR root), $main exporté qui printf le résultat.

fn collectUnresolvedFrom(
    f: *const MirFunction,
    defs: *const std.AutoHashMap(u32, FnDef),
    out: *std.AutoHashMap(u32, void),
) !void {
    for (f.blocks.items) |*blk| {
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .call_user => |c| {
                    if (!defs.contains(c.name)) {
                        try out.put(c.name, {});
                    }
                },
                // C1 : une reference de fonction vers une fonction absente est rejetee comme un appel.
                .fn_ref => |c| {
                    if (!defs.contains(c.name)) try out.put(c.name, {});
                },
                else => {},
            }
        }
    }
}

fn collectUnresolvedCalls(root: *const MirFunction, out: *std.AutoHashMap(u32, void)) !void {
    const defs = &root.fn_defs;
    try collectUnresolvedFrom(root, defs, out);
    var it = defs.valueIterator();
    while (it.next()) |def| {
        try collectUnresolvedFrom(&def.fn_mir, defs, out);
    }
}

pub fn emitQbe(allocator: std.mem.Allocator, root: *const MirFunction) ![]u8 {
    return emitQbeLoop(allocator, root, 1);
}

/// Variante avec boucle dans le wrapper $main. Genere un binaire qui
/// execute le corps `loop_count` fois avant de printf. Pour compatibilite,
/// `loop_count == 0` est normalise au meme comportement que `1` : une
/// execution. Les mesures doivent donc enregistrer le compte effectif.
/// Utile pour amortir fork+exec lors des mesures energie/temperature.
pub fn emitQbeLoop(
    allocator: std.mem.Allocator,
    root: *const MirFunction,
    loop_count: u32,
) ![]u8 {
    const no_libc = platform.hasEnvVar("HEAVEN_NO_LIBC");
    try validateLoopCount(loop_count, no_libc);
    try validateCfgBlockReferencesModule(root);

    // Fail-fast : verifier tous les call_user AVANT d'ecrire un seul
    // octet. Conforme au contrat docs/MIR_CONTRACT.md §6 : un appel
    // vers une fonction hors fn_defs doit etre rejete explicitement,
    // jamais silencieusement transforme en .ssa que QBE refusera
    // avec un message obscur.
    try checkCallUsers(root);

    const ftab = try @constCast(root).collectFtab(allocator);
    defer allocator.free(ftab);

    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(allocator);
    const w = buf.writer(allocator);

    // 2026-11-12 : suppression des stubs ret 0. checkCallUsers rejette
    // désormais les call_user non résolus (contrat §6). Aucun stub n'est
    // jamais atteint ici.

    var global_set = std.AutoHashMap(u32, void).init(allocator);
    defer global_set.deinit();
    try collectGlobals(&global_set, root);
    // G.32 : émettre data $gN pour heaven_argv
    if (root.argv_sym) |av| {
        try global_set.put(av, {});
    }
    var fit = root.fn_defs.keyIterator();
    while (fit.next()) |k| {
        const fd = root.fn_defs.get(k.*).?;
        try collectGlobals(&global_set, &fd.fn_mir);
    }
    var git = global_set.keyIterator();
    while (git.next()) |g| {
        try w.print("data $g{d} = {{ l 0 }}\n", .{g.*});
    }

    var fn_names: std.ArrayList(u32) = .empty;
    defer fn_names.deinit(allocator);
    var kit = root.fn_defs.keyIterator();
    while (kit.next()) |k| {
        try fn_names.append(allocator, k.*);
    }

    if (platform.hasEnvVar("HEAVEN_SCC_DUMP")) {
        const pairs = try detectTailPairs(root, allocator);
        defer allocator.free(pairs);
        for (pairs) |p| {
            platform.debug.print("[SCC] mutual pair a={d} b={d}\n", .{ p.a, p.b });
        }
    }

    for (fn_names.items) |sym| {
        const def = root.fn_defs.get(sym).?;
        try w.print("function l $f{d}(", .{sym});
        for (def.param_regs, 0..) |_, i| {
            try w.print("{s}l %a{d}", .{ if (i > 0) ", " else "", i });
        }
        try w.writeAll(") {\n");



        try emitBody(w, &def.fn_mir, def.param_regs, sym, ftab);
        try w.writeAll("}\n");
    }

    // C1 : table de fonctions (appel indirect). Indice = position dans ftab (tri par symbole).
    if (ftab.len > 0 or root.usesIndirect()) {
        try w.writeAll("data $__ftab = { ");
        if (ftab.len == 0) try w.writeAll("l 0");
        for (ftab, 0..) |sym, i| try w.print("{s}l $f{d}", .{ if (i > 0) ", " else "", sym });
        try w.writeAll(" }\n");

        // Parallel metadata table: the runtime callee index is loaded from a
        // closure object, so static fn_ref provenance is not sufficient.
        // Store each target's actual MIR parameter count for a checked call.
        try w.writeAll("data $__fmeta = { ");
        if (ftab.len == 0) try w.writeAll("l 0");
        for (ftab, 0..) |sym, i| {
            const def = root.fn_defs.get(sym) orelse return error.UnsupportedCall;
            try w.print("{s}l {d}", .{ if (i > 0) ", " else "", def.param_regs.len });
        }
        try w.writeAll(" }\n");
    }

    // Région statique commune aux profils libc et freestanding.
    try w.writeAll(
        \\data $__heaven_data = align 16 { z 16777216 }
        \\data $__heaven_data_top = { l 0 }
        \\
        \\function l $__bump(l %n) {
        \\@start
        \\    %zero =w ceql %n, 0
        \\    jnz %zero, @one, @validate
        \\@one
        \\    %need =l copy 1
        \\    jmp @check
        \\@validate
        \\    %need =l copy %n
        \\@check
        \\    %negative =w csltl %need, 0
        \\    jnz %negative, @oom, @reserve
        \\@reserve
        \\    %old =l loadl $__heaven_data_top
        \\    %plus =l add %old, 15
        \\    %aligned =l and %plus, -16
        \\    %end =l add %aligned, %need
        \\    %wrapped =w csltl %end, %aligned
        \\    %too_big =w csgtl %end, 16777216
        \\    %bad =w or %wrapped, %too_big
        \\    jnz %bad, @oom, @ok
        \\@ok
        \\    storel %end, $__heaven_data_top
        \\    %base =l copy $__heaven_data
        \\    %ptr =l add %base, %aligned
        \\    ret %ptr
        \\@oom
        \\
    );
    // QBE hlt is a backend-defined termination trap, avoiding a libc dependency.
    try w.writeAll("    hlt\n");
    try w.writeAll("}\n\n");
    // 2026-10-30 : data segments pour les strings litterales
    for (root.str_pool.items, 0..) |bytes, i| {
        try w.print("data $str_{d} = {{ ", .{i});
        for (bytes) |b| try w.print("b {d}, ", .{b});
        try w.writeAll("b 0 }\n");
    }

    // Chaque fn_def possède son propre espace d'indices de pool.
    // Les symboles sont qualifiés par fonction pour éviter collisions
    // entre deux pools locaux dont les index commencent à zéro.
    var string_defs = root.fn_defs.iterator();
    while (string_defs.next()) |entry| {
        const owner = entry.key_ptr.*;
        for (entry.value_ptr.fn_mir.str_pool.items, 0..) |bytes, i| {
            try w.print("data $str_f{d}_{d} = {{ ", .{ owner, i });
            for (bytes) |b| try w.print("b {d}, ", .{b});
            try w.writeAll("b 0 }\n");
        }
    }
    // peek_byte : octet non signe a p+i (pas de libc).
    try w.writeAll(
        \\function l $__peek_byte(l %p, l %i) {
        \\@start
        \\    %a =l add %p, %i
        \\    %b =w loadub %a
        \\    %r =l extuw %b
        \\    ret %r
        \\}
        \\
    );
    // poke_byte p i v : ecrit l'octet bas de v a p+i ; rend 0 (unit).
    try w.writeAll(
        \\function l $__poke_byte(l %p, l %i, l %v) {
        \\@start
        \\    %a =l add %p, %i
        \\    %b =w copy %v
        \\    storeb %b, %a
        \\    ret 0
        \\}
        \\
    );
    // memset p v n : remplit n octets a p avec l'octet bas de v ; rend 0 (unit).
    try w.writeAll(
        \\function l $__memset(l %p, l %v, l %n) {
        \\@start
        \\    %b =w copy %v
        \\    %r =l call $memset(l %p, w %b, l %n)
        \\    ret 0
        \\}
        \\
    );
    // peek_int64 p o : mot 64 bits signe a p + o*8 — index par ELEMENT,
    // meme semantique que l'interpreteur (engine_expr) et que run-mir.
    try w.writeAll(
        \\function l $__peek_int64(l %p, l %o) {
        \\@start
        \\    %s =l mul %o, 8
        \\    %a =l add %p, %s
        \\    %r =l loadl %a
        \\    ret %r
        \\}
        \\
    );
    // poke_int64 p o v : ecrit 8 octets a p + o*8 ; rend 0 (unit).
    try w.writeAll(
        \\function l $__poke_int64(l %p, l %o, l %v) {
        \\@start
        \\    %s =l mul %o, 8
        \\    %a =l add %p, %s
        \\    storel %v, %a
        \\    ret 0
        \\}
        \\
    );
    // __streq : compare deux chaines NUL-terminees octet par octet ; rend 1 si egales, 0 sinon.
    try w.writeAll(
        \\function l $__streq(l %a, l %b) {
        \\@start
        \\    %i =l copy 0
        \\@loop
        \\    %pa =l add %a, %i
        \\    %pb =l add %b, %i
        \\    %ca =w loadub %pa
        \\    %cb =w loadub %pb
        \\    %eq =w ceqw %ca, %cb
        \\    jnz %eq, @check_end, @neq
        \\@check_end
        \\    %is_zero =w ceqw %ca, 0
        \\    jnz %is_zero, @yes, @next
        \\@next
        \\    %i =l add %i, 1
        \\    jmp @loop
        \\@yes
        \\    ret 1
        \\@neq
        \\    ret 0
        \\}
        \\
    );
    // raw_alloc/raw_free are available in both libc and freestanding profiles.
    try w.writeAll(
        \\function l $__raw_alloc(l %n) {
        \\@start
        \\    %p =l call $__bump(l %n)
        \\    ret %p
        \\}
        \\function l $__raw_free(l %p, l %n) {
        \\@start
        \\    ret 0
        \\}
        \\
    );
    if (!no_libc) {
        // copie NUL-terminee de n octets (chaine native).
        try w.writeAll(
            \\function l $__str_of_bytes(l %p, l %n) {
            \\@start
            \\    %cap =l add %n, 1
            \\    %buf =l call $__bump(l %cap)
            \\    %i =l copy 0
            \\@loop
            \\    %c =w csltl %i, %n
            \\    jnz %c, @step, @done
            \\@step
            \\    %s =l add %p, %i
            \\    %b =w loadub %s
            \\    %d =l add %buf, %i
            \\    storeb %b, %d
            \\    %i =l add %i, 1
            \\    jmp @loop
            \\@done
            \\    %e =l add %buf, %n
            \\    storeb 0, %e
            \\    ret %buf
            \\}
            \\
        );
        // raw_syscall6 n a1..a6 : syscall Linux brut via la libc (syscall(2)).
        // La libc rend -1 + errno en echec, le noyau brut rend -errno : on
        // traduit (__errno_location) pour matcher l'interpreteur, qui passe
        // par platform.intrinsics et rend le resultat brut du noyau.
        // La jambe WASM n'a pas d'equivalent (pas de syscall freestanding) :
        // mir_wat reste sur un trap honnete pour ce nom.
        try w.writeAll(
            \\function l $__raw_syscall6(l %n, l %a, l %b, l %c, l %d, l %e, l %f) {
            \\@start
            \\    %r =l call $syscall(l %n, l %a, l %b, l %c, l %d, l %e, l %f)
            \\    %bad =w ceql %r, -1
            \\    jnz %bad, @errno, @done
            \\@errno
            \\    %pe =l call $__errno_location()
            \\    %ev =l loadl %pe
            \\    %neg =l sub 0, %ev
            \\    ret %neg
            \\@done
            \\    ret %r
            \\}
            \\
        );
        try w.writeAll(
            \\function l $__strcat(l %a, l %b) {
            \\@start
            \\    %la =l call $strlen(l %a)
            \\    %lb =l call $strlen(l %b)
            \\    %sum =l add %la, %lb
            \\    %cap =l add %sum, 1
            \\    %buf =l call $__bump(l %cap)
            \\    %ia =l copy 0
            \\@copy_a
            \\    %ca =w csltl %ia, %la
            \\    jnz %ca, @step_a, @done_a
            \\@step_a
            \\    %sa =l add %a, %ia
            \\    %ba =w loadub %sa
            \\    %da =l add %buf, %ia
            \\    storeb %ba, %da
            \\    %ia =l add %ia, 1
            \\    jmp @copy_a
            \\@done_a
            \\    %ib =l copy 0
            \\@copy_b
            \\    %cb =w csltl %ib, %lb
            \\    jnz %cb, @step_b, @done_b
            \\@step_b
            \\    %sb =l add %b, %ib
            \\    %bb =w loadub %sb
            \\    %off_b =l add %la, %ib
            \\    %db =l add %buf, %off_b
            \\    storeb %bb, %db
            \\    %ib =l add %ib, 1
            \\    jmp @copy_b
            \\@done_b
            \\    %end_p =l add %buf, %sum
            \\    storeb 0, %end_p
            \\    ret %buf
            \\}
            \\
        );
        try w.writeAll(
            \\function l $__int_to_string(l %n) {
            \\@start
            \\    %buf =l call $__bump(l 32)
            \\    %is_zero =w ceql %n, 0
            \\    jnz %is_zero, @zero, @non_zero
            \\@zero
            \\    storeb 48, %buf
            \\    %z_end =l add %buf, 1
            \\    storeb 0, %z_end
            \\    ret %buf
            \\@non_zero
            \\    %neg =w csltl %n, 0
            \\    %pos =l copy 0
            \\    %val =l copy %n
            \\    jnz %neg, @make_pos, @digits_init
            \\@make_pos
            \\    storeb 45, %buf
            \\    %pos =l copy 1
            \\    %val =l sub 0, %n
            \\@digits_init
            \\    %idx =l copy %pos
            \\@digits_loop
            \\    %done_d =w ceql %val, 0
            \\    jnz %done_d, @digits_done, @digit_step
            \\@digit_step
            \\    %rem =l rem %val, 10
            \\    %digit =w add %rem, 48
            \\    %dst =l add %buf, %idx
            \\    storeb %digit, %dst
            \\    %idx =l add %idx, 1
            \\    %val =l div %val, 10
            \\    jmp @digits_loop
            \\@digits_done
            \\    %end_p =l add %buf, %idx
            \\    storeb 0, %end_p
            \\    %left =l copy %pos
            \\    %right =l sub %idx, 1
            \\@rev_loop
            \\    %cont =w csltl %left, %right
            \\    jnz %cont, @rev_step, @rev_done
            \\@rev_step
            \\    %lp =l add %buf, %left
            \\    %rp =l add %buf, %right
            \\    %lb =w loadub %lp
            \\    %rb =w loadub %rp
            \\    storeb %rb, %lp
            \\    storeb %lb, %rp
            \\    %left =l add %left, 1
            \\    %right =l sub %right, 1
            \\    jmp @rev_loop
            \\@rev_done
            \\    ret %buf
            \\}
            \\
        );
    }
    try w.writeAll("function l $heaven_main() {\n");
    try emitBody(w, root, null, null, ftab);
    try w.writeAll("}\n");

    // G.33 fix : @argv peut être dans une fn user. Scanner fn_defs.
    var effective_argv_sym: ?u32 = root.argv_sym;
    if (effective_argv_sym == null) {
        var argv_it = root.fn_defs.valueIterator();
        while (argv_it.next()) |def| {
            if (def.fn_mir.argv_sym) |av| {
                effective_argv_sym = av;
                break;
            }
        }
    }
    // G.32 : si @argv utilisé, wrapper avec argc/argv
    if (effective_argv_sym) |av| {
        try w.writeAll("export function l $main(l %argc, l %argv) {\n");
        try w.writeAll("@start\n");
        try w.print("    storel %argv, $g{d}\n", .{av});
    } else {
        try w.writeAll("export function l $main() {\n");
        try w.writeAll("@start\n");
    }
    if (no_libc) {
        try w.writeAll("    %r =l call $heaven_main()\n");
    } else if (loop_count <= 1) {
        try w.writeAll("    %r =l call $heaven_main()\n");
        try w.writeAll("    %r2 =l call $printf(l $fmt, l %r)\n");
    } else {
        // Boucle loop_count fois sur $heaven_main, imprime le dernier
        // resultat. Amortit fork+exec pour la mesure d'energie.
        try w.writeAll("    %loop_i =l copy 0\n");
        try w.writeAll("    %loop_r =l copy 0\n");
        try w.writeAll("@loop\n");
        try w.print("    %loop_cond =w csltl %loop_i, {d}\n", .{loop_count});
        try w.writeAll("    jnz %loop_cond, @loop_body, @loop_done\n");
        try w.writeAll("@loop_body\n");
        try w.writeAll("    %loop_r =l call $heaven_main()\n");
        try w.writeAll("    %loop_i =l add %loop_i, 1\n");
        try w.writeAll("    jmp @loop\n");
        try w.writeAll("@loop_done\n");
        try w.writeAll("    %r =l copy %loop_r\n");
        try w.writeAll("    %r2 =l call $printf(l $fmt, l %loop_r)\n");
    }
    if (no_libc) {
        // NB : en mode no_libc le programme termine par un syscall
        // exit() a l'interieur de heaven_main ; ret sans valeur suffit.
        try w.writeAll("    ret 0\n");
    } else {
        // Le résultat Heaven est imprimé ; le processus signale le succès.
        try w.writeAll("    ret 0\n");
    }
    try w.writeAll("}\n");
    if (!no_libc) try w.writeAll("data $fmt = { b \"%ld\\n\", b 0 }\n");
    return buf.toOwnedSlice(allocator);
}


/// Validate every block index before any emitter pass indexes the CFG.
/// In particular, phi lowering and tail-call lowering index block arrays
/// directly; malformed MIR must fail closed rather than panic.
fn cfgHasEdge(source: BasicBlock, target: BlockId) bool {
    return switch (source.terminator) {
        .jump => |destination| destination == target,
        .branch => |branch| branch.then_block == target or branch.else_block == target,
        .ret, .fallthrough => false,
    };
}

/// Validate block references and exact predecessor coverage for every phi.
/// Empty phi nodes are only valid in predecessor-free legacy orphan merges.
fn validateCfgBlockReferences(f: *const MirFunction) !void {
    const block_count = f.blocks.items.len;
    for (f.blocks.items, 0..) |*blk, block_index| {
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .phi => |p| {
                    for (p.incoming, 0..) |incoming, incoming_index| {
                        if (incoming.block >= block_count) return error.InvalidBlockReference;
                        if (!cfgHasEdge(f.blocks.items[incoming.block], @intCast(block_index)))
                            return error.InvalidPhiPredecessor;
                        for (p.incoming[0..incoming_index]) |previous| {
                            if (previous.block == incoming.block)
                                return error.DuplicatePhiPredecessor;
                        }
                    }
                    for (f.blocks.items, 0..) |predecessor, predecessor_index| {
                        if (!cfgHasEdge(predecessor, @intCast(block_index))) continue;
                        var found = false;
                        for (p.incoming) |incoming| {
                            if (incoming.block == @as(BlockId, @intCast(predecessor_index))) {
                                found = true;
                                break;
                            }
                        }
                        if (!found) return error.MissingPhiInput;
                    }
                },
                else => {},
            }
        }
        switch (blk.terminator) {
            .jump => |target| {
                if (target >= block_count) return error.InvalidBlockReference;
            },
            .branch => |branch| {
                if (branch.then_block >= block_count or branch.else_block >= block_count)
                    return error.InvalidBlockReference;
            },
            .ret, .fallthrough => {},
        }
    }
}

/// Validate the root and every emitted function before collectFtab,
/// tail-call analysis, or QBE generation can index their CFGs.
fn validateStringPoolReferences(f: *const MirFunction, shared_pool: []const []const u8) !void {
    // Lifted functions normally migrate their literals into the root pool and
    // clear their local pool. A non-empty local pool remains independently owned.
    const pool = if (f.str_pool.items.len == 0) shared_pool else f.str_pool.items;
    for (f.blocks.items) |*blk| {
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .const_str => |string| {
                    if (@as(usize, string.sym) >= pool.len)
                        return error.InvalidStringPoolReference;
                },
                else => {},
            }
        }
    }
}

fn validateCfgBlockReferencesModule(root: *const MirFunction) !void {
    try validateCfgBlockReferences(root);
    try validateStringPoolReferences(root, root.str_pool.items);
    var it = root.fn_defs.valueIterator();
    while (it.next()) |def| {
        try validateCfgBlockReferences(&def.fn_mir);
        try validateStringPoolReferences(&def.fn_mir, root.str_pool.items);
    }
}

fn validateLoopCount(loop_count: u32, no_libc: bool) !void {
    // The freestanding wrapper has no libc printf loop implementation.
    // Reject repeated execution instead of silently running only once.
    if (no_libc and loop_count > 1) return error.NoLibcLoopCountUnsupported;
}

/// Verifie que tous les call_user referencent une fonction presente
/// dans root.fn_defs. Couvre root et chaque fn_def (contrat §6 :
/// les corps de fn_def sont des lambdas compilees sans call_user,
/// mais on verifie par prudence).
fn resolveSymSafe(store_opt: anytype, sym: u32) []const u8 {
    const store = store_opt orelse return "<no-store>";
    if (sym < store.interner.list.items.len) {
        return store.interner.resolve(sym);
    }
    return "<synthetic>";
}

fn checkCallUsers(root: *const MirFunction) !void {
    const defs = &root.fn_defs;
    try checkBlocks(root, defs, root.store, "<root>");

    var it = defs.iterator();
    while (it.next()) |entry| {
        const caller_name = resolveSymSafe(root.store, entry.key_ptr.*);
        try checkBlocks(&entry.value_ptr.fn_mir, defs, root.store, caller_name);
    }
}

fn checkBlocks(
    f: *const MirFunction,
    defs: *const std.AutoHashMap(u32, FnDef),
    store_opt: anytype,
    caller_name: []const u8,
) !void {
    // Rejet explicite des appels et references de fonctions non resolus.
    for (f.blocks.items) |*blk| {
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .call_user => |c| {
                    if (!defs.contains(c.name)) {
                        const missing_name = resolveSymSafe(store_opt, c.name);
                        if (!@import("builtin").is_test) {
                            platform.debug.print(
                                "[QBE] UnsupportedCall: caller={s}, missing={s}, symbol={d}\n",
                                .{ caller_name, missing_name, c.name },
                            );
                        }
                        return error.UnsupportedCall;
                    }
                },
                .fn_ref => |c| {
                    if (!defs.contains(c.name)) {
                        const missing_name = resolveSymSafe(store_opt, c.name);
                        if (!@import("builtin").is_test) {
                            platform.debug.print(
                                "[QBE] UnsupportedCall: caller={s}, missing fn_ref={s}, symbol={d}\n",
                                .{ caller_name, missing_name, c.name },
                            );
                        }
                        return error.UnsupportedCall;
                    }
                },
                else => {},
            }
        }
    }
}

const TailPair = struct { a: u32, b: u32 };

/// Cherche un tail-call dans `f` vers `target` (self ou autre).
/// Meme pattern que la TCO : derniere instr = call_user target,
/// terminator = ret(dest) ou jump vers bloc phi-pur + ret.
fn hasTailCall(f: *const MirFunction, target: u32) bool {
    for (f.blocks.items) |*blk| {
        if (blk.instrs.items.len == 0) continue;
        const last = blk.instrs.items[blk.instrs.items.len - 1];
        const c = switch (last) {
            .call_user => |cc| cc,
            else => continue,
        };
        if (c.name != target) continue;
        switch (blk.terminator) {
            .ret => |rv| if (rv == c.dest) return true,
            .jump => |t| {
                if (t >= f.blocks.items.len) continue;
                const tg = &f.blocks.items[t];
                var only_phi = true;
                for (tg.instrs.items) |ins| {
                    if (ins != .phi) { only_phi = false; break; }
                }
                if (only_phi and tg.terminator == .ret) return true;
            },
            else => {},
        }
    }
    return false;
}

/// Cherche les paires (a, b) mutuellement recursives en tail.
/// Pour isEven / isOdd : retourne [{a=even, b=odd}].
fn detectTailPairs(root: *const MirFunction, alloc: std.mem.Allocator) ![]TailPair {
    var pairs: std.ArrayListUnmanaged(TailPair) = .{};
    errdefer pairs.deinit(alloc);
    var it_a = root.fn_defs.iterator();
    while (it_a.next()) |entry_a| {
        const a = entry_a.key_ptr.*;
        const def_a = entry_a.value_ptr;
        var it_b = root.fn_defs.iterator();
        while (it_b.next()) |entry_b| {
            const b = entry_b.key_ptr.*;
            if (a >= b) continue;
            const def_b = entry_b.value_ptr;
            if (hasTailCall(&def_a.fn_mir, b) and hasTailCall(&def_b.fn_mir, a)) {
                try pairs.append(alloc, .{ .a = a, .b = b });
            }
        }
    }
    return pairs.toOwnedSlice(alloc);
}

fn emitClosurePointerGuard(w: anytype, tmp: *Reg, ptr: Reg) !void {
    const n = tmp.*;
    try w.print("    %t{d} =l copy $__heaven_data\n", .{n});
    try w.print("    %t{d} =w csltl %r{d}, %t{d}\n", .{ n + 1, ptr, n });
    try w.print("    %t{d} =l add %r{d}, 24\n", .{ n + 2, ptr });
    try w.print("    %t{d} =w csltl %t{d}, %r{d}\n", .{ n + 3, n + 2, ptr });
    try w.print("    %t{d} =l loadl $__heaven_data_top\n", .{n + 4});
    try w.print("    %t{d} =l add %t{d}, %t{d}\n", .{ n + 5, n, n + 4 });
    try w.print("    %t{d} =w csgtl %t{d}, %t{d}\n", .{ n + 6, n + 2, n + 5 });
    try w.print("    %t{d} =w or %t{d}, %t{d}\n", .{ n + 7, n + 1, n + 3 });
    try w.print("    %t{d} =w or %t{d}, %t{d}\n", .{ n + 8, n + 7, n + 6 });
    try w.print("    jnz %t{d}, @closure_bad{d}, @closure_ok{d}\n", .{ n + 8, n, n });
    try w.print("@closure_bad{d}\n    hlt\n@closure_ok{d}\n", .{ n, n });
    tmp.* += 9;
}

fn emitBody(w: anytype, f: *const MirFunction, param_regs: ?[]const Reg, cur_sym: ?u32, ftab: []const u32) !void {
    if (f.blocks.items.len == 0) {
        try w.writeAll("    ret 0\n");
        return;
    }
    var tco = try f.allocator.alloc(bool, f.blocks.items.len);
    defer f.allocator.free(tco);
    @memset(tco, false);
    var any_tco = false;
    if (cur_sym) |sym| {
        for (f.blocks.items, 0..) |*blk, i| {
            if (blk.instrs.items.len == 0) continue;
            const c = switch (blk.instrs.items[blk.instrs.items.len - 1]) {
                .call_user => |cc| cc,
                else => continue,
            };
            if (c.name != sym) continue;
            switch (blk.terminator) {
                .ret => |rv| { if (rv != c.dest) continue; },
                .jump => |t| {
                    const tg = &f.blocks.items[t];
                    var only_phi = true;
                    for (tg.instrs.items) |ins| {
                        if (ins != .phi) { only_phi = false; break; }
                    }
                    if (!only_phi) continue;
                    if (tg.terminator != .ret) continue;
                },
                else => continue,
            }
            tco[i] = true;
            any_tco = true;
        }
    }
    if (param_regs) |pr| {
        try w.writeAll("@entry\n");
        if (any_tco) {
            try w.writeAll("    jmp @b0\n");
        } else {
            for (pr, 0..) |preg, i| {
                try w.print("    %r{d} =l copy %a{d}\n", .{ preg, i });
            }
        }
    }
    const string_owner: ?u32 = if (cur_sym != null and f.str_pool.items.len > 0) cur_sym else null;
    var closure_bases = std.AutoHashMap(Reg, void).init(f.allocator);
    defer closure_bases.deinit();
    var checked_closures = std.AutoHashMap(Reg, void).init(f.allocator);
    defer checked_closures.deinit();
    for (f.blocks.items) |*scan_blk| {
        for (scan_blk.instrs.items) |scan_inst| {
            if (scan_inst == .call_indirect) {
                const call = scan_inst.call_indirect;
                if (call.args.len == 0) return error.InvalidIndirectCall;
                try closure_bases.put(call.args[0], {});
            }
        }
    }
    var tmp: Reg = f.next_value;
    for (f.blocks.items, 0..) |*blk, i| {
        try w.print("@b{d}\n", .{i});
        if (i == 0 and any_tco) {
            if (param_regs) |pr| {
                for (pr, 0..) |preg, k| {
                    try w.print("    %r{d} =l phi @entry %a{d}", .{ preg, k });
                    for (tco, 0..) |b, j| {
                        if (b) try w.print(", @b{d} %t{d}_{d}", .{ j, j, k });
                    }
                    try w.writeAll("\n");
                }
            }
        }
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .phi => |p| {
                    // 2026-10-30 : compter les incoming non-tco. Si 0
                    // (merge_block orphelin de compileIf/compileWhile),
                    // QBE refuse "predecessors not matched". Émettre
                    // copy 0 au lieu de phi @entry 0 (sémantiquement
                    // identique — c'était déjà 0).
                    var valid_incoming: usize = 0;
                    for (p.incoming) |in| if (!tco[in.block]) { valid_incoming += 1; };
                    if (valid_incoming == 0) {
                        try w.print("    %r{d} =l copy 0\n", .{p.dest});
                    } else {
                        try w.print("    %r{d} =l phi", .{p.dest});
                        var first = true;
                        for (p.incoming) |in| {
                            if (tco[in.block]) continue;
                            if (!first) try w.writeAll(",");
                            try w.print(" @b{d} %r{d}", .{ in.block, in.value });
                            first = false;
                        }
                        try w.writeAll("\n");
                    }
                },
                else => {},
            }
        }
        if (tco[i]) {
            const c = blk.instrs.items[blk.instrs.items.len - 1].call_user;
            for (blk.instrs.items[0 .. blk.instrs.items.len - 1]) |inst| {
                switch (inst) {
                    .phi => {},
                    .load_at => |load| {
                        if (closure_bases.contains(load.base) and !checked_closures.contains(load.base)) {
                            try emitClosurePointerGuard(w, &tmp, load.base);
                            try checked_closures.put(load.base, {});
                        }
                        try emitInstr(w, inst, &tmp, f.store, cur_sym, ftab);
                    },
                    else => try emitInstr(w, inst, &tmp, f.store, cur_sym, ftab),
                }
            }
            for (c.args, 0..) |arg, k| {
                try w.print("    %t{d}_{d} =l copy %r{d}\n", .{ i, k, arg });
            }
            try w.writeAll("    jmp @b0\n");
            continue;
        }
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .phi => {},
                .load_at => |load| {
                    if (closure_bases.contains(load.base) and !checked_closures.contains(load.base)) {
                        try emitClosurePointerGuard(w, &tmp, load.base);
                        try checked_closures.put(load.base, {});
                    }
                    try emitInstr(w, inst, &tmp, f.store, cur_sym, ftab);
                },
                else => try emitInstr(w, inst, &tmp, f.store, cur_sym, ftab),
            }
        }
        try emitTerm(w, blk);
    }
}

fn emitInstr(w: anytype, inst: Instr, tmp: *Reg, store: anytype, string_owner: ?u32, ftab: []const u32) !void {
    switch (inst) {
        .const_int => |c| try w.print("    %r{d} =l copy {d}\n", .{ c.dest, c.value }),
        .const_str => |c| {
            if (string_owner) |owner| {
                try w.print("    %r{d} =l copy $str_f{d}_{d}\n", .{ c.dest, owner, c.sym });
            } else {
                try w.print("    %r{d} =l copy $str_{d}\n", .{ c.dest, c.sym });
            }
        },
        .add => |a| try w.print("    %r{d} =l add %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .sub => |a| try w.print("    %r{d} =l sub %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .mul => |a| try w.print("    %r{d} =l mul %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .div => |a| try w.print("    %r{d} =l div %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .rem => |a| try w.print("    %r{d} =l rem %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .band => |a| try w.print("    %r{d} =l and %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .bor => |a| try w.print("    %r{d} =l or %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .shl => |a| try w.print("    %r{d} =l shl %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .shr => |a| try w.print("    %r{d} =l sar %r{d}, %r{d}\n", .{ a.dest, a.lhs, a.rhs }),
        .cmp_lt => |a| {
            try w.print("    %t{d} =w csltl %r{d}, %r{d}\n", .{ tmp.*, a.lhs, a.rhs });
            try w.print("    %r{d} =l extsw %t{d}\n", .{ a.dest, tmp.* });
            tmp.* += 1;
        },
        .cmp_eq => |a| {
            try w.print("    %t{d} =w ceql %r{d}, %r{d}\n", .{ tmp.*, a.lhs, a.rhs });
            try w.print("    %r{d} =l extsw %t{d}\n", .{ a.dest, tmp.* });
            tmp.* += 1;
        },
        .load => |l| try w.print("    %r{d} =l loadl $g{d}\n", .{ l.dest, l.sym }),
        .store => |s| try w.print("    storel %r{d}, $g{d}\n", .{ s.src, s.sym }),
        .alloc => |a| try w.print("    %r{d} =l call $__bump(l {d})\n", .{ a.dest, a.size }),
        .load_at => |l| {
            try w.print("    %t{d} =l add %r{d}, {d}\n", .{ tmp.*, l.base, l.offset });
            try w.print("    %r{d} =l loadl %t{d}\n", .{ l.dest, tmp.* });
            tmp.* += 1;
        },
        .store_at => |st| {
            try w.print("    %t{d} =l add %r{d}, {d}\n", .{ tmp.*, st.base, st.offset });
            try w.print("    storel %r{d}, %t{d}\n", .{ st.src, tmp.* });
            tmp.* += 1;
        },
        .call_user => |c| {
            // NB : vérification fn_defs dans emitQbe (vue globale) ;
            // ici émission seule. Cf. checkCallUsers.
            try w.print("    %r{d} =l call $f{d}(", .{ c.dest, c.name });
            for (c.args, 0..) |arg, i| {
                try w.print("{s}l %r{d}", .{ if (i > 0) ", " else "", arg });
            }
            try w.writeAll(")\n");
        },
        .fn_ref => |c| {
            const idx = std.mem.indexOfScalar(u32, ftab, c.name) orelse return error.UnsupportedCall;
            try w.print("    %r{d} =l copy {d}\n", .{ c.dest, idx });
        },
        .call_indirect => |c| {
            // The closure stores a runtime ftab index at offset 0. Validate
            // both its range and target arity before loading/calling a pointer.
            const base = tmp.*;
            try w.print("    %t{d} =w csltl %r{d}, 0\n", .{ base, c.callee });
            try w.print("    jnz %t{d}, @indirect_bad{d}, @indirect_nonnegative{d}\n", .{ base, base, base });
            try w.print("@indirect_nonnegative{d}\n", .{base});
            try w.print("    %t{d} =w csltl %r{d}, {d}\n", .{ base + 1, c.callee, ftab.len });
            try w.print("    jnz %t{d}, @indirect_inrange{d}, @indirect_bad{d}\n", .{ base + 1, base, base });
            try w.print("@indirect_inrange{d}\n", .{base});
            try w.print("    %t{d} =l shl %r{d}, 3\n", .{ base + 2, c.callee });
            try w.print("    %t{d} =l add $__fmeta, %t{d}\n", .{ base + 3, base + 2 });
            try w.print("    %t{d} =l loadl %t{d}\n", .{ base + 4, base + 3 });
            try w.print("    %t{d} =w ceql %t{d}, {d}\n", .{ base + 5, base + 4, c.args.len });
            try w.print("    jnz %t{d}, @indirect_ok{d}, @indirect_bad{d}\n", .{ base + 5, base, base });
            try w.print("@indirect_ok{d}\n", .{base});
            try w.print("    %t{d} =l add $__ftab, %t{d}\n", .{ base + 6, base + 2 });
            try w.print("    %t{d} =l loadl %t{d}\n", .{ base + 7, base + 6 });
            try w.print("    %r{d} =l call %t{d}(", .{ c.dest, base + 7 });
            for (c.args, 0..) |arg, i| {
                try w.print("{s}l %r{d}", .{ if (i > 0) ", " else "", arg });
            }
            try w.writeAll(")\n");
            try w.print("    jmp @indirect_done{d}\n", .{base});
            try w.print("@indirect_bad{d}\n    hlt\n", .{base});
            try w.print("@indirect_done{d}\n", .{base});
            tmp.* += 8;
        },
        .extern_call => |c| {
            const st = store orelse return error.NoStoreForExternCall;
            const name_z = st.interner.resolve(c.name);
            const name = if (name_z.len > 0 and name_z[0] == '@') name_z[1..] else name_z;
            // strcmp rend un `int` (eax) : les 32 bits hauts de rax sont
            // indefinis selon l'ABI, et les comparaisons MIR sont sur 64 bits.
            const rets_int = std.mem.eql(u8, name, "strcmp");
            if (rets_int) {
                try w.print("    %t{d} =w call ${s}(", .{ tmp.*, name });
            } else {
                try w.print("    %r{d} =l call ${s}(", .{ c.dest, name });
            }
            for (c.args, 0..) |arg, i| {
                try w.print("{s}l %r{d}", .{ if (i > 0) ", " else "", arg });
            }
            try w.writeAll(")\n");
            if (rets_int) {
                try w.print("    %r{d} =l extsw %t{d}\n", .{ c.dest, tmp.* });
                tmp.* += 1;
            }
        },
        .phi, .jump, .branch, .ret => unreachable,
    }
}

fn emitTerm(w: anytype, blk: *const BasicBlock) !void {
    switch (blk.terminator) {
        .jump => |t| try w.print("    jmp @b{d}\n", .{t}),
        .branch => |b| try w.print("    jnz %r{d}, @b{d}, @b{d}\n", .{ b.cond, b.then_block, b.else_block }),
        .ret => |rv| try w.print("    ret %r{d}\n", .{rv}),
        .fallthrough => return error.UnresolvedFallthrough,
    }
}

fn collectGlobals(set: *std.AutoHashMap(u32, void), f: *const MirFunction) !void {
    for (f.blocks.items) |*blk| {
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .load => |l| try set.put(l.sym, {}),
                .store => |s| try set.put(s.sym, {}),
                else => {},
            }
        }
    }
}



test "QBE rejects out-of-range CFG terminator targets before emission" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    mf.blocks.items[0].terminator = .{ .jump = 1 };
    try std.testing.expectError(error.InvalidBlockReference, emitQbe(allocator, &mf));

    mf.blocks.items[0].terminator = .{ .branch = .{
        .cond = 0,
        .then_block = 0,
        .else_block = 9,
    } };
    try std.testing.expectError(error.InvalidBlockReference, emitQbe(allocator, &mf));
}

test "QBE rejects phi entries that are not CFG predecessors" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    _ = try mf.newBlock();
    const incoming = try allocator.alloc(mir.PhiEntry, 1);
    incoming[0] = .{ .value = 0, .block = 0 };
    try mf.blocks.items[1].instrs.append(allocator, .{
        .phi = .{ .dest = 1, .incoming = incoming },
    });
    mf.blocks.items[0].terminator = .{ .ret = 0 };
    mf.blocks.items[1].terminator = .{ .ret = 1 };

    try std.testing.expectError(error.InvalidPhiPredecessor, emitQbe(allocator, &mf));
}

test "QBE rejects duplicate phi predecessor entries" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    _ = try mf.newBlock();
    const incoming = try allocator.alloc(mir.PhiEntry, 2);
    incoming[0] = .{ .value = 0, .block = 0 };
    incoming[1] = .{ .value = 1, .block = 0 };
    try mf.blocks.items[0].instrs.append(allocator, .{
        .const_int = .{ .dest = 0, .value = 10 },
    });
    try mf.blocks.items[0].instrs.append(allocator, .{
        .const_int = .{ .dest = 1, .value = 20 },
    });
    try mf.blocks.items[1].instrs.append(allocator, .{
        .phi = .{ .dest = 2, .incoming = incoming },
    });
    mf.blocks.items[0].terminator = .{ .jump = 1 };
    mf.blocks.items[1].terminator = .{ .ret = 2 };

    try std.testing.expectError(error.DuplicatePhiPredecessor, emitQbe(allocator, &mf));
}

test "QBE rejects out-of-range phi predecessor before emission" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    const incoming = try allocator.alloc(mir.PhiEntry, 1);
    incoming[0] = .{ .value = 0, .block = 4 };
    try mf.blocks.items[0].instrs.append(allocator, .{
        .phi = .{ .dest = 1, .incoming = incoming },
    });
    mf.blocks.items[0].terminator = .{ .ret = 1 };

    try std.testing.expectError(error.InvalidBlockReference, emitQbe(allocator, &mf));
}


test "QBE rejects out-of-range string pool references" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    try mf.blocks.items[0].instrs.append(allocator, .{
        .const_str = .{ .dest = 0, .sym = 0 },
    });
    mf.blocks.items[0].terminator = .{ .ret = 0 };

    try std.testing.expectError(error.InvalidStringPoolReference, emitQbe(allocator, &mf));
}

test "QBE emits secondary function definitions and namespaced string pools" {
    const allocator = std.testing.allocator;
    var root = MirFunction.init(allocator);
    defer root.deinit();

    _ = try root.newBlock();
    root.blocks.items[0].terminator = .{ .ret = 0 };

    var secondary = MirFunction.init(allocator);
    const entry = try secondary.newBlock();
    try secondary.str_pool.append(allocator, "secondary");
    try secondary.blocks.items[entry].instrs.append(allocator, .{
        .const_str = .{ .dest = 0, .sym = 0 },
    });
    secondary.blocks.items[entry].terminator = .{ .ret = 0 };

    try root.fn_defs.put(1234, .{
        .fn_mir = secondary,
        .param_names = try allocator.alloc(u32, 0),
        .param_regs = try allocator.alloc(Reg, 0),
    });

    const qbe = try emitQbe(allocator, &root);
    defer allocator.free(qbe);

    try std.testing.expect(std.mem.indexOf(u8, qbe, "function l $f1234()") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "%r0 =l copy $str_f1234_0") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "data $str_f1234_0 = { b 115, b 101") != null);
}

test "QBE secondary functions use the root string pool after compiler migration" {
    const allocator = std.testing.allocator;
    var root = MirFunction.init(allocator);
    defer root.deinit();

    _ = try root.newBlock();
    try root.str_pool.append(allocator, "shared");
    root.blocks.items[0].terminator = .{ .ret = 0 };

    var secondary = MirFunction.init(allocator);
    const entry = try secondary.newBlock();
    try secondary.blocks.items[entry].instrs.append(allocator, .{
        .const_str = .{ .dest = 0, .sym = 0 },
    });
    secondary.blocks.items[entry].terminator = .{ .ret = 0 };

    try root.fn_defs.put(1235, .{
        .fn_mir = secondary,
        .param_names = try allocator.alloc(u32, 0),
        .param_regs = try allocator.alloc(Reg, 0),
    });

    const qbe = try emitQbe(allocator, &root);
    defer allocator.free(qbe);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "%r0 =l copy $str_0") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "data $str_0 = { b 115, b 104") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "$str_f1235_0") == null);
}

test "QBE indirect calls guard closure memory, table bounds and target arity" {
    const allocator = std.testing.allocator;
    var root = MirFunction.init(allocator);
    defer root.deinit();

    const entry = try root.newBlock();
    const closure = root.newReg();
    const callee = root.newReg();
    const fn_index = root.newReg();
    const result = root.newReg();
    try root.blocks.items[entry].instrs.append(allocator, .{
        .fn_ref = .{ .dest = fn_index, .name = 77 },
    });
    try root.blocks.items[entry].instrs.append(allocator, .{
        .load_at = .{ .dest = callee, .base = closure, .offset = 0 },
    });
    const args = try allocator.alloc(Reg, 1);
    args[0] = closure;
    try root.blocks.items[entry].instrs.append(allocator, .{
        .call_indirect = .{ .dest = result, .callee = callee, .args = args },
    });
    root.blocks.items[entry].terminator = .{ .ret = result };

    var target = MirFunction.init(allocator);
    const target_entry = try target.newBlock();
    const parameter = target.newReg();
    target.blocks.items[target_entry].terminator = .{ .ret = parameter };
    const parameter_regs = try allocator.alloc(Reg, 1);
    parameter_regs[0] = parameter;
    try root.fn_defs.put(77, .{
        .fn_mir = target,
        .param_names = try allocator.alloc(u32, 1),
        .param_regs = parameter_regs,
    });

    const qbe = try emitQbe(allocator, &root);
    defer allocator.free(qbe);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "data $__fmeta = { l 1 }") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "@closure_bad") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "copy $__heaven_data") != null);
    const guard_end = std.mem.indexOf(u8, qbe, "@closure_ok") orelse return error.TestUnexpectedResult;
    const closure_load = std.mem.indexOf(u8, qbe, "%r1 =l loadl") orelse return error.TestUnexpectedResult;
    try std.testing.expect(guard_end < closure_load);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "csltl %r1, 0") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "csltl %r1, 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "ceql %t") != null);
}

test "QBE rejects indirect calls without an explicit closure argument" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const args = try allocator.alloc(Reg, 0);
    try mf.blocks.items[entry].instrs.append(allocator, .{
        .call_indirect = .{ .dest = 0, .callee = 0, .args = args },
    });
    mf.blocks.items[entry].terminator = .{ .ret = 0 };
    try std.testing.expectError(error.InvalidIndirectCall, emitQbe(allocator, &mf));
}

test "QBE backend rejects unresolved fallthrough" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    try std.testing.expectError(error.UnresolvedFallthrough, emitQbe(allocator, &mf));
}


test "QBE loop wrapper treats zero and one as a single execution" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    mf.blocks.items[0].terminator = .{ .ret = 0 };

    const zero = try emitQbeLoop(allocator, &mf, 0);
    defer allocator.free(zero);
    const one = try emitQbeLoop(allocator, &mf, 1);
    defer allocator.free(one);

    try std.testing.expect(std.mem.indexOf(u8, zero, "%r =l call $heaven_main()") != null);
    try std.testing.expect(std.mem.indexOf(u8, one, "%r =l call $heaven_main()") != null);
    try std.testing.expect(std.mem.indexOf(u8, zero, "%loop_cond") == null);
    try std.testing.expect(std.mem.indexOf(u8, one, "%loop_cond") == null);
}

test "QBE loop wrapper preserves exact counts and prints only the final result" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    mf.blocks.items[0].terminator = .{ .ret = 0 };

    for ([_]u32{ 2, 17, 1000 }) |count| {
        const qbe = try emitQbeLoop(allocator, &mf, count);
        defer allocator.free(qbe);

        const expected_cond = try std.fmt.allocPrint(
            allocator,
            "    %loop_cond =w csltl %loop_i, {d}\n",
            .{count},
        );
        defer allocator.free(expected_cond);

        try std.testing.expect(std.mem.indexOf(u8, qbe, expected_cond) != null);
        try std.testing.expect(std.mem.indexOf(u8, qbe, "%loop_r =l call $heaven_main()") != null);
        try std.testing.expect(std.mem.indexOf(u8, qbe, "%r =l copy %loop_r") != null);
        try std.testing.expect(std.mem.indexOf(u8, qbe, "call $printf(l $fmt, l %loop_r)") != null);
        try std.testing.expect(std.mem.indexOf(u8, qbe, "    ret 0\n") != null);
    }
}

test "QBE no-libc wrapper rejects unsupported repeated execution" {
    try validateLoopCount(0, true);
    try validateLoopCount(1, true);
    try std.testing.expectError(error.NoLibcLoopCountUnsupported, validateLoopCount(2, true));
    try std.testing.expectError(error.NoLibcLoopCountUnsupported, validateLoopCount(1000, true));

    try validateLoopCount(0, false);
    try validateLoopCount(1, false);
    try validateLoopCount(2, false);
    try validateLoopCount(1000, false);
}


test "QBE rejects phi nodes missing a real CFG predecessor input" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    const entry = try mf.newBlock();
    const left = try mf.newBlock();
    const right = try mf.newBlock();
    const merge = try mf.newBlock();

    const cond = mf.newReg();
    const left_value = mf.newReg();
    const right_value = mf.newReg();
    const merged = mf.newReg();
    try mf.blocks.items[entry].instrs.append(allocator, .{ .const_int = .{ .dest = cond, .value = 1 } });
    mf.blocks.items[entry].terminator = .{ .branch = .{ .cond = cond, .then_block = left, .else_block = right } };
    try mf.blocks.items[left].instrs.append(allocator, .{ .const_int = .{ .dest = left_value, .value = 11 } });
    mf.blocks.items[left].terminator = .{ .jump = merge };
    try mf.blocks.items[right].instrs.append(allocator, .{ .const_int = .{ .dest = right_value, .value = 22 } });
    mf.blocks.items[right].terminator = .{ .jump = merge };

    const incoming = try allocator.alloc(mir.PhiEntry, 1);
    incoming[0] = .{ .block = left, .value = left_value };
    try mf.blocks.items[merge].instrs.append(allocator, .{ .phi = .{ .dest = merged, .incoming = incoming } });
    mf.blocks.items[merge].terminator = .{ .ret = merged };

    try std.testing.expectError(error.MissingPhiInput, qbe.emitQbe(allocator, &mf));
}
