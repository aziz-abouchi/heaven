const std = @import("std");
pub fn main() !void {
    const n: usize = 1_000_000;
    const allocator = std.heap.page_allocator;
    const values = try allocator.alloc(i64, n);
    defer allocator.free(values);
    for (values, 0..) |*value, i| value.* = @intCast(i);
    var sum: i64 = 0;
    for (values) |value| sum += value;
    var buf: [32]u8 = undefined;
    const out = try std.fmt.bufPrint(&buf, "{d}\n", .{sum});
    try std.fs.File.stdout().writeAll(out);
}
