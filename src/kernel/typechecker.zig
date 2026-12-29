const std = @import("std");
const ast = @import("ast.zig");
const termsStructurallyEqual = ast.termsStructurallyEqual;

pub const TypeError = error{
    NotAType,
    TypeMismatch,
    UnboundVariable,
    OutOfMemory,
    UnsupportedUniverseLevel,
    UniverseLevelOverflow,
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
                .type_sort => |l2| blk: {
                    if (universeLevelsEqual(l1, l2)) break :blk true;
                    const c1 = l1.getConcrete() orelse break :blk false;
                    const c2 = l2.getConcrete() orelse break :blk false;
                    break :blk c1 <= c2;
                },
            },
        };
    }

    fn universeLevelsEqual(a: ast.UniverseLevel, b: ast.UniverseLevel) bool {
        if (a.getConcrete()) |left| {
            if (b.getConcrete()) |right| return left == right;
        }
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            .concrete => |level| level == b.concrete,
            .max => |m| universeLevelsEqual(m.a.*, b.max.a.*) and
                universeLevelsEqual(m.b.*, b.max.b.*),
        };
    }

    pub fn infer(self: *TypeChecker, term: ast.Term) TypeError!ast.Term {
        return switch (term) {
            .sort => |s| switch (s) {
                .prop => ast.Term{ .sort = .{ .type_sort = .{ .concrete = 0 } } }, // Prop : Type_0
                .type_sort => |l| switch (l) {
                    .concrete => |c| ast.Term{ .sort = .{ .type_sort = .{ .concrete = std.math.add(u32, c, 1) catch return TypeError.UniverseLevelOverflow } } }, // Type_i : Type_{i+1}
                    // The AST has no successor constructor for symbolic levels.
                    // Refuse to approximate max(u,v)+1 by a fixed universe.
                    .max => return TypeError.UnsupportedUniverseLevel,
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
                errdefer self.allocator.destroy(dom_ptr);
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
                        _ = try self.infer(a.arg.*);
                        return p.codomain.*;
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
                errdefer self.allocator.destroy(domain_ptr);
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


test "kernel - symbolic universe comparisons fail closed" {
    const allocator = std.testing.allocator;
    var tc = TypeChecker.init(allocator);
    defer tc.deinit();

    const u = ast.UniverseLevel{ .concrete = 2 };
    const v = ast.UniverseLevel{ .concrete = 3 };
    const high = ast.UniverseLevel{ .concrete = 5 };
    const max_uv = ast.UniverseLevel{ .max = .{ .a = &u, .b = &v } };
    const max_vu = ast.UniverseLevel{ .max = .{ .a = &v, .b = &u } };
    const max_high = ast.UniverseLevel{ .max = .{ .a = &high, .b = &v } };

    // max is commutative at the level of its computed universe value.
    try std.testing.expect(tc.checkSortLeq(.{ .type_sort = max_uv }, .{ .type_sort = max_vu }));
    try std.testing.expect(!tc.checkSortLeq(.{ .type_sort = max_high }, .{ .type_sort = max_uv }));
    try std.testing.expect(tc.checkSortLeq(.{ .type_sort = max_uv }, .{ .type_sort = .{ .concrete = 4 } }));
}

test "kernel - symbolic universe successor is rejected instead of approximated" {
    const allocator = std.testing.allocator;
    var tc = TypeChecker.init(allocator);
    defer tc.deinit();

    const u = ast.UniverseLevel{ .concrete = 0 };
    const v = ast.UniverseLevel{ .concrete = 1 };
    const symbolic = ast.UniverseLevel{ .max = .{ .a = &u, .b = &v } };
    try std.testing.expectError(TypeError.UnsupportedUniverseLevel, tc.infer(.{ .sort = .{ .type_sort = symbolic } }));
}

test "kernel - concrete universe successor rejects overflow" {
    const allocator = std.testing.allocator;
    var tc = TypeChecker.init(allocator);
    defer tc.deinit();

    try std.testing.expectError(TypeError.UniverseLevelOverflow, tc.infer(.{ .sort = .{ .type_sort = .{ .concrete = std.math.maxInt(u32) } } }));
}
