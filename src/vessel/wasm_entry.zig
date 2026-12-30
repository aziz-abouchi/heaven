const Commands = @import("commands").Commands;
const Parser = @import("parse").Parser;
const Math = @import("math").Math;
const KnowledgeBase = @import("transform").KnowledgeBase;
const SkillRegistry = @import("skill").SkillRegistry;
const ProofCore = @import("proof_core").ProofCore;
const Agent = @import("agent").Agent;
const MatrixBridge = @import("matrix_bridge").MatrixBridge;
const simplify_engine = @import("simplify_engine");
const proof_status = @import("proof_status");
const Status = proof_status.Status;

var bridge: MatrixBridge = undefined;
var parser: Parser = undefined;
var math: Math = undefined;
var kb: KnowledgeBase = undefined;
var skills: SkillRegistry = undefined;
var qtt_env: std.StringHashMapUnmanaged(u2) = .{};
var proof_core: ProofCore = undefined;
var agent: Agent = undefined;
var active_theorem: ?[]const u8 = null;
var pending_proof_request: ?[]const u8 = null;

var cmds: ?Commands = null;

export fn init() void {
    // platform.debug.print("=== WASM init called ===\n", .{});

    heaven = Heaven.init(allocator) catch @panic("Failed to init Heaven");
    const store = heaven.?.store;
    const engine = &heaven.?.engine;
    const env = heaven.?.env;

    bridge = MatrixBridge.init(store, allocator);
    parser = Parser.init(store, engine, env, allocator);
    math = Math.init(store, engine, &bridge, &parser, allocator);
    kb = KnowledgeBase.init(allocator);
    skills = SkillRegistry.init(allocator);
    proof_core = ProofCore.init(allocator);
    agent = Agent.init(allocator);

    // platform.debug.print("Before Commands.init\n", .{});
    cmds = Commands.init(
        store,
        engine,
        env,
        &bridge,
        allocator,
        &parser,
        &math,
        &kb,
        &skills,
        &qtt_env,
        &proof_core,
        &agent,
        &active_theorem,
        &pending_proof_request,
    ) catch |err| blk: {
        var buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "Commands.init failed: {s}\n", .{@errorName(err)}) catch "Commands.init failed";
        js_env.js_console_log(msg.ptr, msg.len);
        break :blk null;
    };
    // platform.debug.print("After Commands.init, cmds is {any}\n", .{cmds});
}

const std = @import("std");
const build_options = @import("build_options");
const Heaven = @import("heaven_expr").Heaven;
const platform = @import("platform");
const codec = @import("codec");
const egraph_mod = @import("egraph");
const expr_mod = @import("expr");
const egraph_rewriter = @import("egraph_rewriter");
const engine_expr = @import("engine_expr");

// En WASM, on n'a pas accès aux commandes shell natives ni aux handlers réseau
const cmd_list = @import("shell_commands");
const handlers = @import("handlers");

// Global egraph pour le swarm WASM
var global_store: expr_mod.Store = undefined;
var global_egraph: egraph_mod.EGraph = undefined;

// 1. Déclarer la fonction que ton runtime JS (Vessel) fournira pour afficher du texte
const js_env = platform.js_env;
// 2. Surcharger la fonction racine de log de Zig pour WASM
pub fn log(
    comptime message_level: std.log.Level,
    comptime scope: @TypeOf(.EnumLiteral),
    comptime format: []const u8,
    args: anytype,
) void {
    const level_txt = comptime message_level.asText();
    const prefix = "[" ++ @tagName(scope) ++ "] (" ++ level_txt ++ "): ";

    var buf: [1024]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, prefix ++ format, args) catch return;

    js_env.vesselLogWrite(msg.ptr, msg.len);
}

const allocator = platform.allocator;

var heaven: ?*Heaven = null;
const ProofEntry = struct { name: [64]u8, name_len: u8, stmt: [128]u8, stmt_len: u8, status: Status = .proposed };
var proof_list: [64]ProofEntry = undefined;
var proof_count: u32 = 0;
var axiom_list: [32]ProofEntry = undefined;
var axiom_count: u32 = 0;

var input_buf: [4096]u8 = undefined;
var output_buf: [8192]u8 = undefined;
var output_len: u32 = 0;

fn setOutput(data: []const u8) void {
    // On garde 1 octet de marge pour le \0 de fin
    const max_len = if (output_buf.len > 0) output_buf.len - 1 else 0;
    const len = @min(data.len, max_len);

    @memcpy(output_buf[0..len], data[0..len]);
    output_buf[len] = 0; // Ajout du null-terminator pour JavaScript !

    output_len = @intCast(len);
}

fn isKeyword(line: []const u8) bool {
    const keywords = [_][]const u8{
        "let",       "mir",   "theorem", "prove",    "simplify", "derive",
        "integrate", "solve", "expand",  "optimize", "rewrite",  "type",
        "plot",      "latex", "explain", "profile",  "trace",    "qtt",
        "skill",     "help",  "stats",   "theorems", "load",     "transform",
    };
    for (keywords) |kw| {
        if (std.mem.startsWith(u8, line, kw) and (line.len == kw.len or line[kw.len] == ' ')) {
            return true;
        }
    }
    return false;
}

export fn getInputPtr() [*]u8 {
    return &input_buf;
}

export fn getOutputPtr() [*]const u8 {
    return &output_buf;
}

export fn getOutputLen() u32 {
    return output_len;
}

var runtime_stats_buffer: [1024]u8 = undefined;
var runtime_stats_length: u32 = 0;

/// Rafraîchit les métriques sans allouer ni ajouter de littéral au Store.
export fn refreshRuntimeStats() u32 {
    const h = heaven orelse {
        runtime_stats_length = 0;
        return 0;
    };
    const stats = h.engine.formatRuntimeStats(&runtime_stats_buffer) catch {
        runtime_stats_length = 0;
        return 0;
    };
    runtime_stats_length = @intCast(stats.len);
    return runtime_stats_length;
}

export fn getRuntimeStatsPtr() u32 {
    return @intCast(@intFromPtr(&runtime_stats_buffer));
}

export fn getRuntimeStatsLen() u32 {
    return runtime_stats_length;
}


/// Returns an input slice only when the complete range is inside the WASM input buffer.
/// The subtraction form avoids overflow in offset + length.
fn checkedInputRange(offset: u32, length: u32) ?[]const u8 {
    const start: usize = @intCast(offset);
    const count: usize = @intCast(length);
    if (start > input_buf.len or count > input_buf.len - start) return null;
    return input_buf[start .. start + count];
}

fn checkedInput(length: u32) ?[]const u8 {
    return checkedInputRange(0, length);
}

export fn heavenEval(len: u32) u32 {
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const line = input;

    // platform.debug.print("heavenEval: cmds is {any}\n", .{cmds});

    if (cmds) |*c| {
        // platform.debug.print("heavenEval: calling Commands.eval\n", .{});
        const result = c.eval(line) catch |err| {
            var buf: [256]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, "Commands.eval failed: {s}\n", .{@errorName(err)}) catch "Commands.eval failed";
            platform.debug.print("{s}", .{msg});
            setOutput("error");
            return 5;
        };
        // platform.debug.print("heavenEval: Commands.eval succeeded\n", .{});
        defer allocator.free(result);
        setOutput(result);
        return output_len;
    }

    // Fallback : utiliser l'ancien evaluate (sans commandes)
    var h = heaven orelse return 0;
    h.engine.fuel = 1000000;

    // Try function call by juxtaposition: "fib 5" -> "fib(5)"
    if (line.len > 0 and !isKeyword(line) and std.ascii.isAlphabetic(line[0])) {
        var tokens = std.mem.tokenizeScalar(u8, line, ' ');
        const fname = tokens.next() orelse "";
        if (fname.len > 0 and h.engine.fns.get(fname) != null) {
            var args_buf: [256]u8 = undefined;
            var args_len: usize = 0;
            var num_args: usize = 0;
            while (tokens.next()) |arg| {
                if (num_args > 0 and args_len < 255) {
                    args_buf[args_len] = ',';
                    args_len += 1;
                }
                const cl = @min(arg.len, 255 - args_len);
                @memcpy(args_buf[args_len .. args_len + cl], arg[0..cl]);
                args_len += cl;
                num_args += 1;
            }
            if (num_args > 0) {
                var call_buf: [512]u8 = undefined;
                const call_str = std.fmt.bufPrint(&call_buf, "{s}({s})", .{ fname, args_buf[0..args_len] }) catch "";
                if (call_str.len > 0) {
                    const result = h.eval(call_str) catch {
                        setOutput("error");
                        return 5;
                    };
                    defer allocator.free(result);
                    setOutput(result);
                    return output_len;
                }
            }
        }
    }

    const result = h.eval(line) catch {
        setOutput("error");
        return 5;
    };

    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

// 2026-10-28 : heavenEvalRaw — évaluation directe via h.eval (pas
// cmds.eval). Utilisé par hab_runtime.js pour le prelude car
// cmds.define ne gère pas les patterns (counter_view state = ...).
// Équivalent de ce que fait --eval-file : splitStatements + h.eval.
export fn heavenEvalRaw(len: u32) u32 {
    if (heaven == null) { setOutput("error"); return 5; }
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const line = std.mem.trim(u8, input, " \t\r\n");
    if (line.len == 0) { setOutput("()"); return output_len; }
    var h = heaven orelse return 0;
    const result = h.eval(line) catch |err| {
        var buf: [128]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "error: {s}", .{@errorName(err)}) catch "error";
        setOutput(msg);
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenSimplify(len: u32) u32 {
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const result = h.simplify(input) catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenTypeOf(len: u32) u32 {
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const result = h.typeOf(input) catch {
        setOutput("?");
        return 1;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenExplain(len: u32) u32 {
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const result = h.explain(input) catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenLatex(len: u32) u32 {
    var h = heaven orelse return 0;
    h.ensureInit();
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const id = h.importExpr(input) catch {
        setOutput("error");
        return 5;
    };
    const result = h.toLaTeXInline(id) catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenQuote(len: u32) u32 {
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const result = h.dumpAst(input) catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenDefine(name_len: u32, val_offset: u32, val_len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    const name = checkedInput(name_len) orelse { setOutput("invalid input range"); return 5; };
    const val = checkedInputRange(val_offset, val_len) orelse { setOutput("invalid input range"); return 5; };
    const result = h.define(name, val) catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenRewrite(lhs_len: u32, rhs_offset: u32, rhs_len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    const lhs = checkedInput(lhs_len) orelse { setOutput("invalid input range"); return 5; };
    const rhs = checkedInputRange(rhs_offset, rhs_len) orelse { setOutput("invalid input range"); return 5; };
    const result = h.addRewrite(lhs, rhs) catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenToC(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    h.ensureInit();
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const id = h.importExpr(input) catch {
        setOutput("error");
        return 5;
    };
    const bind_id = h.store.bind("_expr", id) catch {
        setOutput("error");
        return 5;
    };
    var ids_buf = [1]u32{bind_id};
    const code = h.toC(&ids_buf) catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(code);
    setOutput(code);
    return output_len;
}

export fn heavenDerive(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const result = h.derive(input, "x") catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenSolve(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const result = h.solve(input, "x") catch {
        setOutput("no solution");
        return 11;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenIntegrate(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const result = h.integrate(input, "x") catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenExpand(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const result = h.expand(input) catch {
        setOutput("error");
        return 5;
    };
    defer allocator.free(result);
    setOutput(result);
    return output_len;
}

export fn heavenFnDef(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    h.ensureInit();
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const line = input;

    const eq_pos = std.mem.indexOfScalar(u8, line, '=') orelse {
        if (std.mem.indexOf(u8, line, " : ")) |colon| {
            const name = std.mem.trim(u8, line[0..colon], " ");
            const typ = std.mem.trim(u8, line[colon + 3 ..], " ");
            var buf: [256]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, "{s} : {s}", .{ name, typ }) catch "ok";
            setOutput(msg);
            return output_len;
        }
        setOutput("syntax error");
        return output_len;
    };

    if (eq_pos + 1 < len and line[eq_pos + 1] == '=') {
        setOutput("syntax error");
        return output_len;
    }

    const lhs = std.mem.trim(u8, line[0..eq_pos], " ");
    const rhs = std.mem.trim(u8, line[eq_pos + 1 ..], " ");

    var tokens = std.mem.tokenizeScalar(u8, lhs, ' ');
    const name = tokens.next() orelse {
        setOutput("error");
        return output_len;
    };

    var pat_ids: [engine_expr.MAX_FUNCTION_PATTERN_ARITY]u32 = undefined;
    var num_pats: usize = 0;
    while (tokens.next()) |tok| {
        if (num_pats >= engine_expr.MAX_FUNCTION_PATTERN_ARITY) {
            setOutput("too many patterns");
            return output_len;
        }
        if (std.fmt.parseInt(i64, tok, 10)) |v| {
            pat_ids[num_pats] = h.store.int(v) catch {
                setOutput("allocation error");
                return output_len;
            };
        } else |_| {
            pat_ids[num_pats] = h.store.sym(tok) catch {
                setOutput("allocation error");
                return output_len;
            };
        }
        num_pats += 1;
    }

    const body_id = h.importExpr(rhs) catch {
        setOutput("parse error");
        return output_len;
    };
    if (num_pats == 0) {
        const sym = h.store.interner.intern(name) catch {
            setOutput("allocation error");
            return output_len;
        };
        h.env.put(sym, body_id) catch {
            setOutput("allocation error");
            return output_len;
        };
    } else {
        h.registerClause(name, pat_ids[0..num_pats], body_id) catch |err| {
            var err_buf: [96]u8 = undefined;
            const msg = std.fmt.bufPrint(&err_buf, "registration error: {s}", .{@errorName(err)}) catch "registration error";
            setOutput(msg);
            return output_len;
        };
    }

    var buf: [256]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "{s} clause ({d} patterns) registered", .{ name, num_pats }) catch "ok";
    setOutput(msg);
    return output_len;
}

export fn heavenTheorem(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    h.ensureInit();
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const line = input;
    const colon = std.mem.indexOf(u8, line, " : ") orelse {
        setOutput("syntax: name : lhs = rhs");
        return output_len;
    };
    const name = std.mem.trim(u8, line[0..colon], " ");
    const stmt = std.mem.trim(u8, line[colon + 3 ..], " ");
    const eq = std.mem.indexOf(u8, stmt, " = ") orelse {
        setOutput("need = in statement");
        return output_len;
    };
    const lhs_str = stmt[0..eq];
    const rhs_str = stmt[eq + 3 ..];
    const lhs = h.importExpr(lhs_str) catch {
        setOutput("parse error lhs");
        return output_len;
    };
    const rhs = h.importExpr(rhs_str) catch {
        setOutput("parse error rhs");
        return output_len;
    };
    if (proof_count < 64) {
        var entry = &proof_list[proof_count];
        const nl = @min(name.len, 64);
        @memcpy(entry.name[0..nl], name[0..nl]);
        entry.name_len = @intCast(nl);
        const sl = @min(stmt.len, 128);
        @memcpy(entry.stmt[0..sl], stmt[0..sl]);
        entry.stmt_len = @intCast(sl);
        entry.status = .proposed;
        proof_count += 1;
    }
    _ = lhs;
    _ = rhs;
    var buf: [256]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "theorem {s} stated", .{name}) catch "ok";
    setOutput(msg);
    return output_len;
}

export fn heavenAxiom(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    h.ensureInit();
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const line = input;
    const colon = std.mem.indexOf(u8, line, " : ") orelse {
        setOutput("syntax: name : lhs = rhs");
        return output_len;
    };
    const name = std.mem.trim(u8, line[0..colon], " ");
    const stmt = std.mem.trim(u8, line[colon + 3 ..], " ");
    const eq = std.mem.indexOf(u8, stmt, " = ") orelse {
        setOutput("need = in statement");
        return output_len;
    };
    const lhs_str = stmt[0..eq];
    const rhs_str = stmt[eq + 3 ..];
    const lhs = h.importExpr(lhs_str) catch {
        setOutput("parse error");
        return output_len;
    };
    const rhs = h.importExpr(rhs_str) catch {
        setOutput("parse error");
        return output_len;
    };
    if (axiom_count < 32) {
        var entry = &axiom_list[axiom_count];
        const nl = @min(name.len, 64);
        @memcpy(entry.name[0..nl], name[0..nl]);
        entry.name_len = @intCast(nl);
        const sl = @min(stmt.len, 128);
        @memcpy(entry.stmt[0..sl], stmt[0..sl]);
        entry.stmt_len = @intCast(sl);
        entry.status = .axiom;
        axiom_count += 1;
    }
    _ = lhs;
    _ = rhs;
    var buf: [256]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "axiom {s} assumed", .{name}) catch "ok";
    setOutput(msg);
    return output_len;
}

export fn heavenProof(len: u32) u32 {
    if (heaven == null) return 0;
    var h = heaven orelse return 0;
    const input = checkedInput(len) orelse { setOutput("input too large"); return 5; };
    const line = input;
    var tokens = std.mem.tokenizeScalar(u8, line, ' ');
    const name = tokens.next() orelse {
        setOutput("usage: name by method");
        return output_len;
    };
    _ = tokens.next();
    const method = tokens.next() orelse "eval";

    var thm_idx: ?usize = null;
    for (0..proof_count) |i| {
        if (std.mem.eql(u8, proof_list[i].name[0..proof_list[i].name_len], name)) {
            thm_idx = i;
            break;
        }
    }
    if (thm_idx) |idx| {
        // A failed new attempt must not retain an earlier positive status.
        proof_list[idx].status = .proposed;
        const stmt = proof_list[idx].stmt[0..proof_list[idx].stmt_len];
        const eq = std.mem.indexOf(u8, stmt, " = ") orelse {
            setOutput("no = in theorem");
            return output_len;
        };
        const lhs_s = stmt[0..eq];
        const rhs_s = stmt[eq + 3 ..];
        var checks_passed = false;
        if (std.mem.eql(u8, method, "eval")) {
            h.engine.fuel = 100000;
            const lr = h.eval(lhs_s) catch lhs_s;
            h.engine.fuel = 100000;
            const rr = h.eval(rhs_s) catch rhs_s;
            checks_passed = std.mem.eql(u8, lr, rr);
        } else if (std.mem.eql(u8, method, "simplify")) {
            const lr = h.simplify(lhs_s) catch lhs_s;
            const rr = h.simplify(rhs_s) catch rhs_s;
            // Do not infer commutativity from swapped text operands:
            // that heuristic incorrectly accepts subtraction as commutative.
            checks_passed = std.mem.eql(u8, lr, rr);
        } else if (std.mem.eql(u8, method, "induction")) {
            // This is a bounded sample check, not mathematical induction.
            checks_passed = true;
            const var_n = tokens.next() orelse "n";
            for (0..11) |k| {
                var let_buf: [64]u8 = undefined;
                const let_cmd = std.fmt.bufPrint(&let_buf, "let {s} = {d}", .{ var_n, k }) catch {
                    checks_passed = false;
                    break;
                };
                _ = h.eval(let_cmd) catch {
                    checks_passed = false;
                    break;
                };
                h.engine.fuel = 100000;
                const lr = h.eval(lhs_s) catch {
                    checks_passed = false;
                    break;
                };
                h.engine.fuel = 100000;
                const rr = h.eval(rhs_s) catch {
                    checks_passed = false;
                    break;
                };
                if (!std.mem.eql(u8, lr, rr)) {
                    checks_passed = false;
                    break;
                }
            }
        }
        if (checks_passed) {
            proof_list[idx].status = if (std.mem.eql(u8, method, "simplify"))
                .canonically_equivalent
            else
                .solved;
        }
        var buf2: [256]u8 = undefined;
        const icon: []const u8 = if (checks_passed) "\xe2\x9c\x93" else "\xe2\x9c\x97";
        const detail: []const u8 = if (!checks_passed)
            "check failed"
        else if (std.mem.eql(u8, method, "induction"))
            "11 finite samples passed; this is not a proof"
        else if (std.mem.eql(u8, method, "simplify"))
            "canonical equality accepted; not kernel-certified"
        else
            "evaluation equality observed; not kernel-certified";
        const msg2 = std.fmt.bufPrint(&buf2, "{s} {s}: {s} (method: {s})", .{ icon, name, detail, method }) catch "?";
        setOutput(msg2);
    } else {
        setOutput("theorem not found");
    }
    return output_len;
}

// DEAD CODE: no caller in vessel/, site/, or src/vessel/public/ as of
// 2026-11-23. Kept for a future vessel theorem-list panel. Uses
// proof_status.displayLabel (status enum, Phase E). If you wire this,
// also harmonize axioms below with the same label style.
export fn heavenTheorems(_: u32) u32 {
    var buf: [4096]u8 = undefined;
    var pos: usize = 0;
    const header1 = "=== Axioms ===\n";
    @memcpy(buf[pos .. pos + header1.len], header1);
    pos += header1.len;
    for (0..axiom_count) |i| {
        const e = axiom_list[i];
        const pre = " [AXIOM] axiom ";
        @memcpy(buf[pos .. pos + pre.len], pre);
        pos += pre.len;
        @memcpy(buf[pos .. pos + e.name_len], e.name[0..e.name_len]);
        pos += e.name_len;
        buf[pos] = ':';
        pos += 1;
        buf[pos] = ' ';
        pos += 1;
        @memcpy(buf[pos .. pos + e.stmt_len], e.stmt[0..e.stmt_len]);
        pos += e.stmt_len;
        buf[pos] = '\n';
        pos += 1;
    }
    const header2 = "\n=== Theorems ===\n";
    @memcpy(buf[pos .. pos + header2.len], header2);
    pos += header2.len;
    for (0..proof_count) |i| {
        const e = proof_list[i];
        const label = proof_status.displayLabel(e.status);
        buf[pos] = 32;
        pos += 1;
        @memcpy(buf[pos .. pos + label.len], label);
        pos += label.len;
        buf[pos] = 32;
        pos += 1;
        @memcpy(buf[pos .. pos + e.name_len], e.name[0..e.name_len]);
        pos += e.name_len;
        buf[pos] = ':';
        pos += 1;
        buf[pos] = ' ';
        pos += 1;
        @memcpy(buf[pos .. pos + e.stmt_len], e.stmt[0..e.stmt_len]);
        pos += e.stmt_len;
        buf[pos] = '\n';
        pos += 1;
    }
    setOutput(buf[0..pos]);
    return output_len;
}

export fn getWasmCommands() u32 {
    var fbs = std.io.fixedBufferStream(&output_buf);
    const writer = fbs.writer();

    inline for (cmd_list.commands) |cmd| {
        if (cmd.target != .native_only) {
            writer.print("{s} ", .{cmd.name}) catch break;
        }
    }

    output_len = @intCast(fbs.getWritten().len);
    return output_len;
}

pub fn enableLowering(self: *Heaven, v: bool) void {
    self.use_lowering = v;
}

export fn dispatch(cmd_len: u32, arg_len: u32) u32 {
    const cmd = checkedInput(cmd_len) orelse { setOutput("invalid input range"); return 5; };
    const args = checkedInputRange(cmd_len, arg_len) orelse { setOutput("invalid input range"); return 5; };
    const full_input = input_buf[0 .. cmd.len + args.len];

    // ─── Formes qui doivent passer par heaven.eval (aligné sur --run-test) ───
    const needs_heaven =
        std.mem.startsWith(u8, full_input, "test \"") or
        std.mem.startsWith(u8, full_input, "test ") or
        std.mem.startsWith(u8, full_input, "assert_eq ") or
        std.mem.startsWith(u8, full_input, "assert_err ") or
        std.mem.startsWith(u8, full_input, "handle ") or
        std.mem.startsWith(u8, full_input, "let linear ") or
        std.mem.startsWith(u8, full_input, "let erased ") or
        std.mem.startsWith(u8, full_input, "let many ") or
        std.mem.startsWith(u8, full_input, "derive ") or
        (full_input.len > 0 and full_input[0] == '(');

    if (needs_heaven) {
        if (heaven) |h| {
            h.engine.fuel = 1_000_000;
            const result = h.eval(full_input) catch |err| {
                var buf: [128]u8 = undefined;
                const msg = std.fmt.bufPrint(&buf, "error: {s}", .{@errorName(err)}) catch "error";
                setOutput(msg);
                return @intCast(msg.len);
            };
            defer allocator.free(result);
            setOutput(result);
            return output_len;
        }
    }

    // ─── Commandes shell (:q, :help, ...) ───
    if (full_input.len > 0 and full_input[0] == ':') {
        if (cmds) |*c| {
            const result = c.eval(full_input) catch |err| {
                var buf: [128]u8 = undefined;
                const msg = std.fmt.bufPrint(&buf, "Commands.eval error: {s}", .{@errorName(err)}) catch "error";
                setOutput(msg);
                return @intCast(msg.len);
            };
            defer allocator.free(result);
            setOutput(result);
            return output_len;
        }
    }

    // ─── Reste → Commands.eval (double, triple, latex, theorem, prove, ...) ───
    if (cmds) |*c| {
        const result = c.eval(full_input) catch |err| {
            var buf: [128]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, "Commands.eval error: {s}", .{@errorName(err)}) catch "error";
            setOutput(msg);
            return @intCast(msg.len);
        };
        defer allocator.free(result);
        setOutput(result);
        return output_len;
    }

    // ─── Fallback : évaluateur brut ───
    var h = heaven orelse return 0;
    h.engine.fuel = 1_000_000;
    const res = h.eval(full_input) catch {
        setOutput("()");
        return 2;
    };
    defer allocator.free(res);
    setOutput(res);
    return output_len;
}

export fn getBuildTimestamp() u32 {
    return @intCast(build_options.build_timestamp);
}

// ═══════════════════════════════════════════════════════════
// BUFFER STATIQUE POUR PAYLOADS RÉSEAU
// ═══════════════════════════════════════════════════════════

var payload_buffer: [1048576]u8 = undefined;
var payload_offset: usize = 0;

export fn get_payload_buffer(size: usize) u32 {
    // Zero-sized and oversized requests have no writable payload range.
    if (size == 0 or size > payload_buffer.len) return 0;

    // Subtraction avoids overflow in payload_offset + size.
    if (payload_offset > payload_buffer.len or size > payload_buffer.len - payload_offset) {
        payload_offset = 0;
    }

    const ptr = @intFromPtr(&payload_buffer[payload_offset]);
    payload_offset += size;
    return @intCast(ptr);
}

// ═══════════════════════════════════════════════════════════
// NETWORK MESSAGE PROCESSING (appelé par JS)
// ═══════════════════════════════════════════════════════════


export fn process_network_messages() u32 {
    var count: u32 = 0;
    const alloc = platform.allocator;

    while (true) {
        const msg_id = js_env.js_drain_message_queue();
        if (msg_id == 0) break;

        var peer_id_buf: [16]u8 = undefined;
        js_env.js_get_peer_id(msg_id, &peer_id_buf);
        const msg_type = js_env.js_get_msg_type(msg_id);
        const payload_ptr = js_env.js_get_payload_ptr(msg_id);
        const payload_len = js_env.js_get_payload_len(msg_id);

        if (payload_ptr > 0 and payload_len > 0 and payload_len <= payload_buffer.len) {
            const payload = @as([*]const u8, @ptrFromInt(payload_ptr))[0..payload_len];
            const peer_id: []const u8 = &peer_id_buf;

            switch (msg_type) {
                2 => handlers.handleEGraphSync(alloc, peer_id, payload, &global_egraph, &global_store) catch |err| {
                    platform.io.print("egraph_sync failed: {}\n", .{err});
                },
                3 => handlers.handleProofRequest(alloc, peer_id, payload, &global_egraph, &global_store) catch {},
                5 => handlers.handleWorkStealRequest(alloc, peer_id, payload, &global_egraph, &global_store) catch {},
                else => {},
            }

            count += 1;
        }

        js_env.js_free_message(msg_id);
    }

    return count;
}

fn logError(msg: []const u8) void {
    js_env.js_console_log(msg.ptr, msg.len);
}

// ═══════════════════════════════════════════════════════════
// SWARM INITIALIZATION
// ═══════════════════════════════════════════════════════════

var swarm_initialized = false;

export fn init_swarm() void {
    if (swarm_initialized) return;

    const log_msg = "Initializing swarm runtime...";
    js_env.js_console_log(log_msg.ptr, log_msg.len);

    const alloc = platform.allocator;

    global_store = expr_mod.Store.init(alloc);
    global_egraph = egraph_mod.EGraph.init(&global_store, alloc);

    swarm_initialized = true;

    const success_msg = "Swarm runtime initialized";
    js_env.js_console_log(success_msg.ptr, success_msg.len);
}

// ═══════════════════════════════════════════════════════════
// SWARM TICK LOOP (appelée à chaque frame par requestAnimationFrame)
// ═══════════════════════════════════════════════════════════

var tick_count: u64 = 0;
const TICK_BUDGET_MS: u64 = 16;
const MAX_MESSAGES_PER_TICK: u32 = 10;

export fn tick_swarm() void {
    const start_time = platform.time.milliTimestamp();
    _ = start_time;

    // PHASE 1 : Messages réseau
    var messages_processed: u32 = 0;
    while (true) {
        if (messages_processed >= MAX_MESSAGES_PER_TICK) break;

        const msg_id = js_env.js_drain_message_queue();
        if (msg_id == 0) break;

        var peer_id_buf: [16]u8 = undefined;
        js_env.js_get_peer_id(msg_id, &peer_id_buf);
        const msg_type = js_env.js_get_msg_type(msg_id);
        const payload_ptr = js_env.js_get_payload_ptr(msg_id);
        const payload_len = js_env.js_get_payload_len(msg_id);

        if (payload_ptr > 0 and payload_len > 0 and payload_len <= payload_buffer.len) {
            const payload = @as([*]const u8, @ptrFromInt(payload_ptr))[0..payload_len];
            const peer_id: []const u8 = &peer_id_buf;

            const alloc = platform.allocator;
            switch (msg_type) {
                2 => handlers.handleEGraphSync(alloc, peer_id, payload, &global_egraph, &global_store) catch |err| {
                    platform.io.print("egraph_sync failed: {}\n", .{err});
                },
                3 => handlers.handleProofRequest(alloc, peer_id, payload, &global_egraph, &global_store) catch {},
                5 => handlers.handleWorkStealRequest(alloc, peer_id, payload, &global_egraph, &global_store) catch {},
                else => {},
            }

            messages_processed += 1;
        }

        js_env.js_free_message(msg_id);
    }

    // PHASE 2 : Saturation EGraph avec budget
    if (swarm_initialized) {
        const alloc = platform.allocator;
        var rewriter = egraph_rewriter.Rewriter.init(&global_egraph, &global_store, alloc);
        const merges = rewriter.saturate(1) catch 0;
        if (merges > 0) {
            // Des fusions ont eu lieu, notifier les pairs éventuellement
        }
    }

    // PHASE 3 : Diffuser les demandes de preuve en attente
    if (heaven) |h| {
        if (h.pending_proof_request) |msg| {
            const alloc = platform.allocator;
            if (pending_proof_request_global) |old| alloc.free(old);
            const len = msg.len;
            const copy = alloc.alloc(u8, len) catch {
                alloc.free(msg);
                h.pending_proof_request = null;
                return;
            };
            @memcpy(copy, msg);
            pending_proof_request_global = copy;
            alloc.free(msg);
            h.pending_proof_request = null;
        }
    }

    // PHASE 3 : Diffuser les demandes de preuve en attente
    if (pending_proof_request_global) |msg| {
        js_env.js_broadcast_proof_request(msg.ptr, msg.len);
        platform.allocator.free(msg);
        pending_proof_request_global = null;
    }

    tick_count += 1;
}

export fn debug_egraph() void {
    const msg = "=== EGraph Debug ===";
    js_env.js_console_log(msg.ptr, msg.len);

    var buf: [256]u8 = undefined;

    const class_count = global_egraph.classes.items.len;
    const msg1 = std.fmt.bufPrint(&buf, "Classes: {}", .{class_count}) catch "error";
    js_env.js_console_log(msg1.ptr, msg1.len);

    const node_count = global_store.nodes.items.len;
    const msg2 = std.fmt.bufPrint(&buf, "Store nodes: {}", .{node_count}) catch "error";
    js_env.js_console_log(msg2.ptr, msg2.len);

    var i: usize = 0;
    while (i < class_count) : (i += 1) {
        if (global_egraph.extract(i, null)) |id| {
            const msg3 = std.fmt.bufPrint(&buf, "Class {} -> expr {}", .{ i, id }) catch "error";
            js_env.js_console_log(msg3.ptr, msg3.len);
        } else {
            const msg4 = std.fmt.bufPrint(&buf, "Class {} -> (empty)", .{i}) catch "error";
            js_env.js_console_log(msg4.ptr, msg4.len);
        }
    }
}

var pending_proof_request_global: ?[]const u8 = null;

export fn get_pending_proof_request_ptr() u32 {
    if (pending_proof_request_global) |req| {
        return @intCast(@intFromPtr(req.ptr));
    }
    return 0;
}

export fn get_pending_proof_request_len() u32 {
    if (pending_proof_request_global) |req| {
        return @intCast(req.len);
    }
    return 0;
}

export fn clear_pending_proof_request() void {
    if (pending_proof_request_global) |req| {
        platform.allocator.free(req);
        pending_proof_request_global = null;
    }
}

// ═══════════════════════════════════════════════════════════
// PENDING RESPONSE (bridge WASM → JS pour BroadcastChannel)
// ═══════════════════════════════════════════════════════════

var pending_response: ?[]u8 = null;
var pending_peer_id: [16]u8 = undefined;

export fn send_work_steal_response(peer_id_ptr: [*]const u8, peer_id_len: usize, data_ptr: [*]const u8, data_len: usize) void {
    // The peer identifier is a fixed 16-byte field. Reject undersized IDs and
    // unbounded payload requests before dereferencing either external pointer.
    if (peer_id_len < pending_peer_id.len or data_len == 0 or data_len > payload_buffer.len) return;

    const alloc = platform.allocator;
    const data_copy = alloc.alloc(u8, data_len) catch return;
    @memcpy(data_copy, data_ptr[0..data_len]);
    @memcpy(&pending_peer_id, peer_id_ptr[0..pending_peer_id.len]);

    if (pending_response) |old| alloc.free(old);
    pending_response = data_copy;
}

export fn get_pending_response_ptr() u32 {
    if (pending_response) |resp| {
        return @intCast(@intFromPtr(resp.ptr));
    }
    return 0;
}

export fn get_pending_response_len() u32 {
    if (pending_response) |resp| {
        return @intCast(resp.len);
    }
    return 0;
}

export fn get_pending_peer_id_ptr() u32 {
    return @intCast(@intFromPtr(&pending_peer_id));
}

export fn clear_pending_response() void {
    if (pending_response) |resp| {
        platform.allocator.free(resp);
        pending_response = null;
    }
}

// ═══════════════════════════════════════════════════════════
// EGRAPH STATE SERIALIZATION (pour IndexedDB)
// ═══════════════════════════════════════════════════════════

var serialized_state: ?[]u8 = null;

/// Adds one class header and its member IDs without integer overflow.
fn checkedAddEgraphClassSize(total: usize, member_count: usize) ?usize {
    const member_bytes = std.math.mul(usize, member_count, 4) catch return null;
    const class_bytes = std.math.add(usize, 4, member_bytes) catch return null;
    return std.math.add(usize, total, class_bytes) catch return null;
}

/// v1 omits Store side tables, source spans and EGraph indexes.
/// Refuse to export states that would silently lose information on restore.
const EGRAPH_SNAPSHOT_MAGIC: u32 = 0x53474548; // "HEGS" on the wire (little-endian)
const EGRAPH_SNAPSHOT_VERSION: u16 = 1;
const EGRAPH_SNAPSHOT_FLAGS: u16 = 0;

fn isEgraphSnapshotV1Representable(store: *const expr_mod.Store, graph: *const egraph_mod.EGraph) bool {
    // v1 omits the Store's literal and symbol tables, so even scalar nodes
    // cannot be reconstructed safely from payload/aux alone.
    if (store.nodes.items.len != 0) return false;
    if (store.pool.items.len != 0 or
        store.lits.items.len != 0 or
        store.function_signatures.items.len != 0 or
        store.interner.list.items.len != 0 or
        store.interner.map.count() != 0) return false;
    if (graph.classes.items.len != 0 or
        graph.uf.parent.items.len != 0 or
        graph.uf.rank.items.len != 0 or
        graph.node_to_class.count() != 0 or
        graph.hashcons.count() != 0 or
        graph.proofs.items.len != 0) return false;
    return true;
}

test "EGraph v1 snapshot rejects omitted Store and graph state" {
    var store = expr_mod.Store.init(std.testing.allocator);
    defer store.deinit();
    var graph = egraph_mod.EGraph.init(&store, std.testing.allocator);
    defer graph.deinit();

    try std.testing.expect(isEgraphSnapshotV1Representable(&store, &graph));

    try store.addNode(.{ .tag = .unit_lit, .payload = 0, .aux = 0, .span_a = expr_mod.Span.EMPTY, .span_b = expr_mod.Span.EMPTY });
    try std.testing.expect(!isEgraphSnapshotV1Representable(&store, &graph));
    store.nodes.clearRetainingCapacity();

    try store.pool.append(store.allocator, 0);
    try std.testing.expect(!isEgraphSnapshotV1Representable(&store, &graph));
    store.pool.clearRetainingCapacity();

    try store.lits.append(store.allocator, .{ .unit = {} });
    try std.testing.expect(!isEgraphSnapshotV1Representable(&store, &graph));
    store.lits.clearRetainingCapacity();

    try store.interner.intern("snapshot-symbol");
    try std.testing.expect(!isEgraphSnapshotV1Representable(&store, &graph));
    store.interner.map.clearRetainingCapacity();
    store.interner.list.clearRetainingCapacity();

    try graph.classes.append(graph.allocator, egraph_mod.EClass.init(graph.allocator));
    try std.testing.expect(!isEgraphSnapshotV1Representable(&store, &graph));
    graph.classes.clearRetainingCapacity();

    try graph.uf.parent.append(graph.allocator, 0);
    try std.testing.expect(!isEgraphSnapshotV1Representable(&store, &graph));
}

/// Returns the exact v1 wire size, or null on arithmetic overflow.
fn checkedEgraphSnapshotSize(node_count: usize, classes: []const egraph_mod.EClass) ?usize {
    var total: usize = 16; // magic + version + flags + two counts
    const node_bytes = std.math.mul(usize, node_count, 9) catch return null;
    total = std.math.add(usize, total, node_bytes) catch return null;
    for (classes) |class| {
        total = checkedAddEgraphClassSize(total, class.nodes.items.len) orelse return null;
    }
    return total;
}

test "checkedEgraphSnapshotSize computes exact v1 framing" {
    const ids_a = [_]expr_mod.Id{ 1, 2 };
    const ids_b = [_]expr_mod.Id{3};
    const classes = [_]egraph_mod.EClass{
        .{ .nodes = .{ .items = @constCast(ids_a[0..]) }, .allocator = std.testing.allocator },
        .{ .nodes = .{ .items = @constCast(ids_b[0..]) }, .allocator = std.testing.allocator },
    };
    try std.testing.expectEqual(@as(?usize, 16 + 9 * 3 + 4 + 4 * 2 + 4 + 4), checkedEgraphSnapshotSize(3, &classes));
    try std.testing.expectEqual(@as(?usize, 16), checkedEgraphSnapshotSize(0, &.{}));
}

test "checkedEgraphSnapshotSize rejects arithmetic overflow" {
    try std.testing.expectEqual(@as(?usize, null), checkedAddEgraphClassSize(8, std.math.maxInt(usize)));
    try std.testing.expectEqual(@as(?usize, null), checkedEgraphSnapshotSize(std.math.maxInt(usize), &.{}));
}

export fn get_egraph_state_ptr() u32 {
    const alloc = platform.allocator;

    // v1 is intentionally fail-closed: its wire schema cannot encode side tables,
    // spans or EGraph indexes, so never publish a lossy snapshot.
    if (!isEgraphSnapshotV1Representable(&global_store, &global_egraph)) return 0;

    // The wire format uses u32 counts and a fixed 64 KiB output buffer.
    // Reject unrepresentable counts before any narrowing cast.
    if (global_store.nodes.items.len > std.math.maxInt(u32) or
        global_egraph.classes.items.len > std.math.maxInt(u32)) return 0;
    for (global_egraph.classes.items) |eclass| {
        if (eclass.nodes.items.len > std.math.maxInt(u32)) return 0;
    }
    const encoded_len = checkedEgraphSnapshotSize(
        global_store.nodes.items.len,
        global_egraph.classes.items,
    ) orelse return 0;
    // Preflight the complete wire size: avoid serializing a prefix that can
    // never fit in the fixed output buffer.
    if (encoded_len > 65536) return 0;

    var buf: [65536]u8 = undefined;
    var fbs = std.io.fixedBufferStream(&buf);
    const writer = fbs.writer();

    writer.writeInt(u32, EGRAPH_SNAPSHOT_MAGIC, .little) catch return 0;
    writer.writeInt(u16, EGRAPH_SNAPSHOT_VERSION, .little) catch return 0;
    writer.writeInt(u16, EGRAPH_SNAPSHOT_FLAGS, .little) catch return 0;
    writer.writeInt(u32, @intCast(global_store.nodes.items.len), .little) catch return 0;

    for (global_store.nodes.items) |node| {
        writer.writeByte(@intFromEnum(node.tag)) catch return 0;
        writer.writeInt(u32, node.payload, .little) catch return 0;
        writer.writeInt(u32, node.aux, .little) catch return 0;
    }

    writer.writeInt(u32, @intCast(global_egraph.classes.items.len), .little) catch return 0;

    for (global_egraph.classes.items) |eclass| {
        writer.writeInt(u32, @intCast(eclass.nodes.items.len), .little) catch return 0;
        for (eclass.nodes.items) |node_id| {
            writer.writeInt(u32, node_id, .little) catch return 0;
        }
    }

    const data = fbs.getWritten();
    const copy = alloc.alloc(u8, data.len) catch return 0;
    @memcpy(copy, data);
    if (serialized_state) |old| alloc.free(old);
    serialized_state = copy;

    return @intCast(@intFromPtr(copy.ptr));
}

export fn get_egraph_state_len() u32 {
    if (serialized_state) |state| {
        return @intCast(state.len);
    }
    return 0;
}

export fn restore_egraph_state(data_ptr: [*]const u8, data_len: u32) void {
    // Parse and validate the complete snapshot into temporary ownership first.
    // No global state is changed unless parsing and all capacity reservations succeed.
    if (data_len < 16 or data_len > 65536) return;
    // v1 class member IDs are snapshot-local. Appending them to a populated
    // Store would silently reinterpret those IDs and leave EGraph indexes stale.
    // Until restore can rebuild every Store/EGraph index, accept only a fresh graph.
    if (global_store.nodes.items.len != 0 or
        global_store.pool.items.len != 0 or
        global_store.lits.items.len != 0 or
        global_store.function_signatures.items.len != 0 or
        global_store.interner.list.items.len != 0 or
        global_store.interner.map.count() != 0 or
        global_egraph.classes.items.len != 0 or
        global_egraph.uf.parent.items.len != 0 or
        global_egraph.uf.rank.items.len != 0 or
        global_egraph.node_to_class.count() != 0 or
        global_egraph.hashcons.count() != 0 or
        global_egraph.proofs.items.len != 0) return;
    const data = data_ptr[0..@as(usize, @intCast(data_len))];
    var fbs = std.io.fixedBufferStream(data);
    const reader = fbs.reader();
    const alloc = global_store.allocator;

    const magic = reader.readInt(u32, .little) catch return;
    if (magic != EGRAPH_SNAPSHOT_MAGIC) return;
    const version = reader.readInt(u16, .little) catch return;
    if (version != EGRAPH_SNAPSHOT_VERSION) return;
    const flags = reader.readInt(u16, .little) catch return;
    if (flags != EGRAPH_SNAPSHOT_FLAGS) return;

    const store_count = reader.readInt(u32, .little) catch return;
    // Each serialized node occupies exactly nine bytes.
    if (@as(u64, store_count) * 9 > data_len - 16) return;

    var new_nodes: std.ArrayListUnmanaged(expr_mod.Node) = .empty;
    defer new_nodes.deinit(alloc);
    new_nodes.ensureTotalCapacity(alloc, store_count) catch return;

    var i: u32 = 0;
    while (i < store_count) : (i += 1) {
        const raw_tag = reader.readByte() catch return;
        const tag = std.meta.intToEnum(expr_mod.Tag, raw_tag) catch return;
        const payload = reader.readInt(u32, .little) catch return;
        const aux = reader.readInt(u32, .little) catch return;
        new_nodes.appendAssumeCapacity(.{
            .tag = tag,
            .payload = payload,
            .aux = aux,
            .span_a = expr_mod.Span.EMPTY,
            .span_b = expr_mod.Span.EMPTY,
        });
    }

    const class_count = reader.readInt(u32, .little) catch return;
    const class_header_remaining = data.len - (fbs.getPos() catch return);
    if (@as(u64, class_count) * 4 > class_header_remaining) return;
    var new_classes: std.ArrayListUnmanaged(egraph_mod.EClass) = .empty;
    defer {
        for (new_classes.items) |*class| class.deinit();
        new_classes.deinit(alloc);
    }
    new_classes.ensureTotalCapacity(alloc, class_count) catch return;

    var j: u32 = 0;
    while (j < class_count) : (j += 1) {
        const node_count = reader.readInt(u32, .little) catch return;
        // Every class member requires four bytes. Reject impossible counts
        // before reserving memory or iterating attacker-controlled values.
        const remaining = data.len - (fbs.getPos() catch return);
        if (@as(u64, node_count) * 4 > remaining) return;

        var eclass = egraph_mod.EClass.init(alloc);
        var transferred = false;
        defer if (!transferred) eclass.deinit();
        eclass.nodes.ensureTotalCapacity(alloc, node_count) catch return;
        var k: u32 = 0;
        while (k < node_count) : (k += 1) {
            const node_id = reader.readInt(u32, .little) catch return;
            if (node_id >= store_count) return;
            eclass.nodes.appendAssumeCapacity(node_id);
        }
        new_classes.appendAssumeCapacity(eclass);
        transferred = true;
    }

    // Reject trailing bytes so snapshots have one canonical framing.
    if ((fbs.getPos() catch return) != data.len) return;

    const total_nodes = std.math.add(usize, global_store.nodes.items.len, new_nodes.items.len) catch return;
    const total_classes = std.math.add(usize, global_egraph.classes.items.len, new_classes.items.len) catch return;
    global_store.nodes.ensureTotalCapacity(alloc, total_nodes) catch return;
    global_egraph.classes.ensureTotalCapacity(alloc, total_classes) catch return;

    global_store.nodes.appendSliceAssumeCapacity(new_nodes.items);
    global_egraph.classes.appendSliceAssumeCapacity(new_classes.items);
    // Ownership of each EClass.nodes allocation moved to global_egraph.
    new_classes.items.len = 0;

    platform.io.print("Restored {} store nodes, {} egraph classes\n", .{ store_count, class_count });
}
// ═══════════════════════════════════════════════════════════
// METRICS EXPORT (pour le dashboard)
// ═══════════════════════════════════════════════════════════

var total_messages_processed: u64 = 0;
var messages_by_type = [_]u64{0} ** 7;

var metrics_json_buffer: [1024]u8 = undefined;
var metrics_json_len: u32 = 0;

export fn get_metrics_json() u32 {
    var fbs = std.io.fixedBufferStream(&metrics_json_buffer);
    const writer = fbs.writer();

    writer.print(
        \\{{"egraph_classes":{},"store_nodes":{},"messages_count":{},"messages_by_type":{{"egraph_sync":{},"work_steal_request":{},"work_steal_response":{},"proof_request":{},"proof_result":{}}}}}
    , .{
        global_egraph.classes.items.len,
        global_store.nodes.items.len,
        total_messages_processed,
        messages_by_type[2],
        messages_by_type[5],
        messages_by_type[6],
        messages_by_type[3],
        messages_by_type[4],
    }) catch {
        metrics_json_len = 0;
        return 0;
    };

    metrics_json_len = @intCast(fbs.getPos() catch 0);

    return @intCast(@intFromPtr(&metrics_json_buffer));
}

export fn get_metrics_json_len() u32 {
    return metrics_json_len;
}

const heaven_keywords = [_][]const u8{
    "theorem ",  "prove ", "transform ", "let ",     "fun ",
    "simplify ", "type ",  "latex ",     "derive ",  "integrate ",
    "solve ",    "help",   "stats",      "theorems", "load ",
};

export fn getCompletions(prefix_ptr: [*]const u8, prefix_len: u32) u32 {
    if (prefix_len > input_buf.len) {
        setOutput("completion prefix too large");
        return 0;
    }
    const prefix = prefix_ptr[0..@as(usize, @intCast(prefix_len))];
    var buf_len: usize = 0;

    for (heaven_keywords) |kw| {
        if (std.mem.startsWith(u8, kw, prefix)) {
            // On ajoute un espace séparateur si ce n'est pas le premier mot
            const space_needed = if (buf_len == 0) kw.len else kw.len + 1;
            if (buf_len + space_needed >= output_buf.len) break;

            if (buf_len > 0) {
                output_buf[buf_len] = ' ';
                buf_len += 1;
            }
            @memcpy(output_buf[buf_len .. buf_len + kw.len], kw);
            buf_len += kw.len;
        }
    }

    output_len = @intCast(buf_len);
    return output_len;
}

export fn wasm_entry_process_input(ptr: [*]const u8, len: usize) void {
    if (len == 0 or len > input_buf.len) return;
    const data = ptr[0..len];
    if (heaven) |h| {
        // Appelez ici la fonction de votre moteur qui traite les données
        // Si vous voulez traiter cela comme une commande, utilisez dispatch :
        _ = h.eval(data) catch {
            platform.io.print("Input error", .{});
            return;
        };
    }
}


export fn set_debug_logging(enabled: bool) void {
    simplify_engine.log_saturation = enabled;
}
