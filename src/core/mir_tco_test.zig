const std = @import("std");
const mir = @import("mir");
const MirFunction = mir.MirFunction;
const Reg = mir.Reg;
const Sym = @import("expr").Sym;

fn buildTailCallerFn(alloc: std.mem.Allocator, target_sym: u32) !MirFunction {
    var mf = MirFunction.init(alloc);
    mf.next_value = 1;
    _ = try mf.newBlock();
    const call_r = mf.newReg();
    const args = try alloc.alloc(Reg, 1);
    args[0] = 0;
    try mf.blocks.items[0].instrs.append(alloc, .{
        .call_user = .{ .dest = call_r, .name = target_sym, .args = args },
    });
    mf.blocks.items[0].terminator = .{ .ret = call_r };
    return mf;
}

fn registerTailFn(mf: *MirFunction, alloc: std.mem.Allocator, sym: u32, target_sym: u32) !void {
    const fn_mir = try buildTailCallerFn(alloc, target_sym);
    const param_regs = try alloc.alloc(Reg, 1);
    param_regs[0] = 0;
    // Invariant fuseTailSCCs : param_names.len == param_regs.len.
    // Sym = u32 (expr.Id), 0 = placeholder inutilise par la fusion.
    const param_names = try alloc.alloc(Sym, 1);
    param_names[0] = 0;
    try mf.fnDefsMut().put(sym, .{
        .fn_mir = fn_mir,
        .param_names = param_names,
        .param_regs = param_regs,
    });
}

fn buildParityFn(alloc: std.mem.Allocator, other_sym: u32, base_value: i64) !MirFunction {
    var mf = MirFunction.init(alloc);
    const b0 = try mf.newBlock();
    const b_then = try mf.newBlock();
    const b_else = try mf.newBlock();
    mf.next_value = 1;
    const zero_r = mf.newReg();
    const cmp_r = mf.newReg();
    const then_r = mf.newReg();
    const one_r = mf.newReg();
    const nm1_r = mf.newReg();
    const call_r = mf.newReg();
    try mf.blocks.items[b0].instrs.append(alloc, .{ .const_int = .{ .dest = zero_r, .value = 0 } });
    try mf.blocks.items[b0].instrs.append(alloc, .{ .cmp_eq = .{ .dest = cmp_r, .lhs = 0, .rhs = zero_r } });
    mf.blocks.items[b0].terminator = .{ .branch = .{ .cond = cmp_r, .then_block = b_then, .else_block = b_else } };
    try mf.blocks.items[b_then].instrs.append(alloc, .{ .const_int = .{ .dest = then_r, .value = base_value } });
    mf.blocks.items[b_then].terminator = .{ .ret = then_r };
    try mf.blocks.items[b_else].instrs.append(alloc, .{ .const_int = .{ .dest = one_r, .value = 1 } });
    try mf.blocks.items[b_else].instrs.append(alloc, .{ .sub = .{ .dest = nm1_r, .lhs = 0, .rhs = one_r } });
    const args = try alloc.alloc(Reg, 1);
    args[0] = nm1_r;
    try mf.blocks.items[b_else].instrs.append(alloc, .{ .call_user = .{ .dest = call_r, .name = other_sym, .args = args } });
    mf.blocks.items[b_else].terminator = .{ .ret = call_r };
    return mf;
}

fn registerParityFn(mf: *MirFunction, alloc: std.mem.Allocator, sym: u32, other: u32, base: i64) !void {
    const fn_mir = try buildParityFn(alloc, other, base);
    const param_regs = try alloc.alloc(Reg, 1);
    param_regs[0] = 0;
    // Invariant fuseTailSCCs : param_names.len == param_regs.len.
    // Sym = u32 (expr.Id), 0 = placeholder inutilise par la fusion.
    const param_names = try alloc.alloc(Sym, 1);
    param_names[0] = 0;
    try mf.fnDefsMut().put(sym, .{ .fn_mir = fn_mir, .param_names = param_names, .param_regs = param_regs });
}

fn registerTailFnEdges(mf: *MirFunction, alloc: std.mem.Allocator, sym: u32, targets: []const u32) !void {
    var fn_mir = MirFunction.init(alloc);
    fn_mir.next_value = 1;
    for (targets) |target| {
        const block = try fn_mir.newBlock();
        const call_result = fn_mir.newReg();
        const args = try alloc.alloc(Reg, 1);
        args[0] = 0;
        try fn_mir.blocks.items[block].instrs.append(alloc, .{
            .call_user = .{ .dest = call_result, .name = target, .args = args },
        });
        fn_mir.blocks.items[block].terminator = .{ .ret = call_result };
    }
    const param_regs = try alloc.dupe(Reg, &.{0});
    const param_names = try alloc.dupe(Sym, &.{0});
    try mf.fnDefsMut().put(sym, .{
        .fn_mir = fn_mir,
        .param_names = param_names,
        .param_regs = param_regs,
    });
}

test "tco_mutual — findTailSCCs regroupe {even, odd}" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mf = MirFunction.init(a);
    try registerTailFn(&mf, a, 0, 1);
    try registerTailFn(&mf, a, 1, 0);
    const sccs = try mf.findTailSCCs(a);
    defer { for (sccs) |scc| a.free(scc); a.free(sccs); }
    try std.testing.expectEqual(@as(usize, 1), sccs.len);
    try std.testing.expectEqual(@as(usize, 2), sccs[0].len);
    var saw_0 = false; var saw_1 = false;
    for (sccs[0]) |s| { if (s == 0) saw_0 = true; if (s == 1) saw_1 = true; }
    try std.testing.expect(saw_0 and saw_1);
}

test "tco_mutual — sparse SCC matches Floyd-Warshall on generated graphs" {
    const n = 16;
    var seed: u64 = 0x9e3779b97f4a7c15;
    for (0..12) |case_index| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var graph: [n][n]bool = undefined;
        for (0..n) |i| for (0..n) |j| {
            seed = seed *% 6364136223846793005 +% 1442695040888963407;
            graph[i][j] = i != j and (seed >> 61) < (case_index % 7 + 1);
        };
        // Guarantee a non-trivial SCC in every generated case.
        graph[0][1] = true;
        graph[1][2] = true;
        graph[2][0] = true;

        var mf = MirFunction.init(a);
        for (0..n) |i| {
            var targets: std.ArrayListUnmanaged(u32) = .{};
            defer targets.deinit(a);
            for (0..n) |j| if (graph[i][j]) {
                try targets.append(a, @as(u32, 100) + @as(u32, @intCast(j)));
            };
            try registerTailFnEdges(&mf, a, @as(u32, 100) + @as(u32, @intCast(i)), targets.items);
        }

        // Test-only dense oracle retained independently of the production
        // implementation. The fixture graph excludes self edges by policy.
        var reach = graph;
        for (0..n) |k| for (0..n) |i| {
            if (!reach[i][k]) continue;
            for (0..n) |j| if (reach[k][j]) {
                reach[i][j] = true;
            };
        };
        var assigned = [_]bool{false} ** n;
        var expected_count: usize = 0;
        const actual = try mf.findTailSCCs(a);
        defer { for (actual) |component| a.free(component); a.free(actual); }
        for (0..n) |i| {
            if (assigned[i]) continue;
            var members: [n]u32 = undefined;
            var count: usize = 0;
            for (0..n) |j| {
                if (reach[i][j] and reach[j][i]) {
                    members[count] = @as(u32, 100) + @as(u32, @intCast(j));
                    count += 1;
                    assigned[j] = true;
                }
            }
            if (count >= 2) {
                try std.testing.expect(expected_count < actual.len);
                try std.testing.expectEqualSlices(u32, members[0..count], actual[expected_count]);
                expected_count += 1;
            }
        }
        try std.testing.expectEqual(expected_count, actual.len);
    }
}

test "tco_mutual — sparse SCC discovery is stable and groups disjoint cycles" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mf = MirFunction.init(a);

    // Deliberately insert symbols out of order: output must be deterministic.
    try registerTailFnEdges(&mf, a, 22, &.{ 20, 20 });
    try registerTailFn(&mf, a, 11, 10);
    try registerTailFn(&mf, a, 20, 21);
    try registerTailFn(&mf, a, 10, 11);
    try registerTailFn(&mf, a, 21, 22);
    try registerTailFn(&mf, a, 30, 99); // Unknown target is ignored.

    const first = try mf.findTailSCCs(a);
    defer { for (first) |members| a.free(members); a.free(first); }
    const second = try mf.findTailSCCs(a);
    defer { for (second) |members| a.free(members); a.free(second); }

    try std.testing.expectEqual(@as(usize, 2), first.len);
    try std.testing.expectEqualSlices(u32, &.{ 10, 11 }, first[0]);
    try std.testing.expectEqualSlices(u32, &.{ 20, 21, 22 }, first[1]);
    try std.testing.expectEqual(first.len, second.len);
    for (first, 0..) |members, i| try std.testing.expectEqualSlices(u32, members, second[i]);
}

test "tco_mutual — iterative sparse SCC handles a deep acyclic graph" {
    const n = 1024;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mf = MirFunction.init(a);
    for (0..n) |i| {
        if (i + 1 < n) {
            try registerTailFn(&mf, a, @as(u32, @intCast(i)), @as(u32, @intCast(i + 1)));
        } else {
            try registerTailFnEdges(&mf, a, @as(u32, @intCast(i)), &.{});
        }
    }
    const sccs = try mf.findTailSCCs(a);
    defer { for (sccs) |members| a.free(members); a.free(sccs); }
    try std.testing.expectEqual(@as(usize, 0), sccs.len);
}


test "tco_mutual — fuseTailSCCs produit un scc_sym unique" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mf = MirFunction.init(a);
    try registerTailFn(&mf, a, 0, 1);
    try registerTailFn(&mf, a, 1, 0);
    const infos = try mf.fuseTailSCCs(a);
    defer { for (infos) |info| a.free(info.members); a.free(infos); }
    try std.testing.expectEqual(@as(usize, 1), infos.len);
    try std.testing.expectEqual(@as(usize, 2), infos[0].members.len);
    try std.testing.expect(infos[0].scc_sym != 0 and infos[0].scc_sym != 1);
}

test "tco_mutual — execute identique avant/après fusion" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mf = MirFunction.init(a);
    try registerParityFn(&mf, a, 0, 1, 1);
    try registerParityFn(&mf, a, 1, 0, 0);
    const entry = try mf.newBlock();
    const ten_r = mf.newReg();
    const res_r = mf.newReg();
    try mf.blocks.items[entry].instrs.append(a, .{ .const_int = .{ .dest = ten_r, .value = 10 } });
    const args = try a.alloc(Reg, 1);
    args[0] = ten_r;
    try mf.blocks.items[entry].instrs.append(a, .{ .call_user = .{ .dest = res_r, .name = 0, .args = args } });
    mf.blocks.items[entry].terminator = .{ .ret = res_r };
    var g1 = std.AutoHashMap(u32, i64).init(a);
    defer g1.deinit();
    const before = try mf.execute(&g1);
    std.debug.print("\n[TCO] before fusion: even(10) = {d}\n", .{before});
    try std.testing.expectEqual(@as(i64, 1), before);
    const infos = try mf.fuseTailSCCs(a);
    defer { for (infos) |i| a.free(i.members); a.free(infos); }
    try std.testing.expectEqual(@as(usize, 1), infos.len);
    var g2 = std.AutoHashMap(u32, i64).init(a);
    defer g2.deinit();
    const after = try mf.execute(&g2);
    std.debug.print("[TCO] after  fusion: even(10) = {d}\n", .{after});
    try std.testing.expectEqual(before, after);
}


// ─── Factorial (auto-récursion, non-tail) ────────────────────────────
fn registerFactorialFn(mf: *MirFunction, alloc: std.mem.Allocator, sym: u32) !void {
    var f = MirFunction.init(alloc);
    const b0 = try f.newBlock();
    const b_then = try f.newBlock();
    const b_else = try f.newBlock();
    f.next_value = 1; // reg 0 = n
    const zero_r = f.newReg();
    const cmp_r = f.newReg();
    try f.blocks.items[b0].instrs.append(alloc, .{ .const_int = .{ .dest = zero_r, .value = 0 } });
    try f.blocks.items[b0].instrs.append(alloc, .{ .cmp_eq = .{ .dest = cmp_r, .lhs = 0, .rhs = zero_r } });
    f.blocks.items[b0].terminator = .{ .branch = .{ .cond = cmp_r, .then_block = b_then, .else_block = b_else } };

    const one_then = f.newReg();
    try f.blocks.items[b_then].instrs.append(alloc, .{ .const_int = .{ .dest = one_then, .value = 1 } });
    f.blocks.items[b_then].terminator = .{ .ret = one_then };

    const one_else = f.newReg();
    const nm1_r = f.newReg();
    const call_r = f.newReg();
    const mul_r = f.newReg();
    try f.blocks.items[b_else].instrs.append(alloc, .{ .const_int = .{ .dest = one_else, .value = 1 } });
    try f.blocks.items[b_else].instrs.append(alloc, .{ .sub = .{ .dest = nm1_r, .lhs = 0, .rhs = one_else } });
    const args = try alloc.alloc(Reg, 1);
    args[0] = nm1_r;
    try f.blocks.items[b_else].instrs.append(alloc, .{ .call_user = .{ .dest = call_r, .name = sym, .args = args } });
    try f.blocks.items[b_else].instrs.append(alloc, .{ .mul = .{ .dest = mul_r, .lhs = 0, .rhs = call_r } });
    f.blocks.items[b_else].terminator = .{ .ret = mul_r };

    const param_regs = try alloc.alloc(Reg, 1);
    param_regs[0] = 0;
    const param_names = try alloc.alloc(Sym, 1);
    param_names[0] = 0;
    try mf.fnDefsMut().put(sym, .{ .fn_mir = f, .param_names = param_names, .param_regs = param_regs });
}

test "recursion — fac(5) = 120 via executeLegacy" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mf = MirFunction.init(a);
    try registerFactorialFn(&mf, a, 0);
    const entry = try mf.newBlock();
    const five_r = mf.newReg();
    const result_r = mf.newReg();
    try mf.blocks.items[entry].instrs.append(a, .{ .const_int = .{ .dest = five_r, .value = 5 } });
    const args = try a.alloc(Reg, 1);
    args[0] = five_r;
    try mf.blocks.items[entry].instrs.append(a, .{ .call_user = .{ .dest = result_r, .name = 0, .args = args } });
    mf.blocks.items[entry].terminator = .{ .ret = result_r };
    var g = std.AutoHashMap(u32, i64).init(a);
    defer g.deinit();
    const result = try mf.execute(&g);
    std.debug.print("[FAC] fac(5) = {d}\n", .{result});
    try std.testing.expectEqual(@as(i64, 120), result);
}

// --- SCC fusion gate tests (2026-11-13) ---

test "sccFusionEnabledFromEnv - default off when env absent" {
    try std.testing.expectEqual(false, mir.sccFusionEnabledFromEnv(null));
}

test "sccFusionEnabledFromEnv - off for empty string" {
    try std.testing.expectEqual(false, mir.sccFusionEnabledFromEnv(""));
}

test "sccFusionEnabledFromEnv - off for literal zero" {
    try std.testing.expectEqual(false, mir.sccFusionEnabledFromEnv("0"));
}

test "sccFusionEnabledFromEnv - on for 1" {
    try std.testing.expectEqual(true, mir.sccFusionEnabledFromEnv("1"));
}

test "sccFusionEnabledFromEnv - on for any non-zero" {
    try std.testing.expectEqual(true, mir.sccFusionEnabledFromEnv("yes"));
    try std.testing.expectEqual(true, mir.sccFusionEnabledFromEnv("true"));
    try std.testing.expectEqual(true, mir.sccFusionEnabledFromEnv("2"));
}

// --- RECUR-CHECK: discriminate real recursion from accidental cmp(undef==0) ---
// even(3) and odd(10) must return 0. If the test returned 1, it would
// mean the recursion never runs (cmp of undefined==0 fires true and
// returns the base case immediately). This catches regressions of
// 464a344 (deep-copy in cloneFunction) that would silently reintroduce
// undefined-param reads.
test "tco_mutual - even(3) = 0 and odd(10) = 0 prove real recursion" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mf = MirFunction.init(a);
    try registerParityFn(&mf, a, 0, 1, 1); // even
    try registerParityFn(&mf, a, 1, 0, 0); // odd

    // even(3) = 0
    {
        const entry = try mf.newBlock();
        const three_r = mf.newReg();
        const res_r = mf.newReg();
        try mf.blocks.items[entry].instrs.append(a, .{ .const_int = .{ .dest = three_r, .value = 3 } });
        const args = try a.alloc(Reg, 1);
        args[0] = three_r;
        try mf.blocks.items[entry].instrs.append(a, .{ .call_user = .{ .dest = res_r, .name = 0, .args = args } });
        mf.blocks.items[entry].terminator = .{ .ret = res_r };
        var g = std.AutoHashMap(u32, i64).init(a);
        defer g.deinit();
        try std.testing.expectEqual(@as(i64, 0), try mf.execute(&g));
    }

    // odd(10) = 0
    {
        const entry = try mf.newBlock();
        const ten_r = mf.newReg();
        const res_r = mf.newReg();
        try mf.blocks.items[entry].instrs.append(a, .{ .const_int = .{ .dest = ten_r, .value = 10 } });
        const args = try a.alloc(Reg, 1);
        args[0] = ten_r;
        try mf.blocks.items[entry].instrs.append(a, .{ .call_user = .{ .dest = res_r, .name = 1, .args = args } });
        mf.blocks.items[entry].terminator = .{ .ret = res_r };
        var g = std.AutoHashMap(u32, i64).init(a);
        defer g.deinit();
        try std.testing.expectEqual(@as(i64, 0), try mf.execute(&g));
    }
}

