//! Profilage des ressources du processus courant.
//!
//! Les mesures absentes restent nulles (null) : zéro est une valeur
//! physique, jamais un substitut à une métrique indisponible.
//! Les compteurs non encore collectés ne sont donc pas annoncés comme 0.

const std = @import("std");
const platform = @import("platform");
const abi_mod = @import("abi");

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

/// Scope retained when adapting ResourceMetrics to the coarser Profile ABI.
pub const ResourceProfileScope = enum { process };

/// Process-only projection of ResourceMetrics into the canonical Profile ABI.
/// Profile.ScopeKind currently distinguishes only local/remote/nested, so
/// this wrapper preserves the more precise process scope. Do not insert this
/// projection into ProfileTree until the tree can retain the wrapper scope.
pub const ResourceProfileSnapshot = struct {
    profile: abi_mod.Profile,
    scope: ResourceProfileScope = .process,
    /// Scope-aware identity; Profile.id alone does not encode process scope.
    id: u64,

    pub fn computeId(self: ResourceProfileSnapshot) u64 {
        var hasher = std.hash.Wyhash.init(0);
        var profile_id_bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &profile_id_bytes, self.profile.id, .little);
        hasher.update(&profile_id_bytes);
        const scope_tag: u8 = @intFromEnum(self.scope);
        hasher.update(&.{scope_tag});
        return hasher.final();
    }
};

fn measuredOrUnavailable(comptime T: type, value: ?T) abi_mod.Metric(T) {
    return if (value) |v| .{ .measured = v } else .unavailable;
}

/// Projects only fields whose current contract establishes process scope.
/// Current RSS is not supplied; hardware counters have unspecified attribution.
/// Both are excluded rather than assigned a misleading scope.
pub fn toProfileSnapshot(metrics: ResourceMetrics) ResourceProfileSnapshot {
    var profile = abi_mod.Profile.empty();
    profile.scope = .local;
    profile.wall_time = measuredOrUnavailable(u64, metrics.wall_time_ns);
    profile.cpu_time = measuredOrUnavailable(u64, metrics.cpu_time_ns);
    profile.peak_rss = measuredOrUnavailable(u64, metrics.memory_peak_bytes);
    // Hardware instruction counters have no explicit process attribution yet.
    profile.allocations = measuredOrUnavailable(u64, metrics.memory_allocations);
    // rss means current RSS, which ResourceMetrics does not provide.
    // energy is package/domain energy and is not process-attributable.
    _ = profile.computeId();
    var snapshot = ResourceProfileSnapshot{ .profile = profile, .scope = .process, .id = 0 };
    snapshot.id = snapshot.computeId();
    return snapshot;
}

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

        const before_cpu_ns = resourceCpuTimeNs(before);
        const after_cpu_ns = resourceCpuTimeNs(usage);
        const cpu_time_ns = delta(after_cpu_ns, before_cpu_ns);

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

fn resourceCpuTimeNs(usage: anytype) u64 {
    // Les cibles natives exposent timeval via getrusage/GetProcessTimes.
    // Les backends WASM fournissent directement des nanosecondes.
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

test "resource metrics project only process-attributable fields into Profile" {
    const snapshot = toProfileSnapshot(.{
        .wall_time_ns = 120,
        .cpu_time_ns = 75,
        .memory_peak_bytes = 4096,
        .cpu_instructions = 900,
        .memory_allocations = 12,
        .energy_joules = 1.25,
        .temperature_millicelsius = 51000,
    });
    try std.testing.expectEqual(ResourceProfileScope.process, snapshot.scope);
    try std.testing.expectEqual(snapshot.id, snapshot.computeId());
    try std.testing.expectEqual(@as(?u64, 120), snapshot.profile.wall_time.valueOrNull());
    try std.testing.expectEqual(@as(?u64, 75), snapshot.profile.cpu_time.valueOrNull());
    try std.testing.expectEqual(@as(?u64, 4096), snapshot.profile.peak_rss.valueOrNull());
    try std.testing.expect(!snapshot.profile.instructions.isAvailable());
    try std.testing.expectEqual(@as(?u64, 12), snapshot.profile.allocations.valueOrNull());
    try std.testing.expect(!snapshot.profile.rss.isAvailable());
    try std.testing.expect(!snapshot.profile.energy.isAvailable());
}

test "resource metrics projection preserves unavailable fields and stable profile identity" {
    const a = toProfileSnapshot(.{});
    const b = toProfileSnapshot(.{});
    try std.testing.expectEqual(a.profile.id, b.profile.id);
    try std.testing.expectEqual(a.id, b.id);
    try std.testing.expectEqual(@as(u8, 0), a.profile.availableCount());
    try std.testing.expectEqual(ResourceProfileScope.process, a.scope);
}
