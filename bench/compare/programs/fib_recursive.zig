const std = @import("std");
fn fib(n: u64) u64 {
    if (n < 2) return n;
    return fib(n - 1) + fib(n - 2);
}
pub fn main() void {
    var buf: [32]u8 = undefined;
    const out = std.fmt.bufPrint(&buf, "{d}\n", .{fib(30)}) catch return;
    std.fs.File.stdout().writeAll(out) catch return;
}
