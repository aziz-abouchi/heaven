//! MIR → QBE IL : émetteur (jalon M3 — docs/BACKENDS.md).
//! Contrat : docs/MIR_CONTRACT.md. Lecture seule de MirFunction.
//! call_user hors fn_defs → error.UnsupportedCall (jamais de repli
//! silencieux sur l'interprète). Le wrapper $main printf le résultat
//! (exit code = 8 bits, insuffisant pour un i64).

const std = @import("std");
const platform = @import("platform");
const builtin = @import("builtin");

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

/// C1 : table des fonctions referencees (indices de `fn_ref`), posee par emitQbeLoop pour emitInstr.
threadlocal var qbe_ftab: []const u32 = &.{};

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

    // Fail-fast : verifier tous les call_user AVANT d'ecrire un seul
    // octet. Conforme au contrat docs/MIR_CONTRACT.md §6 : un appel
    // vers une fonction hors fn_defs doit etre rejete explicitement,
    // jamais silencieusement transforme en .ssa que QBE refusera
    // avec un message obscur.
    try checkCallUsers(root);

    const ftab = try @constCast(root).collectFtab(allocator);
    defer allocator.free(ftab);
    qbe_ftab = ftab;
    defer qbe_ftab = &.{};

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
        // 2026-10-30 G.31 : skip les fn_defs dont le str_pool n'est pas émis
        // (mir_qbe n'émet data $str_ que pour root.str_pool). Ces fns
        // proviennent du prelude (f173, etc.) et ne sont pas appelées
        // par main. TODO session dédiée : pool global partagé.
        if (fd.fn_mir.str_pool.items.len > 0) continue;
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
        // G.31 : skip fn_defs avec str_pool (data $str_ non émis pour ces fns)
        const fd = root.fn_defs.get(k.*).?;
        if (fd.fn_mir.str_pool.items.len > 0) continue;
        try fn_names.append(allocator, k.*);
    }

    if (platform.hasEnvVar("HEAVEN_SCC_DUMP")) {
        const pairs = try detectTailPairs(root, allocator);
        defer allocator.free(pairs);
        for (pairs) |p| {
            std.debug.print("[SCC] mutual pair a={d} b={d}\n", .{ p.a, p.b });
        }
    }

    for (fn_names.items) |sym| {
        const def = root.fn_defs.get(sym).?;
        try w.print("function l $f{d}(", .{sym});
        for (def.param_regs, 0..) |_, i| {
            try w.print("{s}l %a{d}", .{ if (i > 0) ", " else "", i });
        }
        try w.writeAll(") {\n");



        try emitBody(w, &def.fn_mir, def.param_regs, sym);
        try w.writeAll("}\n");
    }

    // C1 : table de fonctions (appel indirect). Indice = position dans ftab (tri par symbole).
    if (ftab.len > 0 or root.usesIndirect()) {
        try w.writeAll("data $__ftab = { ");
        if (ftab.len == 0) try w.writeAll("l 0");
        for (ftab, 0..) |sym, i| try w.print("{s}l $f{d}", .{ if (i > 0) ", " else "", sym });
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
    try emitBody(w, root, null, null);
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
                            std.debug.print(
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
                            std.debug.print(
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

fn emitBody(w: anytype, f: *const MirFunction, param_regs: ?[]const Reg, cur_sym: ?u32) !void {
    if (f.blocks.items.len == 0) {
        try w.writeAll("    ret 0\n");
        return;
    }
    const branch_only_uses = try collectBranchOnlyUses(f, f.allocator);
    defer f.allocator.free(branch_only_uses);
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
                    else => try emitInstr(w, inst, &tmp, f.store),
                }
            }
            for (c.args, 0..) |arg, k| {
                try w.print("    %t{d}_{d} =l copy %r{d}\n", .{ i, k, arg });
            }
            try w.writeAll("    jmp @b0\n");
            continue;
        }
        var branch_cmp_dest: ?Reg = null;
        if (blk.terminator == .branch) {
            const cond = blk.terminator.branch.cond;
            const cond_index: usize = @intCast(cond);
            if (cond_index < branch_only_uses.len and branch_only_uses[cond_index]) {
                for (blk.instrs.items) |inst| {
                    switch (inst) {
                        .cmp_lt => |c| if (c.dest == cond) { branch_cmp_dest = cond; },
                        .cmp_eq => |c| if (c.dest == cond) { branch_cmp_dest = cond; },
                        else => {},
                    }
                }
            }
        }
        var branch_cond_tmp: ?Reg = null;
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .phi => {},
                else => {
                    var emitted_direct = false;
                    if (branch_cmp_dest) |dest| {
                        switch (inst) {
                            .cmp_lt => |c| if (c.dest == dest) {
                                try w.print("    %t{d} =w csltl %r{d}, %r{d}\n", .{ tmp, c.lhs, c.rhs });
                                branch_cond_tmp = tmp;
                                tmp += 1;
                                emitted_direct = true;
                            },
                            .cmp_eq => |c| if (c.dest == dest) {
                                try w.print("    %t{d} =w ceql %r{d}, %r{d}\n", .{ tmp, c.lhs, c.rhs });
                                branch_cond_tmp = tmp;
                                tmp += 1;
                                emitted_direct = true;
                            },
                            else => {},
                        }
                    }
                    if (!emitted_direct) try emitInstr(w, inst, &tmp, f.store);
                },
            }
        }
        try emitTerm(w, blk, branch_cond_tmp);
    }
}


/// True only when a register is consumed exactly once, as a branch condition.
/// Scan all operand classes so the word-sized result is never substituted
/// where the canonical MIR i64 boolean is also observable.
fn recordQbeUse(counts: []usize, reg: Reg) void {
    const index: usize = @intCast(reg);
    if (index < counts.len) counts[index] += 1;
}

/// Compute branch-only boolean uses in one whole-function scan. Register IDs
/// are dense MIR indices, so compact arrays avoid per-branch hash lookups and
/// prevent quadratic compile-time behavior on functions with many branches.
fn collectBranchOnlyUses(f: *const MirFunction, allocator: std.mem.Allocator) ![]bool {
    const reg_count: usize = @intCast(f.next_value);
    const use_counts = try allocator.alloc(usize, reg_count);
    defer allocator.free(use_counts);
    const branch_uses = try allocator.alloc(bool, reg_count);
    defer allocator.free(branch_uses);
    const branch_only = try allocator.alloc(bool, reg_count);
    @memset(use_counts, 0);
    @memset(branch_uses, false);
    @memset(branch_only, false);
    errdefer allocator.free(branch_only);

    for (f.blocks.items) |*blk| {
        for (blk.instrs.items) |inst| {
            switch (inst) {
                .add => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .sub => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .mul => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .div => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .rem => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .band => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .bor => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .shl => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .shr => |a| { recordQbeUse(use_counts, a.lhs); recordQbeUse(use_counts, a.rhs); },
                .cmp_lt => |c| { recordQbeUse(use_counts, c.lhs); recordQbeUse(use_counts, c.rhs); },
                .cmp_eq => |c| { recordQbeUse(use_counts, c.lhs); recordQbeUse(use_counts, c.rhs); },
                .phi => |p| { for (p.incoming) |incoming| recordQbeUse(use_counts, incoming.value); },
                .store => |st| recordQbeUse(use_counts, st.src),
                .load_at => |load| recordQbeUse(use_counts, load.base),
                .store_at => |st| { recordQbeUse(use_counts, st.base); recordQbeUse(use_counts, st.src); },
                .call_user => |call| { for (call.args) |arg| recordQbeUse(use_counts, arg); },
                .extern_call => |call| { for (call.args) |arg| recordQbeUse(use_counts, arg); },
                .call_indirect => |call| {
                    recordQbeUse(use_counts, call.callee);
                    for (call.args) |arg| recordQbeUse(use_counts, arg);
                },
                else => {},
            }
        }
        switch (blk.terminator) {
            .branch => |b| {
                recordQbeUse(use_counts, b.cond);
                const index: usize = @intCast(b.cond);
                if (index < branch_uses.len) branch_uses[index] = true;
            },
            .ret => |value| recordQbeUse(use_counts, value),
            else => {},
        }
    }
    for (branch_only, 0..) |*is_only, index| {
        is_only.* = branch_uses[index] and use_counts[index] == 1;
    }
    return branch_only;
}


fn emitInstr(w: anytype, inst: Instr, tmp: *Reg, store: anytype) !void {
    switch (inst) {
        .const_int => |c| try w.print("    %r{d} =l copy {d}\n", .{ c.dest, c.value }),
        .const_str => |c| try w.print("    %r{d} =l copy $str_{d}\n", .{ c.dest, c.sym }),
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
            const idx = std.mem.indexOfScalar(u32, qbe_ftab, c.name) orelse return error.UnsupportedCall;
            try w.print("    %r{d} =l copy {d}\n", .{ c.dest, idx });
        },
        .call_indirect => |c| {
            // ftab[callee] : l'indice vient toujours d'un fn_ref (closure construite par la lowering,
            // arite verifiee avant l'appel) ; il n'est donc jamais hors table.
            try w.print("    %t{d} =l shl %r{d}, 3\n", .{ tmp.*, c.callee });
            try w.print("    %t{d} =l add $__ftab, %t{d}\n", .{ tmp.* + 1, tmp.* });
            try w.print("    %t{d} =l loadl %t{d}\n", .{ tmp.* + 2, tmp.* + 1 });
            try w.print("    %r{d} =l call %t{d}(", .{ c.dest, tmp.* + 2 });
            for (c.args, 0..) |arg, i| {
                try w.print("{s}l %r{d}", .{ if (i > 0) ", " else "", arg });
            }
            try w.writeAll(")\n");
            tmp.* += 3;
        },
        .extern_call => |c| {
            const st = store orelse return error.NoStoreForExternCall;
            const name_z = st.interner.resolve(c.name);
            const name = if (name_z.len > 0 and name_z[0] == '@') name_z[1..] else name_z;

            // Intrinsics mémoire indexées : abaisser directement en IL QBE
            // plutôt que d'appeler un helper par accès. Les arguments sont
            // déjà évalués par MIR dans leur ordre source ; on conserve
            // index * 8, l'addition de pointeur et le load/store 64 bits.
            // Le helper reste disponible pour les appels externes explicites.
            if (std.mem.eql(u8, name, "__peek_int64") and c.args.len == 2) {
                try w.print("    %t{d} =l mul %r{d}, 8\n", .{ tmp.*, c.args[1] });
                try w.print("    %t{d} =l add %r{d}, %t{d}\n", .{ tmp.* + 1, c.args[0], tmp.* });
                try w.print("    %r{d} =l loadl %t{d}\n", .{ c.dest, tmp.* + 1 });
                tmp.* += 2;
                return;
            }
            if (std.mem.eql(u8, name, "__poke_int64") and c.args.len == 3) {
                try w.print("    %t{d} =l mul %r{d}, 8\n", .{ tmp.*, c.args[1] });
                try w.print("    %t{d} =l add %r{d}, %t{d}\n", .{ tmp.* + 1, c.args[0], tmp.* });
                try w.print("    storel %r{d}, %t{d}\n", .{ c.args[2], tmp.* + 1 });
                try w.print("    %r{d} =l copy 0\n", .{c.dest});
                tmp.* += 2;
                return;
            }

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

fn emitTerm(w: anytype, blk: *const BasicBlock, branch_cond_tmp: ?Reg) !void {
    switch (blk.terminator) {
        .jump => |t| try w.print("    jmp @b{d}\n", .{t}),
        .branch => |b| {
            if (branch_cond_tmp) |tmp_reg| {
                try w.print("    jnz %t{d}, @b{d}, @b{d}\n", .{ tmp_reg, b.then_block, b.else_block });
            } else {
                try w.print("    jnz %r{d}, @b{d}, @b{d}\n", .{ b.cond, b.then_block, b.else_block });
            }
        },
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

test "QBE inlines indexed i64 memory intrinsics" {
    const allocator = std.testing.allocator;
    const FakeInterner = struct {
        name: []const u8,
        fn resolve(self: *@This(), _: u32) []const u8 {
            return self.name;
        }
    };
    const FakeStore = struct { interner: FakeInterner };

    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(allocator);
    const writer = output.writer(allocator);
    var tmp: Reg = 10;
    var fake_store = FakeStore{ .interner = .{ .name = "__peek_int64" } };

    const peek_args = [_]Reg{ 2, 3 };
    const peek: Instr = .{ .extern_call = .{ .dest = 7, .name = 1, .args = &peek_args } };
    try emitInstr(writer, peek, &tmp, @as(?*FakeStore, &fake_store));
    try std.testing.expect(std.mem.indexOf(u8, output.items, "mul %r3, 8") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "add %r2, %t10") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "%r7 =l loadl %t11") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "call $__peek_int64") == null);
    try std.testing.expectEqual(@as(Reg, 12), tmp);

    output.clearRetainingCapacity();
    fake_store.interner.name = "__poke_int64";
    const poke_args = [_]Reg{ 4, 5, 6 };
    const poke: Instr = .{ .extern_call = .{ .dest = 8, .name = 1, .args = &poke_args } };
    try emitInstr(writer, poke, &tmp, @as(?*FakeStore, &fake_store));
    try std.testing.expect(std.mem.indexOf(u8, output.items, "mul %r5, 8") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "add %r4, %t12") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "storel %r6, %t13") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "%r8 =l copy 0") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.items, "call $__poke_int64") == null);
    try std.testing.expectEqual(@as(Reg, 14), tmp);
}


test "QBE keeps indexed i64 calls generic when arity is invalid" {
    const allocator = std.testing.allocator;
    const FakeInterner = struct {
        name: []const u8,
        fn resolve(self: *@This(), _: u32) []const u8 {
            return self.name;
        }
    };
    const FakeStore = struct { interner: FakeInterner };

    var output: std.ArrayList(u8) = .empty;
    defer output.deinit(allocator);
    const writer = output.writer(allocator);
    var tmp: Reg = 20;
    var fake_store = FakeStore{ .interner = .{ .name = "__peek_int64" } };
    const args = [_]Reg{ 2 };
    const call: Instr = .{ .extern_call = .{ .dest = 7, .name = 1, .args = &args } };

    try emitInstr(writer, call, &tmp, @as(?*FakeStore, &fake_store));
    try std.testing.expect(std.mem.indexOf(u8, output.items, "call $__peek_int64(l %r2)") != null);
    try std.testing.expectEqual(@as(Reg, 20), tmp);
}

test "QBE branches directly on a single-use comparison word" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    _ = try mf.newBlock();
    _ = try mf.newBlock();
    mf.next_value = 3;
    try mf.blocks.items[0].instrs.append(allocator, .{
        .cmp_lt = .{ .dest = 2, .lhs = 0, .rhs = 1 },
    });
    mf.blocks.items[0].terminator = .{ .branch = .{ .cond = 2, .then_block = 1, .else_block = 2 } };
    mf.blocks.items[1].terminator = .{ .ret = 0 };
    mf.blocks.items[2].terminator = .{ .ret = 1 };

    const qbe = try emitQbe(allocator, &mf);
    defer allocator.free(qbe);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "    %t3 =w csltl %r0, %r1\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "    jnz %t3, @b1, @b2\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "%r2 =l extsw %t3") == null);
}

test "QBE keeps canonical i64 comparison when it has another use" {
    const allocator = std.testing.allocator;
    var mf = MirFunction.init(allocator);
    defer mf.deinit();

    _ = try mf.newBlock();
    _ = try mf.newBlock();
    _ = try mf.newBlock();
    mf.next_value = 4;
    try mf.blocks.items[0].instrs.append(allocator, .{
        .cmp_eq = .{ .dest = 2, .lhs = 0, .rhs = 1 },
    });
    try mf.blocks.items[0].instrs.append(allocator, .{
        .add = .{ .dest = 3, .lhs = 2, .rhs = 0 },
    });
    mf.blocks.items[0].terminator = .{ .branch = .{ .cond = 2, .then_block = 1, .else_block = 2 } };
    mf.blocks.items[1].terminator = .{ .ret = 3 };
    mf.blocks.items[2].terminator = .{ .ret = 3 };

    const qbe = try emitQbe(allocator, &mf);
    defer allocator.free(qbe);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "%r2 =l extsw %t4") != null);
    try std.testing.expect(std.mem.indexOf(u8, qbe, "    jnz %r2, @b1, @b2\n") != null);
}
