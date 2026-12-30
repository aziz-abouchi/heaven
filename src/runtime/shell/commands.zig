const std = @import("std");
const Shell = @import("init.zig").Shell;
const triple_store_lib = @import("triple_store");
const session_lib = @import("../../runtime/session.zig");
const eval = @import("eval.zig");
const utils = @import("utils.zig");
const algo_catalog_lib = @import("algo_catalog");
const cmd_list = @import("commands_list.zig");
const platform = @import("platform");
const engine_expr = @import("engine_expr");
const universal_translator = @import("universal_translator");
const profiler_mod = @import("profiler");
const heaven_expr_mod = @import("heaven_expr");

const QV = struct { name: []const u8, id: u32 };

pub fn cmdAsk(self: *Shell, query_str: []const u8) void {
    if (query_str.len == 0) return;
    self.prolog.loadFromMatrix(self.matrix) catch |err| {
        platform.debug.print("prolog load error: {s}\n", .{@errorName(err)});
        return;
    };
    const parsed = self.prolog.parseAtom(query_str) orelse return;

    var solutions = self.prolog.solve(parsed, self.allocator);
    defer solutions.deinit(self.allocator);

    if (solutions.items.len == 0) {
        platform.debug.print("  Aucune solution.\n", .{});
        return;
    }

    var seen: [64][256]u8 = undefined;
    var seen_len: [64]usize = undefined;
    var num_seen: usize = 0;

    var displayed: u32 = 0;
    for (solutions.items) |sol| {
        var res_buf: [256]u8 = undefined;
        var res_pos: usize = 0;
        var first = true;
        var vi: u8 = 0;
        while (vi < parsed.arity) : (vi += 1) {
            const arg2 = parsed.args[vi];
            if (arg2.len > 0 and arg2[0] >= 'A' and arg2[0] <= 'Z') {
                const resolved2 = sol.resolve(arg2);
                if (resolved2.len > 0 and resolved2[0] >= 'A' and resolved2[0] <= 'Z') continue;
                if (!first and res_pos < 254) {
                    res_buf[res_pos] = ',';
                    res_buf[res_pos + 1] = ' ';
                    res_pos += 2;
                }
                const entry = std.fmt.bufPrint(res_buf[res_pos..], "{s}={s}", .{ arg2, resolved2 }) catch break;
                res_pos += entry.len;
                first = false;
            }
        }
        if (first) {
            const t = "true";
            @memcpy(res_buf[0..t.len], t);
            res_pos = t.len;
        }

        var is_dup = false;
        for (0..num_seen) |si| {
            if (seen_len[si] == res_pos and std.mem.eql(u8, seen[si][0..seen_len[si]], res_buf[0..res_pos])) {
                is_dup = true;
                break;
            }
        }
        if (is_dup) continue;
        if (num_seen < 64) {
            @memcpy(seen[num_seen][0..res_pos], res_buf[0..res_pos]);
            seen_len[num_seen] = res_pos;
            num_seen += 1;
        }

        displayed += 1;
        platform.debug.print(" #{d}: {s}\n", .{ displayed, res_buf[0..res_pos] });
        if (displayed >= 20) break;
    }
}

pub fn cmdHandleLine(self: *Shell, line: []const u8) void {
    self.ingestor.ingest("repl.hvn", line) catch {};
}

pub fn cmdMemo(self: *Shell, subcmd: []const u8) void {
    if (std.mem.eql(u8, subcmd, "clear")) self.memo.clearAndFree();
}

pub fn cmdInfer(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const result = self.heaven.typeOf(input) catch {
        platform.debug.print(" cannot infer type\n", .{});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s} : {s} (inferred)\n", .{ input, result });
}

pub fn cmdSkill(self: *Shell, input: []const u8) void {
    const result = self.heaven.evalSkill(input) catch return;
    defer self.allocator.free(result);
    platform.debug.print("{s}\n", .{result});
}

pub fn cmdProve(self: *Shell, input: []const u8) void {
    const result = self.heaven.evalProve(input) catch return;
    defer self.allocator.free(result);
    platform.debug.print("{s}\n", .{result});
}

pub fn cmdType(self: *Shell, args: []const u8) void {
    const result = self.heaven.evalTypeExpr(args) catch |err| {
        platform.debug.print(" type error: {}\n", .{err});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s} : {s}\n", .{ args, result });
}

pub fn cmdStats(self: *Shell) void {
    const s = self.matrix.getStats();
    platform.debug.print("Matrix: {d} nodes, {d} symbols | Prolog: {d} clauses\n", .{ s.nodes, s.symbols, self.prolog.clauses.items.len });
}

pub fn cmdTrace(self: *Shell, name: []const u8) void {
    if (name.len == 0) return;
    if (self.matrix.findSymbol(name)) |id| {
        self.matrix.printTrace(id);
    }
}

pub fn cmdQuery(self: *Shell, name: []const u8) void {
    // TODO(stub): query KB pour les faits de `name`. Voir _zig_debt.md.
    _ = self;
    _ = name;
}

pub fn cmdLoad(self: *Shell, input: []const u8) void {
    const path = std.mem.trim(u8, input, " \t");
    if (path.len == 0) {
        platform.debug.print("Usage: :load <file.hvn|file.ttl>\n", .{});
        return;
    }

    // Détection des fichiers Turtle (.ttl)
    const ext = platform.fs.path.extension(path);
    if (std.mem.eql(u8, ext, ".ttl")) {
        const file = platform.fs.cwd().openFile(path, .{}) catch |err| {
            platform.debug.print("error: cannot open {s}: {s}\n", .{ path, @errorName(err) });
            return;
        };
        defer file.close();
        const ttl_content = file.readToEndAlloc(self.allocator, 10 * 1024 * 1024) catch |err| {
            platform.debug.print("error: cannot read {s}: {s} (limit 10 MiB)\n", .{ path, @errorName(err) });
            return;
        };
        defer self.allocator.free(ttl_content);
        
        const count = self.triple_store.addTurtle(ttl_content) catch |err| {
            platform.debug.print("error: cannot import Turtle {s}: {s}\n", .{ path, @errorName(err) });
            return;
        };
        platform.debug.print("✓ loaded {d} triples from {s}\n", .{ count, path });
        return;
    }
    
    const source = platform.fs.cwd().readFileAlloc(self.allocator, path, 10 * 1024 * 1024) catch |err| {
        platform.debug.print("error: cannot read {s}: {s} (limit 10 MiB)\n", .{ path, @errorName(err) });
        return;
    };
    defer self.allocator.free(source);

    self.ingestor.ingest(path, source) catch |err| {
        platform.debug.print("error: cannot load {s}: {s}\n", .{ path, @errorName(err) });
        return;
    };
    self.prolog.loaded = false;
}

pub fn cmdRun(self: *Shell, arg: ?[]const u8) void {
    // TODO(stub): executer fichier .hvn. Voir _zig_debt.md.
    _ = self;
    _ = arg;
}

pub fn cmdInject(self: *Shell, code: []const u8) void {
    // TODO(stub): injecter code dans le REPL. Voir _zig_debt.md.
    _ = self;
    _ = code;
}

pub fn cmdTranspile(self: *Shell, arg: []const u8) void {
    const codegen_c = @import("codegen_c");
    var gen = codegen_c.CCodegen.init(self.allocator, self.matrix);
    defer gen.deinit();
    const code = if (arg.len > 0)
        gen.generateForFunction(arg) catch return
    else
        gen.generate() catch return;
    platform.debug.print("{s}\n", .{code});
}

pub fn cmdCompile(self: *Shell, arg: []const u8) void {
    const codegen_c = @import("codegen_c");
    var gen = codegen_c.CCodegen.init(self.allocator, self.matrix);
    defer gen.deinit();
    const fname = if (arg.len > 0) arg else "main";
    const code = if (arg.len > 0)
        gen.generateForFunction(fname) catch return
    else
        gen.generate() catch return;
    const out_file = platform.fs.cwd().createFile("heaven_out.c", .{}) catch return;
    defer out_file.close();
    out_file.writeAll(code) catch return;
}

pub fn cmdQuote(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const result = self.heaven.dumpAst(input) catch {
        platform.debug.print(" parse error\n", .{});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s}", .{result});
}

pub fn cmdLaTeX(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    self.heaven.ensureInit();
    const id = self.heaven.importExpr(input) catch {
        platform.debug.print(" parse error\n", .{});
        return;
    };
    const latex = self.heaven.toLaTeXInline(id) catch {
        platform.debug.print(" latex error\n", .{});
        return;
    };
    defer self.allocator.free(latex);
    platform.debug.print("$$ {s} $$\n", .{latex});
}

pub fn cmdExplain(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const result = self.heaven.explain(input) catch {
        platform.debug.print(" explain error\n", .{});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s}", .{result});
}

pub fn cmdDoc(self: *Shell) void {
    platform.debug.print("\n \xe2\x95\x90\xe2\x95\x90\xe2\x95\x90 Heaven Knowledge Base \xe2\x95\x90\xe2\x95\x90\xe2\x95\x90\n", .{});
    const kb_desc = self.heaven.describeKB() catch "?";
    defer self.allocator.free(kb_desc);
    platform.debug.print("{s}", .{kb_desc});
    platform.debug.print(" {d} Prolog clauses\n", .{self.prolog.clauses.items.len});
    // platform.debug.print(" {d} Kanren relations\n", .{self.kanren.relations.count()}); // Supprime avec le pipeline logique
    const s = self.matrix.getStats();
    platform.debug.print(" {d} Matrix nodes, {d} symbols\n\n", .{ s.nodes, s.symbols });
}

pub fn cmdLet(self: *Shell, input: []const u8) void {
    const full_input = std.fmt.allocPrint(self.allocator, "let {s}", .{input}) catch return;
    defer self.allocator.free(full_input);
    const result = self.heaven.eval(full_input) catch return;
    defer self.allocator.free(result);
    platform.debug.print("{s}\n", .{result});
}

pub fn cmdToC(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    self.heaven.ensureInit();

    const id = self.heaven.importExpr(input) catch {
        platform.debug.print("  parse error\n", .{});
        return;
    };

    const bind_id = self.heaven.store.bind("_expr", id) catch {
        platform.debug.print("  bind error\n", .{});
        return;
    };

    var ids_buf = [1]u32{bind_id};
    const code = self.heaven.toC(&ids_buf) catch {
        platform.debug.print("  codegen error\n", .{});
        return;
    };
    defer self.allocator.free(code);
    platform.debug.print("{s}\n", .{code});
}

const splitExprVar = @import("split_expr_var.zig").splitExprVar;

pub fn cmdDerive(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    // 2026-11-24: derive is first-class (magic (derive expr) in engine_expr.zig
    // uses deriveId with var=x). cmdDerive passes the full input, no split:
    // splitExprVar cut "x * sin x" into "x * sin" + "x", which derived x*sin
    // as x*<symbol sin> -> sin instead of sin(x) + x*cos(x).
    const id = self.heaven.deriveToId(input, "x") catch |err| {
        platform.debug.print(" derive error: {}\n", .{err});
        return;
    };
    const result = self.heaven.store.formatInfix(id, self.allocator) catch {
        platform.debug.print(" derive: format error\n", .{});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("d/dx({s}) = {s}\n", .{ input, result });
}

pub fn cmdSolve(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const result = self.heaven.solve(input, "x") catch {
        platform.debug.print(" solve error\n", .{});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s}\n", .{result});
}

pub fn cmdExpand(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const raw = self.heaven.expand(input) catch {
        platform.debug.print("  expand error\n", .{});
        return;
    };
    defer self.allocator.free(raw);
    const id = self.heaven.parseExpression(raw) catch {
        platform.debug.print("  expand: parse error\n", .{});
        return;
    };
    const result = self.heaven.store.formatInfix(id, self.allocator) catch {
        platform.debug.print("  expand: format error\n", .{});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("\xe2\x86\x92 {s}\n", .{result});
}

pub fn cmdIntegrate(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const raw = self.heaven.integrate(input, "x") catch {
        platform.debug.print(" integrate error\n", .{});
        return;
    };
    defer self.allocator.free(raw);
    const trimmed = if (std.mem.endsWith(u8, raw, " + C")) raw[0 .. raw.len - 4] else raw;
    const id = self.heaven.parseExpression(trimmed) catch {
        platform.debug.print(" integrate: parse error\n", .{});
        return;
    };
    const result = self.heaven.store.formatInfix(id, self.allocator) catch {
        platform.debug.print(" integrate: format error\n", .{});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("\xe2\x88\xab({s})dx = {s}\n", .{ input, result });
}

pub fn cmdPlot(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const result = self.heaven.plot(input, "x") catch {
        platform.debug.print("  plot error\n", .{});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s}", .{result});
}

pub fn cmdTheorem(self: *Shell, input: []const u8) void {
    const result = self.heaven.evalTheorem(input) catch return;
    defer self.allocator.free(result);
    platform.debug.print("{s}\n", .{result});

    const colon_pos = std.mem.indexOfScalar(u8, input, ':') orelse return;
    const name = std.mem.trim(u8, input[0..colon_pos], " ");
    const stmt = std.mem.trim(u8, input[colon_pos + 1 ..], " ");
    eval.bridgeTheoremToProofEnv(self, name, stmt);
}

pub fn cmdAxiom(self: *Shell, input: []const u8) void {
    if (std.mem.indexOf(u8, input, " : ")) |colon| {
        const name = std.mem.trim(u8, input[0..colon], " ");
        const stmt = std.mem.trim(u8, input[colon + 3 ..], " ");
        if (std.mem.indexOf(u8, stmt, " = ")) |eq| {
            const lhs_str = std.mem.trim(u8, stmt[0..eq], " ");
            const rhs_str = std.mem.trim(u8, stmt[eq + 3 ..], " ");
            self.heaven.ensureInit();
            const lhs = self.heaven.importExpr(lhs_str) catch return;
            const rhs = self.heaven.importExpr(rhs_str) catch return;
            self.proofs.axiom(name, stmt, lhs, rhs) catch return;
            session_lib.save(self.proofs, self.allocator) catch {};
            platform.debug.print("  \xe2\x9c\x93 axiom {s} assumed\n", .{name});
            return;
        }
    }
    platform.debug.print("  Usage: :axiom name : lhs = rhs\n", .{});
}

pub fn cmdProof(self: *Shell, input: []const u8) void {
    self.heaven.ensureInit();
    var tokens = std.mem.tokenizeScalar(u8, input, ' ');
    const name = tokens.next() orelse {
        platform.debug.print("  Usage: :proof <name> by [eval|simplify] (induction désactivé)\n", .{});
        return;
    };
    const by = tokens.next();
    if (by == null or !std.mem.eql(u8, by.?, "by")) {
        platform.debug.print("  Usage: :proof {s} by [eval|simplify] (induction désactivé)\n", .{name});
        return;
    }
    const method = tokens.next() orelse "eval";

    if (std.mem.eql(u8, method, "eval")) {
        const ok = self.proofs.verifyByEval(name, &self.heaven.engine, &self.heaven.store) catch false;
        if (ok) {
            platform.debug.print("  \xe2\x9c\x93 {s} evaluation succeeded (not kernel-certified)\n", .{name});
            session_lib.save(self.proofs, self.allocator) catch {};
        } else {
            platform.debug.print("  \xe2\x9c\x97 {s} evaluation did not establish equality\n", .{name});
        }
    } else if (std.mem.eql(u8, method, "simplify")) {
        const ok = self.proofs.verifyBySimplify(name, self.heaven) catch false;
        if (ok) {
            platform.debug.print("  \xe2\x9c\x93 {s} equality established by simplification (not kernel-certified)\n", .{name});
            session_lib.save(self.proofs, self.allocator) catch {};
        } else {
            platform.debug.print("  \xe2\x9c\x97 {s} simplification did not establish equality\n", .{name});
        }
    } else if (std.mem.eql(u8, method, "induction")) {
        platform.debug.print("  [DISABLED] verifyByInduction does not construct a proof term for the exact goal.\n", .{});
        return;
    } else {
        platform.debug.print("  Unknown method: {s}. Try: eval, simplify\n", .{method});
    }
}

fn cmdSkillWithInduction(self: *Shell, skill_name: []const u8, induction_var: []const u8) void {
    _ = induction_var;
    // Délègue à la route moderne `skill <name>` (Heaven.evalSkill).
    var buf: [256]u8 = undefined;
    const src = std.fmt.bufPrint(&buf, "skill {s}", .{skill_name}) catch return;
    const result = self.heaven.evalSkill(src) catch |err| {
        platform.debug.print("  Erreur skill: {s}\n", .{@errorName(err)});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s}\n", .{result});
    if (std.mem.startsWith(u8, result, "✓")) {
        session_lib.save(self.proofs, self.allocator) catch {};
    }
}

pub fn cmdTheorems(self: *Shell) void {
    // 2026-11-16: bridge to ProofCore (the real one), not ProofEnv (stub).
    // ProofEnv.formatAll is a placeholder returning "ProofEnv: stub".
    // The Phase D.1 displayLabel changes live in ProofCore.formatAll,
    // so :theorems must call that, not ProofEnv.
    if (self.heaven.proof_core_inst) |pc| {
        const s = pc.formatAll(self.allocator) catch return;
        defer self.allocator.free(s);
        platform.debug.print("{s}", .{s});
    } else {
        // Fallback to stub for environments where proof_core is not wired.
        const s = self.proofs.formatAll(self.allocator) catch return;
        defer self.allocator.free(s);
        platform.debug.print("{s}", .{s});
    }
}

pub fn cmdSpawn(self: *Shell, input: []const u8) void {
    if (input.len == 0) {
        platform.debug.print(" Usage: :spawn <expr> e.g. :spawn fib 30\n", .{});
        return;
    }
    if (self.green.eval_fn == null) {
        self.green.eval_fn = &utils.greenEvalAdapter;
    }
    const id = self.green.spawn(input) catch {
        platform.debug.print(" (spawn error)\n", .{});
        return;
    };
    platform.debug.print(" [GT-{d}] spawned: {s}\n", .{ id, input });
}

pub fn cmdThreads(self: *Shell, _: []const u8) void {
    const status = self.green.formatStatus(self.allocator) catch return;
    defer self.allocator.free(status);
    platform.debug.print("{s}", .{status});
}

pub fn cmdAwait(self: *Shell, input: []const u8) void {
    const id = std.fmt.parseInt(u32, std.mem.trim(u8, input, " "), 10) catch {
        platform.debug.print("  Usage: :await <id>\n", .{});
        return;
    };
    if (self.green.await(id)) |result| {
        platform.debug.print("  \xe2\x86\x92 {s}\n", .{result});
    } else {
        platform.debug.print("  (no result or not found)\n", .{});
    }
}

pub fn cmdSwarm(self: *Shell, input: []const u8) void {
    if (input.len == 0) {
        const stats = self.swarm.formatStats(self.allocator) catch return;
        defer self.allocator.free(stats);
        platform.debug.print("{s}", .{stats});
        return;
    }

    if (std.mem.startsWith(u8, input, "solve ")) {
        const expr = std.mem.trim(u8, input[6..], " ");
        _ = self.swarm.broadcastTask(.solve, expr) catch {};
        return;
    }
    if (std.mem.startsWith(u8, input, "simplify ")) {
        const expr = std.mem.trim(u8, input[9..], " ");
        _ = self.swarm.broadcastTask(.simplify, expr) catch {};
        return;
    }
    if (std.mem.startsWith(u8, input, "derive ")) {
        const expr = std.mem.trim(u8, input[7..], " ");
        _ = self.swarm.broadcastTask(.derive, expr) catch {};
        return;
    }
    if (std.mem.startsWith(u8, input, "prove ")) {
        const expr = std.mem.trim(u8, input[6..], " ");
        _ = self.swarm.broadcastTask(.prove, expr) catch {};
        return;
    }
    if (std.mem.eql(u8, input, "log")) {
        const stats = self.swarm.formatStats(self.allocator) catch return;
        defer self.allocator.free(stats);
        platform.debug.print("{s}", .{stats});
        return;
    }
    platform.debug.print("  Usage: :swarm [solve|simplify|derive|prove] <expr>\n", .{});
    platform.debug.print("         :swarm              (status)\n", .{});
    platform.debug.print("         :swarm log          (history)\n", .{});
}

pub fn cmdDep(self: *Shell, input: []const u8) void {
    const types = @import("types");
    var dc = types.DependentChecker.init(self.allocator);
    defer dc.deinit();

    const trimmed = std.mem.trim(u8, input, " ");

    if (std.mem.startsWith(u8, trimmed, "Vec")) {
        var iter = std.mem.tokenizeAny(u8, trimmed, " (,)");
        _ = iter.next();
        const n_str = iter.next() orelse "0";
        const n = std.fmt.parseInt(i64, n_str, 10) catch 0;
        const elem_str = iter.next() orelse "Int";
        const elem_type: types.Type = if (std.mem.eql(u8, elem_str, "Int")) 1 else if (std.mem.eql(u8, elem_str, "Bool")) 2 else 3;
        const vt = dc.vecType(n, elem_type) catch |err| { platform.debug.print("  dependent Vec checking unavailable: {s}\\n", .{@errorName(err)}); return; };
        const s = types.DependentChecker.formatJudgment(vt, self.allocator) catch return;
        defer self.allocator.free(s);
        platform.debug.print("  {s}\n", .{s});
        return;
    }

    if (std.mem.startsWith(u8, trimmed, "Pi ") or std.mem.startsWith(u8, trimmed, "pi ")) {
        var iter = std.mem.tokenizeAny(u8, trimmed, " ");
        _ = iter.next();
        const param = iter.next() orelse "x";
        const dom_str = iter.next() orelse "Nat";
        const cod_str = iter.next() orelse "Int";
        const dom: types.Type = if (std.mem.eql(u8, dom_str, "Nat")) 0 else if (std.mem.eql(u8, dom_str, "Int")) 1 else 0;
        const cod: types.Type = if (std.mem.eql(u8, cod_str, "Int")) 1 else if (std.mem.eql(u8, cod_str, "Bool")) 2 else 0;
        const pt = dc.piType(param, dom, cod) catch |err| { platform.debug.print("  dependent Pi checking unavailable: {s}\\n", .{@errorName(err)}); return; };
        const s = types.DependentChecker.formatJudgment(pt, self.allocator) catch return;
        defer self.allocator.free(s);
        platform.debug.print("  {s}\n", .{s});
        return;
    }

    if (std.mem.startsWith(u8, trimmed, "Sigma ") or std.mem.startsWith(u8, trimmed, "sigma ")) {
        var iter = std.mem.tokenizeAny(u8, trimmed, " ");
        _ = iter.next();
        const param = iter.next() orelse "x";
        const fst_str = iter.next() orelse "Nat";
        const snd_str = iter.next() orelse "Int";
        const fst: types.Type = if (std.mem.eql(u8, fst_str, "Nat")) 0 else 1;
        const snd: types.Type = if (std.mem.eql(u8, snd_str, "Int")) 1 else 2;
        const st = dc.sigmaType(param, fst, snd) catch |err| { platform.debug.print("  dependent Sigma checking unavailable: {s}\\n", .{@errorName(err)}); return; };
        const s = types.DependentChecker.formatJudgment(st, self.allocator) catch return;
        defer self.allocator.free(s);
        platform.debug.print("  {s}\n", .{s});
        return;
    }

    if (std.mem.startsWith(u8, trimmed, "append")) {
        var iter = std.mem.tokenizeAny(u8, trimmed, " (,)");
        _ = iter.next();
        _ = iter.next();
        const n_str = iter.next() orelse "0";
        const n = std.fmt.parseInt(i64, n_str, 10) catch 0;
        _ = iter.next();
        _ = iter.next();
        const m_str = iter.next() orelse "0";
        const m = std.fmt.parseInt(i64, m_str, 10) catch 0;
        const result = dc.checkVecAppend(n, m, 1) catch |err| { platform.debug.print("  dependent Vec append checking unavailable: {s}\\n", .{@errorName(err)}); return; };
        const s = types.DependentChecker.formatJudgment(result, self.allocator) catch return;
        defer self.allocator.free(s);
        platform.debug.print("  Vec({d}, Int) ++ Vec({d}, Int) = {s}\n", .{ n, m, s });
        return;
    }

    if (std.mem.startsWith(u8, trimmed, "eq ")) {
        const rest = trimmed[3..];
        if (std.mem.indexOf(u8, rest, " ")) |sp| {
            const lhs_str = std.mem.trim(u8, rest[0..sp], " ");
            const rhs_str = std.mem.trim(u8, rest[sp + 1 ..], " ");
            if (std.mem.indexOf(u8, lhs_str, "+0")) |_| {
                const n_part = lhs_str[0 .. std.mem.indexOf(u8, lhs_str, "+") orelse 0];
                if (std.mem.eql(u8, n_part, rhs_str)) {
                    platform.debug.print("  \xe2\x9c\x93 {s} \xe2\x89\xa1 {s} (by refl + add_zero)\n", .{ lhs_str, rhs_str });
                } else {
                    platform.debug.print("  \xe2\x9c\x97 {s} \xe2\x89\xa2 {s}\n", .{ lhs_str, rhs_str });
                }
                return;
            }
            if (std.mem.eql(u8, lhs_str, rhs_str)) {
                platform.debug.print(" \xe2\x9c\x93 {s} \xe2\x89\xa1 {s} (by refl)\n", .{ lhs_str, rhs_str });
            } else if (utils.isCommuted(lhs_str, rhs_str)) {
                platform.debug.print(" \xe2\x9c\x93 {s} \xe2\x89\xa1 {s} (by commutativity)\n", .{ lhs_str, rhs_str });
            } else {
                platform.debug.print(" \xe2\x9c\x97 {s} \xe2\x89\xa2 {s}\n", .{ lhs_str, rhs_str });
            }
        } else {
            platform.debug.print("  Usage: :dep eq <lhs> <rhs>\n", .{});
        }
        return;
    }

    platform.debug.print("  \xe2\x95\x90\xe2\x95\x90\xe2\x95\x90 Types D\xc3\xa9pendants \xe2\x95\x90\xe2\x95\x90\xe2\x95\x90\n", .{});
    platform.debug.print("  :dep Vec 3 Int         \xe2\x86\x92 Vec(3, Int)\n", .{});
    platform.debug.print("  :dep Pi n Nat Int      \xe2\x86\x92 (n : Nat) \xe2\x86\x92 Int\n", .{});
    platform.debug.print("  :dep Sigma x Nat Int   \xe2\x86\x92 \xce\xa3(x : Nat, Int)\n", .{});
    platform.debug.print("  :dep append Vec(3,Int) Vec(2,Int) \xe2\x86\x92 Vec(5,Int)\n", .{});
    platform.debug.print("  :dep eq n+0 n          \xe2\x86\x92 \xe2\x9c\x93 proof\n", .{});
}

pub fn cmdHole(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " \t");

    // Aucun argument : liste tous les trous connus
    if (trimmed.len == 0) {
        const desc = self.heaven.describeAllHoles() catch return;
        defer self.allocator.free(desc);
        platform.debug.print("{s}", .{desc});
        return;
    }

    // Nouvelle syntaxe `_` : parse et affiche les trous
    if (std.mem.indexOfScalar(u8, trimmed, '_') != null) {
        const id = self.heaven.parseExpression(trimmed) catch |err| {
            platform.debug.print("hole: parse error: {}\n", .{err});
            return;
        };
        self.heaven.last_root_expr = id;
        const desc = self.heaven.describeAllHoles() catch return;
        defer self.allocator.free(desc);
        platform.debug.print("{s}", .{desc});
        return;
    }

    // Ancienne syntaxe `?` + arithmétique : compat
    if (std.mem.indexOfScalar(u8, trimmed, '=')) |eq| {
        const lhs = std.mem.trim(u8, trimmed[0..eq], " ");
        const rhs = std.mem.trim(u8, trimmed[eq + 1 ..], " ");
        const rhs_val = std.fmt.parseInt(i64, rhs, 10) catch {
            platform.debug.print(" RHS must be an integer\n", .{});
            return;
        };
        var solve_buf: [256]u8 = undefined;
        const solve_expr = std.fmt.bufPrint(&solve_buf, "{s} - {d}", .{ lhs, rhs_val }) catch "";
        if (solve_expr.len > 0) {
            const solve_input = self.heaven.substExpr(solve_expr, "?", "x") catch null;
            if (solve_input) |si| {
                defer self.allocator.free(si);
                if (self.heaven.solve(si, "x") catch null) |sol| {
                    defer self.allocator.free(sol);
                    platform.debug.print("{s}\n", .{sol});
                    return;
                }
            }
        }
        platform.debug.print(" (no solution)\n", .{});
        return;
    }

    const type_result = self.heaven.typeOf(trimmed) catch {
        platform.debug.print(" type error\n", .{});
        return;
    };
    defer self.allocator.free(type_result);
    platform.debug.print(" ? : {s} (inferred from context)\n", .{type_result});
}

pub fn cmdRefine(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " \t");
    if (trimmed.len == 0) {
        platform.debug.print("Usage: :refine <hole-id> <expr>\n", .{});
        return;
    }

    var it = std.mem.tokenizeScalar(u8, trimmed, ' ');
    const id_str = it.next() orelse {
        platform.debug.print("Usage: :refine <hole-id> <expr>\n", .{});
        return;
    };
    const trimmed_id = std.mem.trimLeft(u8, id_str, "?");
    const hole_id = std.fmt.parseInt(u32, trimmed_id, 10) catch {
        platform.debug.print("refine: invalid hole id '{s}'\n", .{id_str});
        return;
    };

    const expr_src = std.mem.trim(u8, it.rest(), " \t");
    if (expr_src.len == 0) {
        platform.debug.print("Usage: :refine <hole-id> <expr>\n", .{});
        return;
    }

    self.heaven.refineHole(hole_id, expr_src) catch |err| {
        platform.debug.print("refine: {}\n", .{err});
        return;
    };

    platform.debug.print("✓ ?{d} refined\n", .{hole_id});
    const desc = self.heaven.describeHole(hole_id) catch return;
    defer self.allocator.free(desc);
    platform.debug.print("{s}", .{desc});
}

pub fn cmdIo(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " \t");

    if (trimmed.len == 0 or std.mem.eql(u8, trimmed, "status")) {
        const h = self.heaven.engine.io_handler;
        platform.debug.print("IO handler: {s}\n", .{if (h != null) "on" else "off"});
        return;
    }
    if (std.mem.eql(u8, trimmed, "on")) {
        self.heaven.engine.io_handler = heaven_expr_mod.defaultIOHandler;
        platform.debug.print("IO handler: on\n", .{});
        return;
    }
    if (std.mem.eql(u8, trimmed, "off")) {
        self.heaven.engine.io_handler = null;
        platform.debug.print("IO handler: off\n", .{});
        return;
    }
    platform.debug.print("Usage: :io [on|off|status]\n", .{});
}

pub fn cmdMeta(self: *Shell, input: []const u8) void {
    if (input.len == 0) {
        const rules = self.heaven.listRules() catch return;
        defer self.allocator.free(rules);
        platform.debug.print("{s}", .{rules});
        return;
    }
    if (std.mem.startsWith(u8, input, "eval ")) {
        const sexpr = std.mem.trim(u8, input[5..], " ");
        const result = self.heaven.evalSExpr(sexpr) catch return;
        defer self.allocator.free(result);
        platform.debug.print(" \xe2\x86\x92 {s}\n", .{result});
        return;
    }
    if (std.mem.startsWith(u8, input, "quote ")) {
        const e = std.mem.trim(u8, input[6..], " ");
        const ast = self.heaven.dumpAst(e) catch return;
        defer self.allocator.free(ast);
        platform.debug.print("{s}", .{ast});
        return;
    }

    const eval_result = self.heaven.eval(input) catch |err| {
        platform.debug.print("eval error: {}\n", .{err});
        return;
    };
    defer self.allocator.free(eval_result);
    platform.debug.print("{s}\n", .{eval_result});
    platform.debug.print(" Usage: :meta [eval|quote] <expr>\n", .{});
}

pub fn cmdSubst(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " ");
    const last_space = std.mem.lastIndexOfScalar(u8, trimmed, ' ') orelse return;
    const value = std.mem.trim(u8, trimmed[last_space + 1 ..], " ");
    const before_val = std.mem.trim(u8, trimmed[0..last_space], " ");
    const second_space = std.mem.lastIndexOfScalar(u8, before_val, ' ') orelse return;
    const varname = std.mem.trim(u8, before_val[second_space + 1 ..], " ");
    const expr_str = std.mem.trim(u8, before_val[0..second_space], " ");
    const result = self.heaven.substExpr(expr_str, varname, value) catch return;
    defer self.allocator.free(result);
    platform.debug.print(" \xe2\x86\x92 {s}\n", .{result});
}

pub fn cmdSExpr(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const result = self.heaven.evalSExpr(input) catch return;
    defer self.allocator.free(result);
    platform.debug.print("  \xe2\x86\x92 {s}\n", .{result});
}

pub fn cmdOnto(self: *Shell, input: []const u8) void {
    if (input.len == 0) {
        var it = self.meta.ontology.concepts.iterator();
        platform.debug.print(" \xe2\x95\x90\xe2\x95\x90\xe2\x95\x90 Ontologie \xe2\x95\x90\xe2\x95\x90\xe2\x95\x90\n", .{});
        while (it.next()) |entry| {
            const co = entry.value_ptr.*;
            const parent = co.parent orelse "(root)";
            platform.debug.print(" {s} is-a {s} [{d} algos]\n", .{ co.name, parent, co.num_algos });
        }
        return;
    }
    var iter = std.mem.tokenizeAny(u8, input, " ");
    const name = iter.next() orelse return;
    const keyword = iter.next();
    if (keyword) |kw| {
        if (std.mem.eql(u8, kw, "subclassof") or std.mem.eql(u8, kw, "isa")) {
            const parent = iter.next() orelse return;
            self.meta.userDefineConcept(name, parent) catch {};
            platform.debug.print(" \xe2\x9c\x93 concept {s} is-a {s}\n", .{ name, parent });
            return;
        }
    }
    const ctx = algo_catalog_lib.OptContext{ .expected_n = 100, .has_gpu = false, .max_stack = 0, .prefer_simple = false };
    const desc = self.meta.ontology.describeChoice(name, ctx, self.allocator) catch return;
    defer self.allocator.free(desc);
    platform.debug.print("{s}", .{desc});
}

pub fn cmdOptimize(self: *Shell, input: []const u8) void {
    var iter = std.mem.tokenizeAny(u8, input, " ");
    const concept = iter.next() orelse {
        platform.debug.print("  Usage: :optimize <concept> [n] [gpu]\n", .{});
        return;
    };
    const n_str = iter.next() orelse "100";
    const n = std.fmt.parseInt(u64, n_str, 10) catch 100;
    const gpu_flag = iter.next();
    const has_gpu = if (gpu_flag) |g| std.mem.eql(u8, g, "gpu") else false;

    if (has_gpu) {
        const result = self.meta.optimizeGPU(concept, n) catch return;
        defer self.allocator.free(result);
        platform.debug.print("{s}", .{result});
    } else {
        const result = self.meta.optimize(concept, n) catch return;
        defer self.allocator.free(result);
        platform.debug.print("{s}", .{result});
    }
}

pub fn cmdIsA(self: *Shell, input: []const u8) void {
    var iter = std.mem.tokenizeAny(u8, input, " ");
    const child = iter.next() orelse return;
    const ancestor = iter.next() orelse return;
    if (self.meta.isA(child, ancestor)) {
        platform.debug.print("  \xe2\x9c\x93 {s} is-a {s}\n", .{ child, ancestor });
    } else {
        platform.debug.print("  \xe2\x9c\x97 {s} is NOT a {s}\n", .{ child, ancestor });
    }
}

pub fn cmdQTT(self: *Shell, input: []const u8) void {
    const types = @import("types");
    var checker = types.LinearChecker.init(self.allocator);
    defer checker.deinit();

    // Pass 1: register every declaration before counting uses. This makes the
    // result independent of declaration order and prevents an empty usage map
    // from being mistaken for evidence that every variable is unused.
    var iter = std.mem.splitScalar(u8, input, ';');
    while (iter.next()) |stmt| {
        const trimmed = std.mem.trim(u8, stmt, " \t\r\n");
        if (trimmed.len == 0) continue;
        if (trimmed.len < 3 or trimmed[1] != ' ') {
            platform.debug.print("QTT incomplete: malformed declaration: {s}\n", .{trimmed});
            return;
        }
        const qty: types.Quantity = switch (trimmed[0]) {
            '0' => .zero,
            '1' => .one,
            'w' => .many,
            else => {
                platform.debug.print("QTT incomplete: unsupported quantity in: {s}\n", .{trimmed});
                return;
            },
        };
        const rest = std.mem.trim(u8, trimmed[2..], " \t");
        const eq = std.mem.indexOfScalar(u8, rest, '=') orelse {
            platform.debug.print("QTT incomplete: missing '=' in: {s}\n", .{trimmed});
            return;
        };
        const name = std.mem.trim(u8, rest[0..eq], " \t");
        if (name.len == 0 or checker.declared.contains(name)) {
            platform.debug.print("QTT incomplete: empty or duplicate declaration: {s}\n", .{name});
            return;
        }
        checker.declare(name, qty) catch |err| {
            platform.debug.print("QTT incomplete: declaration {s} failed: {s}\n", .{ name, @errorName(err) });
            return;
        };
    }

    // Pass 2: count identifier tokens, not substrings (x must not match xx).
    iter = std.mem.splitScalar(u8, input, ';');
    while (iter.next()) |stmt| {
        const trimmed = std.mem.trim(u8, stmt, " \t\r\n");
        if (trimmed.len == 0) continue;
        const eq = std.mem.indexOfScalar(u8, trimmed, '=') orelse {
            platform.debug.print("QTT incomplete: missing '=' in: {s}\n", .{trimmed});
            return;
        };
        const rhs = trimmed[eq + 1 ..];
        var pos: usize = 0;
        while (pos < rhs.len) {
            const c = rhs[pos];
            const is_start = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
            if (!is_start) {
                pos += 1;
                continue;
            }
            const start = pos;
            pos += 1;
            while (pos < rhs.len) : (pos += 1) {
                const ch = rhs[pos];
                if (!((ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or
                    (ch >= '0' and ch <= '9') or ch == '_')) break;
            }
            const identifier = rhs[start..pos];
            if (checker.declared.contains(identifier)) {
                checker.use(identifier) catch |err| {
                    platform.debug.print("QTT incomplete: usage collection for {s} failed: {s}\n", .{ identifier, @errorName(err) });
                    return;
                };
            }
        }
    }

    checker.check() catch |err| {
        const errs = checker.formatErrors(self.allocator) catch |format_err| {
            platform.debug.print("QTT rejected: {s}; diagnostics unavailable: {s}\n", .{ @errorName(err), @errorName(format_err) });
            return;
        };
        defer self.allocator.free(errs);
        platform.debug.print("QTT rejected: {s}\n{s}", .{ @errorName(err), errs });
        return;
    };
    platform.debug.print(" QTT: all collected quantities satisfied\n", .{});
}

pub fn cmdHook(self: *Shell, input: []const u8) void {
    if (std.mem.indexOf(u8, input, "=>")) |pos| {
        const event = std.mem.trim(u8, input[0..pos], " ");
        const agent = std.mem.trim(u8, input[pos + 2 ..], " \n\r\t");
        self.green.registerHook(event, agent) catch {
            platform.debug.print("  (hook registration error)\n", .{});
            return;
        };
        platform.debug.print("  ✓ hook: '{s}' => '{s}'\n", .{ event, agent });
    } else {
        platform.debug.print("  Usage: :hook <event> => <agent>\n", .{});
    }
}

pub fn printHelp(self: *Shell) void {
    _ = self;
    const is_wasm = platform.target.is_wasm;
    platform.debug.print("\n═══ Commandes Disponibles ═══\n", .{});
    inline for (cmd_list.commands) |cmd| {
        const skip = switch (cmd.target) {
            .both => false,
            .native_only => is_wasm,
            .wasm_only => !is_wasm,
        };
        if (!skip) {
            if (cmd.shortcut) |short| {
                platform.debug.print("    :{s}, :{s} \t- {s}\n", .{ cmd.name, short, cmd.description });
            } else {
                platform.debug.print("    :{s}    \t- {s}\n", .{ cmd.name, cmd.description });
            }
        }
    }
    platform.debug.print("═════════════════════════════\n\n", .{});
}

pub fn exprEval(self: *Shell, input: []const u8) void {
    eval.exprEval(self, input);
}

pub fn exprSimplify(self: *Shell, input: []const u8) void {
    eval.exprSimplify(self, input);
}

pub fn exprFact(self: *Shell, input: []const u8) void {
    eval.exprFact(self, input);
}

pub fn exprRule(self: *Shell, input: []const u8) void {
    eval.exprRule(self, input);
}

pub fn exprQuery(self: *Shell, input: []const u8) void {
    eval.exprQuery(self, input);
}

pub fn exprRewrite(self: *Shell, input: []const u8) void {
    // Syntaxe attendue : rewrite(lhs, rhs)
    // Exemple : rewrite(x + 0, x)  → ajoute la règle (x+0) => x
    const trimmed = std.mem.trim(u8, input, " \t");
    if (!std.mem.startsWith(u8, trimmed, "(") or
        trimmed[trimmed.len - 1] != ')')
    {
        platform.debug.print("usage: rewrite(lhs, rhs)\n", .{});
        return;
    }
    const inner = trimmed[1 .. trimmed.len - 1];
    const comma = std.mem.indexOfScalar(u8, inner, ',') orelse {
        platform.debug.print("usage: rewrite(lhs, rhs) — virgule manquante\n", .{});
        return;
    };
    const lhs_str = std.mem.trim(u8, inner[0..comma], " \t");
    const rhs_str = std.mem.trim(u8, inner[comma + 1 ..], " \t");

    const lhs_id = self.heaven.parseExpression(lhs_str) catch {
        platform.debug.print("rewrite: lhs invalide\n", .{});
        return;
    };
    const rhs_id = self.heaven.parseExpression(rhs_str) catch {
        platform.debug.print("rewrite: rhs invalide\n", .{});
        return;
    };
    const rule = self.heaven.store.relation("rule", &.{lhs_id}, &.{rhs_id}) catch return;
    self.heaven.kb.rules.append(self.heaven.allocator, rule) catch return;

    platform.debug.print("✓ règle ajoutée\n", .{});
}

pub fn exprType(self: *Shell, input: []const u8) void {
    eval.exprType(self, input);
}


// ═══════════════════════════════════════════════════════════
// Normalisation / Simplification arithmétique (v2f)
// ═══════════════════════════════════════════════════════════
pub fn cmdNorm(self: *Shell, input: []const u8) void {
    if (input.len == 0) return;
    const result = self.heaven.simplify(input) catch |err| {
        platform.debug.print(" erreur de simplification: {}\n", .{err});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s}  ~>  {s}\n", .{ input, result });
}

// ═══════════════════════════════════════════════════════════
// MLCPD & MCP Commands
// ═══════════════════════════════════════════════════════════

const mlcpd_mod = @import("mlcpd");
const mlcpd_equiv_mod = @import("mlcpd_equiv");
const mcp_server_mod = @import("mcp_server");

pub fn cmdMlcpdParse(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " \t\n\r");
    if (trimmed.len == 0) {
        platform.io.print("usage: mlcpd <json-file-or-inline-json>\n", .{});
        return;
    }

    const json_data: []const u8 = blk: {
        const file = platform.fs.cwd().openFile(trimmed, .{}) catch {
            break :blk trimmed;
        };
        defer file.close();
        break :blk file.readToEndAlloc(self.allocator, 10 * 1024 * 1024) catch {
            platform.io.print("error: failed to read file\n", .{});
            return;
        };
    };
    const is_file = !std.mem.eql(u8, json_data.ptr[0..@min(json_data.len, trimmed.len)], trimmed);
    defer if (is_file) self.allocator.free(json_data);

    var parsed = mlcpd_mod.parseMlcpdJson(self.allocator, json_data) catch |err| {
        platform.io.print("error: MLCPD parse failed: {}\n", .{err});
        return;
    };
    defer parsed.deinit();

    platform.io.print("MLCPD Parse Result:\n", .{});
    platform.io.print("  Language: {s}\n", .{@tagName(parsed.metadata.language)});
    platform.io.print("  Nodes: {d}\n", .{parsed.nodeCount()});
    platform.io.print("  Lines: {d}\n", .{parsed.metadata.lines});
    platform.io.print("  Errors: {d}\n", .{parsed.metadata.errors});
}

pub fn cmdMlcpdConvert(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " \t\n\r");
    if (trimmed.len == 0) {
        platform.io.print("usage: mlcpd-convert <json-file-or-inline-json>\n", .{});
        return;
    }

    const json_data: []const u8 = blk: {
        const file = platform.fs.cwd().openFile(trimmed, .{}) catch {
            break :blk trimmed;
        };
        defer file.close();
        break :blk file.readToEndAlloc(self.allocator, 10 * 1024 * 1024) catch {
            platform.io.print("error: failed to read file\n", .{});
            return;
        };
    };
    const is_file = !std.mem.eql(u8, json_data.ptr[0..@min(json_data.len, trimmed.len)], trimmed);
    defer if (is_file) self.allocator.free(json_data);

    var parsed = mlcpd_mod.parseMlcpdJson(self.allocator, json_data) catch |err| {
        platform.io.print("error: MLCPD parse failed: {}\n", .{err});
        return;
    };
    defer parsed.deinit();

    const expr_id = parsed.toExprIr(self.heaven.store) catch |err| {
        platform.io.print("error: conversion failed: {}\n", .{err});
        return;
    };

    var buf = std.ArrayListUnmanaged(u8){};
    defer buf.deinit(self.allocator);
    {
        const expr_str = self.heaven.format(expr_id) catch "<error>";
        defer self.allocator.free(expr_str);
        buf.appendSlice(self.allocator, expr_str) catch {};
    }

    platform.io.print("MLCPD → Heaven Expr IR:\n", .{});
    platform.io.print("  Source nodes: {d}\n", .{parsed.nodeCount()});
    platform.io.print("  Expression: {s}\n", .{buf.items});
}

pub fn cmdMlcpdStats(self: *Shell, _: []const u8) void {
    _ = self;
    platform.io.print(
        \\MLCPD Integration Status:
        \\  Schema: Universal AST (4 layers)
        \\  Languages: C, C++, C#, Go, Java, JS, Python, Ruby, Scala, TS
        \\  Format: JSON / Parquet
        \\  Commands:
        \\    mlcpd <file.json>       - Parse MLCPD file
        \\    mlcpd-convert <file>    - Convert to Heaven Expr IR
        \\    mlcpd-stats             - Show this help
        \\  Reference: https://arxiv.org/html/2510.16357v1
        \\
    , .{});
}

pub fn cmdMcpServe(self: *Shell, _: []const u8) void {
    var server = mcp_server_mod.McpServer.init(self.allocator);
    defer server.deinit();
    server.ensureHeaven();

    platform.io.print("Starting Heaven MCP Server on stdio...\n", .{});
    platform.io.print("Configure Claude Desktop with:\n", .{});
    platform.io.print("  {{\"mcpServers\": {{\"heaven\": {{\"command\": \"./zig-out/bin/heaven\", \"args\": [\"mcp\"]}}}}}}\n", .{});

    server.run() catch |err| {
        platform.io.print("MCP server error: {}\n", .{err});
        return;
    };

    platform.io.print("MCP server stopped\n", .{});
}

pub fn cmdMlcpdEquiv(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " \t\n\r");
    if (trimmed.len == 0) {
        platform.io.print("usage: mlcpd-equiv <file1.json> <file2.json>\n", .{});
        return;
    }

    var it = std.mem.splitSequence(u8, trimmed, " ");
    const path1 = it.next() orelse {
        platform.io.print("error: missing first file path\n", .{});
        return;
    };
    const path2 = it.next() orelse {
        platform.io.print("error: missing second file path\n", .{});
        return;
    };

    const json_data1 = blk: {
        const file = platform.fs.cwd().openFile(path1, .{}) catch {
            platform.io.print("error: cannot open file '{s}'\n", .{path1});
            return;
        };
        defer file.close();
        break :blk file.readToEndAlloc(self.allocator, 10 * 1024 * 1024) catch {
            platform.io.print("error: failed to read file '{s}'\n", .{path1});
            return;
        };
    };
    defer self.allocator.free(json_data1);

    var parsed1 = mlcpd_mod.parseMlcpdJson(self.allocator, json_data1) catch |err| {
        platform.io.print("error: MLCPD parse failed for '{s}': {}\n", .{ path1, err });
        return;
    };
    defer parsed1.deinit();

    parsed1.normalizeParsedFile();
    const expr_id1 = parsed1.toExprIr(self.heaven.store) catch |err| {
        platform.io.print("error: conversion failed for '{s}': {}\n", .{ path1, err });
        return;
    };

    const json_data2 = blk: {
        const file = platform.fs.cwd().openFile(path2, .{}) catch {
            platform.io.print("error: cannot open file '{s}'\n", .{path2});
            return;
        };
        defer file.close();
        break :blk file.readToEndAlloc(self.allocator, 10 * 1024 * 1024) catch {
            platform.io.print("error: failed to read file '{s}'\n", .{path2});
            return;
        };
    };
    defer self.allocator.free(json_data2);

    var parsed2 = mlcpd_mod.parseMlcpdJson(self.allocator, json_data2) catch |err| {
        platform.io.print("error: MLCPD parse failed for '{s}': {}\n", .{ path2, err });
        return;
    };
    defer parsed2.deinit();

    parsed2.normalizeParsedFile();
    const expr_id2 = parsed2.toExprIr(self.heaven.store) catch |err| {
        platform.io.print("error: conversion failed for '{s}': {}\n", .{ path2, err });
        return;
    };

    var equiv_result = mlcpd_equiv_mod.proveEquivalence(self.allocator, self.heaven.store, expr_id1, expr_id2) catch |err| {
        platform.io.print("❌ Erreur lors de la preuve d'équivalence: {}\n", .{err});
        return;
    };
    defer equiv_result.deinit(self.allocator);

    if (equiv_result.equivalent) {
        platform.io.print("EQUIVALENT: Preuve formelle d'équivalence (stratégie: {s})\n", .{@tagName(equiv_result.strategy)});
        if (equiv_result.canon1) |c1| {
            const str1 = self.heaven.format(c1) catch "<error>";
            defer self.allocator.free(str1);
            platform.io.print("  Forme canonique: {s}\n", .{str1});
        }
        if (equiv_result.proof != null) {
            platform.io.print("   Trace de preuve: disponible (non revérifiée par le noyau)\n", .{});
        }
    } else {
        platform.io.print("❌ DIFFERENT: Les expressions ne sont pas équivalentes (stratégie: {s})\n", .{@tagName(equiv_result.strategy)});
        if (equiv_result.error_message) |msg| {
            platform.io.print("  Raison: {s}\n", .{msg});
        }
        if (equiv_result.canon1) |c1| {
            const str1 = self.heaven.format(c1) catch "<error>";
            defer self.allocator.free(str1);
            platform.io.print("  Forme 1 ({s}): {s}\n", .{ @tagName(parsed1.metadata.language), str1 });
        }
        if (equiv_result.canon2) |c2| {
            const str2 = self.heaven.format(c2) catch "<error>";
            defer self.allocator.free(str2);
            platform.io.print("  Forme 2 ({s}): {s}\n", .{ @tagName(parsed2.metadata.language), str2 });
        }
    }
}

// ═══════════════════════════════════════════════════════════
// Multi-language parsing & translation
// ═══════════════════════════════════════════════════════════

pub fn cmdParseFile(self: *Shell, path: []const u8) void {
    const ext = platform.fs.path.extension(path);
    const lang = platform.shell_parser_types.Language.fromExtension(ext) orelse {
        platform.debug.print("unsupported extension: {s}\n", .{ext});
        return;
    };
    const content = platform.fs.cwd().readFileAlloc(self.allocator, path, 10 * 1024 * 1024) catch |err| {
        platform.debug.print("error reading {s}: {}\n", .{ path, err });
        return;
    };
    defer self.allocator.free(content);

    if (lang == .turtle) {
        const count = self.triple_store.addTurtle(content) catch {
            platform.debug.print("parse failed for {s}\n", .{path});
            return;
        };
        platform.debug.print("✓ loaded {d} triples from {s}\n", .{count, path});
        return;
    }

    if (lang == .heaven) {
        _ = self.heaven.importExpr(content) catch {
            platform.debug.print("parse failed for {s}\n", .{path});
            return;
        };
        platform.debug.print("✓ parsed and evaluated {s} as heaven\n", .{path});
        return;
    }

    var parser = platform.MultiParser.init(self.allocator, lang) catch |err| {
        platform.debug.print("parser init error: {}\n", .{err});
        return;
    };
    defer parser.deinit();
    const matrix = parser.parse(content) catch {
        platform.debug.print("parse failed for {s}\n", .{@tagName(lang)});
        return;
    };

    var universal = universal_translator.UniversalTranslator.init(self.allocator, self.heaven.store);
    const mlcpd_lang = switch (lang) {
        .c => @import("mlcpd").FileMetadata.Language.c,
        .zig => @import("mlcpd").FileMetadata.Language.c,
        .pie => @import("mlcpd").FileMetadata.Language.unknown,
        .heaven => unreachable,
        .turtle => unreachable,  // Intercepté avant d'arriver ici
    };
    const heaven_id = universal.translate(&matrix, mlcpd_lang) catch {
        platform.debug.print("translation failed for {s}\n", .{@tagName(lang)});
        return;
    };

    self.heaven.engine.fuel = 1_000_000;
    const result = self.heaven.evaluateExpr(heaven_id) catch heaven_id;
    const result_str = self.heaven.format(result) catch "error";
    defer self.allocator.free(result_str);
    platform.debug.print("✓ translated and evaluated {s} as {s}\n", .{ path, @tagName(lang) });
    platform.debug.print("→ {s}\n", .{result_str});
}

pub fn cmdDumpAstFile(self: *Shell, path: []const u8) void {
    const ext = platform.fs.path.extension(path);
    const lang = platform.shell_parser_types.Language.fromExtension(ext) orelse {
        platform.debug.print("unsupported extension: {s}\n", .{ext});
        return;
    };
    const content = platform.fs.cwd().readFileAlloc(self.allocator, path, 10 * 1024 * 1024) catch |err| {
        platform.debug.print("error reading {s}: {}\n", .{ path, err });
        return;
    };
    defer self.allocator.free(content);

    var parser = platform.MultiParser.init(self.allocator, lang) catch |err| {
        platform.debug.print("parser init error: {}\n", .{err});
        return;
    };
    defer parser.deinit();
    const matrix = parser.parse(content) catch {
        platform.debug.print("parse failed for {s}\n", .{@tagName(lang)});
        return;
    };

    var buf: std.ArrayListUnmanaged(u8) = .{};
    defer buf.deinit(self.allocator);
    dumpMatrixShell(&matrix, 0, &buf, self.allocator);
    platform.debug.print("{s}", .{buf.items});
}

pub fn cmdTranslateAndDump(self: *Shell, path: []const u8) void {
    const ext = platform.fs.path.extension(path);
    const lang = platform.shell_parser_types.Language.fromExtension(ext) orelse {
        platform.debug.print("unsupported extension: {s}\n", .{ext});
        return;
    };
    const content = platform.fs.cwd().readFileAlloc(self.allocator, path, 10 * 1024 * 1024) catch |err| {
        platform.debug.print("error reading {s}: {}\n", .{ path, err });
        return;
    };
    defer self.allocator.free(content);

    var parser = platform.MultiParser.init(self.allocator, lang) catch |err| {
        platform.debug.print("parser init error: {}\n", .{err});
        return;
    };
    defer parser.deinit();
    const matrix = parser.parse(content) catch {
        platform.debug.print("parse failed for {s}\n", .{@tagName(lang)});
        return;
    };

    var universal = universal_translator.UniversalTranslator.init(self.allocator, self.heaven.store);
    const mlcpd_lang = switch (lang) {
        .c => @import("mlcpd").FileMetadata.Language.c,
        .zig => @import("mlcpd").FileMetadata.Language.c,
        .pie => @import("mlcpd").FileMetadata.Language.unknown,
        .heaven => unreachable,
        .turtle => unreachable,  // Intercepté avant d'arriver ici
    };
    const heaven_id = universal.translate(&matrix, mlcpd_lang) catch {
        platform.debug.print("translation failed for {s}\n", .{@tagName(lang)});
        return;
    };

    var buf: std.ArrayListUnmanaged(u8) = .{};
    defer buf.deinit(self.allocator);
    writeAstHeavenShell(self, heaven_id, 0, &buf);
    platform.debug.print("{s}", .{buf.items});
}

/// Charge et évalue un fichier Heaven (.hvn) ligne par ligne
pub fn cmdLoadFile(self: *Shell, path: []const u8) ![]u8 {
    const file = try platform.fs.cwd().openFile(path, .{});
    defer file.close();
    const content = try file.readToEndAlloc(self.allocator, std.math.maxInt(usize));
    defer self.allocator.free(content);

    var buf = std.ArrayListUnmanaged(u8){};
    defer buf.deinit(self.allocator);
    const w = buf.writer(self.allocator);

    var lines = std.mem.splitScalar(u8, content, '\n');
    var line_count: usize = 0;
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0 or trimmed[0] == '#' or std.mem.startsWith(u8, trimmed, "--")) continue;
        line_count += 1;

        const result = self.heaven.eval(trimmed) catch {
            try w.print("Erreur lors de l'évaluation de: {s}\n", .{trimmed});
            continue;
        };
        defer self.allocator.free(result);
        try w.print("{s}\n", .{result});
    }
    try w.print("✓ fichier '{s}' chargé ({d} lignes)\n", .{ path, line_count });
    return buf.toOwnedSlice(self.allocator);
}

/// Parse un fichier selon son extension (.hvn, .c, .zig) et l'exécute
pub fn cmdParseFileWithLanguage(self: *Shell, path: []const u8) ![]u8 {
    const ext = platform.fs.path.extension(path);
    const lang = platform.shell_parser_types.Language.fromExtension(ext) orelse
        return std.fmt.allocPrint(self.allocator, "unsupported extension: {s}", .{ext});

    const content = platform.fs.cwd().readFileAlloc(self.allocator, path, 10 * 1024 * 1024) catch |err| {
        return std.fmt.allocPrint(self.allocator, "error reading {s}: {}", .{ path, err });
    };
    defer self.allocator.free(content);

    if (lang == .turtle) {
        const count = self.triple_store.addTurtle(content) catch {
            return std.fmt.allocPrint(self.allocator, "parse failed for {s}", .{path});
        };
        return std.fmt.allocPrint(self.allocator, "✓ loaded {d} triples from {s}", .{count, path});
    }

    if (lang == .heaven) {
        const id = self.heaven.importExpr(content) catch {
            return std.fmt.allocPrint(self.allocator, "parse failed for {s}", .{path});
        };
        _ = self.heaven.evaluateExpr(id) catch id;
        return std.fmt.allocPrint(self.allocator, "✓ parsed and evaluated {s} as heaven", .{path});
    }

    var parser = platform.MultiParser.init(self.allocator, lang) catch |err| {
        return std.fmt.allocPrint(self.allocator, "parser init error: {}", .{err});
    };
    defer parser.deinit();

    const matrix = parser.parse(content) catch {
        return std.fmt.allocPrint(self.allocator, "parse failed for {s}", .{@tagName(lang)});
    };

    var universal = universal_translator.UniversalTranslator.init(self.allocator, self.heaven.store);
    const mlcpd_lang = switch (lang) {
        .c => mlcpd_mod.FileMetadata.Language.c,
        .zig => mlcpd_mod.FileMetadata.Language.c,
        .pie => mlcpd_mod.FileMetadata.Language.unknown,
        .heaven => unreachable,
        .turtle => unreachable,  // Intercepté avant d'arriver ici
    };

    const heaven_id = universal.translate(&matrix, mlcpd_lang) catch {
        return std.fmt.allocPrint(self.allocator, "translation failed for {s}", .{@tagName(lang)});
    };

    const result = self.heaven.evaluateExpr(heaven_id) catch heaven_id;
    const result_str = self.heaven.format(result) catch "error";
    defer self.allocator.free(result_str);

    return std.fmt.allocPrint(self.allocator, "✓ translated and evaluated {s} as {s}\n→ {s}", .{ path, @tagName(lang), result_str });
}

fn dumpMatrixShell(matrix: *const platform.shell_parser_types.Matrix, depth: u32, buf: *std.ArrayListUnmanaged(u8), alloc: std.mem.Allocator) void {
    var i: u32 = 0;
    while (i < depth) : (i += 1) buf.appendSlice(alloc, " ") catch return;
    buf.appendSlice(alloc, @tagName(matrix.kind)) catch return;
    if (matrix.text) |text| {
        if (text.len <= 40) {
            buf.appendSlice(alloc, " \"") catch return;
            buf.appendSlice(alloc, text) catch return;
            buf.appendSlice(alloc, "\"") catch return;
        } else {
            buf.appendSlice(alloc, " \"") catch return;
            buf.appendSlice(alloc, text[0..40]) catch return;
            buf.appendSlice(alloc, "...\"") catch return;
        }
    }
    buf.append(alloc, '\n') catch return;
    for (matrix.children) |*child| {
        dumpMatrixShell(child, depth + 1, buf, alloc);
    }
}

fn writeAstHeavenShell(self: *Shell, id: u32, depth: u32, buf: *std.ArrayListUnmanaged(u8)) void {
    if (id >= self.heaven.store.len()) return;
    const node = self.heaven.store.get(id);
    var i: u32 = 0;
    while (i < depth) : (i += 1) buf.appendSlice(self.allocator, " ") catch return;
    switch (node.tag) {
        .sym => {
            buf.appendSlice(self.allocator, "(sym \"") catch return;
            buf.appendSlice(self.allocator, self.heaven.store.interner.resolve(node.payload)) catch return;
            buf.appendSlice(self.allocator, "\")\n") catch return;
        },
        .lit => {
            const l = self.heaven.store.lits.items[node.aux];
            switch (l) {
                .int => |v| {
                    var tmp: [32]u8 = undefined;
                    const s = std.fmt.bufPrint(&tmp, "(lit {d})\n", .{v}) catch return;
                    buf.appendSlice(self.allocator, s) catch return;
                },
                else => buf.appendSlice(self.allocator, "(lit ?)\n") catch return,
            }
        },
        .apply => {
            buf.appendSlice(self.allocator, "(apply\n") catch return;
            writeAstHeavenShell(self, node.payload, depth + 1, buf);
            for (node.span_a.slice(self.heaven.store.pool.items)) |child| {
                writeAstHeavenShell(self, child, depth + 1, buf);
            }
            i = 0;
            while (i < depth) : (i += 1) buf.appendSlice(self.allocator, " ") catch return;
            buf.appendSlice(self.allocator, ")\n") catch return;
        },
        .bind => {
            buf.appendSlice(self.allocator, "(bind ") catch return;
            buf.appendSlice(self.allocator, self.heaven.store.interner.resolve(node.payload)) catch return;
            buf.appendSlice(self.allocator, "\n") catch return;
            for (node.span_a.slice(self.heaven.store.pool.items)) |child| {
                writeAstHeavenShell(self, child, depth + 1, buf);
            }
            i = 0;
            while (i < depth) : (i += 1) buf.appendSlice(self.allocator, " ") catch return;
            buf.appendSlice(self.allocator, ")\n") catch return;
        },
        .lambda => {
            buf.appendSlice(self.allocator, "(lambda ") catch return;
            buf.appendSlice(self.allocator, self.heaven.store.interner.resolve(node.payload)) catch return;
            buf.appendSlice(self.allocator, "\n") catch return;
            for (node.span_a.slice(self.heaven.store.pool.items)) |child| {
                writeAstHeavenShell(self, child, depth + 1, buf);
            }
            i = 0;
            while (i < depth) : (i += 1) buf.appendSlice(self.allocator, " ") catch return;
            buf.appendSlice(self.allocator, ")\n") catch return;
        },
        else => {
            buf.appendSlice(self.allocator, "(") catch return;
            buf.appendSlice(self.allocator, @tagName(node.tag)) catch return;
            buf.appendSlice(self.allocator, ")\n") catch return;
        },
    }
}

pub fn cmdProfile(self: *Shell, input: []const u8) void {
    if (input.len == 0) {
        platform.debug.print("Usage: profile <expression>\n", .{});
        return;
    }

    var prof = profiler_mod.Profiler.start();

    const result_str = self.heaven.eval(input) catch |err| {
        const metrics = prof.stop();
        platform.debug.print("eval error: {}\n", .{err});
        if (metrics.wall_time_ns) |ns| {
            platform.debug.print("(Profiling aborted after {d:.3} ms)\n", .{@as(f64, @floatFromInt(ns)) / 1_000_000.0});
        } else {
            platform.debug.print("(Profiling aborted; elapsed time unavailable)\n", .{});
        }
        return;
    };
    defer self.allocator.free(result_str);

    const metrics = prof.stop();

    platform.debug.print("═══ Profile ═══\n", .{});
    platform.debug.print("  Résultat   : {s}\n", .{result_str});
    if (metrics.wall_time_ns) |ns| {
        platform.debug.print("  Temps Réel : {d:.3} ms\n", .{@as(f64, @floatFromInt(ns)) / 1_000_000.0});
    } else {
        platform.debug.print("  Temps Réel : indisponible\n", .{});
    }
    if (metrics.cpu_time_ns) |ns| {
        platform.debug.print("  Temps CPU  : {d:.3} ms\n", .{@as(f64, @floatFromInt(ns)) / 1_000_000.0});
    } else {
        platform.debug.print("  Temps CPU  : indisponible\n", .{});
    }
    if (metrics.energy_joules) |joules| {
        platform.debug.print("  Énergie    : {d:.3} J\n", .{joules});
    } else {
        platform.debug.print("  Énergie    : indisponible\n", .{});
    }
    if (metrics.memory_peak_bytes) |bytes| {
        platform.debug.print("  Mémoire    : {d} KB\n", .{bytes / 1024});
    } else {
        platform.debug.print("  Mémoire    : indisponible\n", .{});
    }
    platform.debug.print("═══════════════\n", .{});
}

pub fn cmdGreen(self: *Shell, input: []const u8) void {
    if (input.len == 0) {
        platform.debug.print("Usage: green <expression>\n", .{});
        return;
    }
    const result = self.heaven.evalGreenExpr(input) catch |err| {
        platform.debug.print("green error: {}\n", .{err});
        return;
    };
    defer self.allocator.free(result);
    platform.debug.print("{s}\n", .{result});
}


// ═══════════════════════════════════════════════════════════════════════════════
// Commandes REPL pour Knowledge (Turtle/RDF)
// ═══════════════════════════════════════════════════════════════════════════════

pub fn cmdTripleCount(self: *Shell) void {
    const count = self.triple_store.count();
    platform.debug.print("TripleStore: {d} triplets chargés\n", .{count});
}

pub fn cmdTriples(self: *Shell) void {
    const triples = self.triple_store.getAll();
    if (triples.len == 0) {
        platform.debug.print("(aucun triplet chargé)\n", .{});
        return;
    }
    platform.debug.print("=== {d} triplets ===\n", .{triples.len});
    for (triples, 0..) |triple, i| {
        platform.debug.print("  [{d}] ", .{i});
        switch (triple.subject) {
            .iri => |iri| platform.debug.print("{s}", .{iri}),
            .blank_node => |bn| platform.debug.print("_:{s}", .{bn}),
            .literal => |lit| platform.debug.print("\"{s}\"", .{lit.value}),
        }
        platform.debug.print(" ", .{});
        switch (triple.predicate) {
            .iri => |iri| platform.debug.print("{s}", .{iri}),
            .blank_node => |bn| platform.debug.print("_:{s}", .{bn}),
            .literal => |lit| platform.debug.print("\"{s}\"", .{lit.value}),
        }
        platform.debug.print(" ", .{});
        switch (triple.object) {
            .iri => |iri| platform.debug.print("{s}", .{iri}),
            .blank_node => |bn| platform.debug.print("_:{s}", .{bn}),
            .literal => |lit| platform.debug.print("\"{s}\"", .{lit.value}),
        }
        platform.debug.print(" .\n", .{});
    }
}

/// `:p-rule head(args) :- body1, body2, ...` : ajoute une regle Prolog.
pub fn cmdPrologRule(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " \t");
    if (trimmed.len == 0) {
        platform.debug.print("Usage: :p-rule head(args) :- body1, body2\n", .{});
        return;
    }
    if (std.mem.indexOf(u8, trimmed, ":-") == null) {
        platform.debug.print("parse error: ':-' attendu\n", .{});
        return;
    }
    self.prolog.parseRule(trimmed) catch |err| {
        platform.debug.print("p-rule error: {s}\n", .{@errorName(err)});
        return;
    };
    platform.debug.print("\u{2713} p-rule enregistree\n", .{});
}

/// `:p-fact pred(arg1, arg2, ...)` : ajoute un fait a la base Prolog.
pub fn cmdPrologFact(self: *Shell, input: []const u8) void {
    const trimmed = std.mem.trim(u8, input, " \t");
    if (trimmed.len == 0) {
        platform.debug.print("Usage: :p-fact pred(arg1, arg2, ...)\n", .{});
        return;
    }
    const paren_start = std.mem.indexOf(u8, trimmed, "(") orelse {
        platform.debug.print("parse error: '(' attendu\n", .{});
        return;
    };
    const paren_end = std.mem.lastIndexOf(u8, trimmed, ")") orelse {
        platform.debug.print("parse error: ')' attendu\n", .{});
        return;
    };
    if (paren_end <= paren_start) {
        platform.debug.print("parse error: arguments vides\n", .{});
        return;
    }
    const pred = std.mem.trim(u8, trimmed[0..paren_start], " \t");
    if (pred.len == 0) {
        platform.debug.print("parse error: predicat manquant\n", .{});
        return;
    }

    const args_str = trimmed[paren_start + 1 .. paren_end];
    var args: std.ArrayListUnmanaged([]const u8) = .{};
    defer args.deinit(self.allocator);
    var it = std.mem.tokenizeAny(u8, args_str, ",");
    while (it.next()) |a| {
        const trimmed_arg = std.mem.trim(u8, a, " \t");
        if (trimmed_arg.len > 0) {
            args.append(self.allocator, trimmed_arg) catch {
                platform.debug.print("alloc error\n", .{});
                return;
            };
        }
    }

    self.prolog.addFactDup(pred, args.items) catch {
        platform.debug.print("add fact error\n", .{});
        return;
    };
    platform.debug.print("\u{2713} p-fact {s}/{d}\n", .{ pred, args.items.len });
}

pub fn cmdTripleQuery(self: *Shell, input: []const u8) void {
    const subject_iri = std.mem.trim(u8, input, " \t");
    if (subject_iri.len == 0) {
        platform.debug.print("Usage: :triple-query <subject-iri>\n", .{});
        return;
    }
    const results = self.triple_store.queryBySubject(subject_iri) catch {
        platform.debug.print("Erreur lors de la requête\n", .{});
        return;
    };
    defer self.allocator.free(results);
    
    if (results.len == 0) {
        platform.debug.print("(aucun triplet pour {s})\n", .{subject_iri});
        return;
    }
    platform.debug.print("=== {d} triplets pour {s} ===\n", .{ results.len, subject_iri });
    for (results) |triple| {
        platform.debug.print("  ", .{});
        switch (triple.predicate) {
            .iri => |iri| platform.debug.print("{s}", .{iri}),
            else => platform.debug.print("?", .{}),
        }
        platform.debug.print(" ", .{});
        switch (triple.object) {
            .iri => |iri| platform.debug.print("{s}", .{iri}),
            .blank_node => |bn| platform.debug.print("_:{s}", .{bn}),
            .literal => |lit| platform.debug.print("\"{s}\"", .{lit.value}),
        }
        platform.debug.print(" .\n", .{});
    }
}
