const std = @import("std");

extern "c" fn heaven_shutdown_install() c_int;
extern "c" fn heaven_shutdown_requested() c_int;

pub fn installShutdownHandler() bool {
    return heaven_shutdown_install() == 0;
}

pub fn shutdownRequested() bool {
    return heaven_shutdown_requested() != 0;
}

pub const target = @import("target.zig");
const builtin = @import("builtin");
const queue_mod = @import("queue");
pub const MessageQueue = queue_mod.MessageQueue;
pub const rtc = @import("webrtc.zig");

pub const io_console = @import("io_console.zig");
pub const dbg = io_console.dbg;

// 2026-10-27 (E4 Windows) : isatty cross-platform.
pub fn isatty() bool {
    return std.posix.isatty(std.posix.STDIN_FILENO);
}

// 2026-10-27 (E4 Windows) : timer SIGALRM déplacé ici depuis
// engine_expr.zig pour permettre un stub Windows. Sur Linux,
// installe SIGALRM + setitimer ; le flag preempt_flag est
// posé côté engine_expr par le handler passé en paramètre.
const Itimerval = extern struct {
    interval: extern struct { sec: i64, usec: i64 },
    value: extern struct { sec: i64, usec: i64 },
};

pub fn armPreemptTimer(handler: *const fn (i32) callconv(.c) void) void {
    var act = std.posix.Sigaction{
        .handler = .{ .handler = handler },
        .mask = std.mem.zeroes(std.posix.sigset_t),
        .flags = 0,
    };
    std.posix.sigaction(std.os.linux.SIG.ALRM, &act, null);
    const it = Itimerval{
        .interval = .{ .sec = 0, .usec = 10_000 },
        .value = .{ .sec = 0, .usec = 10_000 },
    };
    _ = std.os.linux.syscall3(.setitimer, 0, @intFromPtr(&it), 0);
}
pub const getenvOwned = io_console.getenvOwned;
pub const hasEnvVar = io_console.hasEnvVar;
pub const getenvEquals = io_console.getenvEquals;
pub const getenvFlagEnabled = io_console.getenvFlagEnabled;
pub const ConsoleRawMode = io_console.ConsoleRawMode;
pub const enableRawMode = io_console.enableRawMode;
pub const disableRawMode = io_console.disableRawMode;
pub const initConsole = io_console.initConsole;
pub const writeStdout = io_console.writeStdout;
pub const readStdin = io_console.readStdin;
pub const io = io_console.io;
pub const readLine = io_console.readLine;

pub const process = @import("process.zig");
pub const spawnProcess = process.spawnProcess;
pub const ProcessResult = process.ProcessResult;

pub const time = @import("time.zig");

pub const profiler = switch (builtin.os.tag) {
    .linux => @import("profiler_linux.zig"),
    .macos, .ios, .tvos, .watchos => @import("profiler_darwin.zig"),
    .windows => @import("profiler_windows.zig"),
    else => struct {
        pub const ResourceUsage = struct {
            user_time_ns: u64 = 0,
            system_time_ns: u64 = 0,
            max_rss_bytes: usize = 0,
            cpu_time_available: bool = false,
        };
        pub fn getResourceUsage() ResourceUsage {
            return .{};
        }
    },
};

// Alias to standard library for full feature support
pub const posix = std.posix;
pub const os = std.os;

pub const net_sockets = @import("net_sockets.zig");
pub const net = net_sockets.net;
pub const setNonBlocking = net_sockets.setNonBlocking;

// Importation centralisée des headers C
pub const parser_ts = @import("parser_ts.zig");
pub const ts = parser_ts.ts;
pub const tree_sitter_heaven = parser_ts.tree_sitter_heaven;
pub const tree_sitter_pie = parser_ts.tree_sitter_pie;
pub const tree_sitter_c = parser_ts.tree_sitter_c;
pub const tree_sitter_zig = parser_ts.tree_sitter_zig;

// ═══════════════════════════════════════════════════════════
// THREAD ABSTRACTION
// ═══════════════════════════════════════════════════════════

pub const Thread = std.Thread;

// ═══════════════════════════════════════════════════════════
// FILESYSTEM ABSTRACTION
// ═══════════════════════════════════════════════════════════

pub const fs = std.fs;

/// Wrapper uniforme cross-platform pour lire un fichier depuis
/// le cwd. En natif, delegue a std.fs.cwd().readFileAlloc.
pub fn readFileAllocCwd(alloc: std.mem.Allocator, path: []const u8, max: usize) ![]u8 {
    return std.fs.cwd().readFileAlloc(alloc, path, max);
}

// ═══════════════════════════════════════════════════════════
// DEBUG ABSTRACTION
// ═══════════════════════════════════════════════════════════

pub const debug = std.debug;

pub fn allocator() std.mem.Allocator {
    return std.heap.page_allocator;
}


// ═══════════════════════════════════════════════════════════
// SHELL PARSER (Tree-sitter natif)
// ═══════════════════════════════════════════════════════════

pub const shell_parser_types = parser_ts.shell_parser_types;
pub const ShellParser = parser_ts.ShellParser;
pub const MultiParser = parser_ts.MultiParser;

// ═══════════════════════════════════════════════════════════
// STREAM I/O ABSTRACTION
// ═══════════════════════════════════════════════════════════

/// Lecture d'un stream réseau (wrapper simple pour cohérence multi-plateforme).
pub fn streamRead(stream: std.net.Stream, buffer: []u8) std.net.Stream.ReadError!usize {
    return stream.read(buffer);
}

// Exposer la lecture d'énergie
pub fn readEnergyUJ() !u64 {
    // Chemin typique pour l'énergie du CPU (Intel RAPL)
    const path = "/sys/class/powercap/intel-rapl/intel-rapl:0/energy_uj";
    var file = try std.fs.openFileAbsolute(path, .{});
    defer file.close();
    var buf: [32]u8 = undefined;
    const len = try file.read(&buf);
    return std.fmt.parseInt(u64, std.mem.trim(u8, buf[0..len], "\n"), 10);
}

// 2026-10-28 : rawSyscall portable (Linux-only, -1 ailleurs).
pub const intrinsics = @import("intrinsics.zig");
