pub const constant_fold_certificate = @import("mir/constant_fold_certificate.zig");
const MAX_PATTERN_DEPTH = 8;
const std = @import("std");
const expr_mod = @import("expr");
const engine_mod = @import("engine_expr");
const platform = @import("platform");

const mir_types = @import("mir/types.zig");
const mir_compile = @import("mir/compile.zig");
pub const mir_interp = @import("mir/interp.zig");
pub const mir_validate = @import("mir/validate.zig");
pub const mir_typed = @import("mir/typed.zig");

const Sym = expr_mod.Sym;
const Store = expr_mod.Store;

fn logicalTypeRefEql(left: mir_typed.LogicalTypeRef, right: mir_typed.LogicalTypeRef) bool {
    return switch (left) {
        .interned => |a| switch (right) { .interned => |b| a == b, else => false },
        .dependent_expr => |a| switch (right) { .dependent_expr => |b| a == b, else => false },
        .inference_var => |a| switch (right) { .inference_var => |b| a == b, else => false },
        .unresolved => switch (right) { .unresolved => true, else => false },
    };
}
pub const Id = mir_types.Id;
pub const Reg = mir_types.Reg;
pub const BlockId = mir_types.BlockId;
pub const MirError = mir_types.MirError;
pub const PhiEntry = mir_types.PhiEntry;
pub const Instr = mir_types.Instr;
pub const BasicBlock = mir_types.BasicBlock;
pub const FnDef = mir_types.FnDef(MirFunction);
pub const SignatureBinding = mir_types.SignatureBinding;
pub const SignatureBindingStatus = mir_types.SignatureBindingStatus;
pub const FusedSccInfo = mir_types.FusedSccInfo;
pub const sccFusionEnabledFromEnv = mir_types.sccFusionEnabledFromEnv;
const findMemberIdx = mir_types.findMemberIdx;
const shiftReg = mir_types.shiftReg;
const shiftPhiEntry = mir_types.shiftPhiEntry;
const shiftInstr = mir_types.shiftInstr;
const copyBlocksForFusion = mir_types.copyBlocksForFusion;
const copyBlocksForFusionN = mir_types.copyBlocksForFusionN;
pub const isBuiltinHeapCtor = mir_types.isBuiltinHeapCtor;

/// Closure statique (A2a, v0) : une lambda liee a un nom, appelee uniquement ou son
/// callee est connu a la compilation. `marker` est un registre factice (const 0) qui
/// represente le nom dans `locals` ; il ne doit JAMAIS etre lu comme une valeur
/// (usage hors appel -> UnsupportedExpr). `caps` = registres de la fonction
/// DEFINISSANTE passes en arguments supplementaires a chaque appel (copie i64).
pub const ClosInfo = struct {
    marker: Reg,
    fn_sym: Sym,
    caps: []Reg,
    nparams: usize,
};

/// Contexte de capture pendant la compilation du corps d'une lambda lifted : une
/// variable libre trouvee dans l'environnement englobant devient un parametre.
pub const CaptureCtx = struct {
    outer: *MirFunction,
    outer_locals: *const std.AutoHashMap(u32, Reg),
    syms: std.ArrayListUnmanaged(Sym) = .{},
    outer_regs: std.ArrayListUnmanaged(Reg) = .{},
    inner_regs: std.ArrayListUnmanaged(Reg) = .{},

    pub fn deinit(self: *CaptureCtx, a: std.mem.Allocator) void {
        self.syms.deinit(a);
        self.outer_regs.deinit(a);
        self.inner_regs.deinit(a);
    }
};

pub const MirFunction = struct {
    allocator: std.mem.Allocator,
    blocks: std.ArrayListUnmanaged(BasicBlock),
    next_value: Reg = 0,
    next_block: BlockId = 0,
    loop_exit_block: ?BlockId = null,
    break_values: std.ArrayListUnmanaged(PhiEntry) = .{},
    store: ?*Store = null,
    engine: ?*engine_mod.Engine = null,
    store_ref: ?*Store = null,
    fn_defs: std.AutoHashMap(Sym, FnDef),
    owns_fn_defs: bool = true,
    values: std.ArrayListUnmanaged(i64),
    // 2026-10-30 : pool de strings pour const_str (index = sym)
    str_pool: std.ArrayListUnmanaged([]const u8) = .{},
    // 2026-10-30 : sym interné de "heaven_argv" si @argv utilisé
    argv_sym: ?u32 = null,
    /// A2a : racine de lifting (ou null pour la racine elle-meme, cf. is_root).
    lift_root: ?*MirFunction = null,
    is_root: bool = false,
    lam_count: u32 = 0,
    capture: ?*CaptureCtx = null,
    clos: std.ArrayListUnmanaged(ClosInfo) = .{},
    /// C1 : registres contenant un bloc de closure materialise (pour rejeter une closure comme
    /// resultat final du programme : on imprimerait une adresse, pas une valeur).
    clos_vals: std.ArrayListUnmanaged(Reg) = .{},
    /// Nature statique des registres issus d'un champ de constructeur type
    /// (registres uniques par fonction : pas de confusion par ombrage).
    reg_kinds: std.AutoHashMapUnmanaged(Reg, engine_mod.FieldKind) = .{},
    /// Optional logical/QTT metadata keyed by the stable MIR register id.
    /// Missing entries are explicit: legacy MIR values are not silently typed.
    typed_values: mir_typed.ValueMetadataTable = .{},
    /// Lambdas lifted en attente : versees dans fn_defs a des points sur (flushLifted),
    /// car une ecriture dans fn_defs invaliderait les getPtr tenus par precompileUserFns.
    pending: std.ArrayListUnmanaged(struct { sym: Sym, def: FnDef }) = .{},

    /// Cherche un tail-call dans `f` vers `target`. Meme pattern que
    /// mir_qbe.zig::hasTailCall : derniere instr = call_user, terminator
    /// ret ou jump vers bloc phi-pur + ret.
    fn hasTailCallTo(f: *const MirFunction, target: u32) bool {
        for (f.blocks.items) |*blk| {
            if (blk.instrs.items.len == 0) continue;
            const c = switch (blk.instrs.items[blk.instrs.items.len - 1]) {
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
                        if (ins != .phi) {
                            only_phi = false;
                            break;
                        }
                    }
                    if (only_phi and tg.terminator == .ret) return true;
                },
                else => {},
            }
        }
        return false;
    }

    /// Detecte les paires mutuellement recursives en tail (SCC de taille 2).
    /// Retourne les paires [a, b] avec a < b.
    pub fn findTailPairs(self: *MirFunction, allocator: std.mem.Allocator) ![]const [2]u32 {
        var pairs: std.ArrayListUnmanaged([2]u32) = .{};
        errdefer pairs.deinit(allocator);

        var syms: std.ArrayListUnmanaged(u32) = .{};
        defer syms.deinit(allocator);
        var it = self.fn_defs.keyIterator();
        while (it.next()) |k| try syms.append(allocator, k.*);

        for (syms.items, 0..) |a, i| {
            const def_a = self.fn_defs.get(a) orelse continue;
            for (syms.items[i + 1 ..]) |b| {
                const def_b = self.fn_defs.get(b) orelse continue;
                if (hasTailCallTo(&def_a.fn_mir, b) and hasTailCallTo(&def_b.fn_mir, a)) {
                    try pairs.append(allocator, .{ a, b });
                }
            }
        }
        return pairs.toOwnedSlice(allocator);
    }

    /// Generalisation : retourne les SCCs (composantes fortement
    /// connexes) de taille >= 2 dans le graphe des tail-calls.
    /// Chaque SCC est une liste de symbols, le caller doit liberer
    /// chaque slice et le slice externe.
    ///
    /// Algorithme : fermeture transitive (Floyd-Warshall booleen) sur
    /// la matrice d'adjacence. Pour N fonctions (< 100), le cout
    /// O(N^3) est negligeable.
    
    // TCO ACCESSOR (2026-11-12)
    pub fn fnDefsMut(self: *MirFunction) *@TypeOf(self.fn_defs) {
        return &self.fn_defs;
    }

    fn sccSymbolLessThan(_: void, a: u32, b: u32) bool {
        return a < b;
    }

    fn sccMembersLessThan(_: void, a: []const u32, b: []const u32) bool {
        return a[0] < b[0];
    }

    const SccDfsFrame = struct {
        vertex: usize,
        next_edge: usize,
    };

    /// Retourne les composantes fortement connexes de taille >= 2 dans
    /// le graphe des appels terminaux eligibles.
    ///
    /// Construction sparse en un passage des blocs MIR, puis Kosaraju
    /// iteratif: O(B + V log V + E) en temps attendu, O(V + E) en espace.
    /// B est le nombre de blocs MIR inspectes. Le tri des symboles et des
    /// resultats garantit une sortie stable; les aretes restent non triees.
    /// Aucun tri par sommet ni matrice V*V n'est necessaire.
    pub fn findTailSCCs(self: *MirFunction, allocator: std.mem.Allocator) ![]const []const u32 {
        var syms: std.ArrayListUnmanaged(u32) = .{};
        defer syms.deinit(allocator);
        var it = self.fn_defs.keyIterator();
        while (it.next()) |k| try syms.append(allocator, k.*);
        std.mem.sort(u32, syms.items, {}, sccSymbolLessThan);

        const n = syms.items.len;
        if (n == 0) return allocator.alloc([]const u32, 0);

        var symbol_index = std.AutoHashMap(u32, usize).init(allocator);
        defer symbol_index.deinit();
        try symbol_index.ensureTotalCapacity(@intCast(n));
        for (syms.items, 0..) |sym, index| try symbol_index.put(sym, index);

        const adjacency = try allocator.alloc(std.ArrayListUnmanaged(usize), n);
        defer {
            for (adjacency) |*edges| edges.deinit(allocator);
            allocator.free(adjacency);
        }
        @memset(adjacency, .{});

        // Preserve hasTailCallTo's exact eligibility rule, but scan each
        // function once instead of rescanning it once per possible target.
        for (syms.items, 0..) |sym, source| {
            const def = self.fn_defs.get(sym) orelse continue;
            for (def.fn_mir.blocks.items) |*block| {
                if (block.instrs.items.len == 0) continue;
                const call = switch (block.instrs.items[block.instrs.items.len - 1]) {
                    .call_user => |value| value,
                    else => continue,
                };
                const target = symbol_index.get(call.name) orelse continue;
                if (target == source) continue; // Existing policy excludes self edges.
                const eligible = switch (block.terminator) {
                    .ret => |result| result == call.dest,
                    .jump => |target_block| blk: {
                        if (target_block >= def.fn_mir.blocks.items.len) break :blk false;
                        const destination = &def.fn_mir.blocks.items[target_block];
                        var only_phi = true;
                        for (destination.instrs.items) |instruction| {
                            if (instruction != .phi) {
                                only_phi = false;
                                break;
                            }
                        }
                        break :blk only_phi and destination.terminator == .ret;
                    },
                    else => false,
                };
                if (eligible) try adjacency[source].append(allocator, target);
            }
            // Duplicate edges are harmless for Kosaraju and avoid a per-node sort.
        }

        const reverse = try allocator.alloc(std.ArrayListUnmanaged(usize), n);
        defer {
            for (reverse) |*edges| edges.deinit(allocator);
            allocator.free(reverse);
        }
        @memset(reverse, .{});
        for (adjacency, 0..) |edges, source| {
            for (edges.items) |target| try reverse[target].append(allocator, source);
        }
        const visited = try allocator.alloc(bool, n);
        defer allocator.free(visited);
        @memset(visited, false);
        const frames = try allocator.alloc(SccDfsFrame, n);
        defer allocator.free(frames);
        const finish_order = try allocator.alloc(usize, n);
        defer allocator.free(finish_order);
        var finish_len: usize = 0;

        // First Kosaraju pass: iterative post-order DFS on the forward graph.
        for (0..n) |root| {
            if (visited[root]) continue;
            var depth: usize = 1;
            visited[root] = true;
            frames[0] = .{ .vertex = root, .next_edge = 0 };
            while (depth != 0) {
                const frame = &frames[depth - 1];
                const edges = adjacency[frame.vertex].items;
                if (frame.next_edge < edges.len) {
                    const child = edges[frame.next_edge];
                    frame.next_edge += 1;
                    if (!visited[child]) {
                        visited[child] = true;
                        frames[depth] = .{ .vertex = child, .next_edge = 0 };
                        depth += 1;
                    }
                } else {
                    finish_order[finish_len] = frame.vertex;
                    finish_len += 1;
                    depth -= 1;
                }
            }
        }

        // Second pass on the reverse graph. The explicit stack avoids
        // recursion-depth failures for generated or adversarial call graphs.
        @memset(visited, false);
        var stack: std.ArrayListUnmanaged(usize) = .{};
        defer stack.deinit(allocator);
        var sccs: std.ArrayListUnmanaged([]const u32) = .{};
        errdefer {
            for (sccs.items) |members| allocator.free(members);
            sccs.deinit(allocator);
        }
        var position = finish_len;
        while (position != 0) {
            position -= 1;
            const root = finish_order[position];
            if (visited[root]) continue;
            stack.clearRetainingCapacity();
            try stack.append(allocator, root);
            visited[root] = true;
            var members: std.ArrayListUnmanaged(u32) = .{};
            defer members.deinit(allocator);
            while (stack.pop()) |vertex| {
                try members.append(allocator, syms.items[vertex]);
                for (reverse[vertex].items) |child| {
                    if (visited[child]) continue;
                    visited[child] = true;
                    try stack.append(allocator, child);
                }
            }
            if (members.items.len < 2) continue;
            std.mem.sort(u32, members.items, {}, sccSymbolLessThan);
            const owned = try allocator.dupe(u32, members.items);
            sccs.append(allocator, owned) catch |err| {
                allocator.free(owned);
                return err;
            };
        }

        std.mem.sort([]const u32, sccs.items, {}, sccMembersLessThan);
        return sccs.toOwnedSlice(allocator);
    }

    /// Info sur une paire fusionnee par fuseTailPairs.
    pub const FusedPairInfo = struct {
        scc_sym: u32,
        a_sym: u32,
        b_sym: u32,
    };

    /// B3 : remplace le corps de la fonction `sym` par un wrapper qui
    /// appelle `scc_sym(param_regs..., tag_value)`. Les param_regs
    /// ABI de `sym` restent inchanges.
    fn wrapWithSccCall(self: *MirFunction, sym: u32, scc_sym: u32, tag_value: i64, K: u32) !void {
        const def = self.fn_defs.getPtr(sym) orelse return;

        var wrapper = MirFunction.init(self.allocator);
        errdefer wrapper.deinit();

        var max_r: u32 = 0;
        for (def.param_regs) |r| if (r > max_r) {
            max_r = r;
        };
        wrapper.next_value = max_r + 1;

        _ = try wrapper.newBlock();
        const tag_r = wrapper.newReg();
        const dest_r = wrapper.newReg();
        try wrapper.blocks.items[0].instrs.append(self.allocator, .{ .const_int = .{ .dest = tag_r, .value = tag_value } });
        const args = try self.allocator.alloc(Reg, K + 1);
        for (def.param_regs, 0..) |r, j| args[j] = r;
        args[K] = tag_r;
        try wrapper.blocks.items[0].instrs.append(self.allocator, .{ .call_user = .{
            .dest = dest_r,
            .name = scc_sym,
            .args = args,
        } });
        wrapper.blocks.items[0].terminator = .{ .ret = dest_r };

        // Preserve the typed contract of the stable parameter registers.
        // The wrapper has a different body, so local non-parameter values
        // from the replaced implementation must not leak into it.
        for (def.param_regs) |param_reg| {
            if (def.fn_mir.valueMetadata(param_reg)) |metadata| {
                try wrapper.setValueMetadata(param_reg, metadata);
            }
        }

        // Liberer l'ancien corps (blocs + slices des instrs), puis
        // remplacer. param_regs et param_names restent ceux d'origine.
        def.fn_mir.deinit();
        def.fn_mir = wrapper;
    }

    /// B2 : fusion SCC reelle. Pour chaque paire detectee (a, b),
    /// cree une fonction fusionnee $scc_N qui contient les blocs de
    /// a et de b avec un tag dispatch en entree. Les call_user intra-
    /// SCC sont reecrits en call_user $scc_N avec tag (QBE TCO prend
    /// le relais cote backend : call_user vers cur_sym -> jmp @b0).
    ///
    /// Layout de la fonction fusionnee :
    ///   @b0                    : dispatch (branch tag == 0)
    ///   @b[1 .. a_blocks]      : region a (reg_off = 0, block_off = 1)
    ///   @b[a_blocks+1 .. ]     : region b (reg_off = a_next, block_off = 1+a_blocks)
    ///
    /// Regs :
    ///   [0 .. a_next)                    : regs de a (identiques)
    ///   [a_next .. a_next+b_next)        : regs de b (decales)
    ///   a_next + b_next                  : tag_reg (dernier param ABI)
    ///   a_next + b_next + 1              : zero_reg
    ///   a_next + b_next + 2              : cond_reg
    pub fn fuseTailPairs(self: *MirFunction, allocator: std.mem.Allocator) ![]const FusedPairInfo {
        const pairs = try self.findTailPairs(allocator);
        defer allocator.free(pairs);
        if (pairs.len == 0) return allocator.alloc(FusedPairInfo, 0);

        var max_sym: u32 = 0;
        var it = self.fn_defs.keyIterator();
        while (it.next()) |k| if (k.* > max_sym) {
            max_sym = k.*;
        };

        var infos = try allocator.alloc(FusedPairInfo, pairs.len);
        errdefer allocator.free(infos);

        for (pairs, 0..) |pair, i| {
            const a_sym = pair[0];
            const b_sym = pair[1];
            const scc_sym = max_sym + 1 + @as(u32, @intCast(i));

            const def_a = self.fn_defs.get(a_sym) orelse continue;
            const def_b = self.fn_defs.get(b_sym) orelse continue;
            if (def_a.param_regs.len != def_b.param_regs.len) continue;
            const K = def_a.param_regs.len;
            const a_next = def_a.fn_mir.next_value;
            const b_next = def_b.fn_mir.next_value;
            const a_blocks: u32 = @intCast(def_a.fn_mir.blocks.items.len);

            var fused = MirFunction.init(allocator);
            errdefer fused.deinit();

            const total_regs = a_next + b_next + 3;
            var r: u32 = 0;
            while (r < total_regs) : (r += 1) _ = fused.newReg();
            const tag_reg: Reg = a_next + b_next;
            const zero_reg: Reg = a_next + b_next + 1;
            const cond_reg: Reg = a_next + b_next + 2;

            var fused_param_regs = try allocator.alloc(Reg, K + 1);
            errdefer allocator.free(fused_param_regs);
            var fused_param_names = try allocator.alloc(Sym, K + 1);
            errdefer allocator.free(fused_param_names);
            for (0..K) |j| {
                fused_param_regs[j] = def_a.param_regs[j];
                fused_param_names[j] = def_a.param_names[j];
            }
            fused_param_regs[K] = tag_reg;
            fused_param_names[K] = 0;

            _ = try fused.newBlock();
            const b0 = &fused.blocks.items[0];
            try b0.instrs.append(allocator, .{ .const_int = .{ .dest = zero_reg, .value = 0 } });
            for (0..K) |j| {
                const src = def_a.param_regs[j];
                const dst = def_b.param_regs[j] + a_next;
                try b0.instrs.append(allocator, .{ .add = .{ .dest = dst, .lhs = src, .rhs = zero_reg } });
            }
            try b0.instrs.append(allocator, .{ .cmp_eq = .{ .dest = cond_reg, .lhs = tag_reg, .rhs = zero_reg } });
            b0.terminator = .{ .branch = .{ .cond = cond_reg, .then_block = 1, .else_block = 1 + a_blocks } };

            try copyBlocksForFusion(&fused, &def_a.fn_mir, allocator, 0, 1, a_sym, b_sym, scc_sym);
            try copyBlocksForFusion(&fused, &def_b.fn_mir, allocator, a_next, 1 + a_blocks, a_sym, b_sym, scc_sym);
            try fused.typed_values.copyRemappedRange(allocator, &def_a.fn_mir.typed_values, 0, a_next);
            try fused.typed_values.copyRemappedRange(allocator, &def_b.fn_mir.typed_values, a_next, b_next);

            try self.fn_defs.put(scc_sym, .{
                .fn_mir = fused,
                .param_regs = fused_param_regs,
                .param_names = fused_param_names,
            });

            // B3 : remplacer les corps de a et b par des wrappers qui
            // appellent $scc_N avec le bon tag. Les FnDef d'origine
            // gardent leurs param_regs/names (ABI inchangee).
            const K_u32: u32 = @intCast(K);
            try self.wrapWithSccCall(a_sym, scc_sym, 0, K_u32);
            try self.wrapWithSccCall(b_sym, scc_sym, 1, K_u32);

            infos[i] = .{ .scc_sym = scc_sym, .a_sym = a_sym, .b_sym = b_sym };
        }

        return infos;
    }

    /// Generalisation N-ary : fusion de chaque SCC (tail-call graph)
    /// en une fonction avec tag dispatch a N branches.
    /// Le caller doit liberer chaque info.members et le slice externe.
    ///
    /// Layout regs : 0=tag, 1=zero, 2=cond, 3=const,
    /// [4 .. 4+sum(next_value)) = regs des membres (decales).
    /// Layout blocks : 0..N-2 = checks, puis regions contigues.
    pub fn fuseTailSCCs(self: *MirFunction, allocator: std.mem.Allocator) ![]const FusedSccInfo {
        const sccs = try self.findTailSCCs(allocator);
        defer {
            for (sccs) |scc| allocator.free(scc);
            allocator.free(sccs);
        }
        if (sccs.len == 0) return allocator.alloc(FusedSccInfo, 0);

        var max_sym: u32 = 0;
        var it = self.fn_defs.keyIterator();
        while (it.next()) |k| if (k.* > max_sym) {
            max_sym = k.*;
        };

        var infos: std.ArrayListUnmanaged(FusedSccInfo) = .{};
        errdefer {
            for (infos.items) |info| allocator.free(info.members);
            infos.deinit(allocator);
        }

        for (sccs, 0..) |scc, idx| {
            const N = scc.len;
            if (N < 2) continue;
            const scc_sym = max_sym + 1 + @as(u32, @intCast(idx));

            const def0 = self.fn_defs.get(scc[0]) orelse continue;
            const K = def0.param_regs.len;
            var k_ok = true;
            for (scc) |m| {
                const d = self.fn_defs.get(m) orelse {
                    k_ok = false;
                    break;
                };
                if (d.param_regs.len != K) {
                    k_ok = false;
                    break;
                }
            }
            if (!k_ok) continue;

            const region_start = try allocator.alloc(u32, N);
            defer allocator.free(region_start);
            const reg_start = try allocator.alloc(u32, N);
            defer allocator.free(reg_start);

            var cur_blk: u32 = @intCast(N - 1);
            var cur_reg: u32 = 0;
            for (scc, 0..) |m, i| {
                region_start[i] = cur_blk;
                reg_start[i] = cur_reg;
                const d = self.fn_defs.get(m) orelse continue;
                cur_blk += @intCast(d.fn_mir.blocks.items.len);
                cur_reg += d.fn_mir.next_value;
            }

            const tag_reg: Reg = 0;
            const zero_reg: Reg = 1;
            const cond_reg: Reg = 2;
            const const_reg: Reg = 3;
            const REG_BASE: u32 = 4;

            var fused = MirFunction.init(allocator);
            errdefer fused.deinit();
            var r: u32 = 0;
            while (r < REG_BASE + cur_reg) : (r += 1) _ = fused.newReg();

            var fused_param_regs = try allocator.alloc(Reg, K + 1);
            errdefer allocator.free(fused_param_regs);
            var fused_param_names = try allocator.alloc(Sym, K + 1);
            errdefer allocator.free(fused_param_names);
            for (0..K) |j| {
                fused_param_regs[j] = def0.param_regs[j] + REG_BASE;
                fused_param_names[j] = def0.param_names[j];
            }
            fused_param_regs[K] = tag_reg;
            fused_param_names[K] = 0;

            // @b0 : init + check 0.
            _ = try fused.newBlock();
            const b0 = &fused.blocks.items[0];
            try b0.instrs.append(allocator, .{ .const_int = .{ .dest = zero_reg, .value = 0 } });
            for (scc, 0..) |m, mi| {
                if (mi == 0) continue;
                const d = self.fn_defs.get(m) orelse continue;
                const reg_off_mi: u32 = REG_BASE + reg_start[mi];
                for (0..K) |j| {
                    const src = fused_param_regs[j];
                    const dst = d.param_regs[j] + reg_off_mi;
                    try b0.instrs.append(allocator, .{ .add = .{ .dest = dst, .lhs = src, .rhs = zero_reg } });
                }
            }
            try b0.instrs.append(allocator, .{ .const_int = .{ .dest = const_reg, .value = 0 } });
            try b0.instrs.append(allocator, .{ .cmp_eq = .{ .dest = cond_reg, .lhs = tag_reg, .rhs = const_reg } });
            const else0: u32 = if (N > 2) 1 else region_start[N - 1];
            b0.terminator = .{ .branch = .{ .cond = cond_reg, .then_block = region_start[0], .else_block = else0 } };

            // @b1..@b[N-2] : checks intermediaires.
            var ci: u32 = 1;
            while (ci < N - 1) : (ci += 1) {
                _ = try fused.newBlock();
                const b = &fused.blocks.items[ci];
                try b.instrs.append(allocator, .{ .const_int = .{ .dest = const_reg, .value = @intCast(ci) } });
                try b.instrs.append(allocator, .{ .cmp_eq = .{ .dest = cond_reg, .lhs = tag_reg, .rhs = const_reg } });
                const else_b: u32 = if (ci + 1 < N - 1) ci + 1 else region_start[N - 1];
                b.terminator = .{ .branch = .{ .cond = cond_reg, .then_block = region_start[ci], .else_block = else_b } };
            }

            // Regions.
            for (scc, 0..) |m, mi| {
                const d = self.fn_defs.get(m) orelse continue;
                const reg_off_mi: u32 = REG_BASE + reg_start[mi];
                try copyBlocksForFusionN(&fused, &d.fn_mir, allocator, reg_off_mi, region_start[mi], scc, scc_sym);
                try fused.typed_values.copyRemappedRange(allocator, &d.fn_mir.typed_values, reg_off_mi, d.fn_mir.next_value);
            }

            try self.fn_defs.put(scc_sym, .{
                .fn_mir = fused,
                .param_regs = fused_param_regs,
                .param_names = fused_param_names,
            });

            const K_u32: u32 = @intCast(K);
            for (scc, 0..) |m, mi| {
                try self.wrapWithSccCall(m, scc_sym, @intCast(mi), K_u32);
            }

            const members_copy = try allocator.alloc(u32, N);
            @memcpy(members_copy, scc);
            try infos.append(allocator, .{ .scc_sym = scc_sym, .members = members_copy });
        }

        return infos.toOwnedSlice(allocator);
    }

    pub fn init(allocator: std.mem.Allocator) MirFunction {
        return .{
            .allocator = allocator,
            .blocks = .{},
            .store = null,
            .fn_defs = std.AutoHashMap(Sym, FnDef).init(allocator),
            .values = .{},
        };
    }

    pub fn deinit(self: *MirFunction) void {
        for (self.blocks.items) |*blk| {
            // Liberer les allocations internes des instructions qui en
            // possedent. Reproduit par la recursion def.fn_mir.deinit()
            // pour les fn_defs imbriquees.
            for (blk.instrs.items) |inst| {
                switch (inst) {
                    .phi => |ph| self.allocator.free(ph.incoming),
                    .call_user => |c| self.allocator.free(c.args),
                    .extern_call => |c| self.allocator.free(c.args),
                    .call_indirect => |c| self.allocator.free(c.args),
                    else => {},
                }
            }
            blk.instrs.deinit(self.allocator);
        }
        self.blocks.deinit(self.allocator);
                self.break_values.deinit(self.allocator);
        self.str_pool.deinit(self.allocator);

        // Libérer les définitions de fonctions (uniquement si propriétaire ;
        // les clones partagent fn_defs et ne doivent pas le libérer)
        if (self.owns_fn_defs) {
            var it = self.fn_defs.valueIterator();
            while (it.next()) |def| {
                def.fn_mir.deinit();
                self.allocator.free(def.param_names);
                self.allocator.free(def.param_regs);
            }
            self.fn_defs.deinit();
        }

        for (self.clos.items) |c| self.allocator.free(c.caps);
        self.clos.deinit(self.allocator);
        self.clos_vals.deinit(self.allocator);
        self.reg_kinds.deinit(self.allocator);
        self.typed_values.deinit(self.allocator);
        for (self.pending.items) |*p| {
            p.def.fn_mir.deinit();
            self.allocator.free(p.def.param_names);
            self.allocator.free(p.def.param_regs);
        }
        self.pending.deinit(self.allocator);
        self.values.deinit(self.allocator);
    }

    /// Verse les lambdas lifted en attente dans fn_defs.
    pub fn flushLifted(self: *MirFunction) !void {
        while (self.pending.pop()) |p| try self.fn_defs.put(p.sym, p.def);
    }

    pub fn findClos(self: *const MirFunction, reg: Reg) ?ClosInfo {
        for (self.clos.items) |c| if (c.marker == reg) return c;
        return null;
    }

    /// Attach explicit logical type, QTT and representation metadata to a register.
    /// This does not infer a type or change legacy execution semantics.
    pub fn setValueMetadata(self: *MirFunction, reg: Reg, metadata: mir_typed.ValueMetadata) !void {
        if (reg >= self.next_value) return error.RegisterNotAllocated;
        try self.typed_values.set(self.allocator, reg, metadata);
    }

    /// Returns null when the register has no explicit typed metadata.
    pub fn valueMetadata(self: *const MirFunction, reg: Reg) ?mir_typed.ValueMetadata {
        return self.typed_values.get(reg);
    }

    /// Attach a declared function result contract to a call destination.
    /// Both the logical type and QTT quantity are required; incomplete
    /// declarations remain absent rather than acquiring an invented quantity.
    pub fn attachDeclaredCallResultMetadata(
        self: *MirFunction,
        store: *const Store,
        function_name: Sym,
        result: Reg,
    ) !bool {
        const signature = store.functionSignature(function_name) orelse return false;
        const return_type = signature.return_type orelse return false;
        const return_quantity = signature.return_quantity orelse return false;
        try self.setValueMetadata(result, .{
            .logical_type = .{ .dependent_expr = return_type },
            .quantity = return_quantity,
        });
        return true;
    }

    /// Conservatively propagate a logical/QTT contract through a phi only
    /// when every incoming value carries the same resolved contract. This is
    /// metadata transport, not a substitute for dependent branch typing.
    pub fn propagatePhiMetadata(
        self: *MirFunction,
        destination: Reg,
        incoming: []const PhiEntry,
    ) !bool {
        if (incoming.len == 0 or self.valueMetadata(destination) != null) return false;
        var common: ?mir_typed.ValueMetadata = null;
        for (incoming) |entry| {
            const metadata = self.valueMetadata(entry.value) orelse return false;
            metadata.validateLogical() catch return false;
            if (common) |previous| {
                if (previous.quantity != metadata.quantity or
                    !logicalTypeRefEql(previous.logical_type, metadata.logical_type))
                    return false;
            } else {
                common = metadata;
            }
        }
        const agreed = common orelse return false;
        try self.setValueMetadata(destination, .{
            .logical_type = agreed.logical_type,
            .quantity = agreed.quantity,
        });
        return true;
    }

    /// Validate logical metadata against this function's allocated register
    /// range. This is deliberately separate from backend representation checks.
    pub fn validateTypedMetadata(self: *const MirFunction) mir_validate.TypedMetadataValidationError!void {
        try mir_validate.validateTypedMetadata(self);
    }

    /// Validate typed contracts at SSA joins in addition to register bounds.
    /// This does not replace dependent type checking or coercion validation.
    pub fn validateTypedSsaMetadata(self: *const MirFunction) mir_validate.TypedSsaMetadataValidationError!void {
        try mir_validate.validateTypedSsaMetadata(self);
        if (self.store) |store| try mir_validate.validateTypedCallResults(self, store);
    }

    pub fn newReg(self: *MirFunction) Reg {
        const r = self.next_value;
        self.next_value += 1;
        return r;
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


    pub fn initWithStore(allocator: std.mem.Allocator, store: *Store) MirFunction {
        return .{
            .allocator = allocator,
            .blocks = .{},
            .store = store,
            .fn_defs = std.AutoHashMap(Sym, FnDef).init(allocator),
            .values = .{},
        };
    }

    /// Nom du parametre synthetique i d'une fonction multi-clauses.
    pub fn multiParamSym(store: *Store, i: usize) !Sym {
        var buf: [16]u8 = undefined;
        const nm = try std.fmt.bufPrint(&buf, "__a{d}", .{i});
        return try store.interner.intern(nm);
    }

    /// Un pattern de clause est une *variable* s'il s'agit d'un symbole qui
    /// n'est ni un constructeur connu, ni true/false, ni capitalise.
    fn isVarPattern(self: *MirFunction, store: *Store, pat_id: Id) bool {
        const pat = store.get(pat_id);
        if (pat.tag == .hole) return true; // wildcard `_`
        if (pat.tag != .sym) return false;
        const name = store.interner.resolve(pat.payload);
        if (name.len == 0) return false;
        if (std.mem.eql(u8, name, "true") or std.mem.eql(u8, name, "false")) return false;
        if (std.mem.eql(u8, name, "True") or std.mem.eql(u8, name, "False")) return false;
        // Nom qualifie (`M.Ctor`) : jamais une variable.
        if (std.mem.indexOfScalar(u8, name, '.') != null) return false;
        // Comme le moteur AST : seul un symbole enregistre avec ctor_arity
        // est un constructeur. Tout autre symbole est une variable, meme majuscule.
        if (self.engine) |eng| {
            if (eng.fns.get(name)) |f| {
                if (f.ctor_arity != null) return false;
            }
        }
        return true;
    }

    /// Un pattern scalaire compilable par egalite entiere :
    /// entier, booleen (true/True -> 1, false/False -> 0), ou constructeur ADT 0-aire.
    fn scalarPatternLit(self: *MirFunction, store: *Store, pat_id: Id) !?Id {
        const lp = store.lowerRec(pat_id) catch return null;
        const n = store.get(lp);
        if (n.tag == .sym) {
            const name = store.interner.resolve(n.payload);
            if (std.mem.eql(u8, name, "true") or std.mem.eql(u8, name, "True")) return try store.int(1);
            if (std.mem.eql(u8, name, "false") or std.mem.eql(u8, name, "False")) return try store.int(0);
            if (self.engine) |eng| {
                if (eng.fns.get(name)) |fd| {
                    if (fd.ctor_arity) |arity| {
                        if (arity == 0) {
                            if (fd.ctor_tag) |tag| return try store.int(@intCast(tag));
                        }
                    }
                }
            }
            return null;
        }
        if (n.tag != .lit) return null;
        return switch (store.lits.items[n.aux]) {
            .int => lp,
            .boolean => |b| try store.int(if (b) 1 else 0),
            // Chaine : la comparaison se fait par contenu (strcmp), pas par
            // adresse ; voir patternTest.
            .str => lp,
            else => null,
        };
    }

    /// Test d'un motif scalaire contre `arg` : egalite pour les entiers et
    /// booleens, `(@strcmp arg "lit") = 0` pour les chaines (contenu).
    fn patternTest(store: *Store, arg: Id, lp: Id) !Id {
        const n = store.get(lp);
        if (n.tag == .lit and store.lits.items[n.aux] == .str) {
            const cmp = try store.apply(try store.sym("@strcmp"), &.{ arg, lp });
            return try store.binop("=", cmp, try store.int(0));
        }
        return try store.binop("=", arg, lp);
    }

    /// Soundness : on ne compile que ce qu'on sait traduire fidelement.
    /// Supporte : variables, wildcards `_`, entiers, booleens (`true`/`false`),
    /// et gardes (`| cond`) avec derniere clause generale non gardee.
    const NaryCtorPat = struct {
        tag: u8,
        args: [8]Id,
        len: usize,
        /// `cons` / `pair` : disposition builtin SANS tag, champs aux offsets 0 et 8
        /// (cf. isBuiltinHeapCtor). Pas de test de tag, champs decales d'un mot.
        tagless: bool = false,
        /// Nature statique de chaque champ (type declare dans le `data`).
        kinds: [8]engine_mod.FieldKind = [_]engine_mod.FieldKind{.unknown} ** 8,

        /// Offset du champ `fi` (0-based).
        fn fieldOffset(self: NaryCtorPat, fi: usize) i64 {
            return @intCast((if (self.tagless) fi else fi + 1) * 8);
        }
    };

    /// Deroule une application potentiellement curryfiee `((Ctor a0) a1) ...`
    /// vers la tete symbole et la liste plate d'arguments `[a0, a1, ...]`.
    pub fn unwindCurriedApply(store: *Store, root_id: Id, out_args: *[8]Id) ?struct { head_sym: Sym, len: usize } {
        var cur = root_id;
        var rev: [8]Id = undefined;
        var count: usize = 0;
        while (true) {
            const n = store.get(cur);
            if (n.tag != .apply) break;
            const raw = n.span_a.slice(store.pool.items);
            if (n.payload == 0) {
                if (raw.len < 2) return null;
                var i: usize = raw.len;
                while (i > 1) {
                    i -= 1;
                    if (count >= 8) return null;
                    rev[count] = raw[i];
                    count += 1;
                }
                cur = raw[0];
                continue;
            }
            const head_matches = raw.len > 0 and (raw[0] == n.payload or
                (store.get(raw[0]).tag == .sym and store.get(n.payload).tag == .sym and
                 store.get(raw[0]).payload == store.get(n.payload).payload));
            const slice = if (head_matches) raw[1..] else raw;
            var i: usize = slice.len;
            while (i > 0) {
                i -= 1;
                if (count >= 8) return null;
                rev[count] = slice[i];
                count += 1;
            }
            cur = n.payload;
        }
        if (count == 0) return null;
        const head = store.get(cur);
        if (head.tag != .sym) return null;
        for (0..count) |k| {
            out_args[k] = rev[count - 1 - k];
        }
        return .{ .head_sym = head.payload, .len = count };
    }

    fn naryCtorPattern(self: *MirFunction, store: *Store, pat_id: Id) ?NaryCtorPat {
        return self.naryCtorPatternAt(store, pat_id, 0);
    }

    /// Reconstruit un motif constructeur sans dépasser le budget structurel.
    /// La borne est appliquée pendant la récursion elle-même, pas seulement
    /// après coup par patternEligible : une entrée profondément imbriquée ne
    /// peut donc pas provoquer une pile d'appels proportionnelle à sa taille.
    /// Les niveaux 0 à 7 représentent les huit niveaux de constructeurs admis.
    fn naryCtorPatternAt(self: *MirFunction, store: *Store, pat_id: Id, depth: u8) ?NaryCtorPat {
        if (depth >= 8) return null;
        var args_buf: [8]Id = undefined;
        const unwound = unwindCurriedApply(store, pat_id, &args_buf) orelse return null;
        const cname = store.interner.resolve(unwound.head_sym);
        const eng = self.engine orelse return null;
        const fd = eng.fns.get(cname) orelse {
            return null;
        };
        const arity = fd.ctor_arity orelse return null;
        if (arity == 0 or unwound.len != arity) return null;
        // `cons`/`pair` n'ont pas de tag : leur representation est un bloc
        // de deux mots. Le champ tag de NaryCtorPat est alors inutilise.
        const tagless = isBuiltinHeapCtor(cname) or fd.ctor_heap_tagless;
        const tag: u8 = if (tagless) 0 else (fd.ctor_tag orelse return null);
        // Un constructeur heap sans tag n'est sur que si son data n'a qu'un
        // constructeur n-aire (sinon un ctor taggue passerait pour un cons).
        if (tagless and fd.ctor_data_nary != 1) return null;
        for (0..unwound.len) |i| {
            const sub = args_buf[i];
            if (self.isVarPattern(store, sub)) continue;
            if ((self.scalarPatternLit(store, sub) catch null) != null) continue;
            if (self.naryCtorPatternAt(store, sub, depth + 1) != null) continue;
            return null;
        }
        return .{ .tag = tag, .args = args_buf, .len = unwound.len, .tagless = tagless, .kinds = fd.ctor_field_kinds };
    }

    /// Verifie que toutes les clauses ont la meme arite et des motifs
    /// compilables : variables, litteraux scalaires ou constructeurs
    /// recursivement imbriques (profondeur maximale acceptee : 8).
    /// Les gardes sont abaissees ensuite par desugarClauses.
    pub fn multiClauseEligible(self: *MirFunction, def: *const engine_mod.FunctionDef) bool {
        const store = self.store orelse return false;
        const n = def.num_clauses;
        const arity = def.clauses[0].num_patterns;
        if (arity == 0) return false;
        for (0..n) |ci| {
            const c = def.clauses[ci];
            if (c.num_patterns != arity) return false;
            for (0..c.num_patterns) |i| {
                if (!self.patternEligible(store, c.patterns[i], 0)) return false;
            }
        }
        // Soundness : le MIR identifie un constructeur par sa position dans son
        // `data` (ctor_tag). Deux constructeurs de `data` differents a la meme
        // position se confondraient : la clause du premier capterait les valeurs
        // du second et rendrait une valeur fausse sans erreur. On refuse.
        for (0..arity) |i| {
            var col: [64]Id = undefined;
            for (0..n) |ci| col[ci] = def.clauses[ci].patterns[i];
            if (self.columnTagCollision(store, col[0..n], 0)) {
                platform.debug.print("[MIR] clauses melangeant des constructeurs de types differents a la meme position : refuse (identite de constructeur ambigue).\n", .{});
                return false;
            }
        }
        return true;
    }

    /// Resultat de l'analyse de nature : `ok` = scalaire sous reserve que chaque
    /// parametre du masque soit scalaire a l'appel ; `!ok` = inconnu.
    pub const ScalarSrc = struct {
        ok: bool,
        mask: u8 = 0,

        const scalar: ScalarSrc = .{ .ok = true };
        const unknown: ScalarSrc = .{ .ok = false };

        fn join(a: ScalarSrc, b: ScalarSrc) ScalarSrc {
            return .{ .ok = a.ok and b.ok, .mask = a.mask | b.mask };
        }
    };

    const ScalarEnvEntry = struct { sym: expr_mod.Sym, src: ScalarSrc };

    const ScalarCtx = struct {
        /// Fonctions en cours d'analyse (recursion : hypothese optimiste, justifiee
        /// par recurrence sur la profondeur d'appel pour une fonction qui termine).
        stack: [8][]const u8 = undefined,
        depth: usize = 0,
        /// Nombre maximal de noeuds visites : borne le cout, y compris sur une
        /// recursion mutuelle large.
        budget: u32 = 4000,
        /// Nature recherchee : `.int` (scalaire) ou `.str` (chaine).
        want: engine_mod.FieldKind = .int,
    };

    /// Vrai si l'expression est statiquement un scalaire (entier, booleen, constructeur
    /// sans champ) par une analyse plus fine que `eqKnownScalarImpl` : `if` dont les deux
    /// branches sont scalaires, `let`, et appel d'une fonction utilisateur dont les
    /// resultats sont scalaires ou renvoient un parametre dont l'argument est scalaire.
    /// En cas de doute : `false`. Un faux `true` rendrait une egalite fausse en silence.
    pub fn deepScalar(self: *MirFunction, store: *Store, id: Id, locals: *const std.AutoHashMap(u32, Reg)) bool {
        var ctx: ScalarCtx = .{};
        const r = self.scalarSrc(store, id, &.{}, locals, &ctx);
        return r.ok and r.mask == 0;
    }

    /// Meme analyse pour la nature chaine : litteral, primitives qui rendent une chaine,
    /// `+` dont un operande est une chaine, `if`/`let`, et fonction utilisateur dont
    /// tous les resultats sont des chaines (ou renvoient un parametre recu en chaine).
    pub fn deepString(self: *MirFunction, store: *Store, id: Id, locals: *const std.AutoHashMap(u32, Reg)) bool {
        var ctx: ScalarCtx = .{ .want = .str };
        const r = self.scalarSrc(store, id, &.{}, locals, &ctx);
        return r.ok and r.mask == 0;
    }

    fn scalarSrc(
        self: *MirFunction,
        store: *Store,
        id: Id,
        env: []const ScalarEnvEntry,
        locals: ?*const std.AutoHashMap(u32, Reg),
        ctx: *ScalarCtx,
    ) ScalarSrc {
        if (ctx.budget == 0) return ScalarSrc.unknown;
        ctx.budget -= 1;
        if (ctx.want == .str) {
            if (mir_compile.isStaticString(store, id)) return ScalarSrc.scalar;
        } else if (mir_compile.eqKnownScalarImpl(self, store, id)) return ScalarSrc.scalar;
        const n = store.get(id);
        switch (n.tag) {
            .sym => {
                var k = env.len;
                while (k > 0) {
                    k -= 1;
                    if (env[k].sym == n.payload) return env[k].src;
                }
                if (locals) |ls| {
                    if (ls.get(n.payload)) |reg| {
                        if (self.reg_kinds.get(reg)) |kd| {
                            if (kd == ctx.want) return ScalarSrc.scalar;
                        }
                    }
                }
                return ScalarSrc.unknown;
            },
            .bind => {
                const span = n.span_a.slice(store.pool.items);
                if (span.len < 2) return ScalarSrc.unknown;
                const val = span[0];
                const body = span[1];
                if (env.len >= 16) return ScalarSrc.unknown;
                var buf: [16]ScalarEnvEntry = undefined;
                @memcpy(buf[0..env.len], env);
                buf[env.len] = .{ .sym = n.payload, .src = self.scalarSrc(store, val, env, locals, ctx) };
                return self.scalarSrc(store, body, buf[0 .. env.len + 1], locals, ctx);
            },
            .apply => {
                var abuf: [8]Id = undefined;
                const u = unwindCurriedApply(store, id, &abuf) orelse return ScalarSrc.unknown;
                const head = store.interner.resolve(u.head_sym);
                const args = abuf[0..u.len];
                if (std.mem.eql(u8, head, "if") and args.len == 3) {
                    const a = self.scalarSrc(store, args[1], env, locals, ctx);
                    if (!a.ok) return ScalarSrc.unknown;
                    return a.join(self.scalarSrc(store, args[2], env, locals, ctx));
                }
                return self.callScalarSrc(store, head, args, env, locals, ctx);
            },
            else => return ScalarSrc.unknown,
        }
    }

    fn callScalarSrc(
        self: *MirFunction,
        store: *Store,
        name: []const u8,
        args: []const Id,
        env: []const ScalarEnvEntry,
        locals: ?*const std.AutoHashMap(u32, Reg),
        ctx: *ScalarCtx,
    ) ScalarSrc {
        const eng = self.engine orelse return ScalarSrc.unknown;
        const fd = eng.fns.get(name) orelse return ScalarSrc.unknown;
        if (fd.ctor_arity != null or fd.num_clauses == 0) return ScalarSrc.unknown;
        if (fd.clauses[0].num_patterns != args.len or args.len > 8) return ScalarSrc.unknown;
        // Type de retour declare : cru, comme les types de champs de `data`.
        if (fd.clauses[0].return_type) |rt| {
            const rn = store.get(rt);
            if (rn.tag == .sym) {
                const tn = store.interner.resolve(rn.payload);
                if (ctx.want == .str) {
                    if (std.mem.eql(u8, tn, "String")) return ScalarSrc.scalar;
                } else if (std.mem.eql(u8, tn, "Int") or std.mem.eql(u8, tn, "Bool")) return ScalarSrc.scalar;
            }
        }
        for (ctx.stack[0..ctx.depth]) |active| {
            // Appel recursif : hypothese optimiste, sans contrainte sur les parametres.
            if (std.mem.eql(u8, active, name)) return ScalarSrc.scalar;
        }
        if (ctx.depth >= ctx.stack.len) return ScalarSrc.unknown;
        ctx.stack[ctx.depth] = name;
        ctx.depth += 1;
        defer ctx.depth -= 1;

        var summary: ScalarSrc = .{ .ok = true };
        for (0..fd.num_clauses) |ci| {
            const c = fd.clauses[ci];
            if (c.num_patterns != args.len) return ScalarSrc.unknown;
            var buf: [16]ScalarEnvEntry = undefined;
            var ne: usize = 0;
            for (0..c.num_patterns) |pi| {
                const pid = c.patterns[pi];
                if (self.isVarPattern(store, pid)) {
                    const pn = store.get(pid);
                    if (pn.tag == .sym and ne < buf.len) {
                        buf[ne] = .{ .sym = pn.payload, .src = .{ .ok = true, .mask = @as(u8, 1) << @intCast(pi) } };
                        ne += 1;
                    }
                } else if (self.naryCtorPattern(store, pid)) |nc| {
                    for (0..nc.len) |fi| {
                        const sub = nc.args[fi];
                        const sn = store.get(sub);
                        if (sn.tag == .sym and self.isVarPattern(store, sub) and ne < buf.len) {
                            buf[ne] = .{ .sym = sn.payload, .src = if (nc.kinds[fi] == ctx.want) ScalarSrc.scalar else ScalarSrc.unknown };
                            ne += 1;
                        }
                    }
                }
            }
            const body = store.lowerRec(c.body) catch return ScalarSrc.unknown;
            summary = summary.join(self.scalarSrc(store, body, buf[0..ne], null, ctx));
            if (!summary.ok) return ScalarSrc.unknown;
        }
        // Chaque parametre renvoye tel quel doit recevoir un argument scalaire.
        var result: ScalarSrc = ScalarSrc.scalar;
        for (0..args.len) |j| {
            if (summary.mask & (@as(u8, 1) << @intCast(j)) == 0) continue;
            result = result.join(self.scalarSrc(store, args[j], env, locals, ctx));
            if (!result.ok) return ScalarSrc.unknown;
        }
        return result;
    }

    const CtorInfo = struct {
        name: []const u8,
        /// 255 pour `cons`/`pair` (disposition sans tag : pas de test de tag).
        tag: u8,
        arity: usize,
        args: [8]Id = undefined,
    };

    fn ctorInfo(self: *MirFunction, store: *Store, pid: Id) ?CtorInfo {
        const eng = self.engine orelse return null;
        const n = store.get(pid);
        if (n.tag == .sym) {
            const name = store.interner.resolve(n.payload);
            const fd = eng.fns.get(name) orelse return null;
            const arity = fd.ctor_arity orelse return null;
            if (arity != 0) return null;
            const tag = fd.ctor_tag orelse return null;
            return .{ .name = name, .tag = tag, .arity = 0 };
        }
        var buf: [8]Id = undefined;
        const u = unwindCurriedApply(store, pid, &buf) orelse return null;
        const name = store.interner.resolve(u.head_sym);
        const fd = eng.fns.get(name) orelse return null;
        const arity = fd.ctor_arity orelse return null;
        if (arity == 0 or u.len != arity) return null;
        const tagless = isBuiltinHeapCtor(name) or fd.ctor_heap_tagless;
        const tag: u8 = if (tagless) 255 else (fd.ctor_tag orelse return null);
        var info: CtorInfo = .{ .name = name, .tag = tag, .arity = arity };
        @memcpy(info.args[0..u.len], buf[0..u.len]);
        return info;
    }

    /// Vrai si, dans cette colonne de motifs (une clause par entree), deux
    /// constructeurs de noms differents portent le meme tag, a ce niveau ou a un
    /// niveau imbrique. Les `data` distincts numerotent leurs constructeurs a
    /// partir de zero : un meme tag peut donc designer deux constructeurs.
    fn columnTagCollision(self: *MirFunction, store: *Store, pats: []const Id, depth: u8) bool {
        if (depth >= 8) return false;
        var names: [64][]const u8 = undefined;
        var tags: [64]u8 = undefined;
        var arities: [64]usize = undefined;
        var nn: usize = 0;
        for (pats) |pid| {
            const info = self.ctorInfo(store, pid) orelse continue;
            var seen = false;
            for (0..nn) |k| {
                if (std.mem.eql(u8, names[k], info.name)) {
                    seen = true;
                    break;
                }
                // Un constructeur sans champ est un immediat (< 4096), un constructeur
                // a champs est un pointeur : le test `>= 4096` precede le test de tag,
                // donc les deux familles ne se confondent pas entre elles.
                if (info.tag != 255 and tags[k] == info.tag and (info.arity == 0) == (arities[k] == 0)) {
                    platform.debug.print("[MIR] tag {d} partage par `{s}` et `{s}` dans une meme colonne de motifs.\n", .{ info.tag, names[k], info.name });
                    return true;
                }
            }
            if (seen) continue;
            if (nn >= names.len) return true; // trop de constructeurs : on refuse
            names[nn] = info.name;
            tags[nn] = info.tag;
            arities[nn] = info.arity;
            nn += 1;
        }
        // Descente : pour chaque constructeur, colonne des sous-motifs de chaque champ.
        for (0..nn) |k| {
            for (0..arities[k]) |j| {
                var sub: [64]Id = undefined;
                var ns: usize = 0;
                for (pats) |pid| {
                    const info = self.ctorInfo(store, pid) orelse continue;
                    if (!std.mem.eql(u8, info.name, names[k])) continue;
                    sub[ns] = info.args[j];
                    ns += 1;
                }
                if (self.columnTagCollision(store, sub[0..ns], depth + 1)) return true;
            }
        }
        return false;
    }

    /// Un pattern est eligible si desugarClauses sait le compiler :
    /// variables, scalaires et constructeurs imbriques jusqu'a 8 niveaux.
    /// La limite borne la recursion et reste coherente avec NaryCtorPat.
    fn patternEligible(self: *MirFunction, store: *Store, pid: Id, depth: u8) bool {
        if (self.isVarPattern(store, pid)) return true;
        const slit = self.scalarPatternLit(store, pid) catch return false;
        if (slit != null) return true;
        if (depth >= 8) return false;
        if (self.naryCtorPattern(store, pid)) |nc| {
            for (nc.args[0..nc.len]) |sub| {
                if (!self.patternEligible(store, sub, depth + 1)) return false;
            }
            return true;
        }
        return false;
    }

    /// Lie recursivement les variables des champs d'un constructeur.
    /// `owner` est l'expression qui pointe vers l'instance deja validee.
    /// Les chargements sont places dans les bindings du corps, apres les tests.
    fn wrapCtorFieldBinds(
        self: *MirFunction,
        store: *Store,
        pat_id: Id,
        owner: Id,
        target_in: Id,
    ) anyerror!Id {
        const nc = self.naryCtorPattern(store, pat_id) orelse return target_in;
        var target = target_in;
        var fi: usize = nc.len;
        while (fi > 0) {
            fi -= 1;
            const sub = nc.args[fi];
            // Un champ de nature connue porte un 3e argument : le MIR retient
            // la nature du registre charge (cf. MirFunction.reg_kinds).
            const kind = nc.kinds[fi];
            const field = if (kind == .unknown)
                try store.apply(
                    try store.sym("__mir_load_at"),
                    &.{ owner, try store.int(nc.fieldOffset(fi)) },
                )
            else
                try store.apply(
                    try store.sym("__mir_load_at"),
                    &.{ owner, try store.int(nc.fieldOffset(fi)), try store.int(@intFromEnum(kind)) },
                );

            if (self.naryCtorPattern(store, sub) != null) {
                target = try self.wrapCtorFieldBinds(store, sub, field, target);
                continue;
            }

            if (!self.isVarPattern(store, sub)) continue;
            if (store.get(sub).tag != .sym) continue;
            const name = store.interner.resolve(store.get(sub).payload);
            if (std.mem.eql(u8, name, "_")) continue;

            const binding = try store.bind(name, field);
            const node = store.get(binding);
            store.pool.items[node.span_a.start + 1] = target;
            target = binding;
        }
        return target;
    }

    /// Ajoute les tests d'un constructeur et de tous ses champs imbriques.
    /// L'ordre pointeur -> tag -> champs garantit qu'aucun champ n'est charge
    /// avant validation de son constructeur proprietaire.
    fn appendCtorPatternTests(
        self: *MirFunction,
        store: *Store,
        pat_id: Id,
        owner: Id,
        stages: *std.ArrayListUnmanaged(Id),
    ) !void {
        const nc = self.naryCtorPattern(store, pat_id) orelse return;
        try stages.append(self.allocator, try store.binop(">=", owner, try store.int(4096)));
        if (!nc.tagless) {
            const tag = try store.apply(
                try store.sym("__mir_load_at"),
                &.{ owner, try store.int(0) },
            );
            try stages.append(self.allocator, try store.binop("=", tag, try store.int(@intCast(nc.tag))));
        }

        for (0..nc.len) |fi| {
            const sub = nc.args[fi];
            const field = try store.apply(
                try store.sym("__mir_load_at"),
                &.{ owner, try store.int(nc.fieldOffset(fi)) },
            );
            if (self.naryCtorPattern(store, sub) != null) {
                try self.appendCtorPatternTests(store, sub, field, stages);
            } else if (try self.scalarPatternLit(store, sub)) |lit| {
                try stages.append(self.allocator, try patternTest(store, field, lit));
            }
        }
    }

    /// Enveloppe le corps et la garde des liaisons de tous les champs imbriques.
    fn wrapFieldBinds(self: *MirFunction, store: *Store, c: anytype, target_in: Id) !Id {
        var target = target_in;
        var pi: usize = c.num_patterns;
        while (pi > 0) {
            pi -= 1;
            if (self.naryCtorPattern(store, c.patterns[pi]) == null) continue;
            const psym = try multiParamSym(store, pi);
            const owner = try store.sym(store.interner.resolve(psym));
            target = try self.wrapCtorFieldBinds(store, c.patterns[pi], owner, target);
        }
        return target;
    }

    /// Desugare les clauses en une expression Core :
    ///   let vars in (if (tests_et_garde) body1 (if ...))
    pub fn desugarClauses(self: *MirFunction, store: *Store, def: *const engine_mod.FunctionDef) !Id {
        const n = def.num_clauses;
        // Reste de la chaine par defaut : echec explicite (abort en QBE, trap en
        // WAT) si aucun motif ne correspond, comme l'erreur de l'interpreteur.
        // Une clause finale qui attrape tout (sans test) remplace ce reste ; une
        // clause finale avec tests (liste exhaustive sans `_`) compile donc aussi.
        var result: Id = try store.apply(try store.sym("@abort"), &.{});

        // Vérifier que toutes les clauses ont la même arité
        var expected_arity: usize = 0;
        var ci_check: usize = def.num_clauses;
        while (ci_check > 0) {
            ci_check -= 1;
            const c = def.clauses[ci_check];
            if (ci_check == def.num_clauses - 1) {
                expected_arity = c.num_patterns;
            } else if (c.num_patterns != expected_arity) {
                return error.ArityMismatch;
            }
        }

        var have_result = true;
        var ci: usize = n;
        while (ci > 0) {
            ci -= 1;
            const c = def.clauses[ci];

            // Lier les paramètres nommés pour visibilité dans gardes et corps
            var param_idx: usize = c.num_patterns;
            while (param_idx > 0) {
                param_idx -= 1;
                const pid = c.patterns[param_idx];
                if (!self.isVarPattern(store, pid)) continue;
                const sym = store.get(pid).payload;
                const name = store.interner.resolve(sym);
                if (std.mem.eql(u8, name, "_")) continue;
                const psym = try multiParamSym(store, param_idx);
                const arg = try store.sym(store.interner.resolve(psym));
                _ = try store.bind(name, arg);
            }

            var inner_body = try self.wrapFieldBinds(store, c, try store.lowerRec(c.body));

            // Une seule condition 0/1 par clause (tests imbriques qui rendent 0
            // ou 1) et UN SEUL `(if cond corps reste)` : `result` (le reste de
            // la chaine) n'apparait qu'une fois. Un `if` par test dupliquait
            // `result` et rendait la compilation exponentielle en nombre de
            // clauses (2^k : 14 clauses -> 1M lignes de WAT).
            // Ordre d'evaluation (inchange) : scalaires -> pointeur -> tag -> garde.
            const one = try store.int(1);
            const zero = try store.int(0);
            // Etapes de test, dans l'ordre d'evaluation. Chaque chargement
            // memoire suit la verification pointeur + tag de son proprietaire
            // (un ctor nullaire est un immediat < 4096 : le charger = crash).
            //   1. scalaires de premier niveau ; 2. par ctor : pointeur, tag,
            //   puis champs (ctor imbrique : pointeur, tag, champs scalaires ;
            //   champ scalaire : test) ; 3. garde.
            var stages: std.ArrayListUnmanaged(Id) = .{};
            defer stages.deinit(self.allocator);

            for (0..c.num_patterns) |i| {
                const lp = (try self.scalarPatternLit(store, c.patterns[i])) orelse continue;
                const arg = try store.sym(store.interner.resolve(try multiParamSym(store, i)));
                try stages.append(self.allocator, try patternTest(store, arg, lp));
            }

            for (0..c.num_patterns) |i| {
                if (self.naryCtorPattern(store, c.patterns[i]) == null) continue;
                const psym = try multiParamSym(store, i);
                const owner = try store.sym(store.interner.resolve(psym));
                try self.appendCtorPatternTests(store, c.patterns[i], owner, &stages);
            }

            var test_cond: ?Id = null;
            if (c.guard) |g| test_cond = try self.wrapFieldBinds(store, c, try store.lowerRec(g));
            var si: usize = stages.items.len;
            while (si > 0) {
                si -= 1;
                test_cond = try store.apply(try store.sym("if"), &.{ stages.items[si], test_cond orelse one, zero });
            }

            if (test_cond) |tc| {
                inner_body = try store.apply(try store.sym("if"), &.{ tc, inner_body, result });
            }

            var pi: usize = c.num_patterns;
            while (pi > 0) {
                pi -= 1;
                const pid = c.patterns[pi];
                if (!self.isVarPattern(store, pid)) continue;
                if (store.get(pid).tag != .sym) continue;
                const pname = store.interner.resolve(store.get(pid).payload);
                if (std.mem.eql(u8, pname, "_")) continue;
                const psym = try multiParamSym(store, pi);
                const arg = try store.sym(store.interner.resolve(psym));
                const b = try store.bind(pname, arg);
                const bn = store.get(b);
                store.pool.items[bn.span_a.start + 1] = inner_body;
                inner_body = b;
            }

            result = inner_body;
            have_result = true;
        }
        return result;
    }

    /// Retire de fn_defs, jusqu'au point fixe, toute fonction qui appelle
    /// une fonction absente de fn_defs.
    /// C1 : table globale des fonctions referencees comme valeurs (`fn_ref`), triee par
    /// symbole et sans doublon. L'INDICE dans cette table est la valeur d'une reference de
    /// fonction : identique dans run-mir, QBE et WASM (meme Store, meme ordre). L'appelant libere.
    pub fn collectFtab(self: *MirFunction, allocator: std.mem.Allocator) ![]u32 {
        var list = std.ArrayListUnmanaged(u32){};
        errdefer list.deinit(allocator);
        try self.collectFnRefs(&list, allocator);
        std.mem.sort(u32, list.items, {}, std.sort.asc(u32));
        var w: usize = 0;
        for (list.items, 0..) |v, i| {
            if (i == 0 or v != list.items[w - 1]) {
                list.items[w] = v;
                w += 1;
            }
        }
        list.shrinkRetainingCapacity(w);
        return list.toOwnedSlice(allocator);
    }

    /// C1 : vrai si une fonction (racine ou fn_defs) contient fn_ref ou call_indirect. Les
    /// backends emettent alors la table `ftab` meme vide (symbole `$__ftab` / `(table ...)`).
    pub fn usesIndirect(self: *const MirFunction) bool {
        for (self.blocks.items) |blk| {
            for (blk.instrs.items) |inst| {
                switch (inst) {
                    .fn_ref, .call_indirect => return true,
                    else => {},
                }
            }
        }
        var it = self.fn_defs.valueIterator();
        while (it.next()) |d| if (d.fn_mir.usesIndirect()) return true;
        return false;
    }

    fn collectFnRefs(self: *MirFunction, list: *std.ArrayListUnmanaged(u32), allocator: std.mem.Allocator) !void {
        for (self.blocks.items) |blk| {
            for (blk.instrs.items) |inst| {
                switch (inst) {
                    .fn_ref => |c| try list.append(allocator, c.name),
                    else => {},
                }
            }
        }
        var it = self.fn_defs.iterator();
        while (it.next()) |e| try e.value_ptr.fn_mir.collectFnRefs(list, allocator);
    }

    pub fn pruneOrphanCallers(self: *MirFunction) !void {
        var doomed: std.ArrayListUnmanaged(Sym) = .{};
        defer doomed.deinit(self.allocator);
        while (true) {
            doomed.clearRetainingCapacity();
            var it = self.fn_defs.iterator();
            while (it.next()) |entry| {
                var orphan = false;
                for (entry.value_ptr.fn_mir.blocks.items) |*blk| {
                    for (blk.instrs.items) |inst| {
                        switch (inst) {
                            .call_user => |c| {
                                if (!self.fn_defs.contains(c.name)) orphan = true;
                            },
                            // C1 : une fonction referencee comme valeur doit exister (sinon l'indice
                            // de table pointerait dans le vide) : meme regle que call_user.
                            .fn_ref => |c| {
                                if (!self.fn_defs.contains(c.name)) orphan = true;
                            },
                            else => {},
                        }
                    }
                    if (orphan) break;
                }
                if (orphan) try doomed.append(self.allocator, entry.key_ptr.*);
            }
            if (doomed.items.len == 0) return;
            for (doomed.items) |name_sym| {
                if (self.fn_defs.fetchRemove(name_sym)) |kv| {
                    var v = kv.value;
                    v.fn_mir.deinit();
                    self.allocator.free(v.param_names);
                    self.allocator.free(v.param_regs);
                }
            }
        }
    }

    /// Precompile les fonctions utilisateur (engine.fns) en fn_defs MIR.
    /// Permet a compileExpr de resoudre les `call_user` vers des
    /// fonctions definies par equation (`fn name(args) = body`).
    ///
    /// Contrat actuel :
    /// - Les clauses multiples doivent avoir la meme arite et des motifs
    ///   compilables : variables, litteraux scalaires et constructeurs
    ///   imbriques jusqu'a 8 niveaux.
    /// - Les gardes des fonctions a plusieurs clauses sont abaissees par
    ///   desugarClauses ; une garde sur une fonction a clause unique reste
    ///   exclue du precompilateur.
    /// - Les appels recursifs du corps passent par call_user.
    pub const precompileUserFns = mir_compile.precompileUserFns;
    pub const precompileReachableUserFns = mir_compile.precompileReachableUserFns;
    pub const compileExpr = mir_compile.compileExpr;
    pub const captureSym = mir_compile.captureSym;
    pub const compileLambda = mir_compile.compileLambda;
    pub const compileIf = mir_compile.compileIf;
    pub const compileWhile = mir_compile.compileWhile;
    pub const compileBreak = mir_compile.compileBreak;
    pub const compilePow = mir_compile.compilePow;

    /// E1 : interpreteur de MIR (memoire native, externes, pile de trames sur
    /// le tas). Voir mir/interp.zig. Execute la fonction racine et ses fn_defs.
    pub fn run(self: *MirFunction, opts: mir_interp.Options) mir_interp.RunError!i64 {
        return mir_interp.runRoot(self.allocator, self, opts);
    }

    pub fn execute(self: *MirFunction, global_vars: *std.AutoHashMap(u32, i64)) MirError!i64 {
        return self.executeLegacy(global_vars);
    }

    /// Ancienne implémentation execute désactivée pendant la réécriture Reg-based
    fn executeLegacy(self: *MirFunction, global_vars: *std.AutoHashMap(u32, i64)) MirError!i64 {
        if (self.blocks.items.len == 0) return 0;
        var current_block: BlockId = 0;
        // NE PAS deinit() values ici : execute() peut etre appele
        // plusieurs fois dans un meme test (oracle + codegen) et deinit()
        // le detruirait prematurement. clearRetainingCapacity vide la
        // liste mais conserve l'allocation, ce qui evite le double free
        // au deinit() ulterieur. Valeurs restent possedees par MirFunction.
        self.values.clearRetainingCapacity();
        var prev_block: BlockId = 0;

        var iterations: u32 = 0;
        while (true) : (iterations += 1) {
            if (iterations > 1000) return error.TooManyIterations;
            const block = self.blocks.items[current_block];
            for (block.instrs.items) |inst| {
                switch (inst) {
                    .const_int => |c| {
                        if (c.dest >= self.values.items.len) try self.values.resize(self.allocator, c.dest + 1);
                        self.values.items[c.dest] = c.value;
                    },
                    .add => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        self.values.items[a.dest] = self.values.items[a.lhs] + self.values.items[a.rhs];
                    },
                    .sub => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        self.values.items[a.dest] = self.values.items[a.lhs] - self.values.items[a.rhs];
                    },
                    .mul => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        self.values.items[a.dest] = self.values.items[a.lhs] * self.values.items[a.rhs];
                    },
                    .div => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        if (self.values.items[a.rhs] == 0) return error.DivisionByzero;
                        self.values.items[a.dest] = @divTrunc(self.values.items[a.lhs], self.values.items[a.rhs]);
                    },
                    .rem => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        if (self.values.items[a.rhs] == 0) return error.DivisionByzero;
                        self.values.items[a.dest] = @rem(self.values.items[a.lhs], self.values.items[a.rhs]);
                    },
                    .band => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        const x = self.values.items[a.lhs];
                        const y = self.values.items[a.rhs];
                        self.values.items[a.dest] = x & y;
                    },
                    .bor => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        const x = self.values.items[a.lhs];
                        const y = self.values.items[a.rhs];
                        self.values.items[a.dest] = x | y;
                    },
                    .shl => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        const x = self.values.items[a.lhs];
                        const y = self.values.items[a.rhs];
                        self.values.items[a.dest] = x << @as(u6, @truncate(@as(u64, @bitCast(y))));
                    },
                    .shr => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        const x = self.values.items[a.lhs];
                        const y = self.values.items[a.rhs];
                        self.values.items[a.dest] = x >> @as(u6, @truncate(@as(u64, @bitCast(y))));
                    },
                    // 2026-10-30 : alloc/str non-foldable en constant. On rejette.
                    .alloc, .load_at, .store_at, .const_str => return error.UnsupportedOp,
                    .cmp_lt => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        self.values.items[a.dest] = if (self.values.items[a.lhs] < self.values.items[a.rhs]) 1 else 0;
                    },
                    .cmp_eq => |a| {
                        if (a.dest >= self.values.items.len) try self.values.resize(self.allocator, a.dest + 1);
                        self.values.items[a.dest] = if (self.values.items[a.lhs] == self.values.items[a.rhs]) 1 else 0;
                    },
                    .extern_call => {},
                    // C1 : l'evaluateur historique ne sait pas les executer (run-mir le fait).
                    .fn_ref, .call_indirect => return error.InvalidInstruction,
                    .load => |ld| {
                        const val = global_vars.get(ld.sym) orelse return error.UndefinedVariable;
                        if (ld.dest >= self.values.items.len) try self.values.resize(self.allocator, ld.dest + 1);
                        self.values.items[ld.dest] = val;
                    },
                    .store => |st| {
                        const val = self.values.items[st.src];
                        try global_vars.put(st.sym, val);
                    },
                    .phi => |p| {
                        var found = false;
                        for (p.incoming) |in| {
                            if (in.block == prev_block) {
                                if (in.value >= self.values.items.len) return error.ValueNotDefined;
                                const val = self.values.items[in.value];
                                if (p.dest >= self.values.items.len) try self.values.resize(self.allocator, p.dest + 1);
                                self.values.items[p.dest] = val;
                                found = true;
                                break;
                            }
                        }
                        if (!found) return error.InvalidInstruction;
                    },
                    .jump, .branch, .ret => unreachable,
                    .call_user => |cu| {
                        // Vérifier si c'est une fonction MIR définie
                        if (self.fn_defs.get(cu.name)) |fn_def| {
                            // Récupérer les valeurs des arguments
                            var arg_values = try std.ArrayList(i64).initCapacity(self.allocator, cu.args.len);
                            defer arg_values.deinit(self.allocator);
                            for (cu.args) |arg_reg| {
                                try arg_values.append(self.allocator, self.values.items[arg_reg]);
                            }
                            // Créer une copie de la fonction pour l'exécution
                            var temp_mir = try self.cloneFunction(&fn_def);
                            defer temp_mir.deinit();
                            // Initialiser les paramètres avec les valeurs des arguments
                            // On suppose que l'ordre des paramètres correspond à l'ordre des arguments
                            for (0..fn_def.param_regs.len) |i| {
                                const param_reg = fn_def.param_regs[i];
                                const arg_val = arg_values.items[i];
                                // On doit mettre cette valeur dans le tableau values de temp_mir
                                // Pour cela, on peut utiliser temp_mir.values, mais il n'est pas exposé.
                                // On va plutôt créer une fonction d'initialisation dans MirFunction.
                                // On va ajouter une méthode setValue(reg, val) qui met à jour le tableau values.
                                // Pour l'instant, on va directement manipuler le tableau values de temp_mir.
                                // Mais values est un ArrayListUnmanaged, on doit l'initialiser.
                                // On va initialiser temp_mir.values avec la taille nécessaire.
                                // On doit s'assurer que le tableau a assez de place.
                                const max_reg = std.mem.max(Id, fn_def.param_regs) + 1;
                                try temp_mir.values.resize(self.allocator, max_reg);
                                temp_mir.values.items[param_reg] = arg_val;
                            }
                            // Exécuter la fonction copiée
                            var empty_globals = std.AutoHashMap(u32, i64).init(self.allocator);
                            defer empty_globals.deinit();
                            const result = try temp_mir.executeLegacy(&empty_globals);
                            // Stocker le résultat
                            if (cu.dest >= self.values.items.len) try self.values.resize(self.allocator, cu.dest + 1);
                            self.values.items[cu.dest] = result;
                        } else {
                            // Appel à une fonction native (code existant)
                            const store = self.store_ref orelse return error.InvalidInstruction;
                            const engine = self.engine orelse return error.InvalidInstruction;

                            const name = store.interner.resolve(cu.name);
                            var args_list = std.ArrayListUnmanaged(Id){};
                            defer args_list.deinit(self.allocator);
                            for (cu.args) |arg_reg| {
                                const val = self.values.items[arg_reg];
                                const id = try store.int(val);
                                try args_list.append(self.allocator, id);
                            }
                            const result_id = engine.evalFunction(engine.env, name, args_list.items) catch return error.InvalidInstruction;
                            const result_node = store.get(result_id);
                            if (result_node.tag == .lit) {
                                const lit = store.lits.items[result_node.aux];
                                switch (lit) {
                                    .int => |v| {
                                        if (cu.dest >= self.values.items.len) try self.values.resize(self.allocator, cu.dest + 1);
                                        self.values.items[cu.dest] = v;
                                    },
                                    else => return error.InvalidInstruction,
                                }
                            } else {
                                return error.InvalidInstruction;
                            }
                        }
                    },
                }
            }
            switch (block.terminator) {
                .jump => |target| {
                    prev_block = current_block;
                    current_block = target;
                },
                .branch => |b| {
                    const cond = self.values.items[b.cond];
                    prev_block = current_block;
                    current_block = if (cond != 0) b.then_block else b.else_block;
                },
                .ret => |r| {
                    if (r >= self.values.items.len) return error.ValueNotDefined;
                    return self.values.items[r];
                },
                .fallthrough => return error.UnresolvedFallthrough,
            }
        }
    }

    fn cloneFunction(self: *MirFunction, fn_def: *const FnDef) !MirFunction {
        var new_mir = MirFunction.init(self.allocator);
        // Copier les blocs
        try new_mir.blocks.ensureTotalCapacity(self.allocator, fn_def.fn_mir.blocks.items.len);
        for (fn_def.fn_mir.blocks.items) |block| {
            var new_block = BasicBlock{
                .instrs = .{},
                .terminator = block.terminator,
            };
            try new_block.instrs.ensureTotalCapacity(self.allocator, block.instrs.items.len);
            for (block.instrs.items) |inst| {
                var new_inst = inst;
                switch (inst) {
                    .call_user => |c| {
                        const new_args = try self.allocator.alloc(Reg, c.args.len);
                        @memcpy(new_args, c.args);
                        new_inst.call_user.args = new_args;
                    },
                    .extern_call => |c| {
                        const new_args = try self.allocator.alloc(Reg, c.args.len);
                        @memcpy(new_args, c.args);
                        new_inst.extern_call.args = new_args;
                    },
                    .call_indirect => |c| {
                        const new_args = try self.allocator.alloc(Reg, c.args.len);
                        @memcpy(new_args, c.args);
                        new_inst.call_indirect.args = new_args;
                    },
                    .phi => |ph| {
                        const new_inc = try self.allocator.alloc(PhiEntry, ph.incoming.len);
                        @memcpy(new_inc, ph.incoming);
                        new_inst.phi.incoming = new_inc;
                    },
                    else => {},
                }
                try new_block.instrs.append(self.allocator, new_inst);
            }
            try new_mir.blocks.append(self.allocator, new_block);
        }
        // Copier les autres champs nécessaires (store, engine, etc.)
        new_mir.store = self.store;
        new_mir.engine = self.engine;
        new_mir.store_ref = self.store_ref;
        // FIX (2026-11-13): partager fn_defs pour que executeLegacy
        // résolve les call_user récursifs (even/odd, fac, fib).
        // Le clone ne libère pas (owns_fn_defs = false) : le root
        // reste seul propriétaire de la map.
        new_mir.fn_defs = self.fn_defs;
        new_mir.owns_fn_defs = false;
        new_mir.values = .{};
        try new_mir.typed_values.copyRemappedRange(
            self.allocator,
            &fn_def.fn_mir.typed_values,
            0,
            fn_def.fn_mir.next_value,
        );
        new_mir.next_value = fn_def.fn_mir.next_value;
        return new_mir;
    }

    pub fn dump(self: *const MirFunction, writer: anytype) !void {
        for (self.blocks.items, 0..) |block, i| {
            try writer.print("block_{d}:\n", .{i});
            for (block.instrs.items) |inst| {
                switch (inst) {
                    .const_int => |c| try writer.print("  v{d} = const {d}\n", .{ c.dest, c.value }),
                    .add => |a| try writer.print("  v{d} = v{d} + v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .sub => |a| try writer.print("  v{d} = v{d} - v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .mul => |a| try writer.print("  v{d} = v{d} * v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .div => |a| try writer.print("  v{d} = v{d} / v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .band => |a| try writer.print("  v{d} = v{d} & v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .bor => |a| try writer.print("  v{d} = v{d} | v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .shl => |a| try writer.print("  v{d} = v{d} << v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .shr => |a| try writer.print("  v{d} = v{d} >> v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .cmp_lt => |a| try writer.print("  v{d} = v{d} < v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .cmp_eq => |a| try writer.print("  v{d} = v{d} == v{d}\n", .{ a.dest, a.lhs, a.rhs }),
                    .load => |ld| try writer.print("  v{d} = load[sym {d}]\n", .{ ld.dest, ld.sym }),
                    .store => |st| try writer.print("  store[sym {d}] = v{d}\n", .{ st.sym, st.src }),
                    .phi => |p| {
                        try writer.print("  v{d} = phi(", .{p.dest});
                        for (p.incoming, 0..) |in, idx| {
                            if (idx > 0) try writer.print(", ", .{});
                            try writer.print("v{d} from block_{d}", .{ in.value, in.block });
                        }
                        try writer.print(")\n", .{});
                    },
                    .call_user => |cu| {
                        try writer.print("  v{d} = call {s}(", .{ cu.dest, "?" }); // on pourrait afficher le nom, mais il faut le résoudre
                        for (cu.args, 0..) |arg, idx| {
                            if (idx > 0) try writer.print(", ", .{});
                            try writer.print("v{d}", .{arg});
                        }
                        try writer.print(")\n", .{});
                    },
                    else => try writer.print("  [unhandled instr]\n", .{}),
                }
            }
            switch (block.terminator) {
                .jump => |target| try writer.print("  jump block_{d}\n", .{target}),
                .branch => |b| try writer.print("  branch v{d} ? block_{d} : block_{d}\n", .{ b.cond, b.then_block, b.else_block }),
                .ret => |r| try writer.print("  ret v{d}\n", .{r}),
                .fallthrough => try writer.print("  fallthrough\n", .{}),
            }
        }
    }
};

// ═══════════════════════════════════════════════════
// Tests
// ═══════════════════════════════════════════════════

test "mir — typed metadata validation rejects unresolved logical types" {
    const allocator = std.testing.allocator;
    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const reg = mir.newReg();
    try mir.setValueMetadata(reg, .{
        .logical_type = .unresolved,
        .quantity = .one,
    });
    try std.testing.expectError(error.InvalidLogicalMetadata, mir.validateTypedMetadata());
}

test "mir — function exposes typed SSA phi validation" {
    const allocator = std.testing.allocator;
    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const source = mir.newReg();
    const destination = mir.newReg();
    try mir.setValueMetadata(destination, .{
        .logical_type = .{ .dependent_expr = 12 },
        .quantity = .one,
    });
    const incoming = try allocator.dupe(PhiEntry, &.{.{ .value = source, .block = 0 }});
    try mir.blocks.append(allocator, .{
        .instrs = .{ .items = try allocator.dupe(Instr, &.{.{ .phi = .{ .dest = destination, .incoming = incoming } }}) },
        .terminator = .fallthrough,
    });
    try std.testing.expectError(error.MissingPhiInputMetadata, mir.validateTypedSsaMetadata());
}

test "mir — direct call result metadata is checked against its declared Core signature" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const result_type = try store.sym("Nat");
    try store.setFunctionSignatureWithReturnQuantity("produce", &.{}, result_type, .linear);
    const function_sym = store.interner.lookup("produce") orelse return error.MissingSymbol;

    var mir = MirFunction.initWithStore(allocator, &store);
    defer mir.deinit();
    const result = mir.newReg();
    const external_result = mir.newReg();
    try mir.blocks.append(allocator, .{
        .instrs = .{ .items = try allocator.dupe(Instr, &.{
            .{ .call_user = .{ .dest = result, .name = function_sym, .args = &.{} } },
            .{ .extern_call = .{ .dest = external_result, .name = function_sym, .args = &.{} } },
        }) },
        .terminator = .fallthrough,
    });

    try std.testing.expectError(error.MissingCallResultMetadata, mir.validateTypedSsaMetadata());
    try mir.setValueMetadata(result, .{
        .logical_type = .{ .dependent_expr = result_type + 1 },
        .quantity = .linear,
    });
    try std.testing.expectError(error.CallResultLogicalTypeMismatch, mir.validateTypedSsaMetadata());

    try mir.setValueMetadata(result, .{
        .logical_type = .{ .dependent_expr = result_type },
        .quantity = .omega,
    });
    try std.testing.expectError(error.CallResultQuantityMismatch, mir.validateTypedSsaMetadata());

    try mir.setValueMetadata(result, .{
        .logical_type = .{ .dependent_expr = result_type },
        .quantity = .linear,
    });
    try std.testing.expectError(error.MissingCallResultMetadata, mir.validateTypedSsaMetadata());
    try mir.setValueMetadata(external_result, .{
        .logical_type = .{ .dependent_expr = result_type },
        .quantity = .linear,
    });
    try mir.validateTypedSsaMetadata();
}

test "mir — direct call argument metadata is checked against Core parameter contracts" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const argument_type = try store.sym("Nat");
    const parameter_name = try store.interner.intern("n");
    const params = [_]expr_mod.FunctionParamSignature{.{ .name = parameter_name, .quantity = .one, .ty = argument_type }};
    try store.setFunctionSignatureWithReturnQuantity("consume", &params, null, null);
    const function_sym = store.interner.lookup("consume") orelse return error.MissingSymbol;

    var mir = MirFunction.initWithStore(allocator, &store);
    defer mir.deinit();
    const argument = mir.newReg();
    const destination = mir.newReg();
    try mir.blocks.append(allocator, .{
        .instrs = .{ .items = try allocator.dupe(Instr, &.{.{ .call_user = .{ .dest = destination, .name = function_sym, .args = &.{argument} } }}) },
        .terminator = .fallthrough,
    });
    // Legacy producers may not yet attach argument metadata; validation must
    // tolerate absence rather than inventing a type or quantity.
    try mir.validateTypedSsaMetadata();

    try mir.setValueMetadata(argument, .{
        .logical_type = .{ .dependent_expr = argument_type + 1 },
        .quantity = .one,
    });
    try std.testing.expectError(error.CallArgumentLogicalTypeMismatch, mir.validateTypedSsaMetadata());

    try mir.setValueMetadata(argument, .{
        .logical_type = .{ .dependent_expr = argument_type },
        .quantity = .omega,
    });
    try std.testing.expectError(error.CallArgumentQuantityMismatch, mir.validateTypedSsaMetadata());

    try mir.setValueMetadata(argument, .{
        .logical_type = .{ .dependent_expr = argument_type },
        .quantity = .one,
    });
    try mir.validateTypedSsaMetadata();
}

test "mir — typed metadata validation checks allocated register bounds" {
    const allocator = std.testing.allocator;
    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    _ = mir.newReg();
    try mir.typed_values.set(allocator, 1, .{
        .logical_type = .{ .interned = 7 },
        .quantity = .omega,
    });
    try std.testing.expectError(error.TypedMetadataRegisterOutOfRange, mir.validateTypedMetadata());
}

test "mir — declared call result type and QTT attach only when complete" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const result_type = try store.sym("Result");
    try store.setFunctionSignatureWithReturnQuantity("produce", &.{}, result_type, .linear);
    const function_sym = store.interner.lookup("produce").?;

    var mir = MirFunction.initWithStore(allocator, &store);
    defer mir.deinit();
    const result_reg = mir.newReg();
    try std.testing.expect(try mir.attachDeclaredCallResultMetadata(&store, function_sym, result_reg));

    const metadata = mir.valueMetadata(result_reg) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(result_type, metadata.logical_type.dependent_expr);
    try std.testing.expectEqual(expr_mod.Quantity.linear, metadata.quantity);

    try store.setFunctionSignature("unknown_quantity", &.{}, result_type);
    const unknown_sym = store.interner.lookup("unknown_quantity").?;
    const untyped_result = mir.newReg();
    try std.testing.expect(!try mir.attachDeclaredCallResultMetadata(&store, unknown_sym, untyped_result));
    try std.testing.expect(mir.valueMetadata(untyped_result) == null);
}

test "mir — phi metadata propagates only across identical logical QTT contracts" {
    const allocator = std.testing.allocator;
    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const left = mir.newReg();
    const right = mir.newReg();
    const merged = mir.newReg();
    const logical_type = mir_typed.LogicalTypeRef{ .dependent_expr = 73 };
    try mir.setValueMetadata(left, .{ .logical_type = logical_type, .quantity = .one });
    try mir.setValueMetadata(right, .{ .logical_type = logical_type, .quantity = .one });

    const same = [_]PhiEntry{
        .{ .value = left, .block = 0 },
        .{ .value = right, .block = 1 },
    };
    try std.testing.expect(try mir.propagatePhiMetadata(merged, &same));
    const merged_metadata = mir.valueMetadata(merged) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u32, 73), merged_metadata.logical_type.dependent_expr);
    try std.testing.expectEqual(expr_mod.Quantity.one, merged_metadata.quantity);

    const incompatible = mir.newReg();
    try mir.setValueMetadata(incompatible, .{ .logical_type = logical_type, .quantity = .omega });
    const rejected_destination = mir.newReg();
    const mixed = [_]PhiEntry{
        .{ .value = left, .block = 0 },
        .{ .value = incompatible, .block = 1 },
    };
    try std.testing.expect(!try mir.propagatePhiMetadata(rejected_destination, &mixed));
    try std.testing.expect(mir.valueMetadata(rejected_destination) == null);
}

test "mir — compileIf carries matching branch metadata into its phi" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var mir = MirFunction.initWithStore(allocator, &store);
    defer mir.deinit();

    const left_reg = mir.newReg();
    const right_reg = mir.newReg();
    const left_expr = try store.sym("left_value");
    const right_expr = try store.sym("right_value");
    const left_sym = store.get(left_expr).payload;
    const right_sym = store.get(right_expr).payload;

    var locals = std.AutoHashMap(u32, Reg).init(allocator);
    defer locals.deinit();
    try locals.put(left_sym, left_reg);
    try locals.put(right_sym, right_reg);

    const logical_type = mir_typed.LogicalTypeRef{ .dependent_expr = 91 };
    try mir.setValueMetadata(left_reg, .{ .logical_type = logical_type, .quantity = .linear });
    try mir.setValueMetadata(right_reg, .{ .logical_type = logical_type, .quantity = .linear });

    const entry = try mir.newBlock();
    var current = entry;
    const result = try mir.compileIf(&store, try store.int(1), left_expr, right_expr, entry, &current, locals);
    const result_metadata = mir.valueMetadata(result) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u32, 91), result_metadata.logical_type.dependent_expr);
    try std.testing.expectEqual(expr_mod.Quantity.linear, result_metadata.quantity);
    try mir.validateTypedSsaMetadata();
}

test "mir — typed metadata is explicitly attached to allocated registers" {
    const allocator = std.testing.allocator;
    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const reg = mir.newReg();
    try mir.setValueMetadata(reg, .{
        .logical_type = .{ .interned = 42 },
        .quantity = .linear,
        .representation = .{ .integer = .{ .bits = 32, .signed = true } },
    });

    const metadata = mir.valueMetadata(reg) orelse return error.TestUnexpectedResult;
    try metadata.validateLogical();
    try metadata.validateForLowering();
    try std.testing.expectEqual(@as(u32, 42), metadata.logical_type.interned);
    try std.testing.expectError(error.RegisterNotAllocated, mir.setValueMetadata(reg + 1, .{
        .logical_type = .{ .interned = 43 },
        .quantity = .omega,
    }));
}

test "mir — uppercase pattern without engine is a variable" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    var mir = MirFunction.initWithStore(allocator, &store);
    defer mir.deinit();

    const upper = try store.sym("B");
    const lower = try store.sym("value");
    const boolean_upper = try store.sym("True");
    const boolean_lower = try store.sym("true");

    try std.testing.expect(mir.engine == null);
    try std.testing.expect(mir.isVarPattern(&store, upper));
    try std.testing.expect(mir.isVarPattern(&store, lower));
    try std.testing.expect(!mir.isVarPattern(&store, boolean_upper));
    try std.testing.expect(!mir.isVarPattern(&store, boolean_lower));
}

test "mir — simple arithmetic" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const expr_id = try store.binop("+", try store.int(3), try store.int(4));
    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const entry = try mir.newBlock();
    var test_blk_2164: BlockId = entry;
    _ = try mir.compileExpr(&store, expr_id, &test_blk_2164, std.AutoHashMap(u32, Reg).init(allocator));
    mir.blocks.items[entry].terminator = .{ .ret = 0 };

    var globals = std.AutoHashMap(u32, i64).init(allocator);
    defer globals.deinit();
    const result = try mir.execute(&globals);
    try std.testing.expectEqual(7, result);
}

test "mir — if/else" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    // if(1, 10, 20)
    const expr_id = try store.binop("if", try store.int(1), try store.binop(",", try store.int(10), try store.int(20)));
    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const entry = try mir.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(allocator);
    defer locals.deinit();
    var test_blk_2186: BlockId = entry;
    _ = try mir.compileExpr(&store, expr_id, &test_blk_2186, locals);

    var globals = std.AutoHashMap(u32, i64).init(allocator);
    defer globals.deinit();
    const result = try mir.execute(&globals);
    try std.testing.expectEqual(10, result);
}

test "mir — while loop" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    // while(x < 5, let x = x + 1) with x=0
    const x_sym = try store.interner.intern("x");
    _ = x_sym;
    const x_id = try store.sym("x");
    const cond = try store.binop("<", x_id, try store.int(5));
    const inc = try store.binop("+", x_id, try store.int(1));
    const body = try store.bind("x", inc, try store.int(0)); // dummy body expr
    const while_expr = try store.binop("while", cond, body);

    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const entry = try mir.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(allocator);
    defer locals.deinit();
    // let x = 0
    const x_init = try store.bind("x", try store.int(0), while_expr);
    var test_blk_2216: BlockId = entry;
    _ = try mir.compileExpr(&store, x_init, &test_blk_2216, locals);

    var globals = std.AutoHashMap(u32, i64).init(allocator);
    defer globals.deinit();
    const result = try mir.execute(&globals);
    try std.testing.expectEqual(0, result); // while retourne toujours 0
}

test "mir — break in while" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    // while(1, break(42))
    const cond = try store.int(1);
    const break_val = try store.int(42);
    const break_expr = try store.binop("break", break_val);
    const while_expr = try store.binop("while", cond, break_expr);

    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const entry = try mir.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(allocator);
    defer locals.deinit();
    var test_blk_2241: BlockId = entry;
    _ = try mir.compileExpr(&store, while_expr, &test_blk_2241, locals);

    var globals = std.AutoHashMap(u32, i64).init(allocator);
    defer globals.deinit();
    const result = try mir.execute(&globals);
    try std.testing.expectEqual(42, result);
}

test "mir — if with break in while" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    // while(x < 5, if(x = 3, break(x), let x = x + 1))
    const x_sym = try store.interner.intern("x");
    _ = x_sym;
    const x_id = try store.sym("x");
    const cond = try store.binop("<", x_id, try store.int(5));
    const eq_cond = try store.binop("=", x_id, try store.int(3));
    const break_x = try store.binop("break", x_id);
    const inc = try store.binop("+", x_id, try store.int(1));
    const inc_bind = try store.bind("x", inc, try store.int(0));
    const if_expr = try store.binop("if", eq_cond, try store.binop(",", break_x, inc_bind));
    const while_expr = try store.binop("while", cond, if_expr);

    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const entry = try mir.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(allocator);
    defer locals.deinit();

    // let x = 0 in while(...)
    const full_expr = try store.bind("x", try store.int(0), while_expr);
    var test_blk_2275: BlockId = entry;
    _ = try mir.compileExpr(&store, full_expr, &test_blk_2275, locals);

    var globals = std.AutoHashMap(u32, i64).init(allocator);
    defer globals.deinit();
    const result = try mir.execute(&globals);
    try std.testing.expectEqual(3, result); // break(x) quand x=3
}

test "mir — named lambda attaches its declared typed signature" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x_sym = try store.interner.intern("x");
    const x_id = try store.symId(x_sym);
    const int_type = try store.sym("Int");
    try store.setFunctionSignature("identity", &.{.{
        .name = x_sym,
        .quantity = .one,
        .ty = int_type,
    }}, null);

    const lambda = try store.lambda(&.{"x"}, x_id);
    const call = try store.call("identity", &.{try store.int(7)});
    const expression = try store.bind("identity", lambda, call);

    var mir = MirFunction.initWithStore(allocator, &store);
    defer mir.deinit();
    const entry = try mir.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(allocator);
    defer locals.deinit();
    var current = entry;
    _ = try mir.compileExpr(&store, expression, &current, locals);

    const identity_sym = store.interner.lookup("identity").?;
    const definition = mir.fn_defs.get(identity_sym) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(SignatureBindingStatus.attached, definition.signature.status);
    const metadata = definition.fn_mir.valueMetadata(definition.param_regs[0]) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(int_type, metadata.logical_type.dependent_expr);
    try std.testing.expectEqual(expr_mod.Quantity.one, metadata.quantity);
}

test "mir — user function definition and call" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    // Définir (def add [a b] (+ a b))
    // En syntaxe interne : (let add (lambda a (lambda b (+ a b))) (add 5 3))
    const a_sym = try store.interner.intern("a");
    const b_sym = try store.interner.intern("b");
    const a_id = try store.symId(a_sym);
    const b_id = try store.symId(b_sym);
    const plus = try store.binop("+", a_id, b_id);
    const lambda_b = try store.lambda(&.{"b"}, plus);
    const lambda_a = try store.lambda(&.{"a"}, lambda_b);
    const add_sym = try store.interner.intern("add");
    _ = add_sym;
    const call = try store.call("add", &.{ try store.int(5), try store.int(3) });
    const let_expr = try store.bind("add", lambda_a, call);

    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const entry = try mir.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(allocator);
    defer locals.deinit();
    var test_blk_2308: BlockId = entry;
    _ = try mir.compileExpr(&store, let_expr, &test_blk_2308, locals);
    // On doit s'assurer que le dernier bloc a un ret
    // On peut ajouter un ret du dernier résultat
    // Pour simplifier, on va modifier compileExpr pour qu'il ajoute un ret automatiquement.

    var globals = std.AutoHashMap(u32, i64).init(allocator);
    defer globals.deinit();
    const result = try mir.execute(&globals);
    try std.testing.expectEqual(8, result);
}

test "unlowering — reconstruction d'une opération binaire" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    // Construction d'un nœud abaissement: (+ 10 20)
    const lhs = try store.int(10);
    const rhs = try store.int(20);
    const expr_id = try store.binop("+", lhs, rhs);

    // Unlowering
    const unlowered = try expr_mod.unlower(&store, expr_id);
    switch (unlowered) {
        .binary_op => |bin| {
            const op_name = store.interner.resolve(bin.op);
            try std.testing.expectEqualStrings("+", op_name);

            const lhs_kind = try expr_mod.unlower(&store, bin.lhs);
            const rhs_kind = try expr_mod.unlower(&store, bin.rhs);
            try std.testing.expectEqual(i64(10), lhs_kind.literal);
            try std.testing.expectEqual(i64(20), rhs_kind.literal);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "unlowering — lambda simple : (lambda x (x))" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    // (lambda x (x))
    const x_sym = try store.interner.intern("x");
    const body = try store.sym(x_sym);
    const lam = try store.lambda(&.{"x"}, body);

    const u = try expr_mod.unlower(&store, lam);
    switch (u) {
        .function => |f| {
            try std.testing.expectEqual(x_sym, f.param);
            try std.testing.expectEqual(body, f.body);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "unlowering — variable nue : (sym x)" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x_sym = try store.interner.intern("x");
    const x_id = try store.sym(x_sym);

    const u = try expr_mod.unlower(&store, x_id);
    switch (u) {
        .variable => |name| try std.testing.expectEqual(x_sym, name),
        else => return error.TestUnexpectedResult,
    }
}

test "unlowering — call générique : (f 1 2)" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const f = try store.sym("f");
    const a1 = try store.int(1);
    const a2 = try store.int(2);
    const call_id = try store.apply(f, &.{ a1, a2 });

    const u = try expr_mod.unlower(&store, call_id);
    switch (u) {
        .call => |c| {
            try std.testing.expectEqual(f, c.func);
            try std.testing.expectEqual(@as(usize, 2), c.args.len);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "unlowering — relation passthrough" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const a = try store.int(1);
    const b = try store.int(2);
    const rel = try store.relation("Eq", &.{a}, &.{b});

    const u = try expr_mod.unlower(&store, rel);
    switch (u) {
        .raw_primitive => |t| try std.testing.expectEqual(.relation, t),
        else => return error.TestUnexpectedResult,
    }
}

test "unlowering — conditional : (if c 1 2)" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const c = try store.sym("c");
    const t = try store.int(1);
    const e = try store.int(2);
    const if_op = try store.sym("if");
    const apply_id = try store.apply(if_op, &.{ c, t, e });

    const u = try expr_mod.unlower(&store, apply_id);
    switch (u) {
        .conditional => |k| {
            try std.testing.expectEqual(c, k.cond);
            try std.testing.expectEqual(t, k.then_branch);
            try std.testing.expectEqual(e, k.else_branch);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "unlowering — tuple : (tuple 1 2 3)" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const tup = try store.sym("tuple");
    const a1 = try store.int(1);
    const a2 = try store.int(2);
    const a3 = try store.int(3);
    const id = try store.apply(tup, &.{ a1, a2, a3 });

    const u = try expr_mod.unlower(&store, id);
    switch (u) {
        .tuple_lit => |elems| {
            try std.testing.expectEqual(@as(usize, 3), elems.len);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "unlowering — block : (block 1 2)" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const blk = try store.sym("block");
    const a1 = try store.int(1);
    const a2 = try store.int(2);
    const id = try store.apply(blk, &.{ a1, a2 });

    const u = try expr_mod.unlower(&store, id);
    switch (u) {
        .block_expr => |elems| try std.testing.expectEqual(@as(usize, 2), elems.len),
        else => return error.TestUnexpectedResult,
    }
}

test "unlowering — seq : (seq 1 2)" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const sq = try store.sym("seq");
    const a1 = try store.int(1);
    const a2 = try store.int(2);
    const id = try store.apply(sq, &.{ a1, a2 });

    const u = try expr_mod.unlower(&store, id);
    switch (u) {
        .seq_expr => |elems| try std.testing.expectEqual(@as(usize, 2), elems.len),
        else => return error.TestUnexpectedResult,
    }
}

test "mir — lowering et unlowering d'un lambda avec binding" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    // (bind x 5 (+ x 2))
    const x_sym = try store.interner.intern("x");
    const val_id = try store.int(5);
    const body_id = try store.binop("+", try store.sym(x_sym), try store.int(2));
    const bind_id = try store.bind(x_sym, val_id, body_id);

    var mir = MirFunction.init(allocator);
    defer mir.deinit();

    const entry = try mir.newBlock();
    var locals = std.AutoHashMap(u32, Reg).init(allocator);
    defer locals.deinit();

    var test_blk_2510: BlockId = entry;
    const res_reg = try mir.compileExpr(&store, bind_id, &test_blk_2510, locals);
    mir.blocks.items[entry].terminator = .{ .ret = res_reg };

    var globals = std.AutoHashMap(u32, i64).init(allocator);
    defer globals.deinit();

    const result = try mir.execute(&globals);
    try std.testing.expectEqual(@as(i64, 7), result);
}
