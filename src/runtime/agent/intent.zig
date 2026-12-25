//! Deterministic, deliberately small natural-language intent parser.
//! This is a safe fast path, not a general language-understanding claim.

const std = @import("std");
const artifact = @import("../../core/artifact.zig");

pub const Operation = enum(u8) { simplify };
pub const Language = enum(u8) { french, english };

pub const Intent = struct {
    operation: Operation,
    language: Language,
    expression: []const u8,

    pub fn toArtifact(self: Intent) artifact.Artifact {
        return .{
            .kind = .intention,
            .schema_version = 1,
            .payload = self.expression,
            .semantic_profile = "heaven.intent.simplify/v1",
            .origin = .{ .source = "agent.deterministic-parser" },
            .status = .proposed,
            .epistemic = .heuristic,
        };
    }
};

/// Recognizes explicit "simplifie <expr>", "simplifier <expr>" and
/// "simplify <expr>". The returned expression borrows from prompt.
pub fn parse(prompt: []const u8) ?Intent {
    const markers = [_]struct { text: []const u8, language: Language }{
        .{ .text = "simplifie", .language = .french },
        .{ .text = "simplifier", .language = .french },
        .{ .text = "simplify", .language = .english },
    };
    for (markers) |marker| {
        if (findWordIgnoreCase(prompt, marker.text)) |match| {
            if (!allowedPrefix(prompt[0..match.start])) continue;
            const expression = trimExpression(prompt[match.end..]);
            if (expression.len == 0) return null;
            return .{ .operation = .simplify, .language = marker.language, .expression = expression };
        }
    }
    return null;
}

const WordMatch = struct { start: usize, end: usize };

fn findWordIgnoreCase(input: []const u8, word: []const u8) ?WordMatch {
    var offset: usize = 0;
    while (offset + word.len <= input.len) {
        if (std.ascii.eqlIgnoreCase(input[offset .. offset + word.len], word)) {
            const before_ok = offset == 0 or !isWordByte(input[offset - 1]);
            const after = offset + word.len;
            const after_ok = after == input.len or !isWordByte(input[after]);
            if (before_ok and after_ok) return .{ .start = offset, .end = after };
        }
        offset += 1;
    }
    return null;
}

fn allowedPrefix(raw: []const u8) bool {
    const prefix = std.mem.trim(u8, raw, " \t\r\n,");
    if (prefix.len == 0) return true;
    const allowed = [_][]const u8{
        "peux-tu", "peux tu", "pourrais-tu", "pourrais tu",
        "please", "can you", "could you",
    };
    for (allowed) |candidate| {
        if (std.ascii.eqlIgnoreCase(prefix, candidate)) return true;
    }
    return false;
}

fn isWordByte(byte: u8) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '_';
}

fn trimExpression(raw: []const u8) []const u8 {
    var value = std.mem.trim(u8, raw, " \t\r\n:=,");
    while (value.len > 0 and (value[value.len - 1] == '?' or value[value.len - 1] == '!' or value[value.len - 1] == '.')) {
        value = value[0 .. value.len - 1];
        while (value.len > 0 and (value[value.len - 1] == ' ' or value[value.len - 1] == '\t' or value[value.len - 1] == '\r' or value[value.len - 1] == '\n')) {
            value = value[0 .. value.len - 1];
        }
    }
    return value;
}

test "French and English simplify requests produce typed intents" {
    const french = parse("Peux-tu simplifier (x + 0) ?") orelse return error.ExpectedIntent;
    try std.testing.expectEqual(Operation.simplify, french.operation);
    try std.testing.expectEqual(Language.french, french.language);
    try std.testing.expectEqualStrings("(x + 0)", french.expression);

    const english = parse("Please SIMPLIFY x + 0.") orelse return error.ExpectedIntent;
    try std.testing.expectEqual(Language.english, english.language);
    try std.testing.expectEqualStrings("x + 0", english.expression);
}

test "intent artifact records a proposal and preserves the exact expression" {
    const parsed = parse("simplifie a * (b + c)") orelse return error.ExpectedIntent;
    const value = parsed.toArtifact();
    try value.validate();
    try std.testing.expectEqual(artifact.Kind.intention, value.kind);
    try std.testing.expectEqual(artifact.Status.proposed, value.status);
    try std.testing.expectEqual(artifact.EpistemicLevel.heuristic, value.epistemic);
    try std.testing.expectEqualStrings("a * (b + c)", value.payload);
}

test "unrecognized or empty simplify requests are not guessed" {
    try std.testing.expect(parse("explique la distributivité") == null);
    try std.testing.expect(parse("peux-tu simplifier ?") == null);
    try std.testing.expect(parse("the word simplifier is interesting") == null);
}
