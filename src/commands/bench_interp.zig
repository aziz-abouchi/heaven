//! bench-interp : evaluate une expression N fois avec M iterations
//! internes, mesure wall/cpu/energy/temp.
//!
//! Meme interface que bench-qbe / bench-wasm, mais l'evaluation se
//! fait in-process via heaven.eval (pas de binaire, pas de spawn).

const std = @import("std");
const heaven_expr = @import("heaven_expr");
const expr = @import("expr");
const platform = @import("platform");
const qbe_cmd = @import("qbe_cmd.zig");

fn isSkippable(line: []const u8) bool {
    const t = std.mem.trim(u8, line, " \t\r");
    if (t.len == 0) return true;
    if (t[0] == '#') return true;
    if (std.mem.startsWith(u8, t, ";;")) return true;
    if (std.mem.startsWith(u8, t, "--")) return true;
    if (std.mem.startsWith(u8, t, "//")) return true;
    return false;
}


/// Traite une instruction complète selon les conventions du chargeur QBE.
fn processBenchStmt(
    alloc: std.mem.Allocator,
    heaven: *heaven_expr.Heaven,
    stmt: []const u8,
    last_expr: *?[]u8,
) !void {
    const trimmed = std.mem.trim(u8, stmt, " \t\r");
    if (trimmed.len == 0) return;

    // `main = expression` désigne explicitement la cible.
    if (std.mem.indexOfScalar(u8, trimmed, '=')) |eq_idx| {
        const lhs = std.mem.trim(u8, trimmed[0..eq_idx], " \t");
        if (std.mem.eql(u8, lhs, "main")) {
            const rhs = std.mem.trim(u8, trimmed[eq_idx + 1 ..], " \t\r");
            if (rhs.len == 0) return;
            if (last_expr.*) |old| alloc.free(old);
            last_expr.* = try alloc.dupe(u8, rhs);
            return;
        }
    }

    if (qbe_cmd.isDefinition(trimmed)) {
        const msg = heaven.eval(trimmed) catch |e| {
            platform.debug.print(
                "[bench-interp] warn: definition ignoree ({s}): {s}\n",
                .{ @errorName(e), trimmed[0..@min(trimmed.len, 60)] },
            );
            return;
        };
        alloc.free(msg);

        // Comme QBE, `val x = expression` fournit aussi une cible implicite.
        if (std.mem.startsWith(u8, trimmed, "val ")) {
            if (std.mem.indexOfScalar(u8, trimmed[4..], '=')) |rel_eq| {
                const rhs = std.mem.trim(
                    u8,
                    trimmed[4 + rel_eq + 1 ..],
                    " \t\r",
                );
                if (rhs.len > 0) {
                    if (last_expr.*) |old| alloc.free(old);
                    last_expr.* = try alloc.dupe(u8, rhs);
                }
            }
        }
        return;
    }

    if (last_expr.*) |old| alloc.free(old);
    last_expr.* = try alloc.dupe(u8, trimmed);
}

fn cpuNsFrom(ru: anytype) ?u64 {
    // Une plateforme qui n'expose pas explicitement la disponibilité
    // ne doit pas transformer ses valeurs par défaut (souvent zéro)
    // en mesure CPU.
    if (comptime @hasField(@TypeOf(ru), "cpu_time_available")) {
        if (!ru.cpu_time_available) return null;
    } else {
        return null;
    }

    const u = @as(u64, @intCast(ru.utime.sec)) * std.time.ns_per_s
        + @as(u64, @intCast(ru.utime.usec)) * std.time.ns_per_us;
    const s = @as(u64, @intCast(ru.stime.sec)) * std.time.ns_per_s
        + @as(u64, @intCast(ru.stime.usec)) * std.time.ns_per_us;
    return u + s;
}

fn cpuDelta(start: ?u64, end: ?u64) ?u64 {
    const before = start orelse return null;
    const after = end orelse return null;
    if (after < before) return null;
    return after - before;
}

fn cpuDeltaNs(before: anytype, after: @TypeOf(before)) ?u64 {
    return cpuDelta(cpuNsFrom(before), cpuNsFrom(after));
}

fn energyDeltaUj(start: u64, end: u64) ?u64 {
    // Sans largeur de compteur connue, un recul ne permet pas de
    // distinguer un reset d'un wrap : ne pas inventer un delta.
    if (end < start) return null;
    return end - start;
}

test "bench energy metric distinguishes zero from invalid delta" {
    try std.testing.expectEqual(@as(?u64, 0), energyDeltaUj(42, 42));
    try std.testing.expectEqual(@as(?u64, 8), energyDeltaUj(42, 50));
    try std.testing.expectEqual(@as(?u64, null), energyDeltaUj(50, 42));
}

test "bench CPU metric remains unavailable when platform has no counter" {
    const Usage = struct {
        utime: struct { sec: i64 = 0, usec: i64 = 0 } = .{},
        stime: struct { sec: i64 = 0, usec: i64 = 0 } = .{},
        cpu_time_available: bool = false,
    };
    try std.testing.expectEqual(@as(?u64, null), cpuNsFrom(Usage{}));
    try std.testing.expectEqual(@as(?u64, null), cpuDeltaNs(Usage{}, Usage{}));
}

test "bench CPU metric preserves a measured zero delta" {
    const Usage = struct {
        utime: struct { sec: i64 = 0, usec: i64 = 0 } = .{},
        stime: struct { sec: i64 = 0, usec: i64 = 0 } = .{},
        cpu_time_available: bool = true,
    };
    try std.testing.expectEqual(@as(?u64, 0), cpuDeltaNs(Usage{}, Usage{}));
}

const BenchStats = struct {
    min_ns: u64,
    max_ns: u64,
    median_ns: u64,
    mean_ns: u64,
    iterations: u32,
};

fn computeStats(samples: []u64) BenchStats {
    std.mem.sort(u64, samples, {}, std.sort.asc(u64));
    var sum: u128 = 0;
    for (samples) |x| sum += x;
    const n: u64 = @intCast(samples.len);
    return .{
        .min_ns = samples[0],
        .max_ns = samples[samples.len - 1],
        .median_ns = if (samples.len % 2 == 0)
            samples[samples.len / 2 - 1] +
                (samples[samples.len / 2] - samples[samples.len / 2 - 1]) / 2
        else
            samples[samples.len / 2],
        .mean_ns = @intCast(sum / n),
        .iterations = @intCast(samples.len),
    };
}

fn printStats(kind: []const u8, label: []const u8, s: BenchStats) void {
    const ms = struct {
        fn f(ns: u64) f64 {
            return @as(f64, @floatFromInt(ns)) / 1_000_000.0;
        }
    }.f;
    platform.debug.print(
        "[BENCH-INTERP] {s} ({s}, {d} runs)\n" ++
            "  min    : {d:.3} ms\n" ++
            "  median : {d:.3} ms\n" ++
            "  mean   : {d:.3} ms\n" ++
            "  max    : {d:.3} ms\n",
        .{ label, kind, s.iterations, ms(s.min_ns), ms(s.median_ns), ms(s.mean_ns), ms(s.max_ns) },
    );
}


/// Charge les définitions et retourne l'expression cible du programme.
/// Utilise exactement le même chargeur que bench-interp.
pub fn loadBenchExpression(
    alloc: std.mem.Allocator,
    heaven: *heaven_expr.Heaven,
    src_path: []const u8,
) ![]u8 {
    const source = try std.fs.cwd().readFileAlloc(alloc, src_path, 16 * 1024 * 1024);
    defer alloc.free(source);

    var last_expr: ?[]u8 = null;
    defer if (last_expr) |owned_expr| alloc.free(owned_expr);

    var stmt_buf: std.ArrayListUnmanaged(u8) = .{};
    defer stmt_buf.deinit(alloc);

    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        if (isSkippable(line)) continue;

        const trimmed = std.mem.trim(u8, line, " \t\r");
        const indented = line.len > 0 and
            (line[0] == ' ' or line[0] == '\t');

        if (stmt_buf.items.len > 0 and !indented) {
            try processBenchStmt(alloc, heaven, stmt_buf.items, &last_expr);
            stmt_buf.clearRetainingCapacity();
        }

        if (stmt_buf.items.len > 0)
            try stmt_buf.append(alloc, ' ');
        try stmt_buf.appendSlice(alloc, trimmed);
    }

    if (stmt_buf.items.len > 0)
        try processBenchStmt(alloc, heaven, stmt_buf.items, &last_expr);

    const target = last_expr orelse return error.NoExpression;
    return try alloc.dupe(u8, target);
}

pub const BenchPhase = enum {
    native,
    parse,
    sexpr_parse,
    frontend,
    ast,
    format,
};

/// Mesure isolément parsing, évaluation d'un AST réutilisé ou sérialisation.
pub fn runBenchPhase(
    alloc: std.mem.Allocator,
    src_path: []const u8,
    iterations: u32,
    loop_count: u32,
    phase: BenchPhase,
) !void {
    const n: u32 = if (iterations == 0) 10 else iterations;
    const m: u32 = if (loop_count == 0) 1 else loop_count;
    const total = @as(u64, n) * @as(u64, m);

    const heaven = try heaven_expr.Heaven.init(alloc);
    defer heaven.deinit();

    const source_expr = try loadBenchExpression(alloc, heaven, src_path);
    defer alloc.free(source_expr);

    // AST de référence : construit hors de la zone mesurée.
    const ast_id = try heaven.parseExpression(source_expr);

    // Conversion native unique, hors mesure de bench-sexpr-parse.
    const sexpr_expr = try expr.nativeToSExpr(source_expr, alloc);
    defer alloc.free(sexpr_expr);

    // bench-format formate l'AST source, sans évaluer l'expression.

    // Warmup hors mesure.
    switch (phase) {
        .native => {
            const converted = try expr.nativeToSExpr(source_expr, alloc);
            alloc.free(converted);
        },
        .parse => {
            _ = try heaven.parseExpression(source_expr);
        },
        .sexpr_parse => {
            if (sexpr_expr.len > 0 and sexpr_expr[0] == '(')
                _ = try heaven.parseExpression(sexpr_expr);
        },
        .frontend => {
            const converted = try expr.nativeToSExpr(source_expr, alloc);
            defer alloc.free(converted);
            if (converted.len > 0 and converted[0] == '(')
                _ = try heaven.parseExpression(converted);
        },
        .ast => {
            heaven.engine.fuel = 1_000_000;
            _ = try heaven.engine.eval(ast_id);
        },
        .format => {
            const formatted = try expr.formatInfix(heaven.store, ast_id, alloc);
            alloc.free(formatted);
        },
    }

    const store_before = heaven.store.stats();
    const fuel_before = heaven.engine.fuel_spent_total;
    const reductions_before = heaven.engine.reductions;

    var wall_samples = try alloc.alloc(u64, n);
    defer alloc.free(wall_samples);

    // Détecter la disponibilité avant de réserver le tableau. Sur les
    // plateformes sans compteur CPU, ne pas allouer ni sonder à chaque run.
    const cpu_measurement_enabled = cpuNsFrom(platform.profiler.getResourceUsage()) != null;
    const cpu_samples: ?[]u64 = if (cpu_measurement_enabled)
        try alloc.alloc(u64, n)
    else
        null;
    defer if (cpu_samples) |samples| alloc.free(samples);
    var cpu_samples_available = cpu_measurement_enabled;

    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const cpu_before = if (cpu_measurement_enabled)
            cpuNsFrom(platform.profiler.getResourceUsage())
        else
            null;
        const t0 = std.time.nanoTimestamp();

        var k: u32 = 0;
        while (k < m) : (k += 1) {
            switch (phase) {
                .native => {
                    const converted = try expr.nativeToSExpr(source_expr, alloc);
                    alloc.free(converted);
                },
                .parse => {
                    _ = try heaven.parseExpression(source_expr);
                },
                .sexpr_parse => {
                    if (sexpr_expr.len > 0 and sexpr_expr[0] == '(')
                        _ = try heaven.parseExpression(sexpr_expr);
                },
                .frontend => {
                    const converted = try expr.nativeToSExpr(source_expr, alloc);
                    defer alloc.free(converted);
                    if (converted.len > 0 and converted[0] == '(')
                        _ = try heaven.parseExpression(converted);
                },
                .ast => {
                    heaven.engine.fuel = 1_000_000;
                    _ = try heaven.engine.eval(ast_id);
                },
                .format => {
                    const formatted = try expr.formatInfix(heaven.store, ast_id, alloc);
                    alloc.free(formatted);
                },
            }
        }

        const t1 = std.time.nanoTimestamp();
        const cpu_after = if (cpu_measurement_enabled)
            cpuNsFrom(platform.profiler.getResourceUsage())
        else
            null;

        wall_samples[i] = @intCast(t1 - t0);
        if (cpu_samples) |samples| {
            if (cpuDelta(cpu_before, cpu_after)) |cpu_ns| {
                samples[i] = cpu_ns;
            } else {
                samples[i] = 0;
                cpu_samples_available = false;
            }
        }
    }

    const store_after = heaven.store.stats();
    const fuel_used = heaven.engine.fuel_spent_total - fuel_before;
    const reductions_used = reductions_before - heaven.engine.reductions;

    const phase_name = @tagName(phase);
    const operation_name: []const u8 =
        if (phase == .format) "infix-formatter" else phase_name;

    platform.debug.print(
        "\n[BENCH-{s}] {s} : {d} runs x {d} iterations = {d} operations\n",
        .{ phase_name, src_path, n, m, total },
    );
    printStats("wall", operation_name, computeStats(wall_samples));
    if (cpu_samples_available) {
        if (cpu_samples) |samples| printStats("cpu", operation_name, computeStats(samples));
    } else {
        platform.debug.print("[BENCH-{s}] cpu : indisponible sur cette plateforme\n", .{phase_name});
    }

    platform.debug.print(
        "[BENCH-{s}] Engine : fuel {d} ({d:.2}/op), reductions {d} ({d:.2}/op)\n",
        .{
            phase_name,
            fuel_used,
            @as(f64, @floatFromInt(fuel_used)) / @as(f64, @floatFromInt(total)),
            reductions_used,
            @as(f64, @floatFromInt(reductions_used)) / @as(f64, @floatFromInt(total)),
        },
    );

    platform.debug.print(
        "[BENCH-{s}] Store : nodes +{d}, lits +{d}, pool +{d}, used +{d} bytes\n",
        .{
            phase_name,
            store_after.nodes_len - store_before.nodes_len,
            store_after.lits_len - store_before.lits_len,
            store_after.pool_len - store_before.pool_len,
            store_after.used_buffer_bytes - store_before.used_buffer_bytes,
        },
    );
}


/// Microbenchmark de Store.apply : arguments externes, arguments du pool,
/// et seuil entre snapshot sur pile et snapshot sur heap.
fn runStoreApplyCase(
    alloc: std.mem.Allocator,
    label: []const u8,
    arity: usize,
    alias_pool: bool,
    n: u32,
    m: u32,
) !void {
    var store = expr.Store.init(alloc);
    defer store.deinit();

    const func = try store.sym("bench_fn");
    var values: [9]expr.Id = undefined;
    for (&values, 0..) |*value, i| {
        value.* = try store.int(@intCast(i + 1));
    }

    const source = if (alias_pool)
        try store.apply(func, values[0..arity])
    else
        0;

    const samples = try alloc.alloc(u64, n);
    defer alloc.free(samples);

    for (samples) |*sample| {
        const t0 = std.time.nanoTimestamp();

        var k: u32 = 0;
        while (k < m) : (k += 1) {
            if (alias_pool) {
                // Relire la slice à chaque tour : apply peut réallouer pool.
                const args = store.applyArgs(store.get(source));
                _ = try store.apply(func, args);
            } else {
                _ = try store.apply(func, values[0..arity]);
            }
        }

        const t1 = std.time.nanoTimestamp();
        sample.* = @intCast(t1 - t0);
    }

    const stats = computeStats(samples);
    const divisor = @as(f64, @floatFromInt(m));

    platform.debug.print(
        "[BENCH-store-apply] {s}: {d} args, {s}, " ++
            "mean {d:.1} ns/op, median {d:.1} ns/op\n",
        .{
            label,
            arity,
            if (alias_pool) "pool-alias" else "slice-externe",
            @as(f64, @floatFromInt(stats.mean_ns)) / divisor,
            @as(f64, @floatFromInt(stats.median_ns)) / divisor,
        },
    );
}

pub fn runBenchStoreApply(
    alloc: std.mem.Allocator,
    iterations: u32,
    loop_count: u32,
) !void {
    const n = if (iterations == 0) 10 else iterations;
    const m = if (loop_count == 0) 1000 else loop_count;

    platform.debug.print(
        "\n[BENCH-store-apply] {d} runs x {d} operations par cas\n",
        .{ n, m },
    );

    var arity: usize = 0;
    while (arity <= 9) : (arity += 1) {
        try runStoreApplyCase(
            alloc,
            "arguments",
            arity,
            false,
            n,
            m,
        );
    }

    try runStoreApplyCase(
        alloc,
        "arguments",
        2,
        true,
        n,
        m,
    );
}

pub fn runBenchInterp(
    alloc: std.mem.Allocator,
    src_path: []const u8,
    iterations: u32,
    loop_count: u32,
) !void {
    const n: u32 = if (iterations == 0) 10 else iterations;
    const m: u32 = if (loop_count == 0) 1 else loop_count;

    const source = try std.fs.cwd().readFileAlloc(alloc, src_path, 16 * 1024 * 1024);
    defer alloc.free(source);

    var heaven = heaven_expr.Heaven.init(alloc) catch return error.HeavenInit;
    defer {
        heaven.deinit();
    }

    // 1. Chargement du programme : accumulation des blocs multilignes,
    // classification partagée avec QBE, puis sélection de la cible.
    var last_expr: ?[]u8 = null;
    defer if (last_expr) |owned_expr| alloc.free(owned_expr);

    var stmt_buf: std.ArrayListUnmanaged(u8) = .{};
    defer stmt_buf.deinit(alloc);

    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        if (isSkippable(line)) continue;

        const trimmed = std.mem.trim(u8, line, " \t\r");
        const indented = line.len > 0 and
            (line[0] == ' ' or line[0] == '\t');

        if (stmt_buf.items.len > 0 and !indented) {
            try processBenchStmt(alloc, heaven, stmt_buf.items, &last_expr);
            stmt_buf.clearRetainingCapacity();
        }

        if (stmt_buf.items.len > 0)
            try stmt_buf.append(alloc, ' ');
        try stmt_buf.appendSlice(alloc, trimmed);
    }

    if (stmt_buf.items.len > 0)
        try processBenchStmt(alloc, heaven, stmt_buf.items, &last_expr);

    const source_expr = last_expr orelse return error.NoExpression;

    // 2. Warmup (1 run)
    {
        const msg = try heaven.eval(source_expr);
        alloc.free(msg);
    }

    // 3. Mesure
    const store_before = heaven.store.stats();
    const fuel_before = heaven.engine.fuel_spent_total;
    const reductions_before = heaven.engine.reductions;

    var wall_samples = try alloc.alloc(u64, n);
    defer alloc.free(wall_samples);
    // Détecter la disponibilité avant de réserver le tableau. Sur les
    // plateformes sans compteur CPU, ne pas allouer ni sonder à chaque run.
    const cpu_measurement_enabled = cpuNsFrom(platform.profiler.getResourceUsage()) != null;
    const cpu_samples: ?[]u64 = if (cpu_measurement_enabled)
        try alloc.alloc(u64, n)
    else
        null;
    defer if (cpu_samples) |samples| alloc.free(samples);
    var cpu_samples_available = cpu_measurement_enabled;

    const energy_before = platform.profiler.readEnergyUj();
    const temp_start = platform.profiler.readTempMc(0);


    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const cpu_before = if (cpu_measurement_enabled)
            cpuNsFrom(platform.profiler.getResourceUsage())
        else
            null;
        const t0 = std.time.nanoTimestamp();
        var k: u32 = 0;
        while (k < m) : (k += 1) {
            const msg = try heaven.eval(source_expr);
            alloc.free(msg);

        }
        const t1 = std.time.nanoTimestamp();
        const cpu_after = if (cpu_measurement_enabled)
            cpuNsFrom(platform.profiler.getResourceUsage())
        else
            null;
        wall_samples[i] = @intCast(t1 - t0);
        if (cpu_samples) |samples| {
            if (cpuDelta(cpu_before, cpu_after)) |cpu_ns| {
                samples[i] = cpu_ns;
            } else {
                samples[i] = 0;
                cpu_samples_available = false;
            }
        }
    }

    const temp_end = platform.profiler.readTempMc(0);
    const fuel_consumed = heaven.engine.fuel_spent_total - fuel_before;
    const reductions_consumed = reductions_before - heaven.engine.reductions;

    // Le snapshot est en lecture seule : aucune allocation dans le Store.
    const store_after = heaven.store.stats();

    // 4. Rapport
    platform.debug.print(
        "[BENCH-INTERP] {s} : {d} runs x {d} iterations internes = {d} total\n",
        .{ src_path, n, m, @as(u64, n) * @as(u64, m) },
    );
    printStats("wall", src_path, computeStats(wall_samples));
    if (cpu_samples_available) {
        if (cpu_samples) |samples| printStats("cpu", src_path, computeStats(samples));
    } else {
        platform.debug.print("[BENCH-INTERP] cpu : indisponible sur cette plateforme\n", .{});
    }

    const total_evals = @as(u64, n) * @as(u64, m);
    platform.debug.print(
        "[BENCH-INTERP] Engine ({d} evaluations) :\n" ++
            "  fuel consommé      : {d} ({d:.1}/eval)\n" ++
            "  reductions         : {d} ({d:.1}/eval)\n",
        .{
            total_evals,
            fuel_consumed,
            @as(f64, @floatFromInt(fuel_consumed)) / @as(f64, @floatFromInt(total_evals)),
            reductions_consumed,
            @as(f64, @floatFromInt(reductions_consumed)) / @as(f64, @floatFromInt(total_evals)),
        },
    );

    const store_delta = struct {
        fn delta(after: usize, before: usize) usize {
            return if (after >= before) after - before else 0;
        }
    }.delta;

    platform.debug.print(
        "[BENCH-INTERP] Store delta ({d} evaluations) :\n" ++
            "  nodes : +{d} (final {d}/{d})\n" ++
            "  lits  : +{d} (final {d}/{d})\n" ++
            "  pool  : +{d} (final {d}/{d})\n" ++
            "  used  : +{d} bytes\n",
        .{
            @as(u64, n) * @as(u64, m),
            store_delta(store_after.nodes_len, store_before.nodes_len),
            store_after.nodes_len, store_after.nodes_capacity,
            store_delta(store_after.lits_len, store_before.lits_len),
            store_after.lits_len, store_after.lits_capacity,
            store_delta(store_after.pool_len, store_before.pool_len),
            store_after.pool_len, store_after.pool_capacity,
            store_delta(store_after.used_buffer_bytes, store_before.used_buffer_bytes),
        },
    );

    if (energy_before) |e0| {
        if (platform.profiler.readEnergyUj()) |e1| {
            if (energyDeltaUj(e0, e1)) |delta_uj| {
                const total_runs = @as(u64, n) * @as(u64, m);
                const per_run_uj: f64 = @as(f64, @floatFromInt(delta_uj)) / @as(f64, @floatFromInt(total_runs));
                platform.debug.print(
                    "[BENCH-INTERP] energy total : {d} uJ  ({d:.1} uJ/run)\n",
                    .{ delta_uj, per_run_uj },
                );
            } else {
                platform.debug.print("[BENCH-INTERP] energy : compteur réinitialisé ou delta invalide\n", .{});
            }
        } else {
            platform.debug.print("[BENCH-INTERP] energy : indisponible\n", .{});
        }
    } else {
        platform.debug.print("[BENCH-INTERP] energy : indisponible\n", .{});
    }
    if (temp_start) |start| {
        if (temp_end) |end| {
            platform.debug.print(
                "[BENCH-INTERP] temp debut : {d:.1} C, fin : {d:.1} C (delta {d:.1} C)\n",
                .{
                    @as(f64, @floatFromInt(start)) / 1000.0,
                    @as(f64, @floatFromInt(end)) / 1000.0,
                    @as(f64, @floatFromInt(end - start)) / 1000.0,
                },
            );
        } else {
            platform.debug.print("[BENCH-INTERP] temp : indisponible\n", .{});
        }
    } else {
        platform.debug.print("[BENCH-INTERP] temp : indisponible\n", .{});
    }
}
