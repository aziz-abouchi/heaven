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
const data_stack_mod = @import("data_stack");
const DataStack = data_stack_mod.DataStack;
const mir_types = @import("types.zig");
pub const cost_model = @import("cost_model.zig");
const mir_mod = @import("../mir.zig");
const expr_mod = @import("expr");
const platform = @import("platform");
const builtin = @import("builtin");
const is_freestanding = builtin.target.os.tag == .freestanding;
const NoopRuntimeMutex = struct {
    pub fn lock(_: *@This()) void {}
    pub fn unlock(_: *@This()) void {}
};
pub const RuntimeMutex = if (builtin.cpu.arch == .wasm32) NoopRuntimeMutex else std.Thread.Mutex;

inline fn tracePrint(comptime fmt: []const u8, args: anytype) void {
    if (comptime is_freestanding) return;
    if (platform.getenv("HEAVEN_DEBUG") == null) return;
    platform.debug.print(fmt, args);
}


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
    UnsupportedGlobalValue,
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
    /// Environnement persistant du langage, consulte uniquement au load.
    env: ?*const expr_mod.Env = null,
    /// Taille maximale de la region de donnees de cette execution.
    max_data_bytes: usize = 16 * 1024 * 1024,
    /// Compteurs de cout (R0, cf. cost_model.zig). `null` : aucune mesure, aucun surcout.
    cost: ?*cost_model.CostStats = null,
    /// Etat partage entre plusieurs evaluations MIR du meme Store.
    state: ?*RuntimeState = null,
};

/// Etat d'execution MIR persistant. Les globals et la region de donnees vivent
/// au-dela d'une Machine : les adresses stockees dans les globals restent valides
/// entre deux appels, jusqu'au deinit de cet etat.
pub const RuntimeState = struct {
    gpa: std.mem.Allocator,
    globals: std.AutoHashMap(u32, i64),
    data_storage: []u8,
    data_stack: DataStack,
    mutex: RuntimeMutex = .{},

    pub const DEFAULT_DATA_BYTES: usize = 16 * 1024 * 1024;

    pub fn init(gpa: std.mem.Allocator, max_data_bytes: usize) !RuntimeState {
        if (max_data_bytes == 0) return error.OutOfMemory;
        const storage = try std.heap.page_allocator.alloc(u8, max_data_bytes);
        return .{
            .gpa = gpa,
            .globals = std.AutoHashMap(u32, i64).init(gpa),
            .data_storage = storage,
            .data_stack = DataStack.init(storage),
        };
    }

    pub fn deinit(self: *RuntimeState) void {
        self.globals.deinit();
        std.heap.page_allocator.free(self.data_storage);
        self.* = undefined;
    }
};

pub const Machine = struct {
    gpa: std.mem.Allocator,
    /// Region de donnees a bump-pointer, reservee une fois hors du heap general.
    data_storage: []u8,
    data_stack: DataStack,
    owns_data_storage: bool,
    runtime_state: ?*RuntimeState = null,
    state_lock_held: bool = false,
    root: *MirFunction,
    env: ?*const expr_mod.Env,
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
    cost: ?*cost_model.CostStats = null,

    pub fn init(gpa: std.mem.Allocator, root: *MirFunction, opts: Options) !Machine {
        if (opts.state == null and opts.max_data_bytes == 0) return error.OutOfMemory;
        if (opts.state) |state| state.mutex.lock();
        var init_lock_held = opts.state != null;
        errdefer if (init_lock_held) {
            if (opts.state) |state| state.mutex.unlock();
        };
        const data_storage = if (opts.state) |state|
            state.data_storage
        else
            try std.heap.page_allocator.alloc(u8, opts.max_data_bytes);
        const data_stack = if (opts.state) |state|
            state.data_stack
        else
            DataStack.init(data_storage);
        var m = Machine{
            .gpa = gpa,
            .data_storage = data_storage,
            .data_stack = data_stack,
            .owns_data_storage = opts.state == null,
            .runtime_state = opts.state,
            .state_lock_held = init_lock_held,
            .root = root,
            .env = opts.env,
            .globals = std.AutoHashMap(u32, i64).init(gpa),
            .reg_count = std.AutoHashMap(*const MirFunction, usize).init(gpa),
            .str_addr = std.AutoHashMap(u32, usize).init(gpa),
            .max_frame_bytes = opts.max_frame_bytes,
            .cost = opts.cost,
        };
        errdefer m.deinit();
        init_lock_held = false; // le verrou appartient maintenant a Machine.deinit
        m.ftab = try root.collectFtab(gpa);
        // heaven_argv : tableau de char*, comme le $main genere.
        if (root.store) |st| {
            if (st.interner.lookup("heaven_argv")) |sym| {
                const arr_len = std.math.add(usize, opts.argv.len, 1) catch return error.OutOfMemory;
                const arr_bytes_len = std.math.mul(usize, arr_len, @sizeOf(usize)) catch return error.OutOfMemory;
                const arr_mem = try m.dataAlloc(arr_bytes_len, @alignOf(usize));
                const arr_ptr: [*]usize = @ptrCast(@alignCast(arr_mem.ptr));
                const arr = arr_ptr[0..arr_len];
                for (opts.argv, 0..) |s, i| {
                    const buf_len = std.math.add(usize, s.len, 1) catch return error.OutOfMemory;
                    const buf = try m.dataAlloc(buf_len, 1);
                    @memcpy(buf[0..s.len], s);
                    buf[s.len] = 0;
                    arr[i] = @intFromPtr(buf.ptr);
                }
                arr[opts.argv.len] = 0;
                try m.globalPut(sym, @bitCast(@as(u64, @intFromPtr(arr.ptr))));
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
        if (self.runtime_state) |state| {
            state.data_stack = self.data_stack;
            if (self.state_lock_held) {
                self.state_lock_held = false;
                state.mutex.unlock();
            }
        } else if (self.owns_data_storage) {
            std.heap.page_allocator.free(self.data_storage);
        }
    }

    fn globalGet(self: *const Machine, sym: u32) ?i64 {
        // Les écritures MIR persistantes sont prioritaires sur le fallback Env local.
        if (self.runtime_state) |state| {
            if (state.globals.get(sym)) |value| return value;
        }
        return self.globals.get(sym);
    }

    fn globalPut(self: *Machine, sym: u32, value: i64) !void {
        if (self.runtime_state) |state| {
            try state.globals.put(sym, value);
        } else {
            try self.globals.put(sym, value);
        }
    }

    fn dataAlloc(self: *Machine, size: usize, alignment: usize) RunError![]u8 {
        return self.data_stack.alloc(size, alignment) catch return error.OutOfMemory;
    }

    pub fn dataMemoryUsed(self: *const Machine) usize {
        return self.data_stack.used();
    }

    pub fn dataMemoryPeak(self: *const Machine) usize {
        return self.data_stack.peakUsed();
    }

    /// Résout un global seulement lorsqu'il est effectivement lu.
    /// Les valeurs écrites auparavant par `.store` restent prioritaires.
    fn loadGlobal(self: *Machine, sym: u32) RunError!i64 {
        if (self.globalGet(sym)) |value| return value;

        const env = self.env orelse return error.UndefinedVariable;
        const id = env.get(sym) orelse return error.UndefinedVariable;
        const st = self.root.store orelse return error.NoStore;

        if (id >= st.nodes.items.len) return error.UnsupportedGlobalValue;
        const node = st.get(id);
        if (node.tag != .lit) return error.UnsupportedGlobalValue;

        const lit_idx: usize = @intCast(node.aux);
        if (lit_idx >= st.lits.items.len) return error.UnsupportedGlobalValue;

        const value: i64 = switch (st.lits.items[lit_idx]) {
            .int => |v| v,
            .boolean => |v| @intFromBool(v),
            .str => |str_sym| blk: {
                if (str_sym >= st.interner.list.items.len)
                    return error.UnsupportedGlobalValue;
                const source = st.interner.resolve(str_sym);
                const buf_len = std.math.add(usize, source.len, 1) catch return error.OutOfMemory;
                const buf = try self.dataAlloc(buf_len, 1);
                @memcpy(buf[0..source.len], source);
                buf[source.len] = 0;
                break :blk @bitCast(@as(u64, @intFromPtr(buf.ptr)));
            },
            else => return error.UnsupportedGlobalValue,
        };

        // Cache des valeurs Env dans la Machine seulement : une mutation Env
        // entre deux commandes doit rester visible. Les .store MIR, eux, persistent.
        try self.globals.put(sym, value);
        return value;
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
        return self.pushFrameMin(f, ret_dest, 0);
    }

    /// `min_regs` : taille minimale de la trame. regCount ne voit que les registres
    /// references par des instructions ; un parametre jamais utilise (`fn f(a, b) = a`)
    /// a pourtant un registre qui doit exister pour recevoir l'argument.
    fn pushFrameMin(self: *Machine, f: *const MirFunction, ret_dest: Reg, min_regs: usize) !*Frame {
        const n = @max(try self.regCount(f), min_regs);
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
        if (self.cost) |cs| try cs.onPhis(fr.f, nphi);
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
        const buf_len = std.math.add(usize, s.len, 1) catch return error.OutOfMemory;
        const buf = try self.dataAlloc(buf_len, 1);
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
        for (parts) |p| total = std.math.add(usize, total, p.len) catch return error.OutOfMemory;
        const buf_len = std.math.add(usize, total, 1) catch return error.OutOfMemory;
        const buf = try self.dataAlloc(buf_len, 1);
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
            const buf = try self.dataAlloc(@max(n, 1), 16);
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
                .{ word(a[1]), word(a[2]), word(a[3]), word(a[4]), word(a[5]), word(a[6]) },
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
        if (self.cost) |cs| try cs.onCall(self.root, 1);
        while (true) {
            var fr = &self.frames.items[self.frames.items.len - 1];
            const blk = &fr.f.blocks.items[fr.block];
            if (fr.pc < blk.instrs.items.len) {
                const instr_pc = fr.pc;
                const inst = blk.instrs.items[instr_pc];
                fr.pc += 1;
                if (self.cost) |cs| try cs.onInstr(fr.f, inst);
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
                    .load => |l| r[l.dest] = try self.loadGlobal(l.sym),
                    .store => |s| try self.globalPut(s.sym, r[s.src]),
                    .alloc => |al| {
                        const buf = try self.dataAlloc(@max(@as(usize, al.size), 1), 16);
                        @memset(buf, 0);
                        r[al.dest] = @bitCast(@as(u64, @intFromPtr(buf.ptr)));
                    },
                    .load_at => |l| {
                        const raw = r[l.base] +% @as(i64, l.offset);
                        if (@as(u64, @bitCast(raw)) < 4096) {
                            tracePrint(
                                "[BAD-LOAD] fn=0x{x} block={d} pc={d} base_reg={d} base=0x{x} offset={d} dest={d}\\n",
                                .{ @intFromPtr(fr.f), fr.block, instr_pc, l.base, @as(u64, @bitCast(r[l.base])), l.offset, l.dest },
                            );
                        }
                        if (@as(u64, @bitCast(raw)) < 4096) {
                            var it = self.root.fn_defs.iterator();
                            while (it.next()) |entry| {
                                if (&entry.value_ptr.fn_mir == fr.f) {
                                    const st = self.root.store orelse break;
                                    tracePrint(
                                        "[BAD-LOAD-FN] name={s} params={any}\\n",
                                        .{ st.interner.resolve(entry.key_ptr.*), entry.value_ptr.param_regs },
                                    );
                                    for (blk.instrs.items, 0..) |op, i| {
                                        tracePrint("[BAD-LOAD-IR] block={d} pc={d} op={any}\\n", .{ fr.block, i, op });
                                    }
                                    break;
                                }
                            }
                        }
                        const p = try ptrOf(raw);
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
                        const extern_name = st.interner.resolve(c.name);
                        tracePrint(
                            "[MIR-EXTERN] function={s} block={d} name={s} argc={d}\n",
                            .{ "<runtime>", fr.block, extern_name, c.args.len },
                        );
                        if (std.mem.eql(u8, extern_name, "@abort") or std.mem.eql(u8, extern_name, "abort")) {
                            var owner_name: []const u8 = if (fr.f == self.root) "<ROOT>" else "<unknown>";
                            tracePrint(
                                "[FRAME-ABORT] ptr=0x{x} root=0x{x} depth={d}\\n",
                                .{ @intFromPtr(fr.f), @intFromPtr(self.root), self.frames.items.len },
                            );
                            for (self.frames.items, 0..) |frame, fi| {
                                tracePrint(
                                    "[FRAME-STACK] index={d} ptr=0x{x} block={d} pc={d}\\n",
                                    .{ fi, @intFromPtr(frame.f), frame.block, frame.pc },
                                );
                            }
                            var it = self.root.fn_defs.iterator();
                            while (it.next()) |entry| {
                                tracePrint(
                                    "[FRAME-DEF] name={s} ptr=0x{x}\\n",
                                    .{ st.interner.resolve(entry.key_ptr.*), @intFromPtr(&entry.value_ptr.fn_mir) },
                                );
                            }
                            var it2 = self.root.fn_defs.iterator();
                            while (it2.next()) |entry| {
                                if (&entry.value_ptr.fn_mir == fr.f) {
                                    owner_name = st.interner.resolve(entry.key_ptr.*);
                                    tracePrint("[MIR-ABORT-PARAMS] count={d}\\n", .{entry.value_ptr.param_regs.len});
                                    for (entry.value_ptr.param_regs, 0..) |pr, pi| {
                                        const pname = if (pi < entry.value_ptr.param_names.len)
                                            st.interner.resolve(entry.value_ptr.param_names[pi])
                                        else
                                            "<unnamed>";
                                        tracePrint(
                                            "[MIR-ABORT-PARAM] index={d} name={s} reg={d} value={d} hex=0x{x}\\n",
                                            .{ pi, pname, pr, r[pr], @as(u64, @bitCast(r[pr])) },
                                        );
                                    }
                                    break;
                                }
                            }
                            tracePrint(
                                "\\n[MIR-ABORT] function={s} block={d} args={d}\\n",
                                .{ owner_name, fr.block, c.args.len },
                            );
                            for (c.args, 0..) |reg, ai| {
                                tracePrint(
                                    "[MIR-ABORT-ARG] index={d} reg={d} value={d}\\n",
                                    .{ ai, reg, r[reg] },
                                );
                            }
                            for (blk.instrs.items, 0..) |op, oi| {
                                tracePrint("[MIR-ABORT-IR] block={d} pc={d} op={any}\\n", .{ fr.block, oi, op });
                            }
                            if (std.mem.eql(u8, owner_name, "null")) {
                                for (fr.f.blocks.items, 0..) |fb, bi| {
                                    tracePrint("[NULL-MIR] block={d} terminator={any}\\n", .{ bi, fb.terminator });
                                    for (fb.instrs.items, 0..) |op, oi| {
                                        tracePrint("[NULL-MIR] block={d} pc={d} op={any}\\n", .{ bi, oi, op });
                                    }
                                }
                            }
                            if (fr.f == self.root) {
                                for (self.root.blocks.items, 0..) |root_blk, bi| {
                                    tracePrint("[MIR-ROOT-BLOCK] id={d} terminator={any}\\n", .{ bi, root_blk.terminator });
                                    for (root_blk.instrs.items, 0..) |op, oi| {
                                        tracePrint("[MIR-ROOT-IR] block={d} pc={d} op={any}\\n", .{ bi, oi, op });
                                    }
                                }
                            }
                        }
                        var buf: [8]i64 = undefined;
                        if (c.args.len > buf.len) return error.BadArity;
                        for (c.args, 0..) |reg, i| buf[i] = r[reg];
                        r[c.dest] = try self.externCall(st.interner.resolve(c.name), buf[0..c.args.len]);
                    },
                    .fn_ref => |c| {
                        const idx = std.mem.indexOfScalar(u32, self.ftab, c.name) orelse {
                            if (self.root.store) |st| {
                                tracePrint(
                                    "\n[MIR UndefinedFunction: fn_ref] name={s} (id={d})\\n",
                                    .{ st.interner.resolve(c.name), c.name },
                                );
                            } else {
                                tracePrint(
                                    "\n[MIR UndefinedFunction: fn_ref] id={d} (no store)\\n",
                                    .{c.name},
                                );
                            }
                            return error.UndefinedFunction;
                        };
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
                        const def = self.root.fn_defs.getPtr(target) orelse {
                            if (self.root.store) |st| {
                                tracePrint(
                                    "\n[MIR UndefinedFunction: call] target={s} (id={d})\\n",
                                    .{ st.interner.resolve(target), target },
                                );
                            } else {
                                tracePrint(
                                    "\n[MIR UndefinedFunction: call] id={d} (no store)\\n",
                                    .{target},
                                );
                            }
                            return error.UndefinedFunction;
                        };
                        if (def.param_regs.len != c.args.len) return error.BadArity;
                        var buf: [16]i64 = undefined;
                        if (c.args.len > buf.len) return error.BadArity;
                        for (c.args, 0..) |reg, i| buf[i] = r[reg];
                        if (inst == .call_indirect and c.args.len > 0) {
                            if (self.root.store) |st| {
                                tracePrint(
                                    "[INDIRECT-CALL] target={s} argc={d} env_reg={d} env=0x{x}\n",
                                    .{ st.interner.resolve(target), c.args.len, c.args[0], @as(u64, @bitCast(buf[0])) },
                                );
                            }
                        }
                        // Appel terminal : la trame courante est remplacee.
                        const is_tail = fr.pc == blk.instrs.items.len and blk.terminator == .ret and blk.terminator.ret == c.dest;
                        var ret_dest = c.dest;
                        if (is_tail and self.frames.items.len > 1) {
                            ret_dest = fr.ret_dest;
                            self.popFrame();
                        }
                        var min_regs: usize = 0;
                        for (def.param_regs) |pr| min_regs = @max(min_regs, @as(usize, pr) + 1);
                        tracePrint(
                            "[FRAME-PUSH] target={s} ptr=0x{x} root=0x{x} depth={d}\\n",
                            .{
                                if (self.root.store) |st| st.interner.resolve(target) else "<no-store>",
                                @intFromPtr(&def.fn_mir),
                                @intFromPtr(self.root),
                                self.frames.items.len,
                            },
                        );
                        const nf = try self.pushFrameMin(&def.fn_mir, ret_dest, min_regs);
                        if (self.cost) |cs| try cs.onCall(&def.fn_mir, self.frames.items.len);
                        for (def.param_regs, 0..) |pr, i| nf.regs[pr] = buf[i];
                    },
                }
                continue;
            }
            if (self.cost) |cs| try cs.onTerminator(fr.f);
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

test {
    _ = cost_model;
}

test "cost — compteurs T/A/D exacts sur un MIR minimal" {
    const allocator = std.testing.allocator;
    var store = expr_mod.Store.init(allocator);
    defer store.deinit();
    var root = MirFunction.initWithStore(allocator, &store);
    defer root.deinit();
    const blk = try root.newBlock();
    const r0 = root.newReg();
    const r1 = root.newReg();
    const r2 = root.newReg();
    const r3 = root.newReg();
    const instrs = &root.blocks.items[blk].instrs;
    try instrs.append(allocator, .{ .const_int = .{ .dest = r0, .value = 2 } });
    try instrs.append(allocator, .{ .const_int = .{ .dest = r1, .value = 3 } });
    try instrs.append(allocator, .{ .add = .{ .dest = r2, .lhs = r0, .rhs = r1 } });
    try instrs.append(allocator, .{ .alloc = .{ .dest = r3, .size = 24 } });
    root.blocks.items[blk].terminator = .{ .ret = r2 };

    var stats = cost_model.CostStats.init(allocator);
    defer stats.deinit();
    const v = try runRoot(allocator, &root, .{ .cost = &stats });
    try std.testing.expectEqual(@as(i64, 5), v);
    try std.testing.expectEqual(@as(u64, 5), stats.total_t); // 4 instrs + 1 terminateur
    try std.testing.expectEqual(@as(u64, 3), stats.total_a); // 24 octets = 3 mots
    try std.testing.expectEqual(@as(usize, 1), stats.max_depth);
    try std.testing.expectEqual(@as(u64, 1), stats.per_fn.get(&root).?.calls);
}

test "pushFrameMin — un parametre inutilise a bien un registre (fn f(a, b) = a)" {
    const allocator = std.testing.allocator;
    var store = expr_mod.Store.init(allocator);
    defer store.deinit();
    var root = MirFunction.initWithStore(allocator, &store);
    defer root.deinit();
    const rb = try root.newBlock();
    const c7 = root.newReg();
    const c9 = root.newReg();
    const res = root.newReg();
    const name = try store.interner.intern("f");

    var fm = MirFunction.initWithStore(allocator, &store);
    const fb = try fm.newBlock();
    const pa = fm.newReg(); // reg 0 : utilise
    const pb = fm.newReg(); // reg 1 : JAMAIS reference par une instruction
    fm.blocks.items[fb].terminator = .{ .ret = pa };
    const names = try allocator.alloc(u32, 2);
    const regs = try allocator.alloc(Reg, 2);
    names[0] = try store.interner.intern("a");
    names[1] = try store.interner.intern("b");
    regs[0] = pa;
    regs[1] = pb;
    try root.fn_defs.put(name, .{ .fn_mir = fm, .param_names = names, .param_regs = regs });

    const args = try allocator.alloc(Reg, 2);
    defer allocator.free(args);
    args[0] = c7;
    args[1] = c9;
    const ri = &root.blocks.items[rb].instrs;
    try ri.append(allocator, .{ .const_int = .{ .dest = c7, .value = 7 } });
    try ri.append(allocator, .{ .const_int = .{ .dest = c9, .value = 9 } });
    try ri.append(allocator, .{ .call_user = .{ .dest = res, .name = name, .args = args } });
    root.blocks.items[rb].terminator = .{ .ret = res };

    try std.testing.expectEqual(@as(i64, 7), try runRoot(allocator, &root, .{}));
}

test "word — un entier negatif est un mot machine, pas une erreur (AT_FDCWD)" {
    try std.testing.expectEqual(@as(usize, 0xFFFF_FFFF_FFFF_FF9C), word(-100));
    try std.testing.expectEqual(@as(usize, 0), word(0));
    try std.testing.expectEqual(@as(usize, 42), word(42));
}

fn testLoadRoot(
    allocator: std.mem.Allocator,
    store: *expr_mod.Store,
    sym: u32,
) !MirFunction {
    var root = MirFunction.initWithStore(allocator, store);
    errdefer root.deinit();

    const block = try root.newBlock();
    const reg = root.newReg();

    try root.blocks.items[block].instrs.append(
        allocator,
        .{ .load = .{ .dest = reg, .sym = sym } },
    );
    root.blocks.items[block].terminator = .{ .ret = reg };

    return root;
}

test "interp — load global depuis Env : entier" {
    const allocator = std.testing.allocator;

    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    const env = try expr_mod.Env.create(allocator);
    defer env.unref();

    const sym = try store.interner.intern("answer");
    const value = try store.int(42);
    try env.put(sym, value);

    var root = try testLoadRoot(allocator, &store, sym);
    defer root.deinit();

    try std.testing.expectEqual(
        @as(i64, 42),
        try runRoot(allocator, &root, .{ .env = env }),
    );
}

test "interp — store MIR prioritaire sur Env" {
    const allocator = std.testing.allocator;

    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    const env = try expr_mod.Env.create(allocator);
    defer env.unref();

    const sym = try store.interner.intern("mutable_global");
    // Valeur volontairement non litterale : elle ne doit pas etre lue.
    try env.put(sym, try store.sym("unrepresentable"));

    var root = MirFunction.initWithStore(allocator, &store);
    defer root.deinit();

    const block = try root.newBlock();
    const written = root.newReg();
    const loaded = root.newReg();

    try root.blocks.items[block].instrs.append(
        allocator,
        .{ .const_int = .{ .dest = written, .value = 73 } },
    );
    try root.blocks.items[block].instrs.append(
        allocator,
        .{ .store = .{ .sym = sym, .src = written } },
    );
    try root.blocks.items[block].instrs.append(
        allocator,
        .{ .load = .{ .dest = loaded, .sym = sym } },
    );
    root.blocks.items[block].terminator = .{ .ret = loaded };

    try std.testing.expectEqual(
        @as(i64, 73),
        try runRoot(allocator, &root, .{ .env = env }),
    );
}

test "interp — load global absent : UndefinedVariable" {
    const allocator = std.testing.allocator;

    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    const sym = try store.interner.intern("missing");
    var root = try testLoadRoot(allocator, &store, sym);
    defer root.deinit();

    try std.testing.expectError(
        error.UndefinedVariable,
        runRoot(allocator, &root, .{}),
    );
}

test "interp — load global non litteral : UnsupportedGlobalValue" {
    const allocator = std.testing.allocator;

    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    const env = try expr_mod.Env.create(allocator);
    defer env.unref();

    const sym = try store.interner.intern("not_literal");
    const value = try store.sym("another_name");
    try env.put(sym, value);

    var root = try testLoadRoot(allocator, &store, sym);
    defer root.deinit();

    try std.testing.expectError(
        error.UnsupportedGlobalValue,
        runRoot(allocator, &root, .{ .env = env }),
    );
}

test "interp — load global depuis Env : chaine NUL-terminee" {
    const allocator = std.testing.allocator;

    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    const env = try expr_mod.Env.create(allocator);
    defer env.unref();

    const sym = try store.interner.intern("greeting");
    const str_sym = try store.interner.intern("hello Heaven");
    const value = try store.lit(.{ .str = str_sym });
    try env.put(sym, value);

    var root = try testLoadRoot(allocator, &store, sym);
    defer root.deinit();

    var machine = try Machine.init(allocator, &root, .{ .env = env });
    defer machine.deinit();

    const result = try machine.run();
    const ptr: [*:0]const u8 = @ptrFromInt(word(result));

    try std.testing.expectEqualStrings("hello Heaven", std.mem.span(ptr));
}

test "interp — load global depuis Env : booleen" {
    const allocator = std.testing.allocator;

    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    const env = try expr_mod.Env.create(allocator);
    defer env.unref();

    const sym_true = try store.interner.intern("truth");
    const sym_false = try store.interner.intern("falsity");

    try env.put(sym_true, try store.boolean(true));
    try env.put(sym_false, try store.boolean(false));

    var root_true = try testLoadRoot(allocator, &store, sym_true);
    defer root_true.deinit();

    var root_false = try testLoadRoot(allocator, &store, sym_false);
    defer root_false.deinit();

    try std.testing.expectEqual(
        @as(i64, 1),
        try runRoot(allocator, &root_true, .{ .env = env }),
    );
    try std.testing.expectEqual(
        @as(i64, 0),
        try runRoot(allocator, &root_false, .{ .env = env }),
    );
}



test "MIR guest allocation uses the bounded data stack" {
    const allocator = std.testing.allocator;
    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    var root = MirFunction.initWithStore(allocator, &store);
    defer root.deinit();
    const block = try root.newBlock();
    const ptr_reg = root.newReg();
    const result_reg = root.newReg();
    try root.blocks.items[block].instrs.append(allocator, .{
        .alloc = .{ .dest = ptr_reg, .size = 64 },
    });
    try root.blocks.items[block].instrs.append(allocator, .{
        .const_int = .{ .dest = result_reg, .value = 7 },
    });
    root.blocks.items[block].terminator = .{ .ret = result_reg };

    var machine = try Machine.init(allocator, &root, .{ .max_data_bytes = 128 });
    defer machine.deinit();
    try std.testing.expectEqual(@as(i64, 7), try machine.run());
    try std.testing.expectEqual(@as(usize, 64), machine.dataMemoryUsed());
    try std.testing.expectEqual(@as(usize, 64), machine.dataMemoryPeak());
}

test "MIR guest allocation fails explicitly when its data stack is exhausted" {
    const allocator = std.testing.allocator;
    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    var root = MirFunction.initWithStore(allocator, &store);
    defer root.deinit();
    const block = try root.newBlock();
    const ptr_reg = root.newReg();
    try root.blocks.items[block].instrs.append(allocator, .{
        .alloc = .{ .dest = ptr_reg, .size = 129 },
    });
    root.blocks.items[block].terminator = .{ .ret = ptr_reg };

    var machine = try Machine.init(allocator, &root, .{ .max_data_bytes = 128 });
    defer machine.deinit();
    try std.testing.expectError(error.OutOfMemory, machine.run());
    try std.testing.expectEqual(@as(usize, 0), machine.dataMemoryUsed());
}

test "MIR runtime state persists globals and guest memory across machines" {
    const allocator = std.testing.allocator;
    var store = expr_mod.Store.init(allocator);
    defer store.deinit();

    const sym = try store.interner.intern("persistent_guest_pointer");
    var state = try RuntimeState.init(allocator, 256);
    defer state.deinit();

    var writer = MirFunction.initWithStore(allocator, &store);
    defer writer.deinit();
    const writer_block = try writer.newBlock();
    const value_reg = writer.newReg();
    const ptr_reg = writer.newReg();
    try writer.blocks.items[writer_block].instrs.append(allocator, .{
        .const_int = .{ .dest = value_reg, .value = 73 },
    });
    try writer.blocks.items[writer_block].instrs.append(allocator, .{
        .alloc = .{ .dest = ptr_reg, .size = 8 },
    });
    try writer.blocks.items[writer_block].instrs.append(allocator, .{
        .store_at = .{ .base = ptr_reg, .offset = 0, .src = value_reg },
    });
    try writer.blocks.items[writer_block].instrs.append(allocator, .{
        .store = .{ .sym = sym, .src = ptr_reg },
    });
    writer.blocks.items[writer_block].terminator = .{ .ret = ptr_reg };

    const guest_ptr = try runRoot(allocator, &writer, .{ .state = &state });
    try std.testing.expect(guest_ptr != 0);
    const used_after_write = state.data_stack.used();
    try std.testing.expectEqual(@as(usize, 8), used_after_write);

    var reader = MirFunction.initWithStore(allocator, &store);
    defer reader.deinit();
    const reader_block = try reader.newBlock();
    const loaded_ptr = reader.newReg();
    const loaded_value = reader.newReg();
    try reader.blocks.items[reader_block].instrs.append(allocator, .{
        .load = .{ .dest = loaded_ptr, .sym = sym },
    });
    try reader.blocks.items[reader_block].instrs.append(allocator, .{
        .load_at = .{ .dest = loaded_value, .base = loaded_ptr, .offset = 0 },
    });
    reader.blocks.items[reader_block].terminator = .{ .ret = loaded_value };

    try std.testing.expectEqual(
        @as(i64, 73),
        try runRoot(allocator, &reader, .{ .state = &state }),
    );
    try std.testing.expectEqual(used_after_write, state.data_stack.used());
}


test "MIR persistent state preserves Env refresh and store precedence" {
    const allocator = std.testing.allocator;
    var store = expr_mod.Store.init(allocator);
    defer store.deinit();
    const env = try expr_mod.Env.create(allocator);
    defer env.unref();

    const sym = try store.interner.intern("mutable_env_value");
    try env.put(sym, try store.int(11));
    var state = try RuntimeState.init(allocator, 256);
    defer state.deinit();
    var reader = try testLoadRoot(allocator, &store, sym);
    defer reader.deinit();

    try std.testing.expectEqual(@as(i64, 11), try runRoot(allocator, &reader, .{ .env = env, .state = &state }));
    try env.put(sym, try store.int(12));
    try std.testing.expectEqual(@as(i64, 12), try runRoot(allocator, &reader, .{ .env = env, .state = &state }));

    var writer = MirFunction.initWithStore(allocator, &store);
    defer writer.deinit();
    const block = try writer.newBlock();
    const value = writer.newReg();
    try writer.blocks.items[block].instrs.append(allocator, .{
        .const_int = .{ .dest = value, .value = 73 },
    });
    try writer.blocks.items[block].instrs.append(allocator, .{
        .store = .{ .sym = sym, .src = value },
    });
    writer.blocks.items[block].terminator = .{ .ret = value };
    try std.testing.expectEqual(@as(i64, 73), try runRoot(allocator, &writer, .{ .env = env, .state = &state }));
    try std.testing.expectEqual(@as(i64, 73), try runRoot(allocator, &reader, .{ .env = env, .state = &state }));
}
