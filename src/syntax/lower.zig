//! Tree-sitter CST -> Heaven Syntax AST/HIR.
//!
//! Cette couche ne construit PAS encore core.Expr.
//! Elle produit src/syntax/ast.zig.

const std = @import("std");
const Allocator = std.mem.Allocator;

const ast = @import("syntax_ast");
const platform = @import("platform");
const builtin = @import("builtin");
const ts = platform.ts;
pub const core = @import("core");

pub const LowerError = error{
    UnsupportedNode,
    MissingField,
    InvalidLiteral,
    InvalidCharacter,
    Overflow,
    OutOfMemory,
    ParserAllocationFailed,
    GrammarUnavailable,
    ParseFailed,
    InvalidSyntax,
    SourceTooLarge,
};

pub const Lowerer = struct {
    allocator: Allocator,
    source: []const u8,

    pub fn init(allocator: Allocator, source: []const u8) Lowerer {
        return .{
            .allocator = allocator,
            .source = source,
        };
    }

    fn kind(_: *const Lowerer, node: ts.TSNode) []const u8 {
        return std.mem.span(ts.ts_node_type(node));
    }

    fn text(self: *const Lowerer, node: ts.TSNode) []const u8 {
        const start = ts.ts_node_start_byte(node);
        const end = ts.ts_node_end_byte(node);
        return self.source[start..end];
    }

    fn span(_: *const Lowerer, node: ts.TSNode) ast.Span {
        return .{
            .start = ts.ts_node_start_byte(node),
            .end = ts.ts_node_end_byte(node),
        };
    }

    fn field(node: ts.TSNode, name: []const u8) ?ts.TSNode {
        const child = ts.ts_node_child_by_field_name(
            node,
            name.ptr,
            @intCast(name.len),
        );
        if (ts.ts_node_is_null(child)) return null;
        return child;
    }

    fn namedCount(_: *const Lowerer, node: ts.TSNode) u32 {
        return ts.ts_node_named_child_count(node);
    }

    fn namedChild(_: *const Lowerer, node: ts.TSNode, i: u32) ts.TSNode {
        return ts.ts_node_named_child(node, i);
    }

    pub fn lower(self: *Lowerer, root: ts.TSNode) LowerError!ast.Ast {
        const k = self.kind(root);

        if (!std.mem.eql(u8, k, "source_file")) {
            return LowerError.UnsupportedNode;
        }

        var items = std.ArrayListUnmanaged(ast.Item){};
        errdefer {
            for (items.items) |*item| item.deinit(self.allocator);
            items.deinit(self.allocator);
        }

        const n = self.namedCount(root);

        var i: u32 = 0;
        while (i < n) : (i += 1) {
            const child = self.namedChild(root, i);
            if (ts.ts_node_is_extra(child)) continue;

            var item = try self.lowerItem(child);
            items.append(self.allocator, item) catch |err| {
                item.deinit(self.allocator);
                return err;
            };
        }

        const owned = try items.toOwnedSlice(self.allocator);
        return ast.Ast.init(
            self.allocator,
            self.source,
            owned,
        );
    }

    fn lowerItem(self: *Lowerer, node: ts.TSNode) LowerError!ast.Item {
        const k = self.kind(node);

        if (std.mem.eql(u8, k, "eq_decl")) {
            return .{ .equation = try self.lowerEquation(node) };
        }

        if (std.mem.eql(u8, k, "data_decl")) {
            return .{ .data_decl = try self.lowerDataDecl(node) };
        }

        if (std.mem.eql(u8, k, "axiom_decl")) {
            return .{ .axiom_decl = try self.lowerAxiomDecl(node) };
        }

        if (std.mem.eql(u8, k, "theorem_decl")) {
            return .{ .theorem_decl = try self.lowerTheoremDecl(node) };
        }

        if (std.mem.eql(u8, k, "proof_decl")) {
            return .{ .proof_decl = try self.lowerProofDecl(node) };
        }

        if (std.mem.eql(u8, k, "fn_decl")) {
            return .{ .fn_decl = try self.lowerFnDecl(node) };
        }

        return LowerError.UnsupportedNode;
    }

    fn lowerEquation(self: *Lowerer, node: ts.TSNode) LowerError!ast.Equation {
        const name_node = field(node, "name") orelse {
            if (self.namedCount(node) == 0) return LowerError.MissingField;
            return self.lowerEquationByChildren(node);
        };

        const guard_node = field(node, "guard");
        const return_type_node = field(node, "return_type");

        var guard: ?ast.Expr = null;
        if (guard_node) |guard_ts_node| {
            guard = try self.lowerExpr(guard_ts_node);
        }
        errdefer {
            if (guard) |*guard_expr| guard_expr.deinit(self.allocator);
        }

        var return_type: ?ast.TypeExpr = null;
        if (return_type_node) |type_node| {
            return_type = try self.lowerType(type_node);
        }
        errdefer {
            if (return_type) |*ty| ty.deinit(self.allocator);
        }

        var children = std.ArrayListUnmanaged(ts.TSNode){};
        defer children.deinit(self.allocator);

        const n = self.namedCount(node);
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            const child = self.namedChild(node, i);
            if (child.id == name_node.id) continue;
            if (guard_node) |guard_child| {
                if (child.id == guard_child.id) continue;
            }
            if (return_type_node) |type_node| {
                if (child.id == type_node.id) continue;
            }
            try children.append(self.allocator, child);
        }

        if (children.items.len == 0) return LowerError.MissingField;

        const body_node = children.items[children.items.len - 1];

        var patterns = std.ArrayListUnmanaged(ast.Pattern){};
        errdefer {
            for (patterns.items) |*p| p.deinit(self.allocator);
            patterns.deinit(self.allocator);
        }

        for (children.items[0 .. children.items.len - 1]) |child| {
            if (std.mem.eql(u8, self.kind(child), "pattern")) {
                var pattern = try self.lowerPattern(child);
                patterns.append(self.allocator, pattern) catch |err| {
                    pattern.deinit(self.allocator);
                    return err;
                };
            }
        }

        var body = try self.lowerExpr(body_node);
        errdefer body.deinit(self.allocator);

        const owned_patterns = try patterns.toOwnedSlice(self.allocator);

        return .{
            .name = self.text(name_node),
            .patterns = owned_patterns,
            .body = body,
            .guard = guard,
            .return_type = return_type,
            .span = self.span(node),
        };
    }

    fn lowerEquationByChildren(self: *Lowerer, node: ts.TSNode) LowerError!ast.Equation {
        const n = self.namedCount(node);
        if (n < 2) return LowerError.MissingField;

        const name = self.text(self.namedChild(node, 0));
        const guard_node = field(node, "guard");
        const return_type_node = field(node, "return_type");

        var guard: ?ast.Expr = null;
        if (guard_node) |guard_ts_node| {
            guard = try self.lowerExpr(guard_ts_node);
        }
        errdefer {
            if (guard) |*guard_expr| guard_expr.deinit(self.allocator);
        }

        var return_type: ?ast.TypeExpr = null;
        if (return_type_node) |type_node| {
            return_type = try self.lowerType(type_node);
        }
        errdefer {
            if (return_type) |*ty| ty.deinit(self.allocator);
        }

        var children = std.ArrayListUnmanaged(ts.TSNode){};
        defer children.deinit(self.allocator);

        var i: u32 = 1;
        while (i < n) : (i += 1) {
            const child = self.namedChild(node, i);
            if (guard_node) |guard_child| {
                if (child.id == guard_child.id) continue;
            }
            if (return_type_node) |type_node| {
                if (child.id == type_node.id) continue;
            }
            try children.append(self.allocator, child);
        }

        if (children.items.len == 0) return LowerError.MissingField;

        const body_node = children.items[children.items.len - 1];

        var patterns = std.ArrayListUnmanaged(ast.Pattern){};
        errdefer {
            for (patterns.items) |*p| p.deinit(self.allocator);
            patterns.deinit(self.allocator);
        }

        for (children.items[0 .. children.items.len - 1]) |child| {
            if (std.mem.eql(u8, self.kind(child), "pattern")) {
                var pattern = try self.lowerPattern(child);
                patterns.append(self.allocator, pattern) catch |err| {
                    pattern.deinit(self.allocator);
                    return err;
                };
            }
        }

        var body = try self.lowerExpr(body_node);
        errdefer body.deinit(self.allocator);

        const owned_patterns = try patterns.toOwnedSlice(self.allocator);

        return .{
            .name = name,
            .patterns = owned_patterns,
            .body = body,
            .guard = guard,
            .return_type = return_type,
            .span = self.span(node),
        };
    }

    fn lowerTParams(self: *Lowerer, node: ts.TSNode) LowerError![]ast.TypeExpr {
        var params = std.ArrayListUnmanaged(ast.TypeExpr){};

        errdefer {
            for (params.items) |*p| p.deinit(self.allocator);
            params.deinit(self.allocator);
        }

        const n = self.namedCount(node);
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            var ty = try self.lowerType(self.namedChild(node, i));
            params.append(self.allocator, ty) catch |err| {
                ty.deinit(self.allocator);
                return err;
            };
        }

        return params.toOwnedSlice(self.allocator);
    }

    fn lowerDataDecl(self: *Lowerer, node: ts.TSNode) LowerError!ast.DataDecl {
        const name_node = field(node, "name") orelse {
            // La grammaire actuelle peut exposer le nom comme premier enfant nommé.
            if (self.namedCount(node) == 0) return LowerError.MissingField;
            return self.lowerDataDeclByChildren(node);
        };

        var params: []ast.TypeExpr = &.{};
        errdefer {
            for (params) |*param| param.deinit(self.allocator);
            if (params.len != 0) self.allocator.free(params);
        }

        const tparams_node = field(node, "tparams");
        if (tparams_node) |tp| {
            params = try self.lowerTParams(tp);
        }

        var constructors = std.ArrayListUnmanaged(ast.DataConstructor){};
        errdefer {
            for (constructors.items) |*ctor| ctor.deinit(self.allocator);
            constructors.deinit(self.allocator);
        }

        const n = self.namedCount(node);
        var i: u32 = 0;
        while (i < n) : (i += 1) {
            const child = self.namedChild(node, i);
            if (child.id == name_node.id) continue;

            if (std.mem.eql(u8, self.kind(child), "tparams")) continue;
            if (std.mem.eql(u8, self.kind(child), "data_constructor")) {
                var ctor = try self.lowerDataConstructor(child);
                constructors.append(self.allocator, ctor) catch |err| {
                    ctor.deinit(self.allocator);
                    return err;
                };
            }
        }

        return .{
            .name = self.text(name_node),
            .params = params,
            .constructors = try constructors.toOwnedSlice(self.allocator),
            .span = self.span(node),
        };
    }

    fn lowerDataDeclByChildren(self: *Lowerer, node: ts.TSNode) LowerError!ast.DataDecl {
        const n = self.namedCount(node);
        if (n == 0) return LowerError.MissingField;

        const name = self.text(self.namedChild(node, 0));
        var constructors = std.ArrayListUnmanaged(ast.DataConstructor){};

        errdefer {
            for (constructors.items) |*ctor| ctor.deinit(self.allocator);
            constructors.deinit(self.allocator);
        }

        var i: u32 = 1;
        while (i < n) : (i += 1) {
            const child = self.namedChild(node, i);
            if (std.mem.eql(u8, self.kind(child), "data_constructor")) {
                var ctor = try self.lowerDataConstructor(child);
                constructors.append(self.allocator, ctor) catch |err| {
                    ctor.deinit(self.allocator);
                    return err;
                };
            }
        }

        return .{
            .name = name,
            .params = &.{},
            .constructors = try constructors.toOwnedSlice(self.allocator),
            .span = self.span(node),
        };
    }

    fn lowerDataConstructor(self: *Lowerer, node: ts.TSNode) LowerError!ast.DataConstructor {
        const n = self.namedCount(node);
        if (n == 0) return LowerError.MissingField;

        const name = self.text(self.namedChild(node, 0));

        var args = std.ArrayListUnmanaged(ast.TypeExpr){};
        errdefer {
            for (args.items) |*arg| arg.deinit(self.allocator);
            args.deinit(self.allocator);
        }

        var i: u32 = 1;
        while (i < n) : (i += 1) {
            const child = self.namedChild(node, i);
            if (std.mem.eql(u8, self.kind(child), "ctor_arg_type")) {
                var arg = try self.lowerType(self.namedChild(child, 0));
                args.append(self.allocator, arg) catch |err| {
                    arg.deinit(self.allocator);
                    return err;
                };
            } else {
                var arg = try self.lowerType(child);
                args.append(self.allocator, arg) catch |err| {
                    arg.deinit(self.allocator);
                    return err;
                };
            }
        }

        return .{
            .name = name,
            .args = try args.toOwnedSlice(self.allocator),
        };
    }

    fn lowerAxiomDecl(self: *Lowerer, node: ts.TSNode) LowerError!ast.AxiomDecl {
        const name_node = field(node, "name") orelse {
            if (self.namedCount(node) == 0) return LowerError.MissingField;
            return LowerError.MissingField;
        };

        const type_node = self.namedChild(
            node,
            self.namedCount(node) - 1,
        );

        return .{
            .name = self.text(name_node),
            .proposition = try self.lowerType(type_node),
            .span = self.span(node),
        };
    }

    fn lowerTheoremDecl(self: *Lowerer, node: ts.TSNode) LowerError!ast.TheoremDecl {
        const name_node = field(node, "name") orelse return LowerError.MissingField;

        const n = self.namedCount(node);
        if (n < 2) return LowerError.MissingField;

        var proposition: ?ast.TypeExpr = null;
        var proof: ?ast.ProofBlock = null;
        errdefer {
            if (proposition) |*p| p.deinit(self.allocator);
            if (proof) |*p| p.deinit(self.allocator);
        }

        var i: u32 = 0;
        while (i < n) : (i += 1) {
            const child = self.namedChild(node, i);
            if (child.id == name_node.id) continue;

            const k = self.kind(child);
            if (std.mem.eql(u8, k, "proof_block")) {
                proof = try self.lowerProofBlock(child);
            } else if (proposition == null) {
                proposition = try self.lowerType(child);
            }
        }

        return .{
            .name = self.text(name_node),
            .proposition = proposition orelse return LowerError.MissingField,
            .proof = proof,
            .span = self.span(node),
        };
    }

    fn lowerProofDecl(self: *Lowerer, node: ts.TSNode) LowerError!ast.ProofDecl {
        const n = self.namedCount(node);
        if (n == 0) return LowerError.MissingField;

        const name = self.text(self.namedChild(node, 0));

        return .{
            .name = name,
            .strategy = null,
            .steps = &.{},
            .span = self.span(node),
        };
    }

    fn lowerProofBlock(self: *Lowerer, node: ts.TSNode) LowerError!ast.ProofBlock {
        var strategy: ?ast.ProofStrategy = null;
        var steps = std.ArrayListUnmanaged(ast.ProofStep){};

        errdefer {
            for (steps.items) |*s| s.deinit(self.allocator);
            steps.deinit(self.allocator);
        }

        const n = self.namedCount(node);
        var i: u32 = 0;

        while (i < n) : (i += 1) {
            const child = self.namedChild(node, i);
            const k = self.kind(child);

            if (std.mem.eql(u8, k, "proof_strategy")) {
                strategy = try self.lowerProofStrategy(child);
            } else if (std.mem.eql(u8, k, "proof_step")) {
                var step = try self.lowerProofStep(child);
                steps.append(self.allocator, step) catch |err| {
                    step.deinit(self.allocator);
                    return err;
                };
            }
        }

        return .{
            .strategy = strategy,
            .steps = try steps.toOwnedSlice(self.allocator),
        };
    }

    fn lowerProofStrategy(self: *Lowerer, node: ts.TSNode) LowerError!ast.ProofStrategy {
        const raw = self.text(node);

        if (std.mem.startsWith(u8, raw, "induction")) {
            var it = std.mem.tokenizeAny(u8, raw, " \t\r\n");
            _ = it.next();
            return .{ .induction = it.next() orelse "" };
        }

        if (std.mem.startsWith(u8, raw, "cases")) {
            var it = std.mem.tokenizeAny(u8, raw, " \t\r\n");
            _ = it.next();
            return .{ .cases = it.next() orelse "" };
        }

        if (std.mem.eql(u8, raw, "contradiction")) return .contradiction;
        if (std.mem.eql(u8, raw, "trivial")) return .trivial;
        if (std.mem.eql(u8, raw, "construction")) return .construction;
        if (std.mem.eql(u8, raw, "information_theory")) return .information_theory;

        return .{ .named = raw };
    }

    fn lowerProofStep(self: *Lowerer, node: ts.TSNode) LowerError!ast.ProofStep {
        const raw = self.text(node);

        if (std.mem.eql(u8, raw, "trivial")) return .trivial;
        if (std.mem.eql(u8, raw, "qed")) return .qed;

        const first = if (self.namedCount(node) > 0)
            self.namedChild(node, 0)
        else
            return LowerError.UnsupportedNode;

        const k = self.kind(first);

        if (std.mem.eql(u8, k, "case")) {
            return .{
                .case_step = .{
                    .pattern = try self.lowerPattern(self.namedChild(node, 1)),
                    .steps = &.{},
                },
            };
        }

        if (std.mem.startsWith(u8, raw, "apply ")) {
            return .{ .apply = try self.lowerExpr(first) };
        }

        if (std.mem.startsWith(u8, raw, "rewrite ")) {
            return .{ .rewrite = try self.lowerExpr(first) };
        }

        return LowerError.UnsupportedNode;
    }

    fn lowerQuantity(self: *Lowerer, node: ts.TSNode) LowerError!ast.Quantity {
        const raw = self.text(node);
        if (std.mem.eql(u8, raw, "0")) return .zero;
        if (std.mem.eql(u8, raw, "1")) return .one;
        if (std.mem.eql(u8, raw, "ω")) return .omega;
        if (std.mem.eql(u8, raw, "linear")) return .linear;
        if (std.mem.eql(u8, raw, "erased")) return .erased;
        return LowerError.UnsupportedNode;
    }

    fn lowerFunctionParam(self: *Lowerer, node: ts.TSNode) LowerError!ast.FunctionParam {
        var name: ?[]const u8 = null;
        var quantity: ?ast.Quantity = null;
        var ty: ?ast.TypeExpr = null;
        var after_colon = false;

        errdefer {
            if (ty) |*param_ty| param_ty.deinit(self.allocator);
        }

        const count = ts.ts_node_child_count(node);
        var i: u32 = 0;
        while (i < count) : (i += 1) {
            const child = ts.ts_node_child(node, i);
            const child_kind = self.kind(child);

            if (std.mem.eql(u8, child_kind, ":")) {
                after_colon = true;
                continue;
            }

            if (std.mem.eql(u8, child_kind, "quantity")) {
                quantity = try self.lowerQuantity(child);
                continue;
            }

            if (!after_colon and
                (std.mem.eql(u8, child_kind, "identifier") or
                 std.mem.eql(u8, child_kind, "type_name") or
                 std.mem.eql(u8, child_kind, "self")))
            {
                if (name != null) return LowerError.UnsupportedNode;
                name = self.text(child);
                continue;
            }

            if (after_colon and ty == null) {
                ty = try self.lowerType(child);
            }
        }

        return .{
            .name = name orelse return LowerError.MissingField,
            .quantity = quantity,
            .ty = ty,
        };
    }

    fn lowerFnDecl(self: *Lowerer, node: ts.TSNode) LowerError!ast.FunctionDecl {
        const name_node = field(node, "name") orelse return LowerError.MissingField;
        const params_node = field(node, "params") orelse return LowerError.MissingField;

        var params = std.ArrayListUnmanaged(ast.FunctionParam){};
        errdefer {
            for (params.items) |*param| param.deinit(self.allocator);
            params.deinit(self.allocator);
        }

        const pn = self.namedCount(params_node);
        var i: u32 = 0;
        while (i < pn) : (i += 1) {
            var param = try self.lowerFunctionParam(self.namedChild(params_node, i));
            params.append(self.allocator, param) catch |err| {
                param.deinit(self.allocator);
                return err;
            };
        }

        var return_type: ?ast.TypeExpr = null;
        if (field(node, "return_type")) |type_node| {
            return_type = try self.lowerType(type_node);
        }
        errdefer {
            if (return_type) |*ty| ty.deinit(self.allocator);
        }

        const return_quantity: ?ast.Quantity = if (field(node, "return_quantity")) |quantity_node|
            try self.lowerQuantity(quantity_node)
        else
            null;

        var body = try self.lowerLastNamedChild(node);
        errdefer body.deinit(self.allocator);

        const owned_params = try params.toOwnedSlice(self.allocator);

        return .{
            .name = self.text(name_node),
            .params = owned_params,
            .body = body,
            .return_type = return_type,
            .return_quantity = return_quantity,
            .span = self.span(node),
        };
    }

    fn lowerLastNamedChild(self: *Lowerer, node: ts.TSNode) LowerError!ast.Expr {
        const n = self.namedCount(node);
        if (n == 0) return LowerError.MissingField;
        return self.lowerExpr(self.namedChild(node, n - 1));
    }

    fn lowerPattern(self: *Lowerer, node: ts.TSNode) LowerError!ast.Pattern {
        var current = node;
        if (std.mem.eql(u8, self.kind(current), "pattern") and self.namedCount(current) > 0) {
            current = self.namedChild(current, 0);
        }

        const k = self.kind(current);

        if (std.mem.eql(u8, k, "identifier") or
            std.mem.eql(u8, k, "type_name"))
        {
            return .{ .variable = self.text(current) };
        }

        if (std.mem.eql(u8, k, "ctor_pat")) {
            return self.lowerCtorPattern(current);
        }

        if (std.mem.eql(u8, k, "int")) {
            return .{ .int = try std.fmt.parseInt(i64, self.text(current), 0) };
        }

        if (std.mem.eql(u8, k, "float")) {
            return .{ .float = try std.fmt.parseFloat(f64, self.text(current)) };
        }

        if (std.mem.eql(u8, k, "str")) {
            const s = self.text(current);
            return .{
                .string = if (s.len >= 2) s[1 .. s.len - 1] else s,
            };
        }

        if (std.mem.eql(u8, k, "bool_lit")) {
            return .{ .boolean = std.mem.eql(u8, self.text(current), "true") };
        }

        if (std.mem.eql(u8, k, "_")) {
            return .wildcard;
        }

        return LowerError.UnsupportedNode;
    }

    fn lowerCtorPattern(self: *Lowerer, node: ts.TSNode) LowerError!ast.Pattern {
        const n = self.namedCount(node);
        if (n == 0) return LowerError.MissingField;

        const name = self.text(self.namedChild(node, 0));

        var args = std.ArrayListUnmanaged(ast.Pattern){};
        errdefer {
            for (args.items) |*a| a.deinit(self.allocator);
            args.deinit(self.allocator);
        }

        var i: u32 = 1;
        while (i < n) : (i += 1) {
            var arg = try self.lowerPattern(self.namedChild(node, i));
            args.append(self.allocator, arg) catch |err| {
                arg.deinit(self.allocator);
                return err;
            };
        }

        return .{
            .constructor = .{
                .name = name,
                .args = try args.toOwnedSlice(self.allocator),
            },
        };
    }

    fn lowerExprPtr(self: *Lowerer, node: ts.TSNode) LowerError!*ast.Expr {
        var expr = try self.lowerExpr(node);
        errdefer expr.deinit(self.allocator);

        const ptr = try self.allocator.create(ast.Expr);
        ptr.* = expr;
        return ptr;
    }

    fn lowerExpr(self: *Lowerer, node: ts.TSNode) LowerError!ast.Expr {
        const k = self.kind(node);

        if (std.mem.eql(u8, k, "identifier") or
            std.mem.eql(u8, k, "type_name"))
        {
            return .{ .identifier = self.text(node) };
        }

        if (std.mem.eql(u8, k, "int")) {
            return .{
                .int = try std.fmt.parseInt(i64, self.text(node), 0),
            };
        }

        if (std.mem.eql(u8, k, "float")) {
            return .{
                .float = try std.fmt.parseFloat(f64, self.text(node)),
            };
        }

        if (std.mem.eql(u8, k, "str")) {
            const s = self.text(node);
            return .{
                .string = if (s.len >= 2) s[1 .. s.len - 1] else s,
            };
        }

        if (std.mem.eql(u8, k, "bool_lit")) {
            return .{
                .boolean = std.mem.eql(u8, self.text(node), "true"),
            };
        }

        if (std.mem.eql(u8, k, "let_expr")) {
            const name_node = ts.ts_node_child_by_field_name(node, "name", 4);
            const value_node = ts.ts_node_child_by_field_name(node, "value", 5);
            const body_node = ts.ts_node_child_by_field_name(node, "body", 4);

            if (ts.ts_node_is_null(name_node) or
                ts.ts_node_is_null(value_node) or
                ts.ts_node_is_null(body_node))
            {
                return LowerError.MissingField;
            }

            const vp = try self.lowerExprPtr(value_node);
            errdefer {
                vp.deinit(self.allocator);
                self.allocator.destroy(vp);
            }

            const bp = try self.lowerExprPtr(body_node);

            return .{
                .let_bind = .{
                    .name = self.text(name_node),
                    .value = vp,
                    .body = bp,
                },
            };
        }

        if (std.mem.eql(u8, k, "if_expr")) {
            // if_expr : 3 named children (cond, then, else).
            // Les tokens `then` et `else` sont anonymes et ne comptent
            // pas dans namedCount — donc n = 3.
            if (self.namedCount(node) != 3) return LowerError.MissingField;

            const cp = try self.lowerExprPtr(self.namedChild(node, 0));
            errdefer {
                cp.deinit(self.allocator);
                self.allocator.destroy(cp);
            }

            const tp = try self.lowerExprPtr(self.namedChild(node, 1));
            errdefer {
                tp.deinit(self.allocator);
                self.allocator.destroy(tp);
            }

            const ep = try self.lowerExprPtr(self.namedChild(node, 2));

            return .{
                .if_expr = .{
                    .cond = cp,
                    .then_branch = tp,
                    .else_branch = ep,
                },
            };
        }

        if (std.mem.eql(u8, k, "paren_expr")) {
            if (self.namedCount(node) == 0) return LowerError.MissingField;

            const ptr = try self.lowerExprPtr(self.namedChild(node, 0));
            return .{ .parenthesized = ptr };
        }

        if (std.mem.eql(u8, k, "binary")) {
            return self.lowerBinary(node);
        }

        if (std.mem.eql(u8, k, "call") or
            std.mem.eql(u8, k, "app_expr"))
        {
            return self.lowerCallLike(node);
        }

        return LowerError.UnsupportedNode;
    }

    fn lowerBinary(self: *Lowerer, node: ts.TSNode) LowerError!ast.Expr {
        const lhs_node = ts.ts_node_child(node, 0);
        const op_node = ts.ts_node_child(node, 1);
        const rhs_node = ts.ts_node_child(node, 2);

        const lp = try self.lowerExprPtr(lhs_node);
        errdefer {
            lp.deinit(self.allocator);
            self.allocator.destroy(lp);
        }

        const rp = try self.lowerExprPtr(rhs_node);

        return .{
            .binary = .{
                .op = self.text(op_node),
                .lhs = lp,
                .rhs = rp,
            },
        };
    }

    fn lowerCallLike(self: *Lowerer, node: ts.TSNode) LowerError!ast.Expr {
        const n = self.namedCount(node);
        if (n == 0) return LowerError.MissingField;

        var children = std.ArrayListUnmanaged(ast.Expr){};
        errdefer {
            for (children.items) |*x| x.deinit(self.allocator);
            children.deinit(self.allocator);
        }

        var i: u32 = 0;
        while (i < n) : (i += 1) {
            var child = try self.lowerExpr(self.namedChild(node, i));
            children.append(self.allocator, child) catch |err| {
                child.deinit(self.allocator);
                return err;
            };
        }

        return .{
            .application = try children.toOwnedSlice(self.allocator),
        };
    }

    fn lowerType(self: *Lowerer, node: ts.TSNode) LowerError!ast.TypeExpr {
        const k = self.kind(node);

        if (std.mem.eql(u8, k, "type_ident") or
            std.mem.eql(u8, k, "prim_type") or
            std.mem.eql(u8, k, "type_name"))
        {
            return .{
                .named = self.text(node),
            };
        }

        if (std.mem.eql(u8, k, "identifier")) {
            return .{
                .named = self.text(node),
            };
        }

        if (std.mem.eql(u8, k, "generic_type") or
            std.mem.eql(u8, k, "applied_type"))
        {
            const n = self.namedCount(node);
            if (n == 0) return LowerError.MissingField;

            const name = self.text(self.namedChild(node, 0));
            var args = std.ArrayListUnmanaged(ast.TypeExpr){};

            errdefer {
                for (args.items) |*x| x.deinit(self.allocator);
                args.deinit(self.allocator);
            }

            var i: u32 = 1;
            while (i < n) : (i += 1) {
                var arg = try self.lowerType(self.namedChild(node, i));
                args.append(self.allocator, arg) catch |err| {
                    arg.deinit(self.allocator);
                    return err;
                };
            }

            if (std.mem.eql(u8, k, "generic_type")) {
                return .{
                    .generic = .{
                        .name = name,
                        .args = try args.toOwnedSlice(self.allocator),
                    },
                };
            }

            return .{
                .applied = .{
                    .name = name,
                    .args = try args.toOwnedSlice(self.allocator),
                },
            };
        }

        if (std.mem.eql(u8, k, "paren_type")) {
            if (self.namedCount(node) == 0) {
                return LowerError.MissingField;
            }

            return self.lowerType(
                self.namedChild(node, 0),
            );
        }

        if (std.mem.eql(u8, k, "arrow_type")) {
            var from = try self.lowerType(self.namedChild(node, 0));
            errdefer from.deinit(self.allocator);

            var to = try self.lowerType(self.namedChild(node, 1));
            errdefer to.deinit(self.allocator);

            const fp = try self.allocator.create(ast.TypeExpr);
            errdefer self.allocator.destroy(fp);

            const tp = try self.allocator.create(ast.TypeExpr);
            errdefer self.allocator.destroy(tp);

            fp.* = from;
            tp.* = to;

            return .{
                .arrow = .{
                    .from = fp,
                    .to = tp,
                },
            };
        }

        if (std.mem.eql(u8, k, "forall_type")) {
            const n = self.namedCount(node);
            if (n < 2) return LowerError.MissingField;

            var binders = std.ArrayListUnmanaged(ast.Binder){};

            errdefer {
                for (binders.items) |*b| b.deinit(self.allocator);
                binders.deinit(self.allocator);
            }

            var i: u32 = 0;
            while (i + 1 < n) : (i += 2) {
                const name = self.text(self.namedChild(node, i));
                var ty = try self.lowerType(self.namedChild(node, i + 1));
                binders.append(self.allocator, .{
                    .name = name,
                    .ty = ty,
                }) catch |err| {
                    ty.deinit(self.allocator);
                    return err;
                };
            }

            var body = try self.lowerType(self.namedChild(node, n - 1));
            errdefer body.deinit(self.allocator);

            const body_ptr = try self.allocator.create(ast.TypeExpr);
            errdefer self.allocator.destroy(body_ptr);

            const owned_binders = try binders.toOwnedSlice(self.allocator);
            body_ptr.* = body;

            return .{
                .forall = .{
                    .binders = owned_binders,
                    .body = body_ptr,
                },
            };
        }

        return LowerError.UnsupportedNode;
    }
};

// ─────────────────────────────────────────────────────────────
// Intégration Tree-sitter
// ─────────────────────────────────────────────────────────────

pub fn lowerSource(
    allocator: Allocator,
    source: []const u8,
) LowerError!ast.Ast {
    if (platform.target.is_wasm) return error.UnsupportedNode;
    if (source.len > 10 * 1024 * 1024 or source.len > std.math.maxInt(u32)) {
        return error.SourceTooLarge;
    }

    const parser = ts.ts_parser_new() orelse return error.ParserAllocationFailed;
    defer ts.ts_parser_delete(parser);

    if (!ts.ts_parser_set_language(parser, platform.tree_sitter_heaven())) {
        return error.GrammarUnavailable;
    }

    const tree = ts.ts_parser_parse_string(
        parser,
        null,
        source.ptr,
        @intCast(source.len),
    ) orelse return error.ParseFailed;
    defer ts.ts_tree_delete(tree);

    const root = ts.ts_tree_root_node(tree);
    if (ts.ts_node_has_error(root)) return error.InvalidSyntax;

    var lowerer = Lowerer.init(allocator, source);
    return lowerer.lower(root);
}

// ═══════════════════════════════════════════════════
// PONT EXPÉRIMENTAL : Tree-sitter → Expr.Store
// ═══════════════════════════════════════════════════

pub const LowerExprError = error{
    UnsupportedNode,
    InvalidLiteral,
    OutOfMemory,
};

pub fn lowerExprToStore(
    store: *core.Store,
    node: ts.TSNode,
    source: []const u8,
) LowerExprError!core.Id {
    const kind = std.mem.span(ts.ts_node_type(node));

    if (std.mem.eql(u8, kind, "ERROR")) {
        const child_count = ts.ts_node_named_child_count(node);
        if (child_count == 0) return LowerExprError.UnsupportedNode;

        // Cas spécial : identifier suivi de pattern (appel de fonction isolé comme f(x))
        if (child_count >= 2) {
            const first = ts.ts_node_named_child(node, 0);
            const second = ts.ts_node_named_child(node, 1);
            const first_kind = std.mem.span(ts.ts_node_type(first));
            const second_kind = std.mem.span(ts.ts_node_type(second));

            if (std.mem.eql(u8, first_kind, "identifier") and std.mem.eql(u8, second_kind, "pattern")) {
                const func_id = try lowerExprToStore(store, first, source);

                var args = std.ArrayListUnmanaged(core.Id){};
                defer args.deinit(store.allocator);

                // Extraire les arguments du pattern (ignorer "(" et ")")
                const pat_total = ts.ts_node_child_count(second);
                var k: u32 = 0;
                while (k < pat_total) : (k += 1) {
                    const sub = ts.ts_node_child(second, k);
                    const sub_kind = std.mem.span(ts.ts_node_type(sub));
                    if (!std.mem.eql(u8, sub_kind, "(") and !std.mem.eql(u8, sub_kind, ")")) {
                        const arg_id = try lowerExprToStore(store, sub, source);
                        try args.append(store.allocator, arg_id);
                    }
                }

                return store.apply(func_id, args.items) catch LowerExprError.OutOfMemory;
            }
        }

        // Cas par défaut : prendre le premier enfant nommé
        return lowerExprToStore(store, ts.ts_node_named_child(node, 0), source);
    }

    if (std.mem.eql(u8, kind, "pattern")) {
        const child_count = ts.ts_node_named_child_count(node);
        if (child_count > 0) {
            return lowerExprToStore(store, ts.ts_node_named_child(node, 0), source);
        }
        return LowerExprError.UnsupportedNode;
    }

    if (std.mem.eql(u8, kind, "simple_expr")) {
        const child_count = ts.ts_node_named_child_count(node);
        if (child_count > 0) {
            return lowerExprToStore(store, ts.ts_node_named_child(node, 0), source);
        }
        return LowerExprError.UnsupportedNode;
    }

    if (std.mem.eql(u8, kind, "identifier")) {
        const start = ts.ts_node_start_byte(node);
        const end = ts.ts_node_end_byte(node);
        return store.sym(source[start..end]) catch LowerExprError.OutOfMemory;
    }

    if (std.mem.eql(u8, kind, "int")) {
        const start = ts.ts_node_start_byte(node);
        const end = ts.ts_node_end_byte(node);
        const val = std.fmt.parseInt(i64, source[start..end], 10) catch return LowerExprError.InvalidLiteral;
        return store.int(val) catch LowerExprError.OutOfMemory;
    }


    if (std.mem.eql(u8, kind, "paren_expr")) {
        const n = ts.ts_node_named_child_count(node);
        if (n == 0) return LowerExprError.UnsupportedNode;
        return lowerExprToStore(store, ts.ts_node_named_child(node, 0), source);
    }

    if (std.mem.eql(u8, kind, "call") or std.mem.eql(u8, kind, "app_expr")) {
        const n = ts.ts_node_named_child_count(node);
        if (n == 0) return LowerExprError.UnsupportedNode;

        const func_node = ts.ts_node_named_child(node, 0);
        const func_id = try lowerExprToStore(store, func_node, source);

        var args = std.ArrayListUnmanaged(core.Id){};
        defer args.deinit(store.allocator);

        var j: u32 = 1;
        while (j < n) : (j += 1) {
            const arg_node = ts.ts_node_named_child(node, j);
            const arg_id = try lowerExprToStore(store, arg_node, source);
            try args.append(store.allocator, arg_id);
        }

        return store.apply(func_id, args.items) catch LowerExprError.OutOfMemory;
    }
    if (std.mem.eql(u8, kind, "binary")) {
        const lhs_node = ts.ts_node_child(node, 0);
        const op_node = ts.ts_node_child(node, 1);
        const rhs_node = ts.ts_node_child(node, 2);

        if (ts.ts_node_is_null(lhs_node) or ts.ts_node_is_null(op_node) or ts.ts_node_is_null(rhs_node)) {
            return LowerExprError.UnsupportedNode;
        }

        const left_id = try lowerExprToStore(store, lhs_node, source);
        const right_id = try lowerExprToStore(store, rhs_node, source);
        
        const op_start = ts.ts_node_start_byte(op_node);
        const op_end = ts.ts_node_end_byte(op_node);
        const op_str = source[op_start..op_end];

        return store.binop(op_str, left_id, right_id) catch LowerExprError.OutOfMemory;
    }

    if (std.mem.eql(u8, kind, "if_expr")) {
        // 3 named children : cond, then_branch, else_branch.
        // Les mots-cles `then` / `else` sont anonymes (non comptes).
        const n_if = ts.ts_node_named_child_count(node);
        if (n_if != 3) return LowerExprError.UnsupportedNode;
        const cond_id = try lowerExprToStore(store, ts.ts_node_named_child(node, 0), source);
        const then_id = try lowerExprToStore(store, ts.ts_node_named_child(node, 1), source);
        const else_id = try lowerExprToStore(store, ts.ts_node_named_child(node, 2), source);
        const if_sym = store.sym("if") catch return LowerExprError.OutOfMemory;
        return store.apply(if_sym, &.{ cond_id, then_id, else_id }) catch
            LowerExprError.OutOfMemory;
    }

    if (std.mem.eql(u8, kind, "let_expr")) {
        const name_node = ts.ts_node_child_by_field_name(node, "name", 4);
        const value_node = ts.ts_node_child_by_field_name(node, "value", 5);
        const body_node = ts.ts_node_child_by_field_name(node, "body", 4);

        if (ts.ts_node_is_null(name_node) or
            ts.ts_node_is_null(value_node) or
            ts.ts_node_is_null(body_node))
        {
            return LowerExprError.UnsupportedNode;
        }

        if (!std.mem.eql(u8, std.mem.span(ts.ts_node_type(name_node)), "identifier")) {
            return LowerExprError.UnsupportedNode;
        }

        const name_start = ts.ts_node_start_byte(name_node);
        const name_end = ts.ts_node_end_byte(name_node);
        const name_sym = store.interner.intern(source[name_start..name_end]) catch
            return LowerExprError.OutOfMemory;

        const value_id = try lowerExprToStore(store, value_node, source);
        const body_id = try lowerExprToStore(store, body_node, source);
        return store.bindSymWithBody(name_sym, value_id, body_id) catch
            LowerExprError.OutOfMemory;
    }

    if (std.mem.eql(u8, kind, "var_decl")) {
        const n = ts.ts_node_named_child_count(node);
        if (n < 2) return LowerExprError.UnsupportedNode;
        const name_node = ts.ts_node_named_child(node, 0);
        if (std.mem.eql(u8, std.mem.span(ts.ts_node_type(name_node)), "identifier") == false) return LowerExprError.UnsupportedNode;
        const name_start = ts.ts_node_start_byte(name_node);
        const name_end = ts.ts_node_end_byte(name_node);
        const name_sym = store.interner.intern(source[name_start..name_end]) catch return LowerExprError.OutOfMemory;
        
        const val_node = ts.ts_node_named_child(node, 1);
        const val_kind = std.mem.span(ts.ts_node_type(val_node));
        var actual_val_node = val_node;
        if (std.mem.eql(u8, val_kind, "app_expr") or std.mem.eql(u8, val_kind, "call")) {
            if (ts.ts_node_named_child_count(val_node) > 0) {
                actual_val_node = ts.ts_node_named_child(val_node, 0);
            }
        }
        const val_id = try lowerExprToStore(store, actual_val_node, source);
        return store.bindSym(name_sym, val_id) catch LowerExprError.OutOfMemory;
    }
    if (std.mem.eql(u8, kind, "lambda")) {
        const n = ts.ts_node_named_child_count(node);
        if (n < 2) return LowerExprError.UnsupportedNode;
        
        // Extraire le paramètre (child 0)
        const param_node = ts.ts_node_named_child(node, 0);
        if (std.mem.eql(u8, std.mem.span(ts.ts_node_type(param_node)), "identifier") == false) {
            return LowerExprError.UnsupportedNode;
        }
        const param_start = ts.ts_node_start_byte(param_node);
        const param_end = ts.ts_node_end_byte(param_node);
        const param_str = source[param_start..param_end];
        
        // Extraire le body (child 1)
        const body_node = ts.ts_node_named_child(node, 1);
        const body_id = try lowerExprToStore(store, body_node, source);
        
        // Créer le lambda (curryfication automatique pour multi-paramètres)
        return store.lambda(&.{param_str}, body_id) catch LowerExprError.OutOfMemory;
    }

    return LowerExprError.UnsupportedNode;
}

/// Helper pratique : parse la source et abaisse directement la première expression trouvée.
pub fn lowerExprSource(
    store: *core.Store,
    source: []const u8,
) LowerExprError!core.Id {
    if (platform.target.is_wasm) return LowerExprError.UnsupportedNode;
    
    const parser = ts.ts_parser_new();
    defer ts.ts_parser_delete(parser);
    _ = ts.ts_parser_set_language(parser, platform.tree_sitter_heaven());
    
    const tree = ts.ts_parser_parse_string(parser, null, source.ptr, @intCast(source.len));
    defer ts.ts_tree_delete(tree);
    const root = ts.ts_tree_root_node(tree);
    
    const n = ts.ts_node_named_child_count(root);
    if (n == 0) return LowerExprError.UnsupportedNode;
    
    // Cas spécial : let ... in body (var_decl suivi d'une expression)
    if (n >= 2) {
        const first = ts.ts_node_named_child(root, 0);
        const first_kind = std.mem.span(ts.ts_node_type(first));
        if (std.mem.eql(u8, first_kind, "var_decl")) {
            const bind_id = try lowerExprToStore(store, first, source);
            const body_id = try lowerExprToStore(store, ts.ts_node_named_child(root, 1), source);
            const bind_node = store.get(bind_id);
            const name_sym = bind_node.payload;
            const val_id = store.pool.items[bind_node.span_a.start];
            return store.bindSymWithBody(name_sym, val_id, body_id) catch LowerExprError.OutOfMemory;
        }
    }
    
    const expr_node = ts.ts_node_named_child(root, 0);
    return lowerExprToStore(store, expr_node, source);
}


test "lowerSource rejette une source syntaxiquement invalide" {
    try std.testing.expectError(
        error.InvalidSyntax,
        lowerSource(std.testing.allocator, "("),
    );
}
