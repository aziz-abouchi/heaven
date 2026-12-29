//! Profilage des ressources du processus courant.
//!
//! Les mesures absentes restent nulles (null) : zéro est une valeur
//! physique, jamais un substitut à une métrique indisponible.
//! Les compteurs non encore collectés ne sont donc pas annoncés comme 0.

const std = @import("std");
const platform = @import("platform");

pub const ResourceMetrics = struct {
    /// Variation du compteur du domaine matériel (par ex. package RAPL),
    /// pas une attribution énergétique au seul processus. Absent si le
    /// compteur n'est pas disponible ou si sa lecture échoue.
    energy_joules: ?f64 = null,

    /// Pic RSS du processus, en octets. La plateforme fournit déjà
    /// une valeur normalisée en octets.
    memory_peak_bytes: ?u64 = null,

    /// Compteurs matériels : null tant qu'aucun collecteur fiable
    /// n'est branché pour la plateforme courante.
    cpu_cycles: ?u64 = null,
    cpu_instructions: ?u64 = null,

    /// Allocations internes : null tant que l'allocateur utilisé
    /// n'expose pas de compteurs attribuables à ce scope.
    memory_allocations: ?u64 = null,
    memory_bytes: ?u64 = null,

    /// Compteurs réseau du processus. Les compteurs système globaux
    /// ne sont pas présentés comme des compteurs propres au processus.
    network_bytes_sent: ?u64 = null,
    network_bytes_recv: ?u64 = null,

    /// Durées du scope.
    wall_time_ns: ?u64 = null,
    cpu_time_ns: ?u64 = null,

    /// Part CPU du processus pendant le scope. Peut dépasser 100 %
    /// si plusieurs threads exécutent simultanément.
    cpu_usage_percent: ?f64 = null,

    /// Dernière température disponible, en milli-degrés Celsius.
    /// Ce n'est pas une température moyenne du scope.
    temperature_millicelsius: ?i64 = null,
};

pub const Profiler = struct {
    start_time: i128 = 0,
    start_energy_uj: ?u64 = null,
    start_usage: ?@TypeOf(platform.profiler.getResourceUsage()) = null,
    temperature_zone: ?u8 = null,

    /// Démarre un profil sans choisir arbitrairement un capteur thermique.
    pub fn start() Profiler {
        return startWithOptions(null);
    }

    /// Démarre un profil en demandant explicitement une zone thermique.
    /// L'identité des zones dépend de l'OS et de la machine.
    pub fn startWithTemperatureZone(zone: u8) Profiler {
        return startWithOptions(zone);
    }

    fn startWithOptions(zone: ?u8) Profiler {
        return .{
            .start_time = platform.time.nanoTimestamp(),
            .start_energy_uj = readEnergyUj(),
            .start_usage = platform.profiler.getResourceUsage(),
            .temperature_zone = zone,
        };
    }

    pub fn stop(self: *Profiler) ResourceMetrics {
        const end_time = platform.time.nanoTimestamp();
        const usage = platform.profiler.getResourceUsage();
        const before = self.start_usage orelse usage;

        const elapsed_ns = end_time - self.start_time;
        const wall_time_ns: ?u64 = if (elapsed_ns >= 0 and
            elapsed_ns <= std.math.maxInt(u64))
            @intCast(elapsed_ns)
        else
            null;

        const cpu_time_ns = resourceCpuDelta(before, usage);

        const cpu_usage_percent: ?f64 = if (cpu_time_ns) |cpu_ns| blk: {
            const wall_ns = wall_time_ns orelse break :blk null;
            if (wall_ns == 0) break :blk null;
            break :blk (@as(f64, @floatFromInt(cpu_ns)) /
                @as(f64, @floatFromInt(wall_ns))) * 100.0;
        } else null;

        const energy_joules: ?f64 = if (self.start_energy_uj) |start_uj|
            if (readEnergyUj()) |end_uj|
                if (delta(end_uj, start_uj)) |energy_delta|
                    @as(f64, @floatFromInt(energy_delta)) / 1_000_000.0
                else
                    null
            else
                null
        else
            null;

        return .{
            .wall_time_ns = wall_time_ns,
            .cpu_time_ns = cpu_time_ns,
            .cpu_usage_percent = cpu_usage_percent,
            .memory_peak_bytes = if (usage.max_rss_bytes > 0 and
                usage.max_rss_bytes <= std.math.maxInt(u64))
                @intCast(usage.max_rss_bytes)
            else
                null,
            .energy_joules = energy_joules,
            .temperature_millicelsius = if (self.temperature_zone) |zone|
                readTempMc(zone)
            else
                null,
        };
    }
};

fn readEnergyUj() ?u64 {
    if (@hasDecl(platform.profiler, "readEnergyUj")) {
        return platform.profiler.readEnergyUj();
    }
    return null;
}

fn readTempMc(zone: u8) ?i64 {
    if (@hasDecl(platform.profiler, "readTempMc")) {
        return platform.profiler.readTempMc(zone);
    }
    return null;
}

fn delta(end: u64, start: u64) ?u64 {
    if (end < start) return null;
    return end - start;
}

fn resourceCpuDelta(before: anytype, after: @TypeOf(before)) ?u64 {
    const before_ns = resourceCpuTimeNs(before) orelse return null;
    const after_ns = resourceCpuTimeNs(after) orelse return null;
    return delta(after_ns, before_ns);
}

fn resourceCpuTimeNs(usage: anytype) ?u64 {
    // Un backend doit distinguer explicitement une lecture indisponible
    // d'une mesure valide égale à zéro.
    if (@hasField(@TypeOf(usage), "cpu_time_available")) {
        if (!usage.cpu_time_available) return null;
    }
    // Les cibles natives exposent timeval via getrusage/GetProcessTimes.
    // Les backends sans compteur doivent déclarer cpu_time_available=false.
    if (@hasField(@TypeOf(usage), "utime")) {
        const user_ns = @as(u64, @intCast(usage.utime.sec)) * platform.time.ns_per_s +
            @as(u64, @intCast(usage.utime.usec)) * platform.time.ns_per_us;
        const system_ns = @as(u64, @intCast(usage.stime.sec)) * platform.time.ns_per_s +
            @as(u64, @intCast(usage.stime.usec)) * platform.time.ns_per_us;
        return user_ns + system_ns;
    } else {
        return usage.user_time_ns + usage.system_time_ns;
    }
}

test "profiler delta rejects reset instead of inventing zero consumption" {
    try std.testing.expectEqual(@as(?u64, 5), delta(15, 10));
    try std.testing.expectEqual(@as(?u64, 0), delta(10, 10));
    try std.testing.expectEqual(@as(?u64, null), delta(3, 10));
}

test "profiler reports CPU percentage from process CPU time and wall time" {
    const wall_ns: u64 = 2_000_000_000;
    const cpu_ns: u64 = 1_000_000_000;
    const percent = (@as(f64, @floatFromInt(cpu_ns)) /
        @as(f64, @floatFromInt(wall_ns))) * 100.0;
    try std.testing.expectEqual(@as(f64, 50.0), percent);
}

test "profiler distinguishes unavailable CPU time from a valid zero" {
    const Unavailable = struct {
        user_time_ns: u64 = 0,
        system_time_ns: u64 = 0,
        cpu_time_available: bool = false,
    };
    const Available = struct {
        user_time_ns: u64 = 0,
        system_time_ns: u64 = 0,
        cpu_time_available: bool = true,
    };
    try std.testing.expectEqual(@as(?u64, null), resourceCpuTimeNs(Unavailable{}));
    try std.testing.expectEqual(@as(?u64, 0), resourceCpuTimeNs(Available{}));
    try std.testing.expectEqual(@as(?u64, null), resourceCpuDelta(Unavailable{}, Available{}));
}
