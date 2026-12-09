//! Interpreteur de MIR (E1, etape 1).
//!
//! Execute une `MirFunction` racine (avec ses `fn_defs`) SANS passer par QBE
//! ni WASM. Meme modele d'execution que le code compile :
//!   - registres i64 (arithmetique modulo 2^64, comparaisons sur 64 bits) ;
//!   - memoire native : `alloc` / `load_at` / `store_at` manipulent de vraies
//!     adresses ; une chaine est l'adresse d'un tampon NUL-termine ;
//!   - les memes primitives externes que les preludes QBE/WAT (__peek_byte,
//!     __strcat, __streq, __int_to_string, strcmp, ...).
//! Les appels utilisateur n'utilisent PAS la pile Zig : une pile de trames
//! sur le tas (profondeur bornee par la memoire, pas par la pile du
//! processus), avec appel terminal sans croissance de pile comme le fait le
//! code genere.
//!
//! Principe de surete : aucune valeur inventee. Une primitive externe
//! inconnue, une adresse invalide, une division par zero ou un depassement de
//! pile s'arretent avec une erreur explicite.
//!
//! Remplace `MirFunction.execute` (ancien oracle : `rem` calcule un quotient,
//! pas de memoire, appels externes ignores, 1000 blocs maximum).

const std = @import("std");
const mir_types = @import("types.zig");
const mir_mod = @import("../mir.zig");
const platform = @import("platform");

const MirFunction = mir_mod.MirFunction;
const Instr = mir_types.Instr;
const Reg = mir_types.Reg;
const BlockId = mir_types.BlockId;

/// Mot machine 64 bits : un entier MIR negatif est un motif binaire valide
/// (ex. AT_FDCWD = -100 pour openat), pas une erreur. `@intCast` sur un
/// negatif paniquait (Debug) ou etait indefini (ReleaseFast).
fn word(v: i64) usize {
    return @truncate(@as(u64, @bitCast(v)));
}

pub const RunError = error{
    OutOfMemory,
    DivisionByZero,
    Overflow,
    BadPointer,
    UnsupportedExtern,
    UndefinedFunction,
    UndefinedVariable,
    BadPhi,
    NoStore,
    BadArity,
    StackOverflow,
    NoReturn,
    /// `@abort` : repli des fonctions sans clause generale (politique T12).
    Aborted,
};

const Frame = struct {
    f: *const MirFunction,
    regs: []i64,
    /// Position de la pile de registres avant cette trame (restauree au depilement).
    save_cur: usize = 0,
    save_top: usize = 0,
    block: BlockId,
    pc: usize,
    prev: BlockId,
    ret_dest: Reg,
};

pub const Options = struct {
    /// argv exposee a `@argv` (global `heaven_argv`).
    argv: []const []const u8 = &.{"prog"},
    /// Plafond de memoire des registres de toutes les trames (octets).
    max_frame_bytes: usize = 2 * 1024 * 1024 * 1024,
};

pub const Machine = struct {
    gpa: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    root: *MirFunction,
    globals: std.AutoHashMap(u32, i64),
    frames: std.ArrayListUnmanaged(Frame) = .{},
    reg_count: std.AutoHashMap(*const MirFunction, usize),
    str_addr: std.AutoHashMap(u32, usize),
    frame_bytes: usize = 0,
    max_frame_bytes: usize,
    /// Pile de registres : blocs contigus, bump + rewind (pas d'alloc par appel).
    chunks: std.ArrayListUnmanaged([]i64) = .{},
    cur: usize = 0,
    top: usize = 0,
    /// C1 : table des fonctions referencees (cf. MirFunction.collectFtab).
    ftab: []u32 = &.{},

    pub fn init(gpa: std.mem.Allocator, root: *MirFunction, opts: Options) !Machine {
        var m = Machine{
            .gpa = gpa,
            .arena = std.heap.ArenaAllocator.init(gpa),
            .root = root,
            .globals = std.AutoHashMap(u32, i64).init(gpa),
            .reg_count = std.AutoHashMap(*const MirFunction, usize).init(gpa),
            .str_addr = std.AutoHashMap(u32, usize).init(gpa),
            .max_frame_bytes = opts.max_frame_bytes,
        };
        errdefer m.deinit();
        m.ftab = try root.collectFtab(gpa);
        // heaven_argv : tableau de char*, comme le $main genere.
        if (root.store) |st| {
            if (st.interner.lookup("heaven_argv")) |sym| {
                const a = m.arena.allocator();
                const arr = try a.alloc(usize, opts.argv.len + 1);
                for (opts.argv, 0..) |s, i| {
                    const buf = try a.alloc(u8, s.len + 1);
                    @memcpy(buf[0..s.len], s);
                    buf[s.len] = 0;
                    arr[i] = @intFromPtr(buf.ptr);
                }
                arr[opts.argv.len] = 0;
                try m.globals.put(sym, @bitCast(@as(u64, @intFromPtr(arr.ptr))));
            }
        }
        return m;
    }

    pub fn deinit(self: *Machine) void {
        if (self.ftab.len > 0) self.gpa.free(self.ftab);
        self.frames.deinit(self.gpa);
        self.globals.deinit();
        self.reg_count.deinit();
        for (self.chunks.items) |c| self.gpa.free(c);
        self.chunks.deinit(self.gpa);
        self.str_addr.deinit();
        self.arena.deinit();
    }

    fn regCount(self: *Machine, f: *const MirFunction) !usize {
        if (self.reg_count.get(f)) |n| return n;
        var mx: usize = 0;
        for (f.blocks.items) |blk| {
            for (blk.instrs.items) |inst| {
                switch (inst) {
                    .const_int => |c| mx = @max(mx, c.dest),
                    .const_str => |c| mx = @max(mx, c.dest),
                    inline .add, .sub, .mul, .div, .rem, .band, .bor, .shl, .shr, .cmp_lt, .cmp_eq => |a| mx = @max(mx, @max(a.dest, @max(a.lhs, a.rhs))),
                    .load => |l| mx = @max(mx, l.dest),
                    .store => |s| mx = @max(mx, s.src),
                    .alloc => |a| mx = @max(mx, a.dest),
                    .load_at => |l| mx = @max(mx, @max(l.dest, l.base)),
                    .store_at => |s| mx = @max(mx, @max(s.base, s.src)),
                    .phi => |p| {
                        mx = @max(mx, p.dest);
                        for (p.incoming) |e| mx = @max(mx, e.value);
                    },
                    .call_user => |c| {
                        mx = @max(mx, c.dest);
                        for (c.args) |r| mx = @max(mx, r);
                    },
                    .extern_call => |c| {
                        mx = @max(mx, c.dest);
                        for (c.args) |r| mx = @max(mx, r);
                    },
                    .fn_ref => |c| mx = @max(mx, c.dest),
                    .call_indirect => |c| {
                        mx = @max(mx, @max(c.dest, c.callee));
                        for (c.args) |r| mx = @max(mx, r);
                    },
                    .jump, .branch, .ret => {},
                }
            }
            switch (blk.terminator) {
                .branch => |b| mx = @max(mx, b.cond),
                .ret => |r| mx = @max(mx, r),
                else => {},
            }
        }
        const n = mx + 1;
        try self.reg_count.put(f, n);
        return n;
    }

    const chunk_words: usize = 1 << 16;

    fn stackAlloc(self: *Machine, n: usize) ![]i64 {
        while (true) {
            if (self.cur < self.chunks.items.len) {
                const c = self.chunks.items[self.cur];
                if (self.top + n <= c.len) {
                    const r = c[self.top .. self.top + n];
                    self.top += n;
                    return r;
                }
                self.cur += 1;
                self.top = 0;
                continue;
            }
            const c = try self.gpa.alloc(i64, @max(chunk_words, n));
            try self.chunks.append(self.gpa, c);
        }
    }

    fn pushFrame(self: *Machine, f: *const MirFunction, ret_dest: Reg) !*Frame {
        const n = try self.regCount(f);
        const bytes = n * @sizeOf(i64);
        if (self.frame_bytes + bytes > self.max_frame_bytes) return error.StackOverflow;
        const sc = self.cur;
        const st = self.top;
        const regs = try self.stackAlloc(n);
        @memset(regs, 0);
        self.frame_bytes += bytes;
        try self.frames.append(self.gpa, .{ .f = f, .regs = regs, .save_cur = sc, .save_top = st, .block = 0, .pc = 0, .prev = 0, .ret_dest = ret_dest });
        return &self.frames.items[self.frames.items.len - 1];
    }

    fn popFrame(self: *Machine) void {
        const fr = self.frames.pop().?;
        self.frame_bytes -= fr.regs.len * @sizeOf(i64);
        self.cur = fr.save_cur;
        self.top = fr.save_top;
    }

    /// Entree dans un bloc : phis de tete evalues en parallele depuis `prev`.
    fn enterBlock(self: *Machine, fr: *Frame, block: BlockId) !void {
        fr.prev = fr.block;
        fr.block = block;
        fr.pc = 0;
        const instrs = fr.f.blocks.items[block].instrs.items;
        var nphi: usize = 0;
        while (nphi < instrs.len and instrs[nphi] == .phi) nphi += 1;
        if (nphi == 0) return;
        var tmp: [64]i64 = undefined;
        const heap_tmp = if (nphi > tmp.len) try self.gpa.alloc(i64, nphi) else null;
        defer if (heap_tmp) |h| self.gpa.free(h);
        const vals: []i64 = if (heap_tmp) |h| h else tmp[0..nphi];
        for (instrs[0..nphi], 0..) |inst, i| {
            const p = inst.phi;
            var found = false;
            for (p.incoming) |e| {
                if (e.block == fr.prev) {
                    vals[i] = fr.regs[e.value];
                    found = true;
                    break;
                }
            }
            if (!found) return error.BadPhi;
        }
        for (instrs[0..nphi], 0..) |inst, i| fr.regs[inst.phi.dest] = vals[i];
        fr.pc = nphi;
    }

    fn strAddr(self: *Machine, sym: u32) !usize {
        if (self.str_addr.get(sym)) |a| return a;
        if (sym >= self.root.str_pool.items.len) return error.UndefinedVariable;
        const s = self.root.str_pool.items[sym];
        const buf = try self.arena.allocator().alloc(u8, s.len + 1);
        @memcpy(buf[0..s.len], s);
        buf[s.len] = 0;
        const a = @intFromPtr(buf.ptr);
        try self.str_addr.put(sym, a);
        return a;
    }

    fn ptrOf(v: i64) RunError![*]u8 {
        const a: usize = @intCast(@as(u64, @bitCast(v)));
        if (a < 4096) return error.BadPointer;
        return @ptrFromInt(a);
    }

    fn cstr(v: i64) RunError![:0]const u8 {
        const p = try ptrOf(v);
        return std.mem.span(@as([*:0]const u8, @ptrCast(p)));
    }

    fn newCString(self: *Machine, parts: []const []const u8) !i64 {
        var total: usize = 0;
        for (parts) |p| total += p.len;
        const buf = try self.arena.allocator().alloc(u8, total + 1);
        var o: usize = 0;
        for (parts) |p| {
            @memcpy(buf[o .. o + p.len], p);
            o += p.len;
        }
        buf[total] = 0;
        return @bitCast(@as(u64, @intFromPtr(buf.ptr)));
    }

    fn externCall(self: *Machine, name_in: []const u8, a: []const i64) RunError!i64 {
        const name = if (name_in.len > 0 and name_in[0] == '@') name_in[1..] else name_in;
        const eql = std.mem.eql;
        if (eql(u8, name, "strlen")) {
            if (a.len != 1) return error.BadArity;
            return @intCast((try cstr(a[0])).len);
        }
        if (eql(u8, name, "strcmp")) {
            if (a.len != 2) return error.BadArity;
            const x = try cstr(a[0]);
            const y = try cstr(a[1]);
            return switch (std.mem.order(u8, x, y)) {
                .lt => -1,
                .eq => 0,
                .gt => 1,
            };
        }
        if (eql(u8, name, "__streq")) {
            if (a.len != 2) return error.BadArity;
            return @intFromBool(eql(u8, try cstr(a[0]), try cstr(a[1])));
        }
        if (eql(u8, name, "__strcat")) {
            if (a.len != 2) return error.BadArity;
            return self.newCString(&.{ try cstr(a[0]), try cstr(a[1]) });
        }
        if (eql(u8, name, "__int_to_string")) {
            if (a.len != 1) return error.BadArity;
            var buf: [24]u8 = undefined;
            const s = std.fmt.bufPrint(&buf, "{d}", .{a[0]}) catch unreachable;
            return self.newCString(&.{s});
        }
        if (eql(u8, name, "__peek_byte")) {
            if (a.len != 2) return error.BadArity;
            const p = try ptrOf(a[0] +% a[1]);
            return p[0];
        }
        if (eql(u8, name, "__poke_byte")) {
            if (a.len != 3) return error.BadArity;
            const p = try ptrOf(a[0] +% a[1]);
            p[0] = @truncate(@as(u64, word(a[2])));
            return 0;
        }
        if (eql(u8, name, "__memset")) {
            if (a.len != 3) return error.BadArity;
            if (a[2] < 0) return error.BadPointer;
            const n: usize = @intCast(a[2]);
            if (n > 0) {
                const p = try ptrOf(a[0]);
                @memset(p[0..n], @truncate(@as(u64, word(a[1]))));
            }
            return 0;
        }
        if (eql(u8, name, "__raw_alloc")) {
            if (a.len != 1) return error.BadArity;
            if (a[0] < 0) return error.BadPointer;
            const n: usize = @intCast(a[0]);
            const buf = try self.arena.allocator().alloc(u8, @max(n, 1));
            return @bitCast(@as(u64, @intFromPtr(buf.ptr)));
        }
        if (eql(u8, name, "__raw_free")) {
            // Comme le prelude WAT : la memoire est rendue a la fin de l'execution.
            if (a.len != 2) return error.BadArity;
            return 0;
        }
        if (eql(u8, name, "__str_of_bytes")) {
            if (a.len != 2) return error.BadArity;
            if (a[1] < 0) return error.BadPointer;
            const n: usize = @intCast(a[1]);
            const src = try ptrOf(a[0]);
            return self.newCString(&.{src[0..n]});
        }
        // peek_int64 p o : mot 64 bits a p + o*8 (index par element, comme
        // l'interpreteur principal). Lecture little-endian, comme load_at.
        if (eql(u8, name, "__peek_int64")) {
            if (a.len != 2) return error.BadArity;
            const p = try ptrOf(a[0] +% (a[1] << 3));
            return std.mem.readInt(i64, p[0..8], .little);
        }
        // poke_int64 p o v : ecrit 8 octets a p + o*8 ; rend 0 (unit).
        if (eql(u8, name, "__poke_int64")) {
            if (a.len != 3) return error.BadArity;
            const p = try ptrOf(a[0] +% (a[1] << 3));
            std.mem.writeInt(i64, p[0..8], a[2], .little);
            return 0;
        }
        // raw_syscall6 n a1..a6 : syscall Linux brut. Meme regle plateforme
        // que l'interpreteur principal : delegation a platform.intrinsics,
        // qui rend -1 hors Linux (pas de valeur inventee).
        if (eql(u8, name, "__raw_syscall6")) {
            if (a.len != 7) return error.BadArity;
            return platform.intrinsics.rawSyscall(
                 word(a[0]),
                6,
                .{  word(a[1]),  word(a[2]),  word(a[3]),  word(a[4]),  word(a[5]),  word(a[6]) },
            );
        }
        if (eql(u8, name, "abort")) return error.Aborted;
        return error.UnsupportedExtern;
    }

    /// Execute la racine ; rend la valeur retournee.
    pub fn run(self: *Machine) RunError!i64 {
        if (self.root.blocks.items.len == 0) return 0;
        const store = self.root.store;
        _ = try self.pushFrame(self.root, 0);
        while (true) {
            var fr = &self.frames.items[self.frames.items.len - 1];
            const blk = &fr.f.blocks.items[fr.block];
            if (fr.pc < blk.instrs.items.len) {
                const inst = blk.instrs.items[fr.pc];
                fr.pc += 1;
                const r = fr.regs;
                switch (inst) {
                    .const_int => |c| r[c.dest] = c.value,
                    .const_str => |c| r[c.dest] = @bitCast(@as(u64, try self.strAddr(c.sym))),
                    .add => |x| r[x.dest] = r[x.lhs] +% r[x.rhs],
                    .sub => |x| r[x.dest] = r[x.lhs] -% r[x.rhs],
                    .mul => |x| r[x.dest] = r[x.lhs] *% r[x.rhs],
                    .div => |x| {
                        if (r[x.rhs] == 0) return error.DivisionByZero;
                        if (r[x.lhs] == std.math.minInt(i64) and r[x.rhs] == -1) return error.Overflow;
                        r[x.dest] = @divTrunc(r[x.lhs], r[x.rhs]);
                    },
                    .rem => |x| {
                        if (r[x.rhs] == 0) return error.DivisionByZero;
                        if (r[x.lhs] == std.math.minInt(i64) and r[x.rhs] == -1) return error.Overflow;
                        r[x.dest] = @rem(r[x.lhs], r[x.rhs]);
                    },
                    .band => |x| r[x.dest] = r[x.lhs] & r[x.rhs],
                    .bor => |x| r[x.dest] = r[x.lhs] | r[x.rhs],
                    // compte masque a 6 bits, comme x86/QBE/WASM (la lowering garde les hors-plage)
                    .shl => |x| r[x.dest] = r[x.lhs] << @as(u6, @truncate(@as(u64, @bitCast(r[x.rhs])))),
                    .shr => |x| r[x.dest] = r[x.lhs] >> @as(u6, @truncate(@as(u64, @bitCast(r[x.rhs])))),
                    .cmp_lt => |x| r[x.dest] = @intFromBool(r[x.lhs] < r[x.rhs]),
                    .cmp_eq => |x| r[x.dest] = @intFromBool(r[x.lhs] == r[x.rhs]),
                    .load => |l| r[l.dest] = self.globals.get(l.sym) orelse return error.UndefinedVariable,
                    .store => |s| try self.globals.put(s.sym, r[s.src]),
                    .alloc => |al| {
                        const buf = try self.arena.allocator().alignedAlloc(u8, .@"16", @max(@as(usize, al.size), 1));
                        @memset(buf, 0);
                        r[al.dest] = @bitCast(@as(u64, @intFromPtr(buf.ptr)));
                    },
                    .load_at => |l| {
                        const p = try ptrOf(r[l.base] +% @as(i64, l.offset));
                        r[l.dest] = std.mem.readInt(i64, p[0..8], .little);
                    },
                    .store_at => |s| {
                        const p = try ptrOf(r[s.base] +% @as(i64, s.offset));
                        std.mem.writeInt(i64, p[0..8], r[s.src], .little);
                    },
                    .phi => {}, // traites a l'entree du bloc
                    .jump, .branch, .ret => unreachable,
                    .extern_call => |c| {
                        const st = store orelse return error.NoStore;
                        var buf: [8]i64 = undefined;
                        if (c.args.len > buf.len) return error.BadArity;
                        for (c.args, 0..) |reg, i| buf[i] = r[reg];
                        r[c.dest] = try self.externCall(st.interner.resolve(c.name), buf[0..c.args.len]);
                    },
                    .fn_ref => |c| {
                        const idx = std.mem.indexOfScalar(u32, self.ftab, c.name) orelse return error.UndefinedFunction;
                        r[c.dest] = @intCast(idx);
                    },
                    .call_user, .call_indirect => {
                        const c = switch (inst) {
                            inline .call_user, .call_indirect => |x| .{ .dest = x.dest, .args = x.args },
                            else => unreachable,
                        };
                        // call_indirect : le callee est un indice de ftab ; un indice hors table est
                        // une erreur bruyante (jamais un saut dans le vide).
                        const target: u32 = switch (inst) {
                            .call_user => |cu| cu.name,
                            .call_indirect => |ci| blk: {
                                const idx = r[ci.callee];
                                if (idx < 0 or idx >= @as(i64, @intCast(self.ftab.len))) return error.UndefinedFunction;
                                break :blk self.ftab[@intCast(idx)];
                            },
                            else => unreachable,
                        };
                        const def = self.root.fn_defs.getPtr(target) orelse return error.UndefinedFunction;
                        if (def.param_regs.len != c.args.len) return error.BadArity;
                        var buf: [16]i64 = undefined;
                        if (c.args.len > buf.len) return error.BadArity;
                        for (c.args, 0..) |reg, i| buf[i] = r[reg];
                        // Appel terminal : la trame courante est remplacee.
                        const is_tail = fr.pc == blk.instrs.items.len and blk.terminator == .ret and blk.terminator.ret == c.dest;
                        var ret_dest = c.dest;
                        if (is_tail and self.frames.items.len > 1) {
                            ret_dest = fr.ret_dest;
                            self.popFrame();
                        }
                        const nf = try self.pushFrame(&def.fn_mir, ret_dest);
                        for (def.param_regs, 0..) |pr, i| nf.regs[pr] = buf[i];
                    },
                }
                continue;
            }
            switch (blk.terminator) {
                .jump => |t| try self.enterBlock(fr, t),
                .branch => |b| try self.enterBlock(fr, if (fr.regs[b.cond] != 0) b.then_block else b.else_block),
                .ret => |rv| {
                    const v = fr.regs[rv];
                    const dest = fr.ret_dest;
                    self.popFrame();
                    if (self.frames.items.len == 0) return v;
                    self.frames.items[self.frames.items.len - 1].regs[dest] = v;
                },
                .fallthrough => return error.NoReturn,
            }
        }
    }
};

/// Raccourci : execute `root` avec les options par defaut.
pub fn runRoot(gpa: std.mem.Allocator, root: *MirFunction, opts: Options) RunError!i64 {
    var m = try Machine.init(gpa, root, opts);
    defer m.deinit();
    return m.run();
}

test "word — un entier negatif est un mot machine, pas une erreur (AT_FDCWD)" {
    try std.testing.expectEqual(@as(usize, 0xFFFF_FFFF_FFFF_FF9C), word(-100));
    try std.testing.expectEqual(@as(usize, 0), word(0));
    try std.testing.expectEqual(@as(usize, 42), word(42));
}
