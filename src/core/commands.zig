//! Commandes shell et évaluation pour Heaven
//! Extrait de heaven_expr.zig pour modularité

const std = @import("std");
const expr = @import("expr");
const ShellParser = @import("shell_parser").ShellParser;
const proofs_ops = @import("proofs_ops");
const parse_ops = @import("parse_ops");
const cas_ops = @import("cas_ops");
const defs_ops = @import("defs_ops");
const format_ops = @import("format_ops");
const meta_ops = @import("meta_ops");
const runtime_ops = @import("runtime_ops");
const dispatch_ops = @import("dispatch_ops");

const Allocator = std.mem.Allocator;
const Store = expr.Store;
const Id = expr.Id;
const engine_expr = @import("engine_expr");
const bridge_expr = @import("bridge_expr");
const Engine = engine_expr.Engine;
const codegen_c = @import("codegen_expr_c");
const codegen_js = @import("codegen_expr_js");
const codegen_latex = @import("codegen_expr_latex");
const matrix_bridge_mod = @import("matrix_bridge");
const types_mod = @import("types");
const egraph_mod = @import("egraph");
const canon_mod = @import("canon");
const proof_lib = @import("proof");
const skill_lib = @import("skill");
const mir = @import("mir");
const x86_64 = @import("x86_64");
const proof_core = @import("proof_core");
const platform = @import("platform");
const transform_mod = @import("transform");
const pattern_mod = @import("pattern");
const elab_mod = @import("elab");
const agent_mod = @import("agent");
const parse_mod = @import("parse");
const math_mod = @import("math");
const proof_helpers_mod = @import("proof_helpers");
const simplify_engine_mod = @import("simplify_engine");
const rules_mod = @import("rules");

const debug = platform.getenv("HEAVEN_DEBUG") != null;
// HEAVEN_DEBUG=1 ./heaven pour activer les logs.

pub const HeavenError = error{
    ExtensionNotLowered,
    EvaluationFailed,
    OutOfMemory,
    InvalidInput,
    UnsupportedExpr,
    UnknownVariable,
    TypeMismatch,
    DependentListsNotImplemented,
    UnsupportedNode,
    TimerUnsupported,
    InvalidSyntax,
    TypeError,
    ArityMismatch,
    StackOverflow,
    NoSpaceLeft,
    NotSupported,
    InputOutput,
    SystemResources,
    IsDir,
    OperationAborted,
    BrokenPipe,
    ConnectionResetByPeer,
    ConnectionTimedOut,
    NotOpenForReading,
    SocketNotConnected,
    WouldBlock,
    Canceled,
    AccessDenied,
    ProcessNotFound,
    LockViolation,
    Unexpected,
    FileTooBig,
    OpenError,
    NotALambda,
    InvalidPi,
    InvalidTypeAnn,
    CannotLowerFrontendTag,
    InvalidLambda,
    InvalidExpr,
    InvalidPatternId,
    InvalidBinding,
} || std.mem.Allocator.Error || mir.MirError || engine_expr.EvalError;

pub const Commands = struct {
    store: *Store,
    engine: *Engine,
    env: *engine_expr.Env,
    bridge: *matrix_bridge_mod.MatrixBridge,
    allocator: Allocator,
    parser: *parse_mod.Parser,
    math: *math_mod.Math,
    kb: *transform_mod.KnowledgeBase,
    skills: *skill_lib.SkillRegistry,
    qtt_env: *std.StringHashMapUnmanaged(u2),
    proof_core: *proof_core.ProofCore,
    agent: *agent_mod.Agent,
    active_theorem: *?[]const u8,
    pending_proof_request: *?[]const u8,
    proof_helpers: proof_helpers_mod.ProofHelpers,
    simplify_eng: simplify_engine_mod.SimplifyEngine,
    /// Etat MIR alloue au premier run-mir, puis partage entre les commandes.
    mir_state: ?*mir.mir_interp.RuntimeState = null,
    /// Protège l'initialisation paresseuse de l'état MIR lors du premier run concurrent.
    mir_state_mutex: mir.mir_interp.RuntimeMutex = .{},
    shell_parser: ShellParser,

    pub fn init(
        store: *Store,
        engine: *Engine,
        env: *engine_expr.Env,
        bridge: *matrix_bridge_mod.MatrixBridge,
        allocator: Allocator,
        parser: *parse_mod.Parser,
        math: *math_mod.Math,
        kb: *transform_mod.KnowledgeBase,
        skills: *skill_lib.SkillRegistry,
        qtt_env: *std.StringHashMapUnmanaged(u2),
        proof_core_: *proof_core.ProofCore,
        agent: *agent_mod.Agent,
        active_theorem: *?[]const u8,
        pending_proof_request: *?[]const u8,
    ) !Commands {
        const shell_parser = try ShellParser.init(allocator);
        parser.* = parse_mod.Parser.init(store, engine, env, allocator);
        return .{
            .store = store,
            .engine = engine,
            .env = env,
            .bridge = bridge,
            .allocator = allocator,
            .parser = parser,
            .math = math,
            .kb = kb,
            .skills = skills,
            .qtt_env = qtt_env,
            .proof_core = proof_core_,
            .agent = agent,
            .active_theorem = active_theorem,
            .pending_proof_request = pending_proof_request,
            .proof_helpers = proof_helpers_mod.ProofHelpers.init(store, allocator),
            .simplify_eng = simplify_engine_mod.SimplifyEngine.init(store, engine, env, kb, allocator),
            .mir_state = null,
            .shell_parser = shell_parser,
        };
    }

    pub fn deinit(self: *Commands) void {
        if (self.active_theorem.*) |th| {
            self.allocator.free(th);
            self.active_theorem.* = null;
        }

        self.shell_parser.deinit();
        if (self.mir_state) |state| {
            state.deinit();
            self.allocator.destroy(state);
            self.mir_state = null;
        }
    }

    /// Alloue une seule fois l'etat MIR, uniquement si run-mir est utilise.
    pub fn ensureMirState(self: *Commands) !*mir.mir_interp.RuntimeState {
        self.mir_state_mutex.lock();
        defer self.mir_state_mutex.unlock();

        if (self.mir_state) |state| return state;
        const state = try self.allocator.create(mir.mir_interp.RuntimeState);
        errdefer self.allocator.destroy(state);
        state.* = try mir.mir_interp.RuntimeState.init(
            self.allocator,
            mir.mir_interp.RuntimeState.DEFAULT_DATA_BYTES,
        );
        self.mir_state = state;
        return state;
    }

    pub fn initDefaultRules(self: *Commands) !void {
        const rules = [_]struct { op: []const u8, a_is_var: bool, b_val: i64, result_is_var: bool }{
            .{ .op = "+", .a_is_var = true, .b_val = 0, .result_is_var = true },
            .{ .op = "+", .a_is_var = false, .b_val = 0, .result_is_var = true },
            .{ .op = "*", .a_is_var = true, .b_val = 1, .result_is_var = true },
            .{ .op = "*", .a_is_var = false, .b_val = 1, .result_is_var = true },
            .{ .op = "*", .a_is_var = true, .b_val = 0, .result_is_var = false },
            .{ .op = "*", .a_is_var = false, .b_val = 0, .result_is_var = false },
        };

        for (rules) |r| {
            const x = try self.store.sym("x");
            const val = try self.store.int(r.b_val);
            const lhs = if (r.a_is_var)
                try self.store.binop(r.op, x, val)
            else
                try self.store.binop(r.op, val, x);
            const rhs = if (r.result_is_var) x else val;
            const rule = try self.store.relation("=>", &.{ lhs, rhs }, &.{});
            try self.kb.rules.append(self.allocator, rule);
        }
        {
            const x = try self.store.sym("x");
            const zero = try self.store.int(0);
            const lhs = try self.store.binop("-", x, zero);
            const rule = try self.store.relation("=>", &.{ lhs, x }, &.{});
            try self.kb.rules.append(self.allocator, rule);
        }
    }

    /// Pipeline canonique de simplification : parse → lower →
    /// basic → EGRAPH → basic. Délègue à Heaven.simplifyToId
    /// (heaven_expr.zig:2162) — la voie REPL éprouvée.
    ///
    /// Contexte soundness : « theorem a = b » était prouvé via
    /// l'ancienne voie textuelle de verifyBySimplify (comparaison
    /// de chaînes normalisant l'ordre des opérandes). Ce pipeline
    /// structurel sur Id remplace toute comparaison de chaînes.
    pub fn simplifyToId(self: *Commands, input: []const u8) !Id {
        return cas_ops.simplifyToId(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }

    pub fn eval(self: *Commands, input: []const u8) HeavenError![]u8 {
        return dispatch_ops.eval(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalRules(self: *Commands) ![]u8 {
        var buf: std.ArrayListUnmanaged(u8) = .{};
        defer buf.deinit(self.allocator);

        _ = try buf.writer(self.allocator).print("=== Knowledge Base Rules ({d}) ===\n", .{self.kb.rules.items.len});

        for (self.kb.rules.items, 0..) |rule_id, i| {
            const rule = self.store.get(rule_id);
            // Utiliser spanSliceConst pour accéder aux éléments
            const span_a = self.store.spanSliceConst(rule.span_a);
            const span_b = self.store.spanSliceConst(rule.span_b);

            if (span_a.len >= 2) {
                const lhs_str = try expr.toStringInfix(self.store, span_a[0], self.allocator);
                defer self.allocator.free(lhs_str);
                const rhs_str = try expr.toStringInfix(self.store, span_a[1], self.allocator);
                defer self.allocator.free(rhs_str);
                _ = try buf.writer(self.allocator).print("[{d}] {s} => {s}\n", .{ i, lhs_str, rhs_str });
            } else if (span_a.len >= 1 and span_b.len >= 1) {
                const lhs_str = try expr.toStringInfix(self.store, span_a[0], self.allocator);
                defer self.allocator.free(lhs_str);
                const rhs_str = try expr.toStringInfix(self.store, span_b[0], self.allocator);
                defer self.allocator.free(rhs_str);
                _ = try buf.writer(self.allocator).print("[{d}] {s} => {s}\n", .{ i, lhs_str, rhs_str });
            } else {
                _ = try buf.writer(self.allocator).print("[{d}] (tag={s}, span_a.len={d}, span_b.len={d})\n", .{ i, @tagName(rule.tag), span_a.len, span_b.len });
            }
        }

        return buf.toOwnedSlice(self.allocator);
    }

    // ─── evalSimplify : pipeline simplifyBasic → E-Graph → simplifyBasic ───
    pub fn evalSimplify(self: *Commands, input: []const u8) HeavenError![]u8 {
        return cas_ops.evalSimplify(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalHelp(self: *Commands) HeavenError![]u8 {
        return meta_ops.evalHelp(self) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalStats(self: *Commands) HeavenError![]u8 {
        return meta_ops.evalStats(self) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalType(self: *Commands, input: []const u8) HeavenError![]u8 {
        return meta_ops.evalType(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalExpand(self: *Commands, input: []const u8) HeavenError![]u8 {
        return meta_ops.evalExpand(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalLatex(self: *Commands, input: []const u8) HeavenError![]u8 {
        return format_ops.evalLatex(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalExplain(self: *Commands, input: []const u8) HeavenError![]u8 {
        return meta_ops.evalExplain(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalPlot(self: *Commands, input: []const u8) HeavenError![]u8 {
        return meta_ops.evalPlot(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalQtt(self: *Commands, input: []const u8) HeavenError![]u8 {
        return meta_ops.evalQtt(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalTrace(self: *Commands, input: []const u8) HeavenError![]u8 {
        return meta_ops.evalTrace(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn countNodes(self: *Commands, id: Id) HeavenError![]u8 {
        return meta_ops.countNodes(self, id) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn define(self: *Commands, name: []const u8, value_text: []const u8) HeavenError![]u8 {
        return defs_ops.define(self, name, value_text) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn tryFnCall(self: *Commands, input: []const u8) ?[]u8 {
        return parse_ops.tryFnCall(self, input);
    }


    pub fn evalActorDef(self: *Commands, input: []const u8, env: *engine_expr.Env) HeavenError![]u8 {
        return defs_ops.evalActorDef(self, input, env) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalMacroDef(self: *Commands, input: []const u8) HeavenError![]u8 {
        return defs_ops.evalMacroDef(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn parseLambdaShortcut(self: *Commands, name: []const u8, expr_str: []const u8) HeavenError![]u8 {
        return defs_ops.parseLambdaShortcut(self, name, expr_str) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalFnDef(self: *Commands, input: []const u8) HeavenError![]u8 {
        return defs_ops.evalFnDef(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn parseApp(self: *Commands, input: []const u8) !Id {
        return parse_ops.parseApp(self, input);
    }


    pub fn parseApplication(self: *Commands, input: []const u8) !Id {
        return parse_ops.parseApplication(self, input);
    }


    fn isIdent(s: []const u8) bool {
        return parse_ops.isIdent(s);
    }


    fn isOperatorTok(s: []const u8) bool {
        return parse_ops.isOperatorTok(s);
    }


    pub fn parseExpression(self: *Commands, input: []const u8) anyerror!Id {
        return parse_ops.parseExpression(self, input);
    }


    pub fn hasErrorNode(self: *Commands, node: *const bridge_expr.Matrix) bool {
        return parse_ops.hasErrorNode(self, node);
    }


    pub fn parseCallExpr(self: *Commands, input: []const u8) !Id {
        return parse_ops.parseCallExpr(self, input);
    }


    pub fn parseLambda(self: *Commands, input: []const u8) !Id {
        return parse_ops.parseLambda(self, input);
    }


    pub fn typeOf(self: *Commands, input: []const u8) HeavenError![]u8 {
        return meta_ops.typeOf(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn simplify(self: *Commands, input: []const u8) ![]u8 {
        return cas_ops.simplify(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn simplifyWithEGraph(self: *Commands, id: Id, qtt: ?*egraph_mod.QttCost) !Id {
        return cas_ops.simplifyWithEGraph(self, id, qtt) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn simplifyRec(self: *Commands, id: Id, depth: u32) !Id {
        return cas_ops.simplifyRec(self, id, depth) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn isFullyNumeric(self: *Commands, id: Id) bool {
        return cas_ops.isFullyNumeric(self, id);
    }


    pub fn toC(self: *Commands, ids: []const Id) HeavenError![]u8 {
        return format_ops.toC(self, ids) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn toLaTeX(self: *Commands, ids: []const Id) HeavenError![]u8 {
        return format_ops.toLaTeX(self, ids) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn toLaTeXInline(self: *Commands, id: Id) HeavenError![]u8 {
        return format_ops.toLaTeXInline(self, id) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn format(self: *Commands, id: Id) HeavenError![]u8 {
        return format_ops.format(self, id) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalGreen(self: *Commands, input: []const u8) HeavenError![]u8 {
        return runtime_ops.evalGreen(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalOptimize(self: *Commands, input: []const u8) HeavenError![]u8 {
        return runtime_ops.evalOptimize(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalAsm(self: *Commands, input: []const u8) HeavenError![]u8 {
        return runtime_ops.evalAsm(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalSExpr(self: *Commands, input: []const u8) HeavenError![]u8 {
        return runtime_ops.evalSExpr(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn substExpr(self: *Commands, input: []const u8, varname: []const u8, value: []const u8) HeavenError![]u8 {
        return runtime_ops.substExpr(self, input, varname, value) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn listRules(self: *Commands) HeavenError![]u8 {
        return meta_ops.listRules(self) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn dumpAst(self: *Commands, input: []const u8) HeavenError![]u8 {
        return format_ops.dumpAst(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }



    pub fn explain(self: *Commands, input: []const u8) HeavenError![]u8 {
        return meta_ops.explain(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn simplifyOnePass(self: *Commands, id: Id, buf: *std.ArrayListUnmanaged(u8), step: *u32) !Id {
        return cas_ops.simplifyOnePass(self, id, buf, step) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn describeKB(self: *Commands) HeavenError![]u8 {
        return meta_ops.describeKB(self) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn exprToC(self: *Commands, input: []const u8) HeavenError![]u8 {
        return format_ops.exprToC(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }

    pub fn evalTheorems(self: *Commands) ![]u8 {
        return self.proof_core.formatAll(self.allocator);
    }

    pub fn evalTheorem(self: *Commands, input: []const u8) ![]u8 {
        return proofs_ops.evalTheorem(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalProve(self: *Commands, input: []const u8) ![]u8 {
        return proofs_ops.evalProve(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }




    pub fn evalSkill(self: *Commands, input: []const u8) ![]u8 {
        return proofs_ops.evalSkill(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalLet(self: *Commands, input: []const u8) HeavenError![]u8 {
        return defs_ops.evalLet(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalMir(self: *Commands, input: []const u8) HeavenError![]u8 {
        return runtime_ops.evalMir(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalAsk(self: *Commands, input: []const u8) HeavenError![]u8 {
        return runtime_ops.evalAsk(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalJs(self: *Commands, input: []const u8) HeavenError![]u8 {
        return runtime_ops.evalJs(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn evalTransform(self: *Commands, input: []const u8) HeavenError![]u8 {
        return runtime_ops.evalTransform(self, input) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }


    pub fn mkBinop(self: *Commands, op: []const u8, a: Id, b: Id) HeavenError!Id {
        return runtime_ops.mkBinop(self, op, a, b) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }

};
