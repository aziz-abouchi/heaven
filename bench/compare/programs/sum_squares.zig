const std = @import("std");
pub fn main() !void {
    var n: i64 = 3_000_000;
    const n_ptr: *volatile i64 = &n;
    const count = n_ptr.*;
    var acc: i64 = 0;
    var i = count;
    while (i > 0) : (i -= 1) acc += i * i;
    var buffer: [32]u8 = undefined;
    const output = try std.fmt.bufPrint(&buffer, "{d}\n", .{acc});
    try std.fs.File.stdout().writeAll(output);
}
