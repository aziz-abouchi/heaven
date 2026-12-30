const std = @import("std");
const ast = @import("ast.zig");
const typechecker = @import("typechecker.zig");

pub const ConversionError = error{
    TypeInferenceFailed,
    OutOfMemory,
    ReductionLimitExceeded,
} || typechecker.TypeError;

pub const Conversion = struct {
    allocator: std.mem.Allocator,
    tc: *typechecker.TypeChecker,

    pub fn init(allocator: std.mem.Allocator, tc: *typechecker.TypeChecker) Conversion {
        return .{
            .allocator = allocator,
            .tc = tc,
        };
    }

    /// Maximum number of visited terms/contractions per side. The kernel
    /// prototype is deliberately fuel-bounded: malformed or non-normalizing
    /// input fails closed instead of looping forever.
    pub const DEFAULT_REDUCTION_FUEL: usize = 100_000;

    /// Checks definitional equality after full beta normalization.
    /// Proof irrelevance is not definitional equality: distinct identity
    /// proofs remain distinct unless a future kernel rule proves otherwise.
    pub fn areEqual(self: *Conversion, t1: ast.Term, t2: ast.Term) ConversionError!bool {
        var left_fuel = DEFAULT_REDUCTION_FUEL;
        var right_fuel = DEFAULT_REDUCTION_FUEL;
        const left = try self.normalizeBeta(t1, &left_fuel);
        const right = try self.normalizeBeta(t2, &right_fuel);
        return self.alphaBetaEqual(left, right);
    }

    fn allocTermPtr(self: *Conversion, term: ast.Term) ConversionError!*const ast.Term {
        const ptr = try self.allocator.create(ast.Term);
        ptr.* = term;
        return ptr;
    }

    fn consumeFuel(fuel: *usize) ConversionError!void {
        if (fuel.* == 0) return error.ReductionLimitExceeded;
        fuel.* -= 1;
    }

    /// Leftmost-outermost head reduction. It contracts an application before
    /// normalizing its argument, so (fun _ => value) divergent_arg can reduce.
    fn normalizeHead(self: *Conversion, term: ast.Term, fuel: *usize) ConversionError!ast.Term {
        try consumeFuel(fuel);
        return switch (term) {
            .app => |application| {
                const func = try self.normalizeHead(application.func.*, fuel);
                switch (func) {
                    .lambda => |lambda| {
                        const contracted = try self.tc.substituteTop(lambda.body.*, application.arg.*, 0);
                        return self.normalizeHead(contracted, fuel);
                    },
                    else => {
                        const func_ptr = try self.allocTermPtr(func);
                        const arg_ptr = try self.allocTermPtr(application.arg.*);
                        return .{ .app = .{ .func = func_ptr, .arg = arg_ptr } };
                    },
                }
            },
            else => term,
        };
    }

    /// Computes a full beta-normal form over the current CIC term language.
    /// This is a bounded prototype reducer, not yet a complete CIC conversion
    /// procedure (delta/iota/eta and universe constraints remain separate).
    fn normalizeBeta(self: *Conversion, term: ast.Term, fuel: *usize) ConversionError!ast.Term {
        try consumeFuel(fuel);
        const head = try self.normalizeHead(term, fuel);
        return switch (head) {
            .sort, .variable => head,
            .pi => |pi| .{ .pi = .{
                .name = pi.name,
                .domain = try self.allocTermPtr(try self.normalizeBeta(pi.domain.*, fuel)),
                .codomain = try self.allocTermPtr(try self.normalizeBeta(pi.codomain.*, fuel)),
            } },
            .lambda => |lambda| .{ .lambda = .{
                .name = lambda.name,
                .domain = try self.allocTermPtr(try self.normalizeBeta(lambda.domain.*, fuel)),
                .body = try self.allocTermPtr(try self.normalizeBeta(lambda.body.*, fuel)),
            } },
            .app => |application| .{ .app = .{
                .func = try self.allocTermPtr(try self.normalizeBeta(application.func.*, fuel)),
                .arg = try self.allocTermPtr(try self.normalizeBeta(application.arg.*, fuel)),
            } },
            .quot => |quot| .{ .quot = .{
                .type_a = try self.allocTermPtr(try self.normalizeBeta(quot.type_a.*, fuel)),
                .relation_r = try self.allocTermPtr(try self.normalizeBeta(quot.relation_r.*, fuel)),
            } },
            .class => |class| .{ .class = .{
                .quot_type = try self.allocTermPtr(try self.normalizeBeta(class.quot_type.*, fuel)),
                .element = try self.allocTermPtr(try self.normalizeBeta(class.element.*, fuel)),
            } },
            .lift => |lift| .{ .lift = .{
                .quot_type = try self.allocTermPtr(try self.normalizeBeta(lift.quot_type.*, fuel)),
                .target_b = try self.allocTermPtr(try self.normalizeBeta(lift.target_b.*, fuel)),
                .func_f = try self.allocTermPtr(try self.normalizeBeta(lift.func_f.*, fuel)),
                .proof = try self.allocTermPtr(try self.normalizeBeta(lift.proof.*, fuel)),
            } },
            .eq => |equality| .{ .eq = .{
                .type_a = try self.allocTermPtr(try self.normalizeBeta(equality.type_a.*, fuel)),
                .lhs = try self.allocTermPtr(try self.normalizeBeta(equality.lhs.*, fuel)),
                .rhs = try self.allocTermPtr(try self.normalizeBeta(equality.rhs.*, fuel)),
            } },
            .refl => |reflexivity| .{ .refl = .{
                .type_a = try self.allocTermPtr(try self.normalizeBeta(reflexivity.type_a.*, fuel)),
                .element = try self.allocTermPtr(try self.normalizeBeta(reflexivity.element.*, fuel)),
            } },
        };
    }

    fn alphaBetaEqual(self: *Conversion, t1: ast.Term, t2: ast.Term) ConversionError!bool {
        return switch (t1) {
            .sort => |s1| switch (t2) {
                .sort => |s2| self.sortsEqual(s1, s2),
                else => false,
            },
            .variable => |v1| switch (t2) {
                .variable => |v2| v1 == v2,
                else => false,
            },
            .pi => |p1| switch (t2) {
                .pi => |p2| (try self.alphaBetaEqual(p1.domain.*, p2.domain.*)) and
                    (try self.alphaBetaEqual(p1.codomain.*, p2.codomain.*)),
                else => false,
            },
            .lambda => |l1| switch (t2) {
                .lambda => |l2| (try self.alphaBetaEqual(l1.domain.*, l2.domain.*)) and
                    (try self.alphaBetaEqual(l1.body.*, l2.body.*)),
                else => false,
            },
            .app => |a1| switch (t2) {
                .app => |a2| (try self.alphaBetaEqual(a1.func.*, a2.func.*)) and
                    (try self.alphaBetaEqual(a1.arg.*, a2.arg.*)),
                else => false,
            },
            .quot => |q1| switch (t2) {
                .quot => |q2| (try self.alphaBetaEqual(q1.type_a.*, q2.type_a.*)) and
                    (try self.alphaBetaEqual(q1.relation_r.*, q2.relation_r.*)),
                else => false,
            },
            .class => |c1| switch (t2) {
                .class => |c2| (try self.alphaBetaEqual(c1.quot_type.*, c2.quot_type.*)) and
                    (try self.alphaBetaEqual(c1.element.*, c2.element.*)),
                else => false,
            },
            .lift => |l1| switch (t2) {
                .lift => |l2| (try self.alphaBetaEqual(l1.quot_type.*, l2.quot_type.*)) and
                    (try self.alphaBetaEqual(l1.target_b.*, l2.target_b.*)) and
                    (try self.alphaBetaEqual(l1.func_f.*, l2.func_f.*)) and
                    (try self.alphaBetaEqual(l1.proof.*, l2.proof.*)),
                else => false,
            },
            .eq => |e1| switch (t2) {
                .eq => |e2| (try self.alphaBetaEqual(e1.type_a.*, e2.type_a.*)) and
                    (try self.alphaBetaEqual(e1.lhs.*, e2.lhs.*)) and
                    (try self.alphaBetaEqual(e1.rhs.*, e2.rhs.*)),
                else => false,
            },
            .refl => |r1| switch (t2) {
                .refl => |r2| (try self.alphaBetaEqual(r1.type_a.*, r2.type_a.*)) and
                    (try self.alphaBetaEqual(r1.element.*, r2.element.*)),
                else => false,
            },
        };
    }

    fn sortsEqual(self: *Conversion, s1: ast.Sort, s2: ast.Sort) bool {
        _ = self;
        return switch (s1) {
            .prop => s2 == .prop,
            .type_sort => |l1| switch (s2) {
                .prop => false,
                .type_sort => |l2| universeLevelsEqual(l1, l2),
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
            .max => |m| universeLevelsEqual(m.a.*, b.max.a.*) and universeLevelsEqual(m.b.*, b.max.b.*),
        };
    }

    pub fn reduceIota(self: *Conversion, term: ast.Term) ConversionError!ast.Term {
        return switch (term) {
            .app => |a| {
                const fn_red = try self.reduceIota(a.func.*);
                const arg_red = try self.reduceIota(a.arg.*);

                // Attrape l'application : lift(A, R, B, f, p) (class(x)) -> f(x)
                switch (fn_red) {
                    .lift => |l| switch (arg_red) {
                        .class => |c| {
                            const app_term = try self.allocator.create(ast.Term);
                            errdefer self.allocator.destroy(app_term);
                            const arg_ptr = try self.allocator.create(ast.Term);
                            app_term.* = l.func_f.*;
                            arg_ptr.* = c.element.*;

                            return ast.Term{
                                .app = .{
                                    .func = app_term,
                                    .arg = arg_ptr,
                                },
                            };
                        },
                        else => {},
                    },
                    else => {},
                }

                const func_ptr = try self.allocator.create(ast.Term);
                errdefer self.allocator.destroy(func_ptr);
                const arg_ptr = try self.allocator.create(ast.Term);
                func_ptr.* = fn_red;
                arg_ptr.* = arg_red;
                return ast.Term{ .app = .{ .func = func_ptr, .arg = arg_ptr } };
            },
            .class => |c| {
                const elem_red = try self.reduceIota(c.element.*);
                const elem_ptr = try self.allocator.create(ast.Term);
                elem_ptr.* = elem_red;
                return ast.Term{ .class = .{ .quot_type = c.quot_type, .element = elem_ptr } };
            },
            .lift => |l| {
                const func_red = try self.reduceIota(l.func_f.*);
                const func_ptr = try self.allocator.create(ast.Term);
                func_ptr.* = func_red;
                return ast.Term{
                    .lift = .{
                        .quot_type = l.quot_type,
                        .target_b = l.target_b,
                        .func_f = func_ptr,
                        .proof = l.proof, // La preuve n'a pas besoin d'être réduite (Proof Irrelevance)
                    },
                };
            },
            else => term,
        };
    }
};


fn allocTerm(allocator: std.mem.Allocator, term: ast.Term) !*const ast.Term {
    const ptr = try allocator.create(ast.Term);
    ptr.* = term;
    return ptr;
}

test "kernel conversion beta reduces identity applications" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var tc = typechecker.TypeChecker.init(allocator);
    defer tc.deinit();
    var conversion = Conversion.init(allocator, &tc);

    const type0 = ast.Term{ .sort = .{ .type_sort = .{ .concrete = 0 } } };
    const domain = try allocTerm(allocator, type0);
    const variable0 = try allocTerm(allocator, .{ .variable = 0 });
    const identity = try allocTerm(allocator, .{ .lambda = .{
        .name = "x",
        .domain = domain,
        .body = variable0,
    } });
    const argument = try allocTerm(allocator, type0);
    const applied = ast.Term{ .app = .{ .func = identity, .arg = argument } };

    try std.testing.expect(try conversion.areEqual(applied, type0));
}

test "kernel beta substitution avoids capture under nested binders" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var tc = typechecker.TypeChecker.init(allocator);
    defer tc.deinit();
    var conversion = Conversion.init(allocator, &tc);

    const type0 = ast.Term{ .sort = .{ .type_sort = .{ .concrete = 0 } } };
    const domain = try allocTerm(allocator, type0);
    const inner_domain = try allocTerm(allocator, type0);
    const variable1 = try allocTerm(allocator, .{ .variable = 1 });
    const inner_lambda = try allocTerm(allocator, .{ .lambda = .{
        .name = "y",
        .domain = inner_domain,
        .body = variable1,
    } });
    const outer_lambda = try allocTerm(allocator, .{ .lambda = .{
        .name = "x",
        .domain = domain,
        .body = inner_lambda,
    } });
    const free_variable = try allocTerm(allocator, .{ .variable = 0 });
    const applied = ast.Term{ .app = .{ .func = outer_lambda, .arg = free_variable } };

    const expected_domain = try allocTerm(allocator, type0);
    const expected_body = try allocTerm(allocator, .{ .variable = 1 });
    const expected = ast.Term{ .lambda = .{
        .name = "z",
        .domain = expected_domain,
        .body = expected_body,
    } };

    try std.testing.expect(try conversion.areEqual(applied, expected));
}

test "kernel beta conversion fails closed when reduction fuel is exhausted" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var tc = typechecker.TypeChecker.init(allocator);
    defer tc.deinit();
    var conversion = Conversion.init(allocator, &tc);

    const type0 = try allocTerm(allocator, .{ .sort = .{ .type_sort = .{ .concrete = 0 } } });
    const variable0 = try allocTerm(allocator, .{ .variable = 0 });
    const self_apply = try allocTerm(allocator, .{ .app = .{ .func = variable0, .arg = variable0 } });
    const omega_fn = try allocTerm(allocator, .{ .lambda = .{
        .name = "x",
        .domain = type0,
        .body = self_apply,
    } });
    const omega = ast.Term{ .app = .{ .func = omega_fn, .arg = omega_fn } };

    try std.testing.expectError(error.ReductionLimitExceeded, conversion.areEqual(omega, omega));
}
