const std = @import("std");
extern "c" fn puts(s: [*:0]const u8) c_int;

pub fn main() void {
    const n: usize = 1_000_000;
    const allocator = std.heap.page_allocator;
    const values = allocator.alloc(i64, n) catch @panic("allocation failed");
    defer allocator.free(values);

    const volatile_values: [*]volatile i64 = @ptrCast(values.ptr);
    for (0..n) |i| volatile_values[i] = @intCast(i);

    var sum: i64 = 0;
    for (0..n) |i| sum += volatile_values[i];

    var buffer: [64]u8 = undefined;
    const formatted = std.fmt.bufPrint(&buffer, "{d}", .{sum}) catch @panic("format failed");
    buffer[formatted.len] = 0;
    _ = puts(@ptrCast(&buffer));
}
