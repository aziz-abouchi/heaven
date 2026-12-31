const std = @import("std");
const _is_freestanding: bool = @import("builtin").target.os.tag == .freestanding;

/// Log toujours actif sur natif, no-op sur freestanding. Le `comptime`
/// est essentiel : sans lui, Zig analyse std.debug.print qui pull-in
/// std.posix/std.Thread — interdits sur wasm32-freestanding. 2026-10-27 (E4).
inline fn debugPrint(comptime fmt: []const u8, args: anytype) void {
    if (comptime _is_freestanding) return;
    if (platform.getenv("HEAVEN_DEBUG") == null) return;
    platform.debug.print(fmt, args);
}

/// Trace conditionnelle (HEAVEN_DEBUG_HTTP=1), no-op freestanding.
inline fn debugTrace(comptime fmt: []const u8, args: anytype) void {
    if (comptime _is_freestanding) return;
    if (platform.getenv("HEAVEN_DEBUG_HTTP") == null) return;
    platform.debug.print(fmt, args);
}


const pattern_mod = @import("pattern");
const Allocator = std.mem.Allocator;
const canon = @import("canon");
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;
const Sym = expr.Sym;
const Tag = expr.Tag;
const platform = @import("platform");
const tls_mod = @import("tls");
const continuation = @import("continuation");
const scheduler_lib = @import("scheduler");

const Span = expr.Span;

/// Sentinelle TCO : retournée par evalMagic quand un self-tail-call
/// est détecté. Remonte naturellement via return jusqu'à evalFunction.
const TCO_BOUNCE: Id = std.math.maxInt(Id);

/// Spine de queue d'un corps de clause : un self-call n'est un tail-call
/// QUE s'il EST le corps, ou s'il est dans une branche de if. Opérandes
/// d'opérateurs, arguments de constructeurs : positions NON-queue.
fn collectTailSpine(store: *const Store, node_id: Id, fn_name: []const u8, out: *[64]Id, out_len: *u8) void {
    if (out_len.* >= 64) return;
    const node = store.get(node_id);
    if (node.tag != .apply) return;
    const op_node = store.get(node.payload);
    if (op_node.tag != .sym) return;
    const op_name = store.interner.resolve(op_node.payload);
    // Self-call direct : tail-call.
    if (std.mem.eql(u8, op_name, fn_name)) {
        out[out_len.*] = node_id;
        out_len.* += 1;
        return;
    }
    // Traversée des formes qui préservent la position de queue.
    // 2026-10-28 (Phase 7) : ajout de let, seq, block. Avant, seul if
    // était géré → `let _ = A in (self-call)` et `(seq A (self-call))`
    // n'étaient pas TCO'd (stack overflow à ~500 iters).
    const args = store.applyArgs(node);
    if (std.mem.eql(u8, op_name, "if") and args.len == 3) {
        // if cond then A else B : A et B en queue, cond non-tail.
        collectTailSpine(store, args[1], fn_name, out, out_len);
        collectTailSpine(store, args[2], fn_name, out, out_len);
        return;
    }
    // NOTE Phase 7b : `let` + self-call N'EST PAS TCO'd malgré la
    // collecte — le handler let crash (SIGSEGV ~500 iters, cause non
    // isolée : markArgDone ou propagation TCO_BOUNCE). Retiré pour
    // ne pas induire en erreur. Contournement : self-call DIRECT en
    // queue (force en arg) ou via `seq`. Dette Phase 7b.
    if (std.mem.eql(u8, op_name, "seq") and args.len == 2) {
        // (seq A B) : B en queue, A non-tail.
        collectTailSpine(store, args[1], fn_name, out, out_len);
        return;
    }
    if (std.mem.eql(u8, op_name, "block") and args.len >= 1) {
        // (block A B ... C) : C en queue.
        collectTailSpine(store, args[args.len - 1], fn_name, out, out_len);
        return;
    }
    // Autres apply : opérandes non-tail, pas de collecte.
}

const log = std.log.scoped(.engine);

pub const Env = expr.Env;

pub const EvalError = error{
    SuspendRequested,
    InvalidCapture,
    PromptNotFound,
    NotSupported,
    TypeError,
    ArityMismatch,
    DivisionByzero,
    StackOverflow,
    OutOfMemory,
    RecursionLimitExceeded,
    ActorIdNotLiteral,
    ActorNotFound,
    ProcessNotFound,
    ProcessDead,
    ProcessIdExhausted,
    UnfilledHole,
    MailboxEmpty,
    InvalidInput,
    HandlerFailed,
    EffectPerformed,
    AssertionFailed,
    UnknownSymbol,
    UnboundVariable,
    ExtensionNotLowered,
    NotALambda,
    CapabilityDenied,
    // AddClause capacity errors (2026-11-13)
    TooManyClauses,
    ArityTooHigh,
    StoreCapacityExceeded,
    InvalidFree,
};

/// Shared bound for source-pattern arity across clauses and REPL call buffers.
pub const MAX_FUNCTION_PATTERN_ARITY: usize = 16;

pub const FunctionClause = struct {
    patterns: [MAX_FUNCTION_PATTERN_ARITY]expr.Id,
    num_patterns: u8,
    guard: ?Id = null,
    body: expr.Id,
    return_type: ?Id = null,
};

const PatternBinding = struct {
    sym: Sym,
    previous: ?Id,
};

fn restorePatternBindings(env: *Env, bindings: []const PatternBinding) void {
    for (bindings) |binding| {
        if (binding.previous) |value| {
            env.put(binding.sym, value) catch unreachable;
        } else {
            env.delete(binding.sym);
        }
    }
}

/// Nature statique d'un champ de constructeur, deduite de son type declare
/// (`data D = C Int String ...`). Sert au MIR, dont les valeurs sont des i64
/// sans type : `int` = scalaire (comparable par cmp_eq), `str` = chaine (a
/// comparer par contenu), `unknown` = tout le reste (ADT, parametre de type...).
pub const FieldKind = enum(u8) { unknown = 0, int = 1, str = 2 };

pub const FunctionDef = struct {
    clauses: [64]FunctionClause,
    num_clauses: u8,
    ctor_arity: ?u8 = null, // null = fonction, sinon constructeur d'arité N
    ctor_tag: ?u8 = null,   // position dans le data (0, 1, 2, ...) — 2026-11-09
    /// Nombre de constructeurs d'arite > 0 du `data` auquel appartient ce constructeur
    /// (0 = inconnu). Le MIR ne filtre `cons`/`pair` (disposition sans tag) que si ce
    /// nombre vaut 1 : sinon un autre constructeur n-aire, lui tagge, serait confondu.
    ctor_data_nary: u8 = 0,
    /// Representation heap sans mot de tag (ex. List.cons).
    ctor_heap_tagless: bool = false,
    /// Nature de chaque champ du constructeur (type declare dans le `data`).
    ctor_field_kinds: [8]FieldKind = [_]FieldKind{.unknown} ** 8,

    pub const AddClauseError = error{
        TooManyClauses,
        ArityTooHigh,
    };

    pub fn addClause(self: *FunctionDef, patterns: []const Id, body: Id, ret_type: ?Id) AddClauseError!void {
        if (self.num_clauses >= 64) return error.TooManyClauses;
        if (patterns.len > MAX_FUNCTION_PATTERN_ARITY) return error.ArityTooHigh;
        var clause = FunctionClause{
            .patterns = undefined,
            .num_patterns = @intCast(patterns.len),
            .body = body,
            .return_type = ret_type,
        };
        @memcpy(clause.patterns[0..clause.num_patterns], patterns);
        self.clauses[self.num_clauses] = clause;
        self.num_clauses += 1;
    }

    /// Guards : pose la garde sur la dernière clause enregistrée.
    /// (Évite de propager un paramètre à travers toute la chaîne
    /// addClause/register/registerClause et leurs appelants.)
    pub fn setLastGuard(self: *FunctionDef, g: ?Id) void {
        if (self.num_clauses == 0) return;
        self.clauses[self.num_clauses - 1].guard = g;
    }
};

pub const FunctionRegistry = struct {
    functions: std.StringHashMapUnmanaged(FunctionDef),
    allocator: Allocator,
    pub fn init(allocator: Allocator) FunctionRegistry {
        return .{ .functions = .{}, .allocator = allocator };
    }
    pub fn deinit(self: *FunctionRegistry) void {
        var it = self.functions.iterator();
        while (it.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
        }
        self.functions.deinit(self.allocator);
    }
    pub fn register(self: *FunctionRegistry, name: []const u8, patterns: []const Id, body: Id) !void {
        if (self.functions.getEntry(name)) |entry| {
            try entry.value_ptr.addClause(patterns, body, null);
        } else {
            const owned = try self.allocator.dupe(u8, name);
            var def = FunctionDef{ .clauses = undefined, .num_clauses = 0 };
            try def.addClause(patterns, body, null);
            try self.functions.put(self.allocator, owned, def);
        }
    }
    pub fn lookup(self: *const FunctionRegistry, name: []const u8) ?*const FunctionDef {
        return self.functions.getPtr(name);
    }
};

pub const HeavenVTable = struct {
    parse: *const fn (*anyopaque, []const u8) EvalError!Id,
    deriveId: *const fn (*anyopaque, []const u8, []const u8) EvalError!Id,
    integrateId: *const fn (*anyopaque, []const u8, []const u8) EvalError!Id,
    solveId: *const fn (*anyopaque, []const u8, []const u8) EvalError!Id,
    expandId: *const fn (*anyopaque, []const u8) EvalError!Id,
    simplify: *const fn (*anyopaque, []const u8) EvalError![]const u8,
    /// Appelé par evalMagic pour `(query name arg1 _ ...)`.
    /// Retourne le nombre de solutions comme Id entier.
    /// Nullable — les tests et le bootstrap peuvent la laisser null.
    kanren_query: ?*const fn (*anyopaque, *Store, []const Id) EvalError!Id = null,
    /// Prolog magic — MVP strict V0 (2026-11-02 soir).
    /// @prolog_fact / @prolog_query. Args A-Z = variables, autres = constantes.
    /// Wildcard `_` NON supporté (isVariable=A-Z strict, prolog.zig:364).
    prolog_fact: ?*const fn (*anyopaque, *Store, []const Id) EvalError!Id = null,
    prolog_query: ?*const fn (*anyopaque, *Store, []const Id) EvalError!Id = null,
};

// Vtable factice pour les tests (ne devrait jamais être appelée)
fn testIntegrate(_: *anyopaque, _: []const u8, _: []const u8) EvalError!Id {
    @panic("testIntegrate called unexpectedly");
}
fn testSolve(_: *anyopaque, _: []const u8, _: []const u8) EvalError!Id {
    @panic("testSolve called unexpectedly");
}
fn testExpand(_: *anyopaque, _: []const u8) EvalError!Id {
    @panic("testExpand called unexpectedly");
}

const testHeavenVTable = HeavenVTable{
    .parse = testParse,
    .deriveId    = testDerive,
    .integrateId = testIntegrate,
    .solveId     = testSolve,
    .expandId    = testExpand,
    .simplify = testSimplify,
};

fn testParse(_: *anyopaque, _: []const u8) EvalError!Id {
    @panic("testParse called unexpectedly");
}
fn testDerive(_: *anyopaque, _: []const u8, _: []const u8) EvalError!Id {
    @panic("testDerive called unexpectedly");
}
fn testSimplify(_: *anyopaque, _: []const u8) EvalError![]const u8 {
    @panic("testSimplify called unexpectedly");
}

pub const IOHandler = *const fn (
    store: *Store,
    label: []const u8,
    arg: ?expr.Id,
) EvalError!?expr.Id;

pub const Process = struct {
    /// File de messages en attente (FIFO). Chaque message est un Id
    /// (expression Core).
    mailbox: std.ArrayListUnmanaged(expr.Id) = .{},
    /// Prefix already consumed from the FIFO. Kept until amortized compaction.
    mailbox_head: usize = 0,
    /// MPST : trace des labels strings emis/recus (pour check offline).
    trace: std.ArrayListUnmanaged(expr.Sym) = .{},
    /// Prototype 2-lite : handler + state attachés au process.
    /// `spawn(fn, init)` les renseigne. `run(pid)` les consomme.
    /// `null` si le process a été créé sans handler.
    handler: ?expr.Id = null,
    state: ?expr.Id = null,
    // O2 : liens bidirectionnels (link(a, b) = b dans a.links + a dans b.links).
    links: std.ArrayListUnmanaged(u32) = .{},
    // O2 : si true, EXIT livré comme messages dans mailbox au lieu de propager.
    trap_exit: bool = false,
    // O2 : false après exit(pid, reason).
    alive: bool = true,
    // O2 : 0=normal, 1=crash.
    crash_reason: u8 = 0,

    pub fn mailboxLen(self: *const Process) usize {
        return self.mailbox.items.len - self.mailbox_head;
    }

    pub fn enqueue(self: *Process, allocator: std.mem.Allocator, message: expr.Id) !void {
        try self.mailbox.append(allocator, message);
    }

    /// Returns the oldest pending message without shifting the remaining FIFO.
    pub fn dequeue(self: *Process) ?expr.Id {
        if (self.mailbox_head == self.mailbox.items.len) return null;

        const message = self.mailbox.items[self.mailbox_head];
        self.mailbox_head += 1;

        if (self.mailbox_head == self.mailbox.items.len) {
            self.mailbox.clearRetainingCapacity();
            self.mailbox_head = 0;
            return message;
        }

        const remaining = self.mailbox.items.len - self.mailbox_head;
        if (self.mailbox_head >= 64 and self.mailbox_head >= remaining) {
            std.mem.copyForwards(
                expr.Id,
                self.mailbox.items[0..remaining],
                self.mailbox.items[self.mailbox_head..],
            );
            self.mailbox.items.len = remaining;
            self.mailbox_head = 0;
        }
        return message;
    }

    /// Restore a message that was dequeued but not processed. Reuse the consumed
    /// prefix slot when available, avoiding allocation on the normal error path.
    /// This preserves FIFO priority over all later messages.
    pub fn requeueFront(self: *Process, allocator: std.mem.Allocator, message: expr.Id) !void {
        if (self.mailbox_head > 0) {
            self.mailbox_head -= 1;
            self.mailbox.items[self.mailbox_head] = message;
            return;
        }
        try self.mailbox.insert(allocator, 0, message);
    }

    pub fn deinit(self: *Process, allocator: std.mem.Allocator) void {
        self.mailbox.deinit(allocator);
        self.mailbox_head = 0;
        self.trace.deinit(allocator);
        self.links.deinit(allocator);
    }
};

fn checkedFollowingProcessId(current: u32) EvalError!u32 {
    return std.math.add(u32, current, 1) catch return error.ProcessIdExhausted;
}

test "Core process identifiers reject wraparound without advancing" {
    try std.testing.expectEqual(@as(u32, 1), try checkedFollowingProcessId(0));
    try std.testing.expectError(
        error.ProcessIdExhausted,
        checkedFollowingProcessId(std.math.maxInt(u32)),
    );
}

test "Core process mailbox cursor preserves FIFO across dequeue and requeue" {
    var process = Process{};
    defer process.deinit(std.testing.allocator);

    for (0..192) |i| {
        try process.enqueue(std.testing.allocator, @intCast(i));
    }
    try std.testing.expectEqual(@as(usize, 192), process.mailboxLen());

    for (0..96) |i| {
        const message = process.dequeue() orelse return error.ExpectedMessage;
        try std.testing.expectEqual(@as(expr.Id, @intCast(i)), message);
    }

    try process.requeueFront(std.testing.allocator, 95);
    try process.requeueFront(std.testing.allocator, 94);
    try std.testing.expectEqual(@as(usize, 98), process.mailboxLen());

    const first = process.dequeue() orelse return error.ExpectedMessage;
    const second = process.dequeue() orelse return error.ExpectedMessage;
    try std.testing.expectEqual(@as(expr.Id, 94), first);
    try std.testing.expectEqual(@as(expr.Id, 95), second);

    for (96..192) |i| {
        const message = process.dequeue() orelse return error.ExpectedMessage;
        try std.testing.expectEqual(@as(expr.Id, @intCast(i)), message);
    }
    try std.testing.expectEqual(@as(usize, 0), process.mailboxLen());
    try std.testing.expect(process.dequeue() == null);
}

pub const ThunkState = struct {
    env: *Env,
    forced: ?Id = null,
};


/// 3a-3b : nature d'une capture en vol qui remonte vers handle_rec.
pub const CaptureKind = enum {
    /// `perform` a capture : le handle_rec doit invoquer son handler.
    perform,
    /// `__handle_rec_k` a capture : le handle_rec doit reboucler avec
    /// un nouvel etat. (Note : `resume` est un mot-cle Zig, on
    /// utilise `resume_from_k`.)
    resume_from_k,
    /// 3a-3b.5 : `yield` a capture : le scheduler doit requeue la
    /// tache avec un nouvel etat.
    yield_task,
    /// 3a-3c : `@throw` a capture : le `@prompt` cible doit
    /// retourner la valeur throwée.
    throw_to_prompt,
};

/// 3a-3b : capture en vol. Remplace l'ancien error.HandleRecYield
/// (supprime en 3a-3b.3) par un signalement non-exceptionnel via
/// SuspendRequested. Un handle_rec
/// dont le prompt matche traite la capture ; un handle_rec etranger
/// propage l'erreur.
pub const PendingCapture = struct {
    kind: CaptureKind,
    /// Id du handler a invoquer (kind = perform uniquement).
    handler: Id = 0,
    /// Valeur produite par perform (kind = perform uniquement).
    value: Id = 0,
    /// Nouvel etat a reprendre (kind = resume uniquement).
    new_state: Id = 0,
    /// Prompt de la frontiere cible.
    prompt: continuation.Prompt,
    /// A3B2D : continuation capturee au moment du suspend.
    /// null = pas encore capture (les 4 sites seront cables en 2d-2..4).
    /// Possede ses frames : doit etre deinit() avant tout ecrasement.
    cont: ?continuation.Continuation = null,
};

/// A3B2D : libere la continuation eventuelle et remet pending_capture a null.
/// A utiliser a la place de `engine.pending_capture = null;` partout.
fn releasePendingCapture(engine: *Engine) void {
    if (engine.pending_capture) |*cap| {
        if (cap.cont) |*c| {
            c.deinit();
            cap.cont = null;
        }
    }
    engine.pending_capture = null;
}

/// 3a-3c : record d'une capture ouverte par `@prompt`. One-shot :
/// invalide apres usage. Le token (u32) est l'index dans
/// engine.captures.
pub const CaptureRecord = struct {
    prompt: continuation.Prompt,
    env: *Env,
};

/// Contexte de handle-rec : boucle body_fn(state) / handler(v, k).
pub const RecCtx = struct {
    body_fn: Id,
    handler: Id,
    state: Id,
    /// 3a-3a : prompt de la frontiere handle_rec (0 = aucun).
    prompt: continuation.Prompt = 0,
};

// HEAVEN:CAPS_V0
pub const CapKind = enum {
    net_sendto, net_recvfrom, net_set_timeout, net_socket_udp, net_socket_tcp,
    net_connect, net_listen, net_accept, net_read, net_write, net_close,
    tls_connect, tls_read, tls_write, tls_close,
    fs_read, egraph_snapshot,
};

fn parseCapKind(s: []const u8) ?CapKind {
    const map = .{
        .{"net:sendto", CapKind.net_sendto},
         .{"net:recvfrom", CapKind.net_recvfrom},
        .{"net:set_timeout", CapKind.net_set_timeout},
        .{"net:socket_udp", CapKind.net_socket_udp},
        .{"net:socket", CapKind.net_socket_tcp},
        .{"net:socket_tcp", CapKind.net_socket_tcp},
        .{"net:connect", CapKind.net_connect},
        .{"net:listen", CapKind.net_listen},
        .{"net:accept", CapKind.net_accept},
        .{"net:read", CapKind.net_read},
        .{"net:write", CapKind.net_write},
        .{"net:close", CapKind.net_close},
        .{"tls:connect", CapKind.tls_connect},
        .{"tls:read", CapKind.tls_read},
        .{"tls:write", CapKind.tls_write},
        .{"tls:close", CapKind.tls_close},
        .{"fs:read", CapKind.fs_read},
        .{"egraph:snapshot", CapKind.egraph_snapshot},
    };
    inline for (map) |e| if (std.mem.eql(u8, s, e[0])) return e[1];
    return null;
}

/// Une ressource vide est globale. Un suffixe '*' exprime un préfixe
/// explicite (ex. src/public/*). Sans '*', le préfixe historique reste admis
/// pour les scopes réseau du type adresse IP couvrant adresse:port.
fn capabilityResourceMatches(granted: []const u8, requested: []const u8) bool {
    if (granted.len == 0) return true;
    if (granted[granted.len - 1] == '*') {
        return std.mem.startsWith(u8, requested, granted[0 .. granted.len - 1]);
    }
    if (std.mem.eql(u8, granted, requested)) return true;
    // Legacy network scopes may authorize an address followed by :port.
    // Do not treat arbitrary path/string prefixes as grants.
    return requested.len > granted.len and
        std.mem.startsWith(u8, requested, granted) and
        requested[granted.len] == ':';
}

fn containsParentPathSegment(path: []const u8) bool {
    var parts = std.mem.tokenizeAny(u8, path, "/\\");
    while (parts.next()) |part| {
        if (std.mem.eql(u8, part, "..")) return true;
    }
    return false;
}

fn capabilityGrantAllows(
    granted_kind: CapKind,
    granted_resource: []const u8,
    requested_kind: CapKind,
    requested_resource: []const u8,
) bool {
    return granted_kind == requested_kind and
        capabilityResourceMatches(granted_resource, requested_resource);
}

fn timeoutSecondsToNs(seconds: i64) !u64 {
    if (seconds < 0) return error.InvalidInput;
    const value: u64 = @intCast(seconds);
    const scale: u64 = 1_000_000_000;
    if (value > std.math.maxInt(u64) / scale) return error.InvalidInput;
    return value * scale;
}

fn checkCap(engine: *Engine, cap_id: u32, kind: CapKind, resource: []const u8) !void {
    if (cap_id == 0) return error.CapabilityDenied;
    const cap = engine.capabilities.get(cap_id) orelse return error.CapabilityDenied;
    if (!capabilityGrantAllows(cap.kind, cap.resource, kind, resource))
        return error.CapabilityDenied;
}

test "TCP socket roles are enforced by the Engine handle table" {
    try std.testing.expect(Engine.tcpRoleMatches(.connected, .connected));
    try std.testing.expect(Engine.tcpRoleMatches(.listener, .listener));
    try std.testing.expect(!Engine.tcpRoleMatches(.listener, .connected));
    try std.testing.expect(!Engine.tcpRoleMatches(.unbound, .listener));
}

test "TCP network magics reject raw OS descriptor values" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const grants = [_]struct { id: u32, kind: CapKind }{
        .{ .id = 1, .kind = .net_accept },
        .{ .id = 2, .kind = .net_read },
        .{ .id = 3, .kind = .net_write },
        .{ .id = 4, .kind = .net_close },
    };
    for (grants) |grant| {
        try engine.capabilities.put(allocator, grant.id, .{
            .kind = grant.kind,
            .resource = try allocator.dupe(u8, ""),
        });
    }

    const cap_accept = try store.int(1);
    const cap_read = try store.int(2);
    const cap_write = try store.int(3);
    const cap_close = try store.int(4);
    const raw_fd = try store.int(777);
    const payload_sym = try store.interner.intern("payload");
    const payload = try store.lit(.{ .str = payload_sym });

    const accept_fn = try store.sym("@net_accept");
    const accept_call = try store.apply(accept_fn, &.{ cap_accept, raw_fd });
    try std.testing.expectError(error.InvalidInput, engine.eval(accept_call));

    const read_fn = try store.sym("@net_read");
    const read_call = try store.apply(read_fn, &.{ cap_read, raw_fd });
    try std.testing.expectError(error.InvalidInput, engine.eval(read_call));

    const write_fn = try store.sym("@net_write");
    const write_call = try store.apply(write_fn, &.{ cap_write, raw_fd, payload });
    try std.testing.expectError(error.InvalidInput, engine.eval(write_call));

    const close_fn = try store.sym("@net_close");
    const close_call = try store.apply(close_fn, &.{ cap_close, raw_fd });
    try std.testing.expectError(error.InvalidInput, engine.eval(close_call));
}

test "TCP socket handles reject unknown, wrong-role, and TLS-attached use" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    try std.testing.expectError(error.InvalidInput, engine.tcpSocketRecord(99, null));

    const resource = try allocator.dupe(u8, "127.0.0.1:8080");
    try engine.tcp_sockets.put(allocator, 7, .{
        .fd = -1,
        .role = .listener,
        .resource = resource,
    });
    try std.testing.expectError(error.InvalidInput, engine.tcpSocketRecord(7, .connected));
    const listener = try engine.tcpSocketRecord(7, .listener);
    try std.testing.expectEqualStrings("127.0.0.1:8080", listener.resource);

    listener.tls_attached = true;
    try std.testing.expectError(error.InvalidInput, engine.tcpSocketRecord(7, null));
    try std.testing.expectError(error.InvalidInput, engine.closeTcpSocket(7));
    listener.tls_attached = false;

    const removed = engine.tcp_sockets.fetchRemove(7).?;
    allocator.free(removed.value.resource);
}

test "capability acquisition refuses ID exhaustion without mutating state" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const env = try Env.create(allocator);
    defer env.unref();

    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();
    engine.next_cap_id = std.math.maxInt(u32);

    const scope_sym = try store.interner.intern("fs:read:/tmp");
    const scope = try store.lit(.{ .str = scope_sym });
    const acquire = try store.sym("cap_acquire");
    const acquire_call = try store.apply(acquire, &.{scope});

    try std.testing.expectError(error.InvalidInput, engine.eval(acquire_call));
    try std.testing.expectEqual(@as(usize, 0), engine.capabilities.count());
    try std.testing.expectEqual(@as(usize, 0), engine.cap_cache.count());
    try std.testing.expectEqual(std.math.maxInt(u32), engine.next_cap_id);
}

test "capability grants reject cross-kind and out-of-scope use" {
    try std.testing.expect(capabilityGrantAllows(.net_read, "", .net_read, ""));
    try std.testing.expect(!capabilityGrantAllows(.net_read, "", .net_write, ""));
    try std.testing.expect(capabilityGrantAllows(.net_listen, "8080", .net_listen, "8080"));
    try std.testing.expect(!capabilityGrantAllows(.net_listen, "8080", .net_listen, "9090"));
}

test "capability resource scopes support explicit prefix wildcard" {
    try std.testing.expect(capabilityResourceMatches("", "anything"));
    try std.testing.expect(capabilityResourceMatches("src/public/*", "src/public/index.html"));
    try std.testing.expect(!capabilityResourceMatches("src/public/*", "src/private/index.html"));
    try std.testing.expect(!capabilityResourceMatches("src/public", "src/publicity/index.html"));
    try std.testing.expect(capabilityResourceMatches("8.8.8.8", "8.8.8.8:53"));
    try std.testing.expect(!capabilityResourceMatches("8.8.8.8", "1.1.1.1:53"));
    try std.testing.expect(containsParentPathSegment("src/vessel/public/../private/secret"));
    try std.testing.expect(containsParentPathSegment("src\\vessel\\public\\..\\private"));
    try std.testing.expect(!containsParentPathSegment("src/vessel/public/index.html"));
    try std.testing.expectEqual(@as(?CapKind, .net_socket_tcp), parseCapKind("net:socket"));
    try std.testing.expectEqual(@as(?CapKind, .net_socket_tcp), parseCapKind("net:socket_tcp"));
    try std.testing.expect(parseCapKind("any") == null);
}

// ═══ Preemption (SIGALRM, 2026-10-26) ═══
var preempt_flag = std.atomic.Value(bool).init(false);
fn sigalrmHandler(_: i32) callconv(.c) void {
    preempt_flag.store(true, .seq_cst);
}
const Timeval = extern struct { sec: i64, usec: i64 };
const Itimerval = extern struct { interval: Timeval, value: Timeval };

/// Octets de pile utilisables par evaluate() avant RecursionLimitExceeded.
/// 0 = garde désactivée. Fixé par main après setrlimit(STACK).
pub var stack_budget: usize = 0;

pub const PreemptMode = enum { both, fuel, timer };

/// Arme la preemption. 2026-10-27 (E4 3.3-pre) : ajout du mode.
///  - .both  : timer (si dispo) + quota fuel (comportement historique)
///  - .fuel  : quota fuel seul (portable : wasm, iOS, Android, WASI)
///  - .timer : timer seul (no-op sur wasm, warning si pas Linux)
/// Le quota fuel est deja checke dans `evaluate` (fuel % 1000 == 0).
fn armPreemption(engine: *Engine, mode: PreemptMode) void {
    if (engine.preempt_armed) return;
    const want_timer = mode == .both or mode == .timer;
    if (want_timer) {
        // 2026-10-27 (E4 Windows) : timer delegue a la couche
        // platform. Linux installe SIGALRM+setitimer, Windows et
        // wasm sont no-op. sigalrmHandler (ci-dessus) pose
        // preempt_flag, ce qui reste dans le scope core.
        platform.armPreemptTimer(&sigalrmHandler);
    }
    engine.preempt_armed = true;
}

fn disarmPreemption(engine: *Engine) void {
    engine.preempt_armed = false;
    engine.last_preempt_ms = 0;
}

inline fn hasClock() bool {
    return @import("builtin").os.tag != .freestanding;
}

const TcpSocketRole = enum { unbound, connected, listener };

const TcpSocketRecord = struct {
    fd: i64,
    role: TcpSocketRole,
    resource: []const u8,
    tls_attached: bool = false,
};

const TlsConnectionRecord = struct {
    conn: tls_mod.TlsConn,
    tcp_handle: u32,
    /// Hostname authenticated by TLS; reused for operation capability checks.
    resource: []const u8,
};

pub const Engine = struct {
    allocator: std.mem.Allocator,
    store: *Store,
    env: *Env,
    fns: std.StringHashMapUnmanaged(FunctionDef) = .{},
    macros: std.AutoHashMapUnmanaged(expr.Sym, struct {
        params_span: expr.Span,
        body: expr.Id,
    }) = .{},
    actors: std.AutoHashMapUnmanaged(u32, struct {
        state: expr.Id,
        handler: expr.Id,
    }) = .{},
    next_actor_id: u32 = 0,
    /// Prototype 1 concurrence (docs/spec/_concurrency.md) :
    /// processes légers = id -> mailbox FIFO. Pas de scheduler,
    /// pas de préemption, pas de distribution. Juste la
    /// communication pure spawn/tell/recv.
    processes: std.AutoHashMapUnmanaged(u32, Process) = .{},
    /// Table des thunks actifs (laziness v0, D12).
    thunks: std.AutoHashMapUnmanaged(Id, ThunkState) = .{},
    next_process_id: u32 = 0,
    green_call_count: u32 = 0,
    green_mode: bool = false,
    last_performed: ?expr.Id = null,
    io_handler: ?IOHandler = null,
    in_handle: bool = false,
    fuel: u64 = 1_000_000,
    /// Total cumulatif du fuel consommé, indépendant du budget restant.
    fuel_spent_total: u64 = 0,
    /// Adresse de pile au premier evaluate() de ce moteur (0 = pas encore fixée).
    stack_base: usize = 0,
    preempt_armed: bool = false,
    /// Fallback coopératif temps : timestamp du dernier SuspendRequested
    /// par le check temps (10ms). Porte sur wasm (pas de SIGALRM).
    last_preempt_ms: i64 = 0,
    /// Safepoint budget. Decremente a chaque appel de evaluate().
    /// A 0 -> error.SuspendRequested (abort cooperatif).
    /// Par defaut = maxInt (jamais suspendu) sauf via evalWithBudget.
    reductions: u64 = std.math.maxInt(u64),
    /// IO streaming (D13) : handles de fichiers ouverts.
    /// TCO : nom de la fonction courante (self-tail-call detection)
    tco_name: ?[]const u8 = null,
    /// TCO : buffer fixe pour args du self-tail-call (max 16)
    tco_args_buf: [MAX_FUNCTION_PATTERN_ARITY]Id = undefined,
    /// TCO : nombre d'args valides dans le buffer
    tco_args_len: u8 = 0,
    tco_spine_buf: [64]Id = undefined,
    tco_spine_len: u8 = 0,
    max_recursion_depth: usize = 1000,
    recursion_depth: usize = 0,
    heaven_ctx: *anyopaque,
    vtable: *const HeavenVTable,
    /// Pile de frames pour continuations delimitees (D8 3a-3).
    capture_stack: continuation.CaptureStack,
    /// HKT-V1a : classes et instances declarees (metadata, 0 dispatch).
    class_names: std.StringHashMapUnmanaged(void) = .{},
    instance_pairs: std.StringHashMapUnmanaged(void) = .{},
    /// D-RAWALLOC : suivi des tampons alloués par `raw_alloc` et non encore libérés par `raw_free`.
    raw_buffers: std.AutoHashMapUnmanaged(usize, usize) = .{},
    /// A-2 (3a-3b pre-vol) : active la capture de frames dans
    /// evaluate. false par defaut : aucun impact, aucune alloc.
    /// true uniquement pendant evalWithBudget (scheduler).
    capturing: bool = false,
    /// Prompt courant, copie dans Frame.prompt a chaque push.
    current_prompt: continuation.Prompt = 0,
    /// 3a-3a : pile des prompts ouverts (handle_rec, futurs bracket/catch).
    /// Distinct de capture_stack : celui-ci ne stocke que des ids de
    /// frontiere, pas des frames capturees.
    prompts: continuation.PromptStack,
    /// Contexte handle-rec (D8 3a-3-b). null = pas de handle-rec en cours.
    rec_ctx: ?*RecCtx = null,
    /// 3a-3b : capture en vol (perform ou resume). Distinct de
    /// reductions==0 (SuspendRequested de budget).
    pending_capture: ?PendingCapture = null,
    /// 3a-3c : table des captures ouvertes par `@prompt`.
    /// Token (Int/u32) -> CaptureRecord. One-shot.
    captures: std.AutoHashMapUnmanaged(u32, CaptureRecord) = .{},
    next_capture_id: u32 = 0,
    capabilities: std.AutoHashMapUnmanaged(u32, struct { kind: CapKind, resource: []const u8 }) = .{},
    /// Reverse cache idempotent : "kind_id:resource" -> cap id.
    /// Evite la croissance illimitee de `capabilities` sur N requetes
    /// HTTP (2026-10-27, fix DebugAllocator panic).
    cap_cache: std.StringHashMapUnmanaged(u32) = .{},
    next_cap_id: u32 = 1,
    active_cap: ?u32 = null,
    /// Handles TCP opaques : aucun descripteur OS n'est exposé à Heaven.
    tcp_sockets: std.AutoHashMapUnmanaged(u32, TcpSocketRecord) = .{},
    next_tcp_handle: u32 = 1,
    /// Connexions TLS possédées par Engine ; chaque TLS conserve son handle TCP.
    tls_connections: std.AutoHashMapUnmanaged(u32, TlsConnectionRecord) = .{},
    next_tls_handle: u32 = 1,
    /// Scheduler cooperatif (D8 3a-3-c).
    scheduler: scheduler_lib.Scheduler,
    next_task_id: u64 = 1,

    fn registerTcpSocket(self: *Engine, fd: i64, role: TcpSocketRole, resource: []const u8) !u32 {
        if (fd < 0) return error.InvalidInput;
        if (self.next_tcp_handle == 0 or self.next_tcp_handle == std.math.maxInt(u32))
            return error.OutOfMemory;
        const owned_resource = try self.allocator.dupe(u8, resource);
        errdefer self.allocator.free(owned_resource);
        const handle = self.next_tcp_handle;
        try self.tcp_sockets.put(self.allocator, handle, .{
            .fd = fd,
            .role = role,
            .resource = owned_resource,
        });
        self.next_tcp_handle += 1;
        return handle;
    }

    fn tcpRoleMatches(actual: TcpSocketRole, expected: TcpSocketRole) bool {
        return actual == expected;
    }

    fn tcpSocketRecord(self: *Engine, handle: u32, expected_role: ?TcpSocketRole) !*TcpSocketRecord {
        const socket = self.tcp_sockets.getPtr(handle) orelse return error.InvalidInput;
        if (expected_role) |role| {
            if (!tcpRoleMatches(socket.role, role)) return error.InvalidInput;
        }
        if (socket.tls_attached) return error.InvalidInput;
        return socket;
    }

    fn tcpSocketFd(self: *Engine, handle: u32, expected_role: ?TcpSocketRole) !i64 {
        return (try self.tcpSocketRecord(handle, expected_role)).fd;
    }

    fn closeTcpSocket(self: *Engine, handle: u32) !void {
        const socket = self.tcp_sockets.getPtr(handle) orelse return error.InvalidInput;
        if (socket.tls_attached) return error.InvalidInput;
        const removed = self.tcp_sockets.fetchRemove(handle).?;
        platform.net.close(removed.value.fd);
        self.allocator.free(removed.value.resource);
    }

    pub fn init(
        allocator: std.mem.Allocator,
        store: *Store,
        env: *Env,
        heaven_ctx: *anyopaque,
        vtable: *const HeavenVTable,
    ) Engine {
        return .{
            .allocator = allocator,
            .store = store,
            .env = env,
            .fns = .{},
            .fuel = 100_000,
            .heaven_ctx = heaven_ctx,
            .vtable = vtable,
            .capture_stack = continuation.CaptureStack.init(allocator),
            .prompts = continuation.PromptStack.init(allocator),
            .scheduler = scheduler_lib.Scheduler.init(allocator),
        };
    }

    pub fn deinit(self: *Engine) void {
        // Une continuation en attente possede ses frames/Env : la liberer
        // avant de detruire les autres structures de l'Engine.
        releasePendingCapture(self);

        // Cleanup thunks (D12)
        var _thunk_it = self.thunks.iterator();
        while (_thunk_it.next()) |entry| {
            // unref() destroys on refcount==0, calling destroy() here too
            // was a double-free (exposed by D-RAWALLOC tracker 15ff9cd).
            entry.value_ptr.env.unref();
        }
        self.thunks.deinit(self.allocator);
        self.captures.deinit(self.allocator);
        // StringHashMapUnmanaged.deinit libère les buckets, PAS les clés.
        // Chaque clé stockée (class name, instance key) doit être libérée
        // avec le même allocateur qui l'a dupée. Cf. _claims_vs_reality.md
        // A4-CLASS-INSTANCE-EVIDENCE.
        {
            var it = self.class_names.iterator();
            while (it.next()) |e| self.allocator.free(e.key_ptr.*);
        }
        {
            var it = self.instance_pairs.iterator();
            while (it.next()) |e| self.allocator.free(e.key_ptr.*);
        }
        self.class_names.deinit(self.allocator);
        self.instance_pairs.deinit(self.allocator);
        {
            var raw_it = self.raw_buffers.iterator();
            while (raw_it.next()) |e| {
                const ptr: [*]u8 = @ptrFromInt(e.key_ptr.*);
                self.allocator.free(ptr[0..e.value_ptr.*]);
            }
            self.raw_buffers.deinit(self.allocator);
        }
        var it = self.fns.iterator();
        while (it.next()) |entry| {
            platform.dbg("[fns.deinit] freeing key='{s}' addr={d}\n", .{ entry.key_ptr.*, @intFromPtr(entry.key_ptr.*.ptr) });
            self.allocator.free(entry.key_ptr.*);
        }

        self.fns.deinit(self.allocator);
        self.macros.deinit(self.allocator);
        self.actors.deinit(self.allocator);
        {
            var proc_it = self.processes.iterator();
            while (proc_it.next()) |entry| entry.value_ptr.deinit(self.allocator);
        }
        self.processes.deinit(self.allocator);
        self.capture_stack.deinit();
        self.prompts.deinit();
        self.scheduler.deinit();
    
        // TLS ne ferme pas le fd sous-jacent : libérer d'abord SSL,
        // puis tous les sockets TCP encore possédés par Engine.
        {
            var tls_it = self.tls_connections.iterator();
            while (tls_it.next()) |entry| {
                tls_mod.close(&entry.value_ptr.conn);
                self.allocator.free(entry.value_ptr.resource);
            }
            self.tls_connections.deinit(self.allocator);
        }
        {
            var tcp_it = self.tcp_sockets.iterator();
            while (tcp_it.next()) |entry| {
                platform.net.close(entry.value_ptr.fd);
                self.allocator.free(entry.value_ptr.resource);
            }
            self.tcp_sockets.deinit(self.allocator);
        }

        // Free capabilities et cap_cache (2026-10-27)
        var cap_it = self.capabilities.iterator();
        while (cap_it.next()) |entry| {
            self.allocator.free(entry.value_ptr.resource);
        }
        self.capabilities.deinit(self.allocator);
        var cache_it = self.cap_cache.keyIterator();
        while (cache_it.next()) |k| {
            self.allocator.free(k.*);
        }
        self.cap_cache.deinit(self.allocator);
}

    // Contexte factice pour les tests (ne sera jamais utilisé)
    var test_ctx_dummy: u8 = 0;

    // Fonction d'initialisation pour les tests
    pub fn initTest(allocator: std.mem.Allocator, store: *Store, env: *Env) Engine {
        return init(allocator, store, env, @ptrCast(&test_ctx_dummy), &testHeavenVTable);
    }

    /// Formate une vue bornée des conteneurs Engine.Process et du Store.
    /// process_mem est une estimation de capacité, pas un RSS de l'hôte.
    /// Le helper n'alloue pas et ne modifie pas le Store.
    pub fn formatRuntimeStats(self: *Engine, out: []u8) EvalError![]const u8 {
        const process_count = self.processes.count();
        var total_bytes: usize = 0;
        var it = self.processes.valueIterator();
        while (it.next()) |process| {
            total_bytes +|= @sizeOf(Process);
            total_bytes +|= process.mailbox.capacity *| @sizeOf(expr.Id);
            total_bytes +|= process.trace.capacity *| @sizeOf(expr.Sym);
            total_bytes +|= process.links.capacity *| @sizeOf(u32);
        }
        const store_stats = self.store.stats();
        return std.fmt.bufPrint(
            out,
            "{{\"mem_kb\": {d}, \"processes\": {d}, \"process_mem\": {d}, " ++
                "\"store_nodes\": {d}, \"store_nodes_capacity\": {d}, " ++
                "\"store_literals\": {d}, \"store_literals_capacity\": {d}, " ++
                "\"store_pool\": {d}, \"store_pool_capacity\": {d}, " ++
                "\"store_symbols\": {d}, \"store_symbols_capacity\": {d}, " ++
                "\"store_interner_map\": {d}, \"store_interner_map_capacity\": {d}, " ++
                "\"store_used_buffer_bytes\": {d}, \"store_reserved_buffer_bytes\": {d}, " ++
                "\"store_interned_string_bytes\": {d}}}",
            .{
                total_bytes / 1024, process_count, total_bytes,
                store_stats.nodes_len, store_stats.nodes_capacity,
                store_stats.lits_len, store_stats.lits_capacity,
                store_stats.pool_len, store_stats.pool_capacity,
                store_stats.symbols_len, store_stats.symbols_capacity,
                store_stats.interner_map_len, store_stats.interner_map_capacity,
                store_stats.used_buffer_bytes, store_stats.reserved_buffer_bytes,
                store_stats.interned_string_bytes,
            },
        ) catch error.StoreCapacityExceeded;
    }

    pub fn eval(self: *Engine, id: Id) EvalError!Id {
        const store = self.store;
        const env = self.env;
        if (self.fuel == 0) return error.RecursionLimitExceeded;
        self.fuel -= 1;
        self.fuel_spent_total +|= 1;
        if (self.fuel % 1000 == 0 and self.preempt_armed) {
            if (preempt_flag.swap(false, .seq_cst)) return error.SuspendRequested;
            if (comptime hasClock()) {
                const now = std.time.milliTimestamp();
                if (now - self.last_preempt_ms >= 10) {
                    self.last_preempt_ms = now;
                    return error.SuspendRequested;
                }
            }
        }
        return evaluate(store, env, self, id, 0);
    }

    pub const EvalOutcome = union(enum) {
        done: Id,
        /// Budget epuise a un safepoint. Pas de reprise automatique
        /// (3a-3 minimal). Le caller peut relancer avec un budget
        /// plus grand, ou abandonner.
        suspended,
    };

    /// Evalue avec un budget de reductions. Si le budget est epuise,
    /// retourne `suspended` au lieu d'une erreur. Le fuel top-level
    /// n'est pas touche.
    /// Evalue avec un budget de reductions. Si le budget est epuise,
    /// retourne `suspended` au lieu d'une erreur. Le fuel top-level
    /// et les reductions sont restaures : cet appel n'affecte pas
    /// l'etat global du moteur.
    pub fn evalWithBudget(self: *Engine, id: Id, budget: u64) EvalError!EvalOutcome {
        const saved_reductions = self.reductions;
        const saved_fuel = self.fuel;
        defer {
            self.reductions = saved_reductions;
            self.fuel = saved_fuel;
        }
        self.reductions = budget;
        const result_id = self.eval(id) catch |e| switch (e) {
            error.SuspendRequested => return .suspended,
            else => return e,
        };
        return .{ .done = result_id };
    }

    /// B (2026-10-02) : premier consommateur du safepoint.
    /// Relance l'evaluation avec un budget croissant jusqu'a
    /// completion ou epuisement du budget maximal. Modele
    /// redemarrable : chaque tentative repart du debut (pas de
    /// reprise exacte). Valide uniquement pour du calcul pur.
    ///
    /// Retourne l'Id du resultat, ou null si le budget maximal
    /// est atteint sans terminer.
    pub fn evalWithRetry(
        self: *Engine,
        id: Id,
        initial_budget: u64,
        max_budget: u64,
    ) EvalError!?Id {
        // Cas trivial : si max_budget == 0, on ne peut rien faire.
        if (max_budget == 0) return null;
        var budget = initial_budget;
        var attempt: u32 = 0;
        while (attempt < 64) : (attempt += 1) {
            const outcome = try self.evalWithBudget(id, budget);
            switch (outcome) {
                .done => |result_id| return result_id,
                .suspended => {
                    if (budget >= max_budget) return null;
                    // Growth strict : evite la boucle infinie quand
                    // budget == 0 (0 * 2 == 0). On ajoute 1 pour
                    // garantir une progression.
                    const next = @max(budget * 2, budget + 1);
                    budget = @min(next, max_budget);
                },
            }
        }
        return null;
    }

    /// Pattern matching recursif : gere les patterns imbriques a
    /// profondeur >= 2 en liant les variables dans `new_env`.
    /// Retourne true si `pp` matche `aa`. Les variables liees sont
    /// trackees avec leur binding precedent pour restaurer l'environnement.
    fn matchPatternDeep(
        self: *Engine,
        store: *Store,
        pp: Id,
        aa: Id,
        new_env: *Env,
        bindings: *std.ArrayList(PatternBinding),
    ) EvalError!bool {
        const pp_node = store.get(pp);

        // Wildcards
        if (pp_node.tag == .hole or pp_node.tag == .evar) return true;

        // Symboles : ctor (0-arity) ou variable
        if (pp_node.tag == .sym) {
            const pp_name = store.interner.resolve(pp_node.payload);
            if (self.fns.get(pp_name)) |pfn| {
                if (pfn.ctor_arity) |arity| {
                    const aa_node = store.get(aa);
                    if (arity == 0) {
                        return aa_node.tag == .sym and
                            symMatchesPattern(store, aa_node.payload, pp_node.payload);
                    }
                    return false;
                }
            }
            // Variable : si déjà liée dans ce motif, exiger l'égalité structurelle
            for (bindings.items) |binding| {
                if (binding.sym == pp_node.payload) {
                    if (new_env.get(pp_node.payload)) |prev_val| {
                        return pattern_mod.exprStructuralEq(store, prev_val, aa);
                    }
                    return false;
                }
            }
            // Première occurrence dans ce motif : mémoriser le binding hérité.
            try bindings.append(self.allocator, .{
                .sym = pp_node.payload,
                .previous = new_env.get(pp_node.payload),
            });
            try new_env.put(pp_node.payload, aa);
            return true;
        }

        // Litteraux
        if (pp_node.tag == .lit) {
            const aa_node = store.get(aa);
            if (aa_node.tag != .lit) return false;
            return store.lits.items[pp_node.aux].eql(store.lits.items[aa_node.aux]);
        }

        // Application : recurse sur les args (la tete est un ctor)
        if (pp_node.tag == .apply) {
            const aa_node = store.get(aa);
            if (aa_node.tag != .apply) return false;
            const p_args = store.spanSliceConst(pp_node.span_a);
            const a_args = store.spanSliceConst(aa_node.span_a);
            if (p_args.len != a_args.len) return false;
            for (p_args, a_args, 0..) |sub_pp, sub_aa, arg_idx| {
                if (arg_idx == 0) {
                    if (!patternArgMatches(store, sub_pp, sub_aa)) return false;
                    continue;
                }
                if (!try self.matchPatternDeep(store, sub_pp, sub_aa, new_env, bindings))
                    return false;
            }
            return true;
        }

        // Par defaut : egalite structurelle
        return pattern_mod.exprStructuralEq(store, pp, aa);
    }

    pub fn evalFunction(self: *Engine, caller_env: *Env, name: []const u8, args: []const Id) EvalError!Id {
        const store = self.store;
        const fn_def = self.fns.get(name) orelse return error.UnknownSymbol;
        if (fn_def.num_clauses == 0) return error.UnknownSymbol;

        // Snapshot args AVANT toute évaluation récursive.
        const args_snap = try self.store.snapshotArgs(self.allocator, args);
        defer self.allocator.free(args_snap);

        // Buffer fixe pour current_args (max 16)
        var current_args_buf: [MAX_FUNCTION_PATTERN_ARITY]Id = undefined;
        if (args_snap.len > MAX_FUNCTION_PATTERN_ARITY) return error.ArityMismatch;
        const current_args_len = args_snap.len;
        for (args_snap[0..current_args_len], 0..) |a_, i_| {
            markArgDone(self, i_);
            current_args_buf[i_] = try evaluate(store, caller_env, self, a_, 0);
        }

        // ─── TCO : sauvegarder / restaurer le contexte ───
        const old_tco_name = self.tco_name;
        const old_tco_buf = self.tco_args_buf;
        const old_tco_len = self.tco_args_len;
        const old_tco_spine_buf = self.tco_spine_buf;
        const old_tco_spine_len = self.tco_spine_len;
        self.tco_name = name;
        self.tco_args_len = 0;
        self.tco_spine_len = 0;
        defer {
            self.tco_name = old_tco_name;
            self.tco_args_buf = old_tco_buf;
            self.tco_args_len = old_tco_len;
            self.tco_spine_buf = old_tco_spine_buf;
            self.tco_spine_len = old_tco_spine_len;
        }

        var new_env = try Env.create(self.allocator);
        defer new_env.unref();

        // Réserver les bindings hérités et une marge proportionnelle à
        // l'arité réelle de cet appel. Le plafond de 16 reste contrôlé plus
        // haut ; éviter de réserver systématiquement 16 entrées pour les
        // fonctions à faible arité. Les motifs destructurants peuvent encore
        // nécessiter une croissance supplémentaire pendant le matching.
        try new_env.bindings.ensureTotalCapacity(
            self.allocator,
            caller_env.bindings.count() + @as(u32, @intCast(current_args_len)),
        );

        // Copier caller_env UNE SEULE FOIS avant la boucle TCO
        {
            var it = caller_env.bindings.iterator();
            while (it.next()) |entry| {
                try new_env.put(entry.key_ptr.*, entry.value_ptr.*);
            }
        }

        // Cache local : le spine d'une clause reste invariant entre rebonds.
        var cached_spine_clause: ?usize = null;

        tco_loop: while (true) {
            // Fuel + preempt check : le TCO ne passe pas par evaluate()
            // a chaque iteration, donc on decremente ici aussi.
            if (self.fuel == 0) return error.RecursionLimitExceeded;
            self.fuel -= 1;
            self.fuel_spent_total +|= 1;
            if (self.fuel % 1000 == 0 and self.preempt_armed) {
                if (preempt_flag.swap(false, .seq_cst)) return error.SuspendRequested;
                if (comptime hasClock()) {
                    const now = std.time.milliTimestamp();
                    if (now - self.last_preempt_ms >= 10) {
                        self.last_preempt_ms = now;
                        return error.SuspendRequested;
                    }
                }
            }
            self.tco_args_len = 0;

            for (fn_def.clauses[0..fn_def.num_clauses], 0..) |clause, clause_idx| {
                if (current_args_len != clause.num_patterns) continue;

                // Les buffers restent locaux à chaque tentative de clause.
                var bindings: std.ArrayList(PatternBinding) = .empty;
                defer bindings.deinit(self.allocator);
                var fast_bindings: [MAX_FUNCTION_PATTERN_ARITY]PatternBinding = undefined;
                var bindings_items: []const PatternBinding = &.{};

                // Fast path TCO : uniquement des variables simples et distinctes.
                var simple_vars = clause.num_patterns > 0;
                var seen_syms: [MAX_FUNCTION_PATTERN_ARITY]Sym = undefined;

                if (simple_vars) {
                    for (clause.patterns[0..clause.num_patterns], 0..) |p, i| {
                        const pn = store.get(p);
                        if (pn.tag != .sym) {
                            simple_vars = false;
                            break;
                        }

                        const sym = pn.payload;
                        for (seen_syms[0..i]) |previous_sym| {
                            if (previous_sym == sym) {
                                simple_vars = false;
                                break;
                            }
                        }
                        if (!simple_vars) break;

                        // Les constructeurs, y compris d'arité zéro,
                        // restent traités par le matcher générique.
                        if (self.fns.get(store.interner.resolve(sym))) |pfn| {
                            if (pfn.ctor_arity != null) {
                                simple_vars = false;
                                break;
                            }
                        }

                        seen_syms[i] = sym;
                    }
                }

                var matched = true;
                if (simple_vars) {
                    for (clause.patterns[0..clause.num_patterns], 0..) |p, i| {
                        const sym = store.get(p).payload;
                        fast_bindings[i] = .{
                            .sym = sym,
                            .previous = new_env.get(sym),
                        };
                        try new_env.put(sym, current_args_buf[i]);
                    }
                    bindings_items = fast_bindings[0..clause.num_patterns];
                } else {
                    for (clause.patterns[0..clause.num_patterns], 0..) |p, i| {
                        const arg_val = current_args_buf[i];
                        if (!try self.matchPatternDeep(store, p, arg_val, new_env, &bindings)) {
                            matched = false;
                            break;
                        }
                    }
                    bindings_items = bindings.items;
                }

                if (matched) {
                    // ─── Guard : clause gardée (f p | cond = body) ───
                    // Évaluée dans new_env (captures visibles). != true →
                    // même nettoyage que non-match, clause suivante.
                    if (clause.guard) |g| {
                        const gv = try evaluate(store, new_env, self, g, 0);
                        const gn = store.get(gv);
                        var guard_ok = false;
                        if (gn.tag == .lit) {
                            switch (store.lits.items[gn.aux]) {
                                .boolean => |b| guard_ok = b,
                                else => {},
                            }
                        }
                        if (!guard_ok) {
                            restorePatternBindings(new_env, bindings_items);
                            continue;
                        }
                    }
                    // Recalculer le spine uniquement si la clause sélectionnée change.
                    if (cached_spine_clause == null or cached_spine_clause.? != clause_idx) {
                        self.tco_spine_len = 0;
                        collectTailSpine(store, clause.body, name, &self.tco_spine_buf, &self.tco_spine_len);
                        cached_spine_clause = clause_idx;
                    }

                    const result = try evaluate(store, new_env, self, clause.body, 0);

                    // ─── TCO : self-tail-call détecté → boucler ───
                    if (self.tco_args_len > 0) {
                        // Nettoyer les bindings de cette clause avant de reboucler
                        restorePatternBindings(new_env, bindings_items);
                        @memcpy(current_args_buf[0..self.tco_args_len], self.tco_args_buf[0..self.tco_args_len]);
                        continue :tco_loop;
                    }

                    // ─── Capture : substituer les params dans le resultat ───
                    // Si le body retourne une lambda (ou apply qui contient
                    // une lambda), les params sont dans new_env. Ce dernier
                    // sera detruit par `defer new_env.unref()` a la sortie
                    // de evalFunction -> la lambda retournee aurait des
                    // variables libres non liees.
                    //
                    // Fix : substituer les params (bound_syms) par leurs
                    // valeurs (new_env.get) dans le resultat avant de le
                    // retourner. Meme technique que la beta-reduction
                    // ligne 843.
                    var final_result = result;
                    if (bindings_items.len > 0) {
                        const rnode = store.get(result);
                        if (rnode.tag == .lambda or rnode.tag == .apply) {
                            for (bindings_items) |binding| {
                                if (new_env.get(binding.sym)) |val| {
                                    final_result = try store.substSym(final_result, binding.sym, val);
                                }
                            }
                        }
                    }
                    return final_result;
                }
                // Clause non matchée : nettoyer les bindings ajoutés pendant le matching
                restorePatternBindings(new_env, bindings_items);
            }

            // ─── Currying partiel ───
            var min_patterns: usize = 32;
            for (fn_def.clauses[0..fn_def.num_clauses]) |clause| {
                if (clause.num_patterns < min_patterns) {
                    min_patterns = clause.num_patterns;
                }
            }
            platform.dbg(
                "[call] name='{s}' args={d} clauses={d} min_patterns={d}\n",
                .{ name, current_args_len, fn_def.num_clauses, min_patterns },
            );
            if (current_args_len < min_patterns and min_patterns != 32) {
                const missing = min_patterns - current_args_len;
                const new_params = try self.allocator.alloc([]const u8, missing);
                defer {
                    for (new_params) |p| self.allocator.free(p);
                    self.allocator.free(new_params);
                }
                for (0..missing) |i| {
                    new_params[i] = try std.fmt.allocPrint(self.allocator, "__curry_{d}", .{i});
                }
                const call_args = try self.allocator.alloc(Id, min_patterns);
                defer self.allocator.free(call_args);
                @memcpy(call_args[0..current_args_len], current_args_buf[0..current_args_len]);
                for (0..missing) |i| {
                    call_args[current_args_len + i] = try store.sym(new_params[i]);
                }
                const name_sym = try store.sym(name);
                const body = try store.apply(name_sym, call_args);
                return try store.lambda(new_params, body);
            }

            // ─── Fallback : clause 0-pattern (f = λx.body) ───
            // Si aucune clause ne matche par arité, mais qu'une clause a
            // 0 pattern, on évalue son corps puis on applique les args au
            // résultat. Ex : `f = λx. x ; f 42` → (λx.x) 42 → 42.
            for (fn_def.clauses[0..fn_def.num_clauses]) |clause| {
                if (clause.num_patterns != 0) continue;
                if (clause.guard != null) continue;
                const body_val = try evaluate(store, caller_env, self, clause.body, 0);
                if (current_args_len == 0) return body_val;
                const bv_node = store.get(body_val);
                if (bv_node.tag != .lambda) continue;
                const applied = try store.apply(body_val, current_args_buf[0..current_args_len]);
                return try evaluate(store, caller_env, self, applied, 0);
            }

            return error.ArityMismatch;
        }
    }
};

/// Remplace chaque variable libre de `id` liee dans `env` par sa valeur.
/// `bound` = variables liees par les binders traverses (lambda, bind, letrec).
/// Ne touche ni aux noms de fonctions globales (`engine.fns`) ni au placeholder
/// de `letrec` (la recursion locale reste resolue a l'appel).
fn closeFree(store: *Store, env: *Env, engine: *Engine, id: Id, bound: *std.ArrayListUnmanaged(Sym)) EvalError!Id {
    const node = store.get(id);
    switch (node.tag) {
        .sym => {
            const s = node.payload;
            for (bound.items) |b| {
                if (b == s) return id;
            }
            const v = env.get(s) orelse return id;
            if (v == id) return id;
            if (engine.fns.get(store.interner.resolve(s)) != null) return id;
            const vn = store.get(v);
            if (vn.tag == .sym and std.mem.eql(u8, store.interner.resolve(vn.payload), "__letrec_placeholder__")) return id;
            return v;
        },
        .lit => return id,
        .apply => {
            const old_args = try store.copyPoolSlice(store.spanSliceConst(node.span_a));
            defer store.allocator.free(old_args);
            const new_func = try closeFree(store, env, engine, node.payload, bound);
            var changed = new_func != node.payload;
            const new_args = try store.allocator.alloc(Id, old_args.len);
            defer store.allocator.free(new_args);
            for (old_args, 0..) |child, i| {
                new_args[i] = try closeFree(store, env, engine, child, bound);
                if (new_args[i] != child) changed = true;
            }
            if (!changed) return id;
            return try store.addNode(.{
                .tag = .apply,
                .payload = new_func,
                .aux = node.aux,
                .span_a = try store.pushSpan(new_args),
                .span_b = node.span_b,
            });
        },
        .lambda, .bind, .letrec, .relation => {
            const old_kids = try store.copyPoolSlice(store.spanSliceConst(node.span_a));
            defer store.allocator.free(old_kids);
            // Premier enfant sous la portée du binder : lambda/letrec -> 0, bind -> 1.
            const binds_from: usize = switch (node.tag) {
                .lambda, .letrec => 0,
                .bind => 1,
                else => old_kids.len,
            };
            const new_kids = try store.allocator.alloc(Id, old_kids.len);
            defer store.allocator.free(new_kids);
            var changed = false;
            for (old_kids, 0..) |child, i| {
                const pushed = i >= binds_from;
                if (pushed) try bound.append(engine.allocator, node.payload);
                const r = closeFree(store, env, engine, child, bound);
                if (pushed) _ = bound.pop();
                new_kids[i] = try r;
                if (new_kids[i] != child) changed = true;
            }
            if (!changed) return id;
            return try store.addNode(.{
                .tag = node.tag,
                .payload = node.payload,
                .aux = node.aux,
                .span_a = try store.pushSpan(new_kids),
                .span_b = node.span_b,
            });
        },
        else => return id,
    }
}

/// Évaluateur à 6 branches (primitives fondamentales uniquement).
pub fn evaluate(store: *Store, env: *Env, engine: *Engine, id: Id, depth: u32) EvalError!Id {
    // Safepoint (3a-3) : budget de reductions. A 0 -> suspend.
    // Le `try` des 56 sites recursifs propage automatiquement.
    if (engine.reductions == 0) return error.SuspendRequested;
    engine.reductions -= 1;

    // A3B2_MOVE_PUSH : hook deplace apres store.get(id).

    if (platform.target.is_debug and id == 0xAAAAAAAA) {
        @panic("poison Id at evaluate entry");
    }

    if (depth > 1000) return error.RecursionLimitExceeded;
    // Garde de pile : `depth` repart à 0 à chaque evalFunction, donc il ne voit
    // pas la récursion de fonctions. On mesure l'adresse de pile réelle (valable
    // en Debug comme en Release) et on échoue proprement avant le SIGSEGV.
    if (stack_budget != 0) {
        const here = @frameAddress();
        if (engine.stack_base == 0) engine.stack_base = here;
        if (engine.stack_base > here and engine.stack_base - here > stack_budget)
            return error.RecursionLimitExceeded;
    }
    const node = store.get(id);

    // A3B2_MOVE_PUSH : push apres store.get(id) pour inclure kind.
    const capture_on = engine.capturing;
    if (capture_on) {
        // A3B2B : mapper node.tag -> FrameKind
        const fk: continuation.FrameKind = switch (node.tag) {
            .lit, .sym => .lit_sym,
            .apply => .apply_op,
            .lambda => .lambda_body,
            .bind => .bind_body,
            else => .other,
        };
        // A3B2C : args_left = nombre brut de sous-expressions pour .apply.
        // Affinage (soustraction de op_id) prevu en 2c-3.
        const args_left: u32 = if (node.tag == .apply)
            @intCast(node.span_a.slice(store.pool.items).len)
        else
            0;
        try engine.capture_stack.push(.{
            .prompt = engine.current_prompt,
            .position = depth,
            .env = env,
            .id = @as(u64, id),
            .kind = fk,
            .args_left = args_left,
        });
    }
    defer if (capture_on) {
        // A3B2E : la Frame relache sa ref sur l'Env.
        if (engine.capture_stack.pop()) |frame| {
            frame.env.unref();
        }
    };

    return switch (node.tag) {
        .lit => id,
        .thunk => id,  // thunk non force = valeur (D12)
        .sym => {
            const name = store.interner.resolve(node.payload);
            if (isFrontendExtension(name)) return error.ExtensionNotLowered;
            // @exiting en position nue : lecture du flag global.
            // Le parser reduit `(@exiting)` a une simple sym, donc le
            // dispatch 0-arg doit se faire ici, avant isMagicSymbol.
            // La forme apply `(@exiting 1)` reste traitee plus bas
            // (dispatch par chaine op, args_snap.len == 1).
            // 2026-10-27 (E4). Voir src/core/exiting.zig.
            if (std.mem.eql(u8, name, "@exiting")) {
                const exiting_mod = @import("exiting");
                return try store.lit(.{ .boolean = exiting_mod.exiting.load(.acquire) });
            }
            // @arm_preempt nu (zero-arg) : compat historique, mode .both.
            // Le parser reduit (@arm_preempt) a une sym, donc le dispatch
            // apply ne passe pas. Meme pattern que @exiting. 2026-10-27 (E4).
            if (std.mem.eql(u8, name, "@arm_preempt")) {
                armPreemption(engine, .both);
                return try store.unitLit();
            }
            // Le parseur réduit (@store_stats) à un symbole nu.
            // Il faut donc le dispatcher explicitement à zéro argument.
            if (std.mem.eql(u8, name, "@store_stats")) {
                return try evalMagic(store, env, engine, name, &.{}, depth);
            }
            if (isMagicSymbol(name)) return id;
            if (env.get(node.payload)) |bound| {
                //platform.dbg("[DEBUG eval] sym '{s}' trouvé dans env, valeur={d}\n", .{ name, bound });
                return bound;
            }
            if (name.len > 0 and name[0] >= 'A' and name[0] <= 'Z') return id;
            // Fix C3 : un ctor déclaré (data / bootstrap) est une valeur
            // légitime quelle que soit la casse. nil/cons/some/ok/...
            // minuscules étaient rejetés ici (seuls zero/succ/quote
            // étaient whitelistés, et les majuscules par heuristique).
            if (engine.fns.get(name)) |fd| {
                if (fd.ctor_arity != null) return id;
            }
            // Ordre supérieur : un symbole désignant une FONCTION USER
            // s'évalue en lui-même (valeur). Le binding de pattern le
            // stocke tel quel, et l'appel (f x) le résout via ENV-BOUND
            // Cas 1 (symbole lié à un symbole de fonction). Sans ceci,
            // evaluate(isBig) = UnboundVariable -- TCO/evalFunction
            // évaluant leurs args tuaient tout appel ordre supérieur
            // (filter/map/take : le bug "application partielle" du 28/09).
            if (engine.fns.get(name)) |fd| {
                if (fd.num_clauses > 0 and fd.ctor_arity == null) {
                    // Fix §3bis (2026-11-05) : clause 0-pattern = valeur top-level.
                    // Evaluer son body. Sinon `xyz = 3; xyz == 3` echoue.
                    for (fd.clauses[0..fd.num_clauses]) |clause| {
                        if (clause.num_patterns == 0 and clause.guard == null) {
                            return try evaluate(store, env, engine, clause.body, depth + 1);
                        }
                    }
                    return id;
                }
            }
            const known_ctors = [_][]const u8{ "zero", "succ", "quote" };
            for (known_ctors) |kc| {
                if (std.mem.eql(u8, name, kc)) return id;
            }
            platform.dbg("[DEBUG eval] sym '{s}' NON trouvé dans env\n", .{name}); // ← ici
            return error.UnboundVariable;
        },
        .apply => {
            const all_args = try store.copyPoolSlice(store.spanSliceConst(node.span_a));
            defer store.allocator.free(all_args);
            if (all_args.len == 0) {
                return error.ArityMismatch;
            }

            const op_id = node.payload;
            const op_node = store.get(op_id);

            if (op_node.tag != .sym) {
                const evaled_op = try evaluate(store, env, engine, op_id, depth + 1);
                const evaled_node = store.get(evaled_op);

                // Beta-réduction directe : (\x -> body) arg → body[x := arg]
                if (evaled_node.tag == .lambda) {
                    if (all_args.len < 2) return error.ArityMismatch;
                    const lam_body = try store.snapshotArgs(
                        engine.allocator,
                        store.spanSliceConst(evaled_node.span_a),
                    );
                    defer engine.allocator.free(lam_body);
                    if (lam_body.len != 1) return error.NotALambda;
                    const param_sym = evaled_node.payload;
                    const arg_val = try evaluate(store, env, engine, all_args[1], depth + 1);
                    // Substitution AST (capture env, évite les closures).
                    // Necessaire pour les lambdas imbriquees :
                    // f = λx. λy. (+ x y) ; f 3 doit produire λy. (+ 3 y).
                    const substituted = try store.substSym(lam_body[0], param_sym, arg_val);

                    if (all_args.len == 2) {
                        return evaluate(store, env, engine, substituted, depth + 1);
                    }

                    // Args excedentaires : reappliquer recursivement.
                    // f 3 4 -> (f 3) 4 -> ((λy. (+ 3 y)) 4) -> 7
                    const rest_args = all_args[2..];
                    const reapplied = try store.apply(substituted, rest_args);
                    return evaluate(store, env, engine, reapplied, depth + 1);
                }

                // Fix first-class : reconstruire l'apply avec SEULEMENT les
                // vrais arguments (skip op_id). Sans ceci, span_a garde le
                // op_id original, le test `all_args[0] == op_id` echoue, et
                // args contient 2 arguments au lieu de 1.
                const args_only = if (all_args.len > 1 and all_args[0] == op_id)
                    all_args[1..]
                else
                    all_args;
                const new_apply = try store.apply(evaled_op, args_only);
                return evaluate(store, env, engine, new_apply, depth + 1);
            }

            const op_name = store.interner.resolve(op_node.payload);
            if (isFrontendExtensionApply(op_name)) return error.ExtensionNotLowered;

            const args = if (all_args.len > 1 and all_args[0] == op_id) all_args[1..] else all_args;

            // ─── TCO : bounce UNIQUEMENT depuis une position de queue ───
            if (engine.tco_name) |tco_name| {
                if (std.mem.eql(u8, op_name, tco_name) and args.len > 0 and args.len <= MAX_FUNCTION_PATTERN_ARITY) {
                    var in_spine = false;
                    for (engine.tco_spine_buf[0..engine.tco_spine_len]) |sid| {
                        if (sid == id) {
                            in_spine = true;
                            break;
                        }
                    }
                    if (in_spine) {
                        if (engine.fns.get(op_name)) |fd| {
                            if (fd.num_clauses > 0 and fd.ctor_arity == null) {
                                // 2026-10-28 (Phase 7b) : snapshot args AVANT eval.
                                // `args` est un slice sur store.pool.items ; evaluate() peut
                                // reallouer pool.items et invalider args.ptr -> UAF a ~10000
                                // iters (a 1000 pas de realloc, a 10000 oui). Snapshot sur
                                // stack (max MAX_FUNCTION_PATTERN_ARITY args, verifie ci-dessus).
                                var tco_snap_buf: [MAX_FUNCTION_PATTERN_ARITY]Id = undefined;
                                for (args, 0..) |a_, i_| {
                                    tco_snap_buf[i_] = a_;
                                }
                                for (tco_snap_buf[0..args.len], 0..) |a_, i_| {
                                    markArgDone(engine, i_);
                                    engine.tco_args_buf[i_] = try evaluate(store, env, engine, a_, depth + 1);
                                }
                                engine.tco_args_len = @intCast(args.len);
                                return TCO_BOUNCE;
                            }
                        }
                    }
                }
            }
            // Constructeurs de type : (List a), (Maybe a), (Pair a b), etc.
            // Ce ne sont PAS des valeurs executables. Ce sont des annotations
            // de type. Au runtime, on les evalue a eux-memes (nœud opaque),
            // pour qu'ils puissent etre passes comme arguments sans erreur.
            // Sans ceci, evaluer (List Int) -> evalMagic("List") -> UnknownSymbol.
            const KNOWN_TYPE_CTORS = [_][]const u8{
                "List", "Maybe", "Option", "Pair", "Result",
                "Stream", "Array", "Vec",
            };
            for (KNOWN_TYPE_CTORS) |ctor| {
                if (std.mem.eql(u8, op_name, ctor)) {
                    return id;  // auto-evaluation : le nœud reste tel quel
                }
            }

return try evalMagic(store, env, engine, op_name, args, depth);
        },
        .bind => {
            const children = try store.snapshotArgs(engine.allocator, store.spanSliceConst(node.span_a));
            defer engine.allocator.free(children);
            if (children.len < 1) return error.ArityMismatch;
            const val = try evaluate(store, env, engine, children[0], depth + 1);
            const previous = env.get(node.payload);
            try env.put(node.payload, val);
            defer {
                if (previous) |old| {
                    const slot = env.bindings.getPtr(node.payload) orelse unreachable;
                    slot.* = old;
                } else {
                    env.delete(node.payload);
                }
            }
            return if (children.len >= 2)
                try evaluate(store, env, engine, children[1], depth + 1)
            else
                val;
        },
        .letrec => {
            // Snapshot before store.sym/evaluate: either can reallocate the pool.
            const children = try store.snapshotArgs(engine.allocator, store.spanSliceConst(node.span_a));
            defer engine.allocator.free(children);
            if (children.len < 1) return error.ArityMismatch;

            const previous = env.get(node.payload);
            const placeholder = try store.sym("__letrec_placeholder__");
            try env.put(node.payload, placeholder);
            defer {
                if (previous) |old| {
                    const slot = env.bindings.getPtr(node.payload) orelse unreachable;
                    slot.* = old;
                } else {
                    env.delete(node.payload);
                }
            }

            // Évaluer la valeur avec le placeholder déjà présent.
            const val = try evaluate(store, env, engine, children[0], depth + 1);

            // Remplacer le placeholder sans supprimer la clé de l'environnement.
            const slot = env.bindings.getPtr(node.payload) orelse unreachable;
            slot.* = val;

            return if (children.len >= 2)
                try evaluate(store, env, engine, children[1], depth + 1)
            else
                val;
        },
        .lambda => {
            // Fermeture : la lambda emporte les valeurs courantes de ses variables
            // libres liees dans l'env (substitution AST, comme la beta-reduction).
            // Sans cela, `((lambda n (lambda m (+ n m))) 3)` renvoyait
            // `(lambda m (+ n m))` : le `n` lie par le bind etait perdu a sa sortie.
            var bound = std.ArrayListUnmanaged(Sym){};
            defer bound.deinit(engine.allocator);
            return try closeFree(store, env, engine, id, &bound);
        },
        .relation => {
            const children = try store.snapshotArgs(engine.allocator, store.spanSliceConst(node.span_a));
            defer engine.allocator.free(children);
            if (children.len != 2) return error.ArityMismatch;
            const left = try evaluate(store, env, engine, children[0], depth + 1);
            const right = try evaluate(store, env, engine, children[1], depth + 1);
            const eq = pattern_mod.exprStructuralEq(store, left, right);
            return try store.addNode(.{
                .tag = .lit,
                .payload = 0,
                .aux = try store.addLit(.{ .boolean = eq }),
                .span_a = Span.EMPTY,
                .span_b = Span.EMPTY,
            });
        },
        else => error.ExtensionNotLowered,
    };
}

pub fn isMagicSymbol(name: []const u8) bool {
    const magics = .{ "+", "-", "*", "/", "%", "&", "|", "!", "=", "!=", "<", ">", "<=", ">=", ">>>", "if", "seq", "block", "tuple", "add", "sub", "mul", "div", "mod", "and", "or", "eq", "neq", "lt", "gt", "le", "ge", "raw_syscall", "raw_syscall6", "delay", "force", "string_ptr", "raw_alloc", "raw_free", "target_os", "let", "peek_byte", "poke_byte", "memset", "string_length", "string_concat", "int_to_string", "str_eq", "int_eq", "handle_rec", "__handle_rec_k", "add_task", "schedule", "yield", "task_state", "mpst_trace", "peek_int64", "poke_int64", "string_of_bytes", "string_find_byte", "string_find_bytes", "@budget_left", "@class_count", "@instance_count", "@resolve_instance", "@dispatch_instance", "band", "bor", "shl", "shr", "unit", "Unit", "@prompt_depth", "@prompt_current", "@prompt", "@throw", "@net_listen", "@net_accept", "@net_read", "@net_write", "@net_close", "@net_socket", "@net_connect", "@net_socket_udp", "@net_sendto", "@net_recvfrom", "@net_set_timeout", "@net_http_respond", "@fs_read", "@egraph_snapshot", "cap_acquire", "@go", "@store_node_count", "@store_node_tag", "@store_node_payload", "@store_node_aux", "@store_interner_resolve", "@char_string", "@arm_preempt", "@disarm_preempt", "@set_fuel", "@exiting", "@clear_thunks", "@store_stats", "@spawn", "@broadcast", "@runtime_stats", "@process_count", "@process_mem", "@sleep_ms", "@tls_connect", "@tls_read", "@tls_write", "@tls_close", "@hole", "@is_hole", "@assert_no_hole", "integrate", "solve", "expand" };
    inline for (magics) |m| {
        if (std.mem.eql(u8, name, m)) return true;
    }
    return false;
}

fn isFrontendExtension(name: []const u8) bool {
    if (std.mem.eql(u8, name, "unquote")) return true;
    if (std.mem.eql(u8, name, "perform")) return true;
    if (std.mem.eql(u8, name, "handle")) return true;
    if (std.mem.startsWith(u8, name, "Type_")) return true;
    return false;
}

fn isFrontendExtensionApply(name: []const u8) bool {
    if (std.mem.eql(u8, name, "unquote")) return true;
    if (std.mem.startsWith(u8, name, "Type_")) return true;
    return false;
}

/// Compare deux symboles en tolerant une qualification partielle :
/// `MyTrue` matche `Q.MyTrue` (et inversement) si les noms locaux
/// (partie apres le dernier '.') sont egaux.
///
/// Ne matche PAS si les deux sont qualifies avec des prefixes
/// differents (`A.X` vs `B.X`) : ce cas est ambigu et reste refuse.
fn symMatchesPattern(store: *Store, a: Sym, b: Sym) bool {
    if (a == b) return true;
    const an = store.interner.resolve(a);
    const bn = store.interner.resolve(b);
    const a_dot = std.mem.lastIndexOfScalar(u8, an, '.');
    const b_dot = std.mem.lastIndexOfScalar(u8, bn, '.');
    // Les deux qualifies ou les deux nus : egalite stricte requise.
    if ((a_dot == null) == (b_dot == null)) return false;
    const a_local = if (a_dot) |d| an[d + 1 ..] else an;
    const b_local = if (b_dot) |d| bn[d + 1 ..] else bn;
    return std.mem.eql(u8, a_local, b_local);
}

/// Compare deux sous-termes d'un pattern : si les deux sont des
/// symboles, tolere la qualification partielle (via symMatchesPattern) ;
/// sinon, egalite structurelle.
fn patternArgMatches(store: *Store, pp: Id, aa: Id) bool {
    const pp_node = store.get(pp);
    const aa_node = store.get(aa);
    if (pp_node.tag == .sym and aa_node.tag == .sym) {
        return symMatchesPattern(store, pp_node.payload, aa_node.payload);
    }
    return pattern_mod.exprStructuralEq(store, pp, aa);
}

/// A3B2C-R2 : marque sur le frame .apply_op courant que `i` args
/// ont ete evalues. Appele AVANT chaque `try evaluate(arg_i)` dans
/// les boucles d'eval d'args. No-op si capture desactivee.
inline fn markArgDone(engine: *Engine, i: usize) void {
    if (!engine.capturing) return;
    if (engine.capture_stack.topMut()) |fr| {
        if (fr.kind == .apply_op) fr.args_done_len = @intCast(i);
    }
}

const ScheduleBudget = struct {
    per_task: u64,
    max_dispatches: u64,
};

/// Validates the signed source value and computes the scheduler's bounded
/// dispatch guard without allowing integer conversion or multiplication wrap.
fn makeScheduleBudget(raw_budget: i64) EvalError!ScheduleBudget {
    if (raw_budget < 0) return error.TypeError;
    const per_task: u64 = @intCast(raw_budget);
    const max_dispatches = std.math.mul(u64, per_task, 10) catch
        return error.TypeError;
    return .{ .per_task = per_task, .max_dispatches = max_dispatches };
}

fn evalMagic(store: *Store, env: *Env, engine: *Engine, op: []const u8, args: []const Id, depth: u32) EvalError!Id {
    // Buffer stack-local : zéro allocation pour args ≤ 16 (limite patterns).
    // Les appels récursifs à evaluate() peuvent realloc pool.items,
    // rendant la slice `args` dangling. On copie sur la stack.
    var args_buf: [MAX_FUNCTION_PATTERN_ARITY]Id = undefined;
    if (args.len > MAX_FUNCTION_PATTERN_ARITY) return error.ArityMismatch;
    @memcpy(args_buf[0..args.len], args);
    const args_snap: []const Id = args_buf[0..args.len];

    // `unit` : valeur litterale (). En pattern, c'est un binder normal
    // (lowerPattern le voit comme identifier). En position d'expression
    // ou d'argument, il s'evalue en ().
    if (std.mem.eql(u8, op, "unit") or std.mem.eql(u8, op, "Unit")) {
        return try store.unitLit();
    }

    if (std.mem.eql(u8, op, "@class_count")) {
        return try store.int(@intCast(engine.class_names.count()));
    }
    if (std.mem.eql(u8, op, "@instance_count")) {
        return try store.int(@intCast(engine.instance_pairs.count()));
    }
    if (std.mem.eql(u8, op, "@resolve_instance")) {
        if (args_snap.len != 3) return error.ArityMismatch;
        var strs: [3][]const u8 = undefined;
        var i: usize = 0;
        while (i < 3) : (i += 1) {
            const v = try evaluate(store, env, engine, args_snap[i], depth + 1);
            const n = store.get(v);
            if (n.tag == .sym) {
                strs[i] = store.interner.resolve(n.payload);
            } else if (n.tag == .lit) {
                switch (store.lits.items[n.aux]) {
                    .str => |sym| strs[i] = store.interner.resolve(sym),
                    else => return error.TypeError,
                }
            } else return error.TypeError;
        }
        const key = try std.fmt.allocPrint(engine.allocator, "{s}|{s}", .{ strs[0], strs[1] });
        defer engine.allocator.free(key);
        if (!engine.instance_pairs.contains(key)) {
            const empty = try store.interner.intern("");
            return try store.lit(.{ .str = empty });
        }
        const resolved = try std.fmt.allocPrint(engine.allocator, "{s}_{s}", .{ strs[2], strs[1] });
        defer engine.allocator.free(resolved);
        const rsym = try store.interner.intern(resolved);
        return try store.lit(.{ .str = rsym });
    }
    if (std.mem.eql(u8, op, "@dispatch_instance")) {
        if (args_snap.len < 3) return error.ArityMismatch;
        var names: [3][]const u8 = undefined;
        var i: usize = 0;
        while (i < 3) : (i += 1) {
            const v = try evaluate(store, env, engine, args_snap[i], depth + 1);
            const n = store.get(v);
            if (n.tag == .sym) {
                names[i] = store.interner.resolve(n.payload);
            } else if (n.tag == .lit) {
                switch (store.lits.items[n.aux]) {
                    .str => |sym| names[i] = store.interner.resolve(sym),
                    else => return error.TypeError,
                }
            } else return error.TypeError;
        }
        const key = try std.fmt.allocPrint(engine.allocator, "{s}|{s}", .{ names[0], names[1] });
        defer engine.allocator.free(key);
        if (!engine.instance_pairs.contains(key)) return error.InvalidInput;
        const resolved = try std.fmt.allocPrint(engine.allocator, "{s}_{s}", .{ names[2], names[1] });
        defer engine.allocator.free(resolved);
        const head = try store.sym(resolved);
        const call = try store.apply(head, args_snap[3..]);
        return try evaluate(store, env, engine, call, depth + 1);
    }

    if (std.mem.eql(u8, op, "@store_node_count")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        _ = try evaluate(store, env, engine, args_snap[0], depth + 1);
        return try store.int(@intCast(store.nodes.items.len));
    }
    if (std.mem.eql(u8, op, "@store_node_tag")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const n = store.get(v);
        if (n.tag != .lit) return error.TypeError;
        const i: u32 = @intCast(store.lits.items[n.aux].int);
        if (i >= store.nodes.items.len) return error.InvalidInput;
        const sym = try store.interner.intern(@tagName(store.nodes.items[i].tag));
        return try store.lit(.{ .str = sym });
    }
    if (std.mem.eql(u8, op, "@store_node_payload")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const n = store.get(v);
        if (n.tag != .lit) return error.TypeError;
        const i: u32 = @intCast(store.lits.items[n.aux].int);
        if (i >= store.nodes.items.len) return error.InvalidInput;
        return try store.int(@intCast(store.nodes.items[i].payload));
    }
    if (std.mem.eql(u8, op, "@store_node_aux")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const n = store.get(v);
        if (n.tag != .lit) return error.TypeError;
        const i: u32 = @intCast(store.lits.items[n.aux].int);
        if (i >= store.nodes.items.len) return error.InvalidInput;
        return try store.int(@intCast(store.nodes.items[i].aux));
    }
    if (std.mem.eql(u8, op, "@store_interner_resolve")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const n = store.get(v);
        if (n.tag != .lit) return error.TypeError;
        const sym_id: u32 = @intCast(store.lits.items[n.aux].int);
        if (sym_id >= store.interner.list.items.len) return error.InvalidInput;
        const name = store.interner.resolve(@intCast(sym_id));
        const sym = try store.interner.intern(name);
        return try store.lit(.{ .str = sym });
    }
    if (std.mem.eql(u8, op, "@arm_preempt")) {
        // @arm_preempt [mode] ou mode = "fuel" | "timer" | "both"
        // 0 arg -> .both (compat historique)
        var mode: PreemptMode = .both;
        if (args_snap.len >= 1) {
            const mv = try evaluate(store, env, engine, args_snap[0], depth + 1);
            const mn = store.get(mv);
            if (mn.tag != .lit) return error.TypeError;
            const ml = store.lits.items[mn.aux];
            if (ml != .str) return error.TypeError;
            const s = store.interner.resolve(@intCast(ml.str));
            if (std.mem.eql(u8, s, "fuel")) mode = .fuel
            else if (std.mem.eql(u8, s, "timer")) mode = .timer
            else if (std.mem.eql(u8, s, "both")) mode = .both
            else return error.InvalidInput;
        }
        armPreemption(engine, mode);
        return try store.unitLit();
    }
    if (std.mem.eql(u8, op, "@disarm_preempt")) {
        disarmPreemption(engine);
        return try store.unitLit();
    }

    // @set_fuel n : regle le budget de reductions du moteur.
    // n = 0 -> maxInt (boucle serveur infinie). 2026-10-27 (E4).
    // @exiting : 0 arg -> lit flag (Bool). 1 arg -> set flag.
    // 2026-10-27 (E4). Voir src/core/exiting.zig.
    if (std.mem.eql(u8, op, "@exiting")) {
        const exiting_mod = @import("exiting");
        if (args_snap.len == 0) {
            const b = exiting_mod.exiting.load(.acquire);
            return try store.lit(.{ .boolean = b });
        }
        if (args_snap.len == 1) {
            _ = try evaluate(store, env, engine, args_snap[0], depth + 1);
            exiting_mod.exiting.store(true, .release);
            return try store.unitLit();
        }
        return error.ArityMismatch;
    }

    if (std.mem.eql(u8, op, "@set_fuel")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const fv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const fn_ = store.get(fv);
        if (fn_.tag != .lit) return error.TypeError;
        const fl = store.lits.items[fn_.aux];
        if (fl != .int) return error.TypeError;
        const n: u64 = @intCast(fl.int);
        engine.fuel = if (n == 0) std.math.maxInt(u64) else n;
        return try store.unitLit();
    }
    if (std.mem.eql(u8, op, "@char_string")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const n = store.get(v);
        if (n.tag != .lit) return error.TypeError;
        const code = store.lits.items[n.aux];
        if (code != .int) return error.TypeError;
        const byte: u8 = @intCast(@as(u64, @intCast(code.int)) & 0xFF);
        var buf: [1]u8 = .{byte};
        const sym = try store.interner.intern(&buf);
        return try store.lit(.{ .str = sym });
    }

    if (std.mem.eql(u8, op, "@tls_connect")) {
        if (args_snap.len != 3) return error.ArityMismatch;
        const cap_v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_n = store.get(cap_v);
        if (cap_n.tag != .lit) return error.TypeError;
        const cap_l = store.lits.items[cap_n.aux];
        if (cap_l != .int or cap_l.int <= 0 or cap_l.int > std.math.maxInt(u32)) return error.TypeError;

        const tcp_v = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const host_v = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const tcp_n = store.get(tcp_v);
        const host_n = store.get(host_v);
        if (tcp_n.tag != .lit or host_n.tag != .lit) return error.TypeError;
        const tcp_l = store.lits.items[tcp_n.aux];
        const host_l = store.lits.items[host_n.aux];
        if (tcp_l != .int or host_l != .str) return error.TypeError;
        if (tcp_l.int <= 0 or tcp_l.int > std.math.maxInt(u32)) return error.TypeError;

        const host_str = store.interner.resolve(host_l.str);
        // The TLS backend receives a NUL-terminated hostname. Reject embedded
        // NUL bytes before capability matching so the checked resource and
        // the hostname consumed by SNI/certificate verification cannot differ.
        if (std.mem.indexOfScalar(u8, host_str, 0) != null) return error.InvalidInput;
        try checkCap(engine, @intCast(cap_l.int), .tls_connect, host_str);
        const host_z = try engine.allocator.dupeZ(u8, host_str);
        defer engine.allocator.free(host_z);
        if (engine.next_tls_handle == 0 or engine.next_tls_handle == std.math.maxInt(u32))
            return error.OutOfMemory;

        const tcp_handle: u32 = @intCast(tcp_l.int);
        const socket = try engine.tcpSocketRecord(tcp_handle, .connected);
        const owned_host = try engine.allocator.dupe(u8, host_str);
        errdefer engine.allocator.free(owned_host);
        var conn = tls_mod.connect(socket.fd, host_z.ptr) catch return error.InvalidInput;
        errdefer tls_mod.close(&conn);

        const handle = engine.next_tls_handle;
        const result = try store.int(@intCast(handle));
        try engine.tls_connections.put(engine.allocator, handle, .{
            .conn = conn,
            .tcp_handle = tcp_handle,
            .resource = owned_host,
        });
        socket.tls_attached = true;
        engine.next_tls_handle += 1;
        return result;
    }

    if (std.mem.eql(u8, op, "@tls_write")) {
        if (args_snap.len != 3) return error.ArityMismatch;
        const cap_v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_n = store.get(cap_v);
        if (cap_n.tag != .lit) return error.TypeError;
        const cap_l = store.lits.items[cap_n.aux];
        if (cap_l != .int or cap_l.int <= 0 or cap_l.int > std.math.maxInt(u32)) return error.TypeError;
        const h_v = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const d_v = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const h_n = store.get(h_v);
        const d_n = store.get(d_v);
        if (h_n.tag != .lit or d_n.tag != .lit) return error.TypeError;
        const h_l = store.lits.items[h_n.aux];
        const d_l = store.lits.items[d_n.aux];
        if (h_l != .int or d_l != .str or h_l.int <= 0 or h_l.int > std.math.maxInt(u32))
            return error.TypeError;

        const handle: u32 = @intCast(h_l.int);
        const conn = engine.tls_connections.getPtr(handle) orelse return error.TypeError;
        try checkCap(engine, @intCast(cap_l.int), .tls_write, conn.resource);
        const data = store.interner.resolve(d_l.str);
        const n = tls_mod.write(&conn.conn, data) catch return error.InvalidInput;
        return try store.int(@intCast(n));
    }

    if (std.mem.eql(u8, op, "@tls_read")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const cap_v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_n = store.get(cap_v);
        if (cap_n.tag != .lit) return error.TypeError;
        const cap_l = store.lits.items[cap_n.aux];
        if (cap_l != .int or cap_l.int <= 0 or cap_l.int > std.math.maxInt(u32)) return error.TypeError;
        const h_v = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const h_n = store.get(h_v);
        if (h_n.tag != .lit) return error.TypeError;
        const h_l = store.lits.items[h_n.aux];
        if (h_l != .int or h_l.int <= 0 or h_l.int > std.math.maxInt(u32)) return error.TypeError;

        const handle: u32 = @intCast(h_l.int);
        const conn = engine.tls_connections.getPtr(handle) orelse return error.TypeError;
        try checkCap(engine, @intCast(cap_l.int), .tls_read, conn.resource);
        var resp = std.ArrayListUnmanaged(u8){};
        defer resp.deinit(engine.allocator);
        var chunk: [16384]u8 = undefined;
        var total: usize = 0;
        while (total < 16 * 1024 * 1024) {
            const n = tls_mod.read(&conn.conn, &chunk) catch return error.InvalidInput;
            if (n == 0) break;
            const take = @min(n, 16 * 1024 * 1024 - total);
            try resp.appendSlice(engine.allocator, chunk[0..take]);
            total += take;
        }
        const sym = try store.interner.intern(resp.items);
        return try store.lit(.{ .str = sym });
    }

    if (std.mem.eql(u8, op, "@tls_close")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const cap_v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_n = store.get(cap_v);
        if (cap_n.tag != .lit) return error.TypeError;
        const cap_l = store.lits.items[cap_n.aux];
        if (cap_l != .int or cap_l.int <= 0 or cap_l.int > std.math.maxInt(u32)) return error.TypeError;
        const h_v = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const h_n = store.get(h_v);
        if (h_n.tag != .lit) return error.TypeError;
        const h_l = store.lits.items[h_n.aux];
        if (h_l != .int or h_l.int <= 0 or h_l.int > std.math.maxInt(u32)) return error.TypeError;
        const handle: u32 = @intCast(h_l.int);
        const active = engine.tls_connections.getPtr(handle) orelse return error.TypeError;
        try checkCap(engine, @intCast(cap_l.int), .tls_close, active.resource);
        const socket = engine.tcp_sockets.getPtr(active.tcp_handle) orelse return error.InvalidInput;
        const removed = engine.tls_connections.fetchRemove(handle).?;
        var record = removed.value;
        tls_mod.close(&record.conn);
        engine.allocator.free(record.resource);
        socket.tls_attached = false;
        return try store.int(0);
    }

    if (std.mem.eql(u8, op, "@budget_left")) {
        if (args_snap.len != 0) return error.ArityMismatch;
        // HEAVEN:BUDGET_FIX — clamp pour eviter overflow i64
        // (reductions peut valoir maxInt(u64) au top-level)
        const r = engine.reductions;
        const max_i64: u64 = @intCast(std.math.maxInt(i64));
        const r_safe: i64 = if (r > max_i64) std.math.maxInt(i64) else @intCast(r);
        return try store.int(r_safe);
    }

    if (std.mem.eql(u8, op, "task_state")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const tv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const tn = store.get(tv);
        if (tn.tag != .lit) return error.TypeError;
        const tl = store.lits.items[tn.aux];
        if (tl != .int) return error.TypeError;
        const tid: u64 = @intCast(tl.int);
        for (engine.scheduler.tasks.items) |t| {
            if (t.id == tid) {
                // current_state est un Id du Store (pas un int brut).
                // Il faut l'evaluer pour obtenir la valeur.
                const state_id: Id = @intCast(t.current_state orelse 0);
                return try evaluate(store, env, engine, state_id, depth + 1);
            }
        }
        return error.InvalidInput;
    }

    // ═══ add_task + schedule + yield (D8 3a-3-c-b) ═══
    // (add_task body_fn init_state) -> task_id
    // MPST : mpst_trace(pid) -> string "Req,Resp" (trace des labels)
    if (std.mem.eql(u8, op, "mpst_trace")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const pv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const pn = store.get(pv);
        if (pn.tag != .lit) return error.ActorIdNotLiteral;
        const pl = store.lits.items[pn.aux];
        if (pl != .int) return error.ActorIdNotLiteral;
        const proc = engine.processes.getPtr(@intCast(pl.int)) orelse
            return error.ProcessNotFound;
        // Concat labels avec ","
        var buf = std.ArrayListUnmanaged(u8){};
        defer buf.deinit(engine.allocator);
        for (proc.trace.items, 0..) |sym, i| {
            if (i > 0) try buf.append(engine.allocator, ',');
            try buf.appendSlice(engine.allocator, store.interner.resolve(sym));
        }
        const sym_out = try store.interner.intern(buf.items);
        return try store.lit(.{ .str = sym_out });
    }

    if (std.mem.eql(u8, op, "add_task")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const body_fn = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const init_state = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const task_id = engine.next_task_id;
        engine.next_task_id += 1;
        try engine.scheduler.add(.{
            .id = task_id,
            .body_fn = @intCast(body_fn),
            .current_state = @intCast(init_state),
            .state = .ready,
        });
        return try store.int(@intCast(task_id));
    }

    // (yield new_state) -> signale la suspension de la tache courante
    // 3a-3b.5 : on pose une pending_capture de kind yield_task et on
    // remonte via SuspendRequested. Le scheduler discrimine apres
    // l'appel via engine.pending_capture.
    if (std.mem.eql(u8, op, "yield")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const ns = try evaluate(store, env, engine, args_snap[0], depth + 1);
        engine.pending_capture = PendingCapture{
            .kind = .yield_task,
            .new_state = ns,
            // prompt = 0 : le scheduler ne travaille pas avec des
            // prompts, il ne doit pas etre confondu avec un
            // handle_rec externe.
            .prompt = 0,
        };
        return error.SuspendRequested;
    }

    // (schedule budget) -> execute toutes les taches .ready (round-robin)
    if (std.mem.eql(u8, op, "schedule")) {
        const schedule_budget: ScheduleBudget = if (args_snap.len >= 1) blk: {
            const bv = try evaluate(store, env, engine, args_snap[0], depth + 1);
            const bn = store.get(bv);
            if (bn.tag != .lit) return error.TypeError;
            const bl = store.lits.items[bn.aux];
            if (bl != .int) return error.TypeError;
            break :blk try makeScheduleBudget(bl.int);
        } else try makeScheduleBudget(10_000);
        const budget = schedule_budget.per_task;

        // HEAVEN:FIX_C3_LIVELOCK (A)
        // budget 0 -> aucun progres possible, retour vide.
        if (budget == 0) return try store.unitLit();

        // Une tache .preempted n'est runnable que si elle possede
        // une continuation reprenable. Le runtime actuel n'en fournit
        // pas encore : ne jamais la redemarrer depuis body_fn ici.
        // Budget per-task ; le garde borne le nombre total de dispatches
        // du scheduler à 10 fois cette valeur, sans overflow.
        var total_iter = schedule_budget.max_dispatches;
        while (true) {
            if (total_iter == 0) break;
            total_iter -= 1;
            const task_index = engine.scheduler.next() orelse break;
            const selected_task = engine.scheduler.taskAt(task_index) orelse continue;
            selected_task.state = .running;
            const body_fn_id: Id = @intCast(selected_task.body_fn orelse {
                selected_task.state = .cancelled;
                continue;
            });
            const cur_state: Id = @intCast(selected_task.current_state orelse 0);

            const call = store.apply(body_fn_id, &.{cur_state}) catch {
                engine.scheduler.taskAt(task_index).?.state = .cancelled;
                continue;
            };
            // User code may call add_task and reallocate the scheduler's
            // task array. Never keep a Task pointer across this evaluation.
            const outcome = engine.evalWithBudget(call, budget) catch {
                engine.scheduler.taskAt(task_index).?.state = .cancelled;
                continue;
            };
            const task_after = engine.scheduler.taskAt(task_index) orelse continue;

            // 3a-3b.5 : discriminer yield vs budget epuise via
            // pending_capture. evalWithBudget a deja converti
            // SuspendRequested en .suspended, donc on regarde
            // pending_capture pour savoir *pourquoi* on a suspendu.
            switch (outcome) {
                .done => |result| {
                    task_after.current_state = @intCast(result);
                    task_after.state = .finished;
                },
                .suspended => {
                    if (engine.pending_capture) |cap| {
                        if (cap.kind == .yield_task) {
                            releasePendingCapture(engine);
                            task_after.current_state = @intCast(cap.new_state);
                            task_after.state = .ready;
                        } else {
                            // Une capture non-yield n'est pas reprise ici.
                            // Redemarrer body_fn rejouerait potentiellement
                            // des effets deja observes : annuler plutot que
                            // simuler une preemption sans continuation.
                            releasePendingCapture(engine);
                            task_after.state = .cancelled;
                        }
                    } else {
                        // Budget epuise sans continuation reprenable.
                        // .preempted est reserve a la vraie reprise exacte ;
                        // annuler est plus sur que rejouer body_fn au prochain
                        // schedule et dupliquer des effets de bord.
                        task_after.state = .cancelled;
                    }
                },
            }
        }
        return try store.unitLit();
    }

    // ═══ 3a-3a : introspection des prompts de continuation ═══
    // @prompt_depth  -> Int (nombre de prompts ouverts)
    // @prompt_current -> Int (id du prompt au sommet, 0 si vide)
    if (std.mem.eql(u8, op, "@prompt_depth")) {
        // 0 ou 1 arg tolere : le body d'une clause `f x = (g)` est
        // simplifie en `f x = g` par le parser (un symbole nu, pas
        // un apply 0-args). Pour forcer l'appel, on accepte un arg
        // dummy : `(@prompt_depth unit)`.
        if (args_snap.len > 1) return error.ArityMismatch;
        return try store.int(@intCast(engine.prompts.depth()));
    }
    if (std.mem.eql(u8, op, "@prompt_current")) {
        // Idem @prompt_depth : 0 ou 1 arg tolere.
        if (args_snap.len > 1) return error.ArityMismatch;
        if (engine.prompts.top()) |p| {
            return try store.int(@intCast(p));
        }
        return try store.int(0);
    }

    // ═══ 3a-3c : @prompt / @throw (continuations delimitees) ═══
    // (@prompt (lambda k -> body)) : ouvre une frontiere, passe un
    // token k au body. Si le body termine normalement, retourne son
    // resultat. Si le body fait (@throw k v), retourne v.
    if (std.mem.eql(u8, op, "@prompt")) {
        if (args_snap.len != 1) return error.ArityMismatch;

        // Evaluer la lambda (retourne son Id).
        const body_fn = try evaluate(store, env, engine, args_snap[0], depth + 1);

        // Ouvrir un prompt et creer un token one-shot.
        const my_prompt = try engine.prompts.push();
        defer _ = engine.prompts.pop();

        const token = engine.next_capture_id;
        engine.next_capture_id += 1;

        const env_clone = try env.clone(engine.allocator);
        try engine.captures.put(engine.allocator, token, .{
            .prompt = my_prompt,
            .env = env_clone,
        });
        defer {
            if (engine.captures.fetchRemove(token)) |kv| {
                // Same double-free pattern as thunks (Engine.deinit): unref()
                // is the sole correct destructor. See 15ff9cd tracker.
                kv.value.env.unref();
            }
        }

        // Appeler la lambda avec le token.
        const token_id = try store.int(@intCast(token));
        const body_call = try store.apply(body_fn, &.{token_id});

        const result = evaluate(store, env, engine, body_call, depth + 1) catch |err| {
            if (err != error.SuspendRequested) return err;
            const cap = engine.pending_capture orelse return err;
            if (cap.prompt != my_prompt) return err;
            if (cap.kind != .throw_to_prompt) return err;
            releasePendingCapture(engine);
            return cap.value;
        };
        return result;
    }

    // (@throw k v) : invalide le token k, remonte vers son @prompt
    // avec la valeur v.
    if (std.mem.eql(u8, op, "@throw")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const k_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const k_node = store.get(k_val);
        if (k_node.tag != .lit) return error.TypeError;
        const k_lit = store.lits.items[k_node.aux];
        if (k_lit != .int) return error.TypeError;
        const token: u32 = @intCast(k_lit.int);

        const record = engine.captures.get(token) orelse return error.InvalidCapture;
        const v = try evaluate(store, env, engine, args_snap[1], depth + 1);

        // A3B2D : capture reelle de la pile jusqu'au prompt cible.
        // On capture AVANT de poser pending_capture, sur la stack
        // courante (le SuspendRequested n'a pas encore propage).
        var cont: ?continuation.Continuation = null;
        if (engine.capturing) {
            cont = try continuation.captureCont(
                &engine.capture_stack,
                record.prompt,
                engine.allocator,
            );
        }
        engine.pending_capture = PendingCapture{
            .kind = .throw_to_prompt,
            .value = v,
            .prompt = record.prompt,
            .cont = cont,
        };
        return error.SuspendRequested;
    }

    // ═══ handle-rec (D8 3a-3-b) ═══
    // (handle-rec body_fn handler init_state)
    // Boucle : state = init. body_fn(state) -> soit valeur finale,
    // soit (perform ...) qui yield. handler(v, k). Si k appele avec
    // new_state : reboucler avec state = new_state.
    if (std.mem.eql(u8, op, "handle_rec")) {
        if (args_snap.len != 3) {
            return error.ArityMismatch;
        }

        // 3a-3a : ouvrir une frontiere pour ce handle_rec.
        // init_state evalue AVANT push, pour que la frontiere ne
        // soit visible qu'au body et au handler (pas a init_state).
        const init_state = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const my_prompt = try engine.prompts.push();
        defer _ = engine.prompts.pop();

        var ctx = RecCtx{
            .body_fn = args_snap[0],
            .handler = args_snap[1],
            .state = init_state,
            .prompt = my_prompt,
        };
        const saved_ctx = engine.rec_ctx;
        engine.rec_ctx = &ctx;
        defer engine.rec_ctx = saved_ctx;

        // 3a-3b : boucle sur capture (perform -> handler) et
        // reprise (handler appelle k -> reboucler). Pas d'exception
        // dediee : on discrimine via pending_capture + prompt.
        while (true) {
            const body_call = try store.apply(ctx.body_fn, &.{ctx.state});
            const body_result = evaluate(store, env, engine, body_call, depth + 1) catch |err| {
                if (err != error.SuspendRequested) return err;
                const cap = engine.pending_capture orelse return err;
                if (cap.prompt != my_prompt) return err;
                if (cap.kind != .perform) return err;
                releasePendingCapture(engine);

                // Invoquer le handler avec (value, k_sym).
                const k_sym = try store.sym("__handle_rec_k");
                const handler_call = try store.apply(cap.handler, &.{ cap.value, k_sym });
                const handler_result = evaluate(store, env, engine, handler_call, depth + 1) catch |herr| {
                    if (herr != error.SuspendRequested) return herr;
                    const cap2 = engine.pending_capture orelse return herr;
                    if (cap2.prompt != my_prompt) return herr;
                    if (cap2.kind != .resume_from_k) return herr;
                    releasePendingCapture(engine);
                    ctx.state = cap2.new_state;
                    continue;  // reboucler
                };
                // Handler a termine normalement (one-shot) : retour.
                return handler_result;
            };
            // Body a termine sans capture : retour direct.
            return body_result;
        }
    }

    if (std.mem.eql(u8, op, "__handle_rec_k")) {
        // 3a-3b : `k` n'est plus un marqueur, c'est un throwCont
        // vers la frontiere handle_rec. Pose une capture resume et
        // remonte via SuspendRequested. Le handle_rec matche par
        // prompt reprend sa boucle avec le nouvel etat.
        const ctx = engine.rec_ctx orelse return error.HandlerFailed;
        if (args_snap.len != 1) return error.ArityMismatch;
        const new_state = try evaluate(store, env, engine, args_snap[0], depth + 1);
        // A3B2D : capture la pile jusqu'au prompt handle_rec.
        var cont: ?continuation.Continuation = null;
        if (engine.capturing) {
            cont = try continuation.captureCont(
                &engine.capture_stack,
                ctx.prompt,
                engine.allocator,
            );
        }
        engine.pending_capture = PendingCapture{
            .kind = .resume_from_k,
            .new_state = new_state,
            .prompt = ctx.prompt,
            .cont = cont,
        };
        return error.SuspendRequested;
    }

    // ═══ LET (D15) : (let name val body) -- S-expr pur
    // arg0 = symbole (le nom), arg1 = expression (valeur),
    // arg2 = expression (corps avec name lie).
    if (std.mem.eql(u8, op, "let")) {
        if (args_snap.len != 3) {
            return error.ArityMismatch;
        }
        const name_node = store.get(args_snap[0]);
        var name_sym: Sym = undefined;
        if (name_node.tag == .sym) {
            name_sym = name_node.payload;
        } else if (name_node.tag == .hole) {
            // `let _ = ...` : nom jetable. Sym partage, jamais lu.
            name_sym = try store.interner.intern("__let_hole");
        } else {
            return error.TypeError;
        }
        const val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        try env.put(name_sym, val);
        const result = try evaluate(store, env, engine, args_snap[2], depth + 1);
        env.delete(name_sym);
        return result;
    }

    // ═══ KANREN QUERY — intercepte TOUT de suite ═══
    // (query name arg1 _ ...) evalue en nombre de solutions.
    //
    // Note : on intercepte `query` mais PAS `fact`. `fact` est un
    // nom de fonction plausible (voir tests/verify_book.hvn ou
    // `fact 0 = 1` definit une fonction utilisateur). En revanche
    // `query` n'est jamais un nom de fonction utilisateur — c'est
    // deja le nom d'une commande top-level (`evalQuery`), donc
    // l'intercepter au niveau evalMagic est sur.
    if (std.mem.eql(u8, op, "query")) {
        if (engine.vtable.kanren_query) |f| {
            return f(engine.heaven_ctx, store, args_snap);
        }
        return error.UnknownSymbol;
    }

    // ═══ PROLOG MAGIC (2026-11-02 soir) — MVP strict ═══
    if (std.mem.eql(u8, op, "@prolog_fact")) {
        if (engine.vtable.prolog_fact) |f| {
            return f(engine.heaven_ctx, store, args_snap);
        }
        return error.UnknownSymbol;
    }
    if (std.mem.eql(u8, op, "@prolog_query")) {
        if (engine.vtable.prolog_query) |f| {
            return f(engine.heaven_ctx, store, args_snap);
        }
        return error.UnknownSymbol;
    }

    // ═══ LAZY (D12) ═══
    if (std.mem.eql(u8, op, "delay")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const thunk_id = try store.thunk(args_snap[0]);
        const captured = try env.clone(engine.allocator);
        try engine.thunks.put(engine.allocator, thunk_id, .{ .env = captured });
        return thunk_id;
    }
    if (std.mem.eql(u8, op, "force")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const arg = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const node = store.get(arg);
        if (node.tag != .thunk) return arg;
        const state0 = engine.thunks.getPtr(arg) orelse return arg;
        if (state0.forced) |v| return v;
        // Copier l'env AVANT l'evaluate recursif : le HashMap engine.thunks
        // peut se reallouer pendant l'evaluation (ajout de thunks
        // imbriques), invalidant state0. Meme pattern que pool.items.
        const saved_env = state0.env;
        const v = try evaluate(store, saved_env, engine, node.payload, depth + 1);
        // Re-getPtr : le HashMap a pu etre realloue.
        if (engine.thunks.getPtr(arg)) |state2| {
            state2.forced = v;
        }
        return v;
    }

    // string_substring_natstack byte : index de l'octet, ou -1.
    if (std.mem.eql(u8, op, "string_find_byte")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const hv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cv = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const hn = store.get(hv);
        const cn = store.get(cv);
        if (hn.tag != .lit or cn.tag != .lit) return error.TypeError;
        const hl = store.lits.items[hn.aux];
        const cl = store.lits.items[cn.aux];
        if (hl != .str or cl != .int) return error.TypeError;

        const haystack = store.interner.resolve(hl.str);
        if (cl.int < 0 or cl.int > 255) return try store.int(-1);

        const found = std.mem.indexOfScalar(u8, haystack, @intCast(cl.int));
        return try store.int(if (found) |i| @intCast(i) else -1);
    }

    // string_find_bytes haystack needle : index du motif, ou -1.
    if (std.mem.eql(u8, op, "string_find_bytes")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const hv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const nv = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const hn = store.get(hv);
        const nn = store.get(nv);
        if (hn.tag != .lit or nn.tag != .lit) return error.TypeError;
        const hl = store.lits.items[hn.aux];
        const nl = store.lits.items[nn.aux];
        if (hl != .str or nl != .str) return error.TypeError;
        const haystack = store.interner.resolve(hl.str);
        const needle = store.interner.resolve(nl.str);
        const found = std.mem.indexOf(u8, haystack, needle);
        return try store.int(if (found) |i| @intCast(i) else -1);
    }

    // string_of_bytes ptr len : interne les bytes [ptr, ptr+len).
    if (std.mem.eql(u8, op, "string_of_bytes")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const pv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const lv = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const pn = store.get(pv);
        const ln = store.get(lv);
        if (pn.tag != .lit or ln.tag != .lit) return error.TypeError;
        const pl = store.lits.items[pn.aux];
        const ll = store.lits.items[ln.aux];
        if (pl != .int or ll != .int) return error.TypeError;
        const addr: usize = @truncate(@as(u64, @bitCast(pl.int)));
        const len: usize = @intCast(ll.int);
        const bytes: [*]const u8 = @ptrFromInt(addr);
        const sym = try store.interner.intern(bytes[0..len]);
        return try store.lit(.{ .str = sym });
    }

    // ═══ Array primitives (Jalon 2) ═══
    // peek_int64 ptr off : lit 8 bytes a ptr + off*8.
    if (std.mem.eql(u8, op, "peek_int64")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const pv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const ov = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const pn = store.get(pv);
        const on = store.get(ov);
        if (pn.tag != .lit or on.tag != .lit) return error.TypeError;
        const pl = store.lits.items[pn.aux];
        const ol = store.lits.items[on.aux];
        if (pl != .int or ol != .int) return error.TypeError;
        const addr: usize = @truncate(@as(u64, @bitCast(pl.int)));
        const off: usize = @intCast(ol.int);
        const ptr: [*]const u64 = @ptrFromInt(addr);
        return try store.int(@bitCast(ptr[off]));
    }
    // poke_int64 ptr off v : ecrit 8 bytes v a ptr + off*8.
    if (std.mem.eql(u8, op, "poke_int64")) {
        if (args_snap.len != 3) {
            return error.ArityMismatch;
        }
        const pv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const ov = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const vv = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const pn = store.get(pv);
        const on = store.get(ov);
        const vn = store.get(vv);
        if (pn.tag != .lit or on.tag != .lit or vn.tag != .lit) return error.TypeError;
        const pl = store.lits.items[pn.aux];
        const ol = store.lits.items[on.aux];
        const vl = store.lits.items[vn.aux];
        if (pl != .int or ol != .int or vl != .int) return error.TypeError;
        const addr: usize = @truncate(@as(u64, @bitCast(pl.int)));
        const off: usize = @intCast(ol.int);
        const ptr: [*]align(1) u64 = @ptrFromInt(addr);
        ptr[off] = @bitCast(@as(i64, vl.int));
        return try store.unitLit();
    }

    // ═══ IO primitives fines (D14) ═══
    // string_ptr : pointeur des bytes d'une string internee.
    //              Renvoie l'adresse memoire du slice interne.
    if (std.mem.eql(u8, op, "string_ptr")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const sv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const sn = store.get(sv);
        if (sn.tag != .lit) return error.TypeError;
        const sl = store.lits.items[sn.aux];
        if (sl != .str) return error.TypeError;
        const str = store.interner.resolve(sl.str);
        // Pointeurs 64-bit : bit 63 peut etre a 1 -> i64 via bitCast
        // (et non intCast qui panic si la valeur ne tient pas).
        const ptr_u64: u64 = @intCast(@intFromPtr(str.ptr));
        return try store.int(@bitCast(ptr_u64));
    }
    // raw_alloc : allocation brute via mmap (Linux/Unix). Retourne
    //             un pointeur. Utiliser raw_free pour liberer (TODO).
    if (std.mem.eql(u8, op, "raw_alloc")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const nv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const nn = store.get(nv);
        if (nn.tag != .lit) return error.TypeError;
        const nl = store.lits.items[nn.aux];
        if (nl != .int) return error.TypeError;
        if (nl.int < 0) return error.InvalidInput;
        const sz: usize = @intCast(nl.int);
        const buf = engine.allocator.alloc(u8, sz) catch return error.OutOfMemory;
        errdefer engine.allocator.free(buf);
        const addr: usize = @intFromPtr(buf.ptr);
        try engine.raw_buffers.put(engine.allocator, addr, sz);
        const buf_u64: u64 = @intCast(addr);
        return try store.int(@bitCast(buf_u64));
    }
    // target_os : renvoie "linux", "macos", "windows", "wasm".
    if (std.mem.eql(u8, op, "target_os")) {
        const tag = platform.target.os;
        const name = switch (tag) {
            .linux => "linux",
            .macos => "macos",
            .windows => "windows",
            .wasi => "wasi",
            .freestanding => "freestanding",
            else => "unknown",
        };
        const sym = try store.interner.intern(name);
        return try store.lit(.{ .str = sym });
    }

    if (std.mem.eql(u8, op, "raw_free")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const pv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const nv = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const pn = store.get(pv);
        const nn = store.get(nv);
        if (pn.tag != .lit or nn.tag != .lit) return error.TypeError;
        const pl = store.lits.items[pn.aux];
        const nl = store.lits.items[nn.aux];
        if (pl != .int or nl != .int) return error.TypeError;
        if (nl.int < 0) return error.InvalidInput;
        const addr: usize = @truncate(@as(u64, @bitCast(pl.int)));
        const sz: usize = @intCast(nl.int);
        // Only free allocations owned by this Engine, and require the exact
        // original size. Validate before mutating the registry or allocator.
        const tracked_size = engine.raw_buffers.get(addr) orelse return error.InvalidFree;
        if (tracked_size != sz) return error.InvalidFree;
        _ = engine.raw_buffers.remove(addr);
        const buf: [*]u8 = @ptrFromInt(addr);
        engine.allocator.free(buf[0..tracked_size]);
        return try store.unitLit();
    }
    // ═══ HTTP primitives (D16) ═══
    // peek_byte : lit 1 byte a l'adresse + offset.
    if (std.mem.eql(u8, op, "peek_byte")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const pv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const ov = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const pn = store.get(pv);
        const on = store.get(ov);
        if (pn.tag != .lit or on.tag != .lit) return error.TypeError;
        const pl = store.lits.items[pn.aux];
        const ol = store.lits.items[on.aux];
        if (pl != .int or ol != .int) return error.TypeError;
        const addr: usize = @truncate(@as(u64, @bitCast(pl.int)));
        const off: usize = @intCast(ol.int);
        const buf: [*]const u8 = @ptrFromInt(addr);
        return try store.int(@intCast(buf[off]));
    }
    // poke_byte : ecrit 1 byte a l'adresse + offset.
    if (std.mem.eql(u8, op, "poke_byte")) {
        if (args_snap.len != 3) {
            return error.ArityMismatch;
        }
        const pv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const ov = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const vv = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const pn = store.get(pv);
        const on = store.get(ov);
        const vn = store.get(vv);
        if (pn.tag != .lit or on.tag != .lit or vn.tag != .lit) return error.TypeError;
        const pl = store.lits.items[pn.aux];
        const ol = store.lits.items[on.aux];
        const vl = store.lits.items[vn.aux];
        if (pl != .int or ol != .int or vl != .int) return error.TypeError;
        const addr: usize = @truncate(@as(u64, @bitCast(pl.int)));
        const off: usize = @intCast(ol.int);
        const val: u8 = @intCast(@as(u64, @bitCast(vl.int)) & 0xFF);
        const buf: [*]u8 = @ptrFromInt(addr);
        buf[off] = val;
        return try store.unitLit();
    }
    // memset : remplit une zone.
    if (std.mem.eql(u8, op, "memset")) {
        if (args_snap.len != 3) {
            return error.ArityMismatch;
        }
        const pv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const vv = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const lv = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const pn = store.get(pv);
        const vn = store.get(vv);
        const ln = store.get(lv);
        if (pn.tag != .lit or vn.tag != .lit or ln.tag != .lit) return error.TypeError;
        const pl = store.lits.items[pn.aux];
        const vl = store.lits.items[vn.aux];
        const ll = store.lits.items[ln.aux];
        if (pl != .int or vl != .int or ll != .int) return error.TypeError;
        const addr: usize = @truncate(@as(u64, @bitCast(pl.int)));
        const val: u8 = @intCast(@as(u64, @bitCast(vl.int)) & 0xFF);
        const len: usize = @intCast(ll.int);
        const buf: [*]u8 = @ptrFromInt(addr);
        @memset(buf[0..len], val);
        return try store.unitLit();
    }

    // TEST TEMPORAIRE : déléguer string_substring à la définition Heaven.
    if (std.mem.eql(u8, op, "string_substring")) {
        const fn_def = engine.fns.get(op) orelse return error.UnknownSymbol;
        _ = fn_def;
        return engine.evalFunction(env, op, args_snap);
    }

    if (std.mem.eql(u8, op, "string_length")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const sv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const sn = store.get(sv);
        if (sn.tag != .lit) return error.TypeError;
        const sl = store.lits.items[sn.aux];
        if (sl != .str) return error.TypeError;
        const s = store.interner.resolve(sl.str);
        return try store.int(@intCast(s.len));
    }
    // ═══ string_concat + int_to_string (D17-2) ═══
    if (std.mem.eql(u8, op, "string_concat")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const av = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const bv = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const an = store.get(av);
        const bn = store.get(bv);
        if (an.tag != .lit or bn.tag != .lit) return error.TypeError;
        const al = store.lits.items[an.aux];
        const bl = store.lits.items[bn.aux];
        if (al != .str or bl != .str) return error.TypeError;
        const a_s = store.interner.resolve(al.str);
        const b_s = store.interner.resolve(bl.str);
        const joined = try std.mem.concat(engine.allocator, u8, &.{ a_s, b_s });
        defer engine.allocator.free(joined);
        const sym = try store.interner.intern(joined);
        return try store.lit(.{ .str = sym });
    }
    // str_eq a b : egalite de CONTENU de deux chaines (meme semantique que la
    // primitive MIR `__streq`, QBE et WASM).
    if (std.mem.eql(u8, op, "str_eq")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const av = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const bv = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const an = store.get(av);
        const bn = store.get(bv);
        if (an.tag != .lit or bn.tag != .lit) return error.TypeError;
        const al = store.lits.items[an.aux];
        const bl = store.lits.items[bn.aux];
        if (al != .str or bl != .str) return error.TypeError;
        return try store.lit(.{ .boolean = std.mem.eql(u8, store.interner.resolve(al.str), store.interner.resolve(bl.str)) });
    }
    // int_eq a b : egalite de deux ENTIERS. Le programmeur garantit le type : le MIR peut alors
    // compiler une comparaison de registres sans deviner (cf. `==` entre valeurs de type inconnu,
    // refuse en natif). Deux chaines ou deux valeurs du tas sont une erreur de type : utiliser str_eq.
    if (std.mem.eql(u8, op, "int_eq")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const av = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const bv = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const an = store.get(av);
        const bn = store.get(bv);
        if (an.tag != .lit or bn.tag != .lit) return error.TypeError;
        const al = store.lits.items[an.aux];
        const bl = store.lits.items[bn.aux];
        if (al != .int or bl != .int) return error.TypeError;
        return try store.lit(.{ .boolean = al.int == bl.int });
    }
    if (std.mem.eql(u8, op, "int_to_string")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const n = store.get(v);
        if (n.tag != .lit) return error.TypeError;
        const l = store.lits.items[n.aux];
        if (l != .int) return error.TypeError;
        const s = try std.fmt.allocPrint(engine.allocator, "{d}", .{l.int});
        defer engine.allocator.free(s);
        const sym = try store.interner.intern(s);
        return try store.lit(.{ .str = sym });
    }

    // ═══ RAW SYSCALL — court-circuite Zig std (Path A) ═══
    // (raw_syscall n a1 a2 a3) → syscall Linux, retourne le résultat en Int.
    // (raw_syscall6 n a1 a2 a3 a4 a5 a6) → variante 6 args.
    //
    // Note : les args sont convertis en i64 (getInt), puis en usize
    // par @bitCast — ce qui accepte les valeurs "négatives" comme
    // fd = -1 (mmap, AT_FDCWD).
    if (std.mem.eql(u8, op, "raw_syscall")) {
        if (comptime platform.target.os != .linux) return error.UnknownSymbol;
        if (args_snap.len != 4) return error.ArityMismatch;
        var vals: [4]i64 = undefined;
        for (args_snap, 0..) |a, i| {
            markArgDone(engine, i);
            const ev = try evaluate(store, env, engine, a, depth + 1);
            const node = store.get(ev);
            if (node.tag != .lit) {
                return error.TypeError;
            }
            const l = store.lits.items[node.aux];
            if (l != .int) {
                return error.TypeError;
            }
            vals[i] = l.int;
        }
        // 2026-10-28 (règle plateforme) : délègue à platform.intrinsics.
        // std.os.linux.syscall3 reste dans src/platform/ uniquement.
        const r = platform.intrinsics.rawSyscall(
            @bitCast(vals[0]),
            3,
            .{ @bitCast(vals[1]), @bitCast(vals[2]), @bitCast(vals[3]), 0, 0, 0 },
        );
        return try store.int(r);
    }
    if (std.mem.eql(u8, op, "raw_syscall6")) {
        if (comptime platform.target.os != .linux) return error.UnknownSymbol;
        if (args_snap.len != 7) return error.ArityMismatch;
        var vals: [7]i64 = undefined;
        for (args_snap, 0..) |a, i| {
            markArgDone(engine, i);
            const ev = try evaluate(store, env, engine, a, depth + 1);
            const node = store.get(ev);
            if (node.tag != .lit) {
                return error.TypeError;
            }
            const l = store.lits.items[node.aux];
            if (l != .int) {
                return error.TypeError;
            }
            vals[i] = l.int;
        }
        // 2026-10-28 : délègue à platform.intrinsics.
        const r = platform.intrinsics.rawSyscall(
            @bitCast(vals[0]),
            6,
            .{ @bitCast(vals[1]), @bitCast(vals[2]), @bitCast(vals[3]),
               @bitCast(vals[4]), @bitCast(vals[5]), @bitCast(vals[6]) },
        );
        return try store.int(r);
    }

    // ═══ 0. CONSTRUCTEURS ═══
    if (engine.fns.get(op)) |fn_def| {
        //platform.dbg("[ctor-branch] op='{s}' clauses={d} ctor_arity={?d} args_snap.len={d}\n", .{ op, fn_def.num_clauses, fn_def.ctor_arity, args_snap.len });

        if (fn_def.ctor_arity) |arity| {
            if (args_snap.len != arity) {
                platform.debug.print("--> ArityMismatch: attendu {d}, reçu {d}\n", .{ arity, args_snap.len });
                return error.ArityMismatch;
            }
            const op_sym = store.interner.lookup(op) orelse return error.UnknownSymbol;
            const op_id = try store.symId(op_sym);
            if (args_snap.len == 0) return try store.apply(op_id, &.{});
            const evaled = try engine.allocator.alloc(Id, args_snap.len);
            defer engine.allocator.free(evaled);
            for (args_snap, 0..) |a, i| {
                markArgDone(engine, i);
                evaled[i] = try evaluate(store, env, engine, a, depth + 1);
            }
            return try store.apply(op_id, evaled);
        } else {
            //platform.dbg("[ctor-branch] op='{s}' NOT IN FNS MAP\n", .{op});
        }
    }

    // ═══ DISPATCH ENV : head lié à une fonction ou expression ═══
    if (store.interner.lookup(op)) |op_sym| {
        if (env.get(op_sym)) |bound| {
            const bound_node = store.get(bound);

            // Cas 0 : symbole lié à un MAGIC (ex. k bindé à __handle_rec_k).
            //   (k 0) -> evalMagic(__handle_rec_k, [0]).
            //   Indispensable pour handle-rec : le handler reçoit k comme
            //   un argument, qui est un symbole magic.
            if (bound_node.tag == .sym) {
                const target = store.interner.resolve(bound_node.payload);
                if (isMagicSymbol(target)) {
                    return evalMagic(store, env, engine, target, args, depth);
                }
            }

            // Cas 1 : symbole lié à un autre symbole de fonction connue
            //   map inc → f = inc_sym → dispatch vers evalFunction("inc")
            if (bound_node.tag == .sym) {
                const target = store.interner.resolve(bound_node.payload);
                if (engine.fns.get(target) != null) {
                    // TCO alias : décidé dans evaluate(.apply) via la spine
                    return engine.evalFunction(env, target, args_snap);
                }
            }

            // Cas 2 : symbole lié à une expression (ex : >>> produit un apply)
            //   map (inc >>> dbl) → f = apply(>>>, [inc, dbl])
            //   → on reconstruit apply(f, args_snap) et on laisse evaluate gérer
            if (bound_node.tag == .apply or bound_node.tag == .lambda) {
                const new_apply = try store.apply(bound, args_snap);
                return evaluate(store, env, engine, new_apply, depth + 1);
            }
        }
    }

    // ═══ `>>>` : composition de fonctions ═══
    // f >>> g = \__pipe_x -> g (f __pipe_x)
    if (std.mem.eql(u8, op, ">>>")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const f = args_snap[0];
        const g = args_snap[1];
        const x_sym_id = try store.sym("__pipe_x");
        const fx = try store.apply(f, &.{x_sym_id});
        const gfx = try store.apply(g, &.{fx});
        return try store.lambdaNative(&.{"__pipe_x"}, gfx);
    }

    // ENV-BOUND LAMBDA — EN PREMIER, avant tout autre check
    // (récursion locale : (let fact (lambda n ...) (fact 5)))
    if (args_snap.len == 1) {
        if (store.interner.lookup(op)) |op_sym| {
            if (env.get(op_sym)) |bound| {
                const bound_node = store.get(bound);
                if (bound_node.tag == .lambda) {
                    // Evaluating the argument can reallocate store.pool.
                    const lam_body = try store.snapshotArgs(
                        engine.allocator,
                        bound_node.span_a.slice(store.pool.items),
                    );
                    defer engine.allocator.free(lam_body);
                    if (lam_body.len == 1) {
                        const arg_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
                        try env.put(bound_node.payload, arg_val);
                        // (defer delete retiré : thunk)
                        return evaluate(store, env, engine, lam_body[0], depth + 1);
                    }
                }
                // NOUVEAU : symbole lié à un autre symbole de fonction
                if (bound_node.tag == .sym) {
                    const target = store.interner.resolve(bound_node.payload);
                    if (engine.fns.get(target) != null) {
                        // TCO alias : décidé dans evaluate(.apply) via la spine
                        return engine.evalFunction(env, target, args_snap);
                    }
                }
            }
        }
    }

    // ═══ MACROS ═══
    if (store.interner.lookup(op)) |op_sym| {
        if (engine.macros.get(op_sym)) |m| {
            // Macro expansion may append to Store.pool; own params before descending.
            const params = try store.snapshotArgs(
                engine.allocator,
                m.params_span.slice(store.pool.items),
            );
            defer engine.allocator.free(params);
            if (args_snap.len != params.len) {
                platform.debug.print("--> ArityMismatch: attendu {d}, reçu {d}\n", .{ params.len, args_snap.len });
                return error.ArityMismatch;
            }
            const expansion = try expandMacro(store, engine.allocator, m.body, params, args_snap);
            return evaluate(store, env, engine, expansion, depth + 1);
        }
    }

    // ═══ 1. FONCTIONS UTILISATEUR — délégué à evalFunction ═══
    if (engine.fns.get(op)) |fn_def| {
        if (fn_def.num_clauses > 0 and fn_def.ctor_arity == null) {
            // TCO : décidé dans evaluate(.apply) via la spine de queue
            return engine.evalFunction(env, op, args_snap);
        }
    }

    if (std.mem.eql(u8, op, "derive")) {
        if (args_snap.len != 1) {
            platform.debug.print("--> ArityMismatch: attendu {d}, reçu {d}\n", .{ 1, args_snap.len });
            return error.ArityMismatch;
        }
        const expr_str = try expr.toString(store, args_snap[0], engine.allocator);
        defer engine.allocator.free(expr_str);
        return try engine.vtable.deriveId(engine.heaven_ctx, expr_str, "x");
    }
    if (std.mem.eql(u8, op, "integrate")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const expr_str = try expr.toString(store, args_snap[0], engine.allocator);
        defer engine.allocator.free(expr_str);
        return try engine.vtable.integrateId(engine.heaven_ctx, expr_str, "x");
    }
    if (std.mem.eql(u8, op, "solve")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const expr_str = try expr.toString(store, args_snap[0], engine.allocator);
        defer engine.allocator.free(expr_str);
        return try engine.vtable.solveId(engine.heaven_ctx, expr_str, "x");
    }
    if (std.mem.eql(u8, op, "expand")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const expr_str = try expr.toString(store, args_snap[0], engine.allocator);
        defer engine.allocator.free(expr_str);
        return try engine.vtable.expandId(engine.heaven_ctx, expr_str);
    }
    if (std.mem.eql(u8, op, "simplify")) {
        if (args_snap.len != 1) {
            platform.debug.print("--> ArityMismatch: attendu {d}, reçu {d}\n", .{ 1, args_snap.len });
            return error.ArityMismatch;
        }
        const expr_str = try expr.toString(store, args_snap[0], engine.allocator);
        defer engine.allocator.free(expr_str);
        const result_str = try engine.vtable.simplify(engine.heaven_ctx, expr_str);
        defer engine.allocator.free(result_str);
        const result_id = try engine.vtable.parse(engine.heaven_ctx, result_str);
        return result_id;
    }

    // ═══ 2. OPÉRATEURS MAGIQUES ═══
    if (std.mem.eql(u8, op, "if")) {
        if (args_snap.len != 3) {
            // Diagnostic : la cause la plus frequente est une branche
            // multi-mot non parenthesee. Le parser S-expr splitte sur
            // les espaces, donc `if c\n  let x = 5 in y\n  z`
            // devient `if c let x = 5 in y z` (8 args).
            platform.debug.print(
                "[if] ArityMismatch : {d} args (attendu 3). "
                ++ "Cause probable : branche multi-mot non parenthesee.\n"
                ++ "  Exemple correct : if (cond) (let x v body) else_branch\n",
                .{args_snap.len},
            );
            return error.ArityMismatch;
        }
        markArgDone(engine, 0);
        const cond = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cond_node = store.get(cond);
        if (cond_node.tag != .lit) return error.TypeError;
        const lit = store.lits.items[cond_node.aux];
        if (lit != .boolean) return error.TypeError;
        if (lit.boolean) {
            markArgDone(engine, 1);
            return evaluate(store, env, engine, args_snap[1], depth + 1);
        } else {
            markArgDone(engine, 2);
            return evaluate(store, env, engine, args_snap[2], depth + 1);
        }
    }
    if (std.mem.eql(u8, op, "seq") or std.mem.eql(u8, op, "block")) {
        var last: Id = undefined;
        for (args_snap, 0..) |arg, i| {
            markArgDone(engine, i);
            last = try evaluate(store, env, engine, arg, depth + 1);
        }
        return last;
    }
    if (std.mem.eql(u8, op, "tuple")) {
        const new_span = try store.reserveSpan(args_snap.len);
        for (0..args_snap.len) |i| {
            markArgDone(engine, i);
            store.pool.items[new_span.start + i] = try evaluate(store, env, engine, args_snap[i], depth + 1);
        }
        const sym = try store.interner.intern("tuple");
        const sym_node = try store.addNode(.{ .tag = .sym, .payload = sym, .aux = 0, .span_a = Span.EMPTY, .span_b = Span.EMPTY });
        const apply_span = try store.reserveSpan(1 + args_snap.len);
        store.pool.items[apply_span.start] = sym_node;
        @memcpy(store.pool.items[apply_span.start + 1 .. apply_span.start + 1 + args_snap.len], store.pool.items[new_span.start .. new_span.start + args_snap.len]);
        return store.addNode(.{ .tag = .apply, .payload = sym_node, .aux = 0, .span_a = apply_span, .span_b = Span.EMPTY });
    }

    // ═══ 3. ACTEURS : send et state ═══
    if (std.mem.eql(u8, op, "send")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const actor_id_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const msg_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const actor_node = store.get(actor_id_val);
        if (actor_node.tag != .lit) return error.ActorIdNotLiteral;
        const actor_id_lit = store.lits.items[actor_node.aux];
        if (actor_id_lit != .int) return error.ActorIdNotLiteral;
        const actor_id_u32: u32 = @intCast(actor_id_lit.int);
        const actor_ptr0 = engine.actors.getPtr(actor_id_u32) orelse return error.ActorNotFound;
        const handler_id = actor_ptr0.handler;
        const state_id = actor_ptr0.state;
        const handler_node = store.get(handler_id);

        if (handler_node.tag == .sym) {
            const handler_name = store.interner.resolve(handler_node.payload);
            if (engine.fns.get(handler_name)) |fn_def| {
                if (fn_def.num_clauses > 0) {
                    const clause = fn_def.clauses[0];

                    // CORRECTION : Créer un nouvel environnement isolé pour l'acteur
                    var new_env = try Env.create(env.allocator);
                    defer new_env.unref();
                    var it = env.bindings.iterator();
                    while (it.next()) |entry| {
                        try new_env.put(entry.key_ptr.*, entry.value_ptr.*);
                    }

                    if (clause.num_patterns >= 1) {
                        const p1 = store.get(clause.patterns[0]);
                        if (p1.tag == .sym) try new_env.put(p1.payload, state_id);
                    }
                    if (clause.num_patterns >= 2) {
                        const p2 = store.get(clause.patterns[1]);
                        if (p2.tag == .sym) try new_env.put(p2.payload, msg_val);
                    }
                    const new_state = try evaluate(store, new_env, engine, clause.body, depth + 1);
                    // Re-getPtr : evaluate peut creer des acteurs (HashMap realloc).
                    if (engine.actors.getPtr(actor_id_u32)) |p2| {
                        p2.state = new_state;
                    }
                    // platform.dbg("[DEBUG SEND] actor state updated to: {d}\n", .{actor_ptr.state});
                    return new_state;
                }
            }
        } else if (handler_node.tag == .lambda) {
            var new_env = try Env.create(env.allocator);
            defer new_env.unref();
            var it = env.bindings.iterator();
            while (it.next()) |entry| {
                try new_env.put(entry.key_ptr.*, entry.value_ptr.*);
            }
            var current_handler = handler_id;
            const args_to_bind = [_]Id{ state_id, msg_val };
            for (args_to_bind) |arg_val| {
                const h_node = store.get(current_handler);
                if (h_node.tag == .lambda) {
                    try new_env.put(h_node.payload, arg_val);
                    const body_span = h_node.span_a.slice(store.pool.items);
                    if (body_span.len > 0) current_handler = body_span[0];
                }
            }
            const new_state = try evaluate(store, new_env, engine, current_handler, depth + 1);
            if (engine.actors.getPtr(actor_id_u32)) |p2| {
                p2.state = new_state;
            }
            return new_state;
        }
        return error.HandlerFailed;
    }
    // ═══ PROTOTYPE 1 CONCURRENCE : spawn / tell / recv ═══
    // Voir docs/spec/_concurrency.md. Modèle minimal : un process
    // est une mailbox FIFO. Pas de handler, pas de scheduler, pas
    // de distribution. Sert à valider que les 3 primitives
    // composables fonctionnent ensemble.

    if (std.mem.eql(u8, op, "spawn")) {
        // spawn(handler_fn, init_state) → pid
        // Prototype 2-lite : on stocke handler + state. run(pid)
        // les consomme pour traiter la mailbox.
        if (args_snap.len != 2) return error.ArityMismatch;
        const handler_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const init_val = try evaluate(store, env, engine, args_snap[1], depth + 1);

        const pid = engine.next_process_id;
        const following_pid = try checkedFollowingProcessId(pid);
        // Commit the monotone ID only after insertion succeeds. Overflow and
        // allocation failure therefore leave the process table and counter intact.
        try engine.processes.put(engine.allocator, pid, .{
            .handler = handler_val,
            .state = init_val,
        });
        engine.next_process_id = following_pid;
        return try store.int(@intCast(pid));
    }

    if (std.mem.eql(u8, op, "tell")) {
        // tell(pid, msg) → msg (dépose dans la mailbox du process)
        if (args_snap.len != 2) return error.ArityMismatch;
        const pid_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const msg_val = try evaluate(store, env, engine, args_snap[1], depth + 1);

        const pid_node = store.get(pid_val);
        if (pid_node.tag != .lit) return error.ActorIdNotLiteral;
        const pid_lit = store.lits.items[pid_node.aux];
        if (pid_lit != .int) return error.ActorIdNotLiteral;

        const proc = engine.processes.getPtr(@intCast(pid_lit.int)) orelse
            return error.ProcessNotFound;
        try proc.enqueue(engine.allocator, msg_val);
        // MPST : si msg = literal string, append a la trace.
        const msg_node = store.get(msg_val);
        if (msg_node.tag == .lit) {
            const ml = store.lits.items[msg_node.aux];
            if (ml == .str) try proc.trace.append(engine.allocator, ml.str);
        }
        return msg_val;
    }

    if (std.mem.eql(u8, op, "recv")) {
        // recv(pid) → msg (pop la prochaine valeur de la mailbox)
        if (args_snap.len != 1) return error.ArityMismatch;
        const pid_val = try evaluate(store, env, engine, args_snap[0], depth + 1);

        const pid_node = store.get(pid_val);
        if (pid_node.tag != .lit) return error.ActorIdNotLiteral;
        const pid_lit = store.lits.items[pid_node.aux];
        if (pid_lit != .int) return error.ActorIdNotLiteral;

        const proc = engine.processes.getPtr(@intCast(pid_lit.int)) orelse
            return error.ProcessNotFound;
        const m = proc.dequeue() orelse return error.MailboxEmpty;
        // MPST : si le message poppe est un literal string, append.
        const m_node = store.get(m);
        if (m_node.tag == .lit) {
            const ml = store.lits.items[m_node.aux];
            if (ml == .str) try proc.trace.append(engine.allocator, ml.str);
        }
        return m;
    }

    if (std.mem.eql(u8, op, "is_str")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const node = store.get(v);
        if (node.tag != .lit) return try store.boolean(false);
        const l = store.lits.items[node.aux];
        return try store.boolean(l == .str);
    }

    if (std.mem.eql(u8, op, "@hole")) return try store.int(-1);

    // ═══ TDD : is_hole / assert_no_hole ═══
    if (std.mem.eql(u8, op, "@is_hole")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const n = store.get(v);
        if (n.tag != .lit) return try store.boolean(false);
        const l = store.lits.items[n.aux];
        if (l != .int) return try store.boolean(false);
        return try store.boolean(l.int == -1);
    }

    if (std.mem.eql(u8, op, "@assert_no_hole")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const v = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const n = store.get(v);
        if (n.tag == .lit) {
            const l = store.lits.items[n.aux];
            if (l == .int and l.int == -1) return error.UnfilledHole;
        }
        return v;
    }

    // ═══ O2.0 : link / trap_exit / is_alive / exit ═══
    if (std.mem.eql(u8, op, "is_alive")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const pid_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const pid_node = store.get(pid_val);
        if (pid_node.tag != .lit) return error.ActorIdNotLiteral;
        const pid_lit = store.lits.items[pid_node.aux];
        if (pid_lit != .int) return error.ActorIdNotLiteral;
        const proc = engine.processes.getPtr(@intCast(pid_lit.int)) orelse
            return try store.boolean(false);
        return try store.boolean(proc.alive);
    }

    if (std.mem.eql(u8, op, "trap_exit")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const pid_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const flag_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const pid_node = store.get(pid_val);
        if (pid_node.tag != .lit) return error.ActorIdNotLiteral;
        const pid_lit = store.lits.items[pid_node.aux];
        if (pid_lit != .int) return error.ActorIdNotLiteral;
        const flag_node = store.get(flag_val);
        if (flag_node.tag != .lit) return error.TypeError;
        const flag_lit = store.lits.items[flag_node.aux];
        if (flag_lit != .boolean) return error.TypeError;
        const proc = engine.processes.getPtr(@intCast(pid_lit.int)) orelse
            return error.ProcessNotFound;
        proc.trap_exit = flag_lit.boolean;
        return try store.unitLit();
    }

    if (std.mem.eql(u8, op, "link")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        const a_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const b_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const a_node = store.get(a_val);
        if (a_node.tag != .lit) return error.ActorIdNotLiteral;
        const a_lit = store.lits.items[a_node.aux];
        if (a_lit != .int) return error.ActorIdNotLiteral;
        const b_node = store.get(b_val);
        if (b_node.tag != .lit) return error.ActorIdNotLiteral;
        const b_lit = store.lits.items[b_node.aux];
        if (b_lit != .int) return error.ActorIdNotLiteral;
        const a_id: u32 = @intCast(a_lit.int);
        const b_id: u32 = @intCast(b_lit.int);
        {
            const pa = engine.processes.getPtr(a_id) orelse return error.ProcessNotFound;
            var has_b = false;
            for (pa.links.items) |x| {
                if (x == b_id) { has_b = true; break; }
            }
            if (!has_b) try pa.links.append(engine.allocator, b_id);
        }
        {
            const pb = engine.processes.getPtr(b_id) orelse return error.ProcessNotFound;
            var has_a = false;
            for (pb.links.items) |x| {
                if (x == a_id) { has_a = true; break; }
            }
            if (!has_a) try pb.links.append(engine.allocator, a_id);
        }
        return try store.unitLit();
    }

    if (std.mem.eql(u8, op, "exit")) {
        if (args_snap.len < 1 or args_snap.len > 2) return error.ArityMismatch;
        const pid_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        var reason_code: u8 = 0;
        if (args_snap.len == 2) {
            const r_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
            const r_node = store.get(r_val);
            if (r_node.tag == .lit) {
                const r_lit = store.lits.items[r_node.aux];
                if (r_lit == .int and r_lit.int != 0) reason_code = 1;
            }
        }
        const pid_node = store.get(pid_val);
        if (pid_node.tag != .lit) return error.ActorIdNotLiteral;
        const pid_lit = store.lits.items[pid_node.aux];
        if (pid_lit != .int) return error.ActorIdNotLiteral;

        var stack: std.ArrayListUnmanaged(u32) = .{};
        defer stack.deinit(engine.allocator);
        try stack.append(engine.allocator, @intCast(pid_lit.int));
        const exit_sym = try store.interner.intern("EXIT");
        const exit_marker = try store.lit(.{ .str = exit_sym });

        while (stack.items.len > 0) {
            const cur = stack.orderedRemove(stack.items.len - 1);
            const proc = engine.processes.getPtr(cur) orelse continue;
            if (!proc.alive) continue;
            proc.alive = false;
            proc.crash_reason = reason_code;

            var links_copy: std.ArrayListUnmanaged(u32) = .{};
            defer links_copy.deinit(engine.allocator);
            try links_copy.appendSlice(engine.allocator, proc.links.items);

            for (links_copy.items) |linked_id| {
                const linked = engine.processes.getPtr(linked_id) orelse continue;
                if (!linked.alive) continue;
                if (linked.trap_exit) {
                    // O2.4 : un seul message "EXIT". Le sup detecte via is_alive.
                    try linked.enqueue(engine.allocator, exit_marker);
                } else {
                    try stack.append(engine.allocator, linked_id);
                }
            }
        }
        return try store.unitLit();
    }

    if (std.mem.eql(u8, op, "run")) {
        // run(pid) → state final. Draine la mailbox en appelant le
        // handler (fn symbol) avec (state, msg) pour chaque message.
        // NON-PRÉEMPTIF : caller-driven, synchrone. Pour la
        // préemption, voir Prototype 3 (nécessite continuations).
        if (args_snap.len != 1) return error.ArityMismatch;
        const pid_val = try evaluate(store, env, engine, args_snap[0], depth + 1);

        const pid_node = store.get(pid_val);
        if (pid_node.tag != .lit) return error.ActorIdNotLiteral;
        const pid_lit = store.lits.items[pid_node.aux];
        if (pid_lit != .int) return error.ActorIdNotLiteral;

        const pid_u32: u32 = @intCast(pid_lit.int);
        const proc0 = engine.processes.getPtr(pid_u32) orelse
            return error.ProcessNotFound;
        if (!proc0.alive) return error.ProcessDead; // O2.0

        const handler_val = proc0.handler orelse return error.HandlerFailed;
        const handler_node = store.get(handler_val);
        if (handler_node.tag != .sym) return error.HandlerFailed;
        const handler_name = store.interner.resolve(handler_node.payload);
        const fn_def = engine.fns.get(handler_name) orelse return error.HandlerFailed;
        if (fn_def.num_clauses == 0) return error.HandlerFailed;
        const clause = fn_def.clauses[0];

        var current_state: expr.Id = proc0.state orelse 0;

        // Boucle : re-getPtr a chaque tour (evaluate peut creer des
        // processes, reallouant le HashMap).
        while (true) {
            const proc_cur = engine.processes.getPtr(pid_u32) orelse return error.ProcessNotFound;
            const msg_val = proc_cur.dequeue() orelse break;

            var new_env = try Env.create(engine.allocator);
            defer new_env.unref();
            var it_env = env.bindings.iterator();
            while (it_env.next()) |entry| {
                try new_env.put(entry.key_ptr.*, entry.value_ptr.*);
            }

            if (clause.num_patterns >= 1) {
                const p1 = store.get(clause.patterns[0]);
                if (p1.tag == .sym) try new_env.put(p1.payload, current_state);
            }
            if (clause.num_patterns >= 2) {
                const p2 = store.get(clause.patterns[1]);
                if (p2.tag == .sym) try new_env.put(p2.payload, msg_val);
            }

            // Preemptif : budget par message (10k reductions).
            // FIX 2026-10-27 : evaluer le body du handler avec new_env
            // (qui contient les bindings state/msg), PAS engine.env
            // (env global) — sinon UnboundVariable sur state/msg.
            const SAVED_ENV = engine.env;
            engine.env = new_env;
            const outcome = engine.evalWithBudget(clause.body, 10_000) catch |err| {
                engine.env = SAVED_ENV;
                // Erreur reelle : let it crash. Requeue le message pour
                // qu'un superviseur puisse le retraiter, et marque le
                // process comme crash. Pour l'instant : requeue + abort.
                if (engine.processes.getPtr(pid_u32)) |p_err| {
                    // Do not silently drop a message if front requeue itself fails.
                    p_err.requeueFront(engine.allocator, msg_val) catch |requeue_err| {
                        return requeue_err;
                    };
                }
                return err;
            };
            engine.env = SAVED_ENV;
            switch (outcome) {
                .done => |new_state| {
                    current_state = new_state;
                },
                .suspended => {
                    // Requeue le message au front (il n'a pas ete traite).
                    if (engine.processes.getPtr(pid_u32)) |p_sus| {
                        try p_sus.requeueFront(engine.allocator, msg_val);
                    }
                    // Sauve l'etat courant (avant ce message).
                    if (engine.processes.getPtr(pid_u32)) |p_sus| {
                        p_sus.state = current_state;
                    }
                    return current_state;
                },
            }
        }

        if (engine.processes.getPtr(pid_u32)) |p3| {
            p3.state = current_state;
        }
        return current_state;
    }

    // ═══ SCOPED EFFECTS (docs/spec/_effects.md) ═══
    // Synchrone, pas de continuation. `bracket`/`local`/`catch`
    // fournissent les primitives de portée (setup/teardown,
    // shadow local, rattrapage d'erreur) sans toucher au noyau.

    if (std.mem.eql(u8, op, "bracket")) {
        // bracket(setup, body, teardown) → résultat de body.
        // Évalue setup, puis body, puis teardown en sortie de portée
        // (succès, erreur ou suspension) afin de préserver la
        // composition avec handle_rec / SuspendRequested.
        if (args_snap.len != 3) {
            return error.ArityMismatch;
        }
        _ = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const body_res = evaluate(store, env, engine, args_snap[1], depth + 1);
        const teardown_res = evaluate(store, env, engine, args_snap[2], depth + 1);
        if (body_res) |val| {
            _ = try teardown_res;
            return val;
        } else |body_err| {
            if (teardown_res) |_| {
                return body_err;
            } else |td_err| {
                // Préserver SuspendRequested si l'un des deux a demandé
                // une suspension (en privilégiant body_err si SuspendRequested).
                if (body_err == error.SuspendRequested) return body_err;
                return td_err;
            }
        }
    }

    if (std.mem.eql(u8, op, "local")) {
        // local(name, val, body) → bind name := val, évalue body,
        // restaure le binding précédent (ou retire si absent).
        // `name` est un string lit ("x") ou un sym nu.
        if (args_snap.len != 3) {
            return error.ArityMismatch;
        }
        const name_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const bound_val = try evaluate(store, env, engine, args_snap[1], depth + 1);

        const name_node = store.get(name_val);
        var sym: ?expr.Sym = null;
        if (name_node.tag == .sym) {
            sym = name_node.payload;
        } else if (name_node.tag == .lit) {
            const lit = store.lits.items[name_node.aux];
            if (lit == .str) {
                sym = try store.interner.intern(store.interner.resolve(lit.str));
            }
        }
        if (sym == null) return error.InvalidInput;

        const sym_id = sym.?;
        const old_binding = env.get(sym_id);

        try env.put(sym_id, bound_val);
        defer {
            if (old_binding) |old| {
                env.put(sym_id, old) catch {};
            } else {
                env.delete(sym_id);
            }
        }

        return try evaluate(store, env, engine, args_snap[2], depth + 1);
    }

    if (std.mem.eql(u8, op, "catch")) {
        // catch(body, default) → résultat de body, ou résultat de
        // default si body lève une erreur runtime.
        // Ne capture jamais error.SuspendRequested : les continuations
        // / handle_rec / yield / @throw doivent pouvoir remonter.
        if (args_snap.len != 2) return error.ArityMismatch;
        const body_result = evaluate(store, env, engine, args_snap[0], depth + 1) catch |err| {
            if (err == error.SuspendRequested) return err;
            return try evaluate(store, env, engine, args_snap[1], depth + 1);
        };
        return body_result;
    }

    if (std.mem.eql(u8, op, "state")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const actor_id_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const actor_node = store.get(actor_id_val);
        if (actor_node.tag != .lit) return error.ActorIdNotLiteral;
        const actor_id_lit = store.lits.items[actor_node.aux];
        if (actor_id_lit != .int) return error.ActorIdNotLiteral;
        const actor_ptr = engine.actors.getPtr(@intCast(actor_id_lit.int)) orelse return error.ActorNotFound;
        // platform.dbg("[DEBUG STATE] returning state: {d}\n", .{actor_ptr.state});
        return actor_ptr.state;
    }

    // ═══ 3. EFFETS ALGÉBRIQUES : perform et handle ═══
    if (std.mem.eql(u8, op, "perform")) {
        // Mode handle-rec : capture au lieu d'executer le handler.
        // 3a-3b : pose une capture en vol et remonte via
        // SuspendRequested. Le handle_rec dont le prompt matche
        // traite la capture ; les autres propagent.
        if (engine.rec_ctx) |ctx| {
            if (args_snap.len < 2) return error.HandlerFailed;
            const v = try evaluate(store, env, engine, args_snap[1], depth + 1);
            // A3B2D : capture la pile jusqu'au prompt du handler.
            var cont: ?continuation.Continuation = null;
            if (engine.capturing) {
                cont = continuation.captureCont(
                    &engine.capture_stack,
                    ctx.prompt,
                    engine.allocator,
                ) catch null;
            }
            engine.pending_capture = PendingCapture{
                .kind = .perform,
                .handler = ctx.handler,
                .value = v,
                .prompt = ctx.prompt,
                .cont = cont,
            };
            return error.SuspendRequested;
        }
        if (engine.green_mode) engine.green_call_count += 1;

        // 1. Toujours évaluer le dernier argument (exposé à un handle
        //    éventuel via last_performed, mécanisme one-shot existant).
        var last_val: ?expr.Id = null;
        if (args_snap.len > 1) {
            last_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
            engine.last_performed = last_val;
        }

        // 2. Si pas dans un handle explicite et qu'un handler IO est
        //    installé : dispatcher sur le label.
        if (!engine.in_handle) {
            if (engine.io_handler) |handler| {
                if (args_snap.len > 0) {
                    const label_node = store.get(args_snap[0]);
                    if (label_node.tag == .lit) {
                        const lit = store.lits.items[label_node.aux];
                        if (lit == .str) {
                            const label = store.interner.resolve(lit.str);
                            if (try handler(store, label, last_val)) |result| {
                                return result;
                            }
                        }
                    }
                }
            }
        }

        // 3. Fallback : comportement historique.
        return last_val orelse args_snap[0];
    }

    if (std.mem.eql(u8, op, "handle")) {
        const old_mode = engine.green_mode;
        engine.green_mode = true;
        engine.green_call_count = 0;
        const old_performed = engine.last_performed;
        engine.last_performed = null;
        const old_in_handle = engine.in_handle;
        engine.in_handle = true;

        const result = evaluate(store, env, engine, args_snap[0], depth + 1) catch |err| {
            engine.green_mode = old_mode;
            engine.last_performed = old_performed;
            engine.in_handle = old_in_handle;
            return err;
        };

        const performed = engine.last_performed;
        engine.green_mode = old_mode;
        engine.last_performed = old_performed;
        engine.in_handle = old_in_handle;

        if (performed) |val| {
            if (args_snap.len > 1) {
                const call_id = try store.apply(args_snap[1], &.{val});
                return evaluate(store, env, engine, call_id, depth + 1);
            }
        }
        return result;
    }

    // ═══ HEAVEN-IN-HEAVEN : CAPS & ECOSYSTEM MAGICS ═══

    // HEAVEN:CAPS_V2 — cap_acquire reel
    if (std.mem.eql(u8, op, "cap_acquire")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const scope_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const scope_node = store.get(scope_val);
        if (scope_node.tag != .lit) return error.TypeError;
        const scope_lit = store.lits.items[scope_node.aux];
        if (scope_lit != .str) return error.TypeError;
        const scope = store.interner.resolve(@intCast(scope_lit.str));
        debugPrint("[cap_acquire] trace scope={s}\n", .{scope});
        const i = std.mem.indexOfScalar(u8, scope, ':');
        var kind_s: []const u8 = scope;
        var resource: []const u8 = "";
        if (i) |ii| {
            if (std.mem.indexOfScalarPos(u8, scope, ii + 1, ':')) |jj| {
                kind_s = scope[0..jj];
                resource = scope[jj + 1 ..];
            }
        }
        const kind = parseCapKind(kind_s) orelse return error.InvalidInput;
        // Idempotent : meme (kind, resource) -> meme id (2026-10-27).
        var key_buf: [512]u8 = undefined;
        const key = std.fmt.bufPrint(&key_buf, "{d}:{s}", .{ @intFromEnum(kind), resource }) catch return error.InvalidInput;
        if (engine.cap_cache.get(key)) |cached_id| {
            return try store.lit(.{ .int = @intCast(cached_id) });
        }
        // Never wrap a capability ID: reuse could alias a stale handle.
        if (engine.next_cap_id == std.math.maxInt(u32)) return error.InvalidInput;
        const id = engine.next_cap_id;
        const resource_copy = try engine.allocator.dupe(u8, resource);
        errdefer engine.allocator.free(resource_copy);
        const key_copy = try engine.allocator.dupe(u8, key);
        errdefer engine.allocator.free(key_copy);
        // Allocate the return value before publishing either map entry, so
        // no fallible operation remains after the transaction commits.
        const handle_value = try store.lit(.{ .int = @intCast(id) });

        // Publish the capability and cache entry as one logical transaction.
        // If the second map insertion fails, remove the first entry; the
        // errdefers above release the owned resource and cache key.
        try engine.capabilities.put(engine.allocator, id, .{
            .kind = kind,
            .resource = resource_copy,
        });
        errdefer _ = engine.capabilities.fetchRemove(id);
        try engine.cap_cache.put(engine.allocator, key_copy, id);

        engine.next_cap_id += 1;
        return handle_value;
    }

    if (std.mem.eql(u8, op, "@egraph_snapshot")) {
        // No real E-Graph snapshot is wired into Engine yet. Validate the
        // capability, then fail closed instead of returning fabricated data.
        if (args_snap.len != 1) return error.ArityMismatch;
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32))
            return error.TypeError;
        try checkCap(engine, @intCast(cap_lit.int), .egraph_snapshot, "");
        return error.NotSupported;
    }


    // HEAVEN:MAGIC_NET_CONNECT — client TCP
    if (std.mem.eql(u8, op, "@net_socket")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 1) return error.ArityMismatch;
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        try checkCap(engine, @intCast(cap_lit.int), .net_socket_tcp, "");
        const fd = platform.net.socketTcp();
        if (fd < 0) return try store.lit(.{ .int = -1 });
        const handle = engine.registerTcpSocket(fd, .unbound, "") catch {
            platform.net.close(fd);
            return error.OutOfMemory;
        };
        return try store.lit(.{ .int = @intCast(handle) });
    }

    // HEAVEN:MAGIC_UDP
    // 1-arg (dummy ignore) pour eviter le strip parser des 0-arg magics
    if (std.mem.eql(u8, op, "@net_socket_udp")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 1) return error.ArityMismatch;
        const cv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cn = store.get(cv);
        if (cn.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cn.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        try checkCap(engine, @intCast(cap_lit.int), .net_socket_udp, "");
        const fd = platform.net.socketUdp();
        return try store.lit(.{ .int = fd });
    }

    if (std.mem.eql(u8, op, "@net_sendto")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 5) return error.ArityMismatch;
        const cv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cn = store.get(cv);
        if (cn.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cn.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        const fd_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const ip_val = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const port_val = try evaluate(store, env, engine, args_snap[3], depth + 1);
        const data_val = try evaluate(store, env, engine, args_snap[4], depth + 1);
        const fd_node = store.get(fd_val);
        const ip_node = store.get(ip_val);
        const port_node = store.get(port_val);
        const data_node = store.get(data_val);
        if (fd_node.tag != .lit or ip_node.tag != .lit or port_node.tag != .lit or data_node.tag != .lit)
            return error.TypeError;
        const fd_lit = store.lits.items[fd_node.aux];
        const ip_lit = store.lits.items[ip_node.aux];
        const port_lit = store.lits.items[port_node.aux];
        const data_lit = store.lits.items[data_node.aux];
        if (fd_lit != .int or ip_lit != .str or port_lit != .int or data_lit != .str) return error.TypeError;
        if (port_lit.int <= 0 or port_lit.int > std.math.maxInt(u16)) return error.TypeError;
        const fd: i64 = fd_lit.int;
        const ip_str = store.interner.resolve(@intCast(ip_lit.str));
        const data_str = store.interner.resolve(@intCast(data_lit.str));
        const port: u16 = @intCast(port_lit.int);
        const resource = try std.fmt.allocPrint(engine.allocator, "{s}:{d}", .{ ip_str, port });
        defer engine.allocator.free(resource);
        try checkCap(engine, @intCast(cap_lit.int), .net_sendto, resource);
        const n = platform.net.sendtoUdp(fd, ip_str, port, data_str);
        return try store.lit(.{ .int = n });
    }

    if (std.mem.eql(u8, op, "@net_recvfrom")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 2) return error.ArityMismatch;
        const cv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cn = store.get(cv);
        if (cn.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cn.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        try checkCap(engine, @intCast(cap_lit.int), .net_recvfrom, "");
        const fd_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const fd_node = store.get(fd_val);
        if (fd_node.tag != .lit) return error.TypeError;
        const fd_lit = store.lits.items[fd_node.aux];
        if (fd_lit != .int) return error.TypeError;
        const fd: i64 = fd_lit.int;

        // Buffer 4096 bytes, retourne la string (tronquee a n)
        var buf: [4096]u8 = undefined;
        const n = platform.net.recvfromUdp(fd, &buf);
        if (n < 0) return try store.unitLit();
        const s_sym = try store.interner.intern(buf[0..@intCast(n)]);
        return try store.lit(.{ .str = s_sym });
    }

    // HEAVEN:MAGIC_TIMEOUT
    if (std.mem.eql(u8, op, "@net_set_timeout")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 3) return error.ArityMismatch;
        const cv = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cn = store.get(cv);
        if (cn.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cn.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        try checkCap(engine, @intCast(cap_lit.int), .net_set_timeout, "");
        const fd_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const sec_val = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const fd_node = store.get(fd_val);
        const sec_node = store.get(sec_val);
        if (fd_node.tag != .lit or sec_node.tag != .lit) return error.TypeError;
        const fd_lit = store.lits.items[fd_node.aux];
        const sec_lit = store.lits.items[sec_node.aux];
        if (fd_lit != .int or sec_lit != .int) return error.TypeError;
        if (fd_lit.int < 0) return error.InvalidInput;
        const ns = try timeoutSecondsToNs(sec_lit.int);
        if (ns > 0) platform.net.setRecvTimeout(fd_lit.int, ns);
        return try store.unitLit();
    }

    if (std.mem.eql(u8, op, "@net_connect")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 3) return error.ArityMismatch;
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        const ip_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const port_val = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const ip_node = store.get(ip_val);
        const port_node = store.get(port_val);
        if (ip_node.tag != .lit or port_node.tag != .lit) return error.TypeError;
        const ip_lit = store.lits.items[ip_node.aux];
        const port_lit = store.lits.items[port_node.aux];
        if (ip_lit != .str or port_lit != .int) return error.TypeError;
        const ip_str = store.interner.resolve(@intCast(ip_lit.str));
        if (port_lit.int <= 0 or port_lit.int > std.math.maxInt(u16)) return error.TypeError;
        const port: u16 = @intCast(port_lit.int);
        const resource = try std.fmt.allocPrint(engine.allocator, "{s}:{d}", .{ ip_str, port });
        defer engine.allocator.free(resource);
        try checkCap(engine, @intCast(cap_lit.int), .net_connect, resource);
        const fd = platform.net.connectTcp(ip_str, port) catch return try store.lit(.{ .int = -1 });
        const handle = engine.registerTcpSocket(fd, .connected, resource) catch {
            platform.net.close(fd);
            return error.OutOfMemory;
        };
        return try store.lit(.{ .int = @intCast(handle) });
    }

    if (std.mem.eql(u8, op, "@net_listen")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 2) return error.ArityMismatch;
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        const port_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const port_node = store.get(port_val);
        if (port_node.tag != .lit) return error.TypeError;
        const port_lit = store.lits.items[port_node.aux];
        debugPrint("[@net_listen] port_lit={any} aux={d}\n", .{ port_lit, port_node.aux });
        if (port_lit != .int) return error.TypeError;
        // Port 0 is valid for listen: the OS chooses an ephemeral port.
        if (port_lit.int < 0 or port_lit.int > std.math.maxInt(u16)) return error.TypeError;
        const port: u16 = @intCast(port_lit.int);
        const resource = try std.fmt.allocPrint(engine.allocator, "{d}", .{port});
        defer engine.allocator.free(resource);
        try checkCap(engine, @intCast(cap_lit.int), .net_listen, resource);
        if (platform.getenv("HEAVEN_DEBUG_NET") != null) {
            debugPrint("[@net_listen] port={d}\n", .{port});
        }
        const fd = try platform.net.listenTcp(port);
        const handle = engine.registerTcpSocket(fd, .listener, resource) catch {
            platform.net.close(fd);
            return error.OutOfMemory;
        };
        return try store.lit(.{ .int = @intCast(handle) });
    }

    if (std.mem.eql(u8, op, "@net_accept")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 2) return error.ArityMismatch;
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        const fd_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const fd_node = store.get(fd_val);
        if (fd_node.tag != .lit) return error.TypeError;
        const raw_listener = store.lits.items[fd_node.aux];
        if (raw_listener != .int or raw_listener.int <= 0 or raw_listener.int > std.math.maxInt(u32))
            return error.TypeError;
        const listener_handle: u32 = @intCast(raw_listener.int);
        const listener = try engine.tcpSocketRecord(listener_handle, .listener);
        try checkCap(engine, @intCast(cap_lit.int), .net_accept, listener.resource);
        const listener_fd = listener.fd;
        const listener_resource = listener.resource;
        debugPrint("[@net_accept] listener_handle={d}\n", .{listener_handle});
        const client_fd = try platform.net.accept(listener_fd);
        const client_handle = engine.registerTcpSocket(client_fd, .connected, listener_resource) catch {
            platform.net.close(client_fd);
            return error.OutOfMemory;
        };
        return try store.lit(.{ .int = @intCast(client_handle) });
    }

    if (std.mem.eql(u8, op, "@net_read")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 2) return error.ArityMismatch;
        debugPrint("[net_read] handler entrée nodes={d}\\n", .{store.nodes.items.len});
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        debugPrint("[net_read] après cap nodes={d}\\n", .{store.nodes.items.len});
        const fd_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        debugPrint("[net_read] après fd nodes={d}\\n", .{store.nodes.items.len});
        const fd_node = store.get(fd_val);
        if (fd_node.tag != .lit) return error.TypeError;
        const raw_handle = store.lits.items[fd_node.aux];
        if (raw_handle != .int or raw_handle.int <= 0 or raw_handle.int > std.math.maxInt(u32))
            return error.TypeError;
        const socket = try engine.tcpSocketRecord(@intCast(raw_handle.int), .connected);
        try checkCap(engine, @intCast(cap_lit.int), .net_read, socket.resource);
        const fd = socket.fd;
        var buf: [4096]u8 = undefined;
        const len = try platform.net.read(fd, &buf);
        debugPrint("[net_read] après read nodes={d} bytes={d}\\n", .{ store.nodes.items.len, len });
        const sym = try store.interner.intern(buf[0..len]);
        debugPrint("[net_read] après intern nodes={d}\\n", .{store.nodes.items.len});
        const result = try store.lit(.{ .str = sym });
        debugPrint("[net_read] après lit nodes={d}\\n", .{store.nodes.items.len});
        return result;
    }

    if (std.mem.eql(u8, op, "@go")) {
        if (args_snap.len != 3) {
            return error.ArityMismatch;
        }
        return try store.lit(.{ .str = try store.interner.intern("SUCCESS_FROM_ZIG") });
    }


    if (std.mem.eql(u8, op, "@net_http_respond")) {
        // Legacy aggregate primitive bypassed operation-specific TCP capabilities.
        // Fail closed until reimplemented with the checked composable magics.
        return error.NotSupported;
    }


    if (std.mem.eql(u8, op, "@net_write")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 3) return error.ArityMismatch;
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        const fd_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const str_val = try evaluate(store, env, engine, args_snap[2], depth + 1);
        const fd_node = store.get(fd_val);
        const str_node = store.get(str_val);
        if (fd_node.tag != .lit or str_node.tag != .lit) return error.TypeError;
        const raw_handle = store.lits.items[fd_node.aux];
        if (raw_handle != .int or raw_handle.int <= 0 or raw_handle.int > std.math.maxInt(u32))
            return error.TypeError;
        const socket = try engine.tcpSocketRecord(@intCast(raw_handle.int), .connected);
        try checkCap(engine, @intCast(cap_lit.int), .net_write, socket.resource);
        const fd = socket.fd;
        const str_sym = store.lits.items[str_node.aux].str;
        const str_bytes = store.interner.resolve(str_sym);
        _ = try platform.net.write(fd, str_bytes);
        return try store.lit(.{ .int = 0 });
    }

    if (std.mem.eql(u8, op, "@net_close")) {
        if (comptime platform.target.os == .freestanding) return error.NotSupported;
        if (args_snap.len != 2) return error.ArityMismatch;
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32)) return error.TypeError;
        const fd_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const fd_node = store.get(fd_val);
        if (fd_node.tag != .lit) return error.TypeError;
        const raw_handle = store.lits.items[fd_node.aux];
        if (raw_handle != .int or raw_handle.int <= 0 or raw_handle.int > std.math.maxInt(u32))
            return error.TypeError;
        const socket = try engine.tcpSocketRecord(@intCast(raw_handle.int), null);
        try checkCap(engine, @intCast(cap_lit.int), .net_close, socket.resource);
        try engine.closeTcpSocket(@intCast(raw_handle.int));
        return try store.lit(.{ .int = 0 });
    }

    // 2026-10-28 : @store_stats — introspection de la croissance.
    // Appele apres chaque handle_one_client pour identifier quelle
    // structure grandit par requete (diagnostic crash 43).
    if (std.mem.eql(u8, op, "@store_stats")) {
        if (args_snap.len != 0) return error.ArityMismatch;

        const stats = store.stats();
        debugPrint(
            "[stats] nodes={d}/{d} lits={d}/{d} pool={d}/{d} " ++
                "symbols={d}/{d} interner_map={d}/{d} " ++
                "strings={d}B buffers={d}B/{d}B " ++
                "thunks={d} caps={d} cap_cache={d}\n",
            .{
                stats.nodes_len,
                stats.nodes_capacity,
                stats.lits_len,
                stats.lits_capacity,
                stats.pool_len,
                stats.pool_capacity,
                stats.symbols_len,
                stats.symbols_capacity,
                stats.interner_map_len,
                stats.interner_map_capacity,
                stats.interned_string_bytes,
                stats.used_buffer_bytes,
                stats.reserved_buffer_bytes,
                engine.thunks.count(),
                engine.capabilities.count(),
                engine.cap_cache.count(),
            },
        );
        return try store.unitLit();
    }

    // 2026-10-28 : @clear_thunks — vide engine.thunks et captures
    // cross-requete. Les thunks sont lies a une evaluation specifique
    // (let non force), pas a un etat serveur. Sans ce clear, ils
    // s'accumulent ~48/requete HTTP et saturent le HashMap a ~43
    // requetes -> realloc -> UAF sur pointeurs retenus -> SIGSEGV.
    // Appele a la fin de handle_one_client dans http_server.hvn.
    if (std.mem.eql(u8, op, "@clear_thunks")) {
        if (args_snap.len != 0) return error.ArityMismatch;
        // Libérer les environnements capturés avant de vider la table.
        var thunk_it = engine.thunks.valueIterator();
        while (thunk_it.next()) |state| {
            state.env.unref();
        }
        engine.thunks.clearRetainingCapacity();
        // Note : captures/prompts non vides = bug utilisateur (un
        // @prompt sans @throw associe), on les laisse pour debug.
        return try store.unitLit();
    }

    // ═══ 5. OPÉRATEURS ARITHMÉTIQUES ═══
    if (args_snap.len == 0) return error.ArityMismatch;
    if (std.mem.eql(u8, op, "!")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        const a = try evaluate(store, env, engine, args_snap[0], depth + 1);
        return evalUnary(store, a, .not);
    }

    // HEAVEN:FOLD_NARY — (+ 1 2 3 4) -> (((1+2)+3)+4). Idem -, *, /.
    // Le top-level passe par e-graph (deja simplifie), mais lambda/task
    // prennent le chemin direct. Sans ce fold, arity mismatch.
    if (args_snap.len > 2) {
        const is_add = std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add");
        const is_sub = std.mem.eql(u8, op, "-") or std.mem.eql(u8, op, "sub");
        const is_mul = std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul");
        const is_div = std.mem.eql(u8, op, "/") or std.mem.eql(u8, op, "div");
        if (is_add or is_sub or is_mul or is_div) {
            const bop: BinOp = if (is_add) .add else if (is_sub) .sub else if (is_mul) .mul else .div;
            var acc = try evaluate(store, env, engine, args_snap[0], depth + 1);
            var i: usize = 1;
            while (i < args_snap.len) : (i += 1) {
                const next = try evaluate(store, env, engine, args_snap[i], depth + 1);
                acc = try evalBinary(store, acc, next, bop);
            }
            return acc;
        }
    }

    if (args_snap.len != 2) return error.ArityMismatch;

    const a = try evaluate(store, env, engine, args_snap[0], depth + 1);
    const b = try evaluate(store, env, engine, args_snap[1], depth + 1);

    // Gérer à la fois les noms natifs (+, *) et lowered (add, mul)
    if (std.mem.eql(u8, op, "+") or std.mem.eql(u8, op, "add")) return evalBinary(store, a, b, .add);
    if (std.mem.eql(u8, op, "-") or std.mem.eql(u8, op, "sub")) return evalBinary(store, a, b, .sub);
    if (std.mem.eql(u8, op, "*") or std.mem.eql(u8, op, "mul")) return evalBinary(store, a, b, .mul);
    if (std.mem.eql(u8, op, "/") or std.mem.eql(u8, op, "div")) return evalBinary(store, a, b, .div);
    if (std.mem.eql(u8, op, "%") or std.mem.eql(u8, op, "mod")) return evalBinary(store, a, b, .mod);
    if (std.mem.eql(u8, op, "&") or std.mem.eql(u8, op, "and")) return evalBinary(store, a, b, .and_op);
    if (std.mem.eql(u8, op, "|") or std.mem.eql(u8, op, "or")) return evalBinary(store, a, b, .or_op);
    if (std.mem.eql(u8, op, "band")) return evalBinary(store, a, b, .band_op);
    if (std.mem.eql(u8, op, "bor"))  return evalBinary(store, a, b, .bor_op);
    if (std.mem.eql(u8, op, "shl"))  return evalBinary(store, a, b, .shl_op);
    if (std.mem.eql(u8, op, "shr"))  return evalBinary(store, a, b, .shr_op);
    if (std.mem.eql(u8, op, "=") or std.mem.eql(u8, op, "eq")) return evalCmp(store, a, b, .eq);
    if (std.mem.eql(u8, op, "!=") or std.mem.eql(u8, op, "neq")) return evalCmp(store, a, b, .neq);
    if (std.mem.eql(u8, op, "<") or std.mem.eql(u8, op, "lt")) return evalCmp(store, a, b, .lt);
    if (std.mem.eql(u8, op, ">") or std.mem.eql(u8, op, "gt")) return evalCmp(store, a, b, .gt);
    if (std.mem.eql(u8, op, "<=") or std.mem.eql(u8, op, "le")) return evalCmp(store, a, b, .le);
    if (std.mem.eql(u8, op, ">=") or std.mem.eql(u8, op, "ge")) return evalCmp(store, a, b, .ge);

    // ═══ ENV-BOUND LAMBDA : (f arg) où f est une lambda dans l'env ═══
    // Permet la récursion locale : (let fact (lambda n ...) (fact 5))
    // L'engine résout fact via l'env, applique la lambda récursivement.
    if (store.interner.lookup(op)) |op_sym| {
        if (env.get(op_sym)) |bound| {
            platform.dbg("[engine-lambda] op='{s}' found!\n", .{op});
            const bound_node = store.get(bound);
            if (bound_node.tag == .lambda and args_snap.len == 1) {
                // Argument evaluation can reallocate store.pool.
                const lam_body = try store.snapshotArgs(
                    engine.allocator,
                    bound_node.span_a.slice(store.pool.items),
                );
                defer engine.allocator.free(lam_body);
                if (lam_body.len == 1) {
                    const arg_val = try evaluate(store, env, engine, args_snap[0], depth + 1);
                    try env.put(bound_node.payload, arg_val);
                    // (defer delete retiré : thunk)
                    return evaluate(store, env, engine, lam_body[0], depth + 1);
                }
            }
        }
    }


    if (std.mem.eql(u8, op, "@fs_read")) {
        // @fs_read cap path -> String
        if (args_snap.len != 2) return error.ArityMismatch;
        const cap_value = try evaluate(store, env, engine, args_snap[0], depth + 1);
        const cap_node = store.get(cap_value);
        if (cap_node.tag != .lit) return error.TypeError;
        const cap_lit = store.lits.items[cap_node.aux];
        if (cap_lit != .int or cap_lit.int <= 0 or cap_lit.int > std.math.maxInt(u32))
            return error.TypeError;

        const path_val = try evaluate(store, env, engine, args_snap[1], depth + 1);
        const path_node = store.get(path_val);
        if (path_node.tag != .lit) return error.TypeError;
        const lit_val = store.lits.items[path_node.aux];
        if (lit_val != .str) return error.TypeError;

        const path_str = store.interner.resolve(lit_val.str);
        if (std.mem.indexOfScalar(u8, path_str, 0) != null or containsParentPathSegment(path_str))
            return error.CapabilityDenied;
        try checkCap(engine, @intCast(cap_lit.int), .fs_read, path_str);
        const content = platform.readFileAllocCwd(engine.allocator, path_str, 1024 * 1024) catch {
            const err_str = "ERROR: File not found or unreadable";
            const err_sym = try store.interner.intern(err_str);
            return try store.lit(.{ .str = err_sym });
        };
        defer engine.allocator.free(content);
        
        const sym = try store.interner.intern(content);
        return try store.lit(.{ .str = sym });
    }

    if (std.mem.eql(u8, op, "@spawn")) {
        // @spawn thunk -> TaskId (2026-10-27, E4 3.3-pre rev2)
        // Pas de cap : le modele acteur `spawn` (sans @) n'en a pas
        // non plus, et `cap_acquire "spawn"` n'est pas dans
        // parseCapKind. Signature alignee sur le modele sous-jacent.
        // Le thunk (lambda) est garde brut (PAS eager-eval) : sinon
        // on aurait la valeur 42 et store.apply(42_id, ...) echouerait.
        if (args_snap.len != 1) return error.ArityMismatch;
        const task_id: u64 = engine.next_task_id;
        engine.next_task_id += 1;
        try engine.scheduler.add(.{
            .id = task_id,
            .body_fn = @intCast(args_snap[0]),
            .current_state = @intCast(try store.unitLit()),
            .state = .ready,
        });
        return try store.int(@intCast(task_id));
    }

    // 2026-10-28 : @loop_until(cond_thunk, body_thunk) — boucle native
    // TCO-equivalente. Le TCO de engine_expr.zig ne traverse pas `let`
    // ni `seq` (test: loop_if_then_else 500 OK, loop_let_500 SIGSEGV).
    // server_loop ne peut donc PAS etre TCO'd sous sa forme actuelle.
    // Ce magic implemente la boucle comme un `while` Zig : evaluation
    // de cond, si vrai -> return, sinon evaluation de body puis re-loop.
    // Zero stack growth, 10000 requetes OK.
    // Remplace `(let _ = handle in (server_loop ...))` dans http_server.hvn.

    if (std.mem.eql(u8, op, "@sleep_ms")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        _ = try evaluate(store, env, engine, args_snap[0], depth + 1);
        return try store.lit(.{ .int = 0 }); 
    }

    if (std.mem.eql(u8, op, "@runtime_stats")) {
        if (args_snap.len != 1) return error.ArityMismatch;
        _ = try evaluate(store, env, engine, args_snap[0], depth + 1);
        var stats_buf: [1024]u8 = undefined;
        const stats = try engine.formatRuntimeStats(&stats_buf);
        const sym = try store.interner.intern(stats);
        return try store.lit(.{ .str = sym });
    }

    if (std.mem.eql(u8, op, "@broadcast")) {
        if (args_snap.len != 2) return error.ArityMismatch;
        _ = try evaluate(store, env, engine, args_snap[0], depth + 1);
        _ = try evaluate(store, env, engine, args_snap[1], depth + 1);
        return try store.lit(.{ .int = 0 });
    }


    // ═══ HEAVEN-IN-HEAVEN : RÉSEAU (std.posix) ═══

    return error.UnknownSymbol;
}

const BinOp = enum { add, sub, mul, div, mod, and_op, or_op, band_op, bor_op, shl_op, shr_op };
const CmpOp = enum { eq, neq, lt, gt, le, ge };

fn evalBinary(store: *Store, a: Id, b: Id, op: BinOp) EvalError!Id {
    const na = store.get(a);
    const nb = store.get(b);
    if (na.tag != .lit or nb.tag != .lit) return error.TypeError;
    const la = store.lits.items[na.aux];
    const lb = store.lits.items[nb.aux];

    const result_lit: expr.Lit = switch (la) {
        .int => |va| switch (lb) {
            .int => |vb| switch (op) {
                .add => .{ .int = va + vb },
                .sub => .{ .int = va - vb },
                .mul => .{ .int = va * vb },
                .div => if (vb == 0) return error.DivisionByzero else .{ .int = @divTrunc(va, vb) },
                .mod => if (vb == 0) return error.DivisionByzero else .{ .int = @mod(va, vb) },
                .band_op => .{ .int = va & vb },
                .bor_op  => .{ .int = va | vb },
                .shl_op  => if (vb < 0 or vb >= 64) .{ .int = 0 } else .{ .int = va << @intCast(vb) },
                .shr_op  => if (vb < 0 or vb >= 64) .{ .int = 0 } else .{ .int = va >> @intCast(vb) },
                .and_op, .or_op => return error.TypeError,
            },
            else => return error.TypeError,
        },
        .boolean => |va| switch (lb) {
            .boolean => |vb| switch (op) {
                .and_op => .{ .boolean = va and vb },
                .or_op => .{ .boolean = va or vb },
                else => return error.TypeError,
            },
            else => return error.TypeError,
        },
        .str => |sa| switch (lb) {
            .str => |sb| switch (op) {
                .add => blk: {
                    const ra = store.interner.resolve(sa);
                    const rb = store.interner.resolve(sb);
                    const joined = try store.allocator.alloc(u8, ra.len + rb.len);
                    defer store.allocator.free(joined);
                    @memcpy(joined[0..ra.len], ra);
                    @memcpy(joined[ra.len..], rb);
                    const sym = try store.interner.intern(joined);
                    break :blk .{ .str = sym };
                },
                else => return error.TypeError,
            },
            else => return error.TypeError,
        },
        else => return error.TypeError,
    };

    return store.addNode(.{
        .tag = .lit,
        .payload = 0,
        .aux = try store.addLit(result_lit),
        .span_a = Span.EMPTY,
        .span_b = Span.EMPTY,
    });
}


/// Machine de transitions expérimentale pour les applications arithmétiques pures.
///
/// Le pilote appelle step() avec son propre quantum. L'état (frame stack,
/// enfant courant et résultat en attente) survit entre les appels. Cette
/// machine n'appelle jamais evaluate(): une expression hors sous-ensemble
/// est signalée comme unsupported, sans fallback récursif ni effet caché.
fn checkedR1TupleStorageLen(count: usize) ?usize {
    return std.math.mul(usize, count, 2) catch null;
}

const R1StepState = enum { running, completed, unsupported, failed, suspended };

const R1StepFrame = struct {
    kind: enum { binary, comparison, conditional, sequence, binding, tuple },
    phase: enum { arguments, condition, branch, sequence, binding_value, binding_body } = .arguments,
    op: BinOp = .add,
    cmp_op: CmpOp = .eq,
    // Binary frames use args[0..2]; conditional frames use
    // args[0] as condition and args[1..3] as branches.
    args: [3]Id = undefined,
    values: [2]Id = undefined,
    next: u2 = 0,
    /// Owned children for n-ary seq/block; independent of Store.pool growth.
    sequence_args: ?[]Id = null,
    sequence_index: usize = 0,
    /// A bind frame owns its child environment until it is popped.
    binding_symbol: Sym = 0,
    binding_has_body: bool = false,
    parent_env: ?*Env = null,
    child_env: ?*Env = null,
    /// One owned allocation: child IDs followed by evaluated values.
    tuple_args: ?[]Id = null,
    tuple_values: ?[]Id = null,
    tuple_storage: ?[]Id = null,
    tuple_index: usize = 0,
};

const R1StepMachine = struct {
    allocator: std.mem.Allocator,
    store: *Store,
    /// Borrowed for the machine lifetime; retained through root_env.
    current_env: ?*Env = null,
    root_env: ?*Env = null,
    frames: std.ArrayListUnmanaged(R1StepFrame) = .{},
    current: Id,
    result: ?Id = null,
    state: R1StepState = .running,
    failure: ?EvalError = null,
    // Instrumentation du prototype privé : compte les feuilles réellement
    // consommées afin que les tests détectent un rejeu après suspension.
    leaf_evaluations: usize = 0,

    fn init(allocator: std.mem.Allocator, store: *Store, root: Id) R1StepMachine {
        return .{ .allocator = allocator, .store = store, .current = root };
    }

    fn initWithEnv(allocator: std.mem.Allocator, store: *Store, root: Id, env: *Env) R1StepMachine {
        env.ref();
        return .{
            .allocator = allocator,
            .store = store,
            .current_env = env,
            .root_env = env,
            .current = root,
        };
    }

    fn deinit(self: *R1StepMachine) void {
        for (self.frames.items) |frame| {
            if (frame.sequence_args) |items| self.allocator.free(items);
            if (frame.child_env) |child| child.unref();
            if (frame.tuple_storage) |items| self.allocator.free(items);
        }
        self.frames.deinit(self.allocator);
        if (self.root_env) |root| root.unref();
        self.* = undefined;
    }

    fn popFrame(self: *R1StepMachine) void {
        const frame = self.frames.pop().?;
        if (frame.sequence_args) |items| self.allocator.free(items);
        if (frame.tuple_storage) |items| self.allocator.free(items);
        if (frame.kind == .binding) {
            if (frame.child_env) |child| {
                self.current_env = frame.parent_env;
                child.unref();
            }
        }
    }

    /// Effectue au plus une transition de contrôle. L'appelant peut suspendre
    /// entre deux appels sans perdre les valeurs déjà calculées.
    fn step(self: *R1StepMachine) EvalError!R1StepState {
        if (self.state != .running) return self.state;

        if (self.result) |completed_value| {
            if (self.frames.items.len == 0) {
                self.state = .completed;
                return self.state;
            }

            const top_index = self.frames.items.len - 1;
            const frame = &self.frames.items[top_index];

            if (frame.kind == .sequence) {
                const sequence_args = frame.sequence_args orelse unreachable;
                if (frame.sequence_index + 1 < sequence_args.len) {
                    frame.sequence_index += 1;
                    self.current = sequence_args[frame.sequence_index];
                    self.result = null;
                    return self.state;
                }
                // Preserve the last child's result while removing the frame.
                self.popFrame();
                return self.state;
            }

            if (frame.kind == .tuple) {
                const tuple_args = frame.tuple_args orelse unreachable;
                const tuple_values = frame.tuple_values orelse unreachable;
                tuple_values[frame.tuple_index] = completed_value;
                frame.tuple_index += 1;
                if (frame.tuple_index < tuple_args.len) {
                    self.current = tuple_args[frame.tuple_index];
                    self.result = null;
                    return self.state;
                }
                const tuple_sym = self.store.sym("tuple") catch {
                    self.failure = error.OutOfMemory;
                    self.state = .failed;
                    return self.state;
                };
                const tuple_value = self.store.apply(tuple_sym, tuple_values) catch {
                    self.failure = error.OutOfMemory;
                    self.state = .failed;
                    return self.state;
                };
                self.popFrame();
                self.result = tuple_value;
                return self.state;
            }

            if (frame.kind == .binding) {
                switch (frame.phase) {
                    .binding_value => {
                        if (!frame.binding_has_body) {
                            self.popFrame();
                            return self.state;
                        }
                        const parent_env = self.current_env orelse {
                            self.state = .unsupported;
                            return self.state;
                        };
                        const child_env = parent_env.clone(self.allocator) catch {
                            self.failure = error.OutOfMemory;
                            self.state = .failed;
                            return self.state;
                        };
                        child_env.put(frame.binding_symbol, completed_value) catch {
                            child_env.unref();
                            self.failure = error.OutOfMemory;
                            self.state = .failed;
                            return self.state;
                        };
                        frame.parent_env = parent_env;
                        frame.child_env = child_env;
                        frame.phase = .binding_body;
                        self.current_env = child_env;
                        self.current = frame.args[1];
                        self.result = null;
                        return self.state;
                    },
                    .binding_body => {
                        self.popFrame();
                        return self.state;
                    },
                    else => unreachable,
                }
            }

            if (frame.kind == .conditional) {
                switch (frame.phase) {
                    .condition => {
                        const condition_node = self.store.get(completed_value);
                        if (condition_node.tag != .lit or
                            self.store.lits.items[condition_node.aux] != .boolean)
                        {
                            self.failure = error.TypeError;
                            self.state = .failed;
                            return self.state;
                        }
                        const condition = self.store.lits.items[condition_node.aux].boolean;
                        frame.phase = .branch;
                        self.current = frame.args[if (condition) 1 else 2];
                        self.result = null;
                        return self.state;
                    },
                    .branch => {
                        self.popFrame();
                        return self.state;
                    },
                    .arguments, .sequence, .binding_value, .binding_body => unreachable,
                }
            }

            frame.values[frame.next] = completed_value;
            frame.next += 1;
            self.result = null;

            if (frame.next < 2) {
                self.current = frame.args[frame.next];
                return self.state;
            }

            const combined = blk: {
                const evaluated = switch (frame.kind) {
                    .binary => evalBinary(
                        self.store,
                        frame.values[0],
                        frame.values[1],
                        frame.op,
                    ),
                    .comparison => evalCmp(
                        self.store,
                        frame.values[0],
                        frame.values[1],
                        frame.cmp_op,
                    ),
                    .conditional, .sequence, .binding, .tuple => unreachable,
                };
                break :blk evaluated catch |err| {
                    self.failure = err;
                    self.state = .failed;
                    return self.state;
                };
            };
            self.popFrame();
            self.result = combined;
            return self.state;
        }

        const node = self.store.get(self.current);
        switch (node.tag) {
            .lit => {
                self.leaf_evaluations += 1;
                self.result = self.current;
                return self.state;
            },
            .sym => {
                const env = self.current_env orelse {
                    self.state = .unsupported;
                    return self.state;
                };
                const bound = env.get(node.payload) orelse {
                    self.state = .unsupported;
                    return self.state;
                };
                self.leaf_evaluations += 1;
                self.result = bound;
                return self.state;
            },
            .bind => {
                const children = self.store.spanSliceConst(node.span_a);
                if (children.len != 1 and children.len != 2) {
                    self.state = .unsupported;
                    return self.state;
                }
                if (children.len == 2 and self.current_env == null) {
                    self.state = .unsupported;
                    return self.state;
                }
                try self.frames.append(self.allocator, .{
                    .kind = .binding,
                    .phase = .binding_value,
                    .binding_symbol = node.payload,
                    .binding_has_body = children.len >= 2,
                    .args = .{ children[0], if (children.len >= 2) children[1] else undefined, undefined },
                });
                self.current = children[0];
                return self.state;
            },
            .apply => {
                const children = self.store.spanSliceConst(node.span_a);
                const op_node = self.store.get(node.payload);
                if (op_node.tag != .sym) {
                    self.state = .unsupported;
                    return self.state;
                }
                const name = self.store.interner.resolve(op_node.payload);

                if (std.mem.eql(u8, name, "tuple")) {
                    if (children.len == 0) {
                        self.state = .unsupported;
                        return self.state;
                    }
                    const tuple_source = children[1..];
                    if (tuple_source.len == 0) {
                        const tuple_sym = self.store.sym("tuple") catch {
                            self.failure = error.OutOfMemory;
                            self.state = .failed;
                            return self.state;
                        };
                        self.result = self.store.apply(tuple_sym, &.{}) catch {
                            self.failure = error.OutOfMemory;
                            self.state = .failed;
                            return self.state;
                        };
                        return self.state;
                    }
                    // A single owned allocation keeps source IDs stable across
                    // Store.pool growth and reserves the result slots alongside them.
                    const storage_len = checkedR1TupleStorageLen(tuple_source.len) orelse {
                        self.failure = error.OutOfMemory;
                        self.state = .failed;
                        return self.state;
                    };
                    const storage = try self.allocator.alloc(Id, storage_len);
                    errdefer self.allocator.free(storage);
                    const tuple_args = storage[0..tuple_source.len];
                    const tuple_values = storage[tuple_source.len..];
                    @memcpy(tuple_args, tuple_source);
                    try self.frames.append(self.allocator, .{
                        .kind = .tuple,
                        .tuple_args = tuple_args,
                        .tuple_values = tuple_values,
                        .tuple_storage = storage,
                    });
                    self.current = tuple_args[0];
                    return self.state;
                }

                if (std.mem.eql(u8, name, "let")) {
                    if (children.len != 4) {
                        self.state = .unsupported;
                        return self.state;
                    }
                    const binder = self.store.get(children[1]);
                    if (binder.tag != .sym or self.current_env == null) {
                        self.state = .unsupported;
                        return self.state;
                    }
                    try self.frames.append(self.allocator, .{
                        .kind = .binding,
                        .phase = .binding_value,
                        .binding_symbol = binder.payload,
                        .binding_has_body = true,
                        .args = .{ children[2], children[3], undefined },
                    });
                    self.current = children[2];
                    return self.state;
                }

                if (std.mem.eql(u8, name, "seq") or std.mem.eql(u8, name, "block")) {
                    // The evaluator's seq/block forms are n-ary and strictly
                    // left-to-right. Empty forms are rejected: evalMagic has
                    // no defined result for them either.
                    if (children.len < 2) {
                        self.state = .unsupported;
                        return self.state;
                    }
                    const sequence_args = try self.allocator.dupe(Id, children[1..]);
                    errdefer self.allocator.free(sequence_args);
                    try self.frames.append(self.allocator, .{
                        .kind = .sequence,
                        .phase = .sequence,
                        .sequence_args = sequence_args,
                    });
                    self.current = sequence_args[0];
                    return self.state;
                }

                if (std.mem.eql(u8, name, "if")) {
                    if (children.len != 4) {
                        self.state = .unsupported;
                        return self.state;
                    }
                    try self.frames.append(self.allocator, .{
                        .kind = .conditional,
                        .phase = .condition,
                        .args = .{ children[1], children[2], children[3] },
                    });
                    self.current = children[1];
                    return self.state;
                }

                if (children.len != 3) {
                    self.state = .unsupported;
                    return self.state;
                }
                const op: ?BinOp = if (std.mem.eql(u8, name, "+") or std.mem.eql(u8, name, "add"))
                    .add
                else if (std.mem.eql(u8, name, "-") or std.mem.eql(u8, name, "sub"))
                    .sub
                else if (std.mem.eql(u8, name, "*") or std.mem.eql(u8, name, "mul"))
                    .mul
                else if (std.mem.eql(u8, name, "/") or std.mem.eql(u8, name, "div"))
                    .div
                else
                    null;

                if (op) |binary_op| {
                    try self.frames.append(self.allocator, .{
                        .kind = .binary,
                        .op = binary_op,
                        .args = .{ children[1], children[2], undefined },
                    });
                } else {
                    const cmp_op: ?CmpOp = if (std.mem.eql(u8, name, "=") or std.mem.eql(u8, name, "eq"))
                        .eq
                    else if (std.mem.eql(u8, name, "!=") or std.mem.eql(u8, name, "neq"))
                        .neq
                    else if (std.mem.eql(u8, name, "<") or std.mem.eql(u8, name, "lt"))
                        .lt
                    else if (std.mem.eql(u8, name, ">") or std.mem.eql(u8, name, "gt"))
                        .gt
                    else if (std.mem.eql(u8, name, "<=") or std.mem.eql(u8, name, "le"))
                        .le
                    else if (std.mem.eql(u8, name, ">=") or std.mem.eql(u8, name, "ge"))
                        .ge
                    else
                        null;
                    const comparison = cmp_op orelse {
                        self.state = .unsupported;
                        return self.state;
                    };
                    try self.frames.append(self.allocator, .{
                        .kind = .comparison,
                        .cmp_op = comparison,
                        .args = .{ children[1], children[2], undefined },
                    });
                }
                self.current = children[1];
                return self.state;
            },
            else => {
                self.state = .unsupported;
                return self.state;
            },
        }
    }

    fn value(self: *const R1StepMachine) ?Id {
        if (self.state != .completed) return null;
        return self.result;
    }

    fn failureReason(self: *const R1StepMachine) ?EvalError {
        if (self.state != .failed) return null;
        return self.failure;
    }
};

/// One-shot owner for a suspended R1 machine. The Store remains borrowed and
/// must outlive this handle; frames, root Env and all frame-owned allocations
/// move without cloning. This is deliberately separate from symbolic
/// continuation.Frame until both representations share an executable contract.
const R1Continuation = struct {
    allocator: std.mem.Allocator,
    store: *Store,
    current_env: ?*Env,
    root_env: ?*Env,
    frames: std.ArrayListUnmanaged(R1StepFrame),
    current: Id,
    result: ?Id,
    failure: ?EvalError,
    leaf_evaluations: usize,
    consumed: bool = false,

    fn capture(machine: *R1StepMachine) error{InvalidContinuation}!R1Continuation {
        if (machine.state != .running) return error.InvalidContinuation;
        var captured = R1Continuation{
            .allocator = machine.allocator,
            .store = machine.store,
            .current_env = machine.current_env,
            .root_env = machine.root_env,
            .frames = machine.frames,
            .current = machine.current,
            .result = machine.result,
            .failure = machine.failure,
            .leaf_evaluations = machine.leaf_evaluations,
        };
        // Transfer, do not duplicate. The source machine becomes inert and
        // its deinit cannot release resources now owned by the continuation.
        machine.frames = .{};
        machine.current_env = null;
        machine.root_env = null;
        machine.state = .suspended;
        captured.consumed = false;
        return captured;
    }

    fn resumeOwned(self: *R1Continuation) error{InvalidContinuation}!R1StepMachine {
        if (self.consumed) return error.InvalidContinuation;
        self.consumed = true;
        const machine = R1StepMachine{
            .allocator = self.allocator,
            .store = self.store,
            .current_env = self.current_env,
            .root_env = self.root_env,
            .frames = self.frames,
            .current = self.current,
            .result = self.result,
            .state = .running,
            .failure = self.failure,
            .leaf_evaluations = self.leaf_evaluations,
        };
        self.current_env = null;
        self.root_env = null;
        self.frames = .{};
        return machine;
    }

    fn deinit(self: *R1Continuation) void {
        if (!self.consumed) {
            var abandoned = R1StepMachine{
                .allocator = self.allocator,
                .store = self.store,
                .current_env = self.current_env,
                .root_env = self.root_env,
                .frames = self.frames,
                .current = self.current,
                .result = self.result,
                .state = .suspended,
                .failure = self.failure,
                .leaf_evaluations = self.leaf_evaluations,
            };
            abandoned.deinit();
        }
        self.consumed = true;
        self.current_env = null;
        self.root_env = null;
        self.frames = .{};
    }
};

test "R1 continuation capture rejects terminal machines without changing ownership" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const plus = try store.sym("+");
    const args = [_]Id{ one, two };
    const root = try store.apply(plus, &args);
    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 16) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    const owned_frames = machine.frames.items.ptr;
    const owned_len = machine.frames.items.len;
    const owned_root = machine.root_env;
    const owned_result = machine.result;

    try std.testing.expectError(error.InvalidContinuation, R1Continuation.capture(&machine));
    try std.testing.expectEqual(R1StepState.completed, machine.state);
    try std.testing.expectEqual(owned_result, machine.result);
    try std.testing.expectEqual(owned_len, machine.frames.items.len);
    try std.testing.expect(machine.frames.items.ptr == owned_frames);
    try std.testing.expect(machine.root_env == owned_root);
}

test "R1 continuation transfers frames and resumes one-shot without replay" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const three = try store.int(3);
    const plus = try store.sym("+");
    const inner_args = [_]Id{ two, three };
    const inner = try store.apply(plus, &inner_args);
    const outer_args = [_]Id{ one, inner };
    const root = try store.apply(plus, &outer_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();
    try std.testing.expectEqual(R1StepState.running, try machine.step());
    try std.testing.expectEqual(R1StepState.running, try machine.step());
    try std.testing.expectEqual(R1StepState.running, try machine.step());
    const owned_frames = machine.frames.items.ptr;

    var saved_continuation = try R1Continuation.capture(&machine);
    defer saved_continuation.deinit();
    try std.testing.expectEqual(R1StepState.suspended, machine.state);
    try std.testing.expectEqual(@as(usize, 0), machine.frames.items.len);
    try std.testing.expect(saved_continuation.frames.items.ptr == owned_frames);

    var resumed = try saved_continuation.resumeOwned();
    defer resumed.deinit();
    try std.testing.expectError(error.InvalidContinuation, saved_continuation.resumeOwned());

    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 32) : (fuel += 1) {
        state = try resumed.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(@as(usize, 3), resumed.leaf_evaluations);
    const result_node = store.get(resumed.value().?);
    try std.testing.expectEqual(@as(i64, 6), store.lits.items[result_node.aux].int);
}

test "R1 continuation drop releases suspended tuple storage" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const three = try store.int(3);
    const tuple_sym = try store.sym("tuple");
    const tuple_args = [_]Id{ one, two, three };
    const root = try store.apply(tuple_sym, &tuple_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();
    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 16) : (fuel += 1) {
        state = try machine.step();
        if (machine.frames.items.len == 1 and
            machine.frames.items[0].kind == .tuple and
            machine.frames.items[0].tuple_index == 1 and
            machine.result == null)
        {
            break;
        }
    }
    try std.testing.expectEqual(@as(usize, 1), machine.frames.items.len);
    try std.testing.expect(machine.frames.items[0].tuple_storage != null);

    var saved_continuation = try R1Continuation.capture(&machine);
    defer saved_continuation.deinit();
    try std.testing.expectEqual(@as(usize, 1), saved_continuation.frames.items.len);
    // Scope exit drops the unresumed continuation. std.testing.allocator
    // verifies that tuple storage and frame buffers are released exactly once.
}

test "arithmetic step machine pauses and resumes nested applications" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const three = try store.int(3);
    const plus = try store.sym("+");

    const inner_args = [_]Id{ two, three };
    const inner = try store.apply(plus, &inner_args);
    const outer_args = [_]Id{ one, inner };
    const root = try store.apply(plus, &outer_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    // La première transition empile l'application, la deuxième évalue
    // son premier littéral, la troisième transfère ce résultat dans la frame
    // parente et avance sur le second argument. On suspend à cette frontière.
    try std.testing.expectEqual(R1StepState.running, try machine.step());
    try std.testing.expectEqual(R1StepState.running, try machine.step());
    try std.testing.expectEqual(R1StepState.running, try machine.step());
    try std.testing.expectEqual(@as(Id, one), machine.frames.items[0].values[0]);
    try std.testing.expectEqual(@as(u2, 1), machine.frames.items[0].next);
    try std.testing.expect(machine.result == null);
    try std.testing.expectEqual(@as(usize, 1), machine.leaf_evaluations);

    // Reprise sur la même machine : le premier argument n'est pas réévalué.
    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 32) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    // Trois feuilles distinctes ont été consommées : 1, 2 et 3.
    // Un rejeu du premier argument ferait passer ce compteur à 4.
    try std.testing.expectEqual(@as(usize, 3), machine.leaf_evaluations);

    const result_id = machine.value().?;
    const result_node = store.get(result_id);
    try std.testing.expectEqual(.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 6), store.lits.items[result_node.aux].int);
}

test "R1 step machine evaluates only the selected conditional branch" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const condition = try store.boolean(false);
    const one = try store.int(1);
    const two = try store.int(2);
    const plus = try store.sym("+");
    const if_sym = try store.sym("if");
    const spawn = try store.sym("@spawn");

    const unselected_args = [_]Id{ one, two };
    const unselected = try store.apply(spawn, &unselected_args);
    const selected_args = [_]Id{ one, two };
    const selected = try store.apply(plus, &selected_args);
    const if_args = [_]Id{ condition, unselected, selected };
    const root = try store.apply(if_sym, &if_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 32) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(@as(usize, 3), machine.leaf_evaluations);

    const result_id = machine.value().?;
    const result_node = store.get(result_id);
    try std.testing.expectEqual(.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 3), store.lits.items[result_node.aux].int);
}

test "R1 comparison frames can drive a conditional without evaluating the other branch" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const seven = try store.int(7);
    const less = try store.sym("<");
    const if_sym = try store.sym("if");
    const spawn = try store.sym("@spawn");

    const comparison_args = [_]Id{ one, two };
    const condition = try store.apply(less, &comparison_args);
    const unselected_args = [_]Id{ one, two };
    const unselected = try store.apply(spawn, &unselected_args);
    const if_args = [_]Id{ condition, seven, unselected };
    const root = try store.apply(if_sym, &if_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 32) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(@as(usize, 3), machine.leaf_evaluations);

    const result_node = store.get(machine.value().?);
    try std.testing.expectEqual(.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 7), store.lits.items[result_node.aux].int);
}

test "arithmetic step machine agrees with the reference evaluator" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const three = try store.int(3);
    const plus = try store.sym("+");

    const inner_args = [_]Id{ two, three };
    const inner = try store.apply(plus, &inner_args);
    const outer_args = [_]Id{ one, inner };
    const root = try store.apply(plus, &outer_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 64) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);

    const machine_id = machine.value().?;
    const reference_id = try engine.eval(root);
    const machine_node = store.get(machine_id);
    const reference_node = store.get(reference_id);
    try std.testing.expectEqual(.lit, machine_node.tag);
    try std.testing.expectEqual(.lit, reference_node.tag);
    try std.testing.expectEqualDeep(
        store.lits.items[machine_node.aux],
        store.lits.items[reference_node.aux],
    );
}

test "arithmetic step machine failure is terminal and preserves the error" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const zero = try store.int(0);
    const div = try store.sym("/");
    const args = [_]Id{ one, zero };
    const root = try store.apply(div, &args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    try std.testing.expectEqual(R1StepState.running, try machine.step()); // push frame
    try std.testing.expectEqual(R1StepState.running, try machine.step()); // evaluate 1
    try std.testing.expectEqual(R1StepState.running, try machine.step()); // store 1
    try std.testing.expectEqual(R1StepState.running, try machine.step()); // evaluate 0
    try std.testing.expectEqual(R1StepState.failed, try machine.step()); // division fails

    try std.testing.expectEqual(@as(?EvalError, error.DivisionByzero), machine.failureReason());
    try std.testing.expect(machine.value() == null);

    // Repeated polling after failure is idempotent and cannot index values[2].
    try std.testing.expectEqual(R1StepState.failed, try machine.step());
    try std.testing.expectEqual(@as(?EvalError, error.DivisionByzero), machine.failureReason());
    try std.testing.expectEqual(@as(usize, 1), machine.frames.items.len);
    try std.testing.expectEqual(@as(u2, 2), machine.frames.items[0].next);
}

test "arithmetic step machine rejects non arithmetic applications without fallback" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const effect = try store.sym("@spawn");
    const args = [_]Id{ one, two };
    const root = try store.apply(effect, &args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    try std.testing.expectEqual(R1StepState.unsupported, try machine.step());
    try std.testing.expect(machine.value() == null);
}


test "R1 sequence frame preserves first result boundary and resumes second expression" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const four = try store.int(4);
    const plus = try store.sym("+");
    const seq_sym = try store.sym("seq");

    const first_args = [_]Id{ one, two };
    const first = try store.apply(plus, &first_args);
    const seq_args = [_]Id{ first, four };
    const root = try store.apply(seq_sym, &seq_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    // Enter seq and finish its first expression. The sequence frame then
    // points at the second expression with no pending result.
    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 16) : (fuel += 1) {
        if (machine.frames.items.len == 1 and
            machine.frames.items[0].kind == .sequence and
            machine.frames.items[0].sequence_index == 1 and
            machine.result == null) break;
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.running, state);
    try std.testing.expectEqual(@as(usize, 2), machine.leaf_evaluations);
    try std.testing.expectEqual(@as(usize, 1), machine.frames.items[0].sequence_index);

    // Suspension here must not cause the first expression to run again.
    state = R1StepState.running;
    fuel = 0;
    while (state == .running and fuel < 16) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(@as(usize, 3), machine.leaf_evaluations);

    const result_node = store.get(machine.value().?);
    try std.testing.expectEqual(.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 4), store.lits.items[result_node.aux].int);
}

test "R1 tuple storage length rejects usize overflow" {
    try std.testing.expectEqual(@as(?usize, 6), checkedR1TupleStorageLen(3));
    try std.testing.expectEqual(@as(?usize, null), checkedR1TupleStorageLen(std.math.maxInt(usize)));
    try std.testing.expectEqual(@as(?usize, null), checkedR1TupleStorageLen(std.math.maxInt(usize) / 2 + 1));
}

test "R1 tuple frame resumes n-ary element evaluation without replay" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const three = try store.int(3);
    const four = try store.int(4);
    const plus = try store.sym("+");
    const tuple_sym = try store.sym("tuple");
    const first_args = [_]Id{ one, two };
    const first = try store.apply(plus, &first_args);
    const tuple_args = [_]Id{ first, three, four };
    const root = try store.apply(tuple_sym, &tuple_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();
    var state = R1StepState.running;
    var fuel: usize = 0;
    var paused = false;
    while (state == .running and fuel < 32) : (fuel += 1) {
        state = try machine.step();
        if (machine.frames.items.len == 1 and
            machine.frames.items[0].kind == .tuple and
            machine.frames.items[0].tuple_index == 1 and
            machine.result == null)
        {
            paused = true;
            break;
        }
    }
    try std.testing.expect(paused);
    try std.testing.expectEqual(@as(usize, 2), machine.leaf_evaluations);

    fuel = 0;
    while (state == .running and fuel < 32) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(@as(usize, 4), machine.leaf_evaluations);
    const tuple_node = store.get(machine.value().?);
    try std.testing.expectEqual(.apply, tuple_node.tag);
    const tuple_head = store.get(tuple_node.payload);
    try std.testing.expectEqualStrings("tuple", store.interner.resolve(tuple_head.payload));
    const values = store.spanSliceConst(tuple_node.span_a);
    try std.testing.expectEqual(@as(usize, 4), values.len);
    const first_value = store.get(values[1]);
    try std.testing.expectEqual(@as(i64, 3), store.lits.items[first_value.aux].int);
    try std.testing.expectEqual(@as(i64, 3), store.lits.items[store.get(values[2]).aux].int);
    try std.testing.expectEqual(@as(i64, 4), store.lits.items[store.get(values[3]).aux].int);
}

test "R1 binding frame rejects unsupported arity without ignoring children" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const binder = try store.interner.intern("x");
    const one = try store.int(1);
    const two = try store.int(2);
    const three = try store.int(3);
    const span = try store.pushSpan(&.{ one, two, three });
    const root = try store.addNode(.{
        .tag = .bind,
        .payload = binder,
        .aux = 0,
        .span_a = span,
        .span_b = Span.EMPTY,
    });

    const env = try Env.create(allocator);
    defer env.unref();
    var machine = R1StepMachine.initWithEnv(allocator, &store, root, env);
    defer machine.deinit();

    try std.testing.expectEqual(R1StepState.unsupported, try machine.step());
}

test "R1 binding frame isolates lexical environments across suspension" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x_sym = try store.interner.intern("x");
    const x = try store.sym("x");
    const plus = try store.sym("+");
    const seven = try store.int(7);
    const nine = try store.int(9);
    const one = try store.int(1);

    // Inner scope shadows x=7 with x=9, then returns 10. The outer
    // expression adds its own x=7 and must therefore produce 17.
    const inner_sum_args = [_]Id{ x, one };
    const inner_sum = try store.apply(plus, &inner_sum_args);
    const inner_span = try store.pushSpan(&.{ nine, inner_sum });
    const inner_bind = try store.addNode(.{
        .tag = .bind,
        .payload = x_sym,
        .aux = 0,
        .span_a = inner_span,
        .span_b = Span.EMPTY,
    });
    const outer_sum_args = [_]Id{ x, inner_bind };
    const outer_sum = try store.apply(plus, &outer_sum_args);
    const outer_span = try store.pushSpan(&.{ seven, outer_sum });
    const root = try store.addNode(.{
        .tag = .bind,
        .payload = x_sym,
        .aux = 0,
        .span_a = outer_span,
        .span_b = Span.EMPTY,
    });

    const env = try Env.create(allocator);
    defer env.unref();
    const original = try store.int(100);
    try env.put(x_sym, original);

    var machine = R1StepMachine.initWithEnv(allocator, &store, root, env);
    defer machine.deinit();

    // Suspend once the inner environment is installed. Both binding values
    // have been evaluated exactly once; resumption must start in the body.
    var state = R1StepState.running;
    var fuel: usize = 0;
    var reached_inner_body = false;
    while (state == .running and fuel < 48) : (fuel += 1) {
        state = try machine.step();
        if (machine.frames.items.len >= 2) {
            const top = machine.frames.items[machine.frames.items.len - 1];
            if (top.kind == .binding and top.phase == .binding_body) {
                reached_inner_body = true;
                break;
            }
        }
    }
    try std.testing.expect(reached_inner_body);
    try std.testing.expectEqual(@as(usize, 3), machine.leaf_evaluations);
    try std.testing.expectEqual(@as(?Id, nine), machine.current_env.?.get(x_sym));
    try std.testing.expectEqual(@as(?Id, original), env.get(x_sym));

    fuel = 0;
    while (state == .running and fuel < 64) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(@as(usize, 5), machine.leaf_evaluations);
    const result_node = store.get(machine.value().?);
    try std.testing.expectEqual(.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 17), store.lits.items[result_node.aux].int);
    try std.testing.expectEqual(@as(?Id, original), env.get(x_sym));
    try std.testing.expect(machine.current_env.? == env);
}

test "R1 continuation preserves nested lexical environments across transfer" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x_sym = try store.interner.intern("x");
    const x = try store.sym("x");
    const plus = try store.sym("+");
    const seven = try store.int(7);
    const nine = try store.int(9);
    const one = try store.int(1);

    const inner_sum_args = [_]Id{ x, one };
    const inner_sum = try store.apply(plus, &inner_sum_args);
    const inner_span = try store.pushSpan(&.{ nine, inner_sum });
    const inner_bind = try store.addNode(.{
        .tag = .bind,
        .payload = x_sym,
        .aux = 0,
        .span_a = inner_span,
        .span_b = Span.EMPTY,
    });
    const outer_sum_args = [_]Id{ x, inner_bind };
    const outer_sum = try store.apply(plus, &outer_sum_args);
    const outer_span = try store.pushSpan(&.{ seven, outer_sum });
    const root = try store.addNode(.{
        .tag = .bind,
        .payload = x_sym,
        .aux = 0,
        .span_a = outer_span,
        .span_b = Span.EMPTY,
    });

    const env = try Env.create(allocator);
    defer env.unref();
    const original = try store.int(100);
    try env.put(x_sym, original);

    var machine = R1StepMachine.initWithEnv(allocator, &store, root, env);
    defer machine.deinit();

    var state = R1StepState.running;
    var fuel: usize = 0;
    var reached_inner_body = false;
    while (state == .running and fuel < 48) : (fuel += 1) {
        state = try machine.step();
        if (machine.frames.items.len >= 2) {
            const top = machine.frames.items[machine.frames.items.len - 1];
            if (top.kind == .binding and top.phase == .binding_body) {
                reached_inner_body = true;
                break;
            }
        }
    }

    try std.testing.expect(reached_inner_body);
    try std.testing.expectEqual(@as(usize, 3), machine.leaf_evaluations);
    const active_env = machine.current_env.?;
    try std.testing.expect(active_env != env);
    try std.testing.expectEqual(@as(?Id, nine), active_env.get(x_sym));
    try std.testing.expectEqual(@as(?Id, original), env.get(x_sym));

    var saved = try R1Continuation.capture(&machine);
    defer saved.deinit();
    try std.testing.expectEqual(R1StepState.suspended, machine.state);
    try std.testing.expect(machine.current_env == null);
    try std.testing.expect(saved.current_env.? == active_env);
    try std.testing.expectEqual(@as(usize, 3), saved.frames.items.len);

    var resumed = try saved.resumeOwned();
    defer resumed.deinit();
    try std.testing.expect(resumed.current_env.? == active_env);
    try std.testing.expectError(error.InvalidContinuation, saved.resumeOwned());

    state = .running;
    fuel = 0;
    while (state == .running and fuel < 64) : (fuel += 1) {
        state = try resumed.step();
    }

    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(@as(usize, 5), resumed.leaf_evaluations);
    const result_node = store.get(resumed.value().?);
    try std.testing.expectEqual(.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 17), store.lits.items[result_node.aux].int);
    try std.testing.expectEqual(@as(?Id, original), env.get(x_sym));
    try std.testing.expect(resumed.current_env.? == env);
}

test "R1 let magic uses an isolated lexical environment" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const x_sym = try store.interner.intern("x");
    const x = try store.sym("x");
    const let_sym = try store.sym("let");
    const plus = try store.sym("+");
    const seven = try store.int(7);
    const one = try store.int(1);
    const body_args = [_]Id{ x, one };
    const body = try store.apply(plus, &body_args);
    const let_args = [_]Id{ x, seven, body };
    const root = try store.apply(let_sym, &let_args);

    const env = try Env.create(allocator);
    defer env.unref();
    const original = try store.int(100);
    try env.put(x_sym, original);

    var machine = R1StepMachine.initWithEnv(allocator, &store, root, env);
    defer machine.deinit();
    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 48) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    const result_node = store.get(machine.value().?);
    try std.testing.expectEqual(.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 8), store.lits.items[result_node.aux].int);
    // Unlike the historical mutating let handler, shadowing cannot delete
    // or overwrite the caller's existing binding.
    try std.testing.expectEqual(@as(?Id, original), env.get(x_sym));
    try std.testing.expect(machine.current_env.? == env);
}

test "R1 block frame resumes n-ary children without replay" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const one = try store.int(1);
    const two = try store.int(2);
    const three = try store.int(3);
    const four = try store.int(4);
    const nine = try store.int(9);
    const plus = try store.sym("+");
    const block_sym = try store.sym("block");

    const first_args = [_]Id{ one, two };
    const first = try store.apply(plus, &first_args);
    const second_args = [_]Id{ three, four };
    const second = try store.apply(plus, &second_args);
    const block_args = [_]Id{ first, second, nine };
    const root = try store.apply(block_sym, &block_args);

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();

    // Stop exactly after child 0. Its two leaves must remain consumed.
    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 24) : (fuel += 1) {
        if (machine.frames.items.len == 1 and
            machine.frames.items[0].kind == .sequence and
            machine.frames.items[0].sequence_index == 1 and
            machine.result == null) break;
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.running, state);
    try std.testing.expectEqual(@as(usize, 2), machine.leaf_evaluations);

    // Resume through the remaining expression and final value.
    fuel = 0;
    while (state == .running and fuel < 32) : (fuel += 1) {
        state = try machine.step();
    }
    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(@as(usize, 5), machine.leaf_evaluations);
    const result_node = store.get(machine.value().?);
    try std.testing.expectEqual(.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 9), store.lits.items[result_node.aux].int);
}


fn evalUnary(store: *Store, a: Id, op: enum { not }) EvalError!Id {
    _ = op;
    const na = store.get(a);
    if (na.tag != .lit) return error.TypeError;
    const la = store.lits.items[na.aux];
    if (la != .boolean) return error.TypeError;
    return store.addNode(.{
        .tag = .lit,
        .payload = 0,
        .aux = try store.addLit(.{ .boolean = !la.boolean }),
        .span_a = Span.EMPTY,
        .span_b = Span.EMPTY,
    });
}

fn evalCmp(store: *Store, a: Id, b: Id, op: CmpOp) EvalError!Id {
    const na = store.get(a);
    const nb = store.get(b);
    if (na.tag != .lit or nb.tag != .lit) {
        // HEAVEN:CMP_CTOR — egalite structurelle sur constructeurs.
        if (op == .eq or op == .neq) {
            const eq = pattern_mod.exprStructuralEq(store, a, b);
            const result = if (op == .eq) eq else !eq;
            return store.addNode(.{
                .tag = .lit,
                .payload = 0,
                .aux = try store.addLit(.{ .boolean = result }),
                .span_a = Span.EMPTY,
                .span_b = Span.EMPTY,
            });
        }
        return error.TypeError;
    }
    const la = store.lits.items[na.aux];
    const lb = store.lits.items[nb.aux];

    const result = switch (la) {
        .int => |va| switch (lb) {
            .int => |vb| switch (op) {
                .eq => va == vb,
                .neq => va != vb,
                .lt => va < vb,
                .gt => va > vb,
                .le => va <= vb,
                .ge => va >= vb,
            },
            else => return error.TypeError,
        },
        .str => |sa| switch (lb) {
            .str => |sb| blk: {
                // Comparer les BYTES resolus, pas les Sym IDs.
                // Bug 2026-10-20 : `target_os` et `"linux"` peuvent
                // avoir des Sym IDs differents (intern path).
                const ra = store.interner.resolve(sa);
                const rb = store.interner.resolve(sb);
                const cmp = std.mem.order(u8, ra, rb);
                break :blk switch (op) {
                    .eq => std.mem.eql(u8, ra, rb),
                    .neq => !std.mem.eql(u8, ra, rb),
                    .lt => cmp == .lt,
                    .gt => cmp == .gt,
                    .le => cmp != .gt,
                    .ge => cmp != .lt,
                };
            },
            else => return error.TypeError,
        },
        .boolean => |va| switch (lb) {
            .boolean => |vb| switch (op) {
                .eq => va == vb,
                .neq => va != vb,
                else => return error.TypeError,
            },
            else => return error.TypeError,
        },
        else => return error.TypeError,
    };

    return store.addNode(.{
        .tag = .lit,
        .payload = 0,
        .aux = try store.addLit(.{ .boolean = result }),
        .span_a = Span.EMPTY,
        .span_b = Span.EMPTY,
    });
}

pub fn expandMacro(store: *expr.Store, allocator: Allocator, body: expr.Id, params: []const expr.Id, args: []const expr.Id) !expr.Id {
    const node = store.get(body);
    switch (node.tag) {
        .sym => {
            for (params, 0..) |p, i| {
                if (i >= args.len) break;
                const pn = store.get(p);
                if (pn.tag == .sym and pn.payload == node.payload) return args[i];
            }
            return body;
        },
        .lit => return body,
        .apply => {
            const fnode = store.get(node.payload);
            var head: []const u8 = "";
            if (fnode.tag == .sym) head = store.interner.resolve(fnode.payload);
            // Recursive expansion can append to Store.pool and invalidate borrowed spans.
            const children = try store.snapshotArgs(allocator, store.spanSliceConst(node.span_a));
            defer allocator.free(children);
            if (std.mem.eql(u8, head, "quote") and children.len == 2)
                return expandMacro(store, allocator, children[1], params, args);
            if (std.mem.eql(u8, head, "unquote") and children.len == 2)
                return expandMacro(store, allocator, children[1], params, args);
            if (children.len < 2) return body;
            var new_args: std.ArrayListUnmanaged(expr.Id) = .{};
            defer new_args.deinit(allocator);
            for (children[1..]) |child| {
                try new_args.append(allocator, try expandMacro(store, allocator, child, params, args));
            }
            return store.apply(node.payload, new_args.items);
        },
        else => return body,
    }
}

test "@clear_thunks libere chaque reference sans detruire les references externes" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();

    var env = try Env.create(allocator);
    defer env.unref();

    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const captured_a = try env.clone(allocator);
    captured_a.ref(); // référence externe conservée par le test
    defer captured_a.unref();

    const captured_b = try env.clone(allocator);
    captured_b.ref(); // référence externe conservée par le test
    defer captured_b.unref();

    try engine.thunks.put(allocator, 100, .{ .env = captured_a });
    try engine.thunks.put(allocator, 101, .{ .env = captured_b });

    try std.testing.expectEqual(@as(u32, 2), captured_a.refs);
    try std.testing.expectEqual(@as(u32, 2), captured_b.refs);
    try std.testing.expectEqual(@as(u32, 2), engine.thunks.count());

    _ = try evalMagic(&store, env, &engine, "@clear_thunks", &.{}, 0);

    try std.testing.expectEqual(@as(usize, 0), engine.thunks.count());
    try std.testing.expectEqual(@as(u32, 1), captured_a.refs);
    try std.testing.expectEqual(@as(u32, 1), captured_b.refs);
}

test "engine rejects non-lowered frontend expressions" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    // Contrat mis à jour : les SYMBOLES NUS restent du sucre non-lowered.
    // Les apply (quote x 0) / (perform ...) sont devenus ÉVALUABLES
    // (expandMacro + branches effets dans evalMagic) — c'est ce qui
    // fait marcher macro_double et effect_handle.

    // quote n'est plus une extension frontend — c'est un constructeur de données
    // Il s'auto-évalue comme un symbole ordinaire (pas d'erreur)
    const quote_nu = try engine.store.sym("quote");
    const quote_result = try engine.eval(quote_nu);
    try std.testing.expectEqual(quote_nu, quote_result);

    const perform_nu = try engine.store.sym("perform");
    try std.testing.expectError(
        error.ExtensionNotLowered,
        engine.eval(perform_nu),
    );

    const handle_nu = try engine.store.sym("handle");
    try std.testing.expectError(
        error.ExtensionNotLowered,
        engine.eval(handle_nu),
    );

    const unquote_nu = try engine.store.sym("unquote");
    try std.testing.expectError(
        error.ExtensionNotLowered,
        engine.eval(unquote_nu),
    );

    //    const nil_nu = try engine.store.sym("Nil");
    //    try std.testing.expectError(
    //        error.ExtensionNotLowered,
    //        engine.eval(nil_nu),
    //    );

    // En apply, unquote reste rejeté (hors expansion de macro)
    const x = try engine.store.sym("x");
    const zero = try engine.store.int(0);
    const unquote_apply = try engine.store.binop("unquote", x, zero);
    try std.testing.expectError(
        error.ExtensionNotLowered,
        engine.eval(unquote_apply),
    );
}

test "engine evaluates lowered expression" {
    const allocator = std.testing.allocator;

    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const x = try engine.store.int(2);
    const y = try engine.store.int(3);
    const frontend = try engine.store.binop("+", x, y);
    const lowered = try engine.store.lowerRec(frontend);
    try engine.store.assertCoreExpr(lowered);
    _ = try engine.eval(lowered);
}

test "TLS rejects unknown handles for read write and close" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const kinds = [_]CapKind{ .tls_read, .tls_write, .tls_close };
    for (kinds, 0..) |kind, index| {
        try engine.capabilities.put(allocator, @intCast(index + 1), .{
            .kind = kind,
            .resource = try allocator.dupe(u8, ""),
        });
    }

    const read_cap = try store.int(1);
    const write_cap = try store.int(2);
    const close_cap = try store.int(3);
    const handle = try store.int(12345);
    const payload_sym = try store.interner.intern("payload");
    const payload = try store.lit(.{ .str = payload_sym });

    const read_fn = try store.sym("@tls_read");
    const read_args = [_]Id{ read_cap, handle };
    try std.testing.expectError(error.TypeError, engine.eval(try store.apply(read_fn, &read_args)));

    const write_fn = try store.sym("@tls_write");
    const write_args = [_]Id{ write_cap, handle, payload };
    try std.testing.expectError(error.TypeError, engine.eval(try store.apply(write_fn, &write_args)));

    const close_fn = try store.sym("@tls_close");
    const close_args = [_]Id{ close_cap, handle };
    try std.testing.expectError(error.TypeError, engine.eval(try store.apply(close_fn, &close_args)));

    try std.testing.expectEqual(@as(usize, 0), engine.tls_connections.count());
}
test "bind imbrique restaure le binding lexical externe" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const sym_x = try store.interner.intern("x");
    const x_ref = try store.sym("x");
    const one = try store.int(1);
    const two = try store.int(2);
    const inner = try store.bindSymWithBody(sym_x, two, x_ref);
    const body = try store.binop("+", inner, x_ref);
    const outer = try store.bindSymWithBody(sym_x, one, body);

    const result = try engine.eval(outer);
    const node = store.get(result);
    try std.testing.expectEqual(expr.Tag.lit, node.tag);
    const actual = switch (store.getLit(node.aux)) {
        .int => |v| v,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(i64, 3), actual);
}

test "bind restaure le binding apres erreur du corps" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const sym_x = try store.interner.intern("x");
    const one = try store.int(7);
    const two = try store.int(2);
    const unbound = try store.sym("missing");
    try env.put(sym_x, one);

    const binding = try store.bindSymWithBody(sym_x, two, unbound);
    try std.testing.expectError(error.UnboundVariable, engine.eval(binding));
    try std.testing.expectEqual(@as(?Id, one), env.get(sym_x));
}

test "letrec restaure le binding apres erreur de valeur" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const sym_x = try store.interner.intern("x");
    const one = try store.int(7);
    const missing = try store.sym("missing");
    const x_ref = try store.sym("x");
    try env.put(sym_x, one);

    const span = try store.reserveSpan(2);
    store.pool.items[span.start] = missing;
    store.pool.items[span.start + 1] = x_ref;
    const binding = try store.addNode(.{
        .tag = .letrec,
        .payload = sym_x,
        .aux = 0,
        .span_a = span,
        .span_b = .{ .start = 0, .len = 0 },
    });
    try std.testing.expectError(error.UnboundVariable, engine.eval(binding));
    try std.testing.expectEqual(@as(?Id, one), env.get(sym_x));
}

test "Env.get ne crash pas après init" {
    var env = try Env.create(std.testing.allocator);
    defer env.unref();
    try env.put(42, 0);
    try std.testing.expectEqual(@as(?Id, 0), env.get(42));
}

test "safepoint : evalWithBudget suspend si budget insuffisant" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    // Expression simple : 2 + 3
    const x = try engine.store.int(2);
    const y = try engine.store.int(3);
    const frontend = try engine.store.binop("+", x, y);
    const lowered = try engine.store.lowerRec(frontend);

    // Budget 0 : suspend immediatement (le premier appel de evaluate
    // consomme 1 reduction avant meme d'evaluer).
    const outcome = try engine.evalWithBudget(lowered, 0);
    try std.testing.expectEqual(Engine.EvalOutcome.suspended, outcome);
}

test "safepoint : evalWithBudget termine avec budget suffisant" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const x = try engine.store.int(2);
    const y = try engine.store.int(3);
    const frontend = try engine.store.binop("+", x, y);
    const lowered = try engine.store.lowerRec(frontend);

    // Budget large : termine normalement.
    const outcome = try engine.evalWithBudget(lowered, 1000);
    try std.testing.expect(outcome == .done);
}

test "safepoint : fuel top-level non affecte par evalWithBudget" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const fuel_before = engine.fuel;
    const reductions_before = engine.reductions;

    const x = try engine.store.int(2);
    const y = try engine.store.int(3);
    const frontend = try engine.store.binop("+", x, y);
    const lowered = try engine.store.lowerRec(frontend);

    _ = try engine.evalWithBudget(lowered, 1000);

    // Le fuel top-level n'a pas bouge.
    try std.testing.expectEqual(fuel_before, engine.fuel);
    // Les reductions sont restaurees (saved via defer).
    try std.testing.expectEqual(reductions_before, engine.reductions);
}

test "evalWithRetry : budget initial suffisant" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const expr_id = try store.int(42);
    const result = try engine.evalWithRetry(expr_id, 1000, 100_000);
    try std.testing.expect(result != null);
    try std.testing.expectEqual(expr_id, result.?);
}

test "evalWithRetry : budget initial insuffisant, retry reussit" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    // Construit (+ 1 2) : plusieurs safepoints necessaires.
    const one = try store.int(1);
    const two = try store.int(2);
    const plus_sym = try store.sym("+");
    const expr_id = try store.apply(plus_sym, &.{ one, two });

    const result = try engine.evalWithRetry(expr_id, 0, 100_000);
    try std.testing.expect(result != null);
}

test "evalWithRetry : budget max atteint retourne null" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const expr_id = try store.int(42);
    // Budget initial = max = 0 : ne peut pas evaluer un seul noeud.
    const result = try engine.evalWithRetry(expr_id, 0, 0);
    try std.testing.expect(result == null);
}

test "safepoint : reductions restaurees apres evalWithBudget" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    // Modifie reductions manuellement
    engine.reductions = 42;

    const x = try engine.store.int(1);
    _ = try engine.evalWithBudget(x, 1000);

    // Restaure a 42, pas a maxInt.
    try std.testing.expectEqual(@as(u64, 42), engine.reductions);
}

// ═══════════════════════════════════════════════════════════════════
// Tests : pattern matching (matchPatternDeep, symMatchesPattern)
// ═══════════════════════════════════════════════════════════════════

const PatternFixture = struct {
    allocator: std.mem.Allocator,
    store: Store,
    env: *Env,
    engine: Engine,

    fn init(allocator: std.mem.Allocator) !*PatternFixture {
        const self = try allocator.create(PatternFixture);
        self.allocator = allocator;
        self.store = Store.init(allocator);
        self.env = try Env.create(allocator);
        self.engine = Engine.initTest(allocator, &self.store, self.env);
        return self;
    }

    fn deinit(self: *PatternFixture) void {
        self.engine.deinit();
        self.env.unref();
        self.store.deinit();
        self.allocator.destroy(self);
    }

    /// Enregistre un constructeur (nom + arite). `matchPatternDeep`
    /// utilise `ctor_arity` pour distinguer un ctor 0-arity d'une
    /// variable.
    fn ctor(self: *PatternFixture, name: []const u8, arity: u8) !void {
        const key = try self.allocator.dupe(u8, name);
        const gop = try self.engine.fns.getOrPut(self.allocator, key);
        if (gop.found_existing) {
            self.allocator.free(key);
        } else {
            gop.value_ptr.* = .{ .clauses = undefined, .num_clauses = 0 };
        }
        gop.value_ptr.ctor_arity = arity;
    }

    /// Enregistre une clause `name patterns = body`.
    fn clause(self: *PatternFixture, name: []const u8, patterns: []const Id, body: Id) !void {
        const key = try self.allocator.dupe(u8, name);
        const gop = try self.engine.fns.getOrPut(self.allocator, key);
        if (gop.found_existing) {
            self.allocator.free(key);
        } else {
            gop.value_ptr.* = .{ .clauses = undefined, .num_clauses = 0 };
        }
        try gop.value_ptr.addClause(patterns, body, null);
    }
};

test "pattern — ctor 0-arity local" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    try fx.ctor("True", 0);
    const p = try fx.store.sym("True");
    try fx.clause("myId", &.{p}, p);

    const arg = try fx.store.sym("True");
    const result = try fx.engine.evalFunction(fx.env, "myId", &.{arg});
    try std.testing.expectEqual(p, result);
}

test "pattern — ctor 0-arity qualified matche unqualified" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    try fx.ctor("True", 0);
    try fx.ctor("Q.True", 0);

    // Clause : myId True = True (pattern unqualified)
    const p = try fx.store.sym("True");
    try fx.clause("myId", &.{p}, p);

    // Appel avec Q.True (qualifie)
    const arg = try fx.store.sym("Q.True");
    const result = try fx.engine.evalFunction(fx.env, "myId", &.{arg});
    try std.testing.expectEqual(p, result);
}

test "pattern — ctor qualified A.X != B.X" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    try fx.ctor("A.X", 0);
    try fx.ctor("B.X", 0);

    const p = try fx.store.sym("A.X");
    try fx.clause("myId", &.{p}, p);

    // Appel avec B.X : doit echouer (symMatchesPattern refuse deux
    // prefixes differents)
    const arg = try fx.store.sym("B.X");
    const r = fx.engine.evalFunction(fx.env, "myId", &.{arg});
    try std.testing.expectError(error.ArityMismatch, r);
}

test "pattern — ctor 1-arity avec variable" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    try fx.ctor("Box", 1);
    const box_sym = try fx.store.sym("Box");
    const x_sym = try fx.store.sym("x");
    const pat = try fx.store.apply(box_sym, &.{x_sym});
    try fx.clause("unbox", &.{pat}, x_sym);

    const v42 = try fx.store.int(42);
    const arg = try fx.store.apply(box_sym, &.{v42});
    const result = try fx.engine.evalFunction(fx.env, "unbox", &.{arg});
    try std.testing.expectEqual(v42, result);
}

test "pattern — ctor imbrique depth 2 avec wildcard" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    try fx.ctor("Mk", 2);
    try fx.ctor("Leaf", 0);

    const mk_sym = try fx.store.sym("Mk");
    const hole = try fx.store.hole(0);
    const leaf_sym = try fx.store.sym("Leaf");
    const pat = try fx.store.apply(mk_sym, &.{ hole, leaf_sym });
    const body = try fx.store.int(7);
    try fx.clause("f", &.{pat}, body);

    const v42 = try fx.store.int(42);
    const arg = try fx.store.apply(mk_sym, &.{ v42, leaf_sym });
    const result = try fx.engine.evalFunction(fx.env, "f", &.{arg});
    try std.testing.expectEqual(body, result);
}

test "pattern — ctor imbrique depth 3 avec variable" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    try fx.ctor("Cons", 2);
    try fx.ctor("Nil", 0);
    try fx.ctor("TIri", 1);

    const cons_sym = try fx.store.sym("Cons");
    const tiri_sym = try fx.store.sym("TIri");
    const x_sym = try fx.store.sym("x");
    const hole = try fx.store.hole(0);
    const inner = try fx.store.apply(tiri_sym, &.{x_sym});
    const pat = try fx.store.apply(cons_sym, &.{ inner, hole });
    try fx.clause("f", &.{pat}, x_sym);

    const v42 = try fx.store.int(42);
    const inner_arg = try fx.store.apply(tiri_sym, &.{v42});
    const nil_arg = try fx.store.sym("Nil");
    const arg = try fx.store.apply(cons_sym, &.{ inner_arg, nil_arg });
    const result = try fx.engine.evalFunction(fx.env, "f", &.{arg});
    try std.testing.expectEqual(v42, result);
}

test "pattern — variable répétée exige la même valeur" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    const x = try fx.store.sym("x");
    const body = try fx.store.int(1);
    try fx.clause("same", &.{ x, x }, body);

    const v42 = try fx.store.int(42);
    const v43 = try fx.store.int(43);

    try std.testing.expect(v42 != v43);
    try std.testing.expect(pattern_mod.exprStructuralEq(&fx.store, v42, v42));
    try std.testing.expect(!pattern_mod.exprStructuralEq(&fx.store, v42, v43));

    const equal = try fx.engine.evalFunction(fx.env, "same", &.{ v42, v42 });
    try std.testing.expectEqual(body, equal);

    const unequal = fx.engine.evalFunction(fx.env, "same", &.{ v42, v43 });
    try std.testing.expectError(error.ArityMismatch, unequal);
}

test "pattern — echec de clause restaure binding herite" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    const x = try fx.store.sym("x");
    const outer = try fx.store.int(99);
    try fx.env.put(x, outer);

    const zero = try fx.store.int(0);
    const one = try fx.store.int(1);
    try fx.clause("fallback", &.{ x, zero }, one);

    const hole = try fx.store.hole(0);
    try fx.clause("fallback", &.{ hole, hole }, x);

    const v42 = try fx.store.int(42);
    const v43 = try fx.store.int(43);
    const result = try fx.engine.evalFunction(fx.env, "fallback", &.{ v42, v43 });

    try std.testing.expectEqual(outer, result);
}

test "pattern — restaure le neuvieme binding apres echec imbrique" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    try fx.ctor("Pair", 2);
    const pair = try fx.store.sym("Pair");

    const names = [_][]const u8{
        "x1", "x2", "x3", "x4", "x5",
        "x6", "x7", "x8", "x9",
    };
    var vars: [9]Id = undefined;
    for (names, 0..) |name, i| {
        vars[i] = try fx.store.sym(name);
    }

    const outer = try fx.store.int(99);
    try fx.env.put(vars[8], outer);

    const zero = try fx.store.int(0);
    const one = try fx.store.int(1);
    const value = try fx.store.int(42);

    // Neuf variables, puis un litteral qui provoque l'echec final.
    var pat = try fx.store.apply(pair, &.{ vars[8], zero });
    var arg = try fx.store.apply(pair, &.{ vars[8], one });

    var i: usize = 8;
    while (i > 0) {
        i -= 1;
        pat = try fx.store.apply(pair, &.{ vars[i], pat });
        arg = try fx.store.apply(pair, &.{ value, arg });
    }

    try fx.clause("deepFallback", &.{pat}, one);

    const hole = try fx.store.hole(0);
    try fx.clause("deepFallback", &.{hole}, vars[8]);

    const result = try fx.engine.evalFunction(fx.env, "deepFallback", &.{arg});
    try std.testing.expectEqual(outer, result);
}

test "pattern — litteral" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    const p = try fx.store.int(42);
    const body = try fx.store.int(1);
    try fx.clause("is42", &.{p}, body);

    const v42 = try fx.store.int(42);
    const r1 = try fx.engine.evalFunction(fx.env, "is42", &.{v42});
    try std.testing.expectEqual(body, r1);

    const v43 = try fx.store.int(43);
    const r2 = fx.engine.evalFunction(fx.env, "is42", &.{v43});
    try std.testing.expectError(error.ArityMismatch, r2);
}


test "raw_free rejects unknown, mismatched and repeated frees without corrupting buffers" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    const env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const raw_alloc = try store.sym("raw_alloc");
    const raw_free = try store.sym("raw_free");
    const ptr = try engine.eval(try store.apply(raw_alloc, &.{try store.int(8)}));
    const eight = try store.int(8);
    const seven = try store.int(7);

    try std.testing.expectError(
        error.InvalidFree,
        engine.eval(try store.apply(raw_free, &.{ptr, seven})),
    );
    try std.testing.expectEqual(@as(usize, 1), engine.raw_buffers.count());

    try std.testing.expectError(
        error.InvalidFree,
        engine.eval(try store.apply(raw_free, &.{try store.int(123456), eight})),
    );
    try std.testing.expectEqual(@as(usize, 1), engine.raw_buffers.count());

    _ = try engine.eval(try store.apply(raw_free, &.{ptr, eight}));
    try std.testing.expectEqual(@as(usize, 0), engine.raw_buffers.count());

    try std.testing.expectError(
        error.InvalidFree,
        engine.eval(try store.apply(raw_free, &.{ptr, eight})),
    );
    try std.testing.expectEqual(@as(usize, 0), engine.raw_buffers.count());
}

test "raw_alloc and raw_free reject negative sizes without allocation" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    const env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const raw_alloc = try store.sym("raw_alloc");
    const raw_free = try store.sym("raw_free");
    try std.testing.expectError(
        error.InvalidInput,
        engine.eval(try store.apply(raw_alloc, &.{try store.int(-1)})),
    );
    const ptr = try store.int(0);
    try std.testing.expectError(
        error.InvalidInput,
        engine.eval(try store.apply(raw_free, &.{ptr, try store.int(-1)})),
    );
    try std.testing.expectEqual(@as(usize, 0), engine.raw_buffers.count());
}

// --- AddClause capacity tests (2026-11-13) ---

test "addClause - 64 clauses ok, 65th returns TooManyClauses" {
    var def = FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    var i: u8 = 0;
    while (i < 64) : (i += 1) {
        try def.addClause(&.{}, 0, null);
    }
    try std.testing.expectEqual(@as(u8, 64), def.num_clauses);
    try std.testing.expectError(error.TooManyClauses, def.addClause(&.{}, 0, null));
}

test "pattern — sixteen-argument function binds final parameter" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    const names = [_][]const u8{
        "p0", "p1", "p2", "p3", "p4", "p5", "p6", "p7",
        "p8", "p9", "p10", "p11", "p12", "p13", "p14", "p15",
    };
    var patterns: [MAX_FUNCTION_PATTERN_ARITY]Id = undefined;
    var values: [MAX_FUNCTION_PATTERN_ARITY]Id = undefined;
    for (names, 0..) |name, index| {
        patterns[index] = try fx.store.sym(name);
        values[index] = try fx.store.int(@intCast(index + 100));
    }
    try fx.clause("sixteen", &patterns, patterns[15]);

    const result = try fx.engine.evalFunction(fx.env, "sixteen", &values);
    try std.testing.expectEqual(values[15], result);
}

test "pattern — nine-argument function binds every parameter" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    const names = [_][]const u8{ "a", "b", "c", "d", "e", "f", "g", "h", "i" };
    var patterns: [9]Id = undefined;
    var values: [9]Id = undefined;
    for (names, 0..) |name, index| {
        patterns[index] = try fx.store.sym(name);
        values[index] = try fx.store.int(@intCast(index + 10));
    }
    try fx.clause("nine", &patterns, patterns[8]);

    const result = try fx.engine.evalFunction(fx.env, "nine", &values);
    try std.testing.expectEqual(values[8], result);
}

test "addClause - 9 patterns are retained without truncation" {
    var def = FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    const patterns = [_]Id{ 0, 1, 2, 3, 4, 5, 6, 7, 8 };
    try def.addClause(&patterns, 42, null);
    try std.testing.expectEqual(@as(u8, 9), def.clauses[0].num_patterns);
    try std.testing.expectEqualSlices(Id, &patterns, def.clauses[0].patterns[0..9]);
}

test "evaluator rejects calls above the shared pattern arity bound" {
    const allocator = std.testing.allocator;
    var fx = try PatternFixture.init(allocator);
    defer fx.deinit();

    const names = [_][]const u8{
        "arg_0", "arg_1", "arg_2", "arg_3", "arg_4", "arg_5", "arg_6", "arg_7",
        "arg_8", "arg_9", "arg_10", "arg_11", "arg_12", "arg_13", "arg_14", "arg_15",
    };
    var patterns: [MAX_FUNCTION_PATTERN_ARITY]Id = undefined;
    var values: [MAX_FUNCTION_PATTERN_ARITY + 1]Id = undefined;
    for (names, 0..) |name, index| {
        patterns[index] = try fx.store.sym(name);
    }
    for (0..values.len) |index| {
        values[index] = try fx.store.int(@intCast(index));
    }
    try fx.clause("bounded", &patterns, patterns[0]);

    try std.testing.expectError(
        error.ArityMismatch,
        fx.engine.evalFunction(fx.env, "bounded", &values),
    );
    try std.testing.expectError(
        error.ArityMismatch,
        evalMagic(&fx.store, fx.env, &fx.engine, "add", &values, 0),
    );
}

test "addClause - 16 patterns ok, 17 returns ArityTooHigh" {
    var def = FunctionDef{ .clauses = undefined, .num_clauses = 0 };
    const p16 = [_]Id{0} ** MAX_FUNCTION_PATTERN_ARITY;
    try def.addClause(&p16, 0, null);
    try std.testing.expectEqual(@as(usize, 16), def.clauses[0].num_patterns);
    const p17 = [_]Id{0} ** 17;
    try std.testing.expectError(error.ArityTooHigh, def.addClause(&p17, 0, null));
}

test "register - TooManyClauses propagates from addClause" {
    var reg = FunctionRegistry.init(std.testing.allocator);
    defer reg.deinit();
    var i: u8 = 0;
    while (i < 64) : (i += 1) {
        try reg.register("f", &.{}, 0);
    }
    try std.testing.expectError(error.TooManyClauses, reg.register("f", &.{}, 0));
}

test "schedule budget rejects negative and overflowing values" {
    try std.testing.expectError(error.TypeError, makeScheduleBudget(-1));

    const zero = try makeScheduleBudget(0);
    try std.testing.expectEqual(@as(u64, 0), zero.per_task);
    try std.testing.expectEqual(@as(u64, 0), zero.max_dispatches);

    const normal = try makeScheduleBudget(1_000);
    try std.testing.expectEqual(@as(u64, 1_000), normal.per_task);
    try std.testing.expectEqual(@as(u64, 10_000), normal.max_dispatches);

    try std.testing.expectError(
        error.TypeError,
        makeScheduleBudget(std.math.maxInt(i64)),
    );
}



test "R1 binding without a body returns its value without an environment" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();

    const value = try store.int(23);
    const symbol = try store.interner.intern("unused");
    const span = try store.pushSpan(&.{value});
    const root = try store.addNode(.{
        .tag = .bind,
        .payload = symbol,
        .aux = 0,
        .span_a = span,
        .span_b = Span.EMPTY,
    });

    var machine = R1StepMachine.init(allocator, &store, root);
    defer machine.deinit();
    var state = R1StepState.running;
    var fuel: usize = 0;
    while (state == .running and fuel < 16) : (fuel += 1) {
        state = try machine.step();
    }

    try std.testing.expectEqual(R1StepState.completed, state);
    try std.testing.expectEqual(value, machine.value().?);
}


test "direct beta reduction snapshots lambda body across argument pool growth" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const param_sym = try store.interner.intern("x");
    const param = try store.sym("x");
    const body_span = try store.pushSpan(&.{param});
    const lambda = try store.addNode(.{
        .tag = .lambda,
        .payload = param_sym,
        .aux = 0,
        .span_a = body_span,
        .span_b = expr.Span.EMPTY,
    });

    const tuple_fn = try store.sym("tuple");
    var tuple_expr = try store.int(0);
    var index: usize = 0;
    while (index < 16) : (index += 1) {
        const sibling = try store.int(@intCast(index + 1));
        tuple_expr = try store.apply(tuple_fn, &.{ tuple_expr, sibling });
    }
    const seq_fn = try store.sym("seq");
    const final_value = try store.int(99);
    const arg_expr = try store.apply(seq_fn, &.{ tuple_expr, final_value });
    const call = try store.apply(lambda, &.{arg_expr});

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const old_capacity = store.pool.capacity;
    const result = try engine.eval(call);

    try std.testing.expect(store.pool.capacity > old_capacity);
    const result_node = store.get(result);
    try std.testing.expectEqual(expr.Tag.lit, result_node.tag);
    try std.testing.expectEqual(@as(i64, 99), store.lits.items[result_node.aux].int);
}


test "env-bound lambda snapshots its body before argument evaluation grows Store pool" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const body = try store.sym("x");
    const lambda_id = try store.lambda(&.{"x"}, body);
    const f_sym = try store.interner.intern("f");
    try env.put(f_sym, lambda_id);

    const tuple_sym = try store.sym("tuple");
    const one = try store.int(1);
    const two = try store.int(2);
    const tuple_arg = try store.apply(tuple_sym, &.{ one, two });
    const root = try store.apply(try store.sym("f"), &.{tuple_arg});

    // Force the tuple evaluator's reserveSpan calls to grow the pool
    // after the outer lambda body has been selected.
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const capacity_before = store.pool.capacity;
    const result = try evaluate(&store, env, &engine, root, 0);

    try std.testing.expect(store.pool.capacity > capacity_before);
    const result_node = store.get(result);
    try std.testing.expectEqual(expr.Tag.apply, result_node.tag);
    const tuple_head = store.get(result_node.payload);
    try std.testing.expectEqualStrings("tuple", store.interner.resolve(tuple_head.payload));
}



test "first-class lambda snapshots body across argument evaluation growth" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const sym_f = try store.interner.intern("f");
    const x_ref = try store.sym("x");
    const one = try store.int(1);
    const plus = try store.sym("+");
    const lambda_body = try store.apply(plus, &.{ x_ref, one });
    const lambda = try store.lambda(&.{"x"}, lambda_body);
    const f_ref = try store.sym("f");
    const operator = try store.bindSymWithBody(sym_f, lambda, f_ref);

    // Evaluating the argument performs another first-class lambda call.
    // Its substitution rebuilds the body application and grows Store.pool.
    const inner_argument = try store.apply(operator, &.{one});
    const application = try store.apply(operator, &.{inner_argument});

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const capacity_before = store.pool.capacity;
    const result = try engine.eval(application);

    const result_node = store.get(result);
    try std.testing.expectEqual(Tag.lit, result_node.tag);
    switch (store.getLit(result_node.aux)) {
        .int => |value| try std.testing.expectEqual(@as(i64, 3), value),
        else => return error.TestUnexpectedResult,
    }
    try std.testing.expect(store.pool.capacity > capacity_before);
}


test "TLS operation capabilities gate connect read write and close on opaque TCP handles" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    var env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const kinds = [_]CapKind{ .tls_connect, .tls_read, .tls_write, .tls_close };
    for (kinds, 0..) |kind, index| {
        try engine.capabilities.put(allocator, @intCast(index + 1), .{
            .kind = kind,
            .resource = try allocator.dupe(u8, "example.org"),
        });
    }
    try checkCap(&engine, 1, .tls_connect, "example.org");
    try checkCap(&engine, 2, .tls_read, "example.org");
    try checkCap(&engine, 3, .tls_write, "example.org");
    try checkCap(&engine, 4, .tls_close, "example.org");
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 1, .tls_connect, "other.example"));
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 2, .tls_read, "other.example"));
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 3, .tls_write, "other.example"));
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 4, .tls_close, "other.example"));
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 2, .tls_connect, "example.org"));

    const wrong_connect = try store.int(2);
    const wrong_read = try store.int(3);
    const wrong_write = try store.int(4);
    const wrong_close = try store.int(1);
    const tcp_handle = try store.int(12345);
    const tls_handle = try store.int(12345);
    try engine.tls_connections.put(allocator, 12345, .{
        .conn = undefined,
        .tcp_handle = 12345,
        .resource = try allocator.dupe(u8, "example.org"),
    });
    const host_sym = try store.interner.intern("example.org");
    const host = try store.lit(.{ .str = host_sym });
    const payload_sym = try store.interner.intern("payload");
    const payload = try store.lit(.{ .str = payload_sym });

    try std.testing.expectError(error.CapabilityDenied, engine.eval(try store.apply(try store.sym("@tls_connect"), &.{ wrong_connect, tcp_handle, host })));
    const nul_host_sym = try store.interner.intern("example.org\x00.attacker.invalid");
    const nul_host = try store.lit(.{ .str = nul_host_sym });
    try std.testing.expectError(error.InvalidInput, engine.eval(try store.apply(
        try store.sym("@tls_connect"),
        &.{ try store.int(1), tcp_handle, nul_host },
    )));
    try std.testing.expectError(error.CapabilityDenied, engine.eval(try store.apply(try store.sym("@tls_read"), &.{ wrong_read, tls_handle })));
    try std.testing.expectError(error.CapabilityDenied, engine.eval(try store.apply(try store.sym("@tls_write"), &.{ wrong_write, tls_handle, payload })));
    try std.testing.expectError(error.CapabilityDenied, engine.eval(try store.apply(try store.sym("@tls_close"), &.{ wrong_close, tls_handle })));

    try std.testing.expectEqual(@as(usize, 1), engine.tls_connections.count());
    const removed_tls = engine.tls_connections.fetchRemove(12345) orelse return error.TestUnexpectedResult;
    allocator.free(removed_tls.value.resource);
    try std.testing.expectEqual(@as(usize, 0), engine.tls_connections.count());
}

test "TLS capability names are parsed independently" {
    try std.testing.expectEqual(CapKind.tls_connect, parseCapKind("tls:connect").?);
    try std.testing.expectEqual(CapKind.tls_read, parseCapKind("tls:read").?);
    try std.testing.expectEqual(CapKind.tls_write, parseCapKind("tls:write").?);
    try std.testing.expectEqual(CapKind.tls_close, parseCapKind("tls:close").?);
    try std.testing.expect(parseCapKind("tls:any") == null);
}


test "network timeout conversion rejects negative and overflowing seconds" {
    try std.testing.expectEqual(@as(u64, 0), try timeoutSecondsToNs(0));
    try std.testing.expectEqual(@as(u64, 1_000_000_000), try timeoutSecondsToNs(1));
    try std.testing.expectError(error.InvalidInput, timeoutSecondsToNs(-1));
    try std.testing.expectError(error.InvalidInput, timeoutSecondsToNs(std.math.maxInt(i64)));
}


test "runtime stats formatter is bounded and does not mutate the Store" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    const env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    const nodes_before = store.nodes.items.len;
    var buffer: [1024]u8 = undefined;
    const json = try engine.formatRuntimeStats(&buffer);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"processes\": 0") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"store_nodes\": 0") != null);
    std.debug.print("runtime stats JSON: {s}\n", .{json});
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();
    try std.testing.expect(parsed.value == .object);
    try std.testing.expectEqual(nodes_before, store.nodes.items.len);

    try engine.processes.put(allocator, 1, .{});
    const populated = try engine.formatRuntimeStats(&buffer);
    try std.testing.expect(std.mem.indexOf(u8, populated, "\"processes\": 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, populated, "\"process_mem\": 0") == null);
    try std.testing.expectEqual(nodes_before, store.nodes.items.len);
}


test "UDP timeout capability is distinct from receive capability" {
    const allocator = std.testing.allocator;
    var store = Store.init(allocator);
    defer store.deinit();
    const env = try Env.create(allocator);
    defer env.unref();
    var engine = Engine.initTest(allocator, &store, env);
    defer engine.deinit();

    try engine.capabilities.put(allocator, 1, .{
        .kind = .net_recvfrom,
        .resource = try allocator.dupe(u8, ""),
    });
    try engine.capabilities.put(allocator, 2, .{
        .kind = .net_set_timeout,
        .resource = try allocator.dupe(u8, ""),
    });
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 1, .net_set_timeout, ""));
    try checkCap(&engine, 2, .net_set_timeout, "");
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 2, .net_recvfrom, ""));
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 2, .net_sendto, ""));
    try std.testing.expectError(error.CapabilityDenied, checkCap(&engine, 2, .net_socket_udp, ""));
}

test "TLS and UDP capability names are parsed independently" {
    try std.testing.expectEqual(CapKind.net_set_timeout, parseCapKind("net:set_timeout").?);
    try std.testing.expect(parseCapKind("net:timeout") == null);
}
