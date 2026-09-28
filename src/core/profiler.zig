const std = @import("std");
const platform = @import("platform");

pub const ResourceMetrics = struct {
    // Énergie (via RAPL sur Linux, IOKit sur macOS)
    energy_joules: f64 = 0.0,
    memory_peak_kb: u64 = 0,
    cpu_cycles: u64 = 0,
    cpu_instructions: u64 = 0,

    // Mémoire
    memory_allocations: u64 = 0,
    memory_bytes: u64 = 0,
    memory_peak: u64 = 0,

    // Réseau
    network_bytes_sent: u64 = 0,
    network_bytes_recv: u64 = 0,

    // Temps
    wall_time_ns: u64 = 0,
    cpu_time_ns: u64 = 0,

    // Charge CPU
    cpu_usage_percent: f64 = 0.0,

    // Télémétrie physique
    energy_available: bool = false,
    temperature_available: bool = false,
    temperature_c: f64 = 0.0,
    power_watts: f64 = 0.0,
};

pub const Profiler = struct {
    start_time: i128 = 0,
    start_energy_uj: ?u64 = null,
    start_temperature_c: ?f64 = null,
    start_usage: ?@TypeOf(platform.profiler.getResourceUsage()) = null,

    pub fn start() Profiler {
        return .{
            .start_time = platform.time.nanoTimestamp(),
            .start_energy_uj = platform.readEnergyUJ() catch null,
            .start_temperature_c = if (@hasDecl(platform, "readTemperatureC"))
                platform.readTemperatureC() catch null
            else
                null,
            .start_usage = platform.profiler.getResourceUsage(),
        };
    }

    pub fn stop(self: *Profiler) ResourceMetrics {
        const end_time = platform.time.nanoTimestamp();
        const end_energy_uj = platform.readEnergyUJ() catch null;
        const end_temperature_c = if (@hasDecl(platform, "readTemperatureC"))
            platform.readTemperatureC() catch null
        else
            null;

        const elapsed_ns = @as(u64, @intCast(end_time - self.start_time));

        const usage = platform.profiler.getResourceUsage();
        const before = self.start_usage orelse usage;

        // Calcul du temps CPU (User + System) en nanosecondes.
        const before_ns =
            @as(u64, @intCast(before.utime.sec)) * platform.time.ns_per_s +
            @as(u64, @intCast(before.utime.usec)) * platform.time.ns_per_us +
            @as(u64, @intCast(before.stime.sec)) * platform.time.ns_per_s +
            @as(u64, @intCast(before.stime.usec)) * platform.time.ns_per_us;

        const after_ns =
            @as(u64, @intCast(usage.utime.sec)) * platform.time.ns_per_s +
            @as(u64, @intCast(usage.utime.usec)) * platform.time.ns_per_us +
            @as(u64, @intCast(usage.stime.sec)) * platform.time.ns_per_s +
            @as(u64, @intCast(usage.stime.usec)) * platform.time.ns_per_us;

        const cpu_time_ns =
            if (after_ns >= before_ns) after_ns - before_ns else 0;

        const energy_diff_uj: ?u64 =
            if (self.start_energy_uj) |initial_energy_uj| blk: {
                const final_energy_uj = end_energy_uj orelse break :blk null;

                if (final_energy_uj >= initial_energy_uj)
                    break :blk final_energy_uj - initial_energy_uj;

                break :blk null;
            } else null;

        const energy_available = energy_diff_uj != null;
        const temperature_available = end_temperature_c != null;
        const temperature_c = end_temperature_c orelse 0.0;

        const power_watts =
            if (energy_diff_uj) |energy_uj| blk: {
                if (elapsed_ns == 0) break :blk 0.0;

                const energy_j =
                    @as(f64, @floatFromInt(energy_uj)) / 1_000_000.0;

                const seconds =
                    @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000_000.0;

                break :blk energy_j / seconds;
            } else 0.0;

        return .{
            .wall_time_ns = elapsed_ns,
            .cpu_time_ns = cpu_time_ns,
            .energy_joules = if (energy_diff_uj) |energy_uj|
                @as(f64, @floatFromInt(energy_uj)) / 1_000_000.0
            else
                0.0,
            .memory_peak_kb = @intCast(usage.maxrss),
            .energy_available = energy_available,
            .temperature_available = temperature_available,
            .temperature_c = temperature_c,
            .power_watts = power_watts,
        };
    }
};
