const std = @import("std");
extern "c" fn puts(s: [*:0]const u8) c_int;

pub fn main() void {
    const n: i64 = 3_000_000;
    var acc: i64 = 0;
    var i = n;
    while (i > 0) : (i -= 1) acc += i * i;

    var buffer: [64]u8 = undefined;
    const formatted = std.fmt.bufPrint(&buffer, "{d}", .{acc}) catch @panic("format failed");
    buffer[formatted.len] = 0;
    _ = puts(@ptrCast(&buffer));
}
