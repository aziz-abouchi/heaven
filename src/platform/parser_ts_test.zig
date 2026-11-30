const std = @import("std");
const parser_ts = @import("parser_ts");
const Matrix = parser_ts.shell_parser_types.Matrix;

fn findSyntax(node: *const Matrix, wanted: []const u8) ?*const Matrix {
    if (node.syntax_kind) |kind| {
        if (std.mem.eql(u8, kind, wanted)) return node;
    }

    var i: usize = 0;
    while (i < node.allChildCount()) : (i += 1) {
        if (node.allChild(i)) |child| {
            if (findSyntax(child, wanted)) |found| return found;
        }
    }
    return null;
}

test "Tree-sitter Heaven preserves fields and anonymous tokens" {
    const source = "fn add(x: Int, y: Int) = x + y";

    var parser = try parser_ts.ShellParser.init(std.testing.allocator);
    defer parser.deinit();

    const root = try parser.parse(source);

    const fn_node = findSyntax(&root, "fn_decl") orelse
        return error.MissingFunctionDeclaration;

    const name = fn_node.childByField("name") orelse
        return error.MissingNameField;
    try std.testing.expectEqualStrings("add", name.text.?);

    const params = fn_node.childByField("params") orelse
        return error.MissingParamsField;

    try std.testing.expectEqual(@as(usize, 5), params.allChildCount());

    const expected_tokens = [_][]const u8{ "(", ",", ")" };
    const token_indices = [_]usize{ 0, 2, 4 };

    for (expected_tokens, token_indices) |expected, index| {
        const token = params.allChild(index) orelse
            return error.MissingParameterToken;
        try std.testing.expectEqualStrings(expected, token.text.?);
        try std.testing.expect(!token.is_named);
    }

    const binary = findSyntax(fn_node, "binary") orelse
        return error.MissingBinaryExpression;
    try std.testing.expectEqual(@as(usize, 3), binary.allChildCount());

    const plus = binary.allChild(1) orelse
        return error.MissingPlusToken;
    try std.testing.expectEqualStrings("+", plus.text.?);
    try std.testing.expect(!plus.is_named);
}
