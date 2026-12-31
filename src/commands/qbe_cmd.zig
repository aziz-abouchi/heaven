//! Commandes QBE : compile et bench.
//!
//! `compile-qbe <src.hvn> -o <bin>` : parse le fichier, compile la
//! DERNIERE expression non-vide en MIR puis QBE, produit un binaire
//! natif via qbe + cc.
//!
//! `bench-qbe <src.hvn> [N]` : compile une fois, execute le binaire
//! N fois, affiche les stats (wall, rss, cpu).

const std = @import("std");
const platform = @import("platform");
const builtin = @import("builtin");

/// Presence-only probe: borrow the POSIX environment without allocation;
/// on Windows, use the allocator-aware API which releases its temporary buffer.
fn hasEnvVarSafe(allocator: std.mem.Allocator, key: []const u8) bool {
    if (comptime builtin.os.tag == .freestanding or builtin.os.tag == .wasi) return false;
    if (comptime builtin.os.tag == .windows)
        return std.process.hasEnvVar(allocator, key) catch false;
    return std.posix.getenv(key) != null;
}
const expr = @import("expr");
const parse = @import("parse");
const heaven_expr = @import("heaven_expr");
const engine_expr = @import("engine_expr");
const mir = @import("mir");
const mir_qbe = @import("mir_qbe");
const mir_lower = @import("mir_lower");
const build_options = @import("build_options");

/// Closed set of target identifiers supported by the vendored QBE toolchain.
/// This validates the CLI boundary before parsing or compiling user source.
pub const QbeTarget = enum {
    amd64_sysv,
    amd64_apple,
    arm64,
    arm64_apple,
    rv64,

    pub const ParseError = error{UnknownQbeTarget};

    pub fn parse(raw: []const u8) ParseError!QbeTarget {
        inline for (@typeInfo(QbeTarget).@"enum".fields) |field| {
            if (std.mem.eql(u8, raw, field.name)) return @enumFromInt(field.value);
        }
        return error.UnknownQbeTarget;
    }

    pub fn qbeName(self: QbeTarget) []const u8 {
        return @tagName(self);
    }
};

const compileRoot = mir_lower.compileRoot;
const isSkippable = mir_lower.isSkippable;
/// Detecte une ligne de definition (fn, let, data, theorem) qui doit
/// etre evaluee pour peupler engine.fns / engine.macros / etc., plutot
/// que compilee directement en MIR.
/// Source unique de la regle "cette ligne est une definition" (partagee avec
/// wasm_cmd : deux copies avaient diverge, d'ou des gardes `==` perdues).
pub fn isDefinition(trimmed: []const u8) bool {
    if (std.mem.startsWith(u8, trimmed, "fn ")) return true;
    // `let x = v in body` est une EXPRESSION infix canonique (_style_infix.md),
    // pas une definition : sinon parseLastExpr ne trouve aucune expression
    // finale (error.NoExpression) et compile-qbe n'atteint jamais le MIR.
    if (std.mem.startsWith(u8, trimmed, "let "))
        return std.mem.indexOf(u8, trimmed, " in ") == null;
    if (std.mem.startsWith(u8, trimmed, "data ")) return true;
    if (std.mem.startsWith(u8, trimmed, "theorem ")) return true;
    if (std.mem.startsWith(u8, trimmed, "actor ")) return true;
    if (std.mem.startsWith(u8, trimmed, "import ")) return true;
    // Pattern `name args = body` (equations multi-clauses, y compris gardes `| cond == val = body`)
    // Chercher le premier `=` autonome (ni `==`, `<=`, `>=`, `!=`).
    var eq_idx_opt: ?usize = null;
    for (trimmed, 0..) |ch, idx| {
        if (ch != '=') continue;
        if (idx + 1 < trimmed.len and trimmed[idx + 1] == '=') continue;
        if (idx > 0 and (trimmed[idx - 1] == '=' or trimmed[idx - 1] == '<' or trimmed[idx - 1] == '>' or trimmed[idx - 1] == '!')) continue;
        eq_idx_opt = idx;
        break;
    }
    const eq_idx = eq_idx_opt orelse return false;
    // LHS ne doit pas commencer par une parenthese (sinon = expression).
    const lhs = std.mem.trimLeft(u8, trimmed[0..eq_idx], " \t");
    if (lhs.len == 0 or lhs[0] == '(') return false;
    return true;
}

/// G.28 : remplace les identifiants connus par leur string littérale.
/// Tokenize rhs, pour chaque token qui matche un name de str_consts,
/// remplace par la valeur (qui commence et finit par '"').
fn substituteStrings(
    alloc: std.mem.Allocator,
    input: []const u8,
    str_consts: *const std.StringHashMap([]const u8),
) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    var i: usize = 0;
    while (i < input.len) {
        const c = input[i];
        if (c == '"') {
            // Consommer la string littérale entière
            try out.append(alloc, c);
            i += 1;
            while (i < input.len) {
                try out.append(alloc, input[i]);
                if (input[i] == '"' and (i == 0 or input[i - 1] != '\\')) {
                    i += 1;
                    break;
                }
                i += 1;
            }
            continue;
        }
        if (std.ascii.isAlphanumeric(c) or c == '_') {
            const start = i;
            while (i < input.len and (std.ascii.isAlphanumeric(input[i]) or input[i] == '_')) i += 1;
            const word = input[start..i];
            if (str_consts.get(word)) |replacement| {
                try out.appendSlice(alloc, replacement);
            } else {
                try out.appendSlice(alloc, word);
            }
            continue;
        }
        try out.append(alloc, c);
        i += 1;
    }
    return out.toOwnedSlice(alloc);
}

fn processAccumulatedStmt(
    alloc: std.mem.Allocator,
    heaven: *heaven_expr.Heaven,
    parser: *parse.Parser,
    stmt: []const u8,
    last: *?expr.Id,
    str_consts: *std.StringHashMap([]const u8),
) !void {
    const trimmed = std.mem.trim(u8, stmt, " \t\r");
    if (trimmed.len == 0) return;

    if (std.mem.indexOfScalar(u8, trimmed, '=')) |eq_idx| {
        const lhs = std.mem.trim(u8, trimmed[0..eq_idx], " \t");
        if (std.mem.eql(u8, lhs, "main")) {
            const rhs = std.mem.trim(u8, trimmed[eq_idx + 1 ..], " \t\r");
            if (rhs.len == 0) return;
            const rhs_subst = try substituteStrings(alloc, rhs, str_consts);
            defer alloc.free(rhs_subst);
            const rhs_norm = try heaven.normalizeLetChain(rhs_subst);
            defer heaven.allocator.free(rhs_norm);
            const parsed = try parseRoot(heaven, parser, rhs_norm);
            last.* = try heaven.store.lowerRec(parsed);
            return;
        }
    }

    if (std.mem.indexOfScalar(u8, trimmed, '=')) |eq_idx| {
        const lhs0 = std.mem.trim(u8, trimmed[0..eq_idx], " \t");
        const rhs0 = std.mem.trim(u8, trimmed[eq_idx + 1 ..], " \t\r");
        if (lhs0.len > 0 and rhs0.len >= 2 and rhs0[0] == '"' and rhs0[rhs0.len - 1] == '"') {
            const gop = try str_consts.getOrPut(lhs0);
            if (!gop.found_existing) {
                gop.key_ptr.* = try alloc.dupe(u8, lhs0);
            } else {
                alloc.free(gop.value_ptr.*);
            }
            gop.value_ptr.* = try alloc.dupe(u8, rhs0);
            return;
        }
    }

    if (isDefinition(trimmed)) {
        const msg = try heaven.eval(trimmed);
        alloc.free(msg);
        if (std.mem.startsWith(u8, trimmed, "val ")) {
            if (std.mem.indexOfScalar(u8, trimmed[4..], '=')) |rel_eq| {
                const rhs = std.mem.trim(u8, trimmed[4 + rel_eq + 1 ..], " \t\r");
                if (rhs.len > 0) {
                    const rhs_subst = try substituteStrings(alloc, rhs, str_consts);
                    defer alloc.free(rhs_subst);
                    if (parser.parseSExpr(rhs_subst)) |parsed_val| {
                        last.* = heaven.store.lowerRec(parsed_val) catch last.*;
                    } else |_| {}
                }
            }
        }
        return;
    }

    const norm = try heaven.normalizeLetChain(trimmed);
    defer heaven.allocator.free(norm);
    const parsed = try parseRoot(heaven, parser, norm);
    last.* = try heaven.store.lowerRec(parsed);
}

/// Ne basculer vers le parseur infixe que si une application parenthesee ordinaire est
/// immediatement suivie d'un operateur. Les formes speciales restent au parseur S-expr.
fn rootHasInfixAfterParen(src: []const u8) bool {
    const trimmed = std.mem.trim(u8, src, " \t\r\n");
    if (trimmed.len == 0 or trimmed[0] != '(') return false;

    var depth: usize = 0;
    var in_string = false;
    var escaped = false;
    for (trimmed, 0..) |ch, i| {
        if (in_string) {
            if (escaped) {
                escaped = false;
            } else if (ch == '\\') {
                escaped = true;
            } else if (ch == '"') {
                in_string = false;
            }
            continue;
        }
        if (ch == '"') {
            in_string = true;
            continue;
        }
        if (ch == '(') {
            depth += 1;
        } else if (ch == ')') {
            if (depth == 0) return false;
            depth -= 1;
            if (depth == 0) {
                const inner = std.mem.trim(u8, trimmed[1..i], " \t\r\n");
                var head_end: usize = 0;
                while (head_end < inner.len and inner[head_end] != ' ' and inner[head_end] != '\t' and inner[head_end] != '(') : (head_end += 1) {}
                const head = inner[0..head_end];
                inline for (.{ "quote", "unquote", "perform", "handle", "letrec" }) |special| {
                    if (std.mem.eql(u8, head, special)) return false;
                }
                const trailing = std.mem.trimLeft(u8, trimmed[i + 1 ..], " \t\r\n");
                if (trailing.len == 0) return false;
                return std.mem.indexOfScalar(u8, "^*+-/<>=", trailing[0]) != null;
            }
        }
    }
    return false;
}

pub fn parseRoot(heaven: *heaven_expr.Heaven, parser: *parse.Parser, src: []const u8) !expr.Id {
    if (rootHasInfixAfterParen(src)) return heaven.parseExpression(src);
    // F1-mir (spec _lambda_parser_bug) : le vrai parseur d'abord —
    // parseSExpr re-parse curryfie ((lambda x x) 5) et perd le let-in en
    // position d'argument. Fallback parseSExpr : les acquis restent verts.
    if (heaven.parseExpression(src)) |id| {
        return id;
    } else |_| {}
    return parser.parseSExpr(src);
}

fn parseLastExpr(
    alloc: std.mem.Allocator,
    heaven: *heaven_expr.Heaven,
    source: []const u8,
) !expr.Id {
    var parser = parse.Parser.init(heaven.store, &heaven.engine, heaven.env, alloc);
    defer parser.deinit();

    var last: ?expr.Id = null;
    var str_consts = std.StringHashMap([]const u8).init(alloc);
    defer {
        var str_it = str_consts.iterator();
        while (str_it.next()) |entry| {
            alloc.free(entry.key_ptr.*);
            alloc.free(entry.value_ptr.*);
        }
        str_consts.deinit();
    }

    var stmt_buf: std.ArrayListUnmanaged(u8) = .{};
    defer stmt_buf.deinit(alloc);

    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        if (isSkippable(line)) continue;
        const trimmed = std.mem.trim(u8, line, " \t\r");
        const is_indented = line.len > 0 and (line[0] == ' ' or line[0] == '\t');

        if (stmt_buf.items.len > 0 and !is_indented) {
            try processAccumulatedStmt(alloc, heaven, &parser, stmt_buf.items, &last, &str_consts);
            stmt_buf.clearRetainingCapacity();
        }

        if (stmt_buf.items.len > 0) {
            try stmt_buf.append(alloc, ' ');
        }
        try stmt_buf.appendSlice(alloc, trimmed);
    }

    if (stmt_buf.items.len > 0) {
        try processAccumulatedStmt(alloc, heaven, &parser, stmt_buf.items, &last, &str_consts);
    }
    return last orelse error.NoExpression;
}

/// Compile `<src_path>` en binaire natif `<out_path>`.
pub fn runCompileQbe(
    alloc: std.mem.Allocator,
    src_path: []const u8,
    out_path: []const u8,
    target: ?[]const u8,
) !void {
    // Validate the closed target set before reading/parsing the source or invoking QBE.
    const parsed_target: ?QbeTarget = if (target) |raw| try QbeTarget.parse(raw) else null;

    // 1. Lire le source
    const source = try std.fs.cwd().readFileAlloc(alloc, src_path, 16 * 1024 * 1024);
    defer alloc.free(source);

    // 2. Init Heaven + parse
    var heaven = heaven_expr.Heaven.init(alloc) catch return error.HeavenInit;
    defer {
        heaven.deinit();
    }

    const body = try parseLastExpr(alloc, heaven, source);

    // 3. MIR
    platform.debug.print("[COMPILE-QBE] Main body id={d}, tag={s}\n", .{ body, @tagName(heaven.store.get(body).tag) });
    var mf = try compileRoot(alloc, heaven.store, &heaven.engine, body);
    defer mf.deinit();

    // 4. QBE IL
    const ssa = try mir_qbe.emitQbe(alloc, &mf);
    defer alloc.free(ssa);

    // 5. Ecrire dans un repertoire temporaire
    const qbe_path = build_options.qbe_path;
    std.fs.accessAbsolute(qbe_path, .{}) catch {
        platform.debug.print(
            "[COMPILE-QBE] QBE introuvable: {s}. Lance `bash build.sh`.\n",
            .{qbe_path},
        );
        return error.QbeNotFound;
    };

    var tmp_dir = try std.fs.cwd().makeOpenPath(".zig-qbe-tmp", .{});
    defer tmp_dir.close();

    try tmp_dir.writeFile(.{ .sub_path = "prog.ssa", .data = ssa });

    // 6. qbe -> prog.s (avec ou sans cible explicite)
    if (parsed_target) |t| {
        try runChild(alloc, &.{ qbe_path, "-t", t.qbeName(), "-o", "prog.s", "prog.ssa" }, tmp_dir);
    } else {
        try runChild(alloc, &.{ qbe_path, "-o", "prog.s", "prog.ssa" }, tmp_dir);
    }

    if (parsed_target) |t| {
        // Cross-compilation : on s'arrete a l'assembleur.
        // Un cross-cc (gcc-aarch64-linux-gnu, gcc-riscv64-linux-gnu, ...)
        // est necessaire pour produire le binaire final. Non gere ici.
        const asm_text = try tmp_dir.readFileAlloc(alloc, "prog.s", 32 * 1024 * 1024);
        defer alloc.free(asm_text);
        try std.fs.cwd().writeFile(.{ .sub_path = out_path, .data = asm_text });
        platform.debug.print(
            "[COMPILE-QBE] {s} -> {s} (asm pour target '{s}', pas de binaire)\n",
            .{ src_path, out_path, t.qbeName() },
        );
        return;
    }

    // 7. cc -> prog (natif seulement)
    if (hasEnvVarSafe(alloc, "HEAVEN_NO_LIBC")) {
        // Mode freestanding : stubs asm + pas de libc.
        const root = try std.fs.cwd().realpathAlloc(alloc, ".");
        defer alloc.free(root);
        const start_path = try std.fs.path.join(alloc, &.{ root, "src", "platform", "stubs", "start_amd64_linux.s" });
        defer alloc.free(start_path);
        const syscall_path = try std.fs.path.join(alloc, &.{ root, "src", "platform", "stubs", "syscall_amd64_linux.s" });
        defer alloc.free(syscall_path);
        try runChild(alloc, &.{
            "cc", "-nostdlib", "-nostartfiles", "-no-pie",
            "prog.s", start_path, syscall_path,
            "-o", "prog",
        }, tmp_dir);
    } else {
        try runChild(alloc, &.{ "cc", "-no-pie", "prog.s", "-o", "prog" }, tmp_dir);
    }

    // 8. Copier prog vers out_path, puis rendre executable
    const bin = try tmp_dir.readFileAlloc(alloc, "prog", 32 * 1024 * 1024);
    defer alloc.free(bin);
    try std.fs.cwd().writeFile(.{ .sub_path = out_path, .data = bin });
    // Le bit executable n'est pas conserve par writeFile.
    const out_file = try std.fs.cwd().openFile(out_path, .{});
    defer out_file.close();
    if (comptime @import("builtin").os.tag != .windows) {
        try out_file.chmod(0o755);
    }

    platform.debug.print("[COMPILE-QBE] {s} -> {s}\n", .{ src_path, out_path });
}

/// `run-mir <src.hvn>` : meme pipeline que compile-qbe (parse, derniere
/// expression, MIR) mais EXECUTE le MIR avec l'interpreteur de MIR (E1) au
/// lieu d'emettre QBE. Affiche la valeur comme le binaire genere (`%ld\n`).
pub fn runRunMir(alloc: std.mem.Allocator, src_path: []const u8) !void {
    const source = try std.fs.cwd().readFileAlloc(alloc, src_path, 16 * 1024 * 1024);
    defer alloc.free(source);
    var heaven = heaven_expr.Heaven.init(alloc) catch return error.HeavenInit;
    defer heaven.deinit();
    const body = try parseLastExpr(alloc, heaven, source);
    var mf = try compileRoot(alloc, heaven.store, &heaven.engine, body);
    defer mf.deinit();
    const v = mf.run(.{ .argv = &.{src_path} }) catch |e| {
        platform.debug.print("[RUN-MIR] erreur: {s}\n", .{@errorName(e)});
        return e;
    };
    var buf: [32]u8 = undefined;
    const out = try std.fmt.bufPrint(&buf, "{d}\n", .{v});
    try std.fs.File.stdout().writeAll(out);
}

/// `cost-run <src.hvn>` : execute par l'interpreteur MIR et rapporte le cout
/// abstrait (R0, docs/spec/_resources_analysis.md). Statut du resultat : `mesure`,
/// valable pour CETTE execution et ce modele de cout (src/core/mir/cost_model.zig).
pub fn runCostRun(alloc: std.mem.Allocator, src_path: []const u8) !void {
    const source = try std.fs.cwd().readFileAlloc(alloc, src_path, 16 * 1024 * 1024);
    defer alloc.free(source);
    var heaven = heaven_expr.Heaven.init(alloc) catch return error.HeavenInit;
    defer heaven.deinit();
    const body = try parseLastExpr(alloc, heaven, source);
    var mf = try compileRoot(alloc, heaven.store, &heaven.engine, body);
    defer mf.deinit();

    var stats = mir.mir_interp.cost_model.CostStats.init(alloc);
    defer stats.deinit();
    const v = mf.run(.{ .argv = &.{src_path}, .cost = &stats }) catch |e| {
        platform.debug.print("[COST-RUN] erreur: {s}\n", .{@errorName(e)});
        return e;
    };

    const Row = struct { name: []const u8, calls: u64, t: u64, a: u64 };
    var rows: std.ArrayListUnmanaged(Row) = .{};
    defer rows.deinit(alloc);
    if (stats.per_fn.get(&mf)) |s| try rows.append(alloc, .{ .name = "<racine>", .calls = s.calls, .t = s.t, .a = s.a });
    var it = mf.fn_defs.iterator();
    while (it.next()) |e| {
        if (stats.per_fn.get(&e.value_ptr.fn_mir)) |s| {
            try rows.append(alloc, .{ .name = heaven.store.interner.resolve(e.key_ptr.*), .calls = s.calls, .t = s.t, .a = s.a });
        }
    }
    std.mem.sort(Row, rows.items, {}, struct {
        fn lt(_: void, x: Row, y: Row) bool {
            if (x.t != y.t) return x.t > y.t;
            return std.mem.lessThan(u8, x.name, y.name);
        }
    }.lt);

    var out: std.ArrayListUnmanaged(u8) = .{};
    defer out.deinit(alloc);
    const w = out.writer(alloc);
    try w.print("valeur : {d}\n", .{v});
    try w.print("T (instructions MIR executees) : {d}\n", .{stats.total_t});
    try w.print("A (mots de 8 octets alloues, cumul) : {d}\n", .{stats.total_a});
    try w.print("D (profondeur de pile max, racine comprise) : {d}\n", .{stats.max_depth});
    if (stats.externs > 0)
        try w.print("extern_call : {d} (cout reel inconnu, compte 1 chacun)\n", .{stats.externs});
    try w.print("\n{s:<28} {s:>10} {s:>14} {s:>12}\n", .{ "fonction", "appels", "T", "A" });
    for (rows.items) |r| try w.print("{s:<28} {d:>10} {d:>14} {d:>12}\n", .{ r.name, r.calls, r.t, r.a });
    try w.writeAll("\nstatut : mesure (cette execution, modele de cout unitaire)\n");
    try std.fs.File.stdout().writeAll(out.items);
}

fn runChild(alloc: std.mem.Allocator, argv: []const []const u8, cwd: std.fs.Dir) !void {
    var child = std.process.Child.init(argv, alloc);
    child.cwd_dir = cwd;
    child.stdout_behavior = .Pipe;
    child.stderr_behavior = .Pipe;
    try child.spawn();
    const stdout_data = child.stdout.?.readToEndAlloc(alloc, 1024 * 1024) catch "";
    defer alloc.free(stdout_data);
    const stderr_data = child.stderr.?.readToEndAlloc(alloc, 1024 * 1024) catch "";
    defer alloc.free(stderr_data);
    const term = try child.wait();
    if (term != .Exited or term.Exited != 0) {
        platform.debug.print("[COMPILE-QBE] `{s}` stderr:\n{s}\n", .{ argv[0], stderr_data });
        return error.ChildFailed;
    }
}

/// Stats agregees sur N runs.
const BenchStats = struct {
    min_ns: u64,
    max_ns: u64,
    median_ns: u64,
    mean_ns: u64,
    iterations: u32,
};

/// Stats supplementaires : energie, temperature, RSS pic.
const ExtraStats = struct {
    energy_uj: u64 = 0,
    temp_start_mc: ?i64 = null,
    temp_end_mc: ?i64 = null,
    rss_peak_kb: u64 = 0,
};



fn computeStats(samples: []u64) BenchStats {
    std.mem.sort(u64, samples, {}, std.sort.asc(u64));
    var sum: u128 = 0;
    for (samples) |s| sum += s;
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
        "[BENCH-QBE] {s} ({s}, {d} runs)\n" ++
            "  min    : {d:.3} ms\n" ++
            "  median : {d:.3} ms\n" ++
            "  mean   : {d:.3} ms\n" ++
            "  max    : {d:.3} ms\n",
        .{ label, kind, s.iterations, ms(s.min_ns), ms(s.median_ns), ms(s.mean_ns), ms(s.max_ns) },
    );
}

/// Compile puis execute le binaire N fois. Mesure le wall time
/// par run, affiche min/median/mean/max.
pub fn runBenchQbe(
    alloc: std.mem.Allocator,
    src_path: []const u8,
    iterations: u32,
    loop_count: u32,
) !void {
    const n: u32 = if (iterations == 0) 100 else iterations;
    const m: u32 = if (loop_count == 0) 1 else loop_count;

    // Repertoire temporaire pour le binaire.
    var tmp_dir = try std.fs.cwd().makeOpenPath(".zig-qbe-tmp", .{});
    defer tmp_dir.close();

    // 1. Compiler dans tmp_dir/prog-bench
    {
        const source = try std.fs.cwd().readFileAlloc(alloc, src_path, 16 * 1024 * 1024);
        defer alloc.free(source);

        var heaven = heaven_expr.Heaven.init(alloc) catch return error.HeavenInit;
        defer {
            heaven.deinit();
        }
        const body = try parseLastExpr(alloc, heaven, source);
        var mf = try compileRoot(alloc, heaven.store, &heaven.engine, body);
        defer mf.deinit();
        const ssa = try mir_qbe.emitQbeLoop(alloc, &mf, m);
        defer alloc.free(ssa);
        try tmp_dir.writeFile(.{ .sub_path = "prog-bench.ssa", .data = ssa });

        const qbe_path = build_options.qbe_path;
        std.fs.accessAbsolute(qbe_path, .{}) catch return error.QbeNotFound;
        try runChild(alloc, &.{ qbe_path, "-o", "prog-bench.s", "prog-bench.ssa" }, tmp_dir);
        try runChild(alloc, &.{ "cc", "-no-pie", "prog-bench.s", "-o", "prog-bench" }, tmp_dir);
    }

    // 2. Mesurer N executions (wall time + CPU time via RUSAGE_CHILDREN)
    var wall_samples = try alloc.alloc(u64, n);
    defer alloc.free(wall_samples);
    var cpu_samples = try alloc.alloc(u64, n);
    defer alloc.free(cpu_samples);


    var extra: ExtraStats = .{};
    extra.temp_start_mc = platform.profiler.readTempMc(0);
    const energy_before = platform.profiler.readEnergyUj();

    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const ru0 = platform.profiler.getChildrenUsage();

        const t0 = std.time.nanoTimestamp();
        var child = std.process.Child.init(&.{"./prog-bench"}, alloc);
        child.cwd_dir = tmp_dir;
        child.stdout_behavior = .Ignore;
        child.stderr_behavior = .Ignore;
        try child.spawn();
        const term = try child.wait();
        if (term != .Exited or term.Exited != 0) {
            return error.BenchChildFailed;
        }
        const t1 = std.time.nanoTimestamp();

        const ru1 = platform.profiler.getChildrenUsage();

        wall_samples[i] = @intCast(t1 - t0);
        const delta_s: i64 = @intCast(ru1.utime.sec + ru1.stime.sec
            - ru0.utime.sec - ru0.stime.sec);
        const delta_us: i64 = @intCast(ru1.utime.usec + ru1.stime.usec
            - ru0.utime.usec - ru0.stime.usec);
        const delta_ns: i64 = delta_s * std.time.ns_per_s + delta_us * std.time.ns_per_us;
        cpu_samples[i] = if (delta_ns > 0) @intCast(delta_ns) else 0;

        const rss = @as(u64, @intCast(ru1.maxrss));
        if (rss > extra.rss_peak_kb) extra.rss_peak_kb = rss;
    }

    extra.temp_end_mc = platform.profiler.readTempMc(0);
    if (energy_before) |e0| {
        if (platform.profiler.readEnergyUj()) |e1| {
            if (e1 > e0) extra.energy_uj = e1 - e0;
        }
    }

    const total_inner: u64 = @as(u64, n) * @as(u64, m);
    platform.debug.print(
        "[BENCH-QBE] {s} : {d} spawns x {d} iterations internes = {d} total\n",
        .{ src_path, n, m, total_inner },
    );
    const sw = computeStats(wall_samples);
    printStats("wall", src_path, sw);
    const sc = computeStats(cpu_samples);
    printStats("cpu", src_path, sc);
    printExtra(extra, n, energy_before != null);
}

fn printExtra(e: ExtraStats, n: u32, energy_available: bool) void {
    const per_run_uj: f64 = if (n > 0)
        @as(f64, @floatFromInt(e.energy_uj)) / @as(f64, @floatFromInt(n))
    else
        0;
    platform.debug.print(
        "[BENCH-QBE] extras\n" ++
            "  rss pic       : {d} KB\n",
        .{e.rss_peak_kb},
    );
    if (energy_available) {
        platform.debug.print(
            "  energy total  : {d} uJ  ({d:.1} uJ/run)\n",
            .{ e.energy_uj, per_run_uj },
        );
    } else {
        platform.debug.print(
            "  energy        : indisponible (RAPL inaccessible)\n" ++
                "                  activer avec : sudo chmod +r /sys/class/powercap/intel-rapl/intel-rapl:0/energy_uj\n",
            .{},
        );
    }
    if (e.temp_start_mc) |start| {
        if (e.temp_end_mc) |end| {
            platform.debug.print(
                "  temp debut    : {d:.1} C\n" ++
                    "  temp fin      : {d:.1} C  (delta {d:.1} C)\n",
                .{
                    @as(f64, @floatFromInt(start)) / 1000.0,
                    @as(f64, @floatFromInt(end)) / 1000.0,
                    @as(f64, @floatFromInt(end - start)) / 1000.0,
                },
            );
        } else {
            platform.debug.print("  temp : indisponible\n", .{});
        }
    } else {
        platform.debug.print("  temp : indisponible\n", .{});
    }
}


test "QBE target parser accepts exactly the supported target identifiers" {
    const testing = std.testing;
    const cases = [_]struct { raw: []const u8, expected: QbeTarget }{
        .{ .raw = "amd64_sysv", .expected = .amd64_sysv },
        .{ .raw = "amd64_apple", .expected = .amd64_apple },
        .{ .raw = "arm64", .expected = .arm64 },
        .{ .raw = "arm64_apple", .expected = .arm64_apple },
        .{ .raw = "rv64", .expected = .rv64 },
    };
    for (cases) |case| {
        const parsed = try QbeTarget.parse(case.raw);
        try testing.expectEqual(case.expected, parsed);
        try testing.expectEqualStrings(case.raw, parsed.qbeName());
    }
}

test "QBE target parser rejects unknown and whitespace-altered identifiers" {
    const testing = std.testing;
    try testing.expectError(error.UnknownQbeTarget, QbeTarget.parse("x86_64-linux-gnu"));
    try testing.expectError(error.UnknownQbeTarget, QbeTarget.parse("amd64_sysv "));
    try testing.expectError(error.UnknownQbeTarget, QbeTarget.parse(""));
}
