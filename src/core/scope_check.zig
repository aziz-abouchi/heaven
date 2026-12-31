// scope_check.zig — vérification arité + litteral-comme-fonction
// Walk l'AST Core (expr.Store) : pour chaque .call dont le payload est un
// Sym qui résout à une fonction connue, vérifie l'arité.
// Aussi : .call dont le payload ressemble à un littéral (chiffre en tête)
// → signale ApplyNonFunction.

const std = @import("std");
const expr = @import("expr");
const engine_expr = @import("engine_expr");
const DiagnosticList = @import("../compiler/diagnostics.zig").DiagnosticList;
const Position = @import("../compiler/diagnostics.zig").Position;

const builtin = @import("builtin");
const platform = @import("platform");
const is_freestanding = builtin.target.os.tag == .freestanding;

inline fn debugPrint(comptime fmt: []const u8, args: anytype) void {
    if (comptime is_freestanding) return;
    platform.debug.print(fmt, args);
}

pub const Kind = enum { arity, apply_non_function };

pub const Diagnostic = struct {
    kind: Kind,
    name: []const u8,
    expected: u32,
    found: u32,
};

pub const Diags = struct {
    items: std.ArrayListUnmanaged(Diagnostic) = .{},
    allocator: std.mem.Allocator,
    allocation_failed: bool = false,

    pub fn init(allocator: std.mem.Allocator) Diags {
        return .{ .allocator = allocator };
    }
    pub fn deinit(self: *Diags) void {
        self.items.deinit(self.allocator);
    }
    pub fn add(self: *Diags, d: Diagnostic) void {
        self.items.append(self.allocator, d) catch {
            self.allocation_failed = true;
        };
    }
    pub fn count(self: *const Diags) usize {
        return self.items.items.len;
    }
    pub fn print(self: *const Diags, file_path: []const u8) void {
        for (self.items.items) |d| {
            switch (d.kind) {
                .arity => debugPrint(
                    "{s}: arity mismatch '{s}': expected {d}, found {d}\n",
                    .{ file_path, d.name, d.expected, d.found },
                ),
                .apply_non_function => debugPrint(
                    "{s}: applying non-function '{s}' (looks like a literal)\n",
                    .{ file_path, d.name },
                ),
            }
        }
    }
};

fn isDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

pub fn checkExpr(
    store: *expr.Store,
    engine: *engine_expr.Engine,
    id: expr.Id,
    diags: *Diags,
    depth: u32,
) void {
    if (depth > 500) return;
    if (id >= store.len()) return;
    const node = store.get(id);

    if (node.tag == .call) {
        // payload = Sym (function name or op)
        if (node.payload < store.interner.list.items.len) {
            const name = store.interner.resolve(node.payload);
            const args_len: u32 = @intCast(store.spanSliceConst(node.span_a).len);

            if (engine.fns.get(name)) |fn_def| {
                if (fn_def.num_clauses > 0) {
                    const expected: u32 = fn_def.clauses[0].num_patterns;
                    if (expected != args_len) {
                        diags.add(.{
                            .kind = .arity,
                            .name = name,
                            .expected = expected,
                            .found = args_len,
                        });
                    }
                }
            } else if (name.len > 0 and isDigit(name[0])) {
                // (0 unit) → "0" n'est pas une fonction
                diags.add(.{
                    .kind = .apply_non_function,
                    .name = name,
                    .expected = 0,
                    .found = args_len,
                });
            }
        }
    }

    for (store.spanSliceConst(node.span_a)) |c| checkExpr(store, engine, c, diags, depth + 1);
    for (store.spanSliceConst(node.span_b)) |c| checkExpr(store, engine, c, diags, depth + 1);
}


// ─────────────────────────────────────────────────────────────
// checkUnboundV2 — walker AST avec contexte lexical (Session 44)
//
// Remplace l'approche v0.1 (scan store naïf) qui produisait 20+
// faux positifs sur os/scheduler.hvn. Basé sur Bridge.roots
// (7430b15) qui ne contient que les définitions top-level réelles.
//
// Approche :
//  - Passe 1 : collecter tous les noms définis (bind.payload,
//    lambda.payload, letrec.payload) récursivement depuis roots.
//  - Passe 2 : walk chaque root, à chaque .sym rencontré en
//    position de RÉFÉRENCE (pas payload de .bind), vérifier qu'il
//    est dans le scope global (définitions + builtins) ou filtré.
//
// Filtres (repris de v0.1, validés empiriquement) :
//  - @magic, _hole, digit-en-tête
//  - nom qualifié (contient '.')
//  - suffix '_decl' (fallbacks tree-sitter)
//  - keywords import/export/as
//  - builtins statiques (opérateurs, keywords, types, primitives)
//
// Limitation : scope flat (pas de push/pop). Le shadowing est
// ignoré. Pour v0.2, acceptable (le livre n'utilise pas de
// shadowing critique).
// ─────────────────────────────────────────────────────────────
pub fn checkUnboundV2(
    allocator: std.mem.Allocator,
    store: *expr.Store,
    roots: []const expr.Id,
    extra_defined: []const []const u8,
    positions: *const std.AutoHashMapUnmanaged(expr.Id, Position),
    diagnostics: *DiagnosticList,
) !usize {
    var defined = std.StringHashMap(void).init(allocator);
    defer defined.deinit();

    // Alias d'import pré-collectés par le caller (Session 45, fix
    // 2026-11-10). Bridge.buildFile ne traite pas import_decl → le
    // walker ne voyait jamais `R` (alias de lib/std/result.hvn).
    for (extra_defined) |name| {
        if (name.len > 0) try defined.put(name, {});
    }

    const builtins = [_][]const u8{
        // Opérateurs binaires et unaires
        "+", "-", "*", "/", "%", "^",
        "<", ">", "<=", ">=", "==", "!=", "=", ">>>",
        "&&", "||", "!",
        // Keywords
        "if", "then", "else", "let", "in", "lambda",
        "data", "case", "match", "do", "import", "as", "test",
        "theorem", "prove", "by", "on",
        "comment", "true", "false", "unit", "Unit",
        // Builtins primitifs
        "print", "println", "debug",
        "len", "length", "size",
        "map", "filter", "reduce", "fold", "sum",
        "sort", "reverse", "head", "tail", "push", "pop",
        "read_file", "write_file",
        "spawn", "send", "receive", "perform", "handle",
        "assert", "assert_eq", "assert_ne", "assert_err",
        "assert_not", "assert_is",
        "sample", "observe", "infer", "steal",
        "cons", "nil",
        // Alias opérateurs
        "add", "sub", "mul", "div", "mod",
        "and", "or", "not", "eq", "neq", "lt", "gt", "le", "ge",
        "seq", "block", "tuple", "bind",
        // Primitives runtime
        "int_to_string", "str_eq", "int_eq", "string_length", "string_ptr", "peek_byte",
        "string_concat", "string_substring", "string_matches_at",
        "char_string",
        // Types standards
        "Int", "Str", "Bool", "Float", "Nat", "List", "Maybe", "Result",
        // Constructeurs standards
        "Ok", "Err", "Some", "None", "Cons", "Nil",
        "TLNil", "TLCons",
    };
    for (builtins) |b| try defined.put(b, {});

    // Passe 1 : collecter définitions
    for (roots) |rid| {
        try collectDefsV2(store, rid, &defined, 0);
    }

    // Passe 2 : walker références
    var errors: usize = 0;
    for (roots) |rid| {
        try walkRefsV2(store, rid, &defined, &errors, positions, diagnostics, 0);
    }
    return errors;
}

fn isFilteredV2(name: []const u8) bool {
    if (name.len == 0) return true;
    if (name[0] == '@' or name[0] == '_') return true;
    if (isDigit(name[0])) return true;
    if (std.mem.indexOfScalar(u8, name, '.') != null) return true;
    if (std.mem.endsWith(u8, name, "_decl")) return true;
    // Nœuds d'erreur tree-sitter (Session 45, fix 2026-11-10) :
    // le parser émet sym("ERROR") quand il ne peut pas récupérer.
    // Ce n'est pas une variable utilisateur — toujours filtrer.
    if (std.mem.eql(u8, name, "ERROR")) return true;
    // Fragments multi-lignes (source brute) : rejeter les payloads
    // contenant des sauts de ligne ou des caractères non-ident.
    for (name) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '?' and c != '.') return true;
    }
    return false;
}

fn collectDefsV2(store: *expr.Store, id: expr.Id, defined: *std.StringHashMap(void), depth: u32) !void {
    if (depth > 500) return error.NestingTooDeep;
    if (id >= store.len()) return;
    const node = store.get(id);
    switch (node.tag) {
        .bind, .lambda, .letrec => {
            if (node.payload < store.interner.list.items.len) {
                const name = store.interner.resolve(node.payload);
                if (name.len > 0) try defined.put(name, {});
            }
            for (store.spanSliceConst(node.span_a)) |c| try collectDefsV2(store, c, defined, depth + 1);
            for (store.spanSliceConst(node.span_b)) |c| try collectDefsV2(store, c, defined, depth + 1);
        },
        else => {
            for (store.spanSliceConst(node.span_a)) |c| try collectDefsV2(store, c, defined, depth + 1);
            for (store.spanSliceConst(node.span_b)) |c| try collectDefsV2(store, c, defined, depth + 1);
        },
    }
}

fn walkRefsV2(
    store: *expr.Store,
    id: expr.Id,
    defined: *std.StringHashMap(void),
    errors: *usize,
    positions: *const std.AutoHashMapUnmanaged(expr.Id, Position),
    diagnostics: *DiagnosticList,
    depth: u32,
) !void {
    if (depth > 500) return error.NestingTooDeep;
    if (id >= store.len()) return;
    const node = store.get(id);
    switch (node.tag) {
        .sym => {
            if (node.payload >= store.interner.list.items.len) return;
            const name = store.interner.resolve(node.payload);
            if (name.len == 0) return;
            if (defined.contains(name)) return;
            if (isFilteredV2(name)) return;
            const pos = positions.get(id) orelse Position{ .line = 0, .col = 0 };
            diagnostics.errDetailed(
                pos.line,
                pos.col,
                pos.line,
                pos.col + @as(u32, @intCast(name.len)),
                "E1001",
                "Référence non définie : ce nom n'est présent dans aucun scope visible.",
                "Vérifiez l'orthographe, la déclaration et les alias d'import ; si ce nom vient d'une API externe, ajoutez l'import ou la déclaration correspondante.",
            );
            if (diagnostics.allocation_failed) return error.OutOfMemory;
            errors.* += 1;
        },
        .bind, .lambda, .letrec => {
            // payload = définition ; ne pas le visiter comme référence
            for (store.spanSliceConst(node.span_a)) |c| try walkRefsV2(store, c, defined, errors, positions, diagnostics, depth + 1);
            for (store.spanSliceConst(node.span_b)) |c| try walkRefsV2(store, c, defined, errors, positions, diagnostics, depth + 1);
        },
        else => {
            for (store.spanSliceConst(node.span_a)) |c| try walkRefsV2(store, c, defined, errors, positions, diagnostics, depth + 1);
            for (store.spanSliceConst(node.span_b)) |c| try walkRefsV2(store, c, defined, errors, positions, diagnostics, depth + 1);
        },
    }
}


test "unbound references become located actionable compiler diagnostics" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const missing = try store.sym("missing_value");
    const root = try store.bind("main", missing);

    var positions = std.AutoHashMapUnmanaged(expr.Id, Position){};
    defer positions.deinit(allocator);
    try positions.put(allocator, missing, .{ .line = 4, .col = 8 });

    var diagnostics = DiagnosticList.init(allocator);
    defer diagnostics.deinit();

    const count = try checkUnboundV2(
        allocator,
        &store,
        &.{root},
        &.{},
        &positions,
        &diagnostics,
    );

    try std.testing.expectEqual(@as(usize, 1), count);
    try std.testing.expectEqual(@as(usize, 1), diagnostics.items.items.len);
    const diagnostic = diagnostics.items.items[0];
    try std.testing.expectEqualStrings("E1001", diagnostic.code);
    try std.testing.expectEqual(@as(u32, 4), diagnostic.start.line);
    try std.testing.expectEqual(@as(u32, 8), diagnostic.start.col);
    try std.testing.expectEqual(@as(u32, 21), diagnostic.end.col);
    try std.testing.expect(diagnostic.help != null);
}


test "unbound walker propagates allocation failure while collecting import aliases" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const root = try store.bind("main", try store.int(1));
    var positions = std.AutoHashMapUnmanaged(expr.Id, Position){};
    defer positions.deinit(allocator);
    var diagnostics = DiagnosticList.init(allocator);
    defer diagnostics.deinit();

    var backing: [0]u8 = .{};
    var fixed = std.heap.FixedBufferAllocator.init(&backing);
    try std.testing.expectError(
        error.OutOfMemory,
        checkUnboundV2(
            fixed.allocator(),
            &store,
            &.{root},
            &.{"ExternalAlias"},
            &positions,
            &diagnostics,
        ),
    );
}


test "scope checker diagnostics expose allocation failure" {
    var backing: [0]u8 = .{};
    var fixed = std.heap.FixedBufferAllocator.init(&backing);
    var diagnostics = Diags.init(fixed.allocator());
    defer diagnostics.deinit();

    diagnostics.add(.{
        .kind = .arity,
        .name = "f",
        .expected = 2,
        .found = 1,
    });

    try std.testing.expect(diagnostics.allocation_failed);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.count());
}


test "unbound walker rejects AST nesting beyond its recursion budget" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var root = try store.int(0);
    for (0..502) |i| {
        const name = try std.fmt.allocPrint(allocator, "nested_{d}", .{i});
        defer allocator.free(name);
        root = try store.bind(name, root);
    }

    var positions = std.AutoHashMapUnmanaged(expr.Id, Position){};
    defer positions.deinit(allocator);
    var diagnostics = DiagnosticList.init(allocator);
    defer diagnostics.deinit();

    try std.testing.expectError(
        error.NestingTooDeep,
        checkUnboundV2(allocator, &store, &.{root}, &.{}, &positions, &diagnostics),
    );
}
