// HEAVEN:process — extraction process (refactor plateforme)
const std = @import("std");

pub const ProcessResult = struct {
    /// Preserve the complete host process exit status.
    exit_code: u32,
};

fn resultFromTerm(term: std.process.Child.Term) ProcessResult {
    return switch (term) {
        .Exited => |code| .{ .exit_code = code },
        else => .{ .exit_code = 1 },
    };
}

pub fn spawnProcess(alloc: std.mem.Allocator, argv: []const []const u8) !ProcessResult {
    var child = std.process.Child.init(argv, alloc);
    const term = try child.spawnAndWait();
    return resultFromTerm(term);
}

test "process exit status preserves values above 255" {
    const term: std.process.Child.Term = .{ .Exited = 256 };
    const result = resultFromTerm(term);
    try std.testing.expectEqual(@as(u32, 256), result.exit_code);
}

test "non-exited process termination remains a failure" {
    const term: std.process.Child.Term = .{ .Unknown = 9 };
    const result = resultFromTerm(term);
    try std.testing.expectEqual(@as(u32, 1), result.exit_code);
}
