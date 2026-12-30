const std = @import("std");

/// Canonical execution path: source -> shared MIR lowering -> MIR interpreter.
/// The AST evaluator remains available only through the private --eval-file
/// entry point used as a differential test oracle.
pub fn runRun(alloc: std.mem.Allocator, src_path: []const u8) !void {
    const qbe_cmd = @import("qbe_cmd.zig");
    try qbe_cmd.runRunMir(alloc, src_path);
}
