const std = @import("std");
fn powI64(base: i64, exponent: i64) i64 {
    if (exponent == 0) return 1;
    return base * powI64(base, exponent - 1);
}
pub fn main() !void {
    var buf: [32]u8 = undefined;
    const out = try std.fmt.bufPrint(&buf, "{d}\n", .{powI64(3, 30)});
    try std.fs.File.stdout().writeAll(out);
}
