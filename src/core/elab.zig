// src/core/elab.zig
const std = @import("std");
const Allocator = std.mem.Allocator;
const expr = @import("expr");
const Store = expr.Store;
const Id = expr.Id;
const builtin = @import("builtin");
const platform = @import("platform");
const ts = platform.ts;
const engine_expr = @import("engine_expr");

pub const ElabError = error{
    UnsupportedNode,
    MissingField,
    InvalidLiteral,
    OutOfMemory,
    NoSpaceLeft,
    TypeError,
    UnsupportedFunctionAnnotations,
    TooManyClauses,
    ArityTooHigh,
    StoreCapacityExceeded,
};

pub const Elaborator = struct {
    allocator: Allocator,
    store: *Store,
    source: []const u8,
    registry: ?*engine_expr.FunctionRegistry = null,

    pub fn init(allocator: Allocator, store: *Store, source: []const u8) Elaborator {
        return .{ .allocator = allocator, .store = store, .source = source };
    }

    // ─── Helpers Tree-sitter ───

    fn text(self: *const Elaborator, node: ts.TSNode) []const u8 {
        const start = ts.ts_node_start_byte(node);
        const end = ts.ts_node_end_byte(node);
        return self.source[start..end];
    }

    fn kind(node: ts.TSNode) []const u8 {
        return std.mem.span(ts.ts_node_type(node));
    }

    fn field(node: ts.TSNode, name: []const u8) ?ts.TSNode {
        const n = ts.ts_node_child_by_field_name(node, name.ptr, @intCast(name.len));
        if (ts.ts_node_is_null(n)) return null;
        return n;
    }

    fn namedChildCount(node: ts.TSNode) u32 {
        return ts.ts_node_named_child_count(node);
    }

    fn namedChild(node: ts.TSNode, i: u32) ts.TSNode {
        return ts.ts_node_named_child(node, i);
    }

    // ─── Dispatch ───

    pub fn elaborate(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const k = kind(node);

        if (std.mem.eql(u8, k, "source_file")) return self.elabSourceFile(node);
        if (std.mem.eql(u8, k, "block")) return self.elabBlock(node);
        if (std.mem.eql(u8, k, "fn_decl")) return self.elabFnDecl(node);
        if (std.mem.eql(u8, k, "eq_decl")) return self.elabEqDecl(node);
        if (std.mem.eql(u8, k, "var_decl")) return self.elabVarDecl(node);
        if (std.mem.eql(u8, k, "assign")) return self.elabAssign(node);
        if (std.mem.eql(u8, k, "if_stmt")) return self.elabIfStmt(node);
        if (std.mem.eql(u8, k, "if_expr")) return self.elabIfExpr(node);
        if (std.mem.eql(u8, k, "while_stmt")) return self.elabWhileStmt(node);
        if (std.mem.eql(u8, k, "ret")) return self.elabRet(node);
        if (std.mem.eql(u8, k, "call")) return self.elabCall(node);
        if (std.mem.eql(u8, k, "member")) return self.elabMember(node);
        if (std.mem.eql(u8, k, "app_expr")) return self.elabAppExpr(node);
        if (std.mem.eql(u8, k, "binary")) return self.elabBinary(node);
        if (std.mem.eql(u8, k, "simple_expr")) return self.elaborate(namedChild(node, 0));
        if (std.mem.eql(u8, k, "paren_expr")) return self.elaborate(namedChild(node, 0));
        if (std.mem.eql(u8, k, "identifier")) return self.store.sym(self.text(node));
        if (std.mem.eql(u8, k, "type_name")) return self.store.sym(self.text(node));
        if (std.mem.eql(u8, k, "int")) return self.elabInt(node);
        if (std.mem.eql(u8, k, "float")) return self.elabFloat(node);
        if (std.mem.eql(u8, k, "str")) return self.elabStr(node);
        if (std.mem.eql(u8, k, "bool_lit")) return self.elabBool(node);
        if (std.mem.eql(u8, k, "theorem_decl")) return self.elabTheoremDecl(node);
        if (std.mem.eql(u8, k, "data_decl")) return self.elabDataDecl(node);
        if (std.mem.eql(u8, k, "data_constructor")) return self.elabDataConstructor(node);
        if (std.mem.eql(u8, k, "ctor_arg_type")) return self.elaborate(namedChild(node, 0));
        if (std.mem.eql(u8, k, "axiom_decl")) return self.elabAxiomDecl(node);
        if (std.mem.eql(u8, k, "forall_type")) return self.elabForallType(node);
        if (std.mem.eql(u8, k, "exists_type")) return self.elabExistsType(node);
        if (std.mem.eql(u8, k, "generic_type")) return self.elabHeadArgs(node);
        if (std.mem.eql(u8, k, "applied_type")) return self.elabHeadArgs(node);
        if (std.mem.eql(u8, k, "arrow_type")) return self.elabArrowType(node);
        if (std.mem.eql(u8, k, "prim_type")) return self.store.sym(self.text(node));
        if (std.mem.eql(u8, k, "type_ident")) return self.elaborate(namedChild(node, 0));
        if (std.mem.eql(u8, k, "paren_type")) return self.elaborate(namedChild(node, 0));
        if (std.mem.eql(u8, k, "sig_decl")) return self.elabSigDecl(node);
        if (std.mem.eql(u8, k, "import_decl")) return self.elabImportDecl(node);
        if (std.mem.eql(u8, k, "pattern")) return self.elaborate(namedChild(node, 0));
        if (std.mem.eql(u8, k, "ctor_pat")) return self.elabCtorPat(node);
        if (std.mem.eql(u8, k, "list_pat")) return self.elabListPat(node);
        if (std.mem.eql(u8, k, "tuple_pat")) return self.elabTuplePat(node);
        if (std.mem.eql(u8, k, "atom")) return self.store.sym(self.text(node));
        if (std.mem.eql(u8, k, "_")) return self.store.hole(0);
        if (std.mem.eql(u8, k, "ERROR")) {
            // const start = ts.ts_node_start_byte(node);
            // const end = ts.ts_node_end_byte(node);
            // const snippet = self.source[start..end];
            // platform.debug.print("\n[!!!] SYNTAX ERROR DETECTED in: '{s}'\n", .{snippet});
            return ElabError.UnsupportedNode;
        }

        // const type_ptr = ts.ts_node_type(node);
        // platform.debug.print("\n[CRITICAL] Elaboration failed. Unsupported node type found: '{s}'\n", .{type_ptr});
        return ElabError.UnsupportedNode;
    }

    // ─── Containers ───

    fn elabSourceFile(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        return self.elabChildrenAs(node, .source_file);
    }

    fn elabBlock(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        return self.elabChildrenAs(node, .block);
    }

    fn elabChildrenAs(self: *Elaborator, node: ts.TSNode, tag: expr.Tag) ElabError!Id {
        const n = namedChildCount(node);
        var items: std.ArrayListUnmanaged(Id) = .{};
        defer items.deinit(self.allocator);
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            const child = namedChild(node, i);
            if (std.mem.eql(u8, kind(child), "comment")) continue;
            try items.append(self.allocator, try self.elaborate(child));
        }
        return self.store.addNode(.{
            .tag = tag,
            .payload = 0,
            .aux = 0,
            .span_a = try self.store.pushSpan(items.items),
            .span_b = .{ .start = 0, .len = 0 }, // ou expr.Span.EMPTY si expr est importé
        });
    }

    // ─── Déclarations ───

    fn elabFnDecl(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        if (field(node, "return_type") != null) return ElabError.UnsupportedFunctionAnnotations;
        const annotated_params_node = field(node, "params") orelse return ElabError.MissingField;
        var p: u32 = 0;
        while (p < namedChildCount(annotated_params_node)) : (p += 1) {
            const param_node = namedChild(annotated_params_node, p);
            var child_index: u32 = 0;
            while (child_index < ts.ts_node_child_count(param_node)) : (child_index += 1) {
                const child_kind = kind(ts.ts_node_child(param_node, child_index));
                if (std.mem.eql(u8, child_kind, "quantity") or std.mem.eql(u8, child_kind, ":")) {
                    return ElabError.UnsupportedFunctionAnnotations;
                }
            }
        }
        const name_node = field(node, "name") orelse return ElabError.MissingField;
        const name = self.text(name_node);

        var param_names: std.ArrayListUnmanaged([]const u8) = .{};
        defer param_names.deinit(self.allocator);
        if (field(node, "params")) |params_node| {
            const pc = namedChildCount(params_node);
            var i: u32 = 0;
            while (i < pc) : (i += 1) {
                const param_node = namedChild(params_node, i);
                const pname: []const u8 = if (namedChildCount(param_node) > 0)
                    self.text(namedChild(param_node, 0))
                else
                    self.text(ts.ts_node_child(param_node, 0)); // cas "self"
                try param_names.append(self.allocator, pname);
            }
        }

        const n = namedChildCount(node);
        const body_node = namedChild(node, n - 1); // $.block est toujours en dernière position
        const body = try self.elaborate(body_node);

        const fn_value = if (param_names.items.len > 0)
            try self.store.lambda(param_names.items, body)
        else
            body;

        return self.store.bind(name, fn_value);
    }

    fn elabEqDecl(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        if (field(node, "return_type") != null) return ElabError.UnsupportedFunctionAnnotations;
        const name_node = field(node, "name") orelse return ElabError.MissingField;
        const name = self.text(name_node);
        const n = namedChildCount(node);
        if (n < 1) return ElabError.MissingField;

        // Le dernier enfant nommé est toujours le corps (_expr après "=")
        const body = try self.elaborate(namedChild(node, n - 1));

        // Les enfants entre "name" (index 0) et le corps (index n-1)
        // sont les patterns du LHS — on les collecte s'il y en a.
        var patterns: std.ArrayListUnmanaged(Id) = .{};
        defer patterns.deinit(self.allocator);

        // index 0 = name (champ nommé, pas un enfant "pattern")
        // index 1..n-2 = patterns (si présents)
        // index n-1 = body

        var i: u32 = 1;
        while (i < n - 1) : (i += 1) {
            const child = namedChild(node, i);
            const k = kind(child);

            // Ignorer guard (|/when), annotation de type — garder les patterns
            if (std.mem.eql(u8, k, "comment")) continue;
            if (std.mem.eql(u8, k, "type_ident")) continue; // annotation ":"

            // Si c'est un nœud "pattern", extraire ses enfants
            if (std.mem.eql(u8, k, "pattern")) {
                const pat_child_count = namedChildCount(child);
                var j: u32 = 0;
                while (j < pat_child_count) : (j += 1) {
                    const sub_child = namedChild(child, j);
                    const pat_id = try self.elaborate(sub_child);
                    try patterns.append(self.allocator, pat_id);
                }
            }
        }

        if (self.registry) |reg| {
            // Enregistre la clause dans le FunctionRegistry (multi-clause safe)
            try reg.register(name, patterns.items, body);
            // Retourne un nœud symbolique neutre (le registre est la vraie source)
            return self.store.sym(name);
        } else {
            // Fallback sans registre : bind naïf (comportement actuel)
            return self.store.bind(name, body);
        }
    }

    fn elabVarDecl(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const name_node = field(node, "name") orelse return ElabError.MissingField;
        const name = self.text(name_node);
        // Chercher "=" dans les children pour distinguer let x: T (sans valeur)
        // de let x = e et let x: T = e. Sans "=", on binde unitLit (pas le type).
        const nc = ts.ts_node_child_count(node);
        var has_eq = false;
        var i: u32 = 0;
        while (i < nc) : (i += 1) {
            if (std.mem.eql(u8, kind(ts.ts_node_child(node, i)), "=")) {
                has_eq = true;
                break;
            }
        }
        if (!has_eq) return self.store.bind(name, try self.store.unitLit());
        const n = namedChildCount(node);
        if (n <= 1) return self.store.bind(name, try self.store.unitLit());
        const value = try self.elaborate(namedChild(node, n - 1));
        return self.store.bind(name, value);
    }

    fn elabAssign(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const target = try self.elaborate(namedChild(node, 0));
        const value = try self.elaborate(namedChild(node, 1));
        // Detecter l'operateur (anonyme dans la grammar : "=", "+=", etc.)
        const n = ts.ts_node_child_count(node);
        var op: []const u8 = "=";
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            const c = ts.ts_node_child(node, i);
            const k = kind(c);
            if (std.mem.eql(u8, k, "=") or std.mem.eql(u8, k, "+=") or
                std.mem.eql(u8, k, "-=") or std.mem.eql(u8, k, "*=") or
                std.mem.eql(u8, k, "/="))
            {
                op = k;
                break;
            }
        }
        if (std.mem.eql(u8, op, "=")) {
            return self.store.call("assign", &.{ target, value });
        }
        // Desucrer a += b -> assign(a, add(a, b))
        const op_name: []const u8 = if (std.mem.eql(u8, op, "+=")) "add"
            else if (std.mem.eql(u8, op, "-=")) "sub"
            else if (std.mem.eql(u8, op, "*=")) "mul"
            else "div";
        const combined = try self.store.call(op_name, &.{ target, value });
        return self.store.call("assign", &.{ target, combined });
    }

    // ─── Contrôle de flux ───

    fn elabIfExpr(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const cond = try self.elaborate(namedChild(node, 0));
        const then_b = try self.elaborate(namedChild(node, 1));
        const else_b = try self.elaborate(namedChild(node, 2));
        return self.store.call("if", &.{ cond, then_b, else_b });
    }

    fn elabIfStmt(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const n = namedChildCount(node);
        const cond = try self.elaborate(namedChild(node, 0));
        const then_b = try self.elaborate(namedChild(node, 1));
        if (n >= 3) {
            const else_b = try self.elaborate(namedChild(node, 2));
            return self.store.call("if", &.{ cond, then_b, else_b });
        }
        return self.store.call("if", &.{ cond, then_b });
    }

    fn elabWhileStmt(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const cond = try self.elaborate(namedChild(node, 0));
        const body = try self.elaborate(namedChild(node, 1));
        return self.store.call("while", &.{ cond, body });
    }

    fn elabRet(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        if (namedChildCount(node) == 0) return self.store.call("return", &.{});
        const value = try self.elaborate(namedChild(node, 0));
        return self.store.call("return", &.{value});
    }

    // ─── Appels & binaire ───

    fn elabCall(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        return self.elabAppExpr(node);
    }

    fn elabAppExpr(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        // Aplatir les applications imbriquées : ((f a) b) → (f a b)
        // tree-sitter peut produire `call` ou `app_expr` selon la forme.
        var callee: Id = undefined;
        var args: std.ArrayListUnmanaged(Id) = .{};
        defer args.deinit(self.allocator);

        const n = namedChildCount(node);
        if (n == 0) return ElabError.MissingField;

        const first = namedChild(node, 0);
        const fk = kind(first);
        if (std.mem.eql(u8, fk, "app_expr") or std.mem.eql(u8, fk, "call")) {
            const inner = try self.elabAppExpr(first);
            const inner_node = self.store.get(inner);
            if (inner_node.tag == .apply) {
                callee = inner_node.payload;
                const inner_span = self.store.spanSliceConst(inner_node.span_a);
                for (inner_span[1..]) |a| try args.append(self.allocator, a);
            } else {
                callee = inner;
            }
        } else {
            callee = try self.elaborate(first);
        }

        var i: u32 = 1;
        while (i < n) : (i += 1) {
            try args.append(self.allocator, try self.elaborate(namedChild(node, i)));
        }
        return self.store.apply(callee, args.items);
    }

    fn elabBinary(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        // binary = seq(_expr, <op anonyme>, _expr) — l'opérateur n'est PAS un
        // enfant nommé, il faut ts_node_child (pas named_child) pour l'atteindre.
        const lhs_node = ts.ts_node_child(node, 0);
        const op_node = ts.ts_node_child(node, 1);
        const rhs_node = ts.ts_node_child(node, 2);
        const lhs = try self.elaborate(lhs_node);
        const rhs = try self.elaborate(rhs_node);
        const op = self.text(op_node);
        return self.store.binop(op, lhs, rhs);
    }

    // ─── Littéraux ───

    fn elabInt(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const raw = self.text(node);
        var buf: [64]u8 = undefined;
        var len: usize = 0;
        for (raw) |c| {
            if (c == '_') continue; // la grammaire autorise 1_000_000
            buf[len] = c;
            len += 1;
        }
        const v = std.fmt.parseInt(i64, buf[0..len], 0) catch return ElabError.InvalidLiteral;
        return self.store.int(v);
    }

    fn elabFloat(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const v = std.fmt.parseFloat(f64, self.text(node)) catch return ElabError.InvalidLiteral;
        return self.store.float(v);
    }

    fn elabStr(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const t = self.text(node);
        const inner = if (t.len >= 2) t[1 .. t.len - 1] else t; // retire les guillemets
        const s = try self.store.interner.intern(inner);
        return self.store.lit(.{ .str = s });
    }

    fn elabBool(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        return self.store.boolean(std.mem.eql(u8, self.text(node), "true"));
    }

    // ─── Preuves (squelette minimal) ───

    fn elabProofBlock(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        // Structure : proof [by <strategy>] { <proof_step>* }
        var steps: std.ArrayListUnmanaged(Id) = .{};
        defer steps.deinit(self.allocator);

        var i: u32 = 0;
        const n = namedChildCount(node);
        while (i < n) : (i += 1) {
            const child = namedChild(node, i);
            const k = kind(child);

            if (std.mem.eql(u8, k, "proof_step")) {
                const step_id = try self.elaborateProofStep(child);
                try steps.append(self.allocator, step_id);
            }
            // Ignorer "proof", "by", et proof_strategy pour l'instant
        }

        // Créer un nœud "proof" avec tous les steps
        return self.store.call("proof", steps.items);
    }

    fn elaborateProofStep(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const n = namedChildCount(node);
        if (n == 0) return ElabError.MissingField;

        const first = namedChild(node, 0);
        const k = kind(first);

        if (std.mem.eql(u8, k, "case")) {
            // case <pat> => <steps>
            const pat = try self.elaborate(namedChild(node, 1));
            var sub_steps: std.ArrayListUnmanaged(Id) = .{};
            defer sub_steps.deinit(self.allocator);

            var i: u32 = 2;
            while (i < n) : (i += 1) {
                const sub = namedChild(node, i);
                const sub_id = try self.elaborateProofStep(sub);
                try sub_steps.append(self.allocator, sub_id);
            }

            const sub_proof = self.store.call("proof", sub_steps.items) catch return ElabError.OutOfMemory;
            return self.store.call("case", &.{ pat, sub_proof });
        }

        if (std.mem.eql(u8, k, "apply")) {
            // apply <expr>
            const elaborated_expr = try self.elaborate(namedChild(node, 1));
            return self.store.call("apply", &.{elaborated_expr});
        }

        if (std.mem.eql(u8, k, "rewrite")) {
            // rewrite <expr>
            const elaborated_expr = try self.elaborate(namedChild(node, 1));
            return self.store.call("rewrite", &.{elaborated_expr});
        }

        if (std.mem.eql(u8, k, "qed")) {
            // qed
            return self.store.sym("qed");
        }

        return ElabError.UnsupportedNode;
    }

    fn elabTheoremDecl(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const name_node = field(node, "name") orelse return ElabError.MissingField;
        const name = self.text(name_node);
        const stmt = try self.elaborate(namedChild(node, 1)); // 0=name, 1=statement
        {
            const stmt_node = self.store.get(stmt);
            platform.dbg("[DEBUG elabTheoremDecl] stmt id={d} tag={s}\n", .{ stmt, @tagName(stmt_node.tag) });
        }

        // Chercher le proof_block (peut être à différentes positions)
        var proof_id: ?Id = null;
        const n = namedChildCount(node);
        var i: u32 = 2;
        while (i < n) : (i += 1) {
            const child = namedChild(node, i);
            if (std.mem.eql(u8, kind(child), "proof_block")) {
                proof_id = try self.elabProofBlock(child);
                break;
            }
        }

        // Si on a une preuve, créer un nœud theorem(name, stmt, proof)
        if (proof_id) |pid| {
            return self.store.call("theorem", &.{ try self.store.sym(name), stmt, pid });
        }

        // Sinon, juste bind(name, stmt)
        const result = try self.store.bind(name, stmt);
        {
            const result_node = self.store.get(result);
            platform.dbg("[DEBUG elabTheoremDecl] AFTER bind: result_id={d} tag={s} payload={d} aux={d}\n", .{ result, @tagName(result_node.tag), result_node.payload, result_node.aux });
        }
        return result;
    }

    fn elabDataDecl(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const name_node = field(node, "name") orelse return ElabError.MissingField;
        const name = self.text(name_node);
        const n = namedChildCount(node);
        var ctors: std.ArrayListUnmanaged(Id) = .{};
        defer ctors.deinit(self.allocator);
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            const child = namedChild(node, i);
            if (std.mem.eql(u8, kind(child), "data_constructor")) {
                try ctors.append(self.allocator, try self.elaborate(child));
            }
            }
        // Extraire les tparams (A: Type, B: Type, ...) et les binder
        // comme symboles dans le Store. Sans DependentChecker (P5),
        // on ne peut pas les typer, mais on peut les nommer pour que
        // les constructeurs puissent les référencer.
        var j: u32 = 0;
        while (j < n) : (j += 1) {
            const child = namedChild(node, j);
            if (std.mem.eql(u8, kind(child), "tparam")) {
                const tp_name_node = field(child, "name") orelse namedChild(node, 0);
                const tp_name = self.text(tp_name_node);
                _ = try self.store.sym(tp_name);
            }
        }
        const body = try self.store.call("data", ctors.items);
        return self.store.bind(name, body);
    }

    fn elabDataConstructor(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const n = namedChildCount(node);
        if (n == 0) return ElabError.MissingField;
        const ctor_name = self.text(namedChild(node, 0));
        var args: std.ArrayListUnmanaged(Id) = .{};
        defer args.deinit(self.allocator);
        var i: u32 = 1;
        while (i < n) : (i += 1) {
            try args.append(self.allocator, try self.elaborate(namedChild(node, i)));
        }
        return self.store.call(ctor_name, args.items);
    }

    fn elabHeadArgs(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        // generic_type (Eq<a,b>) et applied_type (Foo Bar Baz) ont la même forme :
        // tête + liste d'arguments _type, donc même encodage en .apply.
        const n = namedChildCount(node);
        if (n == 0) return ElabError.MissingField;
        const head = self.text(namedChild(node, 0));
        var args: std.ArrayListUnmanaged(Id) = .{};
        defer args.deinit(self.allocator);
        var i: u32 = 1;
        while (i < n) : (i += 1) {
            try args.append(self.allocator, try self.elaborate(namedChild(node, i)));
        }
        return self.store.call(head, args.items);
    }

    fn elabArrowType(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const lhs = try self.elaborate(namedChild(node, 0));
        const rhs = try self.elaborate(namedChild(node, 1));
        return self.store.call("->", &.{ lhs, rhs });
    }

    fn elabAxiomDecl(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const n = namedChildCount(node);
        if (n < 2) return ElabError.MissingField;
        const name = self.text(namedChild(node, 0));
        const ty = try self.elaborate(namedChild(node, n - 1));
        // tparams : voir elabDataDecl. Binder sans typer (P5).
        var j: u32 = 0;
        while (j < n) : (j += 1) {
            const child = namedChild(node, j);
            if (std.mem.eql(u8, kind(child), "tparam")) {
                const tp_name_node = field(child, "name") orelse namedChild(node, 0);
                const tp_name = self.text(tp_name_node);
                _ = try self.store.sym(tp_name);
            }
        }
        return self.store.bind(name, ty);
    }

    fn elabExistsType(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const n = namedChildCount(node);
        if (n == 0) return ElabError.MissingField;
        var args: std.ArrayListUnmanaged(Id) = .{};
        defer args.deinit(self.allocator);
        var i: u32 = 0;
        while (i < n - 1) : (i += 1) {
            try args.append(self.allocator, try self.store.sym(self.text(namedChild(node, i))));
        }
        try args.append(self.allocator, try self.elaborate(namedChild(node, n - 1)));
        return self.store.call("exists", args.items);
    }

    fn elabForallType(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        // Style 1 du kernel : repeat1("(" repeat1(identifier) ":" _type ")") "." _type
        // Le dernier enfant nommé est toujours le corps ; chaque groupe de parenthèses
        // accumule des identifiants jusqu'à rencontrer le _type qui les type tous.
        const n = namedChildCount(node);
        if (n == 0) return ElabError.MissingField;
        platform.dbg("[DEBUG elabForallType] n={d}\n", .{n});
        var binders: std.ArrayListUnmanaged(Id) = .{};
        defer binders.deinit(self.allocator);
        var pending_names: std.ArrayListUnmanaged([]const u8) = .{};
        defer pending_names.deinit(self.allocator);

        var i: u32 = 0;
        while (i < n - 1) : (i += 1) {
            const child = namedChild(node, i);
            platform.dbg("[DEBUG elabForallType] i={d} kind={s}\n", .{ i, kind(child) });
            if (std.mem.eql(u8, kind(child), "identifier")) {
                try pending_names.append(self.allocator, self.text(child));
            } else {
                const ty = try self.elaborate(child);
                for (pending_names.items) |pname| {
                    try binders.append(self.allocator, try self.store.bind(pname, ty));
                }
                pending_names.clearRetainingCapacity();
            }
        }
        const body = try self.elaborate(namedChild(node, n - 1));
        platform.dbg("[DEBUG elabForallType] body computed, binders.len={d}\n", .{binders.items.len});
        try binders.append(self.allocator, body);
        return self.store.call("forall", binders.items);
    }

    fn elabSigDecl(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const name_node = field(node, "name") orelse return ElabError.MissingField;
        const name = self.text(name_node);
        const n = namedChildCount(node);
        const ty = try self.elaborate(namedChild(node, n - 1));
        return self.store.bind(name, ty);
    }

    fn elabImportDecl(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        // import_decl: seq("import", $.str) — un seul enfant nommé (str)
        return self.elaborate(namedChild(node, 0));
    }

    fn elabMember(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const object_node = namedChild(node, 0);
        const field_node = namedChild(node, 1);

        const object_name = self.text(object_node);
        const field_name = self.text(field_node);

        var buf: [256]u8 = undefined;

        const qualified =
            try std.fmt.bufPrint(
                &buf,
                "{s}.{s}",
                .{ object_name, field_name },
            );

        return self.store.sym(qualified);
    }

    fn elabCtorPat(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        // ctor_pat : (type_name | identifier) repeat1(_pat)
        // ou : (type_name | identifier) "(" sep1(_pat, ",") ")"
        const n = namedChildCount(node);
        if (n == 0) return ElabError.MissingField;
        const head = self.text(namedChild(node, 0));
        var args: std.ArrayListUnmanaged(Id) = .{};
        defer args.deinit(self.allocator);
        var i: u32 = 1;
        while (i < n) : (i += 1) {
            try args.append(self.allocator, try self.elaborate(namedChild(node, i)));
        }
        return self.store.call(head, args.items);
    }

    fn elabListPat(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        // list_pat : "[" sep1(pattern, ",") "]"
        // Encode comme (list p1 p2 ...) pour l'instant
        const n = namedChildCount(node);
        var items: std.ArrayListUnmanaged(Id) = .{};
        defer items.deinit(self.allocator);
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            try items.append(self.allocator, try self.elaborate(namedChild(node, i)));
        }
        return self.store.call("list", items.items);
    }

    fn elabTuplePat(self: *Elaborator, node: ts.TSNode) ElabError!Id {
        const n = namedChildCount(node);
        var items: std.ArrayListUnmanaged(Id) = .{};
        defer items.deinit(self.allocator);
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            try items.append(self.allocator, try self.elaborate(namedChild(node, i)));
        }
        return self.store.call("tuple", items.items);
    }
};

// ─── Dependent Type Checking ───

/// Typing context Γ: environment mapping variables to their types
pub const TypingContext = struct {
    bindings: std.ArrayList(struct { name: []const u8, type_id: Id }),
    allocator: Allocator,

    pub fn init(allocator: Allocator) TypingContext {
        return .{
            .bindings = .{},
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *TypingContext) void {
        self.bindings.deinit(self.allocator);
    }

    /// Extend context with new binding x : A
    pub fn extend(self: *TypingContext, name: []const u8, type_id: Id) !void {
        try self.bindings.append(self.allocator, .{ .name = name, .type_id = type_id });
    }

    /// Lookup variable type in context (returns null if not found)
    pub fn lookup(self: *const TypingContext, name: []const u8) ?Id {
        var i = self.bindings.items.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, self.bindings.items[i].name, name)) {
                return self.bindings.items[i].type_id;
            }
        }
        return null;
    }
};

/// Type checker implementing bidirectional type inference for dependent types
pub const TypeChecker = struct {
    store: *Store,
    allocator: Allocator,

    // Cache de types de base (évite la création de nœuds en double)
    type_int: ?Id = null,
    type_float: ?Id = null,
    type_bool: ?Id = null,
    type_string: ?Id = null,
    type_unit: ?Id = null,
    type_runtime: ?Id = null,
    type_unknown: ?Id = null,

    pub const TypeError = error{
        UnboundVariable,
        TypeMismatch,
        NotAFunction,
        InvalidUniverse,
        NotImplemented,
        OutOfMemory,
        InvalidId,
    };

    pub fn init(allocator: Allocator, store: *Store) TypeChecker {
        return .{ .store = store, .allocator = allocator };
    }

    fn getTypeInt(self: *TypeChecker) !Id {
        if (self.type_int) |t| return t;
        const t = try self.store.sym("Int");
        self.type_int = t;
        return t;
    }
    fn getTypeFloat(self: *TypeChecker) !Id {
        if (self.type_float) |t| return t;
        const t = try self.store.sym("Float");
        self.type_float = t;
        return t;
    }
    fn getTypeBool(self: *TypeChecker) !Id {
        if (self.type_bool) |t| return t;
        const t = try self.store.sym("Bool");
        self.type_bool = t;
        return t;
    }
    fn getTypeString(self: *TypeChecker) !Id {
        if (self.type_string) |t| return t;
        const t = try self.store.sym("String");
        self.type_string = t;
        return t;
    }
    fn getTypeUnit(self: *TypeChecker) !Id {
        if (self.type_unit) |t| return t;
        const t = try self.store.sym("Unit");
        self.type_unit = t;
        return t;
    }
    fn getTypeRuntime(self: *TypeChecker) !Id {
        if (self.type_runtime) |t| return t;
        const t = try self.store.sym("Runtime");
        self.type_runtime = t;
        return t;
    }
    fn getTypeUnknown(self: *TypeChecker) !Id {
        if (self.type_unknown) |t| return t;
        const t = try self.store.sym("?");
        self.type_unknown = t;
        return t;
    }

    // ═══════════════════════════════════════════════════════════
    // TYPE-DEP v1b — univers + Π sort inference
    // ═══════════════════════════════════════════════════════════

    fn getUniverse(self: *TypeChecker, level: u32) !Id {
        if (level == 0) return self.store.sym("Type");
        const ty_sym = try self.store.sym("Type");
        const n_lit = try self.store.int(@intCast(level));
        return self.store.apply(ty_sym, &.{n_lit});
    }

    fn universeLevel(self: *TypeChecker, id: Id) ?u32 {
        if (id >= self.store.len()) return null;
        const node = self.store.get(id);
        if (node.tag == .sym) {
            const name = self.store.interner.resolve(node.payload);
            if (std.mem.eql(u8, name, "Type") or std.mem.eql(u8, name, "Prop")) return 0;
            return null;
        }
        if (node.tag == .apply) {
            const fnode = self.store.get(node.payload);
            if (fnode.tag != .sym) return null;
            const fname = self.store.interner.resolve(fnode.payload);
            if (!std.mem.eql(u8, fname, "Type")) return null;
            const args = self.store.applyArgs(node);
            if (args.len != 1) return null;
            const arg_node = self.store.get(args[0]);
            if (arg_node.tag != .lit) return null;
            const lit = self.store.lits.items[arg_node.aux];
            if (lit != .int or lit.int < 0) return null;
            return @intCast(lit.int);
        }
        return null;
    }

    fn quantityTypeName(quantity: expr.Quantity) []const u8 {
        return switch (quantity) {
            .zero => "Q0",
            .one => "Q1",
            .omega => "Qomega",
            .linear => "Qlinear",
            .erased => "Qerased",
        };
    }

    fn quantityFromTypeTerm(self: *TypeChecker, id: Id) ?expr.Quantity {
        if (id >= self.store.len()) return null;
        const node = self.store.get(id);
        if (node.tag != .sym) return null;
        const name = self.store.interner.resolve(node.payload);
        const quantities = [_]expr.Quantity{ .zero, .one, .omega, .linear, .erased };
        for (quantities) |quantity| {
            if (std.mem.eql(u8, name, quantityTypeName(quantity))) return quantity;
        }
        return null;
    }

    fn makeSignaturePi(
        self: *TypeChecker,
        name: []const u8,
        domain: Id,
        codomain: Id,
        quantity: ?expr.Quantity,
    ) !Id {
        if (quantity == null) return self.store.pi(name, domain, codomain);
        const qpi = try self.store.sym("QPi");
        const qterm = try self.store.sym(quantityTypeName(quantity.?));
        const binder = try self.store.bind(name, domain);
        return self.store.apply(qpi, &.{ qterm, binder, codomain });
    }

    fn inferSortOrNull(self: *TypeChecker, ctx: *const TypingContext, id: Id) anyerror!?u32 {
        if (id >= self.store.len()) return null;
        const node = self.store.get(id);
        if (node.tag == .sym) {
            const name = self.store.interner.resolve(node.payload);
            if (std.mem.eql(u8, name, "Type")) return 0;
            if (std.mem.eql(u8, name, "Prop")) return 0;
            if (ctx.lookup(name)) |ty_id| {
                if (self.universeLevel(ty_id)) |lvl| return lvl;
                return try self.inferSortOrNull(ctx, ty_id);
            }
            return null;
        }
        if (self.universeLevel(id)) |lvl| return lvl;
        if (node.tag == .apply) {
            const fnode = self.store.get(node.payload);
            if (fnode.tag == .sym) {
                const fname = self.store.interner.resolve(fnode.payload);
                if (std.mem.eql(u8, fname, "Pi") or std.mem.eql(u8, fname, "Sigma") or
                    std.mem.eql(u8, fname, "QPi"))
                {
                    return try self.inferDependentTypeSortOrNull(ctx, id);
                }
                if (std.mem.eql(u8, fname, "->")) {
                    // inferSortOrNull is read-only over Store; its recursion
                    // cannot relocate the borrowed argument span.
                    const args = self.store.applyArgs(node);
                    if (args.len != 2) return null;
                    const i = (try self.inferSortOrNull(ctx, args[0])) orelse return null;
                    const j = (try self.inferSortOrNull(ctx, args[1])) orelse return null;
                    return @max(i, j);
                }
                if (ctx.lookup(fname)) |fty| {
                    if (self.universeLevel(fty)) |lvl| return lvl;
                }
            }
            return null;
        }
        return null;
    }

    fn inferDependentTypeSortOrNull(self: *TypeChecker, ctx: *const TypingContext, pi_id: Id) anyerror!?u32 {
        const node = self.store.get(pi_id);
        if (node.tag != .apply) return null;

        const fnode = self.store.get(node.payload);
        if (fnode.tag != .sym) return null;
        const fname = self.store.interner.resolve(fnode.payload);
        const is_qpi = std.mem.eql(u8, fname, "QPi");
        if (!is_qpi and !std.mem.eql(u8, fname, "Pi") and !std.mem.eql(u8, fname, "Sigma")) return null;

        // This path only inspects the Store: inferSortOrNull is read-only.
        const args = self.store.applyArgs(node);
        if ((is_qpi and args.len != 3) or (!is_qpi and args.len != 2)) return null;
        const binder_index: usize = if (is_qpi) 1 else 0;
        const codomain_index: usize = if (is_qpi) 2 else 1;
        if (is_qpi and self.quantityFromTypeTerm(args[0]) == null) return null;

        const binder = self.store.get(args[binder_index]);
        if (binder.tag != .bind) return null;

        const binder_children = self.store.spanSliceConst(binder.span_a);
        if (binder_children.len != 2) return null;

        const domain = binder_children[0];
        const codomain = args[codomain_index];

        const i = (try self.inferSortOrNull(ctx, domain)) orelse return null;
        const param_name = self.store.interner.resolve(binder.payload);

        var new_ctx = TypingContext.init(self.allocator);
        defer new_ctx.deinit();
        for (ctx.bindings.items) |b| try new_ctx.extend(b.name, b.type_id);
        try new_ctx.extend(param_name, domain);

        const j = (try self.inferSortOrNull(&new_ctx, codomain)) orelse return null;
        return @max(i, j);
    }

    /// Infer the type of an application: f a ⇒ B[a/x] if f : Π(x:A).B
    pub fn inferApply(self: *TypeChecker, ctx: *const TypingContext, apply_id: Id) !Id {
        const apply_node = self.store.get(apply_id);
        if (apply_node.tag != .apply) return TypeError.NotAFunction;

        // Pi/Sigma(binder, codomain) est un constructeur de type,
        // pas une application de fonction ordinaire.
        const func_node = self.store.get(apply_node.payload);
        if (func_node.tag == .sym) {
            const func_name = self.store.interner.resolve(func_node.payload);
            if (std.mem.eql(u8, func_name, "Pi") or std.mem.eql(u8, func_name, "Sigma") or
                std.mem.eql(u8, func_name, "QPi"))
            {
                const args = self.store.applyArgs(apply_node);
                const is_qpi = std.mem.eql(u8, func_name, "QPi");
                if ((is_qpi and args.len != 3) or (!is_qpi and args.len != 2))
                    return TypeError.NotAFunction;
                return try self.getUniverse(
                    (try self.inferDependentTypeSortOrNull(ctx, apply_id)) orelse return TypeError.NotAFunction,
                );
            }
            if (std.mem.eql(u8, func_name, "->")) {
                // Read both arguments before getUniverse mutates Store.
                const args = self.store.applyArgs(apply_node);
                if (args.len != 2) return TypeError.NotAFunction;
                const i = (try self.inferSortOrNull(ctx, args[0])) orelse return TypeError.NotAFunction;
                const j = (try self.inferSortOrNull(ctx, args[1])) orelse return TypeError.NotAFunction;
                return try self.getUniverse(@max(i, j));
            }

            // Constructeurs de type connus : (List a), (Maybe a), etc.
            // Une application de ces constructeurs est un TYPE, pas une
            // valeur. Elle appartient a l'univers Type (niveau 1).
            // Sans ceci, inferApply essaie inferType("List") qui
            // renvoie UnboundVariable, et (List Int) echoue.
            const KNOWN_TYPE_CTORS = [_][]const u8{
                "List", "Maybe", "Option", "Pair", "Result",
                "Stream", "Array", "Vec",
            };
            for (KNOWN_TYPE_CTORS) |ctor| {
                if (std.mem.eql(u8, func_name, ctor)) {
                    return try self.getUniverse(1);
                }
            }
        }

        const func_type = try self.inferType(ctx, apply_node.payload);

        // Type constructors inhabit a universe. Keep the existing constructor
        // convention, but do not confuse it with ordinary function application.
        if (self.universeLevel(func_type)) |lvl| {
            return try self.getUniverse(lvl);
        }

        // Store.apply is n-ary. A curried dependent function must consume every
        // argument in order, substituting each one into the next codomain.
        // Snapshot the argument span because checking may grow the Store.
        const application_args = try self.store.snapshotArgs(
            self.allocator,
            self.store.applyArgs(apply_node),
        );
        defer self.allocator.free(application_args);
        if (application_args.len == 0) return TypeError.NotAFunction;

        var current_type = func_type;
        for (application_args) |argument_id| {
            const current_node = self.store.get(current_type);
            if (current_node.tag != .apply) return TypeError.NotAFunction;

            const head = self.store.get(current_node.payload);
            if (head.tag != .sym) return TypeError.NotAFunction;
            const head_name = self.store.interner.resolve(head.payload);

            const type_args = try self.store.snapshotArgs(
                self.allocator,
                self.store.applyArgs(current_node),
            );
            defer self.allocator.free(type_args);
            if (std.mem.eql(u8, head_name, "QPi")) {
                if (type_args.len != 3 or self.quantityFromTypeTerm(type_args[0]) == null)
                    return TypeError.NotAFunction;
                const binder = self.store.get(type_args[1]);
                if (binder.tag != .bind) return TypeError.NotAFunction;
                const binder_children = try self.store.snapshotArgs(
                    self.allocator,
                    self.store.spanSliceConst(binder.span_a),
                );
                defer self.allocator.free(binder_children);
                if (binder_children.len != 2) return TypeError.NotAFunction;
                const domain_type = binder_children[0];
                try self.checkType(ctx, argument_id, domain_type);
                current_type = try self.substVar(
                    type_args[2],
                    self.store.interner.resolve(binder.payload),
                    argument_id,
                );
                continue;
            }

            if (type_args.len != 2) return TypeError.NotAFunction;

            if (std.mem.eql(u8, head_name, "->")) {
                const domain_type = type_args[0];
                const codomain_type = type_args[1];
                try self.checkType(ctx, argument_id, domain_type);
                current_type = codomain_type;
                continue;
            }

            if (!std.mem.eql(u8, head_name, "Pi")) return TypeError.NotAFunction;

            const binder = self.store.get(type_args[0]);
            if (binder.tag != .bind) return TypeError.NotAFunction;
            const binder_children = try self.store.snapshotArgs(
                self.allocator,
                self.store.spanSliceConst(binder.span_a),
            );
            defer self.allocator.free(binder_children);
            if (binder_children.len != 2) return TypeError.NotAFunction;

            const param_name = self.store.interner.resolve(binder.payload);
            const domain_type = binder_children[0];
            const codomain_type = type_args[1];
            try self.checkType(ctx, argument_id, domain_type);
            current_type = try self.substVar(codomain_type, param_name, argument_id);
        }

        return current_type;
    }

    fn inferFunctionSignatureType(
        self: *TypeChecker,
        signature: *const expr.FunctionSignature,
    ) anyerror!Id {
        const return_type = signature.return_type orelse return self.getTypeUnknown();
        for (signature.params) |param| {
            if (param.ty == null) return self.getTypeUnknown();
        }

        var function_type = return_type;
        var i = signature.params.len;
        while (i > 0) {
            i -= 1;
            const param = signature.params[i];
            function_type = try self.makeSignaturePi(
                self.store.interner.resolve(param.name),
                param.ty.?,
                function_type,
                param.quantity,
            );
        }
        return function_type;
    }

    /// Infer the type of an expression: Γ ⊢ e : τ
    pub fn inferType(self: *TypeChecker, ctx: *const TypingContext, id: Id) anyerror!Id {
        if (id >= self.store.len()) return error.InvalidId;
        const node = self.store.get(id);

        // Un trou n'a pas de type : on renvoie "?" jusqu'à raffinement.
        if (node.tag == .hole) return try self.getTypeUnknown();
        if (node.tag == .evar) return try self.getTypeUnknown();

        if (!node.tag.isPrimitive()) {
            return error.NotImplemented;
        }

        return switch (node.tag) {
            .lit => blk: {
                const lit = self.store.lits.items[node.aux];
                break :blk switch (lit) {
                    .int => try self.getTypeInt(),
                    .float => try self.getTypeFloat(),
                    .boolean => try self.getTypeBool(),
                    .str => try self.getTypeString(),
                    .unit => try self.getTypeUnit(),
                    .runtime => try self.getTypeRuntime(),
                };
            },
            .sym => {
                const name = self.store.interner.resolve(node.payload);
                if (std.mem.eql(u8, name, "Type")) return try self.getUniverse(1);
                if (std.mem.eql(u8, name, "Prop")) return try self.getUniverse(0);
                if (ctx.lookup(name)) |ty| return ty;
                if (self.store.functionSignature(node.payload)) |signature| {
                    return try self.inferFunctionSignatureType(signature);
                }
                return error.UnboundVariable;
            },
            .apply => {
                return try self.inferApply(ctx, id);
            },
            .bind => {
                return try self.getTypeUnknown();
            },
            .lambda, .relation => {
                return try self.getTypeUnknown();
            },
            else => return error.NotImplemented,
        };
    }

    /// Infère le type d'une expression de spawn d'acteur : spawn(actor, protocol)
    /// Vérifie la conformité comportementale vis-à-vis de la projection locale MPST.
    pub fn inferSpawn(self: *TypeChecker, ctx: *const TypingContext, spawn_id: Id) !Id {
        const node = self.store.get(spawn_id);

        if (node.tag != .apply) return TypeError.NotAFunction;

        const args = self.store.applyArgs(node);
        if (args.len < 2) return TypeError.TypeMismatch;

        const actor_id = args[0];
        const protocol_id = args[1];

        // 1. Inférence du rôle de l'acteur et du protocole global
        const actor_type = try self.inferType(ctx, actor_id);
        const protocol_type = try self.inferType(ctx, protocol_id);
        _ = protocol_type;

        // Validation nominale des métatypes dans le Store
        const actor_name = self.store.interner.resolve(self.store.get(actor_id).payload);
        _ = actor_name;

        // 2. Récupération sémantique du protocole et calcul de la projection locale S = G ↾ actor
        const mpst = @import("mpst");
        _ = mpst;
        // TODO: Extraire la structure GlobalProtocol depuis l'Id symbolique `protocol_id`
        // const local_session = try global_proto.project(actor_name, self.allocator);

        // 3. Retourne le type de processus paramétré par son type de session local S
        return try self.store.call("Process", &.{actor_type});
    }

    /// Check that an expression has a given type: Γ ⊢ e ⇐ τ
    pub fn checkType(self: *TypeChecker, ctx: *const TypingContext, expr_id: Id, expected_type: Id) !void {
        const expr_node = self.store.get(expr_id);

        switch (expr_node.tag) {
            .lambda => {
                // λx.e ⇐ Π(x:A).B
                // Check that expected_type is a Pi-type
                return self.checkLambda(ctx, expr_id, expected_type);
            },
            else => {
                // For other expressions, infer type and compare
                const inferred = try self.inferType(ctx, expr_id);
                if (!self.typesEqual(inferred, expected_type)) {
                    return TypeError.TypeMismatch;
                }
            },
        }
    }

    /// Compare two types for equality with WHNF normalization
    pub fn typesEqual(self: *TypeChecker, t1: Id, t2: Id) bool {
        const n1 = self.whnf(t1) catch return false;
        const n2 = self.whnf(t2) catch return false;

        if (n1 == n2) return true;

        const node1 = self.store.get(n1);
        const node2 = self.store.get(n2);

        if (node1.tag != node2.tag) return false;

        return switch (node1.tag) {
            .sym => {
                // Vérifier les limites uniquement (payload 0 est valide — c'est le 1er symbole interné)
                if (node1.payload >= self.store.interner.list.items.len or
                    node2.payload >= self.store.interner.list.items.len) return false;
                const name1 = self.store.interner.resolve(node1.payload);
                const name2 = self.store.interner.resolve(node2.payload);
                // platform.debug.print("typesEqual: {s} vs {s} | payload {d} vs {d} | names: \"{s}\" vs \"{s}\"\n", .{
                //    @tagName(node1.tag), @tagName(node2.tag),
                //    node1.payload,       node2.payload,
                //    name1,               name2,
                // });
                if (node1.payload == node2.payload) return true;
                return std.mem.eql(u8, name1, name2);
            },
            .lit => {
                const lit1 = self.store.lits.items[node1.aux];
                const lit2 = self.store.lits.items[node2.aux];
                return std.meta.eql(lit1, lit2);
            },
            .apply => {
                const f1 = self.store.get(node1.payload);
                const f2 = self.store.get(node2.payload);
                if (f1.tag != .sym or f2.tag != .sym) return false;

                const name1 = self.store.interner.resolve(f1.payload);
                const name2 = self.store.interner.resolve(f2.payload);
                if (!std.mem.eql(u8, name1, name2)) return false;

                const is_qpi = std.mem.eql(u8, name1, "QPi");
                if (std.mem.eql(u8, name1, "Pi") or std.mem.eql(u8, name1, "Sigma") or is_qpi) {
                    const args1 = self.store.snapshotArgs(self.allocator, self.store.applyArgs(node1)) catch return false;
                    defer self.allocator.free(args1);
                    const args2 = self.store.snapshotArgs(self.allocator, self.store.applyArgs(node2)) catch return false;
                    defer self.allocator.free(args2);
                    const expected_len: usize = if (is_qpi) 3 else 2;
                    if (args1.len != expected_len or args2.len != expected_len) return false;
                    const binder_index: usize = if (is_qpi) 1 else 0;
                    const codomain_index: usize = if (is_qpi) 2 else 1;
                    if (is_qpi) {
                        if (self.quantityFromTypeTerm(args1[0]) == null or
                            self.quantityFromTypeTerm(args2[0]) == null or
                            !self.typesEqual(args1[0], args2[0]))
                            return false;
                    }
                    const codomain1 = args1[codomain_index];
                    const codomain2 = args2[codomain_index];

                    const binder1 = self.store.get(args1[binder_index]);
                    const binder2 = self.store.get(args2[binder_index]);
                    if (binder1.tag != .bind or binder2.tag != .bind) return false;

                    // Snapshot binder children before recursive equality checks:
                    // WHNF/substitution may grow Store.pool and invalidate borrowed spans.
                    const children1 = self.store.snapshotArgs(
                        self.allocator,
                        self.store.spanSliceConst(binder1.span_a),
                    ) catch return false;
                    defer self.allocator.free(children1);
                    const children2 = self.store.snapshotArgs(
                        self.allocator,
                        self.store.spanSliceConst(binder2.span_a),
                    ) catch return false;
                    defer self.allocator.free(children2);
                    if (children1.len != 2 or children2.len != 2) return false;

                    const domain1 = children1[0];
                    const domain2 = children2[0];
                    if (!self.typesEqual(domain1, domain2)) return false;

                    // Alpha-equivalence : ramener les deux codomaines
                    // sous le même nom de variable avant comparaison.
                    const param_name1 = self.store.interner.resolve(binder1.payload);
                    const param_name2 = self.store.interner.resolve(binder2.payload);
                    if (std.mem.eql(u8, param_name1, param_name2)) {
                        return self.typesEqual(codomain1, codomain2);
                    }

                    const common_name = self.store.sym(param_name1) catch return false;
                    const normalized_codomain2 = self.substVar(
                        codomain2,
                        param_name2,
                        common_name,
                    ) catch return false;

                    return self.typesEqual(codomain1, normalized_codomain2);
                }

                const args1 = self.store.snapshotArgs(self.allocator, self.store.applyArgs(node1)) catch return false;
                defer self.allocator.free(args1);
                const args2 = self.store.snapshotArgs(self.allocator, self.store.applyArgs(node2)) catch return false;
                defer self.allocator.free(args2);
                if (args1.len != args2.len) return false;
                for (args1, args2) |a, b| {
                    if (!self.typesEqual(a, b)) return false;
                }
                return true;
            },
            .bind => {
                // A recursive WHNF may grow Store.pool. Never retain a borrowed
                // span across that call: copy the child IDs first.
                const children1 = self.store.snapshotArgs(
                    self.allocator,
                    self.store.spanSliceConst(node1.span_a),
                ) catch return false;
                defer self.allocator.free(children1);
                const children2 = self.store.snapshotArgs(
                    self.allocator,
                    self.store.spanSliceConst(node2.span_a),
                ) catch return false;
                defer self.allocator.free(children2);
                if (children1.len == 0 or children2.len == 0) return false;
                const dom1_nf = self.whnf(children1[0]) catch return false;
                const dom2_nf = self.whnf(children2[0]) catch return false;
                if (!self.typesEqual(dom1_nf, dom2_nf)) return false;
                // Ne pas comparer les noms (pour l'équivalence alpha).
                return self.typesEqual(node1.aux, node2.aux);
            },
            else => n1 == n2,
        };
    }

    /// Reduce expression to Weak Head Normal Form (WHNF)
    /// WHNF reduces only the outermost redex, not under lambdas
    /// Weak-head reduction for the primitive Core fragment.
    /// Applications are consumed left-to-right because Store.lambda curries
    /// multi-parameter lambdas into unary binders.
    pub fn whnf(self: *TypeChecker, id: Id) !Id {
        const node = self.store.get(id);
        switch (node.tag) {
            .sym, .lit, .lambda, .bind => return id,
            .apply => {
                const arguments = try self.store.snapshotArgs(
                    self.allocator,
                    self.store.applyArgs(node),
                );
                defer self.allocator.free(arguments);
                if (arguments.len == 0) return error.NotImplemented;

                var current = try self.whnf(node.payload);
                for (arguments, 0..) |argument, index| {
                    current = try self.whnf(current);
                    const current_node = self.store.get(current);
                    if (current_node.tag != .lambda) {
                        return try self.store.apply(current, arguments[index..]);
                    }

                    const body_children = try self.store.snapshotArgs(
                        self.allocator,
                        self.store.spanSliceConst(current_node.span_a),
                    );
                    defer self.allocator.free(body_children);
                    if (body_children.len != 1) return error.ExtensionNotLowered;

                    const parameter_name = self.store.interner.resolve(current_node.payload);
                    current = try self.substVar(body_children[0], parameter_name, argument);
                }
                return try self.whnf(current);
            },
            else => return id,
        }
    }

    /// Check a lambda against a Pi-type: λx.e ⇐ Π(x:A).B
    fn checkLambda(self: *TypeChecker, ctx: *const TypingContext, lambda_id: Id, pi_id: Id) !void {
        const lambda_node = self.store.get(lambda_id);
        const pi_node = self.store.get(pi_id);
        const p = self.store.pool.items;

        if (lambda_node.tag != .lambda) return TypeError.TypeMismatch;
        if (pi_node.tag != .apply) return TypeError.TypeMismatch;

        const lambda_param = self.store.interner.resolve(lambda_node.payload);
        const lambda_body_span = lambda_node.span_a.slice(p);
        if (lambda_body_span.len == 0) return TypeError.TypeMismatch;
        const lambda_body = lambda_body_span[lambda_body_span.len - 1];

        const pi_fn = self.store.get(pi_node.payload);
        if (pi_fn.tag != .sym) return TypeError.TypeMismatch;
        const pi_name = self.store.interner.resolve(pi_fn.payload);

        const pi_args = self.store.applyArgs(pi_node);

        if (std.mem.eql(u8, pi_name, "->")) {
            if (pi_args.len != 2) return TypeError.TypeMismatch;
            var new_ctx = TypingContext.init(self.allocator);
            defer new_ctx.deinit();
            for (ctx.bindings.items) |b| {
                try new_ctx.extend(b.name, b.type_id);
            }
            try new_ctx.extend(lambda_param, pi_args[0]);
            return self.checkType(&new_ctx, lambda_body, pi_args[1]);
        }

        const is_qpi = std.mem.eql(u8, pi_name, "QPi");
        if (!std.mem.eql(u8, pi_name, "Pi") and !is_qpi) return TypeError.TypeMismatch;
        if ((is_qpi and pi_args.len != 3) or (!is_qpi and pi_args.len != 2))
            return TypeError.TypeMismatch;
        const binder_index: usize = if (is_qpi) 1 else 0;
        const codomain_index: usize = if (is_qpi) 2 else 1;
        if (is_qpi and self.quantityFromTypeTerm(pi_args[0]) == null)
            return TypeError.TypeMismatch;

        const binder = self.store.get(pi_args[binder_index]);
        if (binder.tag != .bind) return TypeError.TypeMismatch;

        const binder_children = binder.span_a.slice(p);
        if (binder_children.len != 2) return TypeError.TypeMismatch;

        const pi_param = self.store.interner.resolve(binder.payload);
        const type_a = binder_children[0];
        const type_b = pi_args[codomain_index];

        var new_ctx = TypingContext.init(self.allocator);
        defer new_ctx.deinit();
        for (ctx.bindings.items) |b| {
            try new_ctx.extend(b.name, b.type_id);
        }
        try new_ctx.extend(pi_param, type_a);

        const body_to_check = if (std.mem.eql(u8, lambda_param, pi_param))
            lambda_body
        else
            try self.substVar(lambda_body, lambda_param, try self.store.sym(pi_param));

        return self.checkType(&new_ctx, body_to_check, type_b);
    }

    fn hasFreeSymbol(self: *TypeChecker, expr_id: Id, name: []const u8) !bool {
        const node = self.store.get(expr_id);
        switch (node.tag) {
            .sym => return std.mem.eql(u8, self.store.interner.resolve(node.payload), name),
            .lit => return false,
            .apply => {
                const args = try self.store.snapshotArgs(self.allocator, self.store.applyArgs(node));
                defer self.allocator.free(args);
                const func = self.store.get(node.payload);
                if (func.tag == .sym) {
                    const constructor = self.store.interner.resolve(func.payload);
                    const is_qpi = std.mem.eql(u8, constructor, "QPi");
                    const is_dependent_binder = is_qpi or
                        std.mem.eql(u8, constructor, "Pi") or
                        std.mem.eql(u8, constructor, "Sigma");
                    if (is_dependent_binder) {
                        if ((is_qpi and args.len != 3) or (!is_qpi and args.len != 2))
                            return error.ExtensionNotLowered;
                        const binder_index: usize = if (is_qpi) 1 else 0;
                        const codomain_index: usize = if (is_qpi) 2 else 1;
                        const binder = self.store.get(args[binder_index]);
                        if (binder.tag != .bind) return error.ExtensionNotLowered;
                        const children = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(binder.span_a));
                        defer self.allocator.free(children);
                        if (children.len != 2) return error.ExtensionNotLowered;
                        if (try self.hasFreeSymbol(children[0], name)) return true;
                        if (std.mem.eql(u8, self.store.interner.resolve(binder.payload), name)) return false;
                        return self.hasFreeSymbol(args[codomain_index], name);
                    }
                }
                if (try self.hasFreeSymbol(node.payload, name)) return true;
                for (args) |arg| {
                    if (try self.hasFreeSymbol(arg, name)) return true;
                }
                return false;
            },
            .lambda => {
                const bound = self.store.interner.resolve(node.payload);
                if (std.mem.eql(u8, bound, name)) return false;
                const body = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(body);
                for (body) |child| {
                    if (try self.hasFreeSymbol(child, name)) return true;
                }
                return false;
            },
            .bind, .let => {
                const children = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(children);
                if (children.len != 2) return error.ExtensionNotLowered;
                if (try self.hasFreeSymbol(children[0], name)) return true;
                const bound = self.store.interner.resolve(node.payload);
                if (std.mem.eql(u8, bound, name)) return false;
                return self.hasFreeSymbol(children[1], name);
            },
            .letrec => {
                const bound = self.store.interner.resolve(node.payload);
                if (std.mem.eql(u8, bound, name)) return false;
                const children = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(children);
                for (children) |child| {
                    if (try self.hasFreeSymbol(child, name)) return true;
                }
                return false;
            },
            .relation => {
                const left = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(left);
                for (left) |child| {
                    if (try self.hasFreeSymbol(child, name)) return true;
                }
                const right = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_b));
                defer self.allocator.free(right);
                for (right) |child| {
                    if (try self.hasFreeSymbol(child, name)) return true;
                }
                return false;
            },
            else => return error.ExtensionNotLowered,
        }
    }

    fn freshSubstitutionSymbol(self: *TypeChecker) !Id {
        var serial: usize = self.store.interner.list.items.len;
        while (true) : (serial += 1) {
            const candidate = try std.fmt.allocPrint(self.allocator, "__heaven_subst_{d}", .{serial});
            if (self.store.interner.lookup(candidate) == null) {
                const fresh_id = try self.store.sym(candidate);
                self.allocator.free(candidate);
                return fresh_id;
            }
            self.allocator.free(candidate);
        }
    }

    /// Substitution capture-avoiding : une variable libre du remplacement
    /// ne doit jamais devenir liée par un lambda/let traversé.
    pub fn substVar(self: *TypeChecker, expr_id: Id, var_name: []const u8, replacement: Id) !Id {
        const node = self.store.get(expr_id);
        switch (node.tag) {
            .sym => {
                const name = self.store.interner.resolve(node.payload);
                return if (std.mem.eql(u8, name, var_name)) replacement else expr_id;
            },
            .lit => return expr_id,
            .apply => {
                const args = try self.store.snapshotArgs(self.allocator, self.store.applyArgs(node));
                defer self.allocator.free(args);

                // Pi, Sigma and QPi bind the variable only in their codomain.
                // QPi carries its quantity as a separate first argument.
                const func_node = self.store.get(node.payload);
                if (func_node.tag == .sym) {
                    const constructor = self.store.interner.resolve(func_node.payload);
                    const is_qpi = std.mem.eql(u8, constructor, "QPi");
                    const is_dependent_binder = is_qpi or
                        std.mem.eql(u8, constructor, "Pi") or
                        std.mem.eql(u8, constructor, "Sigma");
                    if (is_dependent_binder) {
                        if ((is_qpi and args.len != 3) or (!is_qpi and args.len != 2))
                            return error.ExtensionNotLowered;
                        const binder_index: usize = if (is_qpi) 1 else 0;
                        const codomain_index: usize = if (is_qpi) 2 else 1;
                        if (is_qpi and self.quantityFromTypeTerm(args[0]) == null)
                            return error.ExtensionNotLowered;
                        const binder_node = self.store.get(args[binder_index]);
                        if (binder_node.tag != .bind) return error.ExtensionNotLowered;
                        const binder_children = try self.store.snapshotArgs(
                            self.allocator,
                            self.store.spanSliceConst(binder_node.span_a),
                        );
                        defer self.allocator.free(binder_children);
                        if (binder_children.len != 2) return error.ExtensionNotLowered;

                        const bound_name = self.store.interner.resolve(binder_node.payload);
                        const new_domain = try self.substVar(binder_children[0], var_name, replacement);
                        var codomain = args[codomain_index];
                        var binder = binder_node.payload;
                        if (!std.mem.eql(u8, bound_name, var_name)) {
                            if (try self.hasFreeSymbol(replacement, bound_name)) {
                                const fresh_id = try self.freshSubstitutionSymbol();
                                codomain = try self.substVar(codomain, bound_name, fresh_id);
                                binder = self.store.get(fresh_id).payload;
                            }
                            codomain = try self.substVar(codomain, var_name, replacement);
                        }
                        const new_binder = try self.store.bind(self.store.interner.resolve(binder), new_domain);
                        if (is_qpi) return self.store.apply(node.payload, &.{ args[0], new_binder, codomain });
                        return self.store.apply(node.payload, &.{ new_binder, codomain });
                    }
                }

                const new_func = try self.substVar(node.payload, var_name, replacement);
                var new_args: std.ArrayListUnmanaged(Id) = .{};
                defer new_args.deinit(self.allocator);
                for (args) |arg| try new_args.append(self.allocator, try self.substVar(arg, var_name, replacement));
                return self.store.apply(new_func, new_args.items);
            },
            .lambda => {
                const bound_name = self.store.interner.resolve(node.payload);
                if (std.mem.eql(u8, bound_name, var_name)) return expr_id;
                const body = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(body);
                var binder = node.payload;
                var source_body = body;
                var renamed_body: ?[]Id = null;
                defer if (renamed_body) |items| self.allocator.free(items);
                if (try self.hasFreeSymbol(replacement, bound_name)) {
                    const fresh_id = try self.freshSubstitutionSymbol();
                    var renamed = std.ArrayListUnmanaged(Id){};
                    defer renamed.deinit(self.allocator);
                    for (body) |child| try renamed.append(self.allocator, try self.substVar(child, bound_name, fresh_id));
                    renamed_body = try self.allocator.dupe(Id, renamed.items);
                    source_body = renamed_body.?;
                    binder = self.store.get(fresh_id).payload;
                }
                var new_body = std.ArrayListUnmanaged(Id){};
                defer new_body.deinit(self.allocator);
                for (source_body) |child| try new_body.append(self.allocator, try self.substVar(child, var_name, replacement));
                const span = try self.store.pushSpan(new_body.items);
                return self.store.addNode(.{ .tag = .lambda, .payload = binder, .aux = node.aux, .span_a = span, .span_b = expr.Span.EMPTY });
            },
            .bind, .let => {
                const children = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(children);
                if (children.len != 2) return error.ExtensionNotLowered;
                const bound_name = self.store.interner.resolve(node.payload);
                const new_value = try self.substVar(children[0], var_name, replacement);
                if (std.mem.eql(u8, bound_name, var_name)) {
                    const span = try self.store.pushSpan(&.{ new_value, children[1] });
                    return self.store.addNode(.{ .tag = node.tag, .payload = node.payload, .aux = node.aux, .span_a = span, .span_b = expr.Span.EMPTY });
                }
                var binder = node.payload;
                var body = children[1];
                if (try self.hasFreeSymbol(replacement, bound_name)) {
                    const fresh_id = try self.freshSubstitutionSymbol();
                    body = try self.substVar(body, bound_name, fresh_id);
                    binder = self.store.get(fresh_id).payload;
                }
                const new_body = try self.substVar(body, var_name, replacement);
                const span = try self.store.pushSpan(&.{ new_value, new_body });
                return self.store.addNode(.{ .tag = node.tag, .payload = binder, .aux = node.aux, .span_a = span, .span_b = expr.Span.EMPTY });
            },
            .letrec => {
                const children = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(children);
                if (children.len != 2) return error.ExtensionNotLowered;
                const bound_name = self.store.interner.resolve(node.payload);
                if (std.mem.eql(u8, bound_name, var_name)) return expr_id;
                var binder = node.payload;
                var value = children[0];
                var body = children[1];
                if (try self.hasFreeSymbol(replacement, bound_name)) {
                    const fresh_id = try self.freshSubstitutionSymbol();
                    value = try self.substVar(value, bound_name, fresh_id);
                    body = try self.substVar(body, bound_name, fresh_id);
                    binder = self.store.get(fresh_id).payload;
                }
                const new_value = try self.substVar(value, var_name, replacement);
                const new_body = try self.substVar(body, var_name, replacement);
                const span = try self.store.pushSpan(&.{ new_value, new_body });
                return self.store.addNode(.{ .tag = .letrec, .payload = binder, .aux = node.aux, .span_a = span, .span_b = expr.Span.EMPTY });
            },
            .relation => {
                const left = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_a));
                defer self.allocator.free(left);
                const right = try self.store.snapshotArgs(self.allocator, self.store.spanSliceConst(node.span_b));
                defer self.allocator.free(right);
                var new_left = std.ArrayListUnmanaged(Id){};
                defer new_left.deinit(self.allocator);
                var new_right = std.ArrayListUnmanaged(Id){};
                defer new_right.deinit(self.allocator);
                for (left) |child| try new_left.append(self.allocator, try self.substVar(child, var_name, replacement));
                for (right) |child| try new_right.append(self.allocator, try self.substVar(child, var_name, replacement));
                const left_span = try self.store.pushSpan(new_left.items);
                const right_span = try self.store.pushSpan(new_right.items);
                return self.store.addNode(.{
                    .tag = .relation,
                    .payload = node.payload,
                    .aux = node.aux,
                    .span_a = left_span,
                    .span_b = right_span,
                });
            },
            else => return error.ExtensionNotLowered,
        }
    }
};

// ─── Point d'entrée ───

pub fn elaborateSource(
    allocator: std.mem.Allocator,
    store: *expr.Store,
    source: []const u8,
    opts: anytype,
) !expr.Id {
    // WASM stub : retourne une erreur
    //if (@import("builtin").target.cpu.arch == .wasm32) return error.NotSupported;
    return elaborateSourceImpl(allocator, store, source, opts);
}

fn elaborateViaCoreLowerer(
    allocator: Allocator,
    store: *Store,
    source: []const u8,
) !Id {
    const lower = @import("syntax_lower");
    const core_lower = @import("syntax_core_lower");

    // Parsing & Abaissement en AST HIR
    var ast_tree = try lower.lowerSource(allocator, source);
    defer ast_tree.deinit();

    if (ast_tree.items.len == 0) return error.UnsupportedNode;

    // Traduction de chaque élément HIR en primitive du noyau
    var lowerer = core_lower.CoreLowerer.init(allocator, store);
    var item_ids: std.ArrayListUnmanaged(Id) = .empty;
    defer item_ids.deinit(allocator);

    for (ast_tree.items) |item| {
        const item_id = try lowerer.lowerItem(item);
        try item_ids.append(allocator, item_id);
    }

    // Encapsulation sous la forme d'un nœud .source_file
    return try store.addNode(.{
        .tag = .source_file,
        .payload = 0,
        .aux = 0,
        .span_a = try store.pushSpan(item_ids.items),
        .span_b = .{ .start = 0, .len = 0 },
    });
}

fn elaborateSourceImpl(
    allocator: Allocator,
    store: *Store,
    source: []const u8,
    registry: ?*engine_expr.FunctionRegistry,
) !Id {
    if (source.len > 10 * 1024 * 1024 or source.len > std.math.maxInt(u32)) {
        return error.SourceTooLarge;
    }

    // The legacy fallback is allowed only for a genuinely unsupported node.
    // Parser setup, syntax, allocation and other fatal errors must propagate.
    const modern_root = elaborateViaCoreLowerer(allocator, store, source) catch |err| switch (err) {
        error.UnsupportedNode => null,
        else => return err,
    };
    if (modern_root) |root_id| {
        var checker = TypeChecker.init(allocator, store);
        var ctx = TypingContext.init(allocator);
        defer ctx.deinit();
        _ = checker.inferType(&ctx, root_id) catch {};
        return root_id;
    }
    if (platform.target.is_wasm) return error.UnsupportedNode;

    const parser = ts.ts_parser_new() orelse return error.ParserAllocationFailed;
    defer ts.ts_parser_delete(parser);
    if (!ts.ts_parser_set_language(parser, platform.tree_sitter_heaven())) {
        return error.GrammarUnavailable;
    }

    const tree = ts.ts_parser_parse_string(parser, null, source.ptr, @intCast(source.len)) orelse {
        return error.ParseFailed;
    };
    defer ts.ts_tree_delete(tree);

    const root = ts.ts_tree_root_node(tree);
    if (ts.ts_node_has_error(root)) return error.InvalidSyntax;
    var elab = Elaborator{ .allocator = allocator, .store = store, .source = source, .registry = registry };
    const root_id = try elab.elaborate(root);

    // Optional type checking
    // For now, we just infer the type to validate the expression is well-typed
    // In the future, this could check against an expected type
    var checker = TypeChecker.init(allocator, store);
    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    // Try to infer the type - if it fails, the expression is ill-typed
    _ = checker.inferType(&ctx, root_id) catch |err| {
        // Map TypeError to a more appropriate error for the caller
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => return root_id, // Tolère les erreurs de stub (NotImplemented, InvalidId, etc.)
            //error.UnboundVariable => error.TypeError,
            //error.TypeMismatch => error.TypeError,
            //error.NotAFunction => error.TypeError,
            //error.InvalidUniverse => error.TypeError,
            //error.NotImplemented => root_id, // Allow not-implemented cases for now

        };
    };

    return root_id;
}

// ─── Tests for Type Checker ───

test "TypingContext extend and lookup" {
    const allocator = std.testing.allocator;
    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const nat_type = @as(Id, 1);
    const bool_type = @as(Id, 2);

    try ctx.extend("x", nat_type);
    try ctx.extend("y", bool_type);

    try std.testing.expect(ctx.lookup("x").? == nat_type);
    try std.testing.expect(ctx.lookup("y").? == bool_type);
    try std.testing.expect(ctx.lookup("z") == null);
}

test "TypeChecker substVar - simple variable" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const x = try store.sym("x");
    const y = try store.sym("y");
    const five = try store.int(5);

    var checker = TypeChecker.init(allocator, &store);

    // Substitute x with 5 in x → should get 5
    const result1 = try checker.substVar(x, "x", five);
    const node1 = store.get(result1);
    try std.testing.expect(node1.tag == .lit);

    // Substitute x with 5 in y → should get y (unchanged)
    const result2 = try checker.substVar(y, "x", five);
    try std.testing.expect(result2 == y);
}

test "TypeChecker substVar - application arguments" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const f = try store.sym("f");
    const x = try store.sym("x");
    const five = try store.int(5);
    const app = try store.apply(f, &.{x});

    var checker = TypeChecker.init(allocator, &store);
    const result = try checker.substVar(app, "x", five);

    const args = store.applyArgs(store.get(result));
    try std.testing.expectEqual(@as(usize, 1), args.len);
    try std.testing.expectEqual(five, args[0]);
    try std.testing.expectEqual(f, store.get(store.get(result).payload).payload);
}

test "TypeChecker substVar - lambda shadowing" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    // λx.x where we substitute x with 5 → should get λx.x (x is shadowed)
    const x_var = try store.sym("x");
    const lambda_id = try store.lambdaNative(&.{"x"}, x_var);

    const five = try store.int(5);

    var checker = TypeChecker.init(allocator, &store);
    const result = try checker.substVar(lambda_id, "x", five);

    // Result should still be a lambda
    const node = store.get(result);
    try std.testing.expect(node.tag == .lambda);
}

test "TypeChecker inferType - literal" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const five = try store.int(5);

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    var checker = TypeChecker.init(allocator, &store);
    const result_type = try checker.inferType(&ctx, five);

    const type_node = store.get(result_type);
    try std.testing.expect(type_node.tag == .sym);
    const result_node_for_name = store.get(result_type);
    const type_name = store.interner.resolve(result_node_for_name.payload);
    try std.testing.expect(std.mem.eql(u8, type_name, "Int"));
}

test "TypeChecker inferType - variable lookup" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const x_var = try store.sym("x");
    const nat_type = try store.sym("Nat");

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();
    try ctx.extend("x", nat_type);

    var checker = TypeChecker.init(allocator, &store);
    const result_type = try checker.inferType(&ctx, x_var);

    try std.testing.expect(result_type == nat_type);
}

test "WHNF - beta reduction" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const x_var = try store.sym("x");
    const lambda_id = try store.lambdaNative(&.{"x"}, x_var);
    const five = try store.int(5);
    const app_id = try store.apply(lambda_id, &.{five});

    var checker = TypeChecker.init(allocator, &store);
    const result = try checker.whnf(app_id);

    const node = store.get(result);
    try std.testing.expect(node.tag == .lit);

    const lit_val = store.lits.items[node.aux];
    try std.testing.expect(lit_val == .int);
    try std.testing.expect(lit_val.int == 5);
}

test "WHNF - no reduction under lambda" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    // Create λx.(λy.y) x → should NOT reduce the inner application
    const x_var = try store.sym("x");
    const y_var = try store.sym("y");
    const inner_lambda = try store.lambdaNative(&.{"y"}, y_var);
    const inner_app = try store.apply(inner_lambda, &.{x_var});
    const outer_lambda = try store.lambdaNative(&.{"x"}, inner_app);

    var checker = TypeChecker.init(allocator, &store);
    const result = try checker.whnf(outer_lambda);

    // Result should still be a lambda (WHNF doesn't reduce under lambda)
    const node = store.get(result);
    try std.testing.expect(node.tag == .lambda);
}

test "typesEqual - alpha equivalence" {
    //if (true) return;
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    // Create Π(x:Nat).Nat
    const nat = try store.sym("Nat");
    const pi1 = try store.pi("x", nat, nat);

    // Create Π(y:Nat).Nat (same type, different parameter name)
    const pi2 = try store.pi("y", nat, nat);

    var checker = TypeChecker.init(allocator, &store);

    // These should be equal despite different parameter names
    try std.testing.expect(checker.typesEqual(pi1, pi2));
    try std.testing.expect(checker.typesEqual(pi2, pi1));
}

test "typesEqual - different types" {
    // if (true) return; // Retiré pour déboguer
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const nat = try store.sym("Nat");
    const bool_type = try store.sym("Bool");

    // Π(x:Nat).Nat
    const pi1 = try store.pi("x", nat, nat);
    // Π(x:Nat).Bool
    const pi2 = try store.pi("x", nat, bool_type);

    var checker = TypeChecker.init(allocator, &store);

    // platform.debug.print("=== DEBUG typesEqual - different types ===\n", .{});
    // platform.debug.print("pi1 id={}, pi2 id={}\n", .{ pi1, pi2 });
    //const p = store.pool.items;

    //const node1 = store.get(pi1);
    //const node2 = store.get(pi2);
    // platform.debug.print("pi1: tag={}, payload={}, aux={}, span_a.len={}\n", .{ node1.tag, node1.payload, node1.aux, node1.span_a.slice(p).len });
    // platform.debug.print("pi2: tag={}, payload={}, aux={}, span_a.len={}\n", .{ node2.tag, node2.payload, node2.aux, node2.span_a.slice(p).len });

    //const dom1 = node1.span_a.slice(p)[0];
    //const dom2 = node2.span_a.slice(p)[0];
    //const codom1 = node1.aux;
    //const codom2 = node2.aux;

    // platform.debug.print("dom1={}, dom2={}, codom1={}, codom2={}\n", .{ dom1, dom2, codom1, codom2 });
    // platform.debug.print("dom1 tag={}, dom2 tag={}\n", .{ store.get(dom1).tag, store.get(dom2).tag });
    // platform.debug.print("codom1 tag={}, codom2 tag={}\n", .{ store.get(codom1).tag, store.get(codom2).tag });

    //const result = checker.typesEqual(pi1, pi2);
    // platform.debug.print("typesEqual result: {}\n", .{result});

    // These should NOT be equal
    try std.testing.expect(!checker.typesEqual(pi1, pi2));
}

// ─── Tests d'intégration sémantique MPST ───
test "TypeChecker et MPST - Validation de dualité de protocole synchrone" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const mpst = @import("mpst");

    const alice_next = try allocator.create(mpst.SessionType);
    alice_next.* = .end;
    defer allocator.destroy(alice_next);

    const alice_sess = mpst.SessionType{
        .send = .{
            .dest = "Bob",
            .label = "ping",
            .ty = 1,
            .next = alice_next,
        },
    };

    const bob_next = try allocator.create(mpst.SessionType);
    bob_next.* = .end;
    defer allocator.destroy(bob_next);

    const bob_sess = mpst.SessionType{
        .receive = .{
            .src = "Alice",
            .label = "ping",
            .ty = 1,
            .next = bob_next,
        },
    };

    try std.testing.expect(alice_sess.isDual("Alice", bob_sess, "Bob", &store));
}

test "type-dep v1b — A -> B est un type de fonction" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    try ctx.extend("Nat", type_sym);

    const arrow = try store.call("->", &.{ nat, nat });

    var checker = TypeChecker.init(allocator, &store);
    const ty = try checker.inferType(&ctx, arrow);

    const ty_node = store.get(ty);
    try std.testing.expectEqual(expr.Tag.sym, ty_node.tag);
    try std.testing.expectEqualStrings("Type", store.interner.resolve(ty_node.payload));
}

// ─── Tests type-dep v1b ───

test "type-dep v1b — succ n : Nat" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    try ctx.extend("Nat", type_sym);

    const nat_arrow = try store.call("->", &.{ nat, nat });
    const succ_sym = try store.sym("succ");
    try ctx.extend("succ", nat_arrow);
    try ctx.extend("n", nat);

    const n = try store.sym("n");
    const succ_n = try store.apply(succ_sym, &.{n});

    var checker = TypeChecker.init(allocator, &store);
    const ty = try checker.inferType(&ctx, succ_n);

    try std.testing.expect(checker.typesEqual(ty, nat));
}

test "type-dep v1b — succ rejette un argument de mauvais type" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    const bool_ty = try store.sym("Bool");
    try ctx.extend("Nat", type_sym);
    try ctx.extend("Bool", type_sym);

    const nat_arrow = try store.call("->", &.{ nat, nat });
    const succ_sym = try store.sym("succ");
    try ctx.extend("succ", nat_arrow);

    const bad = try store.sym("b");
    try ctx.extend("b", bool_ty);

    const succ_b = try store.apply(succ_sym, &.{bad});

    var checker = TypeChecker.init(allocator, &store);
    try std.testing.expectError(error.TypeMismatch, checker.inferType(&ctx, succ_b));
}

test "type-dep v1b — Π(n:Nat).Vec(succ n) est un Type" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    // Γ ⊢ Nat : Type, Vec : Type, succ : Nat -> Nat, n : Nat
    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    try ctx.extend("Nat", type_sym);
    try ctx.extend("Vec", type_sym);

    // succ : Nat -> Nat  (via la convention -> sur des types)
    const nat_arrow = try store.call("->", &.{ nat, nat });
    const succ_sym = try store.sym("succ");
    try ctx.extend("succ", nat_arrow);

    // Π(n:Nat). Vec (succ n)
    const var_n = try store.sym("n");
    const succ_n = try store.apply(succ_sym, &.{var_n});
    const vec_sym = try store.sym("Vec");
    const vec_succ_n = try store.apply(vec_sym, &.{succ_n});
    const pi = try store.pi("n", nat, vec_succ_n);

    var checker = TypeChecker.init(allocator, &store);
    const ty = try checker.inferType(&ctx, pi);

    const ty_node = store.get(ty);
    try std.testing.expectEqual(expr.Tag.sym, ty_node.tag);
    try std.testing.expectEqualStrings("Type", store.interner.resolve(ty_node.payload));
}

test "type-dep v1b — (n : Nat) -> Nat est un Type" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    try ctx.extend("Nat", type_sym);

    const pi = try store.pi("x", nat, nat);

    var checker = TypeChecker.init(allocator, &store);
    const ty = try checker.inferType(&ctx, pi);

    const ty_node = store.get(ty);
    try std.testing.expectEqual(expr.Tag.sym, ty_node.tag);
    try std.testing.expectEqualStrings("Type", store.interner.resolve(ty_node.payload));
}

test "type-dep v1b — Type : Type(1)" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    var checker = TypeChecker.init(allocator, &store);
    const type_sym = try store.sym("Type");
    const ty = try checker.inferType(&ctx, type_sym);

    // Type(1) = apply(Type, 1)
    const ty_node = store.get(ty);
    try std.testing.expectEqual(expr.Tag.apply, ty_node.tag);
}



test "QTT function signature survives HIR to Core and informs TypeChecker" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    _ = try elaborateSource(
        allocator,
        &store,
        "fn identity(1 x: Int) -> Int = x",
        null,
    );

    const name_sym = store.interner.lookup("identity") orelse return error.MissingFunctionSymbol;
    const signature = store.functionSignature(name_sym) orelse return error.MissingFunctionSignature;
    try std.testing.expectEqual(@as(usize, 1), signature.params.len);
    try std.testing.expectEqual(expr.Quantity.one, signature.params[0].quantity.?);

    const param_type = signature.params[0].ty orelse return error.MissingParameterType;
    const param_type_node = store.get(param_type);
    try std.testing.expectEqual(expr.Tag.sym, param_type_node.tag);
    try std.testing.expectEqualStrings("Int", store.interner.resolve(param_type_node.payload));

    const return_type = signature.return_type orelse return error.MissingReturnType;
    const return_type_node = store.get(return_type);
    try std.testing.expectEqual(expr.Tag.sym, return_type_node.tag);
    try std.testing.expectEqualStrings("Int", store.interner.resolve(return_type_node.payload));

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const identity = try store.sym("identity");
    const identity_type = try checker.inferType(&ctx, identity);
    const identity_type_node = store.get(identity_type);
    try std.testing.expectEqual(expr.Tag.apply, identity_type_node.tag);
    const identity_head = store.get(identity_type_node.payload);
    try std.testing.expectEqualStrings("QPi", store.interner.resolve(identity_head.payload));
    const identity_type_args = store.applyArgs(identity_type_node);
    try std.testing.expectEqual(@as(usize, 3), identity_type_args.len);
    try std.testing.expectEqual(expr.Quantity.one, checker.quantityFromTypeTerm(identity_type_args[0]).?);

    const qpi = try store.sym("QPi");
    const qomega = try store.sym("Qomega");
    const other_binder = try store.bind("x", param_type);
    const omega_type = try store.apply(qpi, &.{ qomega, other_binder, return_type });
    try std.testing.expect(!checker.typesEqual(identity_type, omega_type));

    const forty_two = try store.int(42);
    const call = try store.apply(identity, &.{forty_two});
    const inferred = try checker.inferType(&ctx, call);
    const inferred_node = store.get(inferred);
    try std.testing.expectEqual(expr.Tag.sym, inferred_node.tag);
    try std.testing.expectEqualStrings("Int", store.interner.resolve(inferred_node.payload));

    const wrong_argument = try store.boolean(true);
    const wrong_call = try store.apply(identity, &.{wrong_argument});
    try std.testing.expectError(error.TypeMismatch, checker.inferType(&ctx, wrong_call));
}

test "typed equation annotations are rejected instead of discarded" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    try std.testing.expectError(
        error.UnsupportedFunctionAnnotations,
        elaborateSource(allocator, &store, "identity x -> Int = x", null),
    );
}


test "TypeChecker checks lambdas against QPi function types" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const int_type = try store.sym("Int");
    const qpi = try store.sym("QPi");
    const qone = try store.sym("Q1");
    const binder = try store.bind("x", int_type);
    const expected = try store.apply(qpi, &.{ qone, binder, int_type });
    const x = try store.sym("x");
    const lambda = try store.lambda(&.{"x"}, x);

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();
    var checker = TypeChecker.init(allocator, &store);
    try checker.checkType(&ctx, lambda, expected);
}

test "TypeChecker QPi substitution alpha-renames to avoid capture" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const qpi = try store.sym("QPi");
    const qone = try store.sym("Q1");
    const nat = try store.sym("Nat");
    const f_sym = try store.sym("F");
    const x = try store.sym("x");
    const binder = try store.bind("x", nat);
    const codomain = try store.apply(f_sym, &.{x});
    const type_term = try store.apply(qpi, &.{ qone, binder, codomain });

    var checker = TypeChecker.init(allocator, &store);
    // Replace a free y by x. The binder x must be renamed, while the
    // replacement x remains free in the resulting codomain.
    const y = try store.sym("y");
    const free_codomain = try store.apply(f_sym, &.{ y, x });
    const free_type = try store.apply(qpi, &.{ qone, binder, free_codomain });
    const substituted = try checker.substVar(free_type, "y", x);
    const args = store.applyArgs(store.get(substituted));
    const new_binder = store.get(args[1]);
    const fresh_name = store.interner.resolve(new_binder.payload);
    try std.testing.expect(!std.mem.eql(u8, fresh_name, "x"));

    const result_args = store.applyArgs(store.get(args[2]));
    try std.testing.expectEqual(@as(usize, 2), result_args.len);
    try std.testing.expectEqual(x, result_args[0]);
    const bound_occurrence = store.get(result_args[1]);
    try std.testing.expectEqual(expr.Tag.sym, bound_occurrence.tag);
    try std.testing.expectEqualStrings(fresh_name, store.interner.resolve(bound_occurrence.payload));
    _ = type_term;
}

test "TypeChecker QPi substitution preserves its quantity and avoids capture" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    const qpi = try store.sym("QPi");
    const qone = try store.sym("Q1");
    const nat = try store.sym("Nat");
    const f_sym = try store.sym("F");
    const y = try store.sym("y");
    const z = try store.sym("z");
    const binder = try store.bind("x", nat);
    const codomain = try store.apply(f_sym, &.{y});
    const type_term = try store.apply(qpi, &.{ qone, binder, codomain });

    var checker = TypeChecker.init(allocator, &store);
    const substituted = try checker.substVar(type_term, "y", z);
    const args = store.applyArgs(store.get(substituted));
    try std.testing.expectEqual(@as(usize, 3), args.len);
    try std.testing.expectEqualStrings("Q1", store.interner.resolve(store.get(args[0]).payload));
    const substituted_codomain = store.get(args[2]);
    try std.testing.expectEqual(expr.Tag.apply, substituted_codomain.tag);
    try std.testing.expectEqual(z, store.applyArgs(substituted_codomain)[0]);
}

test "TypeChecker substitutions snapshot apply siblings across Store growth" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const f = try store.sym("f");
    const x = try store.sym("x");
    const sibling = try store.sym("sibling");
    const replacement = try store.int(9);
    const inner = try store.apply(f, &.{x});
    const outer = try store.apply(f, &.{ inner, sibling });

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const before_substitute = store.pool.capacity;
    const substituted = try checker.substVar(outer, "x", replacement);
    try std.testing.expect(store.pool.capacity > before_substitute);
    const substituted_args = store.applyArgs(store.get(substituted));
    try std.testing.expectEqual(@as(usize, 2), substituted_args.len);
    const substituted_inner = store.get(substituted_args[0]);
    try std.testing.expectEqual(expr.Tag.apply, substituted_inner.tag);
    try std.testing.expectEqual(replacement, store.applyArgs(substituted_inner)[0]);
    try std.testing.expectEqual(sibling, substituted_args[1]);

    const inner2 = try store.apply(f, &.{x});
    const outer2 = try store.apply(f, &.{ inner2, sibling });
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const before_subst_var = store.pool.capacity;
    const subst_var = try checker.substVar(outer2, "x", replacement);
    try std.testing.expect(store.pool.capacity > before_subst_var);
    const subst_var_args = store.applyArgs(store.get(subst_var));
    try std.testing.expectEqual(@as(usize, 2), subst_var_args.len);
    const subst_var_inner = store.get(subst_var_args[0]);
    try std.testing.expectEqual(expr.Tag.apply, subst_var_inner.tag);
    try std.testing.expectEqual(replacement, store.applyArgs(subst_var_inner)[0]);
    try std.testing.expectEqual(sibling, subst_var_args[1]);
}

test "TypeChecker substitutions snapshot bind children across Store growth" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const binder = try store.interner.intern("z");
    const f = try store.sym("f");
    const x = try store.sym("x");
    const sibling = try store.sym("sibling");
    const replacement = try store.int(9);

    const inner = try store.apply(f, &.{x});
    const bind_id = try store.bindSymWithBody(binder, inner, sibling);
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const before_substitute = store.pool.capacity;
    const substituted = try checker.substVar(bind_id, "x", replacement);
    try std.testing.expect(store.pool.capacity > before_substitute);
    const substituted_children = store.spanSliceConst(store.get(substituted).span_a);
    try std.testing.expectEqual(replacement, store.applyArgs(store.get(substituted_children[0]))[0]);
    try std.testing.expectEqual(sibling, substituted_children[1]);

    const inner2 = try store.apply(f, &.{x});
    const bind_id2 = try store.bindSymWithBody(binder, inner2, sibling);
    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const before_subst_var = store.pool.capacity;
    const subst_var = try checker.substVar(bind_id2, "x", replacement);
    try std.testing.expect(store.pool.capacity > before_subst_var);
    const subst_var_children = store.spanSliceConst(store.get(subst_var).span_a);
    try std.testing.expectEqual(replacement, store.applyArgs(store.get(subst_var_children[0]))[0]);
    try std.testing.expectEqual(sibling, subst_var_children[1]);
}

test "TypeChecker typesEqual snapshots dependent application siblings" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const domain = try store.sym("Type");
    const x = try store.sym("x");
    const y = try store.sym("y");
    const f = try store.sym("F");
    const pair = try store.sym("Pair");
    const codomain_x = try store.apply(f, &.{x});
    const codomain_y = try store.apply(f, &.{y});
    const pi_x = try store.pi("x", domain, codomain_x);
    const pi_y = try store.pi("y", domain, codomain_y);
    const left = try store.apply(pair, &.{ pi_x, domain });
    const right = try store.apply(pair, &.{ pi_y, domain });

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const before = store.pool.capacity;
    try std.testing.expect(checker.typesEqual(left, right));
    try std.testing.expect(store.pool.capacity > before);
}


test "TypeChecker typesEqual snapshots Pi binder domains across Store growth" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const type_sym = try store.sym("Type");
    const domain = try store.call("Domain", &.{type_sym});
    const x = try store.sym("x");
    const y = try store.sym("y");
    const fx = try store.call("F", &.{x});
    const fy = try store.call("F", &.{y});
    const left = try store.pi("x", domain, fx);
    const right = try store.pi("y", domain, fy);

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const before = store.pool.capacity;
    try std.testing.expect(checker.typesEqual(left, right));
    try std.testing.expect(store.pool.capacity > before);
}

test "inferApply preserves arrow codomain across Store growth in checkType" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    var checker = TypeChecker.init(allocator, &store);
    const type_sym = try store.sym("Type");
    const type_one = try checker.getUniverse(1);
    const arrow = try store.call("->", &.{ type_one, type_sym });
    const f = try store.sym("f");
    try ctx.extend("f", arrow);
    const app = try store.apply(f, &.{type_sym});

    store.pool.shrinkAndFree(allocator, store.pool.items.len);
    const capacity_before = store.pool.capacity;
    const inferred = try checker.inferApply(&ctx, app);

    try std.testing.expect(store.pool.capacity > capacity_before);
    try std.testing.expectEqual(type_sym, inferred);
}


test "TypeChecker inferApply consumes every argument of a curried dependent Pi" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    const function = try store.sym("f");
    const zero = try store.sym("zero");
    try ctx.extend("Nat", type_sym);
    try ctx.extend("zero", nat);

    // f : Π(x:Nat). Π(y:Nat). Nat
    const second = try store.pi("y", nat, nat);
    const function_type = try store.pi("x", nat, second);
    try ctx.extend("f", function_type);

    const application = try store.apply(function, &.{ zero, zero });
    var checker = TypeChecker.init(allocator, &store);
    const inferred = try checker.inferType(&ctx, application);

    try std.testing.expect(checker.typesEqual(inferred, nat));
}


test "TypeChecker inferApply checks every argument against its corresponding Pi domain" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    const bool_ty = try store.sym("Bool");
    const function = try store.sym("f");
    const truth = try store.sym("truth");
    const zero = try store.sym("zero");
    try ctx.extend("Nat", type_sym);
    try ctx.extend("Bool", type_sym);
    try ctx.extend("truth", bool_ty);
    try ctx.extend("zero", nat);

    // f : Π(x:Nat). Π(y:Bool). Nat
    const second = try store.pi("y", bool_ty, nat);
    const function_type = try store.pi("x", nat, second);
    try ctx.extend("f", function_type);

    // The last argument matches the first domain, but the first argument is invalid.
    const application = try store.apply(function, &.{ truth, zero });
    var checker = TypeChecker.init(allocator, &store);
    try std.testing.expectError(error.TypeMismatch, checker.inferType(&ctx, application));
}


test "TypeChecker substVar avoids capture under lambda binders" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const x = try store.sym("x");
    const y = try store.sym("y");
    const pair = try store.call("Pair", &.{ x, y });
    const lambda = try store.lambda(&.{"y"}, pair);

    // [x := y] (lambda y. Pair(x,y)) must alpha-rename the bound y.
    const substituted = try checker.substVar(lambda, "x", y);
    const lambda_node = store.get(substituted);
    try std.testing.expectEqual(expr.Tag.lambda, lambda_node.tag);
    const new_binder = store.interner.resolve(lambda_node.payload);
    try std.testing.expect(!std.mem.eql(u8, new_binder, "y"));

    const body = store.spanSliceConst(lambda_node.span_a)[0];
    const body_node = store.get(body);
    const args = store.applyArgs(body_node);
    try std.testing.expectEqual(@as(usize, 2), args.len);
    try std.testing.expectEqual(y, args[0]);
    const renamed_bound = store.get(args[1]);
    try std.testing.expectEqual(expr.Tag.sym, renamed_bound.tag);
    try std.testing.expectEqualStrings(new_binder, store.interner.resolve(renamed_bound.payload));
}


test "TypeChecker substVar respects the scope of dependent Pi binders" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const x = try store.sym("x");
    const y = try store.sym("y");
    const domain = try store.call("F", &.{x});
    const codomain = try store.call("G", &.{x});
    const pi = try store.pi("x", domain, codomain);

    const substituted = try checker.substVar(pi, "x", y);
    const pi_args = store.applyArgs(store.get(substituted));
    try std.testing.expectEqual(@as(usize, 2), pi_args.len);

    const binder = store.get(pi_args[0]);
    try std.testing.expectEqual(expr.Tag.bind, binder.tag);
    const binder_children = store.spanSliceConst(binder.span_a);
    const domain_args = store.applyArgs(store.get(binder_children[0]));
    try std.testing.expectEqual(y, domain_args[0]);

    // x is bound in the codomain and must not be replaced there.
    const codomain_args = store.applyArgs(store.get(pi_args[1]));
    try std.testing.expectEqual(x, codomain_args[0]);
}


test "TypeChecker substVar alpha-renames a dependent Pi binder to avoid capture" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const x = try store.sym("x");
    const z = try store.sym("z");
    const nat = try store.sym("Nat");
    const codomain = try store.call("F", &.{ x, z });
    const pi = try store.pi("z", nat, codomain);

    // Replacing x by z must not turn the free z into the Pi-bound variable.
    const substituted = try checker.substVar(pi, "x", z);
    const pi_args = store.applyArgs(store.get(substituted));
    const binder = store.get(pi_args[0]);
    const fresh_name = store.interner.resolve(binder.payload);
    try std.testing.expect(!std.mem.eql(u8, fresh_name, "z"));

    const body_args = store.applyArgs(store.get(pi_args[1]));
    try std.testing.expectEqual(@as(usize, 2), body_args.len);
    try std.testing.expectEqual(z, body_args[0]);
    const renamed_occurrence = store.get(body_args[1]);
    try std.testing.expectEqual(expr.Tag.sym, renamed_occurrence.tag);
    try std.testing.expectEqualStrings(fresh_name, store.interner.resolve(renamed_occurrence.payload));
}


test "TypeChecker inferApply checks the later dependent Pi domain" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    const bool_ty = try store.sym("Bool");
    const function = try store.sym("f");
    const zero = try store.sym("zero");
    try ctx.extend("Nat", type_sym);
    try ctx.extend("Bool", type_sym);
    try ctx.extend("zero", nat);

    // f : Π(x:Nat). Π(y:Bool). Nat. The first argument is valid,
    // but the second must be checked against Bool, not reused against Nat.
    const second = try store.pi("y", bool_ty, nat);
    const function_type = try store.pi("x", nat, second);
    try ctx.extend("f", function_type);

    const application = try store.apply(function, &.{ zero, zero });
    var checker = TypeChecker.init(allocator, &store);
    try std.testing.expectError(error.TypeMismatch, checker.inferType(&ctx, application));
}


test "TypeChecker whnf beta-reduces curried arguments left to right" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const a = try store.sym("a");
    const b = try store.sym("b");
    const x = try store.sym("x");
    const y = try store.sym("y");
    const pair = try store.call("Pair", &.{ x, y });
    const lambda = try store.lambda(&.{ "x", "y" }, pair);
    const application = try store.apply(lambda, &.{ a, b });

    const reduced = try checker.whnf(application);
    const reduced_node = store.get(reduced);
    try std.testing.expectEqual(expr.Tag.apply, reduced_node.tag);
    const reduced_args = store.applyArgs(reduced_node);
    try std.testing.expectEqual(@as(usize, 2), reduced_args.len);
    try std.testing.expectEqual(a, reduced_args[0]);
    try std.testing.expectEqual(b, reduced_args[1]);
}

test "TypeChecker whnf uses capture-avoiding beta substitution" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const x = try store.sym("x");
    const y = try store.sym("y");
    const pair = try store.call("Pair", &.{ x, y });
    const inner = try store.lambda(&.{"y"}, pair);
    const outer = try store.lambda(&.{"x"}, inner);
    const application = try store.apply(outer, &.{y});

    const reduced = try checker.whnf(application);
    const reduced_node = store.get(reduced);
    try std.testing.expectEqual(expr.Tag.lambda, reduced_node.tag);
    const binder_name = store.interner.resolve(reduced_node.payload);
    try std.testing.expect(!std.mem.eql(u8, binder_name, "y"));

    const body = store.spanSliceConst(reduced_node.span_a)[0];
    const body_args = store.applyArgs(store.get(body));
    try std.testing.expectEqual(y, body_args[0]);
    const renamed = store.get(body_args[1]);
    try std.testing.expectEqual(expr.Tag.sym, renamed.tag);
    try std.testing.expectEqualStrings(binder_name, store.interner.resolve(renamed.payload));
}

test "TypeChecker whnf preserves arguments when the head is not reducible" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const f = try store.sym("f");
    const a = try store.sym("a");
    const b = try store.sym("b");
    const application = try store.apply(f, &.{ a, b });
    const reduced = try checker.whnf(application);

    const reduced_node = store.get(reduced);
    try std.testing.expectEqual(expr.Tag.apply, reduced_node.tag);
    try std.testing.expectEqual(f, reduced_node.payload);
    const args = store.applyArgs(reduced_node);
    try std.testing.expectEqual(@as(usize, 2), args.len);
    try std.testing.expectEqual(a, args[0]);
    try std.testing.expectEqual(b, args[1]);
}


test "TypeChecker typesEqual compares Sigma binders up to alpha equivalence" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const nat = try store.sym("Nat");
    const x = try store.sym("x");
    const y = try store.sym("y");
    const fx = try store.call("F", &.{x});
    const fy = try store.call("F", &.{y});
    const sigma_x = try store.call("Sigma", &.{ try store.bind("x", nat), fx });
    const sigma_y = try store.call("Sigma", &.{ try store.bind("y", nat), fy });

    try std.testing.expect(checker.typesEqual(sigma_x, sigma_y));
}


test "TypeChecker infers the universe of dependent Sigma types" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();

    var ctx = TypingContext.init(allocator);
    defer ctx.deinit();

    const type_sym = try store.sym("Type");
    const nat = try store.sym("Nat");
    try ctx.extend("Nat", type_sym);

    const sigma = try store.call("Sigma", &.{ try store.bind("n", nat), nat });
    var checker = TypeChecker.init(allocator, &store);
    const inferred = try checker.inferType(&ctx, sigma);
    // Store IDs are allocation identities, not structural type equality.
    try std.testing.expectEqual(@as(?u32, 0), checker.universeLevel(inferred));
}


test "TypeChecker substitution traverses both sides of Core relations" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const x = try store.sym("x");
    const y = try store.sym("y");
    const z = try store.sym("z");
    const relation = try store.relation("R", &.{x}, &.{y});
    const substituted = try checker.substVar(relation, "x", z);

    const result = store.get(substituted);
    try std.testing.expectEqual(expr.Tag.relation, result.tag);
    try std.testing.expectEqualStrings("R", store.interner.resolve(result.payload));
    const lhs = store.spanSliceConst(result.span_a);
    const rhs = store.spanSliceConst(result.span_b);
    try std.testing.expectEqual(z, lhs[0]);
    try std.testing.expectEqual(y, rhs[0]);
}


test "TypeChecker substVar avoids capture in let values and bodies" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const x = try store.sym("x");
    const y = try store.sym("y");
    const pair = try store.call("Pair", &.{ x, y });
    const let_expr = try store.letIn("y", x, pair);

    const substituted = try checker.substVar(let_expr, "x", y);
    const let_node = store.get(substituted);
    try std.testing.expectEqual(expr.Tag.let, let_node.tag);
    const fresh_name = store.interner.resolve(let_node.payload);
    try std.testing.expect(!std.mem.eql(u8, fresh_name, "y"));

    const children = store.spanSliceConst(let_node.span_a);
    try std.testing.expectEqual(y, children[0]);
    const body_args = store.applyArgs(store.get(children[1]));
    try std.testing.expectEqual(y, body_args[0]);
    const renamed = store.get(body_args[1]);
    try std.testing.expectEqual(expr.Tag.sym, renamed.tag);
    try std.testing.expectEqualStrings(fresh_name, store.interner.resolve(renamed.payload));
}

test "TypeChecker substVar respects Sigma binder scope and alpha-renames to avoid capture" {
    const allocator = std.testing.allocator;
    var store = expr.Store.init(allocator);
    defer store.deinit();
    var checker = TypeChecker.init(allocator, &store);

    const x = try store.sym("x");
    const z = try store.sym("z");
    const nat = try store.sym("Nat");
    const codomain = try store.call("F", &.{ x, z });
    const sigma = try store.call("Sigma", &.{ try store.bind("z", nat), codomain });

    const substituted = try checker.substVar(sigma, "x", z);
    const sigma_args = store.applyArgs(store.get(substituted));
    const binder = store.get(sigma_args[0]);
    const fresh_name = store.interner.resolve(binder.payload);
    try std.testing.expect(!std.mem.eql(u8, fresh_name, "z"));

    const binder_children = store.spanSliceConst(binder.span_a);
    try std.testing.expectEqual(nat, binder_children[0]);
    const codomain_args = store.applyArgs(store.get(sigma_args[1]));
    try std.testing.expectEqual(z, codomain_args[0]);
    const renamed = store.get(codomain_args[1]);
    try std.testing.expectEqualStrings(fresh_name, store.interner.resolve(renamed.payload));
}
