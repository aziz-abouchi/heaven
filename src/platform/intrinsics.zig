const std = @import("std");
const builtin = @import("builtin");

pub const Intrinsics = struct {
    pub fn dispatchSyscall(nr: usize, args: []const usize) !usize {
        if (comptime builtin.os.tag != .linux) {
            return error.SyscallNotSupported;
        }

        // Sur Linux / macOS x86_64 / arm64
        return switch (args.len) {
            0 => std.os.linux.syscall0(@enumFromInt(nr)),
            1 => std.os.linux.syscall1(@enumFromInt(nr), args[0]),
            2 => std.os.linux.syscall2(@enumFromInt(nr), args[0], args[1]),
            3 => std.os.linux.syscall3(@enumFromInt(nr), args[0], args[1], args[2]),
            4 => std.os.linux.syscall4(@enumFromInt(nr), args[0], args[1], args[2], args[3]),
            5 => std.os.linux.syscall5(@enumFromInt(nr), args[0], args[1], args[2], args[3], args[4]),
            6 => std.os.linux.syscall6(@enumFromInt(nr), args[0], args[1], args[2], args[3], args[4], args[5]),
            else => error.TooManySyscallArgs,
        };
    }

    pub fn dispatchExtern(lib_name: []const u8, symbol_name: []const u8, args: []const usize) !usize {
        _ = args;
        _ = symbol_name;
        _ = lib_name;
        // Résolution dynamique via std.DynLib ou imports WASM
        return error.NotImplemented;
    }
};

// 2026-10-28 (règle plateforme) : point d'entrée portable pour
// raw_syscall/raw_syscall6. std.os.linux.syscall* est Linux-only,
// SIGSYS sur macOS sinon. Retourne -1 hors Linux : cohérent avec
// les guards des magics @net_* (NotSupported) et rawSyscall6.
pub fn rawSyscall(nr: u64, nargs: u4, args: [6]usize) i64 {
    if (comptime builtin.os.tag != .linux) return -1;
    // 2026-11-30 : @enumFromInt paniquait ("invalid enum value") sur un
    // numéro absent des headers — crash du processus entier, au lieu du
    // contrat noyau. Pour un numéro inconnu le noyau rend -ENOSYS (-38) ;
    // on reproduit ce contrat plutôt que de planter (run et run-mir).
    const n: std.os.linux.SYS = sysFromInt(@truncate(nr)) orelse return -38;
    const r: usize = switch (nargs) {
        0 => std.os.linux.syscall0(n),
        1 => std.os.linux.syscall1(n, args[0]),
        2 => std.os.linux.syscall2(n, args[0], args[1]),
        3 => std.os.linux.syscall3(n, args[0], args[1], args[2]),
        4 => std.os.linux.syscall4(n, args[0], args[1], args[2], args[3]),
        5 => std.os.linux.syscall5(n, args[0], args[1], args[2], args[3], args[4]),
        6 => std.os.linux.syscall6(n, args[0], args[1], args[2], args[3], args[4], args[5]),
        else => return -1,
    };
    return @bitCast(r);
}

/// sysFromInt : SYS est une enum exhaustive (pas de `_`), @enumFromInt
/// y est un safety-checked panique pour toute valeur inconnue. Cette
/// conversion sûre remplace le @enumFromInt direct de rawSyscall.
fn sysFromInt(nr: u32) ?std.os.linux.SYS {
    inline for (@typeInfo(std.os.linux.SYS).@"enum".fields) |f| {
        if (nr == f.value) return @enumFromInt(nr);
    }
    return null;
}
