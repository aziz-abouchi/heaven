const std = @import("std");
pub fn main() !void {
    const n: usize = 1_000_000;
    const allocator = std.heap.page_allocator;
    const values = try allocator.alloc(i64, n);
    defer allocator.free(values);
    const volatile_values: [*]volatile i64 = @ptrCast(values.ptr);
    for (0..n) |i| volatile_values[i] = @intCast(i);
    var sum: i64 = 0;
    for (0..n) |i| sum += volatile_values[i];
    var buffer: [32]u8 = undefined;
    const output = try std.fmt.bufPrint(&buffer, "{d}\n", .{sum});
    try std.fs.File.stdout().writeAll(output);
}
