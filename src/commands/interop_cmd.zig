//! CLI for backend-neutral interop contract generation.
const std = @import("std");
const codegen = @import("../backend/interop_codegen.zig");

pub fn run(allocator: std.mem.Allocator, args: []const []const u8) !void {
    if (args.len == 0 or std.mem.eql(u8, args[0], "help")) {
        std.debug.print(
            "Usage:\n  heaven interop validate <contract.json>\n  heaven interop emit-wit <contract.json> -o <contract.wit>\n  heaven interop import-wit <contract.wit> -o <contract.json>\n  heaven interop emit-c <contract.json> -o <contract.h>\n",
            .{},
        );
        return;
    }
    if (std.mem.eql(u8, args[0], "import-wit") and
        args.len == 4 and std.mem.eql(u8, args[2], "-o"))
    {
        const source = try std.fs.cwd().readFileAlloc(allocator, args[1], 1024 * 1024);
        defer allocator.free(source);
        const output = try codegen.importWit(allocator, source);
        defer allocator.free(output);
        try std.fs.cwd().writeFile(.{ .sub_path = args[3], .data = output });
        std.debug.print("[INTEROP] imported {s} -> {s}\\n", .{ args[1], args[3] });
        return;
    }
    if (std.mem.eql(u8, args[0], "validate") and args.len == 2) {
        const source = try std.fs.cwd().readFileAlloc(allocator, args[1], 1024 * 1024);
        defer allocator.free(source);
        try codegen.validate(allocator, source);
        std.debug.print("[INTEROP] valid contract: {s}\n", .{args[1]});
        return;
    }
    if ((std.mem.eql(u8, args[0], "emit-wit") or std.mem.eql(u8, args[0], "emit-c")) and
        args.len == 4 and std.mem.eql(u8, args[2], "-o"))
    {
        const source = try std.fs.cwd().readFileAlloc(allocator, args[1], 1024 * 1024);
        defer allocator.free(source);
        const output = if (std.mem.eql(u8, args[0], "emit-wit"))
            try codegen.emitWit(allocator, source)
        else
            try codegen.emitCHeader(allocator, source);
        defer allocator.free(output);
        try std.fs.cwd().writeFile(.{ .sub_path = args[3], .data = output });
        std.debug.print("[INTEROP] {s} -> {s}\n", .{ args[1], args[3] });
        return;
    }
    return error.InvalidInteropCommand;
}
