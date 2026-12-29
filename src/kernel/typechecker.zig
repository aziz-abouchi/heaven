const std = @import("std");
const ast = @import("ast.zig");
const termsStructurallyEqual = ast.termsStructurallyEqual;

pub const TypeError = error{
    NotAType,
    TypeMismatch,
    UnboundVariable,
    OutOfMemory,
    TermIndexOverflow,
};

pub const Context = std.ArrayList(ast.Term);

pub const TypeChecker = struct {
    allocator: std.mem.Allocator,
    context: Context,

    pub fn init(allocator: std.mem.Allocator) TypeChecker {
        return .{
            .allocator = allocator,
            .context = .{},
        };
    }

    pub fn deinit(self: *TypeChecker) void {
        self.context.deinit(self.allocator);
    }

    pub fn inferSort(self: *TypeChecker, term: ast.Term) TypeError!ast.Sort {
        const inferred = try self.infer(term);
        return switch (inferred) {
            .sort => |s| s,
            else => TypeError.NotAType,
        };
    }

    pub fn inferPi(self: *TypeChecker, domain: ast.Term, codomain_body: ast.Term) TypeError!ast.Sort {
        const sort_a = try self.inferSort(domain);

        try self.context.append(self.allocator, domain);
        defer _ = self.context.pop();

        const sort_b = try self.inferSort(codomain_body);

        return switch (sort_b) {
            // Imprédicativité : (A : Type_i) -> (B : Prop) est dans Prop
            .prop => ast.Sort.prop,
            .type_sort => |lvl_b| switch (sort_a) {
                .prop => ast.Sort{ .type_sort = lvl_b },
                .type_sort => |lvl_a| ast.Sort{
                    .type_sort = lvl_a.maxWith(lvl_b, self.allocator) catch return TypeError.OutOfMemory,
                },
            },
        };
    }

    pub fn checkSortLeq(self: *TypeChecker, sub: ast.Sort, super: ast.Sort) bool {
        _ = self;
        return switch (sub) {
            .prop => true, // Prop <= Type_i
            .type_sort => |l1| switch (super) {
                .prop => false,
                .type_sort => |l2| {
                    const c1 = l1.getConcrete() orelse 0;
                    const c2 = l2.getConcrete() orelse 0;
                    return c1 <= c2;
                },
            },
        };
    }

    fn allocTermPtr(self: *TypeChecker, term: ast.Term) TypeError!*const ast.Term {
        const ptr = try self.allocator.create(ast.Term);
        ptr.* = term;
        return ptr;
    }

    /// Shift free De Bruijn indices at or above cutoff upward by amount.
    fn shiftUp(self: *TypeChecker, term: ast.Term, cutoff: usize, amount: usize) TypeError!ast.Term {
        return switch (term) {
            .variable => |idx| if (idx >= cutoff)
                ast.Term{ .variable = std.math.add(usize, idx, amount) catch return TypeError.TermIndexOverflow }
            else
                term,
            .sort => term,
            .pi => |p| blk: {
                const domain = try self.shiftUp(p.domain.*, cutoff, amount);
                const codomain = try self.shiftUp(p.codomain.*, std.math.add(usize, cutoff, 1) catch return TypeError.TermIndexOverflow, amount);
                if (termsStructurallyEqual(domain, p.domain.*) and termsStructurallyEqual(codomain, p.codomain.*)) break :blk term;
                break :blk ast.Term{ .pi = .{ .name = p.name, .domain = try self.allocTermPtr(domain), .codomain = try self.allocTermPtr(codomain) } };
            },
            .lambda => |l| blk: {
                const domain = try self.shiftUp(l.domain.*, cutoff, amount);
                const body = try self.shiftUp(l.body.*, std.math.add(usize, cutoff, 1) catch return TypeError.TermIndexOverflow, amount);
                if (termsStructurallyEqual(domain, l.domain.*) and termsStructurallyEqual(body, l.body.*)) break :blk term;
                break :blk ast.Term{ .lambda = .{ .name = l.name, .domain = try self.allocTermPtr(domain), .body = try self.allocTermPtr(body) } };
            },
            .app => |a| blk: {
                const func = try self.shiftUp(a.func.*, cutoff, amount);
                const arg = try self.shiftUp(a.arg.*, cutoff, amount);
                if (termsStructurallyEqual(func, a.func.*) and termsStructurallyEqual(arg, a.arg.*)) break :blk term;
                break :blk ast.Term{ .app = .{ .func = try self.allocTermPtr(func), .arg = try self.allocTermPtr(arg) } };
            },
            .quot => |q| blk: {
                const type_a = try self.shiftUp(q.type_a.*, cutoff, amount);
                const relation = try self.shiftUp(q.relation_r.*, cutoff, amount);
                if (termsStructurallyEqual(type_a, q.type_a.*) and termsStructurallyEqual(relation, q.relation_r.*)) break :blk term;
                break :blk ast.Term{ .quot = .{ .type_a = try self.allocTermPtr(type_a), .relation_r = try self.allocTermPtr(relation) } };
            },
            .class => |cl| blk: {
                const quot_type = try self.shiftUp(cl.quot_type.*, cutoff, amount);
                const element = try self.shiftUp(cl.element.*, cutoff, amount);
                if (termsStructurallyEqual(quot_type, cl.quot_type.*) and termsStructurallyEqual(element, cl.element.*)) break :blk term;
                break :blk ast.Term{ .class = .{ .quot_type = try self.allocTermPtr(quot_type), .element = try self.allocTermPtr(element) } };
            },
            .lift => |l| blk: {
                const quot_type = try self.shiftUp(l.quot_type.*, cutoff, amount);
                const target_b = try self.shiftUp(l.target_b.*, cutoff, amount);
                const func_f = try self.shiftUp(l.func_f.*, cutoff, amount);
                const proof = try self.shiftUp(l.proof.*, cutoff, amount);
                if (termsStructurallyEqual(quot_type, l.quot_type.*) and termsStructurallyEqual(target_b, l.target_b.*) and termsStructurallyEqual(func_f, l.func_f.*) and termsStructurallyEqual(proof, l.proof.*)) break :blk term;
                break :blk ast.Term{ .lift = .{ .quot_type = try self.allocTermPtr(quot_type), .target_b = try self.allocTermPtr(target_b), .func_f = try self.allocTermPtr(func_f), .proof = try self.allocTermPtr(proof) } };
            },
            .eq => |e| blk: {
                const type_a = try self.shiftUp(e.type_a.*, cutoff, amount);
                const lhs = try self.shiftUp(e.lhs.*, cutoff, amount);
                const rhs = try self.shiftUp(e.rhs.*, cutoff, amount);
                if (termsStructurallyEqual(type_a, e.type_a.*) and termsStructurallyEqual(lhs, e.lhs.*) and termsStructurallyEqual(rhs, e.rhs.*)) break :blk term;
                break :blk ast.Term{ .eq = .{ .type_a = try self.allocTermPtr(type_a), .lhs = try self.allocTermPtr(lhs), .rhs = try self.allocTermPtr(rhs) } };
            },
            .refl => |r| blk: {
                const type_a = try self.shiftUp(r.type_a.*, cutoff, amount);
                const element = try self.shiftUp(r.element.*, cutoff, amount);
                if (termsStructurallyEqual(type_a, r.type_a.*) and termsStructurallyEqual(element, r.element.*)) break :blk term;
                break :blk ast.Term{ .refl = .{ .type_a = try self.allocTermPtr(type_a), .element = try self.allocTermPtr(element) } };
            },
        };
    }

    /// Substitute the argument for the binder at de Bruijn index zero.
    /// The depth parameter tracks nested binders in the codomain.
    fn substituteTop(self: *TypeChecker, term: ast.Term, replacement: ast.Term, depth: usize) TypeError!ast.Term {
        return switch (term) {
            .variable => |idx| blk: {
                if (idx == depth) break :blk try self.shiftUp(replacement, 0, depth);
                if (idx > depth) break :blk ast.Term{ .variable = idx - 1 };
                break :blk term;
            },
            .sort => term,
            .pi => |p| blk: {
                const domain = try self.substituteTop(p.domain.*, replacement, depth);
                const next_depth = std.math.add(usize, depth, 1) catch return TypeError.TermIndexOverflow;
                const codomain = try self.substituteTop(p.codomain.*, replacement, next_depth);
                if (termsStructurallyEqual(domain, p.domain.*) and termsStructurallyEqual(codomain, p.codomain.*)) break :blk term;
                break :blk ast.Term{ .pi = .{ .name = p.name, .domain = try self.allocTermPtr(domain), .codomain = try self.allocTermPtr(codomain) } };
            },
            .lambda => |l| blk: {
                const domain = try self.substituteTop(l.domain.*, replacement, depth);
                const next_depth = std.math.add(usize, depth, 1) catch return TypeError.TermIndexOverflow;
                const body = try self.substituteTop(l.body.*, replacement, next_depth);
                if (termsStructurallyEqual(domain, l.domain.*) and termsStructurallyEqual(body, l.body.*)) break :blk term;
                break :blk ast.Term{ .lambda = .{ .name = l.name, .domain = try self.allocTermPtr(domain), .body = try self.allocTermPtr(body) } };
            },
            .app => |a| blk: {
                const func = try self.substituteTop(a.func.*, replacement, depth);
                const arg = try self.substituteTop(a.arg.*, replacement, depth);
                if (termsStructurallyEqual(func, a.func.*) and termsStructurallyEqual(arg, a.arg.*)) break :blk term;
                break :blk ast.Term{ .app = .{ .func = try self.allocTermPtr(func), .arg = try self.allocTermPtr(arg) } };
            },
            .quot => |q| blk: {
                const type_a = try self.substituteTop(q.type_a.*, replacement, depth);
                const relation = try self.substituteTop(q.relation_r.*, replacement, depth);
                if (termsStructurallyEqual(type_a, q.type_a.*) and termsStructurallyEqual(relation, q.relation_r.*)) break :blk term;
                break :blk ast.Term{ .quot = .{ .type_a = try self.allocTermPtr(type_a), .relation_r = try self.allocTermPtr(relation) } };
            },
            .class => |cl| blk: {
                const quot_type = try self.substituteTop(cl.quot_type.*, replacement, depth);
                const element = try self.substituteTop(cl.element.*, replacement, depth);
                if (termsStructurallyEqual(quot_type, cl.quot_type.*) and termsStructurallyEqual(element, cl.element.*)) break :blk term;
                break :blk ast.Term{ .class = .{ .quot_type = try self.allocTermPtr(quot_type), .element = try self.allocTermPtr(element) } };
            },
            .lift => |l| blk: {
                const quot_type = try self.substituteTop(l.quot_type.*, replacement, depth);
                const target_b = try self.substituteTop(l.target_b.*, replacement, depth);
                const func_f = try self.substituteTop(l.func_f.*, replacement, depth);
                const proof = try self.substituteTop(l.proof.*, replacement, depth);
                if (termsStructurallyEqual(quot_type, l.quot_type.*) and termsStructurallyEqual(target_b, l.target_b.*) and termsStructurallyEqual(func_f, l.func_f.*) and termsStructurallyEqual(proof, l.proof.*)) break :blk term;
                break :blk ast.Term{ .lift = .{ .quot_type = try self.allocTermPtr(quot_type), .target_b = try self.allocTermPtr(target_b), .func_f = try self.allocTermPtr(func_f), .proof = try self.allocTermPtr(proof) } };
            },
            .eq => |e| blk: {
                const type_a = try self.substituteTop(e.type_a.*, replacement, depth);
                const lhs = try self.substituteTop(e.lhs.*, replacement, depth);
                const rhs = try self.substituteTop(e.rhs.*, replacement, depth);
                if (termsStructurallyEqual(type_a, e.type_a.*) and termsStructurallyEqual(lhs, e.lhs.*) and termsStructurallyEqual(rhs, e.rhs.*)) break :blk term;
                break :blk ast.Term{ .eq = .{ .type_a = try self.allocTermPtr(type_a), .lhs = try self.allocTermPtr(lhs), .rhs = try self.allocTermPtr(rhs) } };
            },
            .refl => |r| blk: {
                const type_a = try self.substituteTop(r.type_a.*, replacement, depth);
                const element = try self.substituteTop(r.element.*, replacement, depth);
                if (termsStructurallyEqual(type_a, r.type_a.*) and termsStructurallyEqual(element, r.element.*)) break :blk term;
                break :blk ast.Term{ .refl = .{ .type_a = try self.allocTermPtr(type_a), .element = try self.allocTermPtr(element) } };
            },
        };
    }

    pub fn infer(self: *TypeChecker, term: ast.Term) TypeError!ast.Term {
        return switch (term) {
            .sort => |s| switch (s) {
                .prop => ast.Term{ .sort = .{ .type_sort = .{ .concrete = 0 } } }, // Prop : Type_0
                .type_sort => |l| switch (l) {
                    .concrete => |c| ast.Term{ .sort = .{ .type_sort = .{ .concrete = c + 1 } } }, // Type_i : Type_{i+1}
                    .max => ast.Term{ .sort = .{ .type_sort = .{ .concrete = 1 } } },
                },
            },
            .variable => |idx| {
                if (idx >= self.context.items.len) return TypeError.UnboundVariable;
                return self.context.items[self.context.items.len - 1 - idx];
            },
            .pi => |p| {
                const sort_res = try self.inferPi(p.domain.*, p.codomain.*);
                return ast.Term{ .sort = sort_res };
            },
            .lambda => |l| {
                _ = try self.inferSort(l.domain.*);

                try self.context.append(self.allocator, l.domain.*);
                defer _ = self.context.pop();

                const body_type = try self.infer(l.body.*);

                const dom_ptr = try self.allocator.create(ast.Term);
                const body_type_ptr = try self.allocator.create(ast.Term);
                dom_ptr.* = l.domain.*;
                body_type_ptr.* = body_type;

                return ast.Term{
                    .pi = .{
                        .name = l.name,
                        .domain = dom_ptr,
                        .codomain = body_type_ptr,
                    },
                };
            },
            .app => |a| {
                const fn_type = try self.infer(a.func.*);
                switch (fn_type) {
                    .pi => |p| {
                        const arg_type = try self.infer(a.arg.*);
                        // This prototype currently uses structural equality as a
                        // conservative conversion check. It must not accept an
                        // argument merely because it is itself well-typed.
                        if (!termsStructurallyEqual(arg_type, p.domain.*))
                            return TypeError.TypeMismatch;
                        // Π-elimination is dependent: substitute the actual
                        // argument for de Bruijn variable 0 in the codomain.
                        return self.substituteTop(p.codomain.*, a.arg.*, 0);
                    },
                    else => return TypeError.TypeMismatch,
                }
            },
            .quot => |q| {
                // 1. A doit être dans Type_i
                const sort_a = try self.inferSort(q.type_a.*);
                // 2. R doit être de type A -> A -> Prop
                _ = try self.infer(q.relation_r.*);
                return ast.Term{ .sort = sort_a };
            },
            .class => |c| {
                const quot_type = try self.infer(c.quot_type.*);
                switch (quot_type) {
                    .quot => return c.quot_type.*,
                    else => return TypeError.TypeMismatch,
                }
            },
            .lift => |l| {
                // lift renvoie la fonction Quot(A, R) -> B
                const domain_ptr = try self.allocator.create(ast.Term);
                const codomain_ptr = try self.allocator.create(ast.Term);
                domain_ptr.* = l.quot_type.*;
                codomain_ptr.* = l.target_b.*;

                return ast.Term{
                    .pi = .{
                        .name = "q",
                        .domain = domain_ptr,
                        .codomain = codomain_ptr,
                    },
                };
            },
            // Γ ⊢ A : Sort u   Γ ⊢ a : A   Γ ⊢ b : A
            // ────────────────────────────────────────
            // Γ ⊢ Eq A a b : Prop
            .eq => |e| {
                _ = try self.inferSort(e.type_a.*);
                const ty_lhs = try self.infer(e.lhs.*); // doit réussir et donner A
                const ty_rhs = try self.infer(e.rhs.*); // idem
                // Version minimale : égalité structurelle des types inférés vs A.
                // Raffinée en étape 2 quand la conversion (β+ι) sera branchée.
                if (!termsStructurallyEqual(ty_lhs, e.type_a.*) or
                    !termsStructurallyEqual(ty_rhs, e.type_a.*))
                    return TypeError.TypeMismatch;
                return ast.Term{ .sort = .prop };
            },

            // Γ ⊢ A : Sort u   Γ ⊢ a : A
            // ────────────────────────────
            // Γ ⊢ refl A a : Eq A a a
            .refl => |r| {
                _ = try self.inferSort(r.type_a.*);
                const ty = try self.infer(r.element.*);
                if (!termsStructurallyEqual(ty, r.type_a.*))
                    return TypeError.TypeMismatch;
                return ast.Term{ .eq = .{
                    .type_a = r.type_a,
                    .lhs = r.element,
                    .rhs = r.element,
                } };
            },
        };
    }
};

test "kernel - refl typechecks to Eq A a a" {
    const allocator = std.testing.allocator;
    var tc = TypeChecker.init(allocator);
    defer tc.deinit();

    const type_0 = ast.Term{ .sort = .{ .type_sort = .{ .concrete = 0 } } };
    const elem = ast.Term{ .variable = 0 };

    // Contexte : variable 0 est de type Type_0
    try tc.context.append(allocator, type_0);

    const refl_term = ast.Term{ .refl = .{ .type_a = &type_0, .element = &elem } };
    const ty = try tc.infer(refl_term);

    switch (ty) {
        .eq => |e| {
            // Eq A a a : lhs et rhs sont tous deux l'élément
            try std.testing.expect(ast.termsStructurallyEqual(e.lhs.*, elem));
            try std.testing.expect(ast.termsStructurallyEqual(e.rhs.*, elem));
            try std.testing.expect(ast.termsStructurallyEqual(e.type_a.*, type_0));
        },
        else => return error.TestUnexpectedResult,
    }
}


test "kernel - dependent application checks the domain and substitutes the argument" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());

    const type_zero = ast.Term{ .sort = .{ .type_sort = .{ .concrete = 0 } } };
    const binder = ast.Term{ .variable = 0 };
    const pi_type = ast.Term{ .pi = .{
        .name = "A",
        .domain = &type_zero,
        .codomain = &binder,
    } };
    try tc.context.append(tc.allocator, pi_type);

    const function = ast.Term{ .variable = 0 };
    const argument = ast.Term{ .sort = .prop };
    const application = ast.Term{ .app = .{ .func = &function, .arg = &argument } };
    const inferred = try tc.infer(application);
    try std.testing.expect(ast.termsStructurallyEqual(inferred, argument));
}

test "kernel - dependent application rejects an argument with the wrong domain" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());

    const type_zero = ast.Term{ .sort = .{ .type_sort = .{ .concrete = 0 } } };
    const binder = ast.Term{ .variable = 0 };
    const pi_type = ast.Term{ .pi = .{
        .name = "A",
        .domain = &type_zero,
        .codomain = &binder,
    } };
    try tc.context.append(tc.allocator, pi_type);

    const function = ast.Term{ .variable = 0 };
    const wrong_argument = type_zero; // Its inferred type is Type_1, not Type_0.
    const application = ast.Term{ .app = .{ .func = &function, .arg = &wrong_argument } };
    try std.testing.expectError(TypeError.TypeMismatch, tc.infer(application));
}


test "kernel - dependent substitution shifts free variables under nested binders" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());

    const type_zero = ast.Term{ .sort = .{ .type_sort = .{ .concrete = 0 } } };
    const outer_binder = ast.Term{ .variable = 1 };
    const inner_pi = ast.Term{ .pi = .{
        .name = "y",
        .domain = &type_zero,
        .codomain = &outer_binder,
    } };
    const function_type = ast.Term{ .pi = .{
        .name = "A",
        .domain = &type_zero,
        .codomain = &inner_pi,
    } };

    // Context order: x : Type_0, f : Π A : Type_0. Π y : Type_0. A
    try tc.context.append(tc.allocator, type_zero);
    try tc.context.append(tc.allocator, function_type);

    const function = ast.Term{ .variable = 0 };
    const argument = ast.Term{ .variable = 1 };
    const application = ast.Term{ .app = .{ .func = &function, .arg = &argument } };
    const inferred = try tc.infer(application);

    switch (inferred) {
        .pi => |result_pi| {
            try std.testing.expect(ast.termsStructurallyEqual(result_pi.domain.*, type_zero));
            try std.testing.expect(ast.termsStructurallyEqual(result_pi.codomain.*, .{ .variable = 2 }));
        },
        else => return error.TestUnexpectedResult,
    }
}


test "kernel - de Bruijn shiftUp satisfies bounded index property" {
    // Deterministic bounded corpus: every index/cutoff/amount triple in the
    // selected finite domain is checked against the arithmetic specification.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());

    for (0..12) |idx| {
        for (0..8) |cutoff| {
            for (0..5) |amount| {
                const input = ast.Term{ .variable = idx };
                const actual = try tc.shiftUp(input, cutoff, amount);
                const expected_index = if (idx >= cutoff)
                    try std.math.add(usize, idx, amount)
                else
                    idx;
                try std.testing.expect(ast.termsStructurallyEqual(
                    actual,
                    .{ .variable = expected_index },
                ));
            }
        }
    }
}

test "kernel - top substitution satisfies bounded de Bruijn index property" {
    // Reference rule for substitution at binder depth d:
    // i < d  => i
    // i = d  => shift(replacement, d)
    // i > d  => i - 1
    // The replacement is a free variable, so shifting has a closed-form oracle.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());

    const replacement_index: usize = 3;
    const replacement = ast.Term{ .variable = replacement_index };

    for (0..10) |idx| {
        for (0..7) |depth| {
            const input = ast.Term{ .variable = idx };
            const actual = try tc.substituteTop(input, replacement, depth);
            const expected_index = if (idx < depth)
                idx
            else if (idx == depth)
                replacement_index + depth
            else
                idx - 1;
            try std.testing.expect(ast.termsStructurallyEqual(
                actual,
                .{ .variable = expected_index },
            ));
        }
    }
}

test "kernel - de Bruijn shifting rejects index overflow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());

    const input = ast.Term{ .variable = std.math.maxInt(usize) };
    try std.testing.expectError(
        TypeError.TermIndexOverflow,
        tc.shiftUp(input, 0, 1),
    );
}

test "kernel - top substitution rejects replacement shift overflow" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tc = TypeChecker.init(arena.allocator());

    const input = ast.Term{ .variable = 1 };
    const replacement = ast.Term{ .variable = std.math.maxInt(usize) };
    try std.testing.expectError(
        TypeError.TermIndexOverflow,
        tc.substituteTop(input, replacement, 1),
    );
}
