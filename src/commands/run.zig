const std = @import("std");

/// Canonical source execution path: parse/lower to MIR, then run the MIR
/// interpreter. There is deliberately no AST-evaluator fallback.
pub fn runRun(alloc: std.mem.Allocator, args: []const []const u8) !void {
    if (args.len == 0) return error.ExecutionFailed;
    const qbe_cmd = @import("qbe_cmd.zig");
    try qbe_cmd.runRunMir(alloc, args[0]);
}

/// Temporary compatibility shim for callers that still pass the old flag.
/// Both branches execute the exact same MIR implementation.
pub fn runRunMirOpt(alloc: std.mem.Allocator, src_path: []const u8, _: bool) !void {
    const qbe_cmd = @import("qbe_cmd.zig");
    try qbe_cmd.runRunMir(alloc, src_path);
}
