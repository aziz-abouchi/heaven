// HEAVEN:io_console — extraction console/stdio (refactor plateforme)
const std = @import("std");
const target = @import("target.zig");

pub var debug_enabled: bool = false;

/// Debug conditionnel : activé par HEAVEN_DEBUG=1
pub fn dbg(comptime fmt: []const u8, args: anytype) void {
    if (debug_enabled) std.debug.print(fmt, args);
}

/// Read an environment value with explicit ownership.
///
/// Unlike getenv(), the returned bytes always belong to the caller and must
/// be released with the allocator passed here. This keeps Windows UTF-16 to
/// WTF-8 conversion bounded by the caller's lifetime and avoids the legacy
/// page-allocator leak; POSIX values are copied to provide the same contract.
pub fn getenvOwned(allocator: std.mem.Allocator, key: []const u8) !?[]u8 {
    if (comptime target.is_windows) {
        return std.process.getEnvVarOwned(allocator, key) catch |err| switch (err) {
            error.EnvironmentVariableNotFound => null,
            else => return err,
        };
    } else {
        const value = std.posix.getenv(key) orelse return null;
        return try allocator.dupe(u8, value);
    }
}

/// Presence-only environment query. Unlike getenv(), this never returns an
/// owned value to the caller, so the Windows implementation can release its
/// temporary storage inside std.process.hasEnvVar.
pub fn hasEnvVar(key: []const u8) bool {
    if (comptime target.is_windows) {
        var fallback = std.heap.stackFallback(128, std.heap.page_allocator);
        return std.process.hasEnvVar(fallback.get(), key) catch false;
    } else {
        return std.posix.getenv(key) != null;
    }
}

/// Compare an environment value without transferring ownership to the caller.
/// POSIX compares its borrowed view directly. Windows uses a small stack
/// fallback for short values and releases any fallback allocation immediately.
fn envValueEquals(value: ?[]const u8, expected: []const u8) bool {
    const raw = value orelse return false;
    return std.mem.eql(u8, raw, expected);
}

pub fn getenvEquals(key: []const u8, expected: []const u8) !bool {
    if (comptime target.is_windows) {
        var fallback = std.heap.stackFallback(128, std.heap.page_allocator);
        const allocator = fallback.get();
        const value = std.process.getEnvVarOwned(allocator, key) catch |err| switch (err) {
            error.EnvironmentVariableNotFound, error.InvalidWtf8 => return false,
            else => return err,
        };
        defer allocator.free(value);
        return envValueEquals(value, expected);
    } else {
        return envValueEquals(std.posix.getenv(key), expected);
    }
}

test "environment equality is exact and false for absent values" {
    try std.testing.expect(!envValueEquals(null, "1"));
    try std.testing.expect(!envValueEquals("", "1"));
    try std.testing.expect(envValueEquals("1", "1"));
    try std.testing.expect(!envValueEquals("10", "1"));
}

/// Pure interpretation shared by the platform adapters and its tests.
fn envFlagValueEnabled(value: ?[]const u8) bool {
    const raw = value orelse return false;
    return raw.len > 0 and !std.mem.eql(u8, raw, "0");
}

/// Interpret a conventional environment flag: present, non-empty and not "0".
/// POSIX reads its borrowed value directly. Windows bounds short values to
/// stack storage and releases any fallback allocation before returning.
pub fn getenvFlagEnabled(key: []const u8) !bool {
    if (comptime target.is_windows) {
        var fallback = std.heap.stackFallback(128, std.heap.page_allocator);
        const allocator = fallback.get();
        const value = std.process.getEnvVarOwned(allocator, key) catch |err| switch (err) {
            error.EnvironmentVariableNotFound => return false,
            else => return err,
        };
        defer allocator.free(value);
        return envFlagValueEnabled(value);
    } else {
        return envFlagValueEnabled(std.posix.getenv(key));
    }
}

test "environment flag interpretation preserves empty and zero semantics" {
    try std.testing.expect(!envFlagValueEnabled(null));
    try std.testing.expect(!envFlagValueEnabled(""));
    try std.testing.expect(!envFlagValueEnabled("0"));
    try std.testing.expect(envFlagValueEnabled("1"));
    try std.testing.expect(envFlagValueEnabled("true"));
    try std.testing.expect(envFlagValueEnabled("00"));
}

// --- RAW MODE (clavier caractere par caractere) ---
pub const ConsoleRawMode = struct {
    original: std.posix.termios,
};

/// Passe le terminal en mode raw. Retourne null si stdin n'est pas un TTY.
pub fn enableRawMode() !?ConsoleRawMode {
    // 2026-10-27 (E4 Windows) : pas de termios sur Windows.
    // Mode raw gere par readkey.zig (kernel32).
    if (comptime target.is_windows) return null;
    const fd = std.posix.STDIN_FILENO;
    if (!std.posix.isatty(fd)) return null;
    var termios = try std.posix.tcgetattr(fd);
    const original = termios;
    termios.lflag.ECHO = false;
    termios.lflag.ICANON = false;
    termios.lflag.ISIG = false;
    termios.iflag.ICRNL = false;
    termios.iflag.IXON = false;
    termios.iflag.INLCR = false;
    termios.iflag.IGNCR = false;
    try std.posix.tcsetattr(fd, .NOW, termios);
    return .{ .original = original };
}

/// Restaure les attributs termios originaux.
pub fn disableRawMode(state: ConsoleRawMode) void {
    if (comptime target.is_windows) return;
    _ = std.posix.tcsetattr(std.posix.STDIN_FILENO, .NOW, state.original) catch {};
}

pub fn initConsole() void {}

// --- STDIN / STDOUT / STDERR ---
pub fn writeStdout(buf: []const u8) !usize {
    if (target.is_windows) {
        const handle = std.os.windows.kernel32.GetStdHandle(std.os.windows.STD_OUTPUT_HANDLE) orelse return error.BadFileDescriptor;
        if (handle == std.os.windows.INVALID_HANDLE_VALUE) return error.BadFileDescriptor;
        return std.posix.write(handle, buf);
    } else {
        return std.posix.write(std.posix.STDOUT_FILENO, buf);
    }
}

pub fn readStdin(buf: []u8) !usize {
    // 2026-10-27 (E4 Windows) : std.fs.File.stdin().read() est
    // cross-platform (fd_t = HANDLE sur Windows, i32 sur Linux).
    return std.fs.File.stdin().read(buf);
}

// --- I/O ABSTRACTION (deplace depuis x86_64_linux.zig) ---
pub const io = struct {
    pub fn print(comptime fmt: []const u8, args: anytype) void {
        std.debug.print(fmt, args);
    }

    pub fn readLine(alloc: std.mem.Allocator) ![]u8 {
        const stdin = std.fs.File.stdin().reader();
        return stdin.readUntilDelimiterAlloc(alloc, '\n', 4096);
    }
};

pub fn readLine(alloc: std.mem.Allocator) ![]u8 {
    var buf: [4096]u8 = undefined;
    const n = try std.fs.File.stdin().read(&buf);

    if (n == 0) return error.EndOfStream;
    const line = buf[0..n];
    const line_clean = if (line.len > 0 and line[line.len - 1] == '\n')
        line[0 .. line.len - 1]
    else
        line;
    return try alloc.dupe(u8, line_clean);
}

test "getenvOwned returns null for an absent variable" {
    const value = try getenvOwned(std.testing.allocator, "HEAVEN_TEST_ENV_MISSING_7F3A9C21");
    defer if (value) |bytes| std.testing.allocator.free(bytes);
    try std.testing.expect(value == null);
}

test "getenvEquals returns false for an absent variable" {
    try std.testing.expect(!(try getenvEquals("HEAVEN_TEST_ENV_MISSING_7F3A9C21", "1")));
}

test "getenvFlagEnabled is false for an absent variable" {
    try std.testing.expect(!(try getenvFlagEnabled("HEAVEN_TEST_ENV_MISSING_7F3A9C21")));
}
