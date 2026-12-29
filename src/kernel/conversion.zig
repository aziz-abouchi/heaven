const std = @import("std");
const ast = @import("ast.zig");
const typechecker = @import("typechecker.zig");

pub const ConversionError = error{
    TypeInferenceFailed,
    OutOfMemory,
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

    /// Vérifie l'égalité définitionnelle t1 == t2
    pub fn areEqual(self: *Conversion, t1: ast.Term, t2: ast.Term) ConversionError!bool {
        // Proof irrelevance is not definitional equality. In particular,
        // identifying arbitrary inhabitants of Prop would collapse distinct
        // identity proofs and silently introduce UIP-like behavior.
        return self.alphaBetaEqual(t1, t2);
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
            else => false,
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
            .max => |m| universeLevelsEqual(m.a.*, b.max.a.*) and
                universeLevelsEqual(m.b.*, b.max.b.*),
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
