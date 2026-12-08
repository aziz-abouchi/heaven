const std = @import("std");
const platform = @import("platform");
const ts = platform.ts;
const syntax_lower = @import("syntax_lower");
const testing = std.testing;

const lower_mod = @import("syntax_lower");

test "syntax HIR — equation" {
    const source =
        "add zero n = n\n";

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(arena.allocator(), source);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .equation => |eq| {
            try testing.expectEqualStrings("add", eq.name);
            try testing.expectEqual(@as(usize, 2), eq.patterns.len);

            switch (eq.body) {
                .identifier => |name| {
                    try testing.expectEqualStrings("n", name);
                },
                else => return error.TestExpectedEqual,
            }
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — equation avec type de retour" {
    const source = "zero n -> Int = 0\n";

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(arena.allocator(), source);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .equation => |eq| {
            try testing.expectEqualStrings("zero", eq.name);
            try testing.expectEqual(@as(usize, 1), eq.patterns.len);

            try testing.expect(eq.return_type != null);
            switch (eq.return_type.?) {
                .named => |name| try testing.expectEqualStrings("Int", name),
                else => return error.TestExpectedEqual,
            }

            switch (eq.body) {
                .int => |value| try testing.expectEqual(@as(i64, 0), value),
                else => return error.TestExpectedEqual,
            }
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — equation avec garde et type de retour" {
    const source = "positive n | n > 0 -> Bool = true\n";

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(arena.allocator(), source);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .equation => |eq| {
            try testing.expectEqualStrings("positive", eq.name);
            try testing.expectEqual(@as(usize, 1), eq.patterns.len);

            try testing.expect(eq.guard != null);
            switch (eq.guard.?) {
                .binary => |guard| {
                    try testing.expectEqualStrings(">", guard.op);
                    switch (guard.lhs.*) {
                        .identifier => |name| try testing.expectEqualStrings("n", name),
                        else => return error.TestExpectedEqual,
                    }
                    switch (guard.rhs.*) {
                        .int => |value| try testing.expectEqual(@as(i64, 0), value),
                        else => return error.TestExpectedEqual,
                    }
                },
                else => return error.TestExpectedEqual,
            }

            try testing.expect(eq.return_type != null);
            switch (eq.return_type.?) {
                .named => |name| try testing.expectEqualStrings("Bool", name),
                else => return error.TestExpectedEqual,
            }

            switch (eq.body) {
                .boolean => |value| try testing.expect(value),
                else => return error.TestExpectedEqual,
            }
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — fonction avec type de retour" {
    const source = "fn zero(n: Int) -> Int = 0\n";

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(arena.allocator(), source);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .fn_decl => |function| {
            try testing.expectEqualStrings("zero", function.name);
            try testing.expectEqual(@as(usize, 1), function.params.len);
            try testing.expectEqualStrings("n", function.params[0].name);

            try testing.expect(function.return_type != null);
            switch (function.return_type.?) {
                .named => |name| try testing.expectEqualStrings("Int", name),
                else => return error.TestExpectedEqual,
            }

            switch (function.body) {
                .int => |value| try testing.expectEqual(@as(i64, 0), value),
                else => return error.TestExpectedEqual,
            }
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — data declaration" {
    const source =
        \\data Nat
        \\    = Zero
        \\    | Succ Nat
        \\
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(
        arena.allocator(),
        source,
    );
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .data_decl => |data| {
            try testing.expectEqualStrings("Nat", data.name);
            try testing.expectEqual(@as(usize, 2), data.constructors.len);

            try testing.expectEqualStrings(
                "Zero",
                data.constructors[0].name,
            );

            try testing.expectEqualStrings(
                "Succ",
                data.constructors[1].name,
            );

            try testing.expectEqual(
                @as(usize, 1),
                data.constructors[1].args.len,
            );
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — theorem" {
    const source =
        \\theorem add_zero :
        \\    forall (n : Nat). Eq<Add<n,Zero>, n>
        \\
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(
        arena.allocator(),
        source,
    );
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .theorem_decl => |thm| {
            try testing.expectEqualStrings(
                "add_zero",
                thm.name,
            );

            switch (thm.proposition) {
                .forall => |forall| {
                    try testing.expectEqual(
                        @as(usize, 1),
                        forall.binders.len,
                    );

                    try testing.expectEqualStrings(
                        "n",
                        forall.binders[0].name,
                    );
                },
                else => return error.TestExpectedEqual,
            }
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — vector literal" {
    // TODO: [lo-hi] n'est pas valide dans la grammaire Tree-sitter
    // (qui utilise `1..3` via la règle `range`, grammar.js:1608).
    //
    // De plus, même `1..3` n'est pas supporté par le pipeline HIR :
    //   - src/syntax/ast.zig : pas de variante Expr.range
    //   - src/syntax/lower.zig : pas de case .range dans lowerExpr
    //   - src/syntax/core_lower.zig : pas de case .range
    //
    // Les tags .vector_lit / .sum dans core/expr.zig concernent une
    // AUTRE voie (parser natif via nativeToSExpr), pas ce pipeline.
    //
    // Étapes pour lever ce skip :
    //   1. Ajouter Expr.range à ast.zig
    //   2. lower.zig : convertir le nœud Tree-sitter `range` en Expr.range
    //   3. core_lower.zig : Expr.range → apply(sym("range"), lo, hi)
    //   4. Changer la source du test en "let v = 1..3"

    if (true) return error.SkipZigTest;

    const source =
        "let v = [1-3]\n";

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(
        arena.allocator(),
        source,
    );
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .equation => |eq| {
            try testing.expectEqualStrings("v", eq.name);
            // Vérification que le corps est bien abaissé en expression vectorielle/liste
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — data generic" {
    const source =
        \\data Vec<n> = Nil | Cons n
        \\
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(arena.allocator(), source);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .data_decl => |data| {
            try testing.expectEqualStrings("Vec", data.name);
            try testing.expectEqual(@as(usize, 2), data.constructors.len);

            try testing.expectEqualStrings(
                "Nil",
                data.constructors[0].name,
            );

            try testing.expectEqualStrings(
                "Cons",
                data.constructors[1].name,
            );

            try testing.expectEqual(
                @as(usize, 1),
                data.constructors[1].args.len,
            );
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — recursive generic data" {
    const source =
        \\data List<a> = Nil | Cons a (List<a>)
        \\
    ;

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(arena.allocator(), source);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .data_decl => |data| {
            try testing.expectEqualStrings("List", data.name);
            try testing.expectEqual(@as(usize, 2), data.constructors.len);

            const cons = data.constructors[1];

            try testing.expectEqualStrings(
                "Cons",
                cons.name,
            );

            try testing.expectEqual(
                @as(usize, 2),
                cons.args.len,
            );
        },
        else => return error.TestExpectedEqual,
    }
}

test "pont expérimental : 'x + 1' vers Expr.Store" {
    var store = syntax_lower.core.Store.init(std.testing.allocator);
    defer store.deinit();

    const source = "x + 1";
    const parser = ts.ts_parser_new();
    defer ts.ts_parser_delete(parser);
    _ = ts.ts_parser_set_language(parser, platform.tree_sitter_heaven());
    
    const tree = ts.ts_parser_parse_string(parser, null, source.ptr, @intCast(source.len));
    defer ts.ts_tree_delete(tree);
    const root = ts.ts_tree_root_node(tree);
    const expr_node = ts.ts_node_named_child(root, 0);

    const expr_id = try syntax_lower.lowerExprToStore(&store, expr_node, source);

    const expected_x = try store.sym("x");
    const expected_1 = try store.int(1);
    const expected_id = try store.binop("+", expected_x, expected_1);

    try std.testing.expect(syntax_lower.core.structuralEql(&store, expr_id, expected_id));
    try store.assertCoreExpr(expr_id);
}

test "pont expérimental : 'let x = 1 in x' vers Expr.Store" {
    var store = syntax_lower.core.Store.init(std.testing.allocator);
    defer store.deinit();
    const source = "let x = 1 in x";
    const expr_id = try syntax_lower.lowerExprSource(&store, source);
    const expected_x_sym = try store.interner.intern("x");
    const expected_1 = try store.int(1);
    const expected_body = try store.sym("x");
    const expected_id = try store.bindSymWithBody(expected_x_sym, expected_1, expected_body);
    try std.testing.expect(syntax_lower.core.structuralEql(&store, expr_id, expected_id));
    try store.assertCoreExpr(expr_id);
}

test "lambda style classique" {
    var store = syntax_lower.core.Store.init(std.testing.allocator);
    defer store.deinit();

    const source = "\\x. x + 1";
    const expr_id = try syntax_lower.lowerExprSource(&store, source);

    const x_id = try store.sym("x");
    const one_id = try store.int(1);
    const body_id = try store.binop("+", x_id, one_id);
    const expected_id = try store.lambda(&.{"x"}, body_id);

    try std.testing.expect(syntax_lower.core.structuralEql(&store, expr_id, expected_id));
    try store.assertCoreExpr(expr_id);
}


test "syntax HIR — paramètres typés et quantifiés" {
    const source =
        "fn quantities(0 a: Int, 1 b: Bool, ω c: Int, linear d: Int, erased e: Type) -> Int = 0\n";

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(arena.allocator(), source);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .fn_decl => |function| {
            try testing.expectEqual(@as(usize, 5), function.params.len);

            const expected_names = [_][]const u8{ "a", "b", "c", "d", "e" };
            const expected_quantities = [_][]const u8{
                "zero", "one", "omega", "linear", "erased",
            };

            for (function.params, 0..) |param, i| {
                try testing.expectEqualStrings(expected_names[i], param.name);
                try testing.expect(param.quantity != null);
                try testing.expectEqualStrings(expected_quantities[i], @tagName(param.quantity.?));
                try testing.expect(param.ty != null);
            }

            switch (function.params[0].ty.?) {
                .named => |name| try testing.expectEqualStrings("Int", name),
                else => return error.TestExpectedEqual,
            }

            switch (function.params[4].ty.?) {
                .named => |name| try testing.expectEqualStrings("Type", name),
                else => return error.TestExpectedEqual,
            }
        },
        else => return error.TestExpectedEqual,
    }
}

test "syntax HIR — paramètre self" {
    const source = "fn method(self) -> Int = 0\n";

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var result = try lower_mod.lowerSource(arena.allocator(), source);
    defer result.deinit();

    try testing.expectEqual(@as(usize, 1), result.items.len);

    switch (result.items[0]) {
        .fn_decl => |function| {
            try testing.expectEqual(@as(usize, 1), function.params.len);
            try testing.expectEqualStrings("self", function.params[0].name);
            try testing.expect(function.params[0].quantity == null);
            try testing.expect(function.params[0].ty == null);
        },
        else => return error.TestExpectedEqual,
    }
}
