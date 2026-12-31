// HEAVEN:process — extraction process (refactor plateforme)
const std = @import("std");

pub const ProcessResult = struct {
    /// Preserve the complete host process exit status.
    /// POSIX shells expose 0..255; other hosts may expose a wider value.
    exit_code: u32,
};

fn exited(code: u32) ProcessResult {
    return .{ .exit_code = code };
}

pub fn spawnProcess(alloc: std.mem.Allocator, argv: []const []const u8) !ProcessResult {
    var child = std.process.Child.init(argv, alloc);
    const term = try child.spawnAndWait();
    return switch (term) {
        .Exited => |code| exited(code),
        else => exited(1),
    };
}

test "process exit status is not truncated to eight bits" {
    try std.testing.expectEqual(@as(u32, 256), exited(256).exit_code);
    try std.testing.expectEqual(std.math.maxInt(u32), exited(std.math.maxInt(u32)).exit_code);
}
