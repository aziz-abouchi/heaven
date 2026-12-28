const std = @import("std");
extern "c" fn puts(s: [*:0]const u8) c_int;

export var workload_n: i64 = 3_000_000;

noinline fn sumSquares(n: i64) i64 {
    var acc: i64 = 0;
    var i = n;
    while (i > 0) : (i -= 1) acc += i * i;
    return acc;
}

pub fn main() void {
    const n = @as(*volatile i64, @ptrCast(&workload_n)).*;
    var acc: i64 = 0;
    var offset: i64 = 0;
    while (offset < 16) : (offset += 2)
        acc += sumSquares(n - offset) - sumSquares(n - offset - 1);

    var buffer: [64]u8 = undefined;
    const formatted = std.fmt.bufPrint(&buffer, "{d}", .{acc}) catch @panic("format failed");
    buffer[formatted.len] = 0;
    _ = puts(@ptrCast(&buffer));
}
