const std = @import("std");
const builtin = @import("builtin");
const platform = @import("platform");
const counting_allocator = @import("core/counting_allocator.zig");

const signaling = @import("runtime/signaling_server.zig");

// ─── Nouveau noyau (modules build.zig) ───
const expr = @import("expr");
const egraph_mod = @import("egraph");

const codec = @import("codec");
const network_queue = @import("queue");
const MessageQueue = network_queue.MessageQueue;
//const handlers = @import("core/network/handlers.zig");

// ─── Ancien système (chemins relatifs) ───
const matrix_lib = @import("matrix_lib");
const vessel_lib = @import("vessel/bridge.zig");
const heaven_expr = @import("heaven_expr");
const heaven_lib = @import("runtime/heaven.zig");
const universal_lib = @import("inference/forge/universal.zig");
const autofab_lib = @import("runtime/autofab.zig");
const react_lib = @import("core/react.zig");
const network = if (@import("builtin").os.tag == .windows) @import("scut/network_windows.zig") else @import("scut/network.zig");
const SRG = @import("runtime/symbolResolutionGraph.zig").SRG;
const EQSATPlanner = @import("runtime/eQSATPlanner.zig").EQSATPlanner;
const shell_lib = @import("runtime/shell/mod.zig");
const loop = @import("runtime/loop.zig");
const dispatch = @import("core/dispatch.zig");
const bob_loop = @import("runtime/bob_loop.zig");

//
//

var bob_identity: []const u8 = "Bob:Unknown";
var my_origin: u64 = 0;
const exiting: *std.atomic.Value(bool) = &@import("exiting").exiting;

fn bobLog(comptime level: []const u8, comptime fmt: []const u8, args: anytype) void {
    if (std.mem.eql(u8, level, "SATURATION")) return;
    const now = std.time.timestamp();
    const epoch = std.time.epoch.EpochSeconds{ .secs = @intCast(now) };
    const day_seconds = epoch.getDaySeconds();
    const hours = day_seconds.getHoursIntoDay();
    const mins = day_seconds.getMinutesIntoHour();
    const secs = day_seconds.getSecondsIntoMinute();
    const ms = @mod(std.time.milliTimestamp(), 1000);

    platform.dbg("[{d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}] [{s}] [{s}] ", .{ hours, mins, secs, ms, bob_identity, level });
    platform.debug.print(fmt ++ "\n", args);
}

const swarm_runtime = @import("runtime/swarm/runtime.zig");

fn swarmWorkerLoop(allocator: std.mem.Allocator, swarm: *swarm_runtime.SwarmRuntime, ex: *const std.atomic.Value(bool)) void {
    // Create dedicated Heaven for this thread
    var heaven = heaven_expr.Heaven.init(allocator) catch @panic("Failed to init Heaven");
    defer {
        heaven.deinit();
    }

    platform.dbg("[SWARM] Worker thread started (Bob:{d})\n", .{swarm.self_port});

    // One inline-owned overflow slot covers allocator failure while growing
    // the bounded outbox. It prevents recomputing a completed task merely
    // because appending its result failed.
    var deferred_result: ?swarm_runtime.SwarmRuntime.PendingResult = null;

    while (!ex.load(.acquire)) {
        // Free outbox capacity before retrying the inline overflow slot.
        swarm.flushOutboundResults();
        if (deferred_result) |pending| {
            const sent = swarm.sendResultTo(&pending.result, pending.destination_port) catch false;
            if (sent) {
                deferred_result = null;
            } else {
                if (swarm.queueOutboundResult(&pending.result, pending.destination_port)) |_| {
                    deferred_result = null;
                } else |_| {
                    // Keep the inline result here; do not re-evaluate its task.
                }
            }
        }

        // Process incoming tasks from other Bobs
        var i: usize = 0;
        while (i < swarm.pending_tasks.items.len) {
            const task = swarm.pending_tasks.items[i];
            if (task.origin_port != swarm.self_port and task.status == .pending) {
                // Backpressure: do not compute more results while the bounded
                // outbound queue is full. The next loop retries delivery.
                if (deferred_result != null or swarm.outbound_results.items.len >= swarm_runtime.SwarmRuntime.max_outbound_results) {
                    i += 1;
                    continue;
                }
                if (swarm.tryResolve(task, &heaven)) |result| {
                    // Send immediately when possible; otherwise retain the
                    // inline-owned result for retry instead of silently dropping it.
                    const sent = swarm.sendResultTo(&result, task.origin_port) catch false;
                    if (!sent) {
                        swarm.queueOutboundResult(&result, task.origin_port) catch {
                            // Retain the completed result inline if queue growth fails.
                            // The task can now be removed without recomputation.
                            deferred_result = .{
                                .result = result,
                                .destination_port = task.origin_port,
                            };
                        };
                    }
                    _ = swarm.pending_tasks.orderedRemove(i);
                    continue;
                } else {
                    // Can't solve, remove to avoid retry spam
                    _ = swarm.pending_tasks.orderedRemove(i);
                    continue;
                }
            }
            i += 1;
        }

        // Check for results that came back
        if (swarm_runtime.global_results) |results| {
            while (results.items.len > 0) {
                const result = results.orderedRemove(0);
                swarm.receiveResult(result);
            }
        }

        platform.Thread.sleep(200 * std.time.ns_per_ms);
    }
}

pub fn syncMatrixWithFile(_: *matrix_lib.Matrix, _: *autofab_lib.AutoFab, _: std.mem.Allocator, _: []const u8) !void {
    return;
}

fn dumpFileSexpr(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    const content = try std.fs.cwd().readFileAlloc(allocator, path, 10 * 1024 * 1024);
    defer allocator.free(content);

    const test_runner = @import("runtime/test_runner.zig");

    var statements: std.ArrayListUnmanaged([]const u8) = .{};
    defer {
        for (statements.items) |st| allocator.free(st);
        statements.deinit(allocator);
    }
    try test_runner.splitStatements(allocator, content, &statements);

    var out: std.ArrayListUnmanaged(u8) = .{};
    errdefer out.deinit(allocator);
    const w = out.writer(allocator);

    var h = try heaven_expr.Heaven.init(allocator);
    defer {
        h.deinit();
        allocator.destroy(h);
    }

    for (statements.items) |stmt| {
        const t = std.mem.trim(u8, stmt, " \t\r\n");
        if (t.len == 0) continue;
        const is_decl = std.mem.startsWith(u8, t, "fn ") or
            std.mem.startsWith(u8, t, "data ") or
            std.mem.startsWith(u8, t, "import ") or
            std.mem.startsWith(u8, t, "test \"") or
            std.mem.startsWith(u8, t, "let ") or
            std.mem.startsWith(u8, t, "theorem ") or
            std.mem.startsWith(u8, t, "class ") or
            std.mem.startsWith(u8, t, "instance ");
        const tok_end = std.mem.indexOfAny(u8, t, " \t\n") orelse t.len;
        if (is_decl) {
            try w.print("# UNSUPPORTED (B0.1b/c): {s}\n", .{t[0..tok_end]});
            continue;
        }
        const id = h.parseExpression(t) catch |err| {
            try w.print("# ERROR parse: {s} ({s})\n", .{ t[0..tok_end], @errorName(err) });
            continue;
        };
        const sline = expr.formatInfix(h.store, id, allocator) catch |err| {
            try w.print("# ERROR format: {s} ({s})\n", .{ t[0..tok_end], @errorName(err) });
            continue;
        };
        defer allocator.free(sline);
        try w.print("{s}\n", .{sline});
    }
    return try out.toOwnedSlice(allocator);
}

pub fn main() !void {
    // Windows : forcer la console en UTF-8 avant tout affichage.
    // No-op sur Unix.
    platform.initConsole();

    // Values are explicitly owned and released at function exit. Presence-only
    // checks use platform.hasEnvVar and never allocate a returned value.
    var env_stack_fallback = std.heap.stackFallback(2048, std.heap.page_allocator);
    const env_allocator = env_stack_fallback.get();
    const debug_env = try platform.getenvOwned(env_allocator, "HEAVEN_DEBUG");
    defer if (debug_env) |value| env_allocator.free(value);
    const no_leak_check_env = try platform.getenvOwned(env_allocator, "HEAVEN_NO_LEAK_CHECK");
    defer if (no_leak_check_env) |value| env_allocator.free(value);
    const alloc_stats_env = try platform.getenvOwned(env_allocator, "HEAVEN_ALLOC_STATS");
    defer if (alloc_stats_env) |value| env_allocator.free(value);
    const no_repl_env = try platform.getenvOwned(env_allocator, "HEAVEN_NO_REPL");
    defer if (no_repl_env) |value| env_allocator.free(value);

    // Debug actif si HEAVEN_DEBUG est definie, non-vide et != "0".
    // Une variable vide ne suffit pas.
    platform.io_console.debug_enabled = if (debug_env) |value|
        value.len > 0 and !std.mem.eql(u8, value, "0")
    else
        false;

    // Sortie differee : std.process.exit() court-circuite TOUS les
    // defer, y compris le check de fuite gpa plus bas. On pose un
    // exit-defer EN PREMIER (donc execute EN DERNIER, LIFO) qui
    // appelle exit une fois que tous les autres defers (cleanup
    // engine/store/shell, check gpa) ont tourne.
    var requested_exit: ?u8 = null;
    defer if (requested_exit) |code| std.process.exit(code);

    // Allocator selection :
    // - Par defaut en Debug : GeneralPurposeAllocator (leak check complet).
    // - Si HEAVEN_NO_LEAK_CHECK=1 : page_allocator (rapide, aucun check).
    //
    // Pourquoi ce flag : depuis 2026-10-02, un bug intermittent fait
    // paniquer le DebugAllocator (assert double-mapped pages) pendant
    // les tests, alors que page_allocator passe 20/20 (98/98 tests).
    // Le bug est DebugAllocator-specifique (metadonnees internes),
    // pas un UAF (page_allocator ferait un segfault). Pour debloquer
    // les tests en attendant le fix, on peut desactiver le check.
    // 2026-11-25 : l'assert "double-mapped pages" venait de retain_metadata=true
    // (mesure : compile-qbe tests/diff/02-fib.hvn, 20 lancers : 13-17/20 echecs
    // avec, 0/20 sans, y compris sans ASLR). La detection de fuites reste
    // active (tests/leak_guard.sh). Seul le diagnostic use-after-free des
    // gros blocs liberes est perdu.
    var gpa = std.heap.GeneralPurposeAllocator(.{
        .safety = true,
        .thread_safe = true,
        .never_unmap = true,
        .retain_metadata = false,
    }){};
    const no_leak_check = if (no_leak_check_env) |value|
        value.len > 0 and !std.mem.eql(u8, value, "0")
    else
        false;
    defer {
        if (!no_leak_check) {
            const leaked = gpa.deinit();
            if (leaked == .leak) {
                platform.debug.print("MEMORY LEAK DETECTED! Check stderr for details.\n", .{});
            } else {
                platform.debug.print("Memory clean: No leaks detected.\n", .{});
            }
        }
    }
    const base_allocator = if (no_leak_check) std.heap.page_allocator else gpa.allocator();
    // Opt-in process-wide accounting. Keep the normal allocator path untouched
    // unless HEAVEN_ALLOC_STATS=1; copied_bytes remains unavailable because a
    // generic allocator cannot observe semantic copy operations.
    const allocation_stats_enabled = if (alloc_stats_env) |value|
        std.mem.eql(u8, value, "1")
    else
        false;
    var allocation_stats = counting_allocator.CountingAllocator.init(base_allocator);
    const allocator = if (allocation_stats_enabled) allocation_stats.allocator() else base_allocator;
    defer if (allocation_stats_enabled) {
        const stats = allocation_stats.snapshot();
        platform.debug.print(
            "HEAVEN_ALLOC_STATS allocation_count={d} allocated_bytes={d} live_bytes={d} peak_live_bytes={d} allocation_failures={d} copied_bytes=unavailable\n",
            .{ stats.allocation_count, stats.allocated_bytes, stats.live_bytes, stats.peak_live_bytes, stats.allocation_failures },
        );
    };


    var network_initialized = false;
    defer if (network_initialized) network.deinit(allocator);

    var msg_queue = network_queue.MessageQueue.init(allocator, 1024);
    defer msg_queue.deinit();

    const webrtc_bridge = @import("runtime/webrtc_bridge.zig");
    webrtc_bridge.activate(&msg_queue, allocator);
    defer webrtc_bridge.shutdown();

        // 2026-10-30: bump stack à 64 MB pour bigint (récursion profonde).
    // Inherited by subprocesses (runTestDir spawn). Default 8 MB → SIGSEGV.
    // Cf. docs/spec/_bigint_d20_stack.md.
    if (@import("builtin").os.tag != .freestanding and @import("builtin").os.tag != .wasi and @import("builtin").os.tag != .windows) {
        _ = std.posix.setrlimit(.STACK, .{ .cur = 512 * 1024 * 1024, .max = 512 * 1024 * 1024 }) catch {};
        // Garde explicite : RecursionLimitExceeded avant le SIGSEGV (marge 4 Mo).
        if (std.posix.getrlimit(.STACK)) |rl| {
            if (rl.cur != std.math.maxInt(@TypeOf(rl.cur)) and rl.cur > 8 * 1024 * 1024)
                @import("engine_expr").stack_budget = @intCast(rl.cur - 4 * 1024 * 1024);
        } else |_| {}
    }
    const args = std.process.argsAlloc(allocator) catch return error.OutOfMemory;

    if (platform.hasEnvVar("HEAVEN_DEBUG_ARGS")) {
        std.debug.print("[args] len={d}\n", .{args.len});
        for (args, 0..) |a, i| std.debug.print("[args {d}]={s}\n", .{i, a});
    }
    // HEAVEN_DEBUG_ARGS_DUMP

    defer std.process.argsFree(allocator, args);

    // ─── Routage précoce des commandes CLI simples (B0.1a / B0.3) ───
    if (args.len >= 3 and std.mem.eql(u8, args[1], "dump-sexpr")) {
        const dump_sexpr_cmd = @import("commands/dump_sexpr.zig");
        var diag = false;
        var file_path: []const u8 = "";
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--diag")) {
                diag = true;
            } else {
                file_path = args[i];
            }
        }
        if (file_path.len == 0) {
            std.debug.print("Usage: heaven dump-sexpr [--diag] <file>\n", .{});
            return error.InvalidArgs;
        }
        try dump_sexpr_cmd.runDumpSexpr(allocator, file_path, diag);
        return;
    }

    if (args.len > 1 and std.mem.eql(u8, args[1], "--completions")) {
        const keywords = [_][]const u8{ "theorem", "prove", "transform", "let", "fun", "simplify", "type", "latex", "derive", "integrate", "solve", "help", "stats", "theorems", "load" };
        var buf: [1024]u8 = undefined;
        const stdout = platform.fs.File.stdout().writer(&buf);
        for (keywords, 0..) |kw, i| {
            if (i > 0) stdout.file.writeAll(" ") catch {};
            stdout.file.writeAll(kw) catch {};
        }
        return;
    }

    // Mode MCP: serveur JSON-RPC sur stdio pour Claude Desktop / AI assistants
    if (args.len > 1 and std.mem.eql(u8, args[1], "mcp")) {
        const mcp_server_mod = @import("mcp_server");
        var server = mcp_server_mod.McpServer.init(allocator);
        defer server.deinit();
        server.ensureHeaven();
        server.run() catch |err| {
            platform.debug.print("MCP server error: {}\n", .{err});
        };
        return;
    }

    if (args.len < 2 or std.mem.eql(u8, args[1], "help") or std.mem.eql(u8, args[1], "--help")) {
        platform.debug.print(
            \\Heaven Programming Language v0.1.0
            \\
            \\Usage: heaven <command> [args]
            \\
            \\Frontend:
            \\  parse   <file.hvn>                        Parse and show AST
            \\  check   <file.hvn>                        Type-check
            \\  fmt     <file.hvn>                        Format source code
            \\  doc     <file.hvn>                        Generate documentation
            \\  transpile [--to c|heaven|latex] <file>    Transpile
            \\
            \\Execution:
            \\  run     <file.hvn>                        Compile and execute
            \\  test    <file.hvn>                        Run test blocks
            \\  repl                                       Interactive REPL
            \\
            \\Backends:
            \\  interop validate <contract.json>               Validate a neutral ABI contract
            \\  interop emit-wit <contract.json> -o <out.wit> Emit WIT from the contract
            \\  interop import-wit <in.wit> -o <contract.json> Import the supported WIT subset
            \\  interop emit-c <contract.json> -o <out.h>     Emit a native C ABI header
            \\  compile <file.hvn>                        Generate C code (output.c)
            \\  compile-qbe  <src.hvn> -o <bin>  [--target <name>]  Native via QBE
            \\  compile-wasm <src.hvn> -o <out.wat>                 WebAssembly
            \\  run-mir <src.hvn>                         Run the MIR in the MIR interpreter (no QBE)
            \\  cost-run <src.hvn>                        Run in the MIR interpreter and report abstract cost (T, A, D)
            \\
            \\Benchmarks:
            \\  bench-interp <file.hvn>                   Interpreter timings
            \\  bench-native <file.hvn> [N] [--loop M]   Native syntax conversion
            \\  bench-parse  <file.hvn> [N] [--loop M]   AST parser timings
            \\  bench-sexpr-parse <file.hvn> [N] [--loop M] S-expression parser timings
            \\  bench-frontend <file.hvn> [N] [--loop M] Full infix frontend
            \\  bench-ast    <file.hvn> [N] [--loop M]   Reused AST evaluation
            \\  bench-format <file.hvn> [N] [--loop M]   Serializer timings
            \\  bench-store-apply [N] [--loop M]        Store.apply timings
            \\  bench-qbe    <file.hvn>                   QBE timings
            \\  bench-wasm   <file.hvn>                   WASM timings
            \\
            \\Tools:
            \\  lsp                                        Start LSP server
            \\  mcp                                        Start MCP server
            \\  --completions                              Shell completions
            \\  help                                       Show this help
            \\
            \\Internal:
            \\  --run-test  <file.hvn>                    Run a single test file
            \\  --run-tests <dir>                         Run all .hvn in a directory
            \\
            \\Targets for compile-qbe --target:
            \\  amd64_sysv, amd64_apple, arm64, arm64_apple, rv64
            \\
        , .{});
        return;
    }

    if (std.mem.eql(u8, args[1], "interop")) {
        const interop_cmd = @import("commands/interop_cmd.zig");
        try interop_cmd.run(allocator, args[2..]);
        return;
    }

    if (args.len >= 3 and std.mem.eql(u8, args[1], "parse")) {
        const parse_cmd = @import("commands/parse.zig");
        try parse_cmd.runParse(allocator, args[2]);
        return;
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "check")) {
        const check_cmd = @import("commands/check.zig");
        check_cmd.runCheck(allocator, args[2]) catch |err| switch (err) {
            error.HasDiagnostics => std.process.exit(1),
            else => return err,
        };
        return;
    }
    if (std.mem.eql(u8, args[1], "build")) {
        const build_cmd = @import("commands/build.zig");
        try build_cmd.runBuild(allocator, args[2..]);
        return;
    }
    if (std.mem.eql(u8, args[1], "lsp")) {
        const lsp_cmd = @import("commands/lsp_cmd.zig");
        try lsp_cmd.runLspCmd(allocator);
        return;
    }
    if (std.mem.eql(u8, args[1], "compile-c") and args.len >= 5 and std.mem.eql(u8, args[3], "-o")) {
        const compile_c_cmd = @import("commands/compile_c_cmd.zig");
        try compile_c_cmd.runCompileC(allocator, args[2], args[4]);
        return;
    }
    if (std.mem.eql(u8, args[1], "compile") and args.len >= 3) {
        const compile_cmd = @import("commands/compile.zig");
        try compile_cmd.runCompile(allocator, args[2]);
        return;
    }

    if (std.mem.eql(u8, args[1], "cost-run") and args.len >= 3) {
        const qbe_cmd = @import("commands/qbe_cmd.zig");
        try qbe_cmd.runCostRun(allocator, args[2]);
        return;
    }

    if (std.mem.eql(u8, args[1], "run-mir") and args.len >= 3) {
        const qbe_cmd = @import("commands/qbe_cmd.zig");
        try qbe_cmd.runRunMir(allocator, args[2]);
        return;
    }

    if (std.mem.eql(u8, args[1], "compile-qbe") and args.len >= 5 and std.mem.eql(u8, args[3], "-o")) {
        const qbe_cmd = @import("commands/qbe_cmd.zig");
        var target: ?[]const u8 = null;
        var i: usize = 5;
        while (i + 1 < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--target")) {
                target = args[i + 1];
            }
        }
        try qbe_cmd.runCompileQbe(allocator, args[2], args[4], target);
        return;
    }
    if (std.mem.eql(u8, args[1], "compile-wasm") and args.len >= 5 and std.mem.eql(u8, args[3], "-o")) {
        const wasm_cmd = @import("commands/wasm_cmd.zig");
        try wasm_cmd.runCompileWasm(allocator, args[2], args[4]);
        return;
    }
    if (std.mem.eql(u8, args[1], "bench-wasm") and args.len >= 3) {
        const wasm_cmd = @import("commands/wasm_cmd.zig");
        var n: u32 = 100;
        var m: u32 = 1;
        var i: usize = 3;
        while (i < args.len) {
            if (std.mem.eql(u8, args[i], "--loop") and i + 1 < args.len) {
                m = std.fmt.parseInt(u32, args[i + 1], 10) catch 1;
                i += 2;
            } else {
                n = std.fmt.parseInt(u32, args[i], 10) catch n;
                i += 1;
            }
        }
        try wasm_cmd.runBenchWasm(allocator, args[2], n, m);
        return;
    }
    if ((std.mem.eql(u8, args[1], "bench-native") or
        std.mem.eql(u8, args[1], "bench-parse") or
        std.mem.eql(u8, args[1], "bench-sexpr-parse") or
        std.mem.eql(u8, args[1], "bench-frontend") or
        std.mem.eql(u8, args[1], "bench-ast") or
        std.mem.eql(u8, args[1], "bench-format")) and args.len >= 3)
    {
        const bench_interp = @import("commands/bench_interp.zig");
        var n: u32 = 10;
        var m: u32 = 1;
        var i: usize = 3;

        while (i < args.len) {
            if (std.mem.eql(u8, args[i], "--loop") and i + 1 < args.len) {
                m = std.fmt.parseInt(u32, args[i + 1], 10) catch 1;
                i += 2;
            } else {
                n = std.fmt.parseInt(u32, args[i], 10) catch n;
                i += 1;
            }
        }

        const phase: bench_interp.BenchPhase =
            if (std.mem.eql(u8, args[1], "bench-native"))
                .native
            else if (std.mem.eql(u8, args[1], "bench-parse"))
                .parse
            else if (std.mem.eql(u8, args[1], "bench-sexpr-parse"))
                .sexpr_parse
            else if (std.mem.eql(u8, args[1], "bench-frontend"))
                .frontend
            else if (std.mem.eql(u8, args[1], "bench-ast"))
                .ast
            else
                .format;

        try bench_interp.runBenchPhase(allocator, args[2], n, m, phase);
        return;
    }

    if (std.mem.eql(u8, args[1], "bench-store-apply")) {
        const bench_interp = @import("commands/bench_interp.zig");
        var n: u32 = 10;
        var loops: u32 = 1000;
        var i: usize = 2;

        while (i < args.len) {
            if (std.mem.eql(u8, args[i], "--loop") and i + 1 < args.len) {
                loops = std.fmt.parseInt(u32, args[i + 1], 10) catch loops;
                i += 2;
            } else {
                n = std.fmt.parseInt(u32, args[i], 10) catch n;
                i += 1;
            }
        }

        try bench_interp.runBenchStoreApply(allocator, n, loops);
        return;
    }

    if (std.mem.eql(u8, args[1], "bench-interp") and args.len >= 3) {
        const bench_interp = @import("commands/bench_interp.zig");
        var n: u32 = 10;
        var m: u32 = 1;
        var i: usize = 3;
        while (i < args.len) {
            if (std.mem.eql(u8, args[i], "--loop") and i + 1 < args.len) {
                m = std.fmt.parseInt(u32, args[i + 1], 10) catch 1;
                i += 2;
            } else {
                n = std.fmt.parseInt(u32, args[i], 10) catch n;
                i += 1;
            }
        }
        try bench_interp.runBenchInterp(allocator, args[2], n, m);
        return;
    }
    if (std.mem.eql(u8, args[1], "bench-qbe") and args.len >= 3) {
        const qbe_cmd = @import("commands/qbe_cmd.zig");
        var n: u32 = 100;
        var m: u32 = 1;
        var i: usize = 3;
        while (i < args.len) {
            if (std.mem.eql(u8, args[i], "--loop") and i + 1 < args.len) {
                m = std.fmt.parseInt(u32, args[i + 1], 10) catch 1;
                i += 2;
            } else {
                n = std.fmt.parseInt(u32, args[i], 10) catch n;
                i += 1;
            }
        }
        try qbe_cmd.runBenchQbe(allocator, args[2], n, m);
        return;
    }
    if (std.mem.eql(u8, args[1], "run") and args.len >= 3) {
        const run_cmd = @import("commands/run.zig");
        var mir_interp = false;
        var target_file: ?[]const u8 = null;
        for (args[2..]) |arg| {
            if (std.mem.eql(u8, arg, "--mir-interp")) {
                mir_interp = true;
            } else if (target_file == null) {
                target_file = arg;
            }
        }
        const file_path = target_file orelse return error.ExecutionFailed;
        try run_cmd.runRunMirOpt(allocator, file_path, mir_interp);
        return;
    }
    // Évaluateur de script pour les tests de non-régression
    if (std.mem.eql(u8, args[1], "--run-test") and args.len >= 3) {
        const test_runner = @import("runtime/test_runner.zig");
        const failed = try test_runner.runTestFile(allocator, args[2]);
        if (failed) std.process.exit(1);
        return;
    }
    if (std.mem.eql(u8, args[1], "--run-test")) {
        const test_runner = @import("runtime/test_runner.zig");
        if (try test_runner.runTestFile(allocator, args[2])) requested_exit = 1;
        return;
    }
    if (std.mem.eql(u8, args[1], "--diff-mir-file") and args.len >= 3) {
        const test_runner = @import("runtime/test_runner.zig");
        try test_runner.runDiffMirFile(allocator, args[2]);
        return;
    }
    if (std.mem.eql(u8, args[1], "--run-tests")) {
        const test_runner = @import("runtime/test_runner.zig");
        if (try test_runner.runTestDir(allocator, args[2])) requested_exit = 1;
        return;
    }
    if (std.mem.eql(u8, args[1], "--dump-infix") and args.len >= 3) {
        const output = dumpFileSexpr(allocator, args[2]) catch |err| {
            platform.debug.print("dump-sexpr failed: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        defer allocator.free(output);
        platform.debug.print("{s}", .{output});
        return;
    }
    if (std.mem.eql(u8, args[1], "--eval-file") and args.len >= 3) {
        const test_runner = @import("runtime/test_runner.zig");
        try test_runner.runEvalFile(allocator, args[2]);
        return;
    }
    // 3.2a-1 : serveur HTTP Heaven natif (test isolation avant
    // bascule par defaut en 3.2b). Charge core/http_server.hvn,
    // evalue (http_serve port), sort sur @exiting (SIGINT/SIGTERM).
    // 2026-10-28 : --http-serve sans port -> usage + exit propre.
    if (std.mem.eql(u8, args[1], "--http-serve") and args.len < 3) {
        platform.debug.print("Usage: heaven --http-serve <port>\n", .{});
        std.process.exit(2);
    }
    if (std.mem.eql(u8, args[1], "--http-serve") and args.len >= 3) {
        if (platform.hasEnvVar("HEAVEN_DEBUG_HTTP")) std.debug.print("[main] --http-serve block entered port={s}\n", .{args[2]});
        const port = std.fmt.parseInt(u16, args[2], 10) catch |err| {
            platform.debug.print("invalid port '{s}': {any}\n", .{ args[2], err });
            return error.InvalidPort;
        };
        var http_heaven = try heaven_expr.Heaven.init(allocator);
        defer {
            http_heaven.deinit();
        }
        try http_heaven.runHttpServer(port);
        return;
    }
    if (std.mem.eql(u8, args[1], "test") and args.len >= 3) {
        const test_cmd = @import("commands/test_cmd.zig");
        try test_cmd.runTest(allocator, &.{args[2]});
        return;
    }
    if (std.mem.eql(u8, args[1], "fmt") and args.len >= 3) {
        const fmt_cmd = @import("commands/fmt.zig");
        try fmt_cmd.runFmt(allocator, args[2]);
        return;
    }
    if (std.mem.eql(u8, args[1], "doc") and args.len >= 3) {
        const doc_cmd = @import("commands/doc.zig");
        try doc_cmd.runDoc(allocator, args[2]);
        return;
    }
    if (std.mem.eql(u8, args[1], "transpile")) {
        const transpile_cmd = @import("commands/transpile.zig");
        try transpile_cmd.runTranspile(allocator, args[2..]);
        return;
    }

    // Unification : "repl" ou pas d'argument = mode local (port 0). Sinon, mode réseau.
    const port_str = blk: {
        if (args.len < 2) break :blk "0";
        if (std.mem.eql(u8, args[1], "repl")) break :blk "0";
        break :blk args[1];
    };
    // 2026-10-28 : rejette tout flag -xxx non matche plus haut.
    if (args.len >= 2 and args[1].len > 0 and args[1][0] == '-') {
        platform.debug.print("Unknown option: {s}\n", .{args[1]});
        std.process.exit(2);
    }
    const is_local = std.mem.eql(u8, port_str, "0");
    bob_identity = try std.fmt.allocPrint(allocator, "Bob:{s}", .{port_str});
    defer allocator.free(bob_identity);
    my_origin = std.hash.Wyhash.hash(0, bob_identity);
    network.self_origin = my_origin;

    bobLog("CORE", "Noyau opérationnel sur le port {s}", .{port_str});

    const port = try std.fmt.parseInt(u16, port_str, 10);

    // On ne lance le réseau QUE si on n'est pas en local
    if (!is_local) {
        if (network.init(port)) |_| {
            network_initialized = true;
        } else |err| {
            platform.dbg("[NET] Init failed on port {d}: {any}\n", .{ port, err });
        }
        try platform.rtc.WebRTC.init(webrtc_bridge.on_rtc_message);
        platform.debug.print("RTC initialized\n", .{});
    }

    var matrix = matrix_lib.Matrix.init(allocator);
    defer matrix.deinit();

    // Ingestion universelle bootstrap
    var uni_ingest = try universal_lib.UniversalIngestor.init(allocator, &matrix);
    defer uni_ingest.deinit();

    const bootstrap_path = "core/bootstrap.hvn";
    const bootstrap_source = try platform.fs.cwd().readFileAlloc(allocator, bootstrap_path, 1024 * 1024);
    defer allocator.free(bootstrap_source);

    uni_ingest.ingest(bootstrap_path, bootstrap_source) catch |err| {
        platform.dbg("[BOOT] Ingestion echouee: {s}\n", .{@errorName(err)});
    };

    // --- Chargement du Noyau et de la Logique ---
    const files_to_load = &[_][]const u8{ "core/kernel.hvn", "core/logic.hvn", "core/prelude.hvn", "core/io.hvn" };

    for (files_to_load) |filename| {
        const source = platform.fs.cwd().readFileAlloc(allocator, filename, 1024 * 1024) catch |err| {
            platform.dbg("[BOOT] Erreur lecture {s}: {s}\n", .{ filename, @errorName(err) });
            continue;
        };
        defer allocator.free(source);

        uni_ingest.ingest(filename, source) catch |err| {
            platform.dbg("[BOOT] Erreur ingestion {s}: {s}\n", .{ filename, @errorName(err) });
        };
    }
    platform.dbg("[BOOT] Noyau logique (kernel/logic) chargé.\n", .{});

    // Engine & Autofab
    var fab = autofab_lib.AutoFab.init(allocator, &matrix, bob_identity);
    defer fab.deinit();

    var srg = SRG.init(allocator);
    defer srg.deinit();
    var eqsat_planner = EQSATPlanner.init(allocator);

    // ─── Nouveau noyau Expr (initialisé en parallèle) ───
    var store = try expr.Store.initWithCapacity(allocator, 200_000, 50_000, 100_000);
    defer store.deinit();

    bobLog("CORE", "Noyau Expr (6 primitives) initialisé", .{});

    // Passez 'store' en premier argument :
    var my_egraph = egraph_mod.EGraph.init(&store, allocator);
    defer my_egraph.deinit();

    var heaven_engine = heaven_lib.Engine.init(allocator, &matrix, &srg, &eqsat_planner, &my_egraph);
    defer heaven_engine.deinit();

    heaven_engine.autofab = &fab;

    var reaction_engine = react_lib.ReactionEngine{
        .matrix = &matrix,
        .allocator = allocator,
    };

    var vessel_heaven = try heaven_expr.Heaven.init(allocator);
    defer {
        vessel_heaven.deinit();
    }

    // Threads : tous les handles restent possédés par main.
    var v_thread: ?platform.Thread = null;
    var net_thread: ?platform.Thread = null;
    var signal_thread: ?platform.Thread = null;
    var loop_thread: ?platform.Thread = null;

    var signal_server = signaling.SignalingServer.init(allocator, 9000, exiting);
    defer signal_server.deinit();

    // Ce defer couvre aussi les échecs de spawn et les erreurs du shell.
    // Les threads sont joints avant la destruction des ressources empruntées.
    defer {
        exiting.store(true, .release);

        if (net_thread) |t| t.join();
        if (signal_thread) |t| t.join();
        if (loop_thread) |t| t.join();
        if (v_thread) |t| t.join();

        // Tous les producteurs sont arrêtés : libérer les commandes restantes.
        dispatch.command_queue.discardAll(matrix.allocator);

        platform.io.print("[CORE] Tous les threads sont arrêtés.\n", .{});
    }

    v_thread = try platform.Thread.spawn(.{}, struct {
        fn wrapper(
            hv: *heaven_expr.Heaven,
            p: u16,
            ex: *const std.atomic.Value(bool),
        ) void {
            vessel_lib.startVesselServer(hv, p, ex);
        }
    }.wrapper, .{ vessel_heaven, port, exiting });

    var last_processed_id: matrix_lib.BobId = 0;

    // Ne lancer bob_loop que si le socket réseau a réellement été initialisé.
    if (network_initialized) {
        net_thread = try platform.Thread.spawn(.{}, bob_loop.run, .{
            &matrix,
            &reaction_engine,
            allocator,
            &last_processed_id,
            &msg_queue,
            &my_egraph,
            exiting,
        });
    }

    signal_thread = try platform.Thread.spawn(.{}, struct {
        fn wrapper(s: *signaling.SignalingServer) void {
            s.run() catch {};
        }
    }.wrapper, .{&signal_server});

    loop_thread = try platform.Thread.spawn(.{}, struct {
        fn wrapper(
            e: *heaven_lib.Engine,
            m: *matrix_lib.Matrix,
            ex: *const std.atomic.Value(bool),
        ) void {
            loop.runLoop(e, m, ex);
        }
    }.wrapper, .{ &heaven_engine, &matrix, exiting });

    // Shell
    // ─── Nouveau REPL basé sur le Shell officiel ───
    bobLog("CORE", "Système prêt. Entrée dans le Shell.", .{});

    // ─── Mode interactif ou serveur-only ───
    // HEAVEN_NO_REPL=1 (ou stdin non-TTY) -> skip REPL. Evite SIGTTOU
    // quand lance en arriere-plan (bash &, docker -d, systemd).
    // Le REPL interactif necessite un TTY foreground.
    const is_tty = platform.isatty();
    // 2026-11-16: HEAVEN_NO_REPL=0 forces REPL even on non-TTY stdin
    // (used by scripts/doctest.py to pipe commands). =1 or any other
    // non-empty value forces server mode. Absent = auto (TTY check).
    const force_repl = if (no_repl_env) |v| std.mem.eql(u8, v, "0") else false;
    const force_server = if (no_repl_env) |v| v.len > 0 and !std.mem.eql(u8, v, "0") else false;
    const is_interactive = force_repl or (if (force_server) false else is_tty);

    if (is_interactive) {
        var shell = shell_lib.Shell.init(allocator, &matrix, &heaven_engine, &uni_ingest, port);
        defer shell.deinit();
        try shell.run();
    } else {
        platform.io.print("[CORE] Mode serveur (REPL desactive: HEAVEN_NO_REPL=1 ou stdin non-TTY).\n", .{});

        if (!platform.installShutdownHandler()) {
            return error.ShutdownHandlerInstallFailed;
        }

        platform.io.print("[CORE] Arrêt contrôlé actif.\n", .{});
        while (!platform.shutdownRequested()) {
            platform.Thread.sleep(100 * std.time.ns_per_ms);
        }
        platform.io.print("[CORE] Demande d'arrêt système reçue.\n", .{});
    }

    platform.io.print("[CORE] Arrêt demandé.\n", .{});
    requested_exit = 0;
}
