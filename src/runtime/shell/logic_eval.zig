const std = @import("std");
const Heaven = @import("heaven_expr").Heaven;

/// Reconstruit une commande shell dont le nom a été retiré par processLine.
pub fn evalPrefixed(
    allocator: std.mem.Allocator,
    heaven: *Heaven,
    command: []const u8,
    input: []const u8,
) ![]u8 {
    const source = try std.fmt.allocPrint(allocator, "{s} {s}", .{ command, input });
    defer allocator.free(source);
    return heaven.eval(source);
}

test "shell logic — préfixe fact/query et substitutions" {
    const allocator = std.testing.allocator;
    var heaven = try Heaven.init(allocator);
    defer heaven.deinit();

    const f1 = try evalPrefixed(allocator, heaven, "fact", "human socrate");
    defer allocator.free(f1);
    try std.testing.expect(std.mem.startsWith(u8, f1, "✓"));

    const f2 = try evalPrefixed(allocator, heaven, "fact", "human platon");
    defer allocator.free(f2);
    try std.testing.expect(std.mem.startsWith(u8, f2, "✓"));

    const q1_hole_id = heaven.hole_state.next_id;
    const q1 = try evalPrefixed(allocator, heaven, "query", "human _");
    defer allocator.free(q1);

    const socrate_binding = try std.fmt.allocPrint(
        allocator, "_{d} = socrate", .{q1_hole_id},
    );
    defer allocator.free(socrate_binding);
    const platon_binding = try std.fmt.allocPrint(
        allocator, "_{d} = platon", .{q1_hole_id},
    );
    defer allocator.free(platon_binding);

    try std.testing.expect(std.mem.indexOf(u8, q1, "2 solution") != null);
    try std.testing.expect(std.mem.indexOf(u8, q1, socrate_binding) != null);
    try std.testing.expect(std.mem.indexOf(u8, q1, platon_binding) != null);
    try std.testing.expectEqual(q1_hole_id + 1, heaven.hole_state.next_id);

    // Deux trous distincts à l'intérieur d'un terme composé.
    const fp = try evalPrefixed(allocator, heaven, "fact", "pairrel (pair a b)");
    defer allocator.free(fp);
    try std.testing.expect(std.mem.startsWith(u8, fp, "✓"));

    const pair_hole_start = heaven.hole_state.next_id;
    const qp = try evalPrefixed(allocator, heaven, "query", "pairrel (pair _ _)");
    defer allocator.free(qp);

    const pair_a = try std.fmt.allocPrint(
        allocator, "_{d} = a", .{pair_hole_start},
    );
    defer allocator.free(pair_a);
    const pair_b = try std.fmt.allocPrint(
        allocator, "_{d} = b", .{pair_hole_start + 1},
    );
    defer allocator.free(pair_b);

    try std.testing.expect(std.mem.indexOf(u8, qp, "1 solution") != null);
    try std.testing.expect(std.mem.indexOf(u8, qp, pair_a) != null);
    try std.testing.expect(std.mem.indexOf(u8, qp, pair_b) != null);
    try std.testing.expectEqual(pair_hole_start + 2, heaven.hole_state.next_id);

    // Un trou racine et un trou imbriqué doivent rester indépendants.
    const fm = try evalPrefixed(
        allocator, heaven, "fact", "mixed top (pair inner value)",
    );
    defer allocator.free(fm);
    try std.testing.expect(std.mem.startsWith(u8, fm, "✓"));

    const mixed_hole_start = heaven.hole_state.next_id;
    const qm = try evalPrefixed(
        allocator, heaven, "query", "mixed _ (pair _ value)",
    );
    defer allocator.free(qm);

    const mixed_top = try std.fmt.allocPrint(
        allocator, "_{d} = top", .{mixed_hole_start},
    );
    defer allocator.free(mixed_top);
    const mixed_inner = try std.fmt.allocPrint(
        allocator, "_{d} = inner", .{mixed_hole_start + 1},
    );
    defer allocator.free(mixed_inner);

    try std.testing.expect(std.mem.indexOf(u8, qm, "1 solution") != null);
    try std.testing.expect(std.mem.indexOf(u8, qm, mixed_top) != null);
    try std.testing.expect(std.mem.indexOf(u8, qm, mixed_inner) != null);
    try std.testing.expectEqual(mixed_hole_start + 2, heaven.hole_state.next_id);

    const q2 = try evalPrefixed(allocator, heaven, "query", "human socrate");
    defer allocator.free(q2);
    try std.testing.expect(std.mem.indexOf(u8, q2, "1 solution") != null);
    try std.testing.expect(std.mem.indexOf(u8, q2, "aucune association") != null);

    const q3 = try evalPrefixed(allocator, heaven, "query", "human _");
    defer allocator.free(q3);
    try std.testing.expect(std.mem.indexOf(u8, q3, "2 solution") != null);
}
