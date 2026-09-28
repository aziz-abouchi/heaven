const std = @import("std");
const c = @cImport({
    @cInclude("sys/resource.h");
    @cInclude("linux/perf_event.h");
    @cInclude("fcntl.h");
});

pub const TimeVal = struct { sec: i64, usec: i64 };

pub const ResourceUsage = struct {
    utime: TimeVal,
    stime: TimeVal,
    maxrss: usize,
    max_rss_bytes: usize,
};

pub fn getResourceUsage() ResourceUsage {
    const usage = std.posix.getrusage(std.posix.rusage.SELF);
    const rss_kb = @as(usize, @intCast(usage.maxrss));

    return ResourceUsage{
        .utime = .{ .sec = usage.utime.sec, .usec = usage.utime.usec },
        .stime = .{ .sec = usage.stime.sec, .usec = usage.stime.usec },
        // Sur Linux, maxrss est en kilo-octets → convertir en octets
        .maxrss = rss_kb, // Linux : en Ko
        .max_rss_bytes = rss_kb * 1024, // conversion en octets
    };
}

pub fn readEnergyUJ() !u64 {
    const path = "/sys/class/powercap/intel-rapl/intel-rapl:0/energy_uj";
    var file = try std.fs.openFileAbsolute(path, .{});
    defer file.close();

    var buf: [32]u8 = undefined;
    const len = try file.read(&buf);

    return std.fmt.parseInt(
        u64,
        std.mem.trim(u8, buf[0..len], "\n"),
        10,
    );
}

pub fn measureEnergy() !f64 {
    const energy_uj = try readEnergyUJ();
    return @as(f64, @floatFromInt(energy_uj)) / 1_000_000.0;
}

pub fn readTemperatureC() !f64 {
    const path = "/sys/class/thermal/thermal_zone0/temp";
    var file = try std.fs.openFileAbsolute(path, .{});
    defer file.close();

    var buf: [32]u8 = undefined;
    const len = try file.read(&buf);

    const millidegrees = try std.fmt.parseInt(
        i64,
        std.mem.trim(u8, buf[0..len], "\n"),
        10,
    );

    return @as(f64, @floatFromInt(millidegrees)) / 1000.0;
}

pub fn measureMemory() !u64 {
    var rusage: c.rusage = undefined;
    _ = c.getrusage(c.RUSAGE_SELF, &rusage);
    return @intCast(rusage.ru_maxrss); // KB sur Linux
}

pub fn measureCPU() !u64 {
    // Via perf_event_open pour les cycles CPU
    var perf_attr: std.os.linux.perf_event_attr = .{};
    const fd = std.os.linux.syscall2(
        .perf_event_open,
        @intFromPtr(&perf_attr),
        0, // pid = self
    );
    _ = fd;
    // ... lecture des cycles
}
