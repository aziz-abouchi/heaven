const std = @import("std");
const cmd_list = @import("commands_list.zig");

/// Résolution d'une commande à partir de son nom et du préfixe éventuel ':'.
/// Les raccourcis sont volontairement réservés aux commandes préfixées.
pub fn matches(
    cmd: []const u8,
    had_colon: bool,
    definition: cmd_list.Command,
) bool {
    return std.mem.eql(u8, cmd, definition.name) or
        (had_colon and definition.shortcut != null and
        std.mem.eql(u8, cmd, definition.shortcut.?));
}

/// Résolution indépendante du Shell, utile aux tests et aux outils.
pub fn resolve(cmd: []const u8, had_colon: bool) ?cmd_list.Command {
    for (cmd_list.commands) |definition| {
        if (matches(cmd, had_colon, definition)) return definition;
    }
    return null;
}

test "dispatch: noms complets fact et query" {
    const fact = resolve("fact", false).?;
    try std.testing.expectEqualStrings("exprFact", fact.method);
    try std.testing.expectEqual(cmd_list.CommandTag.fact, fact.tag);

    const query = resolve("query", false).?;
    try std.testing.expectEqualStrings("exprQuery", query.method);
    try std.testing.expectEqual(cmd_list.CommandTag.query, query.tag);
}

test "dispatch: raccourci fact réservé au préfixe colon" {
    try std.testing.expect(resolve("f", false) == null);

    const fact = resolve("f", true).?;
    try std.testing.expectEqualStrings("fact", fact.name);
    try std.testing.expectEqualStrings("exprFact", fact.method);
}

test "dispatch: une définition f reste une expression Heaven" {
    // processLine transmet "f" au résolveur sans préfixe colon.
    // Le raccourci ne doit donc pas intercepter "f x = ...".
    try std.testing.expect(resolve("f", false) == null);
}

test "dispatch: noms complets acceptés avec ou sans colon" {
    try std.testing.expect(resolve("fact", true) != null);
    try std.testing.expect(resolve("query", true) != null);
}
