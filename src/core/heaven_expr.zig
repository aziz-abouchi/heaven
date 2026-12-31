//! Frontend Heaven - intégration du moteur de simplification EGraph
pub const MAX_PATTERN_DEPTH = 8;
const std = @import("std");
const builtin = @import("builtin");
const _is_freestanding: bool = @import("builtin").target.os.tag == .freestanding;

/// Log toujours actif sur natif, no-op sur freestanding. Le `comptime`
/// est essentiel : sans lui, Zig analyse std.debug.print qui pull-in
/// std.posix/std.Thread — interdits sur wasm32-freestanding. 2026-10-27 (E4).
inline fn debugPrint(comptime fmt: []const u8, args: anytype) void {
    if (comptime _is_freestanding) return;
    if (!platform.hasEnvVar("HEAVEN_DEBUG")) return;
    platform.debug.print(fmt, args);
}

/// Trace conditionnelle (HEAVEN_DEBUG_HTTP=1), no-op freestanding.
inline fn debugTrace(comptime fmt: []const u8, args: anytype) void {
    if (comptime _is_freestanding) return;
    if (!platform.hasEnvVar("HEAVEN_DEBUG_HTTP")) return;
    platform.debug.print(fmt, args);
}

const expr = @import("expr");
const hole_mod = @import("hole");
const engine_expr = @import("engine_expr");
const types = @import("types");
const canon = @import("canon");
const pattern = @import("pattern");
const proof = @import("proof");
const platform = @import("platform");
const mir = @import("mir");

const simplify_engine_mod = @import("simplify_engine");
const transform_mod = @import("transform");
const egraph_mod = @import("egraph");

const matrix_bridge = @import("matrix_bridge");
const parse_mod = @import("parse");
const math_mod = @import("math");
const egraph_rewriter_mod = @import("egraph_rewriter");

const commands_mod = @import("commands");
const skill_lib = @import("skill");
const proof_core_mod = @import("proof_core");
const proof_state_mod = @import("proof_state");
const tactics_mod = @import("tactics");
const type_registry_mod = @import("type_registry");
const agent_mod = @import("agent");

const elab_mod = @import("elab");
const profiler_mod = @import("profiler");
const io_handler_mod = @import("io_handler");
const expr_parser_mod = @import("expr_parser");
const std_loader = @import("std_loader");
const import_mod = @import("import");
const diff_mod = @import("diff");
const ImportState = import_mod.ImportState;
const kanren_expr_mod = @import("kanren_expr"); // Deplace dans src/logic/
const prolog_mod = @import("prolog"); // Prolog magic MVP strict (2026-11-02)
const unify_proof_mod = @import("tactics").unify_proof;
const hole_runtime_mod = @import("hole_runtime");

/// Réexport de commodité : les consommateurs historiques (`commands.zig`,
/// WASM entry) importaient ce symbole depuis `heaven_expr`. La fonction
/// vit désormais dans `io_handler.zig`, mais reste accessible via cette
/// façade tant que RFC-0001 n'est pas achevé.
pub const defaultIOHandler = io_handler_mod.defaultIOHandler;

const Store = expr.Store;
const Id = expr.Id;
const Sym = expr.Sym;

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
    InconsistentReturnType,
    CannotLowerFrontendTag,
    InvalidLambda,
    InvalidExpr,
    InvalidPatternId,
    InvalidBinding,
    UnsupportedDeriveOp,
    UnsupportedPowerVarExp,
    UnsupportedPowerType,
    LinearViolation,
    UnboundHole,
    UnknownHole,
} || std.mem.Allocator.Error || platform.fs.File.OpenError || platform.fs.File.ReadError || mir.MirError || engine_expr.EvalError;

const MacroDef = struct {
    params: []const []const u8,
    body: Id,
};

pub const HoleInfo = struct {
    id: u32,
    /// Dernière expression racine où ce trou a été observé (pour l'affichage).
    seen_in: ?Id = null,
};

// ImportState extrait dans import.zig (RFC-0001 5/5).
// Alias local ci-dessous : const ImportState = import_mod.ImportState;

// ─── Statement splitter (2026-10-27, E4 3.2a-fix) ───
// Dupliqué depuis src/runtime/test_runner.zig (lui-même local).
// TODO : extraire dans src/core/script.zig et faire pointer les deux
// call sites dessus. En attendant : duplication VISIBLE, pas un
// workaround caché. Le splitter est volontairement naïf sur les
// strings/commentaires mid-ligne — suffisant pour http_server.hvn.
pub fn isSkippable(stmt: []const u8) bool {
    const t = std.mem.trim(u8, stmt, " \t\r\n");
    if (t.len == 0) return true;
    if (t[0] == '#') return true;
    if (std.mem.startsWith(u8, t, ";;")) return true;
    if (std.mem.startsWith(u8, t, "--")) return true;
    if (std.mem.startsWith(u8, t, "//")) return true;
    return false;
}

pub fn splitStatements(
    allocator: std.mem.Allocator,
    content: []const u8,
    out: *std.ArrayListUnmanaged([]const u8),
) !void {
    var buffer = std.ArrayListUnmanaged(u8){};
    defer buffer.deinit(allocator);
    var brace_depth: i32 = 0;
    var line_iter = std.mem.splitScalar(u8, content, '\n');
    while (line_iter.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0) continue;
        if (trimmed[0] == '#') continue;
        if (std.mem.startsWith(u8, trimmed, "--")) continue;
        if (std.mem.startsWith(u8, trimmed, "//")) continue;
        if (std.mem.startsWith(u8, trimmed, ";;")) continue;

        const is_indented = line.len > 0 and (line[0] == ' ' or line[0] == '\t');
        const in_block = brace_depth > 0;
        const is_clause_continuation = is_indented and
            trimmed.len > 0 and trimmed[0] == '|';

        if (buffer.items.len > 0 and (!is_indented or is_clause_continuation) and !in_block) {
            try out.append(allocator, try allocator.dupe(u8, buffer.items));
            buffer.clearRetainingCapacity();
        }
        if (buffer.items.len > 0 and !is_clause_continuation) {
            try buffer.append(allocator, ' ');
        }
        try buffer.appendSlice(allocator, trimmed);
        for (trimmed) |c| {
            if (c == '{') brace_depth += 1;
            if (c == '}') brace_depth -= 1;
        }
    }
    if (buffer.items.len > 0) {
        try out.append(allocator, try allocator.dupe(u8, buffer.items));
    }
}

pub const Heaven = struct {
    allocator: std.mem.Allocator,
    store: *Store,
    env: *engine_expr.Env,
    type_env: types.TypeEnv,
    engine: engine_expr.Engine,
    kb: *transform_mod.KnowledgeBase,
    simplify_eng: simplify_engine_mod.SimplifyEngine,
    proof_core: proof.ProofEnv,
    // Nouveaux champs pour les mathématiques
    bridge: *matrix_bridge.MatrixBridge,
    parser: *parse_mod.Parser,
    math: math_mod.Math,
    // Pile complète (actor/macro/fn/send) — lazy via ensureCommands
    commands: ?*commands_mod.Commands = null,
    // Dépendances pour Commands.init
    skills: ?*skill_lib.SkillRegistry = null,
    qtt_env: ?*std.StringHashMapUnmanaged(u2) = null,
    proof_core_inst: ?*proof_core_mod.ProofCore = null,
    agent_inst: ?*agent_mod.Agent = null,
    active_theorem: ?[]const u8 = null,
    pending_proof_request: ?[]const u8 = null,
    in_interp: bool = false,
    green_handler_defined: bool = false,
    hole_state: hole_mod.HoleState,
    last_root_expr: ?Id = null,
    /// Namespace courant (`module M` → "M"). Utilisé pour aliasser les
    /// théorèmes sous `M.name` dans proof_core.
    current_module: ?[]const u8 = null,
    /// Forme alignee des gardes : LHS (nom+patterns+garde) de la derniere
    /// equation enregistree. Une ligne commencant par '|' (profondeur 0,
    /// contexte equation) continue cette clause : nouvelle garde, memes
    /// nom/patterns. Reset par toute ligne non-continuation reconnue
    /// comme definition/eval.
    last_eq_lhs: ?[]const u8 = null,
    /// Registre des types de données (v0 #type-dep).
    type_registry: type_registry_mod.TypeRegistry,
    /// Alias de type (`type Nom = String`). Clé = nom, valeur = cible
    /// sous forme de texte. Resolution : dans `evalTypeExpr`, si `src`
    /// est une clé, sa valeur est retournée. Pas de resolution profonde
    /// (dans les signatures) pour l'instant — chantier.
    type_aliases: std.StringHashMapUnmanaged([]const u8) = .{},
    /// Pile de modules en cours de chargement — détection de cycles.
    loading_modules: std.ArrayListUnmanaged([]const u8) = .{},
    /// v3a : mode strict opt-in. Quand actif, les définitions faites
    /// pendant un `module M` ne sont enregistrées que sous `M.x`,
    /// et `eval` refuse de résoudre `x` nu en top-level.
    strict_modules: bool = false,
    /// Noms cachés par le mode strict (accessible seulement via `M.x`).
    hidden_names: std.StringHashMapUnmanaged(void) = .{},
    /// v3b : true pendant l'init (bootstrap + stdIO). Passe a false
    /// a la sortie d'init. Distingue le prelude (ajouts silencieux,
    /// cf std/list.hvn `take zero _ = nil`) du code user.
    prelude_loading: bool = true,
    /// v3b : noms redefinis par l'user au moins une fois. Purge les
    /// clauses prelude UNE SEULE FOIS par nom ; les clauses suivantes
    /// (multi-clause) s'appendent normalement.
    user_redefined_names: std.StringHashMapUnmanaged(void) = .{},
    /// v2a : arité des constructeurs (nom → nombre d'args).
    ctor_arities: std.StringHashMapUnmanaged(u8) = .{},
    /// v2a : arité des fonctions déclarées via `sig name : ...`.
    fn_arities: std.StringHashMapUnmanaged(u8) = .{},
    /// Parseur d'expressions (extrait RFC-0001).
    expr_parser: expr_parser_mod.ExprParser,
    /// Runtime des trous (extrait RFC-0001).
    hole_runtime: hole_runtime_mod.HoleRuntime,
    /// v2b : type parent de chaque ctor (`Cons` → `Vec`).
    ctor_parents: std.StringHashMapUnmanaged([]const u8) = .{},
    /// v2d : forme du résultat d'un ctor paramétré (ex. `Cons` →
    /// `"Vec (succ _)"`, `Nil` → `"Vec zero"`). Sert à unifier
    /// le domaine déclaré (`Vec (succ n)`) avec la forme du ctor
    /// pour accumuler les bindings d'indexes dépendants avant
    /// d'instancier le RHS de l'équation.
    ctor_results: std.StringHashMapUnmanaged([]const u8) = .{},
    /// Etape 1 pipeline logique unifie (kanren_expr) : faits + query
    /// par pattern matching simple (SLD sans regles pour l'instant).
    kanren: kanren_expr_mod.Kanren,
    prolog: prolog_mod.PrologEngine,
    /// v2b : heads des domaines d'une signature (`sig f : A -> B -> C`
    /// stocke `"A B"`).
    fn_domains: std.StringHashMapUnmanaged([]const u8) = .{},
    /// v2c : domaines complets d'une signature, séparés par `\x1f`.
    /// Ex. : `"Nat\x1fVec (succ n)\x1fa"` pour `A -> B -> C`.
    fn_domains_full: std.StringHashMapUnmanaged([]const u8) = .{},
    /// État d'import en cours (v2a : `export`). null hors import.
    import_state: ?*ImportState = null,
    /// Cache d'idempotence (v2b) : chemin résolu → nom du module.
    imported_files: std.StringHashMapUnmanaged([]const u8) = .{},

    pub fn init(allocator: std.mem.Allocator) !*Heaven {
        const self = try allocator.create(Heaven);
        errdefer allocator.destroy(self);
        const store = try allocator.create(Store);
        errdefer allocator.destroy(store);
        const is_wasm = builtin.cpu.arch == .wasm32;
        const initial_nodes: usize = if (is_wasm) 16_384 else 200_000;
        const initial_pool: usize = if (is_wasm) 4_096 else 50_000;
        const initial_lits: usize = if (is_wasm) 8_192 else 100_000;
        store.* = try Store.initWithCapacity(allocator, initial_nodes, initial_pool, initial_lits);
        errdefer store.deinit();
        const env = try engine_expr.Env.create(allocator);
        const type_env = types.TypeEnv.init(allocator);

        // Créer le bridge et le parser (ils ne dépendent pas encore de l'engine)
        const bridge = try allocator.create(matrix_bridge.MatrixBridge);
        bridge.* = matrix_bridge.MatrixBridge.init(store, allocator);
        const parser = try allocator.create(parse_mod.Parser);
        // Le parser a besoin de l'engine, on le passera après

        // Créer une instance Heaven avec des champs temporaires
        self.* = .{
            .allocator = allocator,
            .store = store,
            .env = env,
            .type_env = type_env,
            .engine = undefined, // sera initialisé plus tard
            .kb = undefined,
            .simplify_eng = undefined,
            .proof_core = undefined,
            .pending_proof_request = null,
            .bridge = bridge,
            .parser = parser,
            .math = undefined,
            .hole_state = hole_mod.HoleState.init(allocator),
            .expr_parser = undefined,
            .hole_runtime = undefined,
            .type_registry = type_registry_mod.TypeRegistry.init(allocator),
            .kanren = undefined,
            .prolog = undefined,
            .loading_modules = .{},
        };

        self.expr_parser = expr_parser_mod.ExprParser.init(
            store,
            allocator,
            &self.hole_state,
            &self.last_root_expr,
        );
        self.kanren = kanren_expr_mod.Kanren.init(store, allocator);
        self.prolog = prolog_mod.PrologEngine.init(allocator);

        self.hole_runtime = hole_runtime_mod.HoleRuntime.init(
            store,
            allocator,
            &self.hole_state,
            &self.last_root_expr,
        );

        // Définir la vtable
        const heaven_vtable = engine_expr.HeavenVTable{
            .parse = parseHeavenExpr,
            .deriveId = deriveIdHeavenExpr,
            .integrateId = integrateIdHeavenExpr,
            .solveId = solveIdHeavenExpr,
            .expandId = expandIdHeavenExpr,
            .simplify = simplifyHeavenExpr,
            .kanren_query = kanrenQueryHeavenExpr,
            .prolog_fact = prologFactHeavenExpr,
            .prolog_query = prologQueryHeavenExpr,
        };

        // Initialiser l'engine DANS self.engine (champ stable du heap)
        self.engine = engine_expr.Engine.init(allocator, store, self.env, @ptrCast(self), &heaven_vtable);
        self.engine.io_handler = io_handler_mod.defaultIOHandler;

        // Tous les composants qui ont besoin de l'engine pointent sur self.engine,
        // pas sur une variable locale (sinon dangling pointer dès qu'init retourne).
        parser.* = parse_mod.Parser.init(store, &self.engine, self.env, allocator);
        self.math = math_mod.Math.init(store, &self.engine, bridge, parser, allocator);

        // Initialiser kb, simplify_eng, proof_core
        const kb = try allocator.create(transform_mod.KnowledgeBase);
        kb.* = transform_mod.KnowledgeBase.init(allocator);
        self.kb = kb;

        self.simplify_eng = simplify_engine_mod.SimplifyEngine.init(store, &self.engine, self.env, kb, allocator);

        const proof_core = proof.ProofEnv.init(allocator);
        self.proof_core = proof_core;

        // Ajouter les règles par défaut
        try self.addDefaultRules();

        // Charger le noyau logique (bootstrap.hvn) dans le FunctionRegistry
        self.loadBootstrap();

        // Charger les wrappers IO (print, readFile, writeFile, readLine)
        // dans le FunctionRegistry de l'engine.
        self.loadStdIO();

        const ctors = [_]struct { name: []const u8, arity: u8 }{
            .{ .name = "zero", .arity = 0 },  .{ .name = "Zero", .arity = 0 },
            .{ .name = "nil", .arity = 0 },   .{ .name = "Nil", .arity = 0 },
            .{ .name = "true", .arity = 0 },  .{ .name = "True", .arity = 0 },
            .{ .name = "false", .arity = 0 }, .{ .name = "False", .arity = 0 },
            // NB : `unit` et `Unit` etaient enregistres comme ctor
            // 0-arity, ce qui cassait `f unit = 42` (le pattern etait
            // lu comme ctor-match, pas comme binder). Le type unite
            // est deja represente par `()` via unit_type/unit_expr
            // dans la grammaire tree-sitter, donc ce n'est pas
            // necessaire.
            .{ .name = "succ", .arity = 1 },  .{ .name = "Succ", .arity = 1 },
        };

        for (ctors) |ctor| {
            const owned = try self.allocator.dupe(u8, ctor.name);
            const gop = try self.engine.fns.getOrPut(self.allocator, owned);
            if (gop.found_existing) {
                self.allocator.free(owned);
            } else {
                gop.value_ptr.* = .{
                    .clauses = undefined,
                    .num_clauses = 0,
                };
            }

            gop.value_ptr.ctor_arity = ctor.arity;
            //platform.dbg("[ctor-reg] {s} arity={d}\n", .{ ctor.name, ctor.arity });
        }

        // v2b : parents des ctors built-in (utilisés par la vérif de kind).
        const builtin_parents = [_]struct { ctor: []const u8, parent: []const u8 }{
            .{ .ctor = "zero", .parent = "Nat" },
            .{ .ctor = "Zero", .parent = "Nat" },
            .{ .ctor = "succ", .parent = "Nat" },
            .{ .ctor = "Succ", .parent = "Nat" },
            .{ .ctor = "nil", .parent = "List" },
            .{ .ctor = "Nil", .parent = "List" },
            .{ .ctor = "cons", .parent = "List" },
            .{ .ctor = "Cons", .parent = "List" },
            .{ .ctor = "true", .parent = "Bool" },
            .{ .ctor = "True", .parent = "Bool" },
            .{ .ctor = "false", .parent = "Bool" },
            .{ .ctor = "False", .parent = "Bool" },
        };
        for (builtin_parents) |bp| {
            const k = try self.allocator.dupe(u8, bp.ctor);
            const v = try self.allocator.dupe(u8, bp.parent);
            const gop = try self.ctor_parents.getOrPut(self.allocator, k);
            if (gop.found_existing) {
                self.allocator.free(k);
                self.allocator.free(@constCast(gop.value_ptr.*));
                gop.value_ptr.* = v;
            } else {
                gop.value_ptr.* = v;
            }
        }

        //if (self.engine.fns.get("succ")) |def| {
        //platform.dbg("[ctor-verify] succ.ctor_arity = {?d}\n", .{def.ctor_arity});
        //}

        //platform.dbg("[ctor-check] fns registered:\n", .{});
        var it = self.engine.fns.iterator();
        while (it.next()) |e| {
            platform.dbg("  - '{s}' ({d} clauses)\n", .{ e.key_ptr.*, e.value_ptr.num_clauses });
        }

        // v3b : init terminee, on passe en mode "user". Les prochains
        // noms redefinis purgeront leurs clauses prelude.
        self.prelude_loading = false;

        return self;
    }

    fn loadBootstrap(self: *Heaven) void {
        const source = platform.fs.cwd().readFileAlloc(
            self.allocator,
            "core/bootstrap.hvn",
            64 * 1024,
        ) catch |err| {
            platform.dbg("[loadBootstrap] readFileAlloc failed: {}\n", .{err});
            return;
        };
        defer self.allocator.free(source);

        var tmp_registry = engine_expr.FunctionRegistry.init(self.allocator);
        defer tmp_registry.deinit();

        _ = elab_mod.elaborateSource(
            self.allocator,
            self.store,
            source,
            &tmp_registry,
        ) catch |err| {
            platform.dbg("[loadBootstrap] elaborateSource failed: {}\n", .{err});
            return;
        };

        platform.dbg("[loadBootstrap] elaboration ok, functions count = {d}\n", .{tmp_registry.functions.count()});

        // Transférer les clauses de tmp_registry vers self.engine.fns
        var it = tmp_registry.functions.iterator();
        while (it.next()) |entry| {
            const name = entry.key_ptr.*;
            const def = entry.value_ptr.*;
            var i: u8 = 0;
            while (i < def.num_clauses) : (i += 1) {
                const clause = def.clauses[i];
                self.registerClause(name, clause.patterns[0..clause.num_patterns], clause.body) catch |err| {
                    debugPrint("[registerClause] '{s}' failed: {s}\n", .{ name, @errorName(err) });
                };
            }
        }

        platform.dbg("[loadBootstrap] after transfer, engine.fns count = {d}\n", .{self.engine.fns.count()});

        // Pont majuscule → minuscule : Add/Mul/Zero/Succ → add/mul/zero/succ
        const aliases = [_][2][]const u8{
            .{ "Add", "add" },
            .{ "Mul", "mul" },
            .{ "Zero", "zero" },
            .{ "Succ", "succ" },
        };
        for (aliases) |pair| {
            // Snapshot des clauses AVANT registerClause : celui-ci fait
            // getOrPut sur engine.fns, qui peut reallouer et invalider
            // tout getPtr. On copie les patterns+bodies.
            var snapshot: [16]engine_expr.FunctionClause = undefined;
            var n: u8 = 0;
            if (self.engine.fns.get(pair[1])) |def| {
                n = def.num_clauses;
                var i: u8 = 0;
                while (i < n) : (i += 1) snapshot[i] = def.clauses[i];
            }
            var i: u8 = 0;
            while (i < n) : (i += 1) {
                self.registerClause(
                    pair[0],
                    snapshot[i].patterns[0..snapshot[i].num_patterns],
                    snapshot[i].body,
                ) catch {};
            }
        }
    }

    /// Charge `core/io.hvn` dans le FunctionRegistry de l'engine,
    /// en évaluant chaque ligne via `evalEquation`. La fonction
    /// `print`, `readFile`, etc. deviennent ainsi accessibles au REPL.
    /// Charge io.hvn + les std/*.hvn ligne par ligne via Heaven.eval.
    /// Ce chemin passe par evalDataDecl (qui enregistre correctement
    /// les ctor_arity) contrairement à ingest/elab.
    fn loadStdIO(self: *Heaven) void {
        std_loader.loadAll(self);
    }

    pub fn getStore(self: *Heaven) *const Store {
        return self.store;
    }

    pub fn deinit(self: *Heaven) void {
        self.store.deinit();
        self.allocator.destroy(self.store);
        self.env.unref();
        self.engine.deinit();
        self.type_env.deinit();
        self.kb.deinit(self.allocator);
        self.allocator.destroy(self.kb);
        self.proof_core.deinit();
        if (self.pending_proof_request) |req| self.allocator.free(req);

        // Libérer le bridge et le parser
        self.bridge.deinit(); // si MatrixBridge a un deinit, sinon self.bridge.* n'a pas besoin
        self.allocator.destroy(self.bridge);
        self.parser.deinit(); // si Parser a un deinit
        self.allocator.destroy(self.parser);
        // math n'a pas de ressources gérées par elle-même, mais on pourrait l'appeler si nécessaire
        if (self.commands) |c| {
            c.deinit();
            self.allocator.destroy(c);
        }
        if (self.skills) |s| {
            s.deinit();
            self.allocator.destroy(s);
        }
        if (self.qtt_env) |q| {
            q.deinit(self.allocator);
            self.allocator.destroy(q);
        }
        if (self.proof_core_inst) |p| {
            p.deinit();
            self.allocator.destroy(p);
        }
        if (self.agent_inst) |a| {
            a.deinit();
            self.allocator.destroy(a);
        }

        if (self.current_module) |m| self.allocator.free(m);
        if (self.last_eq_lhs) |l| self.allocator.free(l);
        for (self.loading_modules.items) |m| self.allocator.free(m);
        self.loading_modules.deinit(self.allocator);
        {
            var it = self.hidden_names.keyIterator();
            while (it.next()) |k| self.allocator.free(k.*);
        }
        self.hidden_names.deinit(self.allocator);
        {
            var uit = self.user_redefined_names.keyIterator();
            while (uit.next()) |k| self.allocator.free(k.*);
        }
        self.user_redefined_names.deinit(self.allocator);
        {
            var it = self.ctor_arities.keyIterator();
            while (it.next()) |k| self.allocator.free(k.*);
        }
        self.ctor_arities.deinit(self.allocator);
        {
            var it = self.fn_arities.keyIterator();
            while (it.next()) |k| self.allocator.free(k.*);
        }
        self.fn_arities.deinit(self.allocator);
        {
            var it = self.ctor_parents.iterator();
            while (it.next()) |e| {
                self.allocator.free(e.key_ptr.*);
                self.allocator.free(@constCast(e.value_ptr.*));
            }
        }
        self.ctor_parents.deinit(self.allocator);
        {
            var it = self.fn_domains.iterator();
            while (it.next()) |e| {
                self.allocator.free(e.key_ptr.*);
                self.allocator.free(@constCast(e.value_ptr.*));
            }
        }
        self.fn_domains.deinit(self.allocator);
        {
            var it = self.fn_domains_full.iterator();
            while (it.next()) |e| {
                self.allocator.free(e.key_ptr.*);
                self.allocator.free(@constCast(e.value_ptr.*));
            }
        }
        self.fn_domains_full.deinit(self.allocator);
        {
            var it = self.ctor_results.iterator();
            while (it.next()) |e| {
                self.allocator.free(e.key_ptr.*);
                self.allocator.free(@constCast(e.value_ptr.*));
            }
        }
        self.ctor_results.deinit(self.allocator);
        var imp_it = self.imported_files.iterator();
        while (imp_it.next()) |e| {
            self.allocator.free(e.key_ptr.*);
            self.allocator.free(e.value_ptr.*);
        }
        self.imported_files.deinit(self.allocator);
        self.kanren.deinit();
        self.prolog.deinit();
        self.type_registry.deinit();
        {
            var alias_it = self.type_aliases.iterator();
            while (alias_it.next()) |e| {
                self.allocator.free(e.key_ptr.*);
                self.allocator.free(@constCast(e.value_ptr.*));
            }
        }
        self.type_aliases.deinit(self.allocator);
        self.hole_state.deinit();
        self.allocator.destroy(self);
    }

    pub fn ensureInit(self: *Heaven) void {
        _ = self;
    }

    /// Guards : pose la garde sur la dernière clause de `name`.
    /// Forme alignee : memorise le LHS de la derniere equation (dupe,
    /// l'ancien est libere). Le LHS memorise CONTIENT sa garde.
    fn setLastEqLhs(self: *Heaven, lhs: []const u8) !void {
        const owned = try self.allocator.dupe(u8, lhs);
        if (self.last_eq_lhs) |old| self.allocator.free(old);
        self.last_eq_lhs = owned;
    }

    fn setClauseGuard(self: *Heaven, name: []const u8, guard: ?Id) void {
        const g = guard orelse return;
        if (self.engine.fns.getPtr(name)) |fd| {
            fd.setLastGuard(g);
        }
    }

    pub fn registerClause(
        self: *Heaven,
        name: []const u8,
        patterns: []const Id,
        body: Id,
    ) !void {
        try self.registerClauseWithReturnType(name, patterns, body, null);
    }

    pub fn registerClauseWithReturnType(
        self: *Heaven,
        name: []const u8,
        patterns: []const Id,
        body: Id,
        ret_type: ?Id,
    ) !void {
        if (ret_type) |new_type| {
            if (self.engine.fns.get(name)) |existing| {
                for (existing.clauses[0..existing.num_clauses]) |clause| {
                    if (clause.return_type) |previous_type| {
                        if (!expr.structuralEql(self.store, previous_type, new_type)) {
                            return error.InconsistentReturnType;
                        }
                    }
                }
            }
        }

        const owned_key = try self.engine.allocator.dupe(u8, name);
        const result = try self.engine.fns.getOrPut(self.engine.allocator, owned_key);
        if (result.found_existing) {
            self.engine.allocator.free(owned_key); // ← clé redondante, getOrPut garde l'existante
        } else {
            result.value_ptr.* = .{ .clauses = undefined, .num_clauses = 0 };
        }
        try result.value_ptr.addClause(patterns, body, ret_type);
    }

    /// v2e : remplace les `Tag.hole` par des `Tag.evar` frais,
    /// recursivement dans les `.apply`. Permet a `unify_proof.unify`
    /// de lier les indexes dependants (`_` devient evar). Sans cette
    /// transformation, `unify` ne voit que des holes et echoue
    /// silencieusement (aucun binding dans la substitution).
    fn holesToEvars(self: *Heaven, id: Id) HeavenError!Id {
        if (id >= self.store.len()) return id;
        const node = self.store.get(id);
        switch (node.tag) {
            .hole => return self.store.mkEvar() catch return error.OutOfMemory,
            .apply => {
                // Recursive conversion may append spans to Store.pool.
                // Own the complete child list before descending into any child.
                const all = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(all);
                if (all.len < 1) return id;
                const new_fn = try self.holesToEvars(node.payload);
                var args = try self.allocator.alloc(Id, all.len - 1);
                defer self.allocator.free(args);
                var changed = (new_fn != node.payload);
                for (all[1..], 0..) |a, i| {
                    args[i] = try self.holesToEvars(a);
                    if (args[i] != a) changed = true;
                }
                if (!changed) return id;
                return self.store.apply(new_fn, args) catch return error.OutOfMemory;
            },
            else => return id,
        }
    }

    /// Desugar `f <<x:4, y:8>> = body` en
    /// `f __bs = let x = (band (shr __bs O) M) in ... in body`.
    /// Retourne null si pas de bitstring en LHS.
    fn tryDesugarBitstringStr(
        allocator: std.mem.Allocator,
        input: []const u8,
    ) !?[]u8 {
        const eq_pos = std.mem.indexOfScalar(u8, input, '=') orelse return null;
        if (eq_pos + 1 < input.len and input[eq_pos + 1] == '=') return null;
        var lhs = input[0..eq_pos];
        const open = std.mem.indexOf(u8, lhs, "<<") orelse return null;
        const close_rel = std.mem.indexOf(u8, input[open + 2 ..], ">>") orelse return null;
        const close = open + 2 + close_rel;

        const name = std.mem.trim(u8, lhs[0..open], " \t");
        if (name.len == 0) return null;
        if (std.mem.indexOfScalar(u8, name, ' ') != null) return null;

        const segments_str = input[open + 2 .. close];
        const body = std.mem.trim(u8, input[eq_pos + 1 ..], " \t");
        if (body.len == 0) return null;

        // HEAVEN:BITSTRING_P3_HE — non aligne + /little + rest:bits
        var names: [16][]const u8 = undefined;
        var sizes: [16]u32 = undefined;
        var is_little: [16]bool = undefined;
        var has_rest = false;
        var rest_idx: usize = 0;
        var n: usize = 0;
        var it = std.mem.splitScalar(u8, segments_str, ',');
        while (it.next()) |seg| {
            const s = std.mem.trim(u8, seg, " \t");
            if (s.len == 0) continue;
            const colon = std.mem.indexOfScalar(u8, s, ':') orelse return null;
            const nstr = std.mem.trim(u8, s[0..colon], " \t");
            var szstr = std.mem.trim(u8, s[colon + 1 ..], " \t");
            var little = false;
            if (std.mem.indexOfScalar(u8, szstr, '/')) |slash| {
                const modifier = std.mem.trim(u8, szstr[slash + 1 ..], " \t");
                if (std.mem.eql(u8, modifier, "little")) little = true;
                szstr = szstr[0..slash];
            }
            szstr = std.mem.trim(u8, szstr, " \t");
            if (n >= 16) return null;

            names[n] = nstr;
            is_little[n] = little;

            if (std.mem.eql(u8, szstr, "bits")) {
                if (has_rest) return null;
                has_rest = true;
                rest_idx = n;
                sizes[n] = 0;
                n += 1;
                break;
            }

            const size = std.fmt.parseInt(u32, szstr, 10) catch return null;
            if (size == 0 or size > 64) return null;
            sizes[n] = size;
            n += 1;
        }
        if (n == 0) return null;

        if (has_rest and rest_idx != n - 1) return null;

        if (has_rest) {
            var non_rest_total: u32 = 0;
            var j: usize = 0;
            while (j < n) : (j += 1) {
                if (j != rest_idx) non_rest_total += sizes[j];
            }
            if (non_rest_total >= 64) return null;
            sizes[rest_idx] = 64 - non_rest_total;
        }

        var buf = std.ArrayListUnmanaged(u8){};
        defer buf.deinit(allocator);
        try buf.appendSlice(allocator, name);
        try buf.appendSlice(allocator, " __bs = ");

        var offsets: [16]u32 = undefined;
        var total: u32 = 0;
        var i: usize = n;
        while (i > 0) {
            i -= 1;
            offsets[i] = total;
            total += sizes[i];
        }

        for (names[0..n], 0..) |nm, idx| {
            if (std.mem.eql(u8, nm, "_")) continue;
            const sz = sizes[idx];

            if (is_little[idx] and sz > 8 and (sz % 8) == 0) {
                const B: usize = sz / 8;
                var expr_buf = std.ArrayListUnmanaged(u8){};
                defer expr_buf.deinit(allocator);

                var k: usize = 0;
                while (k + 1 < B) : (k += 1) {
                    try expr_buf.appendSlice(allocator, "(bor ");
                }
                k = 0;
                while (k < B) : (k += 1) {
                    const src_byte = B - 1 - k;
                    const src_off = offsets[idx] + @as(u32, @intCast(src_byte * 8));
                    const dst_shift = @as(u32, @intCast(k * 8));
                    const term = if (dst_shift == 0)
                        try std.fmt.allocPrint(allocator, "(band (shr __bs {d}) 255)", .{src_off})
                    else
                        try std.fmt.allocPrint(allocator, "(shl (band (shr __bs {d}) 255) {d})", .{ src_off, dst_shift });
                    defer allocator.free(term);
                    try expr_buf.appendSlice(allocator, term);
                    if (k + 1 < B) try expr_buf.append(allocator, ' ');
                }
                k = 0;
                while (k + 1 < B) : (k += 1) {
                    try expr_buf.append(allocator, ')');
                }

                const let_str = try std.fmt.allocPrint(allocator, "let {s} = {s} in ", .{ nm, expr_buf.items });
                defer allocator.free(let_str);
                try buf.appendSlice(allocator, let_str);
                continue;
            }

            const mask: u64 = if (sz >= 64) ~@as(u64, 0) else (@as(u64, 1) << @intCast(sz)) - 1;
            const let_str = try std.fmt.allocPrint(allocator, "let {s} = (band (shr __bs {d}) {d}) in ", .{ nm, offsets[idx], mask });
            defer allocator.free(let_str);
            try buf.appendSlice(allocator, let_str);
        }
        try buf.appendSlice(allocator, body);
        return try buf.toOwnedSlice(allocator);
    }
    fn containsKeywordAtRoot(src: []const u8, kw: []const u8) bool {
        var in_string = false;
        var i: usize = 0;
        while (i < src.len) {
            const c = src[i];
            if (c == '"') {
                in_string = !in_string;
                i += 1;
                continue;
            }
            if (!in_string and i + kw.len <= src.len) {
                if (std.mem.eql(u8, src[i .. i + kw.len], kw)) return true;
            }
            i += 1;
        }
        return false;
    }

    pub fn normalizeLetChain(self: *Heaven, src: []const u8) HeavenError![]u8 {
        const trimmed = std.mem.trim(u8, src, " \t\r\n");
        if (!std.mem.startsWith(u8, trimmed, "let ")) {
            return self.allocator.dupe(u8, trimmed);
        }
        const after_let = trimmed["let ".len..];
        const in_pos = std.mem.indexOf(u8, after_let, " in ") orelse
            return self.allocator.dupe(u8, trimmed);
        const binding = std.mem.trim(u8, after_let[0..in_pos], " \t");
        const body = std.mem.trim(u8, after_let[in_pos + 4 ..], " \t");
        const eq = std.mem.indexOfScalar(u8, binding, '=') orelse
            return self.allocator.dupe(u8, trimmed);
        const name = std.mem.trim(u8, binding[0..eq], " \t:");
        const val = std.mem.trim(u8, binding[eq + 1 ..], " \t");
        const body_norm = try self.normalizeLetChain(body);
        defer self.allocator.free(body_norm);
        // Infixe canonique (_style_infix.md) : un corps nu comme `y + 41`
        // doit passer en S-expr AVANT l'emballage (let ...), sinon il se
        // relit comme application `y(+, 41)`. Garde : seulement si non parenthesé.
        const body_conv = if (body_norm.len > 0)
            (expr.nativeToSExpr(body_norm, self.allocator) catch null)
        else
            null;
        defer if (body_conv) |b| self.allocator.free(b);
        const body_final = body_conv orelse body_norm;
        return std.fmt.allocPrint(self.allocator, "(let {s} {s} {s})", .{ name, val, body_final });
    }

    pub fn eval(self: *Heaven, src: []const u8) HeavenError![]u8 {
        const trimmed = std.mem.trim(u8, src, " \t\n\r");
        if (trimmed.len == 0) return self.allocator.dupe(u8, "");

        // ─── Forme alignee des gardes : continuation de clause ───
        // Une ligne top-level commencant par '|' et contenant un '=' de
        // definition continue la derniere equation : "nom patterns" est
        // repris, seule la garde change.
        if (trimmed.len > 1 and trimmed[0] == '|') {
            if (self.last_eq_lhs) |prev_lhs| {
                // Extraire la garde : entre le '|' et le '=' de definition
                var eq_pos: usize = 0;
                var scan: usize = 0;
                while (std.mem.indexOfScalarPos(u8, trimmed, scan, '=')) |p| {
                    const prev: u8 = if (p > 0) trimmed[p - 1] else 0;
                    const next: u8 = if (p + 1 < trimmed.len) trimmed[p + 1] else 0;
                    const is_cmp = prev == '=' or prev == '!' or prev == '<' or prev == '>';
                    if (!is_cmp and next != '=') {
                        eq_pos = p;
                        break;
                    }
                    scan = p + 1;
                }
                if (eq_pos > 1) {
                    const guard = std.mem.trim(u8, trimmed[1..eq_pos], " \t");
                    const body = std.mem.trim(u8, trimmed[eq_pos + 1 ..], " \t");
                    if (guard.len > 0 and body.len > 0) {
                        // Nouveau LHS complet : "prev_lhs_sans_sa_garde | guard"
                        // prev_lhs contient deja sa garde -> la retirer d'abord.
                        var base_lhs = prev_lhs;
                        if (std.mem.lastIndexOfScalar(u8, prev_lhs, '|')) |bar| {
                            base_lhs = std.mem.trim(u8, prev_lhs[0..bar], " \t");
                        }
                        const joined = try std.fmt.allocPrint(self.allocator, "{s} | {s}", .{ base_lhs, guard });
                        defer self.allocator.free(joined);
                        const result = try self.evalEquation(joined, body);
                        try self.setLastEqLhs(joined);
                        return result;
                    }
                }
            }
            // '|' en tete sans precedent ou mal forme -> erreur propre,
            // pas de repli silencieux (convention #5).
            return self.allocator.dupe(u8, "\u{2717} continuation de garde sans clause precedente");
        }

        // ─── v3a : mode strict — refus des noms cachés ───
        if (self.hidden_names.count() > 0) {
            var i: usize = 0;
            while (i < trimmed.len and
                (std.ascii.isAlphanumeric(trimmed[i]) or trimmed[i] == '_')) : (i += 1)
            {}
            const first_word = trimmed[0..i];
            if (first_word.len > 0 and self.hidden_names.contains(first_word)) {
                return std.fmt.allocPrint(
                    self.allocator,
                    "✗ '{s}' inaccessible (défini dans un module en mode strict ; utilisez <module>.{s})",
                    .{ first_word, first_word },
                );
            }
        }

        // ─── Formes spéciales du langage : type / green ───
        // Doivent être routées AVANT l'évaluation générique, sinon elles
        // tombent dans l'evaluator qui ne les connaît pas et renvoie l'entrée brute.
        if (std.mem.startsWith(u8, trimmed, "type ")) {
            const inner = std.mem.trim(u8, trimmed["type ".len..], " \t");
            // Distinction : `type Nom = Cible` (alias) vs `type expr`
            // (inference). Pour un alias, `Nom` doit etre un identifiant
            // simple (pas d'espace, pas de parens).
            if (std.mem.indexOf(u8, inner, " = ")) |eq_pos| {
                const name = std.mem.trim(u8, inner[0..eq_pos], " \t");
                const target = std.mem.trim(u8, inner[eq_pos + 3 ..], " \t");
                var name_ok = name.len > 0;
                for (name) |c| {
                    if (!std.ascii.isAlphanumeric(c) and c != '_') {
                        name_ok = false;
                        break;
                    }
                }
                if (name_ok and target.len > 0) {
                    return self.evalTypeAlias(name, target);
                }
            }
            return self.evalTypeExpr(inner);
        }
        if (std.mem.startsWith(u8, trimmed, "green ")) {
            const inner = std.mem.trim(u8, trimmed["green ".len..], " \t");
            return self.evalGreenExpr(inner);
        }

        // ─── Commandes REPL à ne PAS évaluer comme des expressions ───
        const is_command = std.mem.startsWith(u8, trimmed, "type ") or
            std.mem.startsWith(u8, trimmed, "green ") or
            std.mem.eql(u8, trimmed, "help") or
            std.mem.startsWith(u8, trimmed, "help ") or
            std.mem.eql(u8, trimmed, "stats") or
            std.mem.startsWith(u8, trimmed, "stats ") or
            std.mem.eql(u8, trimmed, "theorems") or
            std.mem.startsWith(u8, trimmed, "theorems ") or
            std.mem.eql(u8, trimmed, "rules") or
            std.mem.startsWith(u8, trimmed, "rules ");

        if (is_command) {
            // Le shell va traiter ces commandes ; on ne les évalue pas ici.
            return self.allocator.dupe(u8, trimmed);
        }

        // ─── Désucrage des compréhensions (for) ───
        if (std.mem.indexOf(u8, trimmed, "(for ") != null or
            std.mem.startsWith(u8, trimmed, "for "))
        {
            // v3c : normaliser `for ...` (sans parens externes) en
            // `(for ...)` pour que desugarFor puisse le traiter.
            const normalized: []const u8 = if (std.mem.startsWith(u8, trimmed, "for "))
                try std.fmt.allocPrint(self.allocator, "({s})", .{trimmed})
            else
                try self.allocator.dupe(u8, trimmed);
            defer self.allocator.free(normalized);
            if (try self.desugarFor(normalized)) |ds| {
                platform.dbg("[DS] {s}\n", .{ds});
                defer self.allocator.free(ds);
                const r = try self.eval(ds);
                return r;
            }
        }

        // `meta` a été supprimé (2026-09-24). Alias vers `rules`.
        if (std.mem.eql(u8, trimmed, "meta") or
            std.mem.startsWith(u8, trimmed, "meta "))
        {
            return self.allocator.dupe(u8, "meta supprimé, utilisez rules");
        }

        // ─── export name1 [name2 ...] : marque des noms exportés ───
        // Hors import : no-op silencieux (utile pour taper `export x` au REPL).
        // Pendant un import : les noms sont déjà collectés par le pre-scan
        // de evalImport, donc ici on retourne juste un accusé.
        if (std.mem.startsWith(u8, trimmed, "export ")) {
            if (self.import_state) |_| {
                return self.allocator.dupe(u8, "✓ export (déjà pris en compte)");
            }
            return self.allocator.dupe(u8, "✗ export hors import (no-op)");
        }

        // ─── module M : ouvre un namespace ───
        if (std.mem.startsWith(u8, trimmed, "module ")) {
            const name = std.mem.trim(u8, trimmed["module ".len..], " \t");
            if (name.len == 0)
                return self.allocator.dupe(u8, "usage: module <nom>");
            if (self.current_module) |old| self.allocator.free(old);
            self.current_module = try self.allocator.dupe(u8, name);
            return std.fmt.allocPrint(self.allocator, "✓ module {s} ouvert", .{name});
        }

        // ─── import "path" [as Name] : charge un fichier dans un namespace ───
        if (std.mem.startsWith(u8, trimmed, "import ")) {
            return self.evalImport(trimmed["import ".len..]);
        }

        // ─── HKT-V1a : class Name [param] ───
        if (std.mem.startsWith(u8, trimmed, "class ")) {
            const rest = std.mem.trim(u8, trimmed["class ".len..], " \t");
            var it = std.mem.tokenizeAny(u8, rest, " \t");
            const cname = it.next() orelse return self.allocator.dupe(u8, "class: nom attendu");
            const owned = try self.allocator.dupe(u8, cname);
            try self.engine.class_names.put(self.engine.allocator, owned, {});
            return std.fmt.allocPrint(self.allocator, "class {s}", .{cname});
        }
        // ─── HKT-V1a : instance C T ───
        if (std.mem.startsWith(u8, trimmed, "instance ")) {
            const rest = std.mem.trim(u8, trimmed["instance ".len..], " \t");
            var it = std.mem.tokenizeAny(u8, rest, " \t");
            const cname = it.next() orelse return self.allocator.dupe(u8, "instance: C attendu");
            const tname = it.next() orelse return self.allocator.dupe(u8, "instance: T attendu");
            const key = try std.fmt.allocPrint(self.engine.allocator, "{s}|{s}", .{ cname, tname });
            try self.engine.instance_pairs.put(self.engine.allocator, key, {});
            return std.fmt.allocPrint(self.allocator, "instance {s} {s}", .{ cname, tname });
        }

        // ─── sig name : type ───
        if (std.mem.startsWith(u8, trimmed, "sig ")) {
            const rest = std.mem.trim(u8, trimmed["sig ".len..], " \t");
            const colon = std.mem.indexOfScalar(u8, rest, ':') orelse
                return self.allocator.dupe(u8, "usage: sig <name> : <type>");
            const sname = std.mem.trim(u8, rest[0..colon], " \t");
            const sty_raw = std.mem.trim(u8, rest[colon + 1 ..], " \t");
            if (sname.len == 0 or sty_raw.len == 0)
                return self.allocator.dupe(u8, "usage: sig <name> : <type>");

            // Resolution des alias : `sig f : Nom -> Int` devient
            // `String -> Int` avant parsing des domaines.
            const sty_str = try self.resolveAliasesInType(sty_raw);
            defer self.allocator.free(sty_str);

            var heads_buf = std.ArrayListUnmanaged(u8){};
            defer heads_buf.deinit(self.allocator);
            var full_buf = std.ArrayListUnmanaged(u8){};
            defer full_buf.deinit(self.allocator);

            var arity: u8 = 0;
            var depth: usize = 0;
            var start: usize = 0;
            var i: usize = 0;
            while (i < sty_str.len) {
                const c = sty_str[i];
                if (c == '(') {
                    depth += 1;
                    i += 1;
                    continue;
                }
                if (c == ')') {
                    if (depth > 0) depth -= 1;
                    i += 1;
                    continue;
                }
                if (c == '-' and i + 1 < sty_str.len and
                    sty_str[i + 1] == '>' and depth == 0)
                {
                    const domain_str = std.mem.trim(u8, sty_str[start..i], " \t");
                    const head = extractHeadName(domain_str);
                    if (heads_buf.items.len > 0)
                        try heads_buf.append(self.allocator, ' ');
                    try heads_buf.appendSlice(self.allocator, head);

                    // v2c : domaine complet (extrait le type d'un binder
                    // `(n : T)` → `T`).
                    const full_dom = extractBinderType(domain_str);
                    if (full_buf.items.len > 0)
                        try full_buf.append(self.allocator, 0x1f);
                    try full_buf.appendSlice(self.allocator, full_dom);

                    arity += 1;
                    i += 2;
                    start = i;
                    continue;
                }
                i += 1;
            }

            // fn_arities
            {
                const owned = try self.allocator.dupe(u8, sname);
                const gop = try self.fn_arities.getOrPut(self.allocator, owned);
                if (gop.found_existing) self.allocator.free(owned);
                gop.value_ptr.* = arity;
            }
            // fn_domains (heads space-separated)
            {
                const k = try self.allocator.dupe(u8, sname);
                const v = try self.allocator.dupe(u8, heads_buf.items);
                const gop = try self.fn_domains.getOrPut(self.allocator, k);
                if (gop.found_existing) {
                    self.allocator.free(k);
                    self.allocator.free(@constCast(gop.value_ptr.*));
                    gop.value_ptr.* = v;
                } else {
                    gop.value_ptr.* = v;
                }
            }
            // fn_domains_full (domaines complets, \x1f-separated)
            {
                const k = try self.allocator.dupe(u8, sname);
                const v = try self.allocator.dupe(u8, full_buf.items);
                const gop = try self.fn_domains_full.getOrPut(self.allocator, k);
                if (gop.found_existing) {
                    self.allocator.free(k);
                    self.allocator.free(@constCast(gop.value_ptr.*));
                    gop.value_ptr.* = v;
                } else {
                    gop.value_ptr.* = v;
                }
            }

            return std.fmt.allocPrint(self.allocator, "✓ sig {s} : {d} arg(s)", .{ sname, arity });
        }

        // ─── strict on|off : toggle du mode strict ───
        // En mode strict, les définitions faites pendant un `module M`
        // sont enregistrées seulement sous `M.x` (pas `x` nu).
        if (std.mem.startsWith(u8, trimmed, "strict ")) {
            const arg = std.mem.trim(u8, trimmed["strict ".len..], " \t");
            if (std.mem.eql(u8, arg, "on")) {
                self.strict_modules = true;
                return self.allocator.dupe(u8, "✓ strict mode on");
            } else if (std.mem.eql(u8, arg, "off")) {
                self.strict_modules = false;
                return self.allocator.dupe(u8, "✓ strict mode off");
            }
            return self.allocator.dupe(u8, "usage: strict on|off");
        }

        // Théorèmes / preuves / axiomes → chemin dédié (elab.zig + ProofCore)
        if (std.mem.startsWith(u8, trimmed, "theorem ")) {
            return self.evalTheorem(trimmed["theorem ".len..]);
        }
        if (std.mem.startsWith(u8, trimmed, "prove ")) {
            return self.evalProve(trimmed["prove ".len..]);
        }
        if (std.mem.startsWith(u8, trimmed, "skill ")) {
            return self.evalSkill(trimmed["skill ".len..]);
        }

        // ─── let <qtt?> <name> = <val> in <body> (natif, top-level) ───
        // Converti en S-expr puis routé vers interpForAssert (même chemin
        // que (let x 5 x) qui fonctionne déjà).
        if (std.mem.startsWith(u8, trimmed, "let ") and
            std.mem.indexOf(u8, trimmed, " in ") != null and
            std.mem.indexOf(u8, trimmed, ":=") == null)
        {
            const after_let = trimmed["let ".len..];
            var qtt_kw: ?[]const u8 = null;
            var rest_native = after_let;
            const kws = [_][]const u8{ "linear", "erased", "many" };
            for (kws) |kw| {
                if (std.mem.startsWith(u8, rest_native, kw) and
                    rest_native.len > kw.len and
                    (rest_native[kw.len] == ' ' or rest_native[kw.len] == '\t'))
                {
                    const after = std.mem.trimLeft(u8, rest_native[kw.len..], " \t");
                    if (after.len > 0 and after[0] != '=') {
                        qtt_kw = kw;
                        rest_native = after;
                        break;
                    }
                }
            }

            if (std.mem.indexOf(u8, rest_native, " in ")) |in_pos| {
                const binding = std.mem.trim(u8, rest_native[0..in_pos], " \t");
                const body = std.mem.trim(u8, rest_native[in_pos + 4 ..], " \t");

                if (std.mem.indexOfScalar(u8, binding, '=')) |eq| {
                    const name = std.mem.trim(u8, binding[0..eq], " \t:");
                    const val = std.mem.trim(u8, binding[eq + 1 ..], " \t");

                    var buf = std.ArrayListUnmanaged(u8){};
                    defer buf.deinit(self.allocator);
                    const head = if (qtt_kw) |kw|
                        try std.fmt.allocPrint(self.allocator, "let-{s}", .{kw})
                    else
                        try self.allocator.dupe(u8, "let");
                    defer self.allocator.free(head);
                    const body_norm = try self.normalizeLetChain(body);
                    defer self.allocator.free(body_norm);
                    // Infixe canonique (_style_infix.md) : un corps nu comme `y + 41`
                    // doit passer en S-expr AVANT l'emballage (let ...), sinon il se
                    // relit comme application `y(+, 41)`. Garde : seulement si non parenthesé.
                    const body_conv = if (body_norm.len > 0)
                        (expr.nativeToSExpr(body_norm, self.allocator) catch null)
                    else
                        null;
                    defer if (body_conv) |b| self.allocator.free(b);
                    const body_final = body_conv orelse body_norm;
                    try buf.writer(self.allocator).print("({s} {s} {s} {s})", .{ head, name, val, body_final });

                    if (self.parseExpression(buf.items)) |id| {
                        // (à faire pour chaque parse réussi)
                        self.last_root_expr = id;
                        const result = self.interpForAssert(id) catch id;
                        return try expr.toStringInfix(self.store, result, self.allocator);
                    } else |err| switch (err) {
                        error.LinearViolation => return std.fmt.allocPrint(self.allocator, "linear violation: '{s}' declared {s}, used wrong number of times", .{ name, qtt_kw orelse "many" }),
                        else => return self.allocator.dupe(u8, "syntax error in let"),
                    }
                }
            }
        }

        // Les lignes mécanismes (actor/macro/fn/send/state) → Commands
        const is_mechanism = std.mem.startsWith(u8, trimmed, "let actor ") or
            std.mem.startsWith(u8, trimmed, "let macro ") or
            std.mem.startsWith(u8, trimmed, "fn ") or
            std.mem.startsWith(u8, trimmed, "send(") or
            std.mem.startsWith(u8, trimmed, "state(") or
            std.mem.startsWith(u8, trimmed, "spawn(") or
            std.mem.startsWith(u8, trimmed, "let ");

        if (is_mechanism) {
            if (self.ensureCommands()) |cmds| {
                return cmds.eval(src) catch |err| {
                    return switch (err) {
                        error.OutOfMemory => HeavenError.OutOfMemory,
                        else => HeavenError.EvaluationFailed,
                    };
                };
            }
            return self.allocator.dupe(u8, trimmed);
        }

        // Assertions sémantiques dans le REPL
        if (std.mem.startsWith(u8, trimmed, "(test ") or
            std.mem.startsWith(u8, trimmed, "(assert_eq ") or
            std.mem.startsWith(u8, trimmed, "(assert_err "))
        {
            return self.evalAssertion(trimmed);
        }

        // Assertions natives :
        //   test "name": lhs == rhs
        //   test "name": assert_err expr
        //   assert_eq lhs == rhs
        //   assert_err expr
        if (std.mem.startsWith(u8, trimmed, "test \"") or
            std.mem.startsWith(u8, trimmed, "assert_eq ") or
            std.mem.startsWith(u8, trimmed, "assert_err "))
        {
            const r = try self.evalAssertionNative(trimmed);
            return r;
        }

        // ROUTING S-EXPR : (let ...) / (lambda ...) / (+ 1 2) / toute S-expr pure
        if (trimmed.len > 0 and trimmed[0] == '(') {
            // let/lambda → interpForAssert (engine ne gère pas bind au top-level)
            if (containsKeywordAtRoot(trimmed, "let ") or
                containsKeywordAtRoot(trimmed, "lambda"))
            {
                // Le vrai parseur d'abord : `bridge.importExpr` est l'ancien mini-parseur
                // infixe des matrices, qui lit "a" comme un symbole (F1 : une chaine
                // litterale + un `let` laissaient l'expression non evaluee).
                const parsed = self.parseExpression(trimmed) catch self.bridge.importExpr(trimmed);
                if (parsed) |id| {
                    const result = self.interpForAssert(id) catch id;
                    return try expr.toStringInfix(self.store, result, self.allocator);
                } else |_| {}
            }
            // P0 diag 2026-10-21 -- detect multi-S-expr sur une ligne
            if (trimmed.len > 0 and trimmed[0] == '(') {
                var depth: i32 = 0;
                var split_pos: ?usize = null;
                var si: usize = 0;
                while (si < trimmed.len) : (si += 1) {
                    if (trimmed[si] == '(') {
                        depth += 1;
                    } else if (trimmed[si] == ')') {
                        depth -|= 1;
                        if (depth == 0 and si + 1 < trimmed.len) {
                            const next = std.mem.trimLeft(u8, trimmed[si + 1 ..], " \t\n\r");
                            if (next.len > 0 and next[0] == '(') {
                                split_pos = si + 1;
                                break;
                            }
                        }
                    }
                }
                if (split_pos) |sp| {
                    const head = std.mem.trim(u8, trimmed[0..sp], " \t\n\r");
                    const tail = std.mem.trim(u8, trimmed[sp..], " \t\n\r");
                    if (head.len > 0) {
                        _ = try self.eval(head);
                    }
                    if (tail.len > 0) return self.eval(tail);
                }
            }
            // Autres S-expr : parse + engine.eval direct
            // Fix 2026-09-25 : utiliser parseExpression (pas bridge.importExpr).
            // Le bridge a son propre parser qui ne gere pas les lambdas
            // `(\x. ...)` : il produit apply(sym("\x.x"), ...) au lieu de
            // apply(lambda, ...), d'ou l'ArityMismatch en beta-reduction.
            if (self.parseExpression(trimmed)) |id| {
                const parsed_node = self.store.get(id);
                // The short \x.body syntax is lowered directly to a Core
                // lambda, but the Engine's named-function arity table does
                // not describe anonymous lambdas. Route direct lambda
                // applications through the Core interpreter instead.
                if (parsed_node.tag == .apply and
                    parsed_node.payload < self.store.len() and
                    self.store.get(parsed_node.payload).tag == .lambda)
                {
                    const evaluated = try self.interpForAssert(id);
                    return try expr.toStringInfix(self.store, evaluated, self.allocator);
                }
                self.engine.fuel = 1_000_000;
                const evaluated = self.engine.eval(id) catch |err| {
                    return std.fmt.allocPrint(self.allocator, "[eval error] {}", .{err});
                };
                const result_str = try expr.toStringInfix(self.store, evaluated, self.allocator);
                return result_str;
            } else |_| {}
        }

        if (std.mem.startsWith(u8, trimmed, "(relation ")) {
            const inner = trimmed["(relation ".len .. trimmed.len - 1];
            return self.addRelation(inner);
        }

        if (std.mem.startsWith(u8, trimmed, "simplify ")) {
            const expr_str = std.mem.trim(u8, trimmed["simplify ".len..], " ");
            return self.simplify(expr_str);
        }

        if (std.mem.startsWith(u8, trimmed, "(simplify ")) {
            const inner = trimmed["(simplify ".len .. trimmed.len - 1];
            return self.simplify(inner);
        }

        if (std.mem.startsWith(u8, trimmed, "derive ")) {
            const rest = std.mem.trim(u8, trimmed["derive ".len..], " ");
            return self.derive(rest, "x");
        }
        if (std.mem.startsWith(u8, trimmed, "integrate ")) {
            const rest = std.mem.trim(u8, trimmed["integrate ".len..], " ");
            return self.integrate(rest, "x");
        }
        if (std.mem.startsWith(u8, trimmed, "solve ")) {
            const rest = std.mem.trim(u8, trimmed["solve ".len..], " ");
            return self.solve(rest, "x");
        }
        if (std.mem.startsWith(u8, trimmed, "expand ")) {
            const rest = std.mem.trim(u8, trimmed["expand ".len..], " ");
            return self.expand(rest);
        }
        if (std.mem.startsWith(u8, trimmed, "plot ")) {
            const rest = std.mem.trim(u8, trimmed["plot ".len..], " ");
            return self.plot(rest, "x");
        }
        if (std.mem.eql(u8, trimmed, "meta") or std.mem.eql(u8, trimmed, "rules")) {
            return self.listRules();
        }

        // ─── diff lower <expr> : montre la desucration sucre -> 6 primitives ───
        if (std.mem.startsWith(u8, trimmed, "diff lower ")) {
            return self.evalDiffLower(trimmed["diff lower ".len..]);
        }

        // ─── Logic : fact / query (etape 1 pipeline logique unifie) ───
        // Une ligne contenant " = " est une définition équationnelle
        // (ex. `fact n = n * fact (n - 1)`), pas un fait kanren.
        const is_definition = std.mem.indexOf(u8, trimmed, " = ") != null;
        if (std.mem.startsWith(u8, trimmed, "fact ") and !is_definition) {
            return self.evalFact(trimmed["fact ".len..]);
        }
        if (std.mem.startsWith(u8, trimmed, "query ") and !is_definition) {
            return self.evalQuery(trimmed["query ".len..]);
        }

        // ─── Déclaration de type : data Name params = C1 | C2 args | ... ───
        if (std.mem.startsWith(u8, trimmed, "data ")) {
            return self.evalDataDecl(trimmed["data ".len..]);
        }

        // ─── Desugar bitstring : f <<x:4, y:8>> = body ───
        // Doit etre fait AVANT le split sur '=' car les ':' et ',' du
        // bitstring faussent la tokenisation en patterns.
        if (std.mem.indexOf(u8, trimmed, "<<") != null and
            std.mem.indexOf(u8, trimmed, ">>") != null)
        {
            if (try tryDesugarBitstringStr(self.allocator, trimmed)) |rewritten| {
                defer self.allocator.free(rewritten);
                return self.eval(rewritten);
            }
        }

        // ─── DÉFINITION DE FONCTION (syntaxe équationnelle) ───
        // Vérifier d'abord := (walrus) avant = pour éviter la confusion
        if (std.mem.indexOf(u8, trimmed, ":=")) |walrus_pos| {
            // := trouvé : convertir en = et traiter comme équation
            const before = trimmed[0..walrus_pos];
            const after = trimmed[walrus_pos + 2 ..];
            const converted = try std.fmt.allocPrint(self.allocator, "{s}={s}", .{ before, after });
            defer self.allocator.free(converted);
            // Re-parser la string convertie
            if (std.mem.indexOfScalar(u8, converted, '=')) |eq_pos| {
                const lhs = std.mem.trim(u8, converted[0..eq_pos], " ");
                const rhs = std.mem.trim(u8, converted[eq_pos + 1 ..], " ");
                if (!std.mem.startsWith(u8, lhs, "(") and lhs.len > 0 and rhs.len > 0) {
                    return self.evalEquation(lhs, rhs);
                }
            }
        } else {
            // Chercher le premier '=' de DÉFINITION : non précédé de
            // !, <, >, = (sinon ==/!=/<=/>=), non suivi de '=' (==).
            // Nécessaire depuis les gardes : `f x | x == 0 = 0` doit
            // couper sur le DERNIER =, pas sur celui du ==.
            var scan: usize = 0;
            while (std.mem.indexOfScalarPos(u8, trimmed, scan, '=')) |eq_pos| {
                const prev: u8 = if (eq_pos > 0) trimmed[eq_pos - 1] else 0;
                const next: u8 = if (eq_pos + 1 < trimmed.len) trimmed[eq_pos + 1] else 0;
                const is_comparison = prev == '=' or prev == '!' or prev == '<' or prev == '>';
                if (!is_comparison and next != '=') {
                    const lhs = std.mem.trim(u8, trimmed[0..eq_pos], " ");
                    const rhs = std.mem.trim(u8, trimmed[eq_pos + 1 ..], " ");
                    if (!std.mem.startsWith(u8, lhs, "(") and lhs.len > 0 and rhs.len > 0) {
                        return self.evalEquation(lhs, rhs);
                    }
                    break;
                }
                scan = eq_pos + 1;
            }
        }

        if (std.mem.startsWith(u8, trimmed, "latex ")) {
            const inner = std.mem.trim(u8, trimmed["latex ".len..], " \t");
            if (self.ensureCommands()) |cmds| {
                return cmds.evalLatex(inner) catch |err| switch (err) {
                    error.OutOfMemory => HeavenError.OutOfMemory,
                    else => HeavenError.EvaluationFailed,
                };
            }
            return self.allocator.dupe(u8, "✗ commands unavailable");
        }

        // ─── ÉVALUATION GÉNÉRIQUE (infixe + application) ───
        // 0. Si la chaîne commence par '(', c'est du S-expr explicite.
        //    Parser via parseExpression puis engine.eval. Nécessaire pour
        //    les cas comme `((\x.x) 42)` où nativeToSExpr échoue (lexer
        //    rejette `\`) et où le fallback tokenize ne voit qu'UN token
        //    (à cause des parens imbriquées) et retourne la chaîne brute.
        if (trimmed[0] == '(') {
            const id = self.parseExpression(trimmed) catch {
                return self.allocator.dupe(u8, trimmed);
            };
            const evaluated = self.engine.eval(id) catch |err| {
                return std.fmt.allocPrint(self.allocator, "[eval error] {}", .{err});
            };
            return expr.toStringInfix(self.store, evaluated, self.allocator);
        }

        // 1. Essayer la conversion infixe → S‑expression (opérateurs binaires)
        if (expr.nativeToSExpr(trimmed, self.allocator)) |sexpr| {
            defer self.allocator.free(sexpr);
            if (sexpr.len > 0 and sexpr[0] == '(') {
                const id = try self.parseExpression(sexpr);
                // Utiliser engine.eval pour l'évaluation
                const evaluated = try self.engine.eval(id);
                return expr.toStringInfix(self.store, evaluated, self.allocator);
            }
        } else |_| {}

        // 2. Sinon, tenter comme une application de fonction (nom arg1 arg2 ...)
        var tokens = std.ArrayListUnmanaged([]const u8){};
        defer tokens.deinit(self.allocator);
        var start: usize = 0;
        var depth: usize = 0;
        var in_token = false;
        for (trimmed, 0..) |c, i| {
            if (c == '(') {
                if (depth == 0 and !in_token) {
                    start = i;
                    in_token = true;
                }
                depth += 1;
            } else if (c == ')') {
                if (depth > 0) depth -= 1;
                if (depth == 0 and in_token) {
                    try tokens.append(self.allocator, trimmed[start .. i + 1]);
                    in_token = false;
                    start = i + 1;
                }
            } else if (c == ' ' and depth == 0) {
                if (in_token) {
                    try tokens.append(self.allocator, trimmed[start..i]);
                    in_token = false;
                }
                start = i + 1;
            } else if (depth == 0 and !in_token) {
                start = i;
                in_token = true;
            }
        }
        if (in_token) try tokens.append(self.allocator, trimmed[start..]);

        if (tokens.items.len >= 2) {
            const func_name = tokens.items[0];
            const ops = [_][]const u8{ "+", "-", "*", "/", "^", "%", "==", "!=", "<", ">", "<=", ">=" };
            var is_op = false;
            for (ops) |op| {
                if (std.mem.eql(u8, func_name, op)) {
                    is_op = true;
                    break;
                }
            }
            if (!is_op) {
                var sexpr = std.ArrayListUnmanaged(u8){};
                defer sexpr.deinit(self.allocator);
                try sexpr.append(self.allocator, '(');
                try sexpr.appendSlice(self.allocator, func_name);
                for (tokens.items[1..]) |arg| {
                    try sexpr.append(self.allocator, ' ');
                    try sexpr.appendSlice(self.allocator, arg);
                }
                try sexpr.append(self.allocator, ')');
                const s = try sexpr.toOwnedSlice(self.allocator);
                defer self.allocator.free(s);
                const id = try self.parseExpression(s);
                // Utiliser engine.eval pour l'évaluation
                const evaluated = try self.engine.eval(id);
                return expr.toStringInfix(self.store, evaluated, self.allocator);
            }
        }
        // Atome nu : priorité à l'Env, puis résolution par le moteur.
        // Cela permet notamment d'évaluer les fonctions zéro-argument.
        if (trimmed.len > 0 and trimmed[0] != '(' and
            std.mem.indexOfScalar(u8, trimmed, ' ') == null)
        {
            const sym = try self.store.interner.intern(trimmed);

            // Les variables liées conservent la priorité.
            if (self.env.get(sym)) |val| {
                return expr.toStringInfix(self.store, val, self.allocator);
            }

            // Résolution des fonctions globales et symboles spéciaux.
            const id = try self.store.symId(sym);
            const evaluated = self.engine.eval(id) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.UnboundVariable, error.UnknownSymbol =>
                    return self.allocator.dupe(u8, trimmed),
                else => return error.EvaluationFailed,
            };

            return expr.toStringInfix(self.store, evaluated, self.allocator);
        }
        return self.allocator.dupe(u8, trimmed);
    }

    /// import "path" [as Name] :
    ///   - lit le fichier ligne par ligne,
    ///   - évalue chaque ligne avec current_module = Name,
    ///   - les fn/let/theorem sont aliasés sous `Name.x` dans
    ///     engine.fns (fn/let) ou proof_core.theorems (theorem).
    /// Le nom de module est déduit du basename (sans extension) si
    /// `as Name` est absent.
    fn evalImport(self: *Heaven, src: []const u8) HeavenError![]u8 {
        return import_mod.evalImport(self, src) catch |err| switch (err) {
            error.OutOfMemory => HeavenError.OutOfMemory,
        };
    }

    /// diff lower <expr> : parse puis lower, affiche le diff structurel
    /// entre l'AST brut et l'AST reduit aux 6 primitives.
    fn evalDiffLower(self: *Heaven, src: []const u8) HeavenError![]u8 {
        const trimmed = std.mem.trim(u8, src, " \t");
        if (trimmed.len == 0)
            return self.allocator.dupe(u8, "usage: diff lower <expr>");

        const raw = self.parseExpression(trimmed) catch |err| {
            return std.fmt.allocPrint(self.allocator, "✗ parse error: {}", .{err});
        };
        const lowered = self.store.lowerRec(raw) catch |err| {
            return std.fmt.allocPrint(self.allocator, "✗ lower error: {}", .{err});
        };

        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(self.allocator);

        var d = diff_mod.AstDiff.init(self.store);
        d.use_color = false;
        d.print(buf.writer(self.allocator), raw, lowered) catch |err| {
            return std.fmt.allocPrint(self.allocator, "✗ diff error: {}", .{err});
        };

        return buf.toOwnedSlice(self.allocator) catch error.OutOfMemory;
    }

    /// Etape 1 pipeline logique unifie : `fact name arg1 arg2 ...`
    /// enregistre un fait dans le KB kanren. Chaque arg est une
    /// expression parseable (sym, lit, etc.).
    fn evalFact(self: *Heaven, src: []const u8) HeavenError![]u8 {
        const trimmed = std.mem.trim(u8, src, " \t");
        if (trimmed.len == 0)
            return self.allocator.dupe(u8, "usage: fact name arg1 arg2 ...");

        var it = std.mem.tokenizeAny(u8, trimmed, " \t");
        const name = it.next() orelse
            return self.allocator.dupe(u8, "usage: fact name arg1 arg2 ...");

        var args = std.ArrayListUnmanaged(Id){};
        defer args.deinit(self.allocator);

        while (it.next()) |tok| {
            const id = self.parseExpression(tok) catch |err| {
                return std.fmt.allocPrint(
                    self.allocator,
                    "\u{2717} fact {s}: arg '{s}' invalide: {}",
                    .{ name, tok, err },
                );
            };
            try args.append(self.allocator, id);
        }

        const rel = self.store.relation(name, args.items, &.{}) catch {
            return self.allocator.dupe(u8, "\u{2717} fact: construction relation echouee");
        };
        self.kanren.assertFact(rel) catch return error.OutOfMemory;

        return std.fmt.allocPrint(
            self.allocator,
            "\u{2713} fact {s} ({d} arg(s))",
            .{ name, args.items.len },
        );
    }

    /// Etape 1 pipeline logique unifie : `query name arg1 arg2 ...`
    /// ou `_` designe une variable de pattern. Retourne le nombre
    /// de solutions trouvees dans le KB kanren.
    fn evalQuery(self: *Heaven, src: []const u8) HeavenError![]u8 {
        const trimmed = std.mem.trim(u8, src, " \t");
        if (trimmed.len == 0)
            return self.allocator.dupe(u8, "usage: query name arg1 arg2 ...");

        var it = std.mem.tokenizeAny(u8, trimmed, " \t");
        const name = it.next() orelse
            return self.allocator.dupe(u8, "usage: query name arg1 arg2 ...");

        var args = std.ArrayListUnmanaged(Id){};
        defer args.deinit(self.allocator);
        var hole_idx: u32 = 0;

        while (it.next()) |tok| {
            if (std.mem.eql(u8, tok, "_")) {
                const h = self.store.hole(hole_idx) catch return error.OutOfMemory;
                try args.append(self.allocator, h);
                hole_idx += 1;
            } else {
                const id = self.parseExpression(tok) catch |err| {
                    return std.fmt.allocPrint(
                        self.allocator,
                        "\u{2717} query {s}: arg '{s}' invalide: {}",
                        .{ name, tok, err },
                    );
                };
                try args.append(self.allocator, id);
            }
        }

        const pat = self.store.relation(name, args.items, &.{}) catch {
            return self.allocator.dupe(u8, "\u{2717} query: construction pattern echouee");
        };
        var stream = self.kanren.queryPattern(pat) catch return error.OutOfMemory;
        defer stream.deinit();

        if (stream.len() == 0)
            return std.fmt.allocPrint(self.allocator, "\u{2717} query {s}: aucune solution", .{name});

        return std.fmt.allocPrint(
            self.allocator,
            "\u{2713} query {s}: {d} solution(s)",
            .{ name, stream.len() },
        );
    }

    fn evalDataDecl(self: *Heaven, src: []const u8) HeavenError![]u8 {
        // Syntaxe supportée (v0) :
        //   data Name = C1 | C2 args | ...
        //   data Name a b = C1 | ...
        //   data Name (n : Nat) = C1 | ...
        //   data Name (n : Nat) (m : Nat) = ...
        //   Mix possible : data Name a (n : Nat) = ...
        const eq_pos = std.mem.indexOfScalar(u8, src, '=') orelse
            return self.allocator.dupe(u8, "syntax error in data: '=' manquant");
        const head = std.mem.trim(u8, src[0..eq_pos], " \t");
        const rhs = std.mem.trim(u8, src[eq_pos + 1 ..], " \t");

        // 1. Parse la partie gauche : nom + params.
        //    Parcours caractère par caractère pour gérer proprement
        //    les params parenthésés équilibrés (parenthèses imbriquées
        //    incluses : (n : Vec a), (f : a -> b), etc.).
        var cursor: usize = 0;

        // 1a. Nom du type : suite jusqu'au 1er espace, '(' ou '<'.
        while (cursor < head.len and
            head[cursor] != ' ' and head[cursor] != '\t' and
            head[cursor] != '<') : (cursor += 1)
        {}
        const type_name = head[0..cursor];
        if (type_name.len == 0)
            return self.allocator.dupe(u8, "syntax error: nom de type manquant");

        var params: std.ArrayListUnmanaged(type_registry_mod.ParamInfo) = .{};
        defer {
            for (params.items) |p| self.allocator.free(p.name);
            params.deinit(self.allocator);
        }

        // 1b. Params : boucle jusqu'à la fin de `head`.
        while (cursor < head.len) {
            // Skip les espaces.
            while (cursor < head.len and
                (head[cursor] == ' ' or head[cursor] == '\t')) : (cursor += 1)
            {}
            if (cursor >= head.len) break;

            if (head[cursor] == '(') {
                // Param typé : extraire le bloc parenthésé équilibré.
                const open = cursor;
                cursor += 1;
                var depth: usize = 1;
                while (cursor < head.len and depth > 0) : (cursor += 1) {
                    if (head[cursor] == '(') depth += 1 else if (head[cursor] == ')') depth -|= 1;
                }
                if (depth != 0)
                    return self.allocator.dupe(u8, "syntax error: '(' non fermée dans params");
                // Bloc = head[open..cursor] (inclus les deux parenthèses).
                const inner = std.mem.trim(u8, head[open + 1 .. cursor - 1], " \t");
                const colon = std.mem.indexOfScalar(u8, inner, ':') orelse
                    return self.allocator.dupe(u8, "syntax error: ':' attendu dans (nom : Type)");
                const pname = std.mem.trim(u8, inner[0..colon], " \t");
                const ptype_str = std.mem.trim(u8, inner[colon + 1 ..], " \t");
                if (pname.len == 0 or ptype_str.len == 0)
                    return self.allocator.dupe(u8, "syntax error: param vide");

                const ptype = self.parseExpression(ptype_str) catch
                    return self.allocator.dupe(u8, "syntax error: type de param invalide");
                try params.append(self.allocator, .{
                    .name = try self.allocator.dupe(u8, pname),
                    .ty = ptype,
                });
            } else if (head[cursor] == '<') {
                // Paramètres génériques : <a>, <a, b>, <a : Type>.
                const open = cursor;
                cursor += 1;
                var depth: usize = 1;
                while (cursor < head.len and depth > 0) : (cursor += 1) {
                    if (head[cursor] == '<') depth += 1 else if (head[cursor] == '>') depth -|= 1;
                }
                if (depth != 0)
                    return self.allocator.dupe(u8, "syntax error: '<' non fermée dans params");
                const inner = std.mem.trim(u8, head[open + 1 .. cursor - 1], " \t");
                var pit = std.mem.tokenizeAny(u8, inner, ",");
                while (pit.next()) |raw| {
                    const p = std.mem.trim(u8, raw, " \t");
                    if (p.len == 0) continue;
                    if (std.mem.indexOfScalar(u8, p, ':')) |colon| {
                        const pname = std.mem.trim(u8, p[0..colon], " \t");
                        const ptype_str = std.mem.trim(u8, p[colon + 1 ..], " \t");
                        if (pname.len == 0 or ptype_str.len == 0)
                            return self.allocator.dupe(u8, "syntax error: param vide");
                        const ptype = self.parseExpression(ptype_str) catch
                            return self.allocator.dupe(u8, "syntax error: type de param invalide");
                        try params.append(self.allocator, .{
                            .name = try self.allocator.dupe(u8, pname),
                            .ty = ptype,
                        });
                    } else {
                        try params.append(self.allocator, .{
                            .name = try self.allocator.dupe(u8, p),
                            .ty = null,
                        });
                    }
                }
            } else {
                // Param non typé : identifiant jusqu'au prochain espace, '(' ou '<'.
                const start = cursor;
                while (cursor < head.len and
                    head[cursor] != ' ' and
                    head[cursor] != '\t' and
                    head[cursor] != '(' and
                    head[cursor] != '<') : (cursor += 1)
                {}
                if (cursor == start) break; // sécurité
                const pname = head[start..cursor];
                try params.append(self.allocator, .{
                    .name = try self.allocator.dupe(u8, pname),
                    .ty = null,
                });
            }
        }

        // 2. Parse les constructeurs.
        var ctors: std.ArrayListUnmanaged(type_registry_mod.CtorInfo) = .{};
        defer {
            for (ctors.items) |c| {
                self.allocator.free(c.name);
                self.allocator.free(c.arg_types);
            }
            ctors.deinit(self.allocator);
        }

        var ctor_idx: u8 = 0;
        var it = std.mem.splitScalar(u8, rhs, '|');
        while (it.next()) |raw| {
            const ctor_str = std.mem.trim(u8, raw, " \t");
            if (ctor_str.len == 0) continue;

            // Nom = premier token.
            var name_end: usize = 0;
            while (name_end < ctor_str.len and
                ctor_str[name_end] != ' ' and
                ctor_str[name_end] != '\t') : (name_end += 1)
            {}
            const ctor_name = ctor_str[0..name_end];

            // Args (v0 : tokens séparés par espaces, en respectant les parens).
            var arg_types: std.ArrayListUnmanaged(Id) = .{};
            errdefer arg_types.deinit(self.allocator);

            var i = name_end;
            while (i < ctor_str.len) {
                while (i < ctor_str.len and
                    (ctor_str[i] == ' ' or ctor_str[i] == '\t')) : (i += 1)
                {}
                if (i >= ctor_str.len) break;

                if (ctor_str[i] == '(') {
                    var depth: usize = 1;
                    const arg_start = i;
                    i += 1;
                    while (i < ctor_str.len and depth > 0) : (i += 1) {
                        if (ctor_str[i] == '(') depth += 1 else if (ctor_str[i] == ')') depth -|= 1;
                    }
                    const arg_raw = ctor_str[arg_start..i];
                    // Resolution alias : `data D = C Age` traite Age
                    // comme sa cible si c'est un alias.
                    const arg_str = self.resolveAliasesInType(arg_raw) catch arg_raw;
                    defer if (arg_str.ptr != arg_raw.ptr) self.allocator.free(@constCast(arg_str));
                    const arg_id = self.parseExpression(arg_str) catch
                        try self.store.sym(arg_str);
                    try arg_types.append(self.allocator, arg_id);
                } else {
                    const arg_start = i;
                    while (i < ctor_str.len and
                        ctor_str[i] != ' ' and
                        ctor_str[i] != '\t') : (i += 1)
                    {}
                    const arg_raw = ctor_str[arg_start..i];
                    // Resolution alias (idem).
                    const arg_str = self.resolveAliasesInType(arg_raw) catch arg_raw;
                    defer if (arg_str.ptr != arg_raw.ptr) self.allocator.free(@constCast(arg_str));
                    const arg_id = self.parseExpression(arg_str) catch
                        try self.store.sym(arg_str);
                    try arg_types.append(self.allocator, arg_id);
                }
            }

            // Capture l'arité AVANT toOwnedSlice : la méthode vide la
            // liste, donc une lecture ultérieure donnerait 0.
            const arity: u8 = @intCast(arg_types.items.len);
            const my_ctor_tag: u8 = ctor_idx;
            ctor_idx += 1;

            try ctors.append(self.allocator, .{
                .name = try self.allocator.dupe(u8, ctor_name),
                .arity = arity,
                .arg_types = try arg_types.toOwnedSlice(self.allocator),
            });

            // v3a : en mode strict pendant un module, on enregistre
            // le ctor sous `M.Ctor` au lieu de `Ctor`. Sinon comportement
            // historique.
            const in_strict_module = self.strict_modules and self.current_module != null;

            if (in_strict_module) {
                const qualified = try std.fmt.allocPrint(
                    self.allocator,
                    "{s}.{s}",
                    .{ self.current_module.?, ctor_name },
                );
                const owned = qualified;
                const gop = try self.engine.fns.getOrPut(self.allocator, owned);
                if (gop.found_existing) {
                    self.allocator.free(owned);
                } else {
                    gop.value_ptr.* = .{ .clauses = undefined, .num_clauses = 0 };
                }
                gop.value_ptr.ctor_arity = arity;
                if (!gop.found_existing) gop.value_ptr.ctor_tag = my_ctor_tag;

                // Cacher le nom nu
                const hidden_key = try self.allocator.dupe(u8, ctor_name);
                const hgop = self.hidden_names.getOrPut(self.allocator, hidden_key) catch {
                    self.allocator.free(hidden_key);
                    return error.OutOfMemory;
                };
                if (hgop.found_existing) self.allocator.free(hidden_key);
            } else {
                const owned = try self.allocator.dupe(u8, ctor_name);
                const gop = try self.engine.fns.getOrPut(self.allocator, owned);
                if (gop.found_existing) {
                    self.allocator.free(owned);
                } else {
                    gop.value_ptr.* = .{ .clauses = undefined, .num_clauses = 0 };
                }
                gop.value_ptr.ctor_arity = arity;
                // Mode non strict : une redeclaration remplace le tag du nom nu et de l'alias qualifie.
                // La branche stricte conserve le premier tag (test dedie).
                gop.value_ptr.ctor_tag = my_ctor_tag;

                // Aliaser aussi sous `M.Ctor` si on est dans un module.
                // Sans ca, `import "..." as M` puis `M.Ctor` echoue en
                // UnknownSymbol (les ctor etaient enregistres seulement
                // sous leur nom nu).
                if (self.current_module) |m| {
                    const qualified = try std.fmt.allocPrint(
                        self.allocator,
                        "{s}.{s}",
                        .{ m, ctor_name },
                    );
                    const qowned = qualified;
                    const qgop = try self.engine.fns.getOrPut(self.allocator, qowned);
                    if (qgop.found_existing) {
                        self.allocator.free(qowned);
                    } else {
                        qgop.value_ptr.* = .{ .clauses = undefined, .num_clauses = 0 };
                    }
                    qgop.value_ptr.ctor_arity = arity;
                    qgop.value_ptr.ctor_tag = my_ctor_tag;
                }
            }

            // Les métadonnées suivent la qualification du constructeur
            // en mode strict. Hors mode strict, conserver les noms courts.
            const metadata_name = if (in_strict_module)
                try std.fmt.allocPrint(
                    self.allocator,
                    "{s}.{s}",
                    .{ self.current_module.?, ctor_name },
                )
            else
                ctor_name;
            defer if (in_strict_module) self.allocator.free(metadata_name);

            // v2a : arité du constructeur.
            {
                const k = try self.allocator.dupe(u8, metadata_name);
                const g = try self.ctor_arities.getOrPut(self.allocator, k);
                if (g.found_existing) self.allocator.free(k);
                g.value_ptr.* = arity;
            }

            // v2b : type parent du constructeur.
            {
                const k = try self.allocator.dupe(u8, metadata_name);
                const v = try self.allocator.dupe(u8, type_name);
                const g = try self.ctor_parents.getOrPut(self.allocator, k);
                if (g.found_existing) {
                    self.allocator.free(k);
                    self.allocator.free(@constCast(g.value_ptr.*));
                    g.value_ptr.* = v;
                } else {
                    g.value_ptr.* = v;
                }
            }

            // v2d : forme du résultat pour les types paramétrés.
            // Une redéclaration non paramétrée invalide l'ancien résultat.
            if (params.items.len >= 1) {
                const result_str = if (arity == 0)
                    try std.fmt.allocPrint(self.allocator, "{s} zero", .{type_name})
                else
                    try std.fmt.allocPrint(self.allocator, "{s} (succ _)", .{type_name});
                const k = try self.allocator.dupe(u8, metadata_name);
                const g = try self.ctor_results.getOrPut(self.allocator, k);
                if (g.found_existing) {
                    self.allocator.free(k);
                    self.allocator.free(@constCast(g.value_ptr.*));
                    g.value_ptr.* = result_str;
                } else {
                    g.value_ptr.* = result_str;
                }
            } else if (self.ctor_results.fetchRemove(metadata_name)) |kv| {
                self.allocator.free(kv.key);
                self.allocator.free(@constCast(kv.value));
            }
        }

        // Nombre de constructeurs n-aires du data, pose sur chaque constructeur
        // enregistre (nom nu et/ou qualifie `M.nom`). Cf. FunctionDef.ctor_data_nary.
        {
            var nary: u8 = 0;
            for (ctors.items) |c| {
                if (c.arity > 0) nary +|= 1;
            }
            for (ctors.items) |c| {
                const heap_tagless = std.mem.eql(u8, type_name, "List") and
                    std.mem.eql(u8, c.name, "cons");
                var kinds = [_]engine_expr.FieldKind{.unknown} ** 8;
                for (c.arg_types, 0..) |ty, ti| {
                    if (ti >= kinds.len) break;
                    kinds[ti] = self.fieldKindOfType(ty);
                }
                if (self.engine.fns.getPtr(c.name)) |fdp| {
                    fdp.ctor_data_nary = nary;
                    fdp.ctor_heap_tagless = heap_tagless;
                    fdp.ctor_field_kinds = kinds;
                }
                if (self.current_module) |m| {
                    const q = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ m, c.name });
                    defer self.allocator.free(q);
                    if (self.engine.fns.getPtr(q)) |fdp| {
                        fdp.ctor_data_nary = nary;
                        fdp.ctor_heap_tagless = heap_tagless;
                        fdp.ctor_field_kinds = kinds;
                    }
                }
            }
        }


        // En mode non strict, conserver les métadonnées courtes historiques
        // ET publier une copie qualifiée pour éviter les collisions inter-modules.
        const in_strict_module = self.strict_modules and self.current_module != null;
        if (!in_strict_module) {
            if (self.current_module) |module| {
                for (ctors.items) |c| {
                    const qualified = try std.fmt.allocPrint(
                        self.allocator, "{s}.{s}", .{ module, c.name },
                    );
                    defer self.allocator.free(qualified);

                    // Arity
                    {
                        const k = try self.allocator.dupe(u8, qualified);
                        const g = try self.ctor_arities.getOrPut(self.allocator, k);
                        if (g.found_existing) self.allocator.free(k);
                        g.value_ptr.* = c.arity;
                    }

                    // Parent
                    {
                        const k = try self.allocator.dupe(u8, qualified);
                        const v = try self.allocator.dupe(u8, type_name);
                        const g = try self.ctor_parents.getOrPut(self.allocator, k);
                        if (g.found_existing) {
                            self.allocator.free(k);
                            self.allocator.free(@constCast(g.value_ptr.*));
                        }
                        g.value_ptr.* = v;
                    }

                    // Résultat des types paramétrés
                    if (params.items.len >= 1) {
                        const result_str = if (c.arity == 0)
                            try std.fmt.allocPrint(self.allocator, "{s} zero", .{type_name})
                        else
                            try std.fmt.allocPrint(self.allocator, "{s} (succ _)", .{type_name});
                        const k = try self.allocator.dupe(u8, qualified);
                        const g = try self.ctor_results.getOrPut(self.allocator, k);
                        if (g.found_existing) {
                            self.allocator.free(k);
                            self.allocator.free(@constCast(g.value_ptr.*));
                        }
                        g.value_ptr.* = result_str;
                    } else if (self.ctor_results.fetchRemove(qualified)) |kv| {
                        self.allocator.free(kv.key);
                        self.allocator.free(@constCast(kv.value));
                    }
                }
            }
        }

        // 3. Enregistre dans le TypeRegistry.
        const info = type_registry_mod.TypeInfo{
            .name = try self.allocator.dupe(u8, type_name),
            .params = try params.toOwnedSlice(self.allocator),
            .ctors = try ctors.toOwnedSlice(self.allocator),
        };
        try self.type_registry.register(info);

        return std.fmt.allocPrint(
            self.allocator,
            "✓ data {s} registered ({d} param(s), {d} constructor(s))",
            .{ type_name, info.params.len, info.ctors.len },
        );
    }

    const CtorKind = enum { base, step, unparam };
    const DomainKind = enum { base, step, any, unparam };

    /// Qualifie récursivement les constructeurs dans un motif de clause.
    /// Les variables ordinaires et les expressions hors motifs restent intactes.
    fn qualifyCtorPattern(self: *Heaven, id: Id) HeavenError!Id {
        const node = self.store.get(id);
        switch (node.tag) {
            .sym => {
                const name = self.store.interner.resolve(node.payload);
                const module = self.current_module orelse return id;
                const qualified = if (std.mem.indexOfScalar(u8, name, '.') == null)
                    try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ module, name })
                else
                    try self.allocator.dupe(u8, name);
                defer self.allocator.free(qualified);


                // Ne jamais transformer une variable en nom de module.
                if (!self.ctor_arities.contains(qualified)) return id;
                if (std.mem.eql(u8, name, qualified)) return id;

                return try self.store.sym(qualified);
            },
            .apply => {
                // Copier le span avant toute opération susceptible de réallouer le pool.
                var saved = try self.store.dupSpan(node.span_a);
                defer saved.deinit(self.allocator);

                // Convention Store.apply : [fonction, argument0, ...].
                if (saved.items.len == 0) return id;

                const new_func = try self.qualifyCtorPattern(saved.items[0]);
                var args = std.ArrayListUnmanaged(Id){};
                defer args.deinit(self.allocator);

                var changed = new_func != saved.items[0];

                for (saved.items[1..]) |arg| {
                    const new_arg = try self.qualifyCtorPattern(arg);
                    try args.append(self.allocator, new_arg);
                    if (new_arg != arg) changed = true;
                }

                if (!changed) return id;
                return try self.store.apply(new_func, args.items);
            },
            else => return id,
        }
    }

    /// Résout un nom de constructeur pour consulter ses métadonnées.
    /// En module strict, un nom court appartient au module courant ;
    /// un nom déjà qualifié reste explicite. Aucun repli global.
    /// Hors module strict, conserve l'indexation historique.
    fn resolveCtorMetadataName(self: *Heaven, name: []const u8) HeavenError![]u8 {
        if (self.strict_modules) {
            if (self.current_module) |module| {
                if (std.mem.indexOfScalar(u8, name, '.') == null) {
                    return std.fmt.allocPrint(
                        self.allocator,
                        "{s}.{s}",
                        .{ module, name },
                    );
                }
            }
        }
        return self.allocator.dupe(u8, name);
    }

    /// v2c : classifie un ctor d'un type paramétré.
    /// - arity 0 → base (`Nil : Vec zero`)
    /// - arity > 0 → step (`Cons : Vec (succ _)`)
    /// - type non paramétré → unparam (pas de convention)
    fn ctorKind(self: *Heaven, ctor: []const u8) CtorKind {
        const arity = self.ctor_arities.get(ctor) orelse return .unparam;
        const parent = self.ctor_parents.get(ctor) orelse return .unparam;
        const info = self.type_registry.get(parent) orelse return .unparam;
        if (info.params.len == 0) return .unparam;
        return if (arity == 0) .base else .step;
    }

    /// v2c : classifie un domaine `Vec zero` (base) vs `Vec (succ _)` (step).
    fn domainKind(self: *Heaven, domain: Id, parent_name: []const u8) DomainKind {
        if (domain >= self.store.len()) return .any;
        const node = self.store.get(domain);
        if (node.tag == .sym) {
            const nm = self.store.interner.resolve(node.payload);
            if (std.mem.eql(u8, nm, parent_name)) return .unparam;
            return .any;
        }
        if (node.tag != .apply) return .any;
        const head = self.store.get(node.payload);
        if (head.tag != .sym) return .any;
        const head_name = self.store.interner.resolve(head.payload);
        if (!std.mem.eql(u8, head_name, parent_name)) return .any;
        const args = self.store.spanSliceConst(node.span_a);
        // args[0] = head (sym Parent), args[1] = index
        if (args.len < 2) return .any;
        const idx = args[1];
        if (idx >= self.store.len()) return .any;
        const idx_node = self.store.get(idx);
        if (idx_node.tag == .sym) {
            const nm = self.store.interner.resolve(idx_node.payload);
            if (std.mem.eql(u8, nm, "zero")) return .base;
            return .any;
        }
        if (idx_node.tag == .apply) {
            const fnode = self.store.get(idx_node.payload);
            if (fnode.tag == .sym) {
                const nm = self.store.interner.resolve(fnode.payload);
                if (std.mem.eql(u8, nm, "succ")) return .step;
            }
            return .any;
        }
        return .any;
    }

    /// v2c : vérifie que `ctor` peut matcher un domaine décrit par `domain_str`.
    /// Retourne true si compatible (ou si on ne peut pas trancher).
    fn checkCtorDomainKind(self: *Heaven, ctor: []const u8, domain_str: []const u8) bool {
        const ck = self.ctorKind(ctor);
        if (ck == .unparam) return true;
        const parent = self.ctor_parents.get(ctor) orelse return true;
        const d_id = self.parseExpression(domain_str) catch return true;
        const dk = self.domainKind(d_id, parent);
        if (dk == .any or dk == .unparam) return true;
        return switch (ck) {
            .base => dk == .base,
            .step => dk == .step,
            .unparam => true,
        };
    }

    fn desugarFor(self: *Heaven, line: []const u8) !?[]const u8 {
        const FOR = "(for ";
        const pos = std.mem.indexOf(u8, line, FOR) orelse return null;

        var depth: usize = 0;
        var end: usize = pos;
        var i = pos;
        while (i < line.len) : (i += 1) {
            if (line[i] == '(') depth += 1;
            if (line[i] == ')') {
                depth -|= 1;
                if (depth == 0) {
                    end = i + 1;
                    break;
                }
            }
        }
        if (end <= pos) return null;

        const inner = line[pos + 5 .. end - 1];

        var parts: [3][]const u8 = undefined;
        var np: usize = 0;
        var d: usize = 0;
        var start: usize = 0;
        for (inner, 0..) |c, j| {
            if (c == '(') d += 1;
            if (c == ')') d -= 1;
            if (c == ' ' and d == 0) {
                if (np < 3 and j > start) {
                    parts[np] = inner[start..j];
                    np += 1;
                }
                start = j + 1;
            }
        }
        if (np < 3 and inner.len > start) {
            parts[np] = inner[start..];
            np += 1;
        }
        if (np < 2) return null;

        const gen = std.mem.trim(u8, parts[0], " ");
        if (gen.len < 3 or gen[0] != '(') return null;
        const gen_inner = gen[1 .. gen.len - 1];
        const arrow = std.mem.indexOf(u8, gen_inner, "<-") orelse return null;
        const var_name = std.mem.trim(u8, gen_inner[0..arrow], " ");
        const src = std.mem.trim(u8, gen_inner[arrow + 2 ..], " ");

        var pred: ?[]const u8 = null;
        var body: []const u8 = parts[np - 1];
        if (np == 3) {
            const w = std.mem.trim(u8, parts[1], " ");
            if (std.mem.startsWith(u8, w, "(when ") and w[w.len - 1] == ')') {
                pred = w[6 .. w.len - 1];
                body = parts[2];
            }
        }

        const src_ds = (try self.desugarFor(src)) orelse src;
        const body_ds = (try self.desugarFor(body)) orelse body;

        var buf = std.ArrayListUnmanaged(u8){};
        defer buf.deinit(self.allocator);
        const w2 = buf.writer(self.allocator);
        try w2.writeAll(line[0..pos]);
        if (pred) |p| {
            const p_ds = (try self.desugarFor(p)) orelse p;
            try w2.print("(map (λ{s}. {s}) (filter (λ{s}. {s}) {s}))", .{ var_name, body_ds, var_name, p_ds, src_ds });
        } else {
            try w2.print("(map (λ{s}. {s}) {s})", .{ var_name, body_ds, src_ds });
        }
        try w2.writeAll(line[end..]);
        const result = try buf.toOwnedSlice(self.allocator);
        platform.dbg("[DESUGAR FOR] IN:  {s}\n", .{line});
        platform.dbg("[DESUGAR FOR] OUT: {s}\n", .{result});
        return result;
    }

    /// Parse un body d'equation. Si le rhs est un S-expr (`(f ...)` ou
    /// `f (- n 1)` : symbole suivi d'un argument non-operateur), utiliser
    /// parseSExpr apres normalisation des operateurs. Sinon parseExpression.
    ///
    /// Corrige : `f n = f (- n 1)` -> parseExpression (tree-sitter)
    /// produit apply(apply(f, [-]), [n, 1]) au lieu de apply(f, [apply(-, [n, 1])]).
    /// Convertit `let x = v in body` en S-expr `(let x v body)`.
    /// Recurse sur body. Gere strings (ignorer '=' et ' in ' dedans).
    fn convertLetIn(self: *Heaven, src: []const u8) HeavenError![]u8 {
        const trimmed = std.mem.trim(u8, src, " \t\r\n");
        if (!std.mem.startsWith(u8, trimmed, "let ")) {
            return self.allocator.dupe(u8, trimmed);
        }
        var eq_pos: ?usize = null;
        var i: usize = 4;
        while (i < trimmed.len) : (i += 1) {
            const c = trimmed[i];
            if (c == '"') {
                i += 1;
                while (i < trimmed.len and trimmed[i] != '"') : (i += 1) {
                    if (trimmed[i] == '\\' and i + 1 < trimmed.len) i += 1;
                }
                continue;
            }
            if (c == '=') {
                const prev: u8 = if (i > 0) trimmed[i - 1] else 0;
                const next: u8 = if (i + 1 < trimmed.len) trimmed[i + 1] else 0;
                const is_cmp = prev == '=' or prev == '<' or prev == '>' or prev == '!';
                if (!is_cmp and next != '=') {
                    eq_pos = i;
                    break;
                }
            }
        }
        const eq = eq_pos orelse return self.allocator.dupe(u8, trimmed);
        const name = std.mem.trim(u8, trimmed[4..eq], " \t\r\n");
        var in_pos: ?usize = null;
        {
            var depth: i32 = 0;
            var j: usize = eq + 1;
            while (j < trimmed.len) {
                const c = trimmed[j];
                if (c == '"') {
                    j += 1;
                    while (j < trimmed.len and trimmed[j] != '"') : (j += 1) {
                        if (trimmed[j] == '\\' and j + 1 < trimmed.len) j += 1;
                    }
                    j += 1;
                    continue;
                }
                if (c == '(') depth += 1;
                if (c == ')') depth -|= 1;
                // Chercher " in" suivi de whitespace ou fin de chaine.
                // (le body peut suivre sur la ligne suivante : 'let x = 5 in\n  x')
                if (depth == 0 and j + 3 <= trimmed.len and
                    std.mem.eql(u8, trimmed[j .. j + 3], " in"))
                {
                    const after = j + 3;
                    const is_boundary = after == trimmed.len or
                        trimmed[after] == ' ' or trimmed[after] == '\t' or
                        trimmed[after] == '\n' or trimmed[after] == '\r';
                    if (is_boundary) {
                        in_pos = j;
                        break;
                    }
                }
                j += 1;
            }
        }
        const ip = in_pos orelse return self.allocator.dupe(u8, trimmed);
        const val_raw = std.mem.trim(u8, trimmed[eq + 1 .. ip], " \t\r\n");
        const rest_raw = std.mem.trim(u8, trimmed[ip + 3 ..], " \t\r\n");
        const val_conv = try convertLetIn(self, val_raw);
        defer self.allocator.free(val_conv);
        const rest_conv = try convertLetIn(self, rest_raw);
        defer self.allocator.free(rest_conv);
        // Wrapper la valeur ET le rest si ce sont des applications multi-tokens.
        const val_wrapped = if (val_conv.len > 0 and
            (val_conv[0] == '(' or std.mem.indexOfScalar(u8, val_conv, ' ') == null))
            try self.allocator.dupe(u8, val_conv)
        else
            try std.fmt.allocPrint(self.allocator, "({s})", .{val_conv});
        defer self.allocator.free(val_wrapped);
        const rest_wrapped = if (rest_conv.len > 0 and
            (rest_conv[0] == '(' or std.mem.indexOfScalar(u8, rest_conv, ' ') == null))
            try self.allocator.dupe(u8, rest_conv)
        else
            try std.fmt.allocPrint(self.allocator, "({s})", .{rest_conv});
        defer self.allocator.free(rest_wrapped);
        return std.fmt.allocPrint(self.allocator, "(let {s} {s} {s})", .{ name, val_wrapped, rest_wrapped });
    }

    fn parseBodySmart(self: *Heaven, rhs_raw: []const u8) HeavenError!Id {
        const rhs = std.mem.trim(u8, rhs_raw, " \t\r\n");
        if (rhs.len == 0) return error.InvalidSyntax;
        // Haskell-style : `let x = v in body` -> convertir en S-expr.
        if (std.mem.startsWith(u8, rhs, "let ")) {
            const converted = try convertLetIn(self, rhs);
            defer self.allocator.free(converted);
            return self.parseExpression(converted);
        }
        // Si le body est deja un S-expr, parseExpression suffit (il
        // reconnait '(...)' au premier caractere).
        if (rhs[0] == '(') return self.parseExpression(rhs);

        // Detection du style `sym arg1 arg2...` : symbole alphanumerique
        // suivi d'un espace puis d'un argument (alphanum, '_', '(').
        // Cas typique : `f (- n 1)`.
        var looks_like_application = false;
        {
            var i: usize = 0;
            while (i < rhs.len and (std.ascii.isAlphanumeric(rhs[i]) or
                rhs[i] == '_' or rhs[i] == '?' or rhs[i] == '.')) : (i += 1)
            {}
            if (i > 0 and i < rhs.len and rhs[i] == ' ') {
                var j = i;
                while (j < rhs.len and rhs[j] == ' ') : (j += 1) {}
                if (j < rhs.len) {
                    const c = rhs[j];
                    looks_like_application = std.ascii.isAlphanumeric(c) or
                        c == '_' or c == '(' or c == '?';
                }
            }
        }

        if (!looks_like_application) return self.parseExpression(rhs);

        // Entourer de parentheses et confier a parseExpression : il gere
        // correctement les operateurs infix en contexte parenthese
        // (verifie avec u2 : `f n = (f (- n 1))` marche).
        const wrapped = try std.fmt.allocPrint(self.allocator, "({s})", .{rhs});
        defer self.allocator.free(wrapped);
        return self.parseExpression(wrapped);
    }

    fn evalEquation(self: *Heaven, lhs: []const u8, rhs: []const u8) HeavenError![]u8 {
        // NB : setLastEqLhs est appelé en FIN de parcours (juste avant le
        // return de succès), PAS en tête -- la forme alignée lit
        // last_eq_lhs pendant son exécution ; le libérer en cours de
        // route = use-after-free (corruption tas, cf bisection 867ec43
        // sain / 89ead1f crash).
        // ─── Guards : `f p | cond = body` ───
        // '|' à profondeur 0 du LHS sépare patterns / garde. (Un '|'
        // n'a pas d'autre lecture légale dans un LHS d'équation.)
        var lhs_eff = lhs;
        var ret_type_str: ?[]const u8 = null;
        {
            var depth: usize = 0;
            var i: usize = 0;
            while (i + 1 < lhs_eff.len) : (i += 1) {
                if (lhs_eff[i] == '(') depth += 1 else if (lhs_eff[i] == ')') {
                    if (depth > 0) depth -= 1;
                } else if (depth == 0 and lhs_eff[i] == '-' and lhs_eff[i + 1] == '>') {
                    ret_type_str = std.mem.trim(u8, lhs_eff[i + 2 ..], " \t");
                    lhs_eff = std.mem.trim(u8, lhs_eff[0..i], " \t");
                    break;
                }
            }
        }
        var guard_str: ?[]const u8 = null;
        {
            var depth: usize = 0;
            var i: usize = 0;
            while (i < lhs_eff.len) : (i += 1) {
                const c = lhs_eff[i];
                if (c == '(') depth += 1 else if (c == ')') {
                    if (depth > 0) depth -= 1;
                } else if (c == '|' and depth == 0) {
                    guard_str = std.mem.trim(u8, lhs_eff[i + 1 ..], " \t");
                    lhs_eff = std.mem.trim(u8, lhs_eff[0..i], " \t");
                    break;
                }
            }
        }

        // Tokeniser le LHS avec gestion des parenthèses
        var tokens = std.ArrayListUnmanaged([]const u8){};
        defer tokens.deinit(self.allocator);

        var start: usize = 0;
        var depth: usize = 0;
        var in_token = false;
        for (lhs_eff, 0..) |c, i| {
            if (c == '(') {
                if (depth == 0) {
                    // `f(x) = ...` : fermer le nom avant la parenthèse,
                    // le groupe `(x)` devient son propre token.
                    if (in_token) {
                        try tokens.append(self.allocator, lhs_eff[start..i]);
                    }
                    start = i;
                    in_token = true;
                }
                depth += 1;
            } else if (c == ')') {
                depth -|= 1;
                if (depth == 0 and in_token) {
                    try tokens.append(self.allocator, lhs_eff[start .. i + 1]);
                    in_token = false;
                    start = i + 1;
                }
            } else if (c == ' ' and depth == 0) {
                if (in_token) {
                    try tokens.append(self.allocator, lhs_eff[start..i]);
                    in_token = false;
                }
                start = i + 1;
            } else if (depth == 0 and !in_token) {
                start = i;
                in_token = true;
            }
        }
        if (in_token) try tokens.append(self.allocator, lhs_eff[start..]);

        if (tokens.items.len == 0) return error.InvalidSyntax;

        const name = tokens.items[0];
        // REFUS shadowing magic : un nom reserve du noyau ne peut pas
        // etre redefini comme fonction utilisateur (evite que `if`,
        // `let`, `perform`, etc. soient accidentellement enregistres
        // comme equations).
        {
            const magics_reserves = [_][]const u8{
                // Note : `if`, `let`, `seq`, `block`, `tuple`, `delay`,
                // `force`, `perform`, `handle` ne sont PAS dans cette liste :
                // ils apparaissent legitimement dans des corps non-equations
                // (let-in imbrique, perform/handle) et le parser les envoie
                // parfois a evalEquation a cause d'un `=` dans la ligne
                // (ex: `g x = if c (let y = ...) 0` a 3 `=`).
                "raw_syscall",     "raw_syscall6",
                "string_ptr",      "string_length",
                "string_concat",   "int_to_string",
                "str_eq",          "int_eq",
                "peek_byte",       "poke_byte",
                "peek_int64",      "poke_int64",
                "memset",          "raw_alloc",
                "raw_free",        "target_os",
                "string_of_bytes", "handle_rec",
                "__handle_rec_k",  "add_task",
                "schedule",        "yield",
                "task_state",
            };
            for (magics_reserves) |m| {
                if (std.mem.eql(u8, name, m)) {
                    return std.fmt.allocPrint(
                        self.allocator,
                        "\u{2717} '{s}' est reserve (magic). Choix d'un autre nom.",
                        .{name},
                    );
                }
            }
        }
        var patterns = std.ArrayListUnmanaged(Id){};
        defer patterns.deinit(self.allocator);

        for (tokens.items[1..]) |tok_raw| {
            var tok = tok_raw;
            // `(v)` sans espace ni parenthèse interne = pattern variable ;
            // `(cons h t)` reste un apply de constructeur.
            if (tok.len >= 2 and tok[0] == '(' and tok[tok.len - 1] == ')') {
                const inner = tok[1 .. tok.len - 1];
                if (inner.len > 0 and std.mem.indexOfAny(u8, inner, " ()") == null) {
                    tok = inner;
                }
            }
            const parsed = try self.parseExpression(tok);
            if (platform.hasEnvVar("HEAVEN_DEBUG")) {
                const pn = self.store.get(parsed);
                platform.dbg("[PATTERN] {s} -> {s}\\n", .{tok, @tagName(pn.tag)});
            }
            if (platform.hasEnvVar("HEAVEN_DEBUG")) {
                const pn = self.store.get(parsed);
                platform.dbg("[PATTERN-PARSE] tok=<{s}> id={d} tag={s}\\n",
                    .{ tok, parsed, @tagName(pn.tag) });
                if (pn.tag == .apply) {
                    const fnn = self.store.get(pn.payload);
                    if (fnn.tag == .sym) {
                        platform.dbg("[PATTERN-PARSE] func=<{s}>\\n",
                            .{self.store.interner.resolve(fnn.payload)});
                    }
                } else if (pn.tag == .sym) {
                    platform.dbg("[PATTERN-PARSE] sym=<{s}>\\n",
                        .{self.store.interner.resolve(pn.payload)});
                }
            }
            
if (platform.hasEnvVar("HEAVEN_DEBUG")) {
    const pn = self.store.get(parsed);
    platform.dbg("[PATTERN-PARSE] tok=<{s}> id={d} tag={s}\n",
        .{ tok, parsed, @tagName(pn.tag) });
    if (pn.tag == .apply) {
        const fnn = self.store.get(pn.payload);
        if (fnn.tag == .sym) {
            platform.dbg("[PATTERN-PARSE] func=<{s}>\n",
                .{self.store.interner.resolve(fnn.payload)});
        }
    }
}
const id = try self.qualifyCtorPattern(parsed);
            try patterns.append(self.allocator, id);
        }

        const body = try parseBodySmart(self, rhs);
        const return_type_id: ?Id = if (ret_type_str) |raw|
            try self.parseExpression(raw)
        else
            null;
        var guard_id: ?Id = null;
        if (guard_str) |gs_raw| {
            const gs = std.mem.trim(u8, gs_raw, " \t");
            if (std.mem.eql(u8, gs, "true") or std.mem.eql(u8, gs, "otherwise")) {
                guard_id = try self.store.lit(.{ .boolean = true });
            } else if (std.mem.eql(u8, gs, "false")) {
                guard_id = try self.store.lit(.{ .boolean = false });
            } else if (expr.nativeToSExpr(gs, self.allocator)) |sexpr| {
                defer self.allocator.free(sexpr);
                // nativeToSExpr rend (== x 0) ; evalMagic expose "="
                // mais pas "==" (magics engine_expr). '==' n'y apparaît
                // qu'en tête d'application. NB : PAS de std.mem.replace
                // in-place — src/dest doivent être non-overlapping (le
                // remplacement 4→3 octets en place corrompt le tas :
                // SIGSEGV différé dans le DebugAllocator, cf gdb).
                if (std.mem.indexOf(u8, sexpr, "(== ") == null) {
                    guard_id = try self.parseExpression(sexpr);
                } else {
                    var out = std.ArrayListUnmanaged(u8){};
                    defer out.deinit(self.allocator);
                    var r: usize = 0;
                    while (r < sexpr.len) {
                        if (sexpr[r] == '(' and r + 3 < sexpr.len and
                            sexpr[r + 1] == '=' and sexpr[r + 2] == '=' and
                            sexpr[r + 3] == ' ')
                        {
                            try out.appendSlice(self.allocator, "(= ");
                            r += 4;
                        } else {
                            try out.append(self.allocator, sexpr[r]);
                            r += 1;
                        }
                    }
                    guard_id = try self.parseExpression(out.items);
                }
            } else |_| {
                guard_id = try self.parseExpression(gs);
            }
        }

        // ─── v2a : vérification d'arité / forme des patterns ───
        // Si une signature a été déclarée via `sig name : ...`, vérifier :
        //  1. le nombre de patterns = arité attendue
        //  2. chaque pattern `(Ctor args)` a le bon nombre d'args
        if (self.fn_arities.get(name)) |expected| {
            if (patterns.items.len != expected) {
                return std.fmt.allocPrint(
                    self.allocator,
                    "✗ arity mismatch : {s} attend {d} pattern(s), reçu {d}",
                    .{ name, expected, patterns.items.len },
                );
            }
        }
        for (patterns.items) |p| {
            const pn = self.store.get(p);
            if (pn.tag != .apply) continue;
            const p_all = self.store.spanSliceConst(pn.span_a);
            if (p_all.len < 1) continue;
            const head_node = self.store.get(pn.payload);
            if (head_node.tag != .sym) continue;
            const head_name = self.store.interner.resolve(head_node.payload);
            const metadata_name = try self.resolveCtorMetadataName(head_name);
            defer self.allocator.free(metadata_name);
            if (self.ctor_arities.get(metadata_name)) |ctor_arity| {
                const n_args = p_all.len - 1;
                if (n_args != ctor_arity) {
                    return std.fmt.allocPrint(
                        self.allocator,
                        "✗ ctor {s} attend {d} arg(s), reçu {d}",
                        .{ head_name, ctor_arity, n_args },
                    );
                }
            }
        }

        // ─── v2b : vérifier que chaque ctor pattern appartient au bon type ───
        if (self.fn_domains.get(name)) |heads_str| {
            var hit = std.mem.tokenizeScalar(u8, heads_str, ' ');
            var idx: usize = 0;
            while (hit.next()) |expected_head| : (idx += 1) {
                if (idx >= patterns.items.len) break;
                const p_id = patterns.items[idx];
                const pn2 = self.store.get(p_id);
                var p_ctor_name: ?[]const u8 = null;
                var resolved_ctor_name: ?[]u8 = null;
                defer if (resolved_ctor_name) |n| self.allocator.free(n);
                if (pn2.tag == .sym) {
                    const nm = self.store.interner.resolve(pn2.payload);
                    resolved_ctor_name = try self.resolveCtorMetadataName(nm);
                    if (self.ctor_parents.contains(resolved_ctor_name.?))
                        p_ctor_name = resolved_ctor_name.?;
                } else if (pn2.tag == .apply) {
                    const fn2 = self.store.get(pn2.payload);
                    if (fn2.tag == .sym) {
                        const nm = self.store.interner.resolve(fn2.payload);
                        resolved_ctor_name = try self.resolveCtorMetadataName(nm);
                        if (self.ctor_parents.contains(resolved_ctor_name.?))
                            p_ctor_name = resolved_ctor_name.?;
                    }
                }
                if (p_ctor_name) |cn| {
                    const parent = self.ctor_parents.get(cn) orelse continue;
                    if (!std.mem.eql(u8, parent, expected_head)) {
                        return std.fmt.allocPrint(
                            self.allocator,
                            "✗ pattern {d} : ctor {s} appartient à {s}, attendu {s}",
                            .{ idx + 1, cn, parent, expected_head },
                        );
                    }
                }
            }
        }

        // ─── v2c : vérifier la compatibilité base/step avec le domaine ───
        if (self.fn_domains_full.get(name)) |domains_str| {
            var hit = std.mem.tokenizeScalar(u8, domains_str, 0x1f);
            var idx: usize = 0;
            while (hit.next()) |domain_str| : (idx += 1) {
                if (idx >= patterns.items.len) break;
                const p_id = patterns.items[idx];
                const pn3 = self.store.get(p_id);
                var p_ctor_name: ?[]const u8 = null;
                var resolved_ctor_name: ?[]u8 = null;
                defer if (resolved_ctor_name) |n| self.allocator.free(n);
                if (pn3.tag == .sym) {
                    const nm = self.store.interner.resolve(pn3.payload);
                    resolved_ctor_name = try self.resolveCtorMetadataName(nm);
                    if (self.ctor_parents.contains(resolved_ctor_name.?))
                        p_ctor_name = resolved_ctor_name.?;
                } else if (pn3.tag == .apply) {
                    const fn3 = self.store.get(pn3.payload);
                    if (fn3.tag == .sym) {
                        const nm = self.store.interner.resolve(fn3.payload);
                        resolved_ctor_name = try self.resolveCtorMetadataName(nm);
                        if (self.ctor_parents.contains(resolved_ctor_name.?))
                            p_ctor_name = resolved_ctor_name.?;
                    }
                }
                if (p_ctor_name) |cn| {
                    if (!self.checkCtorDomainKind(cn, domain_str)) {
                        return std.fmt.allocPrint(
                            self.allocator,
                            "✗ pattern {d} : {s} incompatible avec le domaine '{s}'",
                            .{ idx + 1, cn, domain_str },
                        );
                    }
                }
            }
        }

        // ─── v2d : unification d'indexes dépendants ───
        // Pour chaque pattern ctor dont le parent est un type paramétré,
        // on unifie la forme du résultat du ctor (`Vec (succ _)`) avec
        // le domaine déclaré (`Vec (succ n)`), accumulant les bindings
        // dans `subst_v2d`. Le body est ensuite instancié sous cette
        // substitution.
        //
        // Best-effort : si l'unification échoue ou n'est pas applicable
        // (parse error, côté non reconnu), on ne rejette pas — v2c a
        // déjà validé la compatibilité base/step.
        var subst_v2d: unify_proof_mod.Subst = .{};
        defer subst_v2d.deinit(self.allocator);
        const uctx_v2d = unify_proof_mod.Ctx{
            .store = self.store,
            .allocator = self.allocator,
        };
        if (self.fn_domains_full.get(name)) |domains_str_v2d| {
            var hit_v2d = std.mem.tokenizeScalar(u8, domains_str_v2d, 0x1f);
            var idx_v2d: usize = 0;
            while (hit_v2d.next()) |domain_str_v2d| : (idx_v2d += 1) {
                if (idx_v2d >= patterns.items.len) break;
                const p_id_v2d = patterns.items[idx_v2d];
                const pn_v2d = self.store.get(p_id_v2d);
                var ctor_name_v2d: ?[]const u8 = null;
                var resolved_ctor_name_v2d: ?[]u8 = null;
                defer if (resolved_ctor_name_v2d) |n| self.allocator.free(n);
                if (pn_v2d.tag == .sym) {
                    const nm = self.store.interner.resolve(pn_v2d.payload);
                    resolved_ctor_name_v2d = try self.resolveCtorMetadataName(nm);
                    if (self.ctor_results.contains(resolved_ctor_name_v2d.?))
                        ctor_name_v2d = resolved_ctor_name_v2d.?;
                } else if (pn_v2d.tag == .apply) {
                    const fn_v2d = self.store.get(pn_v2d.payload);
                    if (fn_v2d.tag == .sym) {
                        const nm = self.store.interner.resolve(fn_v2d.payload);
                        resolved_ctor_name_v2d = try self.resolveCtorMetadataName(nm);
                        if (self.ctor_results.contains(resolved_ctor_name_v2d.?))
                            ctor_name_v2d = resolved_ctor_name_v2d.?;
                    }
                }
                if (ctor_name_v2d) |cn| {
                    const result_str = self.ctor_results.get(cn) orelse continue;
                    const result_raw = self.parseExpression(result_str) catch continue;
                    const domain_raw = self.parseExpression(domain_str_v2d) catch continue;
                    // v2e : holes -> evars pour que unify puisse lier.
                    const result_id = self.holesToEvars(result_raw) catch continue;
                    const domain_id = self.holesToEvars(domain_raw) catch continue;
                    _ = unify_proof_mod.unify(&uctx_v2d, result_id, domain_id, &subst_v2d) catch continue;
                }
            }
        }
        const body_used: Id = if (subst_v2d.count() > 0)
            (unify_proof_mod.instantiate(&uctx_v2d, body, &subst_v2d) catch body)
        else
            body;

        // v3a : en mode strict ET pendant un module, on n'enregistre
        // PAS le nom nu. On enregistre seulement l'alias `M.name` plus bas,
        // et on trace le nom nu dans hidden_names pour le bloquer au REPL.
        const in_strict_module = self.strict_modules and self.current_module != null;
        if (!in_strict_module) {
            // v3b : purge au premier contact user avec un nom prelude.
            // Ex : `take zero _ = nil` (core/std/list.hvn) masquait la
            // clause user `take zero s = s`. On vide les clauses
            // existantes une seule fois par nom ; les clauses suivantes
            // (multi-clause) s'appendent normalement.
            if (!self.prelude_loading) {
                const owned = try self.allocator.dupe(u8, name);
                const gop = try self.user_redefined_names.getOrPut(self.allocator, owned);
                if (!gop.found_existing) {
                    if (self.engine.fns.getPtr(name)) |def| {
                        def.num_clauses = 0;
                        def.ctor_arity = null;
                    }
                } else {
                    self.allocator.free(owned);
                }
            }
            try self.registerClauseWithReturnType(name, patterns.items, body_used, return_type_id);
            if (guard_id != null) self.setClauseGuard(name, guard_id);
            try self.setLastEqLhs(lhs);
        } else {
            const owned = try self.allocator.dupe(u8, name);
            const gop = self.hidden_names.getOrPut(self.allocator, owned) catch {
                self.allocator.free(owned);
                return error.OutOfMemory;
            };
            if (gop.found_existing) self.allocator.free(owned);
        }

        // Si un module est ouvert (import en cours), aliaser sous `M.name`,
        // sauf si le fichier importé déclare des exports et que ce nom n'en
        // fait pas partie (v2a).
        if (self.current_module) |m| {
            const should_alias = if (self.import_state) |ist|
                ist.isExported(name)
            else
                true;
            if (should_alias) {
                const qualified = try std.fmt.allocPrint(
                    self.allocator,
                    "{s}.{s}",
                    .{ m, name },
                );
                defer self.allocator.free(qualified);
                try self.registerClauseWithReturnType(qualified, patterns.items, body_used, return_type_id);
                if (guard_id != null) self.setClauseGuard(qualified, guard_id);
            }
        }

        const subst_n = subst_v2d.count();
        if (subst_n > 0) {
            return std.fmt.allocPrint(
                self.allocator,
                "✓ clause enregistrée pour '{s}' (subst: {d})",
                .{ name, subst_n },
            );
        }
        return std.fmt.allocPrint(self.allocator, "✓ clause enregistrée pour '{s}'", .{name});
    }

    fn addRelation(self: *Heaven, input: []const u8) HeavenError![]u8 {
        const trimmed = std.mem.trim(u8, input, " ");
        const arrow_pos = std.mem.indexOf(u8, trimmed, "=>") orelse
            return self.allocator.dupe(u8, "syntax error: expected lhs => rhs");
        const lhs_str = std.mem.trim(u8, trimmed[0..arrow_pos], " ");
        const rhs_str = std.mem.trim(u8, trimmed[arrow_pos + 2 ..], " ");

        const lhs = try self.parseExpression(lhs_str);
        const rhs = try self.parseExpression(rhs_str);

        const lhs_canon = try canon.canonicalize(self.store, self.allocator, lhs);
        const rhs_canon = try canon.canonicalize(self.store, self.allocator, rhs);

        const rule_id = try self.store.relation("=>", &.{ lhs_canon, rhs_canon }, &.{});
        try self.kb.rules.append(self.allocator, rule_id);
        return self.allocator.dupe(u8, "✓ rule added");
    }

    /// Charge core/http_server.hvn puis evalue (http_serve port).
    /// Bloque jusqu'a ce que @exiting soit true (via server_loop).
    /// Appele depuis un thread dedie en remplacement de
    /// startVesselServer (transition Lustre-Heaven, suppression de
    /// Vessel). 2026-10-27 (E4, bloc 3.2a).
    pub fn runHttpServer(self: *Heaven, port: u16) HeavenError!void {
        const alloc = self.allocator;
        debugPrint("[runHttp] step=1 before readFileAlloc\n", .{});
        const src = std.fs.cwd().readFileAlloc(
            alloc,
            "core/http_server.hvn",
            4 * 1024 * 1024,
        ) catch |err| {
            debugPrint("[http_run] read http_server.hvn failed: {any}\n", .{err});
            return;
        };
        defer alloc.free(src);
        debugPrint("[runHttp] step=2 before eval(src) len={d}\n", .{src.len});
        // Loader multi-clauses : même sémantique que runEvalFile.
        var statements: std.ArrayListUnmanaged([]const u8) = .{};
        defer {
            for (statements.items) |s| alloc.free(s);
            statements.deinit(alloc);
        }
        splitStatements(alloc, src, &statements) catch |err| {
            debugPrint("[http_run] split failed: {any}\n", .{err});
            return;
        };
        var loaded: usize = 0;
        for (statements.items) |stmt| {
            if (isSkippable(stmt)) continue;
            const payload = std.mem.trim(u8, stmt, " \t\r\n");
            if (payload.len == 0) continue;
            const r = self.eval(payload) catch |err| {
                debugPrint("[http_run] eval stmt failed: {any} stmt={s}\n", .{ err, payload });
                continue;
            };
            alloc.free(r);
            loaded += 1;
        }
        debugPrint("[http_run] loaded {d} statements from http_server.hvn\n", .{loaded});
        debugPrint("[runHttp] step=3 before set_fuel\n", .{});
        {
            const r = self.eval("(@set_fuel 0)") catch |err| {
                debugPrint("[http_run] set_fuel failed: {any}\n", .{err});
                return;
            };
            self.allocator.free(r);
        }
        debugPrint("[runHttp] step=4 before http_serve call\n", .{});
        var buf: [64]u8 = undefined;
        const call = std.fmt.bufPrint(&buf, "(hvn_http_serve_v2 {d})", .{port}) catch return;
        {
            const r = self.eval(call) catch |err| {
                debugPrint("[http_run] http_serve failed: {any}\n", .{err});
                return;
            };
            debugPrint("[http_run] http_serve result: {s}\n", .{r});
            self.allocator.free(r);
        }
        debugPrint("[http_run] server_loop returned (exiting)\n", .{});
    }

    pub fn simplify(self: *Heaven, input: []const u8) HeavenError![]u8 {
        const trimmed = std.mem.trim(u8, input, " \t");
        if (trimmed.len == 0) return self.allocator.dupe(u8, "");

        const raw_id = try self.parseExpression(trimmed);
        const id = try self.ensureLowered(raw_id);

        // Pipeline : simplifyBasic → E-Graph → simplifyBasic
        const after_basic = try self.math.simplifyBasic(id);
        const after_egraph = try self.simplify_eng.simplifyWithEGraph(after_basic, null, null);
        const final = try self.math.simplifyBasic(after_egraph);

        return expr.toStringInfix(self.store, final, self.allocator);
    }

    // ─── Parsing robuste ───
    pub fn importExpr(self: *Heaven, src: []const u8) HeavenError!Id {
        return self.parseExpression(src);
    }

    /// HEAVEN:tuple-comma (wasi-polish-2) — reecrit (a, b) -> (tuple a b).
    /// Retourne une copie (alloc) ; la caller doit free.
    /// Skip : chaines "..." et prefixes lambda λ / \.
    fn rewriteTupleCommas(allocator: std.mem.Allocator, input: []const u8) ![]u8 {
        if (std.mem.indexOfScalar(u8, input, '(') == null) return allocator.dupe(u8, input);
        if (std.mem.indexOfScalar(u8, input, ',') == null) return allocator.dupe(u8, input);

        var buf = std.ArrayListUnmanaged(u8){};
        errdefer buf.deinit(allocator);

        const MaxDepth = 64;
        var open_pos: [MaxDepth]usize = undefined;
        var is_tuple: [MaxDepth]bool = undefined;
        var skip_tuple: [MaxDepth]bool = undefined;
        var depth: usize = 0;
        var i: usize = 0;
        var in_string = false;
        var in_bitstring = false;

        while (i < input.len) {
            const c = input[i];
            if (in_bitstring) {
                try buf.append(allocator, c);
                if (c == '>' and i + 1 < input.len and input[i + 1] == '>') {
                    try buf.append(allocator, '>');
                    in_bitstring = false;
                    i += 2;
                    continue;
                }
                i += 1;
                continue;
            }
            if (in_string) {
                try buf.append(allocator, c);
                if (c == '\\' and i + 1 < input.len) {
                    try buf.append(allocator, input[i + 1]);
                    i += 2;
                    continue;
                }
                if (c == '"') in_string = false;
                i += 1;
                continue;
            }
            switch (c) {
                '"' => {
                    try buf.append(allocator, c);
                    in_string = true;
                    i += 1;
                },
                '(' => {
                    var j = i;
                    while (j > 0 and (input[j - 1] == ' ' or input[j - 1] == '\t')) j -= 1;
                    const before_is_lambda = j > 0 and (input[j - 1] == '\\' or
                        (j >= 2 and input[j - 2] == 0xCE and input[j - 1] == 0xBB));
                    if (depth < MaxDepth) {
                        open_pos[depth] = buf.items.len;
                        is_tuple[depth] = false;
                        skip_tuple[depth] = before_is_lambda;
                    }
                    try buf.append(allocator, c);
                    depth += 1;
                    i += 1;
                },
                ')' => {
                    if (depth == 0) {
                        try buf.append(allocator, c);
                        i += 1;
                        continue;
                    }
                    depth -|= 1;
                    if (depth < MaxDepth and is_tuple[depth]) {
                        try buf.insertSlice(allocator, open_pos[depth] + 1, "tuple ");
                    }
                    try buf.append(allocator, c);
                    i += 1;
                },
                ',' => {
                    if (depth > 0 and depth <= MaxDepth and !skip_tuple[depth - 1]) {
                        if (!is_tuple[depth - 1]) is_tuple[depth - 1] = true;
                        try buf.append(allocator, ' ');
                    } else {
                        try buf.append(allocator, c);
                    }
                    i += 1;
                },
                '<' => {
                    try buf.append(allocator, c);
                    if (i + 1 < input.len and input[i + 1] == '<') {
                        try buf.append(allocator, '<');
                        in_bitstring = true;
                        i += 2;
                        continue;
                    }
                    i += 1;
                },
                else => {
                    try buf.append(allocator, c);
                    i += 1;
                },
            }
        }
        return buf.toOwnedSlice(allocator);
    }

    pub fn parseExpression(self: *Heaven, input: []const u8) HeavenError!Id {
        // La réécriture des tuples ne peut agir que si parenthèses et virgules
        // sont toutes deux présentes. Éviter une copie temporaire sinon.
        var rewritten: ?[]u8 = null;
        const parse_input = if (
            std.mem.indexOfScalar(u8, input, '(') != null and
            std.mem.indexOfScalar(u8, input, ',') != null
        ) blk: {
            const buffer = rewriteTupleCommas(self.allocator, input) catch
                return error.OutOfMemory;
            rewritten = buffer;
            break :blk buffer;
        } else input;
        defer if (rewritten) |buffer| self.allocator.free(buffer);

        const id = self.expr_parser.parseExpression(parse_input) catch |err| {
            return switch (err) {
                error.InvalidInput => error.InvalidInput,
                error.InvalidSyntax => error.InvalidSyntax,
                error.InvalidLambda => error.InvalidLambda,
                error.LinearViolation => error.LinearViolation,
                error.OutOfMemory => error.OutOfMemory,
                error.StackOverflow => error.StackOverflow,
                else => error.UnsupportedExpr,
            };
        };
        return id;
    }
    // ─── Helpers ───
    pub fn ensureLowered(self: *Heaven, id: Id) HeavenError!Id {
        var current = id;
        var iterations: u32 = 0;
        while (iterations < 10) : (iterations += 1) {
            const node = self.store.get(current);
            if (node.tag.isPrimitive()) return current;
            current = try self.store.lowerRec(current);
        }
        return error.UnsupportedExpr;
    }

    // Stubs pour les autres méthodes (inchangés)
    pub fn typeOf(self: *Heaven, src: []const u8) HeavenError![]u8 {
        return self.allocator.dupe(u8, src);
    }
    pub fn evalSkill(self: *Heaven, src: []const u8) HeavenError![]u8 {
        var trimmed = std.mem.trim(u8, src, " \t");
        if (std.mem.startsWith(u8, trimmed, "skill ")) {
            trimmed = std.mem.trim(u8, trimmed["skill ".len..], " \t");
        }
        if (trimmed.len == 0)
            return self.allocator.dupe(u8, "usage: skill <name> [on <var>]");

        var name: []const u8 = trimmed;
        var var_name: []const u8 = "n";
        if (std.mem.indexOf(u8, name, " on ")) |pos| {
            var_name = std.mem.trim(u8, name[pos + 4 ..], " \t");
            name = std.mem.trim(u8, name[0..pos], " \t");
        }
        if (name.len == 0)
            return self.allocator.dupe(u8, "usage: skill <name> [on <var>]");

        const thm_name = self.active_theorem orelse
            return self.allocator.dupe(u8, "✗ no active theorem (tapez `theorem ...` d'abord)");

        _ = self.ensureCommands();
        const sk = self.skills orelse
            return self.allocator.dupe(u8, "✗ skills unavailable");
        const skill = sk.get(name) orelse
            return std.fmt.allocPrint(self.allocator, "✗ unknown skill: {s}", .{name});
        const body = skill.body;

        // Substitution {var}
        var buf = std.ArrayListUnmanaged(u8){};
        defer buf.deinit(self.allocator);
        var i: usize = 0;
        while (i < body.len) {
            if (std.mem.startsWith(u8, body[i..], "{var}")) {
                try buf.appendSlice(self.allocator, var_name);
                i += 5;
            } else {
                try buf.append(self.allocator, body[i]);
                i += 1;
            }
        }

        const session = try self.startProof(thm_name);
        defer session.deinit();

        const report = session.applyLine(buf.items) catch |err| {
            return std.fmt.allocPrint(self.allocator, "✗ skill error: {}", .{err});
        };
        defer self.allocator.free(report);

        const proved = try session.finish();
        if (proved) {
            return std.fmt.allocPrint(
                self.allocator,
                "✓ [{s}] '{s}' tactics completed via skill (not kernel-certified)\n{s}",
                .{ name, thm_name, report },
            );
        }
        return std.fmt.allocPrint(
            self.allocator,
            "✗ [{s}] '{s}' unproved\n{s}",
            .{ name, thm_name, report },
        );
    }
    // ═══ Tactics v1 ═══

    /// Construit un Goal à partir du statement textuel du théorème, parse
    /// un bloc de tactiques `t1; t2; ...`, l'applique, et retourne un
    /// rapport. Si tous les buts sont résolus, marque le théorème comme
    /// vérifié dans ProofCore.
    pub fn runTacticsBlock(
        self: *Heaven,
        theorem_name: []const u8,
        block_src: []const u8,
    ) HeavenError![]u8 {
        _ = self.ensureCommands();
        const pc = self.proof_core_inst orelse
            return error.Unexpected;
        const thm = pc.theorems.getPtr(theorem_name) orelse
            return error.UnknownVariable;

        // 1. Découper "lhs = rhs"
        const stmt = thm.statement;
        const eq_pos = std.mem.indexOf(u8, stmt, " = ") orelse
            return error.InvalidSyntax;
        const lhs_str = std.mem.trim(u8, stmt[0..eq_pos], " \t");
        const rhs_str = std.mem.trim(u8, stmt[eq_pos + 3 ..], " \t");

        const lhs_id = try self.parseExpression(lhs_str);
        const rhs_id = try self.parseExpression(rhs_str);
        const eq_sym = try self.store.sym("=");
        const target = try self.store.apply(eq_sym, &.{ lhs_id, rhs_id });

        // 2. ProofState + aréna
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();

        var state = proof_state_mod.ProofState.init(
            self.allocator,
            &arena,
            self.store,
            theorem_name,
        );
        defer state.deinit();

        try state.appendGoal(.{
            .hyps = try state.dupHyps(
                &.{},
            ),
            .target = target,
            .label = try state.dupLabel("main"),
        });

        // 3. Parse + apply
        const tactic = tactics_mod.parseTacticsBlock(arena.allocator(), block_src) catch |err| {
            return std.fmt.allocPrint(self.allocator, "✗ tactic parse error: {}\n", .{err});
        };

        var ctx = tactics_mod.TacticCtx{
            .allocator = self.allocator,
            .store = self.store,
            .heaven = @ptrCast(self),
            .simplifyFn = tacticsSimplifyCb,
            .eqFn = tacticsEqCb,
            .peanoFn = tacticsPeanoCb,
            .substFn = tacticsSubstCb,
        };

        tactics_mod.applyTactic(&state, tactic, &ctx) catch |err| {
            const pp = try state.pp(self.allocator);
            defer self.allocator.free(pp);
            return std.fmt.allocPrint(self.allocator, "✗ tactic failed: {} — {d} goal(s) remaining:\n{s}", .{ err, state.goals.items.len, pp });
        };

        // 4. Vérifier
        if (state.solved()) {
            // TODO : extraire le ProofTerm de state, le traduire, verify
            thm.status = .solved;
            return std.fmt.allocPrint(self.allocator, "✓ [PROOF_STATUS:solved] [{s}] tactics completed (not kernel-certified)\n", .{theorem_name});
        }
        const pp = try state.pp(self.allocator);
        defer self.allocator.free(pp);
        return std.fmt.allocPrint(self.allocator, "✗ {d} goal(s) remaining:\n{s}", .{ state.goals.items.len, pp });
    }

    // ─── Callbacks pour TacticCtx ───

    fn tacticsSimplifyCb(ctx: *tactics_mod.TacticCtx, input: []const u8) anyerror![]u8 {
        const self: *Heaven = @ptrCast(@alignCast(ctx.heaven));
        return self.simplify(input);
    }

    fn tacticsEqCb(ctx: *tactics_mod.TacticCtx, a: Id, b: Id) anyerror!bool {
        if (a == b) return true;
        const self: *Heaven = @ptrCast(@alignCast(ctx.heaven));
        return expr.structuralEql(self.store, a, b);
    }

    fn tacticsPeanoCb(ctx: *tactics_mod.TacticCtx, k: i64) anyerror!Id {
        const self: *Heaven = @ptrCast(@alignCast(ctx.heaven));
        if (k <= 0) return self.store.sym("zero");
        const inner = try tacticsPeanoCb(ctx, k - 1);
        return self.store.call("succ", &.{inner});
    }

    fn tacticsSubstCb(
        ctx: *tactics_mod.TacticCtx,
        e: Id,
        name: []const u8,
        repl: Id,
    ) anyerror!Id {
        const self: *Heaven = @ptrCast(@alignCast(ctx.heaven));
        return substSymByName(self.store, self.allocator, e, name, repl);
    }

    // ═══ REPL interactif de preuve (ProofSession) ═══

    pub const ProofSession = struct {
        allocator: std.mem.Allocator,
        arena: *std.heap.ArenaAllocator,
        state: proof_state_mod.ProofState,
        ctx: tactics_mod.TacticCtx,
        theorem_name: []const u8,
        heaven: *Heaven,

        pub fn deinit(self: *ProofSession) void {
            self.state.deinit();
            self.arena.deinit();
            self.allocator.destroy(self.arena);
            self.allocator.free(self.theorem_name);
            self.allocator.destroy(self);
        }

        /// Parse une ligne (peut contenir plusieurs tactiques séparées par `;`)
        /// et l'applique. Retourne un rapport formatté pour affichage.
        pub fn applyLine(self: *ProofSession, line: []const u8) ![]u8 {
            const tactic = tactics_mod.parseTacticsBlock(self.arena.allocator(), line) catch |err| {
                return std.fmt.allocPrint(self.allocator, "✗ parse error: {}\n", .{err});
            };
            tactics_mod.applyTactic(&self.state, tactic, &self.ctx) catch |err| {
                const state_pp = try self.state.pp(self.allocator);
                defer self.allocator.free(state_pp);
                return std.fmt.allocPrint(self.allocator, "✗ {}\n{s}", .{ err, state_pp });
            };
            if (self.state.solved()) {
                return self.allocator.dupe(u8, "✓ All goals solved. Tapez '}' ou 'qed' pour valider.\n");
            }
            const state_pp = try self.state.pp(self.allocator);
            defer self.allocator.free(state_pp);
            return std.fmt.allocPrint(self.allocator, "{s}", .{state_pp});
        }

        /// Vérifie que tous les buts sont résolus et marque le théorème.
        pub fn finish(self: *ProofSession) !bool {
            if (!self.state.solved()) return false;
            _ = self.heaven.ensureCommands();
            const pc = self.heaven.proof_core_inst orelse return false;
            const thm = pc.theorems.getPtr(self.theorem_name) orelse return false;
            thm.status = .solved;
            return true;
        }

        pub fn pp(self: *ProofSession) ![]u8 {
            return self.state.pp(self.allocator);
        }
    };

    /// Démarre une session de preuve interactive pour un théorème déjà déclaré.
    /// L'appelant est responsable d'appeler session.deinit().
    pub fn startProof(self: *Heaven, theorem_name: []const u8) HeavenError!*ProofSession {
        _ = self.ensureCommands();
        const pc = self.proof_core_inst orelse return error.Unexpected;
        const thm = pc.theorems.getPtr(theorem_name) orelse return error.UnknownVariable;

        // Parse "lhs = rhs" (au premier " = ")
        const stmt = thm.statement;
        const eq_pos = std.mem.indexOf(u8, stmt, " = ") orelse return error.InvalidSyntax;
        const lhs_str = std.mem.trim(u8, stmt[0..eq_pos], " \t");
        const rhs_str = std.mem.trim(u8, stmt[eq_pos + 3 ..], " \t");

        const lhs_id = try self.parseExpression(lhs_str);
        const rhs_id = try self.parseExpression(rhs_str);
        const eq_sym = try self.store.sym("=");
        const target = try self.store.apply(eq_sym, &.{ lhs_id, rhs_id });

        const session = try self.allocator.create(ProofSession);
        errdefer self.allocator.destroy(session);

        const arena = try self.allocator.create(std.heap.ArenaAllocator);
        arena.* = std.heap.ArenaAllocator.init(self.allocator);

        session.* = .{
            .allocator = self.allocator,
            .arena = arena,
            .state = proof_state_mod.ProofState.init(
                self.allocator,
                arena,
                self.store,
                theorem_name,
            ),
            .ctx = undefined,
            .theorem_name = try self.allocator.dupe(u8, theorem_name),
            .heaven = self,
        };
        errdefer self.allocator.free(session.theorem_name);

        try session.state.appendGoal(.{
            .hyps = try session.state.dupHyps(&.{}),
            .target = target,
            .label = try session.state.dupLabel("main"),
        });

        session.ctx = tactics_mod.TacticCtx{
            .allocator = self.allocator,
            .store = self.store,
            .heaven = @ptrCast(self),
            .simplifyFn = tacticsSimplifyCb,
            .eqFn = tacticsEqCb,
            .peanoFn = tacticsPeanoCb,
            .substFn = tacticsSubstCb,
        };

        return session;
    }

    pub fn evalProve(self: *Heaven, src: []const u8) HeavenError![]u8 {
        // Support multi-ligne (MCP) : exécuter les déclarations préalables
        // (ex: `theorem good1 : x + 0 = x`) avant la commande `prove ...`.
        var effective_src: []const u8 = std.mem.trim(u8, src, " \t\r\n");
        if (std.mem.indexOfScalar(u8, effective_src, '\n') != null) {
            var last_non_empty: []const u8 = "";
            var it = std.mem.splitScalar(u8, effective_src, '\n');
            while (it.next()) |raw_line| {
                const line = std.mem.trim(u8, raw_line, " \t\r");
                if (line.len == 0) continue;
                if (last_non_empty.len > 0) {
                    const res = try self.eval(last_non_empty);
                    self.allocator.free(res);
                }
                last_non_empty = line;
            }
            if (last_non_empty.len > 0) effective_src = last_non_empty;
        }

        // ─── Tactics v1 : `prove <name> by { t1; t2; ... }` ───
        // Intercepté AVANT le chemin classique pour ne pas casser
        // `by simplify` / `by eval` / `by induction x` (compat).
        // Strip le préfixe "prove " si présent (MCP appelle avec la
        // forme complète, le parser interne attend le nom seul).
        const src_body = if (std.mem.startsWith(u8, effective_src, "prove "))
            std.mem.trim(u8, effective_src["prove ".len..], " \t")
        else
            effective_src;
        if (std.mem.indexOf(u8, src_body, " by {")) |pos| {
            const name = std.mem.trim(u8, src_body[0..pos], " \t");
            if (name.len == 0) return error.InvalidSyntax;
            const rest = src_body[pos + " by {".len ..];
            const close = std.mem.lastIndexOfScalar(u8, rest, '}') orelse
                return error.InvalidSyntax;
            const body = rest[0..close];
            return self.runTacticsBlock(name, body);
        }

        if (self.ensureCommands()) |cmds| {
            return cmds.evalProve(src_body) catch |err| {
                return switch (err) {
                    error.OutOfMemory => HeavenError.OutOfMemory,
                    else => HeavenError.EvaluationFailed,
                };
            };
        }
        return self.allocator.dupe(u8, "✗ commands unavailable");
    }
    pub fn dumpAst(self: *Heaven, src: []const u8) HeavenError![]u8 {
        return self.allocator.dupe(u8, src);
    }
    pub fn toLaTeXInline(self: *Heaven, id: Id) HeavenError![]u8 {
        const cmds = self.ensureCommands() orelse
            return self.allocator.dupe(u8, "% LaTeX unavailable");
        return cmds.toLaTeXInline(id) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }
    pub fn explain(self: *Heaven, src: []const u8) HeavenError![]u8 {
        const cmds = self.ensureCommands() orelse
            return self.allocator.dupe(u8, src);
        return cmds.explain(src) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }
    /// Liste les théorèmes et axiomes du ProofCore (formatAll).
    /// Différent de describeKB() qui retourne les rewrite rules de
    /// l'EGraph (mauvais type pour heaven_theorems — cf. audit).
    /// Session 46, correctif de 2d8d8d2.
    pub fn listTheorems(self: *Heaven) HeavenError![]u8 {
        const pc = self.proof_core_inst orelse
            return self.allocator.dupe(u8, "═══ Theorems ═══\n(no theorems declared yet)\n");
        // formatAll retourne error{OutOfMemory} uniquement (ArrayList).
        // Pas d'else — Zig refuse (unreachable prong).
        return pc.formatAll(self.allocator) catch error.OutOfMemory;
    }

    pub fn describeKB(self: *Heaven) HeavenError![]u8 {
        const cmds = self.ensureCommands() orelse
            return self.allocator.dupe(u8, "KB: commands unavailable");
        return cmds.describeKB() catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }
    pub fn toC(self: *Heaven, ids: []const Id) HeavenError![]u8 {
        const cmds = self.ensureCommands() orelse
            return self.allocator.dupe(u8, "// commands unavailable");
        return cmds.toC(ids) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }
    pub fn derive(self: *Heaven, expr_str: []const u8, var_name: []const u8) HeavenError![]u8 {
        // 1. Pretraiter : x^2 -> (^ x 2), gestion des parens externes.
        //    Sans ceci, (x^2) devient un token unique inconnu.
        const processed = try math_mod.Math.preprocessPower(expr_str, self.allocator);
        defer self.allocator.free(processed);
        // 2. Parse + derive
        const expr_id = try self.parseExpression(processed);
        // Récupérer le Sym de la variable
        const var_id = try self.store.sym(var_name);
        const var_node = self.store.get(var_id);
        const var_sym = var_node.payload;
        // Appeler deriveExpr directement
        const result = self.math.deriveExpr(expr_id, var_sym) catch |err| {
            switch (err) {
                error.UnsupportedPowerVarExp,
                error.UnsupportedPowerType,
                error.UnsupportedDeriveOp,
                => return error.UnsupportedExpr,
                else => return error.EvaluationFailed,
            }
        };
        // simplification directe
        const simplified = try self.math.simplifyBasic(result);
        return expr.toStringInfix(self.store, simplified, self.allocator);
    }
    pub fn deriveToId(self: *Heaven, expr_str: []const u8, var_name: []const u8) HeavenError!Id {
        const expr_id = try self.parseExpression(expr_str);
        const var_id = try self.store.sym(var_name);
        const var_node = self.store.get(var_id);
        const var_sym = var_node.payload;
        const result = try self.math.deriveExpr(expr_id, var_sym);
        return try self.math.simplifyBasic(result);
    }

    pub fn simplifyToId(self: *Heaven, input: []const u8) HeavenError!Id {
        const trimmed = std.mem.trim(u8, input, " \t");
        if (trimmed.len == 0) return error.InvalidInput;
        const raw_id = try self.parseExpression(trimmed);
        const id = try self.ensureLowered(raw_id);
        const after_basic = try self.math.simplifyBasic(id);
        const after_egraph = try self.simplify_eng.simplifyWithEGraph(after_basic, null, null);
        return try self.math.simplifyBasic(after_egraph);
    }

    pub fn integrate(self: *Heaven, expr_str: []const u8, var_name: []const u8) HeavenError![]u8 {
        return self.math.integrate(expr_str, var_name);
    }
    pub fn solve(self: *Heaven, expr_str: []const u8, var_name: []const u8) HeavenError![]u8 {
        return self.math.solve(expr_str, var_name);
    }
    pub fn expand(self: *Heaven, expr_str: []const u8) HeavenError![]u8 {
        return self.math.expand(expr_str);
    }
    pub fn plot(self: *Heaven, expr_str: []const u8, var_name: []const u8) HeavenError![]u8 {
        return self.math.plot(expr_str, var_name);
    }
    pub fn evalTheorem(self: *Heaven, src: []const u8) HeavenError![]u8 {
        if (self.ensureCommands()) |cmds| {
            const result = cmds.evalTheorem(src) catch |err| {
                return switch (err) {
                    error.OutOfMemory => HeavenError.OutOfMemory,
                    else => HeavenError.EvaluationFailed,
                };
            };

            // Si un module est ouvert, aliaser le théorème sous `M.name`.
            // IMPORTANT : dupliquer `statement` pour que proof_core.deinit
            // puisse libérer chaque entrée indépendamment. `name` = clé,
            // libérée via entry.key_ptr.* (pas de partage).
            if (self.current_module) |m| {
                if (std.mem.indexOfScalar(u8, src, ':')) |colon| {
                    const thm_name = std.mem.trim(u8, src[0..colon], " \t");
                    const should_alias = if (self.import_state) |ist|
                        ist.isExported(thm_name)
                    else
                        true;
                    if (thm_name.len > 0 and should_alias) {
                        if (self.proof_core_inst) |pc| {
                            if (pc.theorems.getPtr(thm_name)) |thm| {
                                const qualified = std.fmt.allocPrint(
                                    self.allocator,
                                    "{s}.{s}",
                                    .{ m, thm_name },
                                ) catch return result;

                                const owned_stmt = self.allocator.dupe(u8, thm.statement) catch {
                                    self.allocator.free(qualified);
                                    return result;
                                };

                                const gop = pc.theorems.getOrPut(self.allocator, qualified) catch {
                                    self.allocator.free(qualified);
                                    self.allocator.free(owned_stmt);
                                    return result;
                                };
                                if (gop.found_existing) {
                                    self.allocator.free(qualified);
                                    self.allocator.free(owned_stmt);
                                } else {
                                    gop.value_ptr.* = .{
                                        .name = qualified, // = clé
                                        .statement = owned_stmt, // dupe indépendante
                                        .lhs = thm.lhs,
                                        .rhs = thm.rhs,
                                        .proof = thm.proof,
                                        .status = thm.status,
                                    };
                                }
                            }
                        }
                    }
                }
            }
            return result;
        }
        return self.allocator.dupe(u8, "✗ commands unavailable");
    }
    pub fn substExpr(self: *Heaven, expression: []const u8, var_name: []const u8, val: []const u8) HeavenError![]u8 {
        const cmds = self.ensureCommands() orelse
            return self.allocator.dupe(u8, expression);
        return cmds.substExpr(expression, var_name, val) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }

    pub fn listRules(self: *Heaven) HeavenError![]u8 {
        var buf: std.ArrayListUnmanaged(u8) = .{};
        defer buf.deinit(self.allocator);

        _ = try buf.writer(self.allocator).print("=== Knowledge Base Rules ({d}) ===\n", .{self.kb.rules.items.len});

        for (self.kb.rules.items, 0..) |rule_id, i| {
            const rule = self.store.get(rule_id);

            // CORRECTION : utiliser spanSliceConst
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

    pub fn evalSExpr(self: *Heaven, src: []const u8) HeavenError![]u8 {
        const cmds = self.ensureCommands() orelse
            return self.allocator.dupe(u8, src);
        return cmds.evalSExpr(src) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }
    pub fn define(self: *Heaven, name: []const u8, val: []const u8) HeavenError![]u8 {
        const cmds = self.ensureCommands() orelse
            return std.fmt.allocPrint(self.allocator, "\u{2717} commands unavailable", .{});
        return cmds.define(name, val) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => error.EvaluationFailed,
        };
    }
    pub fn addRewrite(self: *Heaven, lhs: []const u8, rhs: []const u8) HeavenError![]u8 {
        const lhs_id = self.parseExpression(lhs) catch
            return std.fmt.allocPrint(self.allocator, "\u{2717} parse error lhs: {s}", .{lhs});
        const rhs_id = self.parseExpression(rhs) catch
            return std.fmt.allocPrint(self.allocator, "\u{2717} parse error rhs: {s}", .{rhs});
        self.addRule(lhs_id, rhs_id) catch |err| {
            return std.fmt.allocPrint(self.allocator, "\u{2717} addRule error: {}", .{err});
        };
        return std.fmt.allocPrint(self.allocator, "\u{2713} rewrite: {s} => {s}", .{ lhs, rhs });
    }
    pub fn evaluateExpr(self: *Heaven, id: Id) HeavenError!Id {
        if (platform.target.is_debug and id == 0xAAAAAAAA) {
            @panic("poison Id at evaluate entry");
        }

        const result = self.engine.eval(id) catch |err| {
            if (!self.in_interp and (err == error.UnboundVariable or err == error.UnknownSymbol)) {
                self.in_interp = true;
                defer self.in_interp = false;
                return self.interpForAssert(id) catch id;
            }
            return err;
        };
        return result;
    }

    fn evalSpecialExpr(self: *Heaven, id: Id) HeavenError!Id {
        const node = self.store.get(id);
        if (node.tag != .apply) {
            return self.evaluateExpr(id);
        }
        const args = node.span_a.slice(self.store.pool.items);
        if (args.len == 0) return self.evaluateExpr(id);
        const func_node = self.store.get(args[0]);
        if (func_node.tag != .sym) {
            return self.evaluateExpr(id);
        }
        const func_name = self.store.interner.resolve(func_node.payload);

        // Log pour déboguer
        platform.dbg("[evalSpecialExpr] func_name='{s}'\n", .{func_name});

        if (std.mem.eql(u8, func_name, "derive")) {
            if (args.len < 2) return error.ArityMismatch;
            const arg_expr = args[1];
            // Variable par défaut "x"
            const var_sym = try self.store.interner.intern("x");
            const result = try self.math.deriveExpr(arg_expr, var_sym);
            return try self.math.simplifyBasic(result);
        }
        if (std.mem.eql(u8, func_name, "simplify")) {
            if (args.len < 2) return error.ArityMismatch;
            const arg_expr = args[1];
            const result = try self.math.simplifyBasic(arg_expr);
            // Optionnellement, on pourrait utiliser l'EGraph pour des simplifications plus avancées
            return result;
        }

        return self.evaluateExpr(id);
    }

    /// Interprète les commandes intégrées (derive, simplify...) DANS une expression
    /// d'assertion, car elles ne sont pas des fonctions évaluables par l'engine.
    fn interpForAssert(self: *Heaven, id: Id) HeavenError!Id {
        const node = self.store.get(id);

        // ─── Trou : résolu ou erreur ───
        if (node.tag == .hole) {
            if (self.hole_state.resolve(node.payload)) |resolved| {
                return resolved;
            }
            return error.UnboundHole;
        }

        // ─── Cas .bind Core : (bind name [val, body]) ───
        if (node.tag == .bind) {
            const args = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
            defer self.allocator.free(args);
            if (args.len == 0) return id;
            const val = self.evaluateExpr(args[0]) catch args[0];
            try self.env.put(node.payload, val);
            defer self.env.delete(node.payload);
            if (args.len >= 2) {
                return self.interpForAssert(args[1]) catch id;
            }
            return val;
        }

        if (node.tag != .apply) {
            return self.evaluateExpr(id) catch id; // Fix 1 : syms nus évalués
        }

        const all = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
        defer self.allocator.free(all);
        if (all.len < 1) return id;
        const args = all[1..];

        const fnode = self.store.get(node.payload);

        //platform.dbg("[preFix2] func_tag={s} args.len={d}\n", .{ @tagName(fnode.tag), args.len });

        // Fix 4 (2026-10-29) : fnode = apply(X, []) venant de (X) parenthésé.
        // Réduire à X puis réappliquer. Sinon ((fst) arg) bloque.
        if (fnode.tag == .apply and args.len >= 1) {
            const inner = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(fnode.span_a));
            defer self.allocator.free(inner);
            if (inner.len == 1) {
                // inner = [func_id] — 0 vrais args
                const reapply = try self.store.apply(fnode.payload, args);
                return self.interpForAssert(reapply) catch id;
            }
        }

        // Fix 2a : FUNC = LAMBDA NODE (lambdaNative : payload=param, span_a=[body])
        if (fnode.tag == .lambda and args.len == 1) {
            const lam_span = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(fnode.span_a));
            defer self.allocator.free(lam_span);
            if (lam_span.len == 1) {
                const param_sym = fnode.payload;
                const arg_val = self.evaluateExpr(args[0]) catch args[0];
                try self.env.put(param_sym, arg_val);
                defer self.env.delete(param_sym);
                return self.interpForAssert(lam_span[0]) catch id;
            }
        }

        // Fix 2b : FUNC = APPLY sym"lambda" (structure alternative du parser)
        if (fnode.tag == .apply and args.len == 1) {
            const inner_func = self.store.get(fnode.payload);
            if (inner_func.tag == .sym) {
                const inner_head = self.store.interner.resolve(inner_func.payload);
                if (std.mem.eql(u8, inner_head, "lambda")) {
                    const lam_args = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(fnode.span_a));
                    defer self.allocator.free(lam_args);
                    if (lam_args.len == 3) {
                        const param_node = self.store.get(lam_args[1]);
                        if (param_node.tag == .sym) {
                            const arg_val = self.evaluateExpr(args[0]) catch args[0];
                            try self.env.put(param_node.payload, arg_val);
                            defer self.env.delete(param_node.payload);
                            return self.interpForAssert(lam_args[2]) catch id;
                        }
                    }
                    if (lam_args.len == 5) { // [lambda, param, a1, op, a2] flat infix body
                        const pn5 = self.store.get(lam_args[1]);
                        const on5 = self.store.get(lam_args[3]);
                        if (pn5.tag == .sym and on5.tag == .sym) {
                            // Substituer x par args[0]. MULTI-ARG apply(sym_+, [5, 1])
                            // reduit direct a 6 (vs curryfie qui reste partiel).
                            const bf5 = try self.store.apply(lam_args[3], &.{ args[0], lam_args[4] });
                            return self.interpForAssert(bf5) catch id;
                        }
                    }
                }
            }
        }

        // Fix 3 : FONCTION ENV-BOUND (f arg) où f est une lambda dans l'env
        // L'engine ne cherche l'env que pour les syms nus — pas les appels.
        {
            //platform.dbg("[fix3-enter] fnode.payload={d} env has: ", .{fnode.payload});
            if (self.env.get(fnode.payload)) |bound| {
                platform.dbg("YES bound.tag={s}\n", .{@tagName(self.store.get(bound).tag)});
                // bound = la valeur liée (peut être un nœud .lambda !)
                const bound_node = self.store.get(bound);

                // Cas .lambda : appliquer directement (payload=param, span_a=[body])
                if (bound_node.tag == .lambda and args.len == 1) {
                    const lam_span = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(bound_node.span_a));
                    defer self.allocator.free(lam_span);
                    if (lam_span.len == 1) {
                        const param_sym = bound_node.payload;
                        const arg_val = self.evaluateExpr(args[0]) catch args[0];
                        try self.env.put(param_sym, arg_val);
                        defer self.env.delete(param_sym);
                        return self.interpForAssert(lam_span[0]) catch id;
                    }
                }

                // Cas .apply sym"lambda" (structure alternative)
                if (bound_node.tag == .apply and args.len == 1) {
                    const inner_func = self.store.get(bound_node.payload);
                    if (inner_func.tag == .sym) {
                        const inner_head = self.store.interner.resolve(inner_func.payload);
                        if (std.mem.eql(u8, inner_head, "lambda")) {
                            const lam_args = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(bound_node.span_a));
                            defer self.allocator.free(lam_args);
                            if (lam_args.len == 3) {
                                const param_node = self.store.get(lam_args[1]);
                                if (param_node.tag == .sym) {
                                    const arg_val = self.evaluateExpr(args[0]) catch args[0];
                                    try self.env.put(param_node.payload, arg_val);
                                    defer self.env.delete(param_node.payload);
                                    return self.interpForAssert(lam_args[2]) catch id;
                                }
                            }
                        }
                    }
                }
            } else {
                platform.dbg("NO\n", .{});
            }
        }

        if (fnode.tag != .sym) {
            // Fix 5 (2026-10-29) : réduire fnode d'abord si c'est un .apply.
            // Ex : ((fst (pair fst snd)) s) — fnode = (fst (pair fst snd))
            // doit être réduit à fst AVANT d'appliquer s.
            if (fnode.tag == .apply) {
                const reduced_head = self.interpForAssert(node.payload) catch node.payload;
                if (reduced_head != node.payload) {
                    const reapply = try self.store.apply(reduced_head, args);
                    return self.interpForAssert(reapply) catch id;
                }
            }
            return self.evaluateExpr(id) catch id;
        }
        const head = self.store.interner.resolve(fnode.payload);

        // DUMP : la structure complète du nœud
        if (std.mem.eql(u8, head, "lambda") or args.len > 1) {
            const s = try expr.toStringInfix(self.store, id, self.allocator);
            defer self.allocator.free(s);
            platform.dbg("[dump] id={d} head='{s}' struct='{s}'\n", .{ id, head, s });
        }

        if (args.len == 1) {
            const arg_str = try expr.toStringInfix(self.store, args[0], self.allocator);
            defer self.allocator.free(arg_str);

            var result_str: ?[]u8 = null;
            defer if (result_str) |r| self.allocator.free(r);

            if (std.mem.eql(u8, head, "derive")) {
                result_str = try self.derive(arg_str, "x");
            } else if (std.mem.eql(u8, head, "simplify")) {
                result_str = try self.simplify(arg_str);
            } else if (std.mem.eql(u8, head, "expand")) {
                result_str = try self.expand(arg_str);
            } else if (std.mem.eql(u8, head, "integrate")) {
                result_str = try self.integrate(arg_str, "x");
            }
            if (result_str) |rs| {
                return self.parseExpression(rs);
            }
        }

        // ═══ 1. LET-INLINE : (let x val body) ═══
        if (node.tag == .bind) {
            if (args.len == 2) {
                const val = self.evaluateExpr(args[0]) catch args[0];
                try self.env.put(node.payload, val);
                defer self.env.delete(node.payload);
                return self.interpForAssert(args[1]) catch id;
            }
        }

        // ═══ 2. LAMBDA SYMBOLE : ((lambda x body) arg) — le func est apply(sym"lambda") ═══
        {
            const func_node = self.store.get(node.payload);
            if (func_node.tag == .apply) {
                const inner = self.store.get(func_node.payload);
                if (inner.tag == .sym and std.mem.eql(u8, self.store.interner.resolve(inner.payload), "lambda")) {
                    const lam_args = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(func_node.span_a));
                    defer self.allocator.free(lam_args);
                    if (lam_args.len == 3) { // [lambda, param, body]
                        const param_node = self.store.get(lam_args[1]);
                        if (param_node.tag == .sym) {
                            const arg_val = self.evaluateExpr(args[0]) catch args[0];
                            try self.env.put(param_node.payload, arg_val);
                            defer self.env.delete(param_node.payload);
                            return self.interpForAssert(lam_args[2]) catch id;
                        }
                    }
                }
            }
        }

        // ═══ 3. FONCTION ENV-BOUND : (f arg) où f est une lambda dans l'env ═══
        // L'engine ne cherche l'env que pour les syms nus — pas les appels.
        // C'est ce qui fait marcher (fact 5) avec fact lié par let.
        {
            if (self.env.get(fnode.payload)) |bound| {
                const bound_node = self.store.get(bound);
                if (bound_node.tag == .lambda and args.len == 1) {
                    const lam_span = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(bound_node.span_a));
                        defer self.allocator.free(lam_span);
                    if (lam_span.len == 1) {
                        const param_sym = bound_node.payload;
                        const arg_val = self.evaluateExpr(args[0]) catch args[0];
                        try self.env.put(param_sym, arg_val);
                        defer self.env.delete(param_sym);
                        return self.interpForAssert(lam_span[0]) catch |err| {
                            platform.dbg("[recursion] body eval failed: {} — n={d}\n", .{ err, arg_val });
                            return id;
                        };
                    }
                }
            }
        }

        // 1. D'ABORD l'évaluation engine normale
        if (self.evaluateExpr(id)) |v| {
            return v;
        } else |_| {
            //platform.dbg("[interp-err] id={d} err={}\n", .{ id, err });
        }

        // 2. FALLBACK uniquement : macro/fonction user via la pile
        if (self.commands) |cmds| {
            const s = try expr.toStringInfix(self.store, id, self.allocator);
            defer self.allocator.free(s);
            if (cmds.eval(s)) |r| {
                defer self.allocator.free(r);
                // ⚠️ Commands.eval retourne des STRINGS d'erreur — les filtrer
                if (!std.mem.startsWith(u8, r, "eval error") and
                    !std.mem.startsWith(u8, r, "actor error") and
                    !std.mem.startsWith(u8, r, "parse error") and
                    !std.mem.startsWith(u8, r, "syntax error"))
                {
                    return self.parseExpression(r) catch id;
                }
            } else |_| {}
        }
        return id;
    }

    pub fn format(self: *Heaven, id: Id) HeavenError![]u8 {
        return expr.toString(self.store, id, self.allocator);
    }
    pub fn canonicalize(self: *Heaven, id: Id) HeavenError![]u8 {
        const lowered = try self.ensureLowered(id);
        const result = canon.canonicalizeAC(self.store, lowered) catch |err| switch (err) {
            error.OutOfMemory => return HeavenError.OutOfMemory,
        };
        return try self.format(result);
    }
    pub fn matchPattern(self: *Heaven, pattern_id: Id, target: Id) HeavenError!bool {
        const p = try self.ensureLowered(pattern_id);
        const t = try self.ensureLowered(target);
        var bindings = pattern.Bindings.init(self.store.allocator);
        defer bindings.deinit();
        return pattern.match(self.store, p, t, &bindings) catch |err| switch (err) {
            error.OutOfMemory => return HeavenError.OutOfMemory,
            error.MatchFailed => return false,
        };
    }
    pub fn provePeano(self: *Heaven, id: Id, axiom: proof.PeanoAxiom) HeavenError![]u8 {
        const lowered = try self.ensureLowered(id);
        const result = proof.rewritePeano(self.store, lowered, axiom) catch |err| switch (err) {
            error.OutOfMemory => return HeavenError.OutOfMemory,
            else => return HeavenError.EvaluationFailed,
        };
        return try self.format(result);
    }

    fn addRule(self: *Heaven, lhs: Id, rhs: Id) !void {
        const rule = try self.store.relation("rule", &.{lhs}, &.{rhs});
        try self.kb.rules.append(self.allocator, rule);
    }

    fn addDefaultRules(self: *Heaven) !void {
        const store = self.store;
        const x = try store.sym("?x");
        const a = try store.sym("?a");
        const b = try store.sym("?b");
        const c = try store.sym("?c");
        const zero = try store.int(0);
        const one = try store.int(1);
        const two = try store.int(2);

        // Identités
        try self.addRule(try store.binop("+", x, zero), x);
        try self.addRule(try store.binop("+", zero, x), x);
        try self.addRule(try store.binop("*", x, one), x);
        try self.addRule(try store.binop("*", one, x), x);
        try self.addRule(try store.binop("*", x, zero), zero);
        try self.addRule(try store.binop("*", zero, x), zero);
        try self.addRule(try store.binop("-", x, zero), x);
        try self.addRule(try store.binop("/", x, one), x);

        // Puissances
        try self.addRule(try store.binop("^", x, one), x);
        try self.addRule(try store.binop("^", x, zero), one);

        // Doublon non-linéaire : (+ ?x ?x) => (* 2 ?x)
        try self.addRule(try store.binop("+", x, x), try store.binop("*", two, x));

        // Carré : (* ?x ?x) => (^ ?x 2)
        try self.addRule(try store.binop("*", x, x), try store.binop("^", x, two));

        // Associativité (une seule direction)
        try self.addRule(
            try store.binop("+", try store.binop("+", a, b), c),
            try store.binop("+", a, try store.binop("+", b, c)),
        );

        // Distributivité / factorisation
        try self.addRule(
            try store.binop("*", a, try store.binop("+", b, c)),
            try store.binop("+", try store.binop("*", a, b), try store.binop("*", a, c)),
        );
        try self.addRule(
            try store.binop("+", try store.binop("*", a, b), try store.binop("*", a, c)),
            try store.binop("*", a, try store.binop("+", b, c)),
        );

        // Commutativité (une seule paire)
        try self.addRule(try store.binop("+", a, b), try store.binop("+", b, a));
        try self.addRule(try store.binop("*", a, b), try store.binop("*", b, a));
    }

    /// Découpe "a b" au premier espace de niveau 0 (respecte parenthèses et strings)
    fn splitTopLevel(inner: []const u8) ?struct { a: []const u8, b: []const u8 } {
        var depth: usize = 0;
        var in_str = false;
        for (inner, 0..) |c, i| {
            switch (c) {
                '"' => in_str = !in_str,
                '(' => {
                    if (!in_str) depth += 1;
                },
                ')' => {
                    if (!in_str and depth > 0) depth -= 1;
                },
                ' ' => {
                    if (!in_str and depth == 0) {
                        const a = std.mem.trim(u8, inner[0..i], " ");
                        const b = std.mem.trim(u8, inner[i + 1 ..], " ");
                        if (a.len > 0 and b.len > 0) return .{ .a = a, .b = b };
                    }
                },
                else => {},
            }
        }
        return null;
    }

    fn evalAssertion(self: *Heaven, input: []const u8) HeavenError![]u8 {
        if (std.mem.startsWith(u8, input, "(assert_eq ")) {
            const inner = input["(assert_eq ".len .. input.len - 1];
            const sp = splitTopLevel(inner) orelse
                return self.allocator.dupe(u8, "✗ syntax error in assert_eq");

            // Analyser la structure de lhs pour détecter derive/simplify
            const lhs = try self.parseExpression(sp.a);
            const rhs = try self.parseExpression(sp.b);

            // Interpréter les commandes intégrées AVANT de simplifier/comparer
            const ls_raw = try self.interpForAssert(lhs);
            const rs_raw = try self.interpForAssert(rhs);

            // 2026-10-29: interpForAssert catch id — si le résultat est
            // encore une lambda, c'est une application partielle.
            if (self.store.get(ls_raw).tag == .lambda) {
                const s_str = expr.toStringInfix(self.store, lhs, self.allocator) catch "?";
                defer self.allocator.free(s_str);
                return std.fmt.allocPrint(self.allocator, "✗ test {s}: partial application (lambda result) at lhs = {s}\n  = hint: missing argument? check arity of the function", .{ if (std.mem.startsWith(u8, input, "test \"")) @as([]const u8, "test") else @as([]const u8, "assert_eq"), s_str });
            }
            if (self.store.get(rs_raw).tag == .lambda) {
                const s_str = expr.toStringInfix(self.store, rhs, self.allocator) catch "?";
                defer self.allocator.free(s_str);
                return std.fmt.allocPrint(self.allocator, "✗ test {s}: partial application (lambda result) at rhs = {s}\n  = hint: missing argument? check arity of the function", .{ if (std.mem.startsWith(u8, input, "test \"")) @as([]const u8, "test") else @as([]const u8, "assert_eq"), s_str });
            }

            const ls = ls_raw;
            const rs = rs_raw;
            const ls_simp = try self.math.simplifyBasic(ls);
            const rs_simp = try self.math.simplifyBasic(rs);
            if (self.math.structuralEq(ls_simp, rs_simp)) {
                return self.allocator.dupe(u8, "✓ assert_eq passed");
            }
            // Égalité sémantique E-Graph
            if (self.egraphSemanticEq(ls_simp, rs_simp)) {
                return self.allocator.dupe(u8, "✓ assert_eq passed (e-graph)");
            }
            const l_str = try expr.toStringInfix(self.store, ls, self.allocator);
            defer self.allocator.free(l_str);
            const r_str = try expr.toStringInfix(self.store, rs, self.allocator);
            defer self.allocator.free(r_str);
            return std.fmt.allocPrint(self.allocator, "✗ assert_eq failed: {s} != {s}", .{ l_str, r_str });
        }

        if (std.mem.startsWith(u8, input, "(assert_err ")) {
            const inner = input["(assert_err ".len .. input.len - 1];

            // Un échec de parse compte comme un échec attendu (QTT : linear check
            // est fait au parsing, LinearViolation doit être capturée).
            if (self.parseExpression(inner)) |id| {
                _ = self.evaluateExpr(id) catch {
                    return self.allocator.dupe(u8, "✓ assert_err passed");
                };
                return self.allocator.dupe(u8, "✗ assert_err failed: expression evaluated successfully");
            } else |_| {
                return self.allocator.dupe(u8, "✓ assert_err passed");
            }
        }

        if (std.mem.startsWith(u8, input, "(test ")) {
            const inner = input["(test ".len .. input.len - 1];
            const sp = splitTopLevel(inner) orelse
                return self.allocator.dupe(u8, "✗ syntax error in test");
            var name = sp.a;
            if (name.len >= 2 and name[0] == '"' and name[name.len - 1] == '"')
                name = name[1 .. name.len - 1];
            if (std.mem.startsWith(u8, sp.b, "(assert")) {
                const res = try self.evalAssertion(sp.b);
                defer self.allocator.free(res);
                return std.fmt.allocPrint(self.allocator, "test {s}: {s}", .{ name, res });
            }
            const id = try self.parseExpression(sp.b);
            _ = self.evaluateExpr(id) catch |err| {
                return std.fmt.allocPrint(self.allocator, "✗ test {s} error: {}", .{ name, err });
            };
            return std.fmt.allocPrint(self.allocator, "✓ test {s} passed", .{name});
        }
        return self.allocator.dupe(u8, input);
    }

    /// Cherche ` == ` au niveau 0 (hors parenthèses et strings).
    fn splitTopLevelEq(inner: []const u8) ?struct { a: []const u8, b: []const u8 } {
        var depth: usize = 0;
        var in_str = false;
        var i: usize = 0;
        while (i + 3 < inner.len) : (i += 1) {
            const c = inner[i];
            if (c == '"') {
                in_str = !in_str;
                continue;
            }
            if (in_str) continue;
            if (c == '(') {
                depth += 1;
                continue;
            }
            if (c == ')') {
                if (depth > 0) depth -= 1;
                continue;
            }
            if (depth == 0 and c == ' ' and
                inner[i + 1] == '=' and inner[i + 2] == '=' and inner[i + 3] == ' ')
            {
                const a = std.mem.trim(u8, inner[0..i], " \t");
                const b = std.mem.trim(u8, inner[i + 4 ..], " \t");
                if (a.len > 0 and b.len > 0) return .{ .a = a, .b = b };
            }
        }
        return null;
    }

    const ArityDiagKind = enum { arity, non_fn, partial };
    const ArityDiag = struct {
        kind: ArityDiagKind,
        name: []const u8,
        expected: u32,
        found: u32,
    };

    fn checkCallArity(store: *Store, engine: *engine_expr.Engine, id: expr.Id) ?ArityDiag {
        if (id >= store.len()) return null;
        const node = store.get(id);
        if (node.tag == .lambda) {
            return .{ .kind = .partial, .name = "lambda", .expected = 0, .found = 0 };
        }
        if (node.tag != .apply) return null;
        const fn_id = node.payload;
        if (fn_id >= store.len()) return null;
        const fn_node = store.get(fn_id);
        const slice = store.spanSliceConst(node.span_a);
        const args_len: u32 = if (slice.len > 0) @intCast(slice.len - 1) else 0;
        if (fn_node.tag == .lit) {
            return .{ .kind = .non_fn, .name = "litteral", .expected = 0, .found = args_len };
        }
        if (fn_node.tag == .sym) {
            const name = store.interner.resolve(fn_node.payload);
            if (engine.fns.get(name)) |fn_def| {
                if (fn_def.num_clauses > 0 and fn_def.clauses[0].num_patterns > 0) {
                    const expected: u32 = fn_def.clauses[0].num_patterns;
                    if (expected != args_len) {
                        return .{ .kind = .arity, .name = name, .expected = expected, .found = args_len };
                    }
                }
            }
        }
        return null;
    }

    fn evalAssertionNative(self: *Heaven, input: []const u8) HeavenError![]u8 {
        // ─── test "name": body ───
        if (std.mem.startsWith(u8, input, "test \"")) {
            const after_test = input["test \"".len..];
            const quote_end = std.mem.indexOfScalar(u8, after_test, '"') orelse
                return self.allocator.dupe(u8, "✗ test: quote manquante");
            const name = after_test[0..quote_end];
            const after_name = std.mem.trimLeft(u8, after_test[quote_end + 1 ..], " \t");
            if (after_name.len == 0 or after_name[0] != ':')
                return self.allocator.dupe(u8, "✗ test: ':' manquant après le nom");
            const body = std.mem.trim(u8, after_name[1..], " \t");

            // Sous-cas : test "name": assert_err expr
            if (std.mem.startsWith(u8, body, "assert_err ")) {
                const res = try self.evalAssertionNative(body);
                defer self.allocator.free(res);
                return std.fmt.allocPrint(self.allocator, "test {s}: {s}", .{ name, res });
            }

            // Cas principal : test "name": lhs == rhs
            const sp = splitTopLevelEq(body) orelse
                return std.fmt.allocPrint(self.allocator, "✗ test {s}: opérateur '==' manquant", .{name});

            const lhs = try self.parseOrDispatch(sp.a);
            const rhs = try self.parseOrDispatch(sp.b);

            if (checkCallArity(self.store, &self.engine, lhs)) |d| {
                return switch (d.kind) {
                    .arity => std.fmt.allocPrint(self.allocator, "✗ test {s}: arity '{s}': expected {d}, found {d}", .{ name, d.name, d.expected, d.found }),
                    .non_fn => std.fmt.allocPrint(self.allocator, "✗ test {s}: apply non-function '{s}'", .{ name, d.name }),
                    .partial => std.fmt.allocPrint(self.allocator, "✗ test {s}: test body is a lambda (partial application?)", .{name}),
                };
            }
            if (checkCallArity(self.store, &self.engine, rhs)) |d| {
                return switch (d.kind) {
                    .arity => std.fmt.allocPrint(self.allocator, "✗ test {s}: arity '{s}': expected {d}, found {d}", .{ name, d.name, d.expected, d.found }),
                    .non_fn => std.fmt.allocPrint(self.allocator, "✗ test {s}: apply non-function '{s}'", .{ name, d.name }),
                    .partial => std.fmt.allocPrint(self.allocator, "✗ test {s}: test body is a lambda (partial application?)", .{name}),
                };
            }
            const ls = try self.interpForAssert(lhs);
            const rs = try self.interpForAssert(rhs);
            const ls_simp = try self.math.simplifyBasic(ls);
            const rs_simp = try self.math.simplifyBasic(rs);
            if (self.math.structuralEq(ls_simp, rs_simp))
                return std.fmt.allocPrint(self.allocator, "test {s}: ✓ passed", .{name});
            if (self.egraphSemanticEq(ls_simp, rs_simp))
                return std.fmt.allocPrint(self.allocator, "test {s}: ✓ passed (e-graph)", .{name});
            const l_str = try expr.toStringInfix(self.store, ls, self.allocator);
            defer self.allocator.free(l_str);
            const r_str = try expr.toStringInfix(self.store, rs, self.allocator);
            defer self.allocator.free(r_str);
            return std.fmt.allocPrint(self.allocator, "✗ test {s}: {s} != {s}", .{ name, l_str, r_str });
        }

        // ─── assert_eq lhs == rhs ───
        if (std.mem.startsWith(u8, input, "assert_eq ")) {
            const body = std.mem.trim(u8, input["assert_eq ".len..], " \t");
            const sp = splitTopLevelEq(body) orelse
                return self.allocator.dupe(u8, "✗ assert_eq: '==' manquant");

            const lhs = try self.parseOrDispatch(sp.a);
            const rhs = try self.parseOrDispatch(sp.b);
            const ls = try self.interpForAssert(lhs);
            const rs = try self.interpForAssert(rhs);
            const ls_simp = try self.math.simplifyBasic(ls);
            const rs_simp = try self.math.simplifyBasic(rs);
            if (self.math.structuralEq(ls_simp, rs_simp))
                return self.allocator.dupe(u8, "✓ assert_eq passed");
            if (self.egraphSemanticEq(ls_simp, rs_simp))
                return self.allocator.dupe(u8, "✓ assert_eq passed (e-graph)");
            const l_str = try expr.toStringInfix(self.store, ls, self.allocator);
            defer self.allocator.free(l_str);
            const r_str = try expr.toStringInfix(self.store, rs, self.allocator);
            defer self.allocator.free(r_str);
            return std.fmt.allocPrint(self.allocator, "✗ assert_eq failed: {s} != {s}", .{ l_str, r_str });
        }

        // ─── assert_err expr ───
        if (std.mem.startsWith(u8, input, "assert_err ")) {
            const inner = std.mem.trim(u8, input["assert_err ".len..], " \t");
            if (self.parseExpression(inner)) |id| {
                _ = self.evaluateExpr(id) catch {
                    return self.allocator.dupe(u8, "✓ assert_err passed");
                };
                return self.allocator.dupe(u8, "✗ assert_err failed: expression evaluated successfully");
            } else |_| {
                return self.allocator.dupe(u8, "✓ assert_err passed");
            }
        }

        return self.allocator.dupe(u8, input);
    }

    /// Parse une sous-expression d'assertion. Si elle commence par une
    /// commande native (derive/simplify/expand/integrate/solve), l'exécute
    /// puis re-parse le résultat en Id.
    fn parseOrDispatch(self: *Heaven, s: []const u8) HeavenError!Id {
        // ─── type <expr> : retourne le type comme littéral string ───
        if (std.mem.startsWith(u8, s, "type ")) {
            const inner = std.mem.trim(u8, s["type ".len..], " \t");
            const ty_str = try self.evalTypeExpr(inner);
            defer self.allocator.free(ty_str);
            const sym = try self.store.interner.intern(ty_str);
            return try self.store.lit(.{ .str = sym });
        }

        const prefixes = [_]struct { p: []const u8, f: enum { derive, simplify, expand, integrate } }{
            .{ .p = "derive ", .f = .derive },
            .{ .p = "simplify ", .f = .simplify },
            .{ .p = "expand ", .f = .expand },
            .{ .p = "integrate ", .f = .integrate },
        };
        for (prefixes) |pfx| {
            if (std.mem.startsWith(u8, s, pfx.p)) {
                const inner = std.mem.trim(u8, s[pfx.p.len..], " \t");
                const result_str: []u8 = switch (pfx.f) {
                    .derive => try self.derive(inner, "x"),
                    .simplify => try self.simplify(inner),
                    .expand => try self.expand(inner),
                    .integrate => try self.integrate(inner, "x"),
                };
                defer self.allocator.free(result_str);
                return self.parseExpression(result_str);
            }
        }

        // Forme composée sans parenthèses : "handle (perform ...) logHandler"
        // On ne wrappe PAS si c'est déjà un littéral string (commence par ")
        // — sinon les strings avec espaces sont découpées.
        if (s.len > 0 and s[0] != '(' and s[0] != '"' and std.mem.indexOfScalar(u8, s, ' ') != null) {
            const wrapped = try std.fmt.allocPrint(self.allocator, "({s})", .{s});
            defer self.allocator.free(wrapped);
            return self.parseExpression(wrapped);
        }

        return self.parseExpression(s);
    }

    /// Remplace dans `text` tous les identifiants qui sont des cles de
    /// `type_aliases` par leur cible. Utilise par le `sig` pour resoudre
    /// `sig f : Nom -> Int` en `sig f : String -> Int` avant le parsing
    /// des domaines.
    /// Un seul passage de substitution alias. Utilise par
    /// `resolveAliasesInType` (qui boucle).
    fn resolveAliasesOnce(self: *Heaven, text: []const u8) ![]const u8 {
        if (self.type_aliases.count() == 0) {
            return self.allocator.dupe(u8, text);
        }
        var buf = std.ArrayListUnmanaged(u8){};
        errdefer buf.deinit(self.allocator);
        var i: usize = 0;
        while (i < text.len) {
            const c = text[i];
            if (std.ascii.isAlphabetic(c) or c == '_') {
                var j = i + 1;
                while (j < text.len and (std.ascii.isAlphanumeric(text[j]) or text[j] == '_')) j += 1;
                const word = text[i..j];
                if (self.type_aliases.get(word)) |target| {
                    try buf.appendSlice(self.allocator, target);
                } else {
                    try buf.appendSlice(self.allocator, word);
                }
                i = j;
            } else {
                try buf.append(self.allocator, c);
                i += 1;
            }
        }
        return buf.toOwnedSlice(self.allocator);
    }

    /// Boucle `resolveAliasesOnce` jusqu'a point fixe (limite 10 pour
    /// eviter les cycles). Permet `type A = B` + `type B = Int`.
    /// Nature MIR d'un type de champ declare : `Int`/`Bool` -> int, `Str`/`String` -> str,
    /// tout le reste (type algebrique, parametre de type, application) -> unknown.
    fn fieldKindOfType(self: *Heaven, ty: Id) engine_expr.FieldKind {
        const n = self.store.get(ty);
        if (n.tag != .sym) return .unknown;
        const name = self.store.interner.resolve(n.payload);
        if (std.mem.eql(u8, name, "Int") or std.mem.eql(u8, name, "Bool")) return .int;
        if (std.mem.eql(u8, name, "Str") or std.mem.eql(u8, name, "String")) return .str;
        return .unknown;
    }

    fn resolveAliasesInType(self: *Heaven, text: []const u8) ![]const u8 {
        var current: []const u8 = try self.allocator.dupe(u8, text);
        var depth: u8 = 0;
        while (depth < 10) : (depth += 1) {
            const next = try self.resolveAliasesOnce(current);
            if (std.mem.eql(u8, next, current)) {
                self.allocator.free(@constCast(current));
                return next;
            }
            self.allocator.free(@constCast(current));
            current = next;
        }
        return current;
    }

    /// `type Nom = Cible` : enregistre un alias de type. La cible est
    /// stockee en texte (peut etre un type primitif, une application,
    /// un autre alias). Pas de verification de validite.
    fn evalTypeAlias(self: *Heaven, name: []const u8, target: []const u8) HeavenError![]u8 {
        const key = try self.allocator.dupe(u8, name);
        const val = try self.allocator.dupe(u8, target);
        const gop = try self.type_aliases.getOrPut(self.allocator, key);
        if (gop.found_existing) {
            self.allocator.free(key);
            self.allocator.free(@constCast(gop.value_ptr.*));
        }
        gop.value_ptr.* = val;
        return std.fmt.allocPrint(
            self.allocator,
            "\u{2713} type {s} = {s}",
            .{ name, target },
        );
    }

    pub fn evalTypeExpr(self: *Heaven, src: []const u8) HeavenError![]u8 {
        // 0. Resolution alias chainee : A -> B -> Int doit donner Int.
        //    Limite 10 pour eviter les cycles.
        {
            var current = src;
            var depth: u8 = 0;
            var resolved = false;
            while (depth < 10) : (depth += 1) {
                if (self.type_aliases.get(current)) |target| {
                    current = target;
                    resolved = true;
                } else break;
            }
            if (resolved) {
                return self.allocator.dupe(u8, current);
            }
        }
        // 1. Une équation REPL simple peut être projetée en lambda Core.
        //    Ne projeter qu'une clause non gardée, à motifs variables distincts :
        //    les clauses multiples, gardes et motifs destructurants ont une
        //    sémantique de pattern matching que cette projection ne préserve pas.
        var inferred_id: ?Id = null;
        const query_name = std.mem.trim(u8, src, " \\t");
        if (self.engine.fns.get(query_name)) |definition| {
            if (definition.ctor_arity == null and definition.num_clauses == 1) {
                const clause = definition.clauses[0];
                if (clause.guard == null and clause.num_patterns > 0 and clause.num_patterns <= clause.patterns.len) {
                    const params = try self.allocator.alloc([]const u8, clause.num_patterns);
                    defer self.allocator.free(params);
                    var supported = true;
                    for (clause.patterns[0..clause.num_patterns], 0..) |pattern_id, index| {
                        if (pattern_id >= self.store.len()) {
                            supported = false;
                            break;
                        }
                        const pattern_node = self.store.get(pattern_id);
                        if (pattern_node.tag != .sym) {
                            supported = false;
                            break;
                        }
                        const param_name = self.store.interner.resolve(pattern_node.payload);
                        for (params[0..index]) |previous| {
                            if (std.mem.eql(u8, previous, param_name)) {
                                supported = false;
                                break;
                            }
                        }
                        if (!supported) break;
                        params[index] = param_name;
                    }
                    if (supported) {
                        const body = try self.ensureLowered(clause.body);
                        inferred_id = try self.store.lambda(params, body);
                    }
                }
            }
        }

        // 2. Sinon parser puis LOWER l'expression source.
        //    Les clauses REPL non projetables restent explicitement hors
        //    couverture au lieu d'être approximées par une lambda incorrecte.
        const id = if (inferred_id) |projected|
            projected
        else blk: {
            const raw = try self.parseExpression(src);
            break :blk try self.ensureLowered(raw);
        };

        // 3. Inférence Hindley-Milner via Infer (pas TypeEnv).
        //    Le moteur reste local à la requête : aucune fausse persistance
        //    d'environnement n'est introduite par cette projection.
        var inf = types.Infer.init(self.store, self.allocator);
        defer inf.deinit();

        const ty = if (inferred_id != null)
            inf.typeOfRecursiveBinding(query_name, id) catch |err| {
                return std.fmt.allocPrint(self.allocator, "type error: {}", .{err});
            }
        else
            inf.typeOf(id) catch |err| {
                return std.fmt.allocPrint(self.allocator, "type error: {}", .{err});
            };

        // 4. Rendu : Infer.typeStr gère ->, List, Π, _tN, ?
        return inf.typeStr(&inf.subst, ty, self.allocator) catch |err| {
            // typeStr can propagate the full HM error set. Keep the public
            // HeavenError boundary stable and report rendering failures as
            // textual type diagnostics, just like typeOf failures above.
            return std.fmt.allocPrint(self.allocator, "type error: {}", .{err});
        };
    }

    pub fn evalGreenExpr(self: *Heaven, src: []const u8) HeavenError![]u8 {
        // 1. Parser l'expression
        const expr_id = try self.parseExpression(src);

        // 2. Handler green (idempotent — redéfinition à chaque appel, comme cmdGreen)
        if (!self.green_handler_defined) {
            const hres = self.eval("let greenHandler(v1, v2, cost) = (+ v1 v2)") catch |err| {
                return err;
            };
            self.allocator.free(hres);
            self.green_handler_defined = true;
        }

        // 3. Profiler matériel + activation du mode green
        var prof = profiler_mod.Profiler.start();
        self.engine.green_call_count = 0;
        self.engine.green_mode = true;
        defer self.engine.green_mode = false;

        // 4. Construire l'AST (handle <expr> greenHandler)
        const handle_op = try self.store.sym("handle");
        const handler_sym = try self.store.sym("greenHandler");
        var args_buf = [_]expr.Id{ expr_id, handler_sym };
        const handle_node = try self.store.apply(handle_op, &args_buf);

        // 5. Évaluer avec interception des effets
        self.engine.fuel = 1_000_000;
        const result = self.evaluateExpr(handle_node) catch |err| {
            _ = prof.stop(); // ne pas fuiter les métriques
            return err;
        };

        // 6. Arrêter le profiler
        const metrics = prof.stop();

        const result_str = try expr.toStringInfix(self.store, result, self.allocator);
        defer self.allocator.free(result_str);

        // 7. Sortie composable, une seule ligne. Les métriques optionnelles
        // restent explicitement indisponibles au lieu d'être forcées à zéro.
        const cpu_text = if (metrics.cpu_time_ns) |ns|
            try std.fmt.allocPrint(self.allocator, "{d}", .{ns})
        else
            try self.allocator.dupe(u8, "unavailable");
        defer self.allocator.free(cpu_text);
        const wall_text = if (metrics.wall_time_ns) |ns|
            try std.fmt.allocPrint(self.allocator, "{d}", .{ns})
        else
            try self.allocator.dupe(u8, "unavailable");
        defer self.allocator.free(wall_text);
        const energy_text = if (metrics.energy_joules) |joules|
            try std.fmt.allocPrint(self.allocator, "{d:.3}", .{joules})
        else
            try self.allocator.dupe(u8, "unavailable");
        defer self.allocator.free(energy_text);

        return std.fmt.allocPrint(
            self.allocator,
            "{s} (green calls: {d}, cpu: {s}ns, wall: {s}ns, energy: {s}J)",
            .{
                result_str,
                self.engine.green_call_count,
                cpu_text,
                wall_text,
                energy_text,
            },
        );
    }

    /// Égalité sémantique : même e-class après saturation, OU intersection
    /// des formes pliées (foldConstants) des deux classes.
    fn egraphSemanticEq(self: *Heaven, a: Id, b: Id) bool {
        // Guard : arbre invalide = corruption en amont → échec propre + log
        if (a >= self.store.len() or b >= self.store.len()) {
            platform.dbg("[egraphSemanticEq] SKIP: id racine invalide a={d} b={d} (len={d})\n", .{ a, b, self.store.len() });
            return false;
        }
        if (!self.validExprTree(a)) {
            platform.dbg("[egraphSemanticEq] SKIP: arbre A invalide (id={d})\n", .{a});
            return false;
        }
        if (!self.validExprTree(b)) {
            platform.dbg("[egraphSemanticEq] SKIP: arbre B invalide (id={d})\n", .{b});
            return false;
        }
        var egraph = egraph_mod.EGraph.init(self.store, self.allocator);
        defer egraph.deinit();
        const ca = egraph.addExpr(a) catch return false;
        const cb = egraph.addExpr(b) catch return false;
        var rewriter = egraph_rewriter_mod.Rewriter.init(&egraph, self.store, self.allocator);
        defer rewriter.deinit();
        _ = rewriter.saturate(10000) catch return false;

        const ra = egraph.uf.find(ca);
        const rb = egraph.uf.find(cb);
        if (ra == rb) return true;

        // Intersection des formes pliées :
        // classe A contient (+ (* 2 3) (* 2 x)) — distributivité
        //   → plié en (+ 6 (* 2 x))
        // classe B contient (+ 6 (* 2 x)) — commutativité
        //   → INTERSECTION ✓
        for (egraph.classes.items, 0..) |*eca, ia| {
            if (egraph.uf.find(@intCast(ia)) != ra) continue;
            for (eca.nodes.items) |na| {
                const fa = self.math.foldConstants(na) catch continue;
                for (egraph.classes.items, 0..) |*ecb, ib| {
                    if (egraph.uf.find(@intCast(ib)) != rb) continue;
                    for (ecb.nodes.items) |nb| {
                        const fb = self.math.foldConstants(nb) catch continue;
                        if (self.math.structuralEq(fa, fb)) return true;
                    }
                }
            }
        }
        return false;
    }

    fn ensureCommands(self: *Heaven) ?*commands_mod.Commands {
        if (self.commands) |c| return c;

        const skills = self.allocator.create(skill_lib.SkillRegistry) catch return null;
        skills.* = skill_lib.SkillRegistry.init(self.allocator);
        self.skills = skills;

        const qtt_env = self.allocator.create(std.StringHashMapUnmanaged(u2)) catch return null;
        qtt_env.* = .{};
        self.qtt_env = qtt_env;

        const pc = self.allocator.create(proof_core_mod.ProofCore) catch return null;
        pc.* = proof_core_mod.ProofCore.init(self.allocator);
        self.proof_core_inst = pc;

        const agent = self.allocator.create(agent_mod.Agent) catch return null;
        agent.* = agent_mod.Agent.init(self.allocator);
        self.agent_inst = agent;

        // ⚠️ Piège : Commands.init écrase parser.* = Parser.init(...)
        // → le Heaven et le Commands partagent le MÊME parser pointé.
        // C'est OK (le parser est sans état), mais il faut passer un pointeur valide.
        const cmds = self.allocator.create(commands_mod.Commands) catch return null;
        cmds.* = commands_mod.Commands.init(
            self.store,
            &self.engine,
            self.env,
            self.bridge,
            self.allocator,
            self.parser,
            &self.math,
            self.kb,
            skills,
            qtt_env,
            pc,
            agent,
            &self.active_theorem,
            &self.pending_proof_request,
        ) catch {
            self.allocator.destroy(cmds);
            return null;
        };
        self.commands = cmds;
        return cmds;
    }

    fn validExprTree(self: *Heaven, id: Id) bool {
        if (id >= self.store.len()) return false;
        const node = self.store.get(id);
        switch (node.tag) {
            .apply => {
                if (!self.validExprTree(node.payload)) return false;
                for (self.store.spanSliceConst(node.span_a)) |child| {
                    if (!self.validExprTree(child)) return false;
                }
            },
            .relation => {
                for (self.store.spanSliceConst(node.span_a)) |child| {
                    if (!self.validExprTree(child)) return false;
                }
                for (self.store.spanSliceConst(node.span_b)) |child| {
                    if (!self.validExprTree(child)) return false;
                }
            },
            .lambda => {
                for (self.store.spanSliceConst(node.span_a)) |child| {
                    if (!self.validExprTree(child)) return false;
                }
            },
            .bind => {
                if (node.aux < self.store.len()) {
                    if (!self.validExprTree(node.aux)) return false;
                }
            },
            else => {},
        }
        return true;
    }

    // ─── Holes (wrappers vers hole_runtime) ───

    pub fn freshHole(self: *Heaven) !Id {
        return self.hole_runtime.fresh();
    }

    pub fn refineHole(self: *Heaven, hole_id: u32, expr_src: []const u8) !void {
        const expression = try self.parseExpression(expr_src);
        try self.hole_runtime.refine(hole_id, expression);
    }

    pub fn hasUnresolvedHoles(self: *Heaven, id: Id) bool {
        return self.hole_runtime.hasUnresolved(id);
    }

    pub fn describeHole(self: *Heaven, hole_id: u32) ![]u8 {
        return self.hole_runtime.describeHole(hole_id);
    }

    pub fn describeAllHoles(self: *Heaven) ![]u8 {
        return self.hole_runtime.describeAllHoles();
    }
};

fn substSymByName(
    store: *Store,
    allocator: std.mem.Allocator,
    e: expr.Id,
    name: []const u8,
    repl: expr.Id,
) !expr.Id {
    if (e >= store.len()) return e;
    const node = store.get(e);
    switch (node.tag) {
        .sym => {
            const s = store.interner.resolve(node.payload);
            if (std.mem.eql(u8, s, name)) return repl;
            return e;
        },
        .apply => {
            const new_func = try substSymByName(store, allocator, node.payload, name, repl);
            const all = store.spanSliceConst(node.span_a);
            if (all.len < 1) return e;
            const args_copy = try allocator.dupe(expr.Id, all[1..]);
            defer allocator.free(args_copy);
            var new_args: std.ArrayListUnmanaged(expr.Id) = .{};
            defer new_args.deinit(allocator);
            var changed = (new_func != node.payload);
            for (args_copy) |a| {
                const na = try substSymByName(store, allocator, a, name, repl);
                try new_args.append(allocator, na);
                if (na != a) changed = true;
            }
            if (!changed) return e;
            return store.apply(new_func, new_args.items);
        },
        else => return e,
    }
}

fn extractBinderType(s: []const u8) []const u8 {
    const t = std.mem.trim(u8, s, " \t");
    if (t.len == 0 or t[0] != '(') return t;
    var depth: usize = 1;
    var i: usize = 1;
    while (i < t.len and depth > 0) : (i += 1) {
        if (t[i] == '(') depth += 1 else if (t[i] == ')') depth -|= 1;
    }
    if (i < 2) return t;
    const inner = t[1 .. i - 1];
    if (std.mem.indexOfScalar(u8, inner, ':')) |colon| {
        return std.mem.trim(u8, inner[colon + 1 ..], " \t");
    }
    return t;
}

fn extractHeadName(s: []const u8) []const u8 {
    var i: usize = 0;
    while (i < s.len and (s[i] == ' ' or s[i] == '\t')) : (i += 1) {}
    if (i < s.len and s[i] == '(') {
        // Soit un binder `(x : T)` (return T), soit un type appliqué
        // `(T args)` (récursion sur l'intérieur).
        const open = i;
        var depth: usize = 1;
        i += 1;
        while (i < s.len and depth > 0) : (i += 1) {
            if (s[i] == '(') depth += 1 else if (s[i] == ')') depth -|= 1;
        }
        if (i > open + 1 and i - 1 <= s.len) {
            const inner = s[open + 1 .. i - 1];
            if (std.mem.indexOfScalar(u8, inner, ':')) |colon| {
                return extractHeadName(inner[colon + 1 ..]);
            }
            return extractHeadName(inner);
        }
        return s;
    }
    const start = i;
    while (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == '_')) : (i += 1) {}
    return s[start..i];
}

/// Bridge evalMagic -> Kanren. Reconstruit une relation depuis les
/// args de l'appel `(query name arg1 _ ...)`, interroge le KB, et
/// retourne le nombre de solutions comme Id entier.
fn kanrenQueryHeavenExpr(ctx: *anyopaque, store: *Store, args: []const Id) engine_expr.EvalError!expr.Id {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    if (args.len < 1) return error.InvalidInput;
    const head_node = store.get(args[0]);
    if (head_node.tag != .sym) return error.InvalidInput;
    const name = store.interner.resolve(head_node.payload);
    const pat = store.relation(name, args[1..], &.{}) catch return error.OutOfMemory;
    var stream = heaven.kanren.queryPattern(pat) catch return error.OutOfMemory;
    defer stream.deinit();
    return store.int(@intCast(stream.len())) catch error.OutOfMemory;
}

fn prologFactHeavenExpr(ctx: *anyopaque, store: *Store, args: []const Id) engine_expr.EvalError!expr.Id {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    if (args.len < 1 or args.len - 1 > 8) return error.InvalidInput;
    const head_node = store.get(args[0]);
    if (head_node.tag != .sym) return error.InvalidInput;
    const pred = store.interner.resolve(head_node.payload);

    var arg_strs: [8][]const u8 = undefined;
    var arg_bufs: [8][24]u8 = undefined;
    const n = args.len - 1;
    for (args[1..], 0..) |arg_id, i| {
        const node = store.get(arg_id);
        switch (node.tag) {
            .sym => arg_strs[i] = store.interner.resolve(node.payload),
            .lit, .int => arg_strs[i] = std.fmt.bufPrint(&arg_bufs[i], "{d}", .{store.lits.items[node.aux].int}) catch return error.InvalidInput,
            else => return error.InvalidInput,
        }
    }
    heaven.prolog.addFactDup(pred, arg_strs[0..n]) catch return error.OutOfMemory;
    return store.int(1) catch error.OutOfMemory;
}

fn prologQueryHeavenExpr(ctx: *anyopaque, store: *Store, args: []const Id) engine_expr.EvalError!expr.Id {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    if (args.len < 1 or args.len - 1 > 8) return error.InvalidInput;
    const head_node = store.get(args[0]);
    if (head_node.tag != .sym) return error.InvalidInput;
    const pred = store.interner.resolve(head_node.payload);

    var goal: prolog_mod.PrologAtom = .{ .pred = pred, .args = undefined, .arity = @intCast(args.len - 1) };
    var arg_bufs: [8][24]u8 = undefined;
    var hole_bufs: [8][8]u8 = undefined;
    var hole_counter: u32 = 0;
    const n = args.len - 1;
    for (args[1..], 0..) |arg_id, i| {
        const node = store.get(arg_id);
        switch (node.tag) {
            .sym => goal.args[i] = store.interner.resolve(node.payload),
            .lit, .int => goal.args[i] = std.fmt.bufPrint(&arg_bufs[i], "{d}", .{store.lits.items[node.aux].int}) catch return error.InvalidInput,
            .hole => {
                // V1 (2026-11-03) : wildcard `_` -> variable Prolog fraiche Q0, Q1, ...
                // hole_counter est local a cet appel (rename_counter de PrologEngine
                // est reset a 0 par solve() et n'est pas stable avant l'appel).
                goal.args[i] = std.fmt.bufPrint(&hole_bufs[i], "Q{d}", .{hole_counter}) catch return error.InvalidInput;
                hole_counter += 1;
            },
            else => return error.InvalidInput,
        }
    }
    var j: usize = n;
    while (j < 8) : (j += 1) goal.args[j] = "";

    var results = heaven.prolog.solve(goal, heaven.allocator);
    defer results.deinit(heaven.allocator);
    return store.int(@intCast(results.items.len)) catch error.OutOfMemory;
}

fn parseHeavenExpr(ctx: *anyopaque, input: []const u8) engine_expr.EvalError!expr.Id {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    return heaven.parseExpression(input) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
}

fn deriveIdHeavenExpr(ctx: *anyopaque, input: []const u8, var_name: []const u8) engine_expr.EvalError!expr.Id {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    return heaven.deriveToId(input, var_name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
}

fn integrateIdHeavenExpr(ctx: *anyopaque, input: []const u8, var_name: []const u8) engine_expr.EvalError!expr.Id {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    const s = heaven.integrate(input, var_name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
    defer heaven.allocator.free(s);
    const trimmed = if (std.mem.endsWith(u8, s, " + C")) s[0 .. s.len - 4] else s;
    return heaven.parseExpression(trimmed) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
}

fn solveIdHeavenExpr(ctx: *anyopaque, input: []const u8, var_name: []const u8) engine_expr.EvalError!expr.Id {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    const s = heaven.solve(input, var_name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
    defer heaven.allocator.free(s);
    return heaven.parseExpression(s) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
}

fn expandIdHeavenExpr(ctx: *anyopaque, input: []const u8) engine_expr.EvalError!expr.Id {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    const s = heaven.expand(input) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
    defer heaven.allocator.free(s);
    return heaven.parseExpression(s) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
}

fn simplifyHeavenExpr(ctx: *anyopaque, input: []const u8) engine_expr.EvalError![]const u8 {
    const heaven = @as(*Heaven, @ptrCast(@alignCast(ctx)));
    const result = heaven.simplify(input) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.TypeError,
    };
    return result;
}

test "parseExpression — lambda courte λx.x" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const id = try heaven.parseExpression("(λx.x)");
    const node = heaven.store.get(id);
    try std.testing.expectEqual(expr.Tag.lambda, node.tag);
    try std.testing.expectEqualStrings("x", heaven.store.interner.resolve(node.payload));
}

test "parseExpression — application sur lambda courte" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const id = try heaven.parseExpression("((λx.x) 42)");
    const node = heaven.store.get(id);
    try std.testing.expectEqual(expr.Tag.apply, node.tag);
}

test "parseSExpr — eval construit une application sans executer son argument" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    heaven.engine.fuel = 37;
    heaven.engine.reductions = 41;

    const id = try heaven.parser.parseSExpr("(eval (+ 1 2))");

    // Le parsing doit conserver la structure d'application.
    const node = heaven.store.get(id);
    try std.testing.expectEqual(expr.Tag.apply, node.tag);

    // span_a[0] contient la fonction, span_a[1] le premier argument.
    const parts = node.span_a.slice(heaven.store.pool.items);
    try std.testing.expectEqual(@as(usize, 2), parts.len);

    const func_node = heaven.store.get(parts[0]);
    try std.testing.expectEqual(expr.Tag.sym, func_node.tag);
    try std.testing.expectEqualStrings(
        "eval",
        heaven.store.interner.resolve(func_node.payload),
    );

    // L'argument reste l'application (+ 1 2), non son résultat littéral 3.
    const arg_node = heaven.store.get(parts[1]);
    try std.testing.expectEqual(expr.Tag.apply, arg_node.tag);

    // Le parseur ne doit consommer aucun budget d'exécution.
    try std.testing.expectEqual(@as(u64, 37), heaven.engine.fuel);
    try std.testing.expectEqual(@as(u64, 41), heaven.engine.reductions);
}

test "parseExpression — ')' orpheline → InvalidSyntax (garde anti-récursion)" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }
    // RCA segfault 'lambda courte' : une ')' orpheline faisait boucler le
    // fallback juxtaposition (~1670 frames, +3 chars/tour) → SIGSEGV.
    // La garde doit la transformer en erreur propre, immédiatement.
    try std.testing.expectError(error.InvalidSyntax, heaven.parseExpression("(if (< i len) x) dst_ptr)"));
}

test "tactics v1.5 — rewrite a=b dans la cible" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var state = proof_state_mod.ProofState.init(
        allocator,
        &arena,
        heaven.store,
        "rewrite_test",
    );
    defer state.deinit();

    // H : a = b
    const a = try heaven.store.sym("a");
    const b = try heaven.store.sym("b");
    const eq_sym = try heaven.store.sym("=");
    const h_ty = try heaven.store.apply(eq_sym, &.{ a, b });

    // Cible : Eq(f a, f b)
    const f = try heaven.store.sym("f");
    const fa = try heaven.store.apply(f, &.{a});
    const fb = try heaven.store.apply(f, &.{b});
    const target = try heaven.store.apply(eq_sym, &.{ fa, fb });

    const h_name = try arena.allocator().dupe(u8, "H");
    const hyps = try arena.allocator().alloc(proof_state_mod.Hypothesis, 1);
    hyps[0] = .{ .name = h_name, .ty = h_ty };

    try state.appendGoal(.{
        .hyps = hyps,
        .target = target,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    try tactics_mod.applyTactic(&state, tactics_mod.Tactic{ .rewrite = h_name }, &ctx);
    try tactics_mod.applyTactic(&state, .reflexivity, &ctx);

    try std.testing.expect(state.solved());
}

test "tactics v1.5 — apply P->Q crée un sous-but P" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var state = proof_state_mod.ProofState.init(
        allocator,
        &arena,
        heaven.store,
        "apply_test",
    );
    defer state.deinit();

    // H : P -> Q
    const P = try heaven.store.sym("P");
    const Q = try heaven.store.sym("Q");
    const arrow = try heaven.store.sym("->");
    const h_ty = try heaven.store.apply(arrow, &.{ P, Q });

    const h_name = try arena.allocator().dupe(u8, "H");
    const hyps = try arena.allocator().alloc(proof_state_mod.Hypothesis, 1);
    hyps[0] = .{ .name = h_name, .ty = h_ty };

    try state.appendGoal(.{
        .hyps = hyps,
        .target = Q,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    try tactics_mod.applyTactic(&state, tactics_mod.Tactic{ .apply = h_name }, &ctx);

    try std.testing.expectEqual(@as(usize, 1), state.goals.items.len);
    try std.testing.expect(state.goals.items[0].target == P);
}

test "ProofSession — interactif pas à pas" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    // Déclare un théorème
    const stmt_res = try heaven.eval("theorem t_repl_test : x + 0 = x");
    defer allocator.free(stmt_res);

    // Démarre la session
    var session = try heaven.startProof("t_repl_test");
    defer session.deinit();

    // Une ligne de tactique
    const report1 = try session.applyLine("simplify");
    defer allocator.free(report1);
    try std.testing.expect(std.mem.indexOf(u8, report1, "solved") != null or
        std.mem.indexOf(u8, report1, "✓") != null);

    // Fin
    try std.testing.expect(try session.finish());
}

test "tactics v3 — assumption matche une hypothèse" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var state = proof_state_mod.ProofState.init(allocator, &arena, heaven.store, "assum_test");
    defer state.deinit();

    // H : P ; cible : P
    const P = try heaven.store.sym("P");
    const h_name = try arena.allocator().dupe(u8, "H");
    const hyps = try arena.allocator().alloc(proof_state_mod.Hypothesis, 1);
    hyps[0] = .{ .name = h_name, .ty = P };

    try state.appendGoal(.{
        .hyps = hyps,
        .target = P,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    try tactics_mod.applyTactic(&state, .assumption, &ctx);
    try std.testing.expect(state.solved());
}

test "tactics v3.5 — apply H : x = x match f(a) = f(a)" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var state = proof_state_mod.ProofState.init(allocator, &arena, heaven.store, "unify_test");
    defer state.deinit();

    // H : x = x
    const x = try heaven.store.sym("x");
    const eq_sym = try heaven.store.sym("=");
    const h_ty = try heaven.store.apply(eq_sym, &.{ x, x });

    // cible : f a = f a
    const f = try heaven.store.sym("f");
    const a = try heaven.store.sym("a");
    const fa = try heaven.store.apply(f, &.{a});
    const target = try heaven.store.apply(eq_sym, &.{ fa, fa });

    const h_name = try arena.allocator().dupe(u8, "H");
    const hyps = try arena.allocator().alloc(proof_state_mod.Hypothesis, 1);
    hyps[0] = .{ .name = h_name, .ty = h_ty };

    try state.appendGoal(.{
        .hyps = hyps,
        .target = target,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    // x abstrait en evar, unifié avec f(a) → pas de sous-buts
    try tactics_mod.applyTactic(&state, tactics_mod.Tactic{ .apply = h_name }, &ctx);
    try std.testing.expect(state.solved());
}

test "tactics v3.5 — reflexivity unifie via evar explicite" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var state = proof_state_mod.ProofState.init(allocator, &arena, heaven.store, "refl_unify");
    defer state.deinit();

    // cible : Eq(f(?e0), f(a))
    const f = try heaven.store.sym("f");
    const a = try heaven.store.sym("a");
    const e0 = try heaven.store.mkEvar();
    const fa_ev = try heaven.store.apply(f, &.{e0});
    const fa = try heaven.store.apply(f, &.{a});
    const eq_sym = try heaven.store.sym("=");
    const target = try heaven.store.apply(eq_sym, &.{ fa_ev, fa });

    try state.appendGoal(.{
        .hyps = try state.dupHyps(&.{}),
        .target = target,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    // strict échoue (evar ≠ a), unify lie ?e0 := a → pop.
    try tactics_mod.applyTactic(&state, .reflexivity, &ctx);
    try std.testing.expect(state.solved());
}

test "tactics v3.5 — reflexivity échoue sur a = b" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var state = proof_state_mod.ProofState.init(allocator, &arena, heaven.store, "refl_fail");
    defer state.deinit();

    // cible : Eq(a, b), deux syms libres distincts.
    const a = try heaven.store.sym("a");
    const b = try heaven.store.sym("b");
    const eq_sym = try heaven.store.sym("=");
    const target = try heaven.store.apply(eq_sym, &.{ a, b });

    try state.appendGoal(.{
        .hyps = try state.dupHyps(&.{}),
        .target = target,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    // reflexivity doit ÉCHOUER, pas paniquer ni prouver.
    const result = tactics_mod.applyTactic(&state, .reflexivity, &ctx);
    try std.testing.expectError(tactics_mod.TacticError.TacticFailed, result);
    try std.testing.expect(!state.solved());
}

test "tactics v3.5 — apply H : P -> Q -> P" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var state = proof_state_mod.ProofState.init(allocator, &arena, heaven.store, "apply_prems");
    defer state.deinit();

    // H : P -> Q -> P
    const P = try heaven.store.sym("P");
    const Q = try heaven.store.sym("Q");
    const arrow = try heaven.store.sym("->");
    const q_to_p = try heaven.store.apply(arrow, &.{ Q, P });
    const h_ty = try heaven.store.apply(arrow, &.{ P, q_to_p });

    const h_name = try arena.allocator().dupe(u8, "H");
    const hyps = try arena.allocator().alloc(proof_state_mod.Hypothesis, 1);
    hyps[0] = .{ .name = h_name, .ty = h_ty };

    // cible : P
    try state.appendGoal(.{
        .hyps = hyps,
        .target = P,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    // apply H → 2 sous-buts : P, Q (dans cet ordre, P en tête).
    try tactics_mod.applyTactic(&state, tactics_mod.Tactic{ .apply = h_name }, &ctx);
    try std.testing.expectEqual(@as(usize, 2), state.goals.items.len);
    // Le premier but empilé est P (prems[0]).
    try std.testing.expect(state.goals.items[0].target == P);
    try std.testing.expect(state.goals.items[1].target == Q);
}

test "tactics v4 — cases sur Nat génère base + step" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var state = proof_state_mod.ProofState.init(allocator, &arena, heaven.store, "cases_test");
    defer state.deinit();

    // cible : x + 0 = x
    const x = try heaven.store.sym("x");
    const zero = try heaven.store.int(0);
    const plus = try heaven.store.sym("+");
    const xp0 = try heaven.store.apply(plus, &.{ x, zero });
    const eq_sym = try heaven.store.sym("=");
    const target = try heaven.store.apply(eq_sym, &.{ xp0, x });

    try state.appendGoal(.{
        .hyps = try state.dupHyps(&.{}),
        .target = target,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    try tactics_mod.applyTactic(&state, tactics_mod.Tactic{ .cases = "x" }, &ctx);
    try std.testing.expectEqual(@as(usize, 2), state.goals.items.len);
    // Les labels doivent être "base" puis "step".
    try std.testing.expectEqualStrings("base", state.goals.items[0].label);
    try std.testing.expectEqualStrings("step", state.goals.items[1].label);
}

test "tactics v4 — auto résout x * 1 = x par simplify" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var state = proof_state_mod.ProofState.init(allocator, &arena, heaven.store, "auto_test");
    defer state.deinit();

    // cible : x * 1 = x
    const x = try heaven.store.sym("x");
    const one = try heaven.store.int(1);
    const mul = try heaven.store.sym("*");
    const xm1 = try heaven.store.apply(mul, &.{ x, one });
    const eq_sym = try heaven.store.sym("=");
    const target = try heaven.store.apply(eq_sym, &.{ xm1, x });

    try state.appendGoal(.{
        .hyps = try state.dupHyps(&.{}),
        .target = target,
        .label = try state.dupLabel("main"),
    });

    var ctx = tactics_mod.TacticCtx{
        .allocator = allocator,
        .store = heaven.store,
        .heaven = @ptrCast(heaven),
        .simplifyFn = Heaven.tacticsSimplifyCb,
        .eqFn = Heaven.tacticsEqCb,
        .peanoFn = Heaven.tacticsPeanoCb,
        .substFn = Heaven.tacticsSubstCb,
    };

    try tactics_mod.applyTactic(&state, .auto, &ctx);
    try std.testing.expect(state.solved());
}

test "module v0 — theorem aliasé sous M.name" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const m = try heaven.eval("module M");
    defer allocator.free(m);
    try std.testing.expect(std.mem.indexOf(u8, m, "M") != null);

    const thm = try heaven.eval("theorem t_mod : x + 0 = x");
    defer allocator.free(thm);

    try std.testing.expect(heaven.proof_core_inst != null);
    const pc = heaven.proof_core_inst.?;
    try std.testing.expect(pc.theorems.get("M.t_mod") != null);
    try std.testing.expect(pc.theorems.get("t_mod") != null);

    const proof_res = try heaven.eval("prove M.t_mod by { simplify }");
    defer allocator.free(proof_res);
    try std.testing.expect(std.mem.indexOf(u8, proof_res, "tactics completed") != null);
    try std.testing.expect(std.mem.indexOf(u8, proof_res, "not kernel-certified") != null);
}

test "module v0 — sans module, pas d'alias" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const thm = try heaven.eval("theorem t_no_mod : x + 0 = x");
    defer allocator.free(thm);

    const pc = heaven.proof_core_inst.?;
    try std.testing.expect(pc.theorems.get("t_no_mod") != null);
    try std.testing.expect(pc.theorems.get("M.t_no_mod") == null);
}

test "type-dep v0 — data Vec (n : Nat) s'enregistre" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const res = try heaven.eval("data Vec (n : Nat) = Nil | Cons a (Vec n)");
    defer allocator.free(res);
    try std.testing.expect(std.mem.indexOf(u8, res, "data Vec") != null);
    try std.testing.expect(std.mem.indexOf(u8, res, "1 param") != null);
    try std.testing.expect(std.mem.indexOf(u8, res, "2 constructor") != null);

    const info = heaven.type_registry.get("Vec") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("Vec", info.name);
    try std.testing.expectEqual(@as(usize, 1), info.params.len);
    try std.testing.expectEqualStrings("n", info.params[0].name);
    try std.testing.expect(info.params[0].ty != null);
    try std.testing.expectEqual(@as(usize, 2), info.ctors.len);
    try std.testing.expectEqualStrings("Nil", info.ctors[0].name);
    try std.testing.expectEqual(@as(u8, 0), info.ctors[0].arity);
    try std.testing.expectEqualStrings("Cons", info.ctors[1].name);
    try std.testing.expectEqual(@as(u8, 2), info.ctors[1].arity);
}

test "type-dep v0 — data simple sans params" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const res = try heaven.eval("data Color = Red | Green | Blue");
    defer allocator.free(res);
    try std.testing.expect(std.mem.indexOf(u8, res, "0 param") != null);
    try std.testing.expect(std.mem.indexOf(u8, res, "3 constructor") != null);

    const info = heaven.type_registry.get("Color").?;
    try std.testing.expectEqual(@as(usize, 0), info.params.len);
    try std.testing.expectEqual(@as(usize, 3), info.ctors.len);
}

test "type-dep v0 — le registre reste compatible avec l'existant" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    // Déclare Vec puis vérifie que les constructeurs sont utilisables
    // (via engine.fns, comme avant).
    const res = try heaven.eval("data Vec (n : Nat) = Nil | Cons a (Vec n)");
    defer allocator.free(res);
    try std.testing.expect(heaven.engine.fns.get("Nil") != null);
    try std.testing.expect(heaven.engine.fns.get("Cons") != null);
}

test "import v0.5 — fn aliasé sous M.name + appel M.inc" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("import \"tests/imports/import_test.hvn\" as M");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "import") != null);
    try std.testing.expect(std.mem.indexOf(u8, r, "as M") != null);

    // L'alias M.inc doit exister dans engine.fns.
    try std.testing.expect(heaven.engine.fns.get("M.inc") != null);
    try std.testing.expect(heaven.engine.fns.get("M.double") != null);
    // L'original inc reste accessible top-level (comportement Q2-C : tout exporté).
    try std.testing.expect(heaven.engine.fns.get("inc") != null);

    // Appel `M.inc 5` → 6
    const r2 = try heaven.eval("M.inc 5");
    defer allocator.free(r2);
    try std.testing.expect(std.mem.indexOf(u8, r2, "6") != null);
}

test "import v0.5 — nom déduit sans 'as'" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("import \"tests/imports/import_test.hvn\"");
    defer allocator.free(r);
    // Basename sans extension : "import_test"
    try std.testing.expect(std.mem.indexOf(u8, r, "import_test") != null);
    try std.testing.expect(heaven.engine.fns.get("import_test.inc") != null);
}

test "module v1 — re-prefixage transitif avec croissance de la map" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const r = try heaven.eval(
        "import \"tests/imports/trans_parent_growth.hvn\" as P",
    );
    defer allocator.free(r);

    try std.testing.expect(heaven.engine.fns.get("Child.c_000") != null);
    try std.testing.expect(heaven.engine.fns.get("Child.c_256") != null);
    try std.testing.expect(heaven.engine.fns.get("Child.c_511") != null);
    try std.testing.expect(heaven.engine.fns.get("P.p_val") != null);

    const call = try heaven.eval("Child.c_511 1");
    defer allocator.free(call);
    try std.testing.expect(std.mem.indexOf(u8, call, "512") != null);
}

test "module v1 — import transitif (parent → child)" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("import \"tests/imports/trans_parent.hvn\" as P");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "import") != null);

    // p_val aliasé sous P.p_val
    try std.testing.expect(heaven.engine.fns.get("P.p_val") != null);
    // c_val aliasé sous Child.c_val (pas P.Child.c_val — flat namespace v1)
    try std.testing.expect(heaven.engine.fns.get("Child.c_val") != null);
    // Les originaux restent accessibles (comportement Q2-C)
    try std.testing.expect(heaven.engine.fns.get("p_val") != null);
    try std.testing.expect(heaven.engine.fns.get("c_val") != null);

    // Appels
    const r2 = try heaven.eval("P.p_val 5");
    defer allocator.free(r2);
    try std.testing.expect(std.mem.indexOf(u8, r2, "15") != null);

    const r3 = try heaven.eval("Child.c_val 7");
    defer allocator.free(r3);
    try std.testing.expect(std.mem.indexOf(u8, r3, "21") != null);
}

test "module v1 — détection de cycle" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("import \"tests/imports/cyc_a.hvn\" as A");
    defer allocator.free(r);
    // Cycle détecté : la string d'erreur doit le mentionner
    try std.testing.expect(std.mem.indexOf(u8, r, "cycle") != null or
        std.mem.indexOf(u8, r, "Cycle") != null);

    // La pile doit être propre après l'erreur
    try std.testing.expectEqual(@as(usize, 0), heaven.loading_modules.items.len);
    // current_module doit être restauré (null)
    try std.testing.expect(heaven.current_module == null);
}

test "module v1 — fichier introuvable donne un message clair" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("import \"tests/nonexistent_xyz.hvn\" as X");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "introuvable") != null);
    try std.testing.expect(heaven.current_module == null);
    try std.testing.expectEqual(@as(usize, 0), heaven.loading_modules.items.len);
}

test "type-dep v0 — ctor_arity propagée dans engine.fns" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const res = try heaven.eval("data Stream a = Cons a (Stream a) | End");
    defer allocator.free(res);

    // Le registre interne
    const info = heaven.type_registry.get("Stream").?;
    try std.testing.expectEqual(@as(u8, 2), info.ctors[0].arity);
    try std.testing.expectEqual(@as(u8, 0), info.ctors[1].arity);

    // La table engine.fns (utilisée par le pattern matcher)
    const cons_def = heaven.engine.fns.get("Cons") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u8, 2), cons_def.ctor_arity);

    const end_def = heaven.engine.fns.get("End") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u8, 0), end_def.ctor_arity);
}

test "module v2a — export ignore commentaires et déduplique les noms" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const r = try heaven.eval(
        "import \"tests/imports/exp_comment_and_dup.hvn\" as Mod",
    );
    defer allocator.free(r);

    try std.testing.expect(heaven.engine.fns.get("Mod.pub_fn") != null);
    try std.testing.expect(heaven.engine.fns.get("Mod.priv_fn") == null);
    try std.testing.expect(heaven.engine.fns.get("priv_fn") != null);
}

test "module v2a — export parent préservé après import imbriqué" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const r = try heaven.eval(
        "import \"tests/imports/trans_parent_export.hvn\" as P",
    );
    defer allocator.free(r);

    // L'export du parent doit rester appliqué après le retour de l'enfant.
    try std.testing.expect(heaven.engine.fns.get("P.parent_public") != null);
    try std.testing.expect(heaven.engine.fns.get("P.parent_secret") == null);

    // Le filtre d'export de l'enfant doit rester indépendant.
    try std.testing.expect(heaven.engine.fns.get("Child.public") != null);
    try std.testing.expect(heaven.engine.fns.get("Child.secret") == null);

    // Les définitions originales restent accessibles sans qualification.
    try std.testing.expect(heaven.engine.fns.get("parent_public") != null);
    try std.testing.expect(heaven.engine.fns.get("parent_secret") != null);
}

test "module v2a — export filtre les alias" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("import \"tests/imports/exp_util.hvn\" as U");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "import") != null);

    // U.public existe (exporté), U.secret n'existe PAS.
    try std.testing.expect(heaven.engine.fns.get("U.public") != null);
    try std.testing.expect(heaven.engine.fns.get("U.secret") == null);

    // Enforcement faible : les noms non-exportés restent accessibles
    // sans qualification (cohérent REPL en namespace plat).
    try std.testing.expect(heaven.engine.fns.get("public") != null);
    try std.testing.expect(heaven.engine.fns.get("secret") != null);

    // Appels
    const r1 = try heaven.eval("U.public 5");
    defer allocator.free(r1);
    try std.testing.expect(std.mem.indexOf(u8, r1, "10") != null);
}

test "module v2a — sans export, tout est aliasé (compat v0.5)" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("import \"tests/imports/exp_noexport.hvn\" as N");
    defer allocator.free(r);

    try std.testing.expect(heaven.engine.fns.get("N.inc2") != null);
    try std.testing.expect(heaven.engine.fns.get("N.dbl2") != null);
}

test "module v2b — import idempotent" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("import \"tests/imports/exp_noexport.hvn\" as N");
    defer allocator.free(r1);
    try std.testing.expect(std.mem.indexOf(u8, r1, "✓ import") != null);

    const r2 = try heaven.eval("import \"tests/imports/exp_noexport.hvn\" as N");
    defer allocator.free(r2);
    try std.testing.expect(std.mem.indexOf(u8, r2, "déjà importé") != null);
}

test "module collision — même fichier importé sous deux alias" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const r1 = try heaven.eval(
        "import \"tests/imports/alias_shared.hvn\" as A",
    );
    defer allocator.free(r1);

    const r2 = try heaven.eval(
        "import \"tests/imports/alias_shared.hvn\" as B",
    );
    defer allocator.free(r2);

    try std.testing.expect(heaven.engine.fns.get("A.shared_value") != null);
    try std.testing.expect(heaven.engine.fns.get("B.shared_value") == null);
    try std.testing.expect(std.mem.indexOf(u8, r2, "déjà importé") != null);
}

test "return annotations — reject inconsistent clause types atomically" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const first = try heaven.eval("zero 0 -> Nat = 0");
    defer allocator.free(first);

    try std.testing.expectError(
        error.InconsistentReturnType,
        heaven.eval("zero n -> Bool = false"),
    );

    const def = heaven.engine.fns.get("zero") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u8, 1), def.num_clauses);
    try std.testing.expect(def.clauses[0].return_type != null);
}

test "return annotations — unannotated clauses remain compatible" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const a = try heaven.eval("f 0 = 0");
    defer allocator.free(a);
    const b = try heaven.eval("f n -> Bool = false");
    defer allocator.free(b);

    const f = heaven.engine.fns.get("f") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u8, 2), f.num_clauses);

    const c = try heaven.eval("g 0 -> Nat = 0");
    defer allocator.free(c);
    const d = try heaven.eval("g n = 0");
    defer allocator.free(d);

    const g = heaven.engine.fns.get("g") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u8, 2), g.num_clauses);
}

test "module collision — deux fonctions homonymes sous le même alias" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const r1 = try heaven.eval(
        "import \"tests/imports/collision_fn_a.hvn\" as M",
    );
    defer allocator.free(r1);

    const r2 = try heaven.eval(
        "import \"tests/imports/collision_fn_b.hvn\" as M",
    );
    defer allocator.free(r2);

    const def = heaven.engine.fns.get("M.f") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u8, 2), def.num_clauses);

    // Le moteur parcourt les clauses dans leur ordre d'enregistrement.
    const call = try heaven.eval("M.f 1");
    defer allocator.free(call);
    try std.testing.expect(std.mem.indexOf(u8, call, "11") != null);
}

test "module collision — constructeurs homonymes entre modules stricts" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const strict_on = try heaven.eval("strict on");
    defer allocator.free(strict_on);

    const r1 = try heaven.eval(
        "import \"tests/imports/strict_ctor_left.hvn\" as A",
    );
    defer allocator.free(r1);

    const r2 = try heaven.eval(
        "import \"tests/imports/strict_ctor_right.hvn\" as B",
    );
    defer allocator.free(r2);

    const strict_off = try heaven.eval("strict off");
    defer allocator.free(strict_off);

    const left = heaven.engine.fns.get("A.Shared") orelse
        return error.TestUnexpectedResult;
    const right = heaven.engine.fns.get("B.Shared") orelse
        return error.TestUnexpectedResult;

    try std.testing.expectEqual(@as(?u8, 1), left.ctor_arity);
    try std.testing.expectEqual(@as(?u8, 0), left.ctor_tag);
    try std.testing.expectEqual(@as(?u8, 2), right.ctor_arity);
    try std.testing.expectEqual(@as(?u8, 1), right.ctor_tag);

    // Le dispatch runtime doit conserver l'arité propre à chaque
    // constructeur qualifié, malgré la collision des noms courts.
    const call_a = try heaven.eval("A.Shared 7");
    defer allocator.free(call_a);
    try std.testing.expect(std.mem.indexOf(u8, call_a, "A.Shared") != null);

    const call_b = try heaven.eval("B.Shared 7 8");
    defer allocator.free(call_b);
    try std.testing.expect(std.mem.indexOf(u8, call_b, "B.Shared") != null);

    // Les arités incorrectes doivent être rejetées par le dispatch qualifié.
    try std.testing.expectError(error.ArityMismatch, heaven.eval("A.Shared 7 8"));
    try std.testing.expectError(error.ArityMismatch, heaven.eval("B.Shared 7"));

    // En mode strict, chaque module possède ses propres métadonnées.
    try std.testing.expectEqual(@as(?u8, 1), heaven.ctor_arities.get("A.Shared"));
    try std.testing.expectEqual(@as(?u8, 2), heaven.ctor_arities.get("B.Shared"));
    try std.testing.expectEqualStrings("Left", heaven.ctor_parents.get("A.Shared").?);
    try std.testing.expectEqualStrings("Right", heaven.ctor_parents.get("B.Shared").?);
    try std.testing.expect(!heaven.ctor_arities.contains("Shared"));
    try std.testing.expect(!heaven.ctor_parents.contains("Shared"));
}

test "module collision — constructeur homonyme sous le même alias" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const strict_on = try heaven.eval("strict on");
    defer allocator.free(strict_on);

    const r1 = try heaven.eval(
        "import \"tests/imports/strict_ctor_same_a.hvn\" as M",
    );
    defer allocator.free(r1);

    const r2 = try heaven.eval(
        "import \"tests/imports/strict_ctor_same_b.hvn\" as M",
    );
    defer allocator.free(r2);

    const strict_off = try heaven.eval("strict off");
    defer allocator.free(strict_off);

    const shared = heaven.engine.fns.get("M.Shared") orelse
        return error.TestUnexpectedResult;

    // Le tag du premier constructeur est conservé, mais son arité
    // est remplacée par celle de la seconde déclaration.
    try std.testing.expectEqual(@as(?u8, 1), shared.ctor_tag);
    try std.testing.expectEqual(@as(?u8, 2), shared.ctor_arity);
    try std.testing.expectEqualStrings(
        "Second",
        heaven.ctor_parents.get("M.Shared").?,
    );
    try std.testing.expect(!heaven.ctor_parents.contains("Shared"));
}

test "module collision — rejet parent incorrect avec constructeur qualifié" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const strict_on = try heaven.eval("strict on");
    defer allocator.free(strict_on);
    const r1 = try heaven.eval("import \"tests/imports/strict_ctor_left.hvn\" as A");
    defer allocator.free(r1);
    const r2 = try heaven.eval("import \"tests/imports/strict_ctor_right.hvn\" as B");
    defer allocator.free(r2);
    const strict_off = try heaven.eval("strict off");
    defer allocator.free(strict_off);

    const sig = try heaven.eval("sig probe_wrong_qualified : Left -> Int");
    defer allocator.free(sig);

    const result = try heaven.eval("probe_wrong_qualified (B.Shared x y) = x");
    defer allocator.free(result);

    try std.testing.expect(!std.mem.startsWith(u8, result, "✓"));
    try std.testing.expect(std.mem.indexOf(u8, result, "appartient à Right") != null);
}

test "module collision — nom court strict sans métadonnée globale" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const strict_on = try heaven.eval("strict on");
    defer allocator.free(strict_on);
    const r1 = try heaven.eval("import \"tests/imports/strict_ctor_left.hvn\" as A");
    defer allocator.free(r1);
    const r2 = try heaven.eval("import \"tests/imports/strict_ctor_right.hvn\" as B");
    defer allocator.free(r2);
    const strict_off = try heaven.eval("strict off");
    defer allocator.free(strict_off);

    try std.testing.expect(!heaven.ctor_arities.contains("Shared"));
    try std.testing.expect(!heaven.ctor_parents.contains("Shared"));

    const sig = try heaven.eval("sig probe_wrong_unqualified : Left -> Int");
    defer allocator.free(sig);

    const result = try heaven.eval("probe_wrong_unqualified (Shared x) = x");
    defer allocator.free(result);

    // Le nom court est caché : il ne doit pas hériter de l'arité de B.Shared.
    try std.testing.expect(
        std.mem.indexOf(u8, result, "attend 2 arg(s)") == null,
    );
}

test "module strict — pattern court valide son arité locale" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const strict_on = try heaven.eval("strict on");
    defer allocator.free(strict_on);

    const result = try heaven.eval(
        "import \"tests/imports/strict_ctor_short_bad_arity.hvn\" as A",
    );
    defer allocator.free(result);

    try std.testing.expect(std.mem.startsWith(u8, result, "✗"));
    try std.testing.expect(
        std.mem.indexOf(u8, result, "attend 1 arg(s), reçu 2") != null,
    );
}

test "module collision — parent qualifié vérifié à arité égale" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const strict_on = try heaven.eval("strict on");
    defer allocator.free(strict_on);
    const r1 = try heaven.eval("import \"tests/imports/strict_ctor_left.hvn\" as A");
    defer allocator.free(r1);
    const r2 = try heaven.eval("import \"tests/imports/strict_ctor_right_same_arity.hvn\" as B");
    defer allocator.free(r2);
    const strict_off = try heaven.eval("strict off");
    defer allocator.free(strict_off);

    const sig = try heaven.eval("sig probe_wrong_parent : Left -> Int");
    defer allocator.free(sig);

    const result = try heaven.eval("probe_wrong_parent (B.Shared x) = x");
    defer allocator.free(result);

    try std.testing.expect(!std.mem.startsWith(u8, result, "✓"));
    try std.testing.expect(std.mem.indexOf(u8, result, "appartient à RightSame") != null);
}

test "type-dep v1a — data Pair a b = Pair a b" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("data Pair a b = Pair a b");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "2 param") != null);

    const info = heaven.type_registry.get("Pair").?;
    try std.testing.expectEqual(@as(usize, 2), info.params.len);
    try std.testing.expectEqualStrings("a", info.params[0].name);
    try std.testing.expect(info.params[0].ty == null);
    try std.testing.expectEqualStrings("b", info.params[1].name);
    try std.testing.expect(info.params[1].ty == null);
    try std.testing.expectEqual(@as(usize, 1), info.ctors.len);
    try std.testing.expectEqual(@as(u8, 2), info.ctors[0].arity);
}

test "type-dep v1a — data Foo (n : Nat) (m : Nat)" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("data Foo (n : Nat) (m : Nat) = MkFoo n m");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "2 param") != null);

    const info = heaven.type_registry.get("Foo").?;
    try std.testing.expectEqual(@as(usize, 2), info.params.len);
    try std.testing.expectEqualStrings("n", info.params[0].name);
    try std.testing.expect(info.params[0].ty != null);
    try std.testing.expectEqualStrings("m", info.params[1].name);
    try std.testing.expect(info.params[1].ty != null);
}

test "type-dep v1a — mix param typé + non typé" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("data Vec2 a (n : Nat) = VNil | VCons a (Vec2 a n)");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "2 param") != null);
    try std.testing.expect(std.mem.indexOf(u8, r, "2 constructor") != null);

    const info = heaven.type_registry.get("Vec2").?;
    try std.testing.expectEqual(@as(usize, 2), info.params.len);
    try std.testing.expectEqualStrings("a", info.params[0].name);
    try std.testing.expect(info.params[0].ty == null);
    try std.testing.expectEqualStrings("n", info.params[1].name);
    try std.testing.expect(info.params[1].ty != null);
}

test "type-dep v1a — param imbriqué (n : Vec a)" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    // Le type du param contient des parenthèses imbriquées.
    const r = try heaven.eval("data Wrap (v : Vector a) = WrapIt v");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "1 param") != null);

    const info = heaven.type_registry.get("Wrap").?;
    try std.testing.expectEqual(@as(usize, 1), info.params.len);
    try std.testing.expectEqualStrings("v", info.params[0].name);
    try std.testing.expect(info.params[0].ty != null);
}

test "type-dep v2e -- subst_v2d non vide sur type parametre" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("data Vec (n : Nat) = Nil | Cons a (Vec n)");
    defer allocator.free(r1);
    const r2 = try heaven.eval("sig v2e_subst : (n : Nat) -> Vec (succ n) -> a");
    defer allocator.free(r2);
    const r = try heaven.eval("v2e_subst _ (Cons x _) = x");
    defer allocator.free(r);

    // Le mecanisme v2d/v2e doit avoir lie evar (ex-_ du ctor_result)
    // avec le sym `n` du domaine : subst count >= 1, expose dans le
    // message. Sans le fix holesToEvars, ce test echoue (subst: 0).
    try std.testing.expect(std.mem.indexOf(u8, r, "subst:") != null);
}

test "type-dep v2e -- pas de subst sur type non parametre" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("data Color = Red | Green | Blue");
    defer allocator.free(r1);
    const r2 = try heaven.eval("sig v2e_color : Color -> Color");
    defer allocator.free(r2);
    const r = try heaven.eval("v2e_color Red = Red");
    defer allocator.free(r);

    // Aucun ctor de Color n'est dans ctor_results : pas de subst.
    try std.testing.expect(std.mem.indexOf(u8, r, "subst:") == null);
    try std.testing.expect(std.mem.startsWith(u8, r, "✓"));
}

test "logic v1 -- fact puis query trouve les faits" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("fact human socrate");
    defer allocator.free(r1);
    try std.testing.expect(std.mem.startsWith(u8, r1, "✓"));

    const r2 = try heaven.eval("fact human platon");
    defer allocator.free(r2);
    try std.testing.expect(std.mem.startsWith(u8, r2, "✓"));

    const r3 = try heaven.eval("query human _");
    defer allocator.free(r3);
    try std.testing.expect(std.mem.indexOf(u8, r3, "2 solution") != null);
}

test "logic v1 -- query sans solution" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("fact human socrate");
    defer allocator.free(r1);

    const r2 = try heaven.eval("query dog _");
    defer allocator.free(r2);
    try std.testing.expect(std.mem.indexOf(u8, r2, "aucune solution") != null);
}

test "evalSExpr — utilise Engine.eval et consomme le fuel d'entree" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const result = try heaven.evalSExpr("(+ 2 3)");
    defer allocator.free(result);

    try std.testing.expect(std.mem.indexOf(u8, result, "5") != null);
    try std.testing.expectEqual(@as(u64, 999_999), heaven.engine.fuel);
}

test "eval — (* 3 6) == 18" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }
    const r = try heaven.eval("(* 3 6)");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "18") != null);
}

test "eval — (* (+ 1 2) 6) == 18" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }
    const r = try heaven.eval("(* (+ 1 2) 6)");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "18") != null);
}

test "eval — beta reduce : ((\\x.x) 42) == 42" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }
    const r = try heaven.eval("((\\x.x) 42)");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "42") != null);
    try std.testing.expect(std.mem.indexOf(u8, r, "\\x") == null);
}

test "eval — beta reduce : (\\x.x) 42 == 42" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }
    const r = try heaven.eval("(\\x.x) 42");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "42") != null);
}

test "eval — beta reduce : (\\x. x + 1) 5 == 6" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }
    const r = try heaven.eval("(\\x. x + 1) 5");
    defer allocator.free(r);
    try std.testing.expect(std.mem.indexOf(u8, r, "6") != null);
}

test "module collision — ctor_results supprimé après redéclaration non paramétrée" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const r1 = try heaven.eval("data Indexed (n : Nat) = Shared Int");
    defer allocator.free(r1);

    const before = heaven.ctor_results.get("Shared") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("Indexed (succ _)", before);

    const r2 = try heaven.eval("data Plain = Shared");
    defer allocator.free(r2);

    try std.testing.expectEqual(@as(u8, 0), heaven.ctor_arities.get("Shared").?);
    try std.testing.expectEqualStrings("Plain", heaven.ctor_parents.get("Shared").?);
    try std.testing.expect(!heaven.ctor_results.contains("Shared"));
}

test "type-dep v2d — ctor_results peuplé (Nil→zero, Cons→succ)" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("data Vec (n : Nat) = Nil | Cons a (Vec n)");
    defer allocator.free(r);

    // Convention v2d : arity 0 → "<TypeName> zero", arity > 0 → "<TypeName> (succ _)".
    const cons = heaven.ctor_results.get("Cons") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("Vec (succ _)", cons);

    const nil = heaven.ctor_results.get("Nil") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("Vec zero", nil);
}

test "type-dep v2d — end-to-end : head (Cons 42 _) évalue 42" {
    // Note : ce test vérifie la non-régression du pipeline complet
    // (data → sig → clause → appel). La substitution v2d elle-même
    // (`n := k`) n'affecte pas le body `x` ici — c'est le pattern
    // matching standard de l'engine qui lie `x := 42`. v2d prépare
    // l'instanciation pour les cas où l'index apparaît dans le body
    // (cf. v2e : `Vec (n + m)`).
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("data Vec (n : Nat) = Nil | Cons a (Vec n)");
    defer allocator.free(r1);
    const r2 = try heaven.eval("sig v2d_e2e : (n : Nat) -> Vec (succ n) -> a");
    defer allocator.free(r2);
    const r3 = try heaven.eval("v2d_e2e _ (Cons x _) = x");
    defer allocator.free(r3);
    try std.testing.expect(std.mem.startsWith(u8, r3, "✓"));

    const r4 = try heaven.eval("v2d_e2e 0 (Cons 42 Nil)");
    // Note : on utilise `0` (Nat concret) au site d'appel, pas `_`,
    // car `_` en position évaluée est parsé comme Tag.hole et
    // déclenche evalMagic. Le pattern `_` (wildcard) matchera `0`.
    defer allocator.free(r4);
    try std.testing.expect(std.mem.indexOf(u8, r4, "42") != null);
}

test "type-dep v2d — head _ (Cons x _) = x accepté, v2d actif" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("data Vec (n : Nat) = Nil | Cons a (Vec n)");
    defer allocator.free(r1);
    const r2 = try heaven.eval("sig v2d_head_uniq : (n : Nat) -> Vec (succ n) -> a");
    defer allocator.free(r2);

    const r3 = try heaven.eval("v2d_head_uniq _ (Cons x _) = x");
    defer allocator.free(r3);
    try std.testing.expect(std.mem.startsWith(u8, r3, "✓"));

    // Le mécanisme v2d a bien vu le ctor `Cons` et accumulé un binding
    // (via unify) : on ne peut pas observer subst_v2d directement (locale),
    // mais on vérifie que ctor_results contient bien ce qu'il faut.
    const cons = heaven.ctor_results.get("Cons") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("Vec (succ _)", cons);

    // Et que la clause a été enregistrée dans engine.fns.
    try std.testing.expect(heaven.engine.fns.get("v2d_head_uniq") != null);
}

test "type-dep v2d — non-régression v2c : head _ Nil rejeté" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("data Vec (n : Nat) = Nil | Cons a (Vec n)");
    defer allocator.free(r1);
    const r2 = try heaven.eval("sig v2d_head_uniq : (n : Nat) -> Vec (succ n) -> a");
    defer allocator.free(r2);

    // v2c rejette avant que v2d n'ait la main : `Nil` (base) vs `Vec (succ n)` (step).
    const r3 = try heaven.eval("v2d_head_uniq _ Nil = 42");
    defer allocator.free(r3);
    try std.testing.expect(std.mem.indexOf(u8, r3, "incompatible") != null);
    // La clause n'a PAS été enregistrée.
    try std.testing.expect(heaven.engine.fns.get("v2d_head_uniq") == null);
}

test "type-dep v2d — type non paramétré : absent de ctor_results" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r = try heaven.eval("data Color = Red | Green | Blue");
    defer allocator.free(r);

    // Pas de convention v2d pour un type sans paramètre : les ctors
    // ne sont pas inscrits dans ctor_results.
    try std.testing.expect(!heaven.ctor_results.contains("Red"));
    try std.testing.expect(!heaven.ctor_results.contains("Green"));
    try std.testing.expect(!heaven.ctor_results.contains("Blue"));
}

test "type-dep v2c — base/step incompatible (Nil vs Vec (succ n))" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const r1 = try heaven.eval("data Vec (n : Nat) = Nil | Cons a (Vec n)");
    defer allocator.free(r1);
    const r2 = try heaven.eval("sig head : (n : Nat) -> Vec (succ n) -> a");
    defer allocator.free(r2);

    // Le domaine 2 est `Vec (succ n)` (step), le pattern `Nil` est base → rejet.
    const r3 = try heaven.eval("head _ Nil = 42");
    defer allocator.free(r3);
    try std.testing.expect(std.mem.indexOf(u8, r3, "incompatible") != null);

    // Le pattern `Cons` est step → compatible avec step.
    const r4 = try heaven.eval("head _ (Cons x _) = x");
    defer allocator.free(r4);
    try std.testing.expect(std.mem.startsWith(u8, r4, "✓"));

    // Pattern ctor face à un domaine non-ctor (v2b).
    const r5 = try heaven.eval("head (Cons x _) _ = x");
    defer allocator.free(r5);
    try std.testing.expect(std.mem.indexOf(u8, r5, "appartient à") != null);
}

test "hole — fresh hole has unique id" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    // Capture l'état initial : Heaven.init() charge les std, dont les
    // patterns `_` créent des holes internes.
    const n0 = heaven.hole_state.next_id;
    const h0 = try heaven.freshHole();
    const h1 = try heaven.freshHole();

    try std.testing.expect(h0 != h1);
    try std.testing.expectEqual(n0 + 2, heaven.hole_state.next_id);
}

test "hole — _ parses to a hole node" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const id = try heaven.parseExpression("_");
    const node = heaven.store.get(id);
    try std.testing.expectEqual(expr.Tag.hole, node.tag);
}

test "hole — refine and describe" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const hole_node_id = try heaven.freshHole();
    const hole_id = heaven.store.get(hole_node_id).payload;

    try heaven.refineHole(hole_id, "42");

    const desc = try heaven.describeHole(hole_id);
    defer allocator.free(desc);

    try std.testing.expect(std.mem.indexOf(u8, desc, "refined to: 42") != null);
}

test "hole — hasUnresolvedHoles" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer {
        heaven.deinit();
    }

    const h = try heaven.freshHole();
    const h_id = heaven.store.get(h).payload;
    const one = try heaven.store.int(1);

    // (+ _ 1) contient un trou non raffiné
    const op = try heaven.store.sym("+");
    const expr_with_hole = try heaven.store.apply(op, &.{ h, one });
    try std.testing.expect(heaven.hasUnresolvedHoles(expr_with_hole));

    // Après raffinement, plus de trou non raffiné
    try heaven.refineHole(h_id, "42");
    try std.testing.expect(!heaven.hasUnresolvedHoles(expr_with_hole));
}

test "toutes les fixtures d'import existent" {
    const fixtures = [_][]const u8{
        "tests/imports/import_test.hvn",
        "tests/imports/exp_util.hvn",
        "tests/imports/exp_noexport.hvn",
        "tests/imports/trans_parent.hvn",
        "tests/imports/trans_child.hvn",
        "tests/imports/cyc_a.hvn",
        "tests/imports/cyc_b.hvn",
        "tests/imports/alias_shared.hvn",
        "tests/imports/collision_fn_a.hvn",
        "tests/imports/collision_fn_b.hvn",
        "tests/imports/strict_ctor_left.hvn",
        "tests/imports/strict_ctor_right.hvn",
        "tests/imports/strict_ctor_short_bad_arity.hvn",
        "tests/imports/strict_ctor_right_same_arity.hvn",
        "tests/imports/strict_ctor_same_a.hvn",
        "tests/imports/strict_ctor_same_b.hvn",
    };
    for (fixtures) |f| {
        std.fs.cwd().access(f, .{}) catch |err| {
            debugPrint("Fixture d'import manquante : {s} ({})\n", .{ f, err });
            return error.TestUnexpectedResult;
        };
    }
}


test "evaluateExpr — conserve le fuel entre deux évaluations" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    heaven.engine.fuel = 1;

    const id = try heaven.parseExpression("(+ 1 2)");

    _ = try heaven.evaluateExpr(id);

    try std.testing.expectEqual(@as(u64, 0), heaven.engine.fuel);

    try std.testing.expectError(
        error.RecursionLimitExceeded,
        heaven.evaluateExpr(id),
    );
}


test "interpForAssert snapshots bind children across forced pool growth" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const store = heaven.store;
    const param_id = try store.sym("y");
    const plus = try store.sym("+");
    const body = try store.apply(plus, &.{ param_id, param_id });
    const lambda = try store.lambda(&.{"y"}, body);
    const one = try store.int(1);
    const value = try store.apply(lambda, &.{one});

    const binding_id = try store.sym("x");
    const binding_sym = store.get(binding_id).payload;
    const bind = try store.bindSymWithBody(binding_sym, value, binding_id);

    // Make the next Store span append relocate pool.items. Evaluating the
    // lambda value substitutes into its application body before the bind
    // interpreter reads the second child.
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const capacity_before = store.pool.capacity;
    var iteration: usize = 0;
    while (iteration < 10_000) : (iteration += 1) {
        const result = try heaven.interpForAssert(bind);
        try std.testing.expectEqual(expr.Tag.lit, store.get(result).tag);
    }

    try std.testing.expect(store.pool.capacity > capacity_before);
}


test "holesToEvars snapshots siblings across forced Store pool growth" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const f_sym = try heaven.store.sym("growth_f");
    const hole_a = try heaven.store.hole(1);
    const hole_b = try heaven.store.hole(2);
    var left = hole_a;
    var level: usize = 0;
    while (level < 16) : (level += 1) {
        left = try heaven.store.apply(f_sym, &.{ left, hole_a });
    }
    const root = try heaven.store.apply(f_sym, &.{ left, hole_b });

    heaven.store.pool.shrinkAndFree(allocator, heaven.store.pool.items.len);
    const old_capacity = heaven.store.pool.capacity;
    const converted = try heaven.holesToEvars(root);

    try std.testing.expect(heaven.store.pool.capacity > old_capacity);
    const converted_node = heaven.store.get(converted);
    try std.testing.expectEqual(expr.Tag.apply, converted_node.tag);
    const children = heaven.store.spanSliceConst(converted_node.span_a);
    try std.testing.expectEqual(@as(usize, 3), children.len);
    try std.testing.expectEqual(expr.Tag.apply, heaven.store.get(children[1]).tag);
    try std.testing.expectEqual(expr.Tag.evar, heaven.store.get(children[2]).tag);
}

test "evalTypeExpr infers a registered single-clause REPL function" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const registered = try heaven.eval("inc x = x + 1");
    defer allocator.free(registered);
    try std.testing.expect(std.mem.startsWith(u8, registered, "✓"));

    const inferred = try heaven.evalTypeExpr("inc");
    defer allocator.free(inferred);
    try std.testing.expectEqualStrings("Int -> Int", inferred);
}

test "evalTypeExpr does not project multi-clause REPL functions" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const first = try heaven.eval("classify x = 1");
    defer allocator.free(first);
    const second = try heaven.eval("classify y = 0");
    defer allocator.free(second);
    try std.testing.expect(std.mem.startsWith(u8, second, "✓"));

    const inferred = try heaven.evalTypeExpr("classify");
    defer allocator.free(inferred);
    try std.testing.expect(std.mem.startsWith(u8, inferred, "type error:"));
}

test "evalTypeExpr infers REPL functions with nine parameters" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const registered = try heaven.eval("many a b c d e f g h i = a + b + c + d + e + f + g + h + i");
    defer allocator.free(registered);
    try std.testing.expect(std.mem.startsWith(u8, registered, "✓"));

    const inferred = try heaven.evalTypeExpr("many");
    defer allocator.free(inferred);
    try std.testing.expectEqualStrings(
        "Int -> Int -> Int -> Int -> Int -> Int -> Int -> Int -> Int -> Int",
        inferred,
    );
}

test "evalTypeExpr infers self-recursive registered functions monomorphically" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const registered = try heaven.eval("sumdown n = n + sumdown (n - 1)");
    defer allocator.free(registered);
    try std.testing.expect(std.mem.startsWith(u8, registered, "✓"));

    const inferred = try heaven.evalTypeExpr("sumdown");
    defer allocator.free(inferred);
    try std.testing.expectEqualStrings("Int -> Int", inferred);
}
