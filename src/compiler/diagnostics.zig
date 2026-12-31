const std = @import("std");
const platform = @import("platform");

pub const Severity = enum {
    err,
    warning,
    info,
    hint,
};

pub const Position = struct {
    line: u32,
    col: u32,
};

pub const Diagnostic = struct {
    severity: Severity,
    start: Position,
    end: Position,
    message: []const u8,
    source: []const u8 = "heaven",
    /// Stable machine-readable diagnostic identifier (for CI, LSP and Hab).
    code: []const u8 = "E0000",
    /// Concrete next step; null means that no safe suggestion is known.
    help: ?[]const u8 = null,
};

pub const DiagnosticList = struct {
    items: std.ArrayListUnmanaged(Diagnostic) = .{},
    allocator: std.mem.Allocator,
    /// Set when memory pressure prevents recording a diagnostic. Never silently hide it.
    allocation_failed: bool = false,

    pub fn init(allocator: std.mem.Allocator) DiagnosticList {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *DiagnosticList) void {
        self.items.deinit(self.allocator);
    }

    fn append(self: *DiagnosticList, diagnostic: Diagnostic) void {
        self.items.append(self.allocator, diagnostic) catch {
            self.allocation_failed = true;
        };
    }

    pub fn err(self: *DiagnosticList, line: u32, col: u32, msg: []const u8) void {
        self.errDetailed(line, col, line, col, "E0000", msg, null);
    }

    pub fn errDetailed(
        self: *DiagnosticList,
        start_line: u32,
        start_col: u32,
        end_line: u32,
        end_col: u32,
        code: []const u8,
        msg: []const u8,
        help: ?[]const u8,
    ) void {
        self.append(.{
            .severity = .err,
            .start = .{ .line = start_line, .col = start_col },
            .end = .{ .line = end_line, .col = end_col },
            .message = msg,
            .code = code,
            .help = help,
        });
    }

    pub fn warn(self: *DiagnosticList, line: u32, col: u32, msg: []const u8) void {
        self.warnDetailed(line, col, line, col, "W0000", msg, null);
    }

    pub fn warnDetailed(
        self: *DiagnosticList,
        start_line: u32,
        start_col: u32,
        end_line: u32,
        end_col: u32,
        code: []const u8,
        msg: []const u8,
        help: ?[]const u8,
    ) void {
        self.append(.{
            .severity = .warning,
            .start = .{ .line = start_line, .col = start_col },
            .end = .{ .line = end_line, .col = end_col },
            .message = msg,
            .code = code,
            .help = help,
        });
    }

    pub fn print(self: *const DiagnosticList, file_path: []const u8) void {
        if (self.allocation_failed) {
            platform.debug.print("{s}: error E0002: unable to record every diagnostic because memory allocation failed\n", .{file_path});
        }
        for (self.items.items) |d| {
            const sev: []const u8 = switch (d.severity) {
                .err => "error",
                .warning => "warning",
                .info => "info",
                .hint => "hint",
            };
            platform.debug.print("{s}:{d}:{d}: {s} [{s}]: {s}\n", .{
                file_path,
                d.start.line + 1,
                d.start.col + 1,
                sev,
                d.code,
                d.message,
            });
            if (d.help) |help| {
                platform.debug.print("  help: {s}\n", .{help});
            }
        }
    }
};

test "detailed diagnostics preserve code, range and actionable help" {
    const allocator = std.testing.allocator;
    var diagnostics = DiagnosticList.init(allocator);
    defer diagnostics.deinit();

    diagnostics.errDetailed(3, 4, 3, 9, "E1002", "wrong number of arguments", "Pass exactly two arguments.");

    try std.testing.expectEqual(@as(usize, 1), diagnostics.items.items.len);
    const item = diagnostics.items.items[0];
    try std.testing.expectEqualStrings("E1002", item.code);
    try std.testing.expectEqualStrings("wrong number of arguments", item.message);
    try std.testing.expectEqualStrings("Pass exactly two arguments.", item.help.?);
    try std.testing.expectEqual(@as(u32, 9), item.end.col);
}

test "diagnostics expose allocation failure instead of dropping errors silently" {
    var backing: [0]u8 = .{};
    var fixed = std.heap.FixedBufferAllocator.init(&backing);
    var diagnostics = DiagnosticList.init(fixed.allocator());
    defer diagnostics.deinit();

    diagnostics.err(1, 2, "cannot be stored");

    try std.testing.expect(diagnostics.allocation_failed);
    try std.testing.expectEqual(@as(usize, 0), diagnostics.items.items.len);
}

test "legacy diagnostics keep their stable defaults" {
    const allocator = std.testing.allocator;
    var diagnostics = DiagnosticList.init(allocator);
    defer diagnostics.deinit();

    diagnostics.err(1, 2, "legacy message");

    try std.testing.expectEqualStrings("E0000", diagnostics.items.items[0].code);
    try std.testing.expect(diagnostics.items.items[0].help == null);
}
