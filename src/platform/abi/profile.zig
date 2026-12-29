//! Profile : artefact de mesure (docs/spec/_metrics.md).
//!
//! Un Profile est un terme (hashable, comparable, stockable). Il
//! regroupe un ensemble fixe de métriques, chacune typée par son
//! kind (WallTime, CpuTime, Rss, ...) et sa précision runtime
//! (measured | estimated | unavailable via precision.Metric).
//!
//! Design V1 : structure avec 7 champs typés. La précision est
//! runtime par champ (Metric(T) = union measured/estimated/
//! unavailable). Une V2 pourra ajouter des accesseurs compile-time
//! sur la precision minimale.

const std = @import("std");
const precision_mod = @import("precision.zig");

pub const Precision = precision_mod.Precision;
pub const Metric = precision_mod.Metric;

/// Identifiant stable d'un Profile. Content-addressed : deux profils
/// avec les mêmes métriques ont le même id.
pub const ProfileId = u64;

/// Portée du profil. Utilisé pour distinguer mesures locales et
/// distantes.
pub const ScopeKind = enum(u8) {
    local = 0,
    remote = 1,
    nested = 2, // profil imbrique dans un autre
};

pub const Profile = struct {
    id: ProfileId = 0,
    parent: ?ProfileId = null,
    scope: ScopeKind = .local,

    wall_time: Metric(u64) = .unavailable,
    cpu_time: Metric(u64) = .unavailable,
    rss: Metric(u64) = .unavailable,
    peak_rss: Metric(u64) = .unavailable,
    energy: Metric(f64) = .unavailable,
    instructions: Metric(u64) = .unavailable,
    allocations: Metric(u64) = .unavailable,

    const Self = @This();

    /// Cree un profil vide.
    pub fn empty() Self {
        return .{};
    }

    /// Calcule et stocke l'id. Doit etre appele apres avoir rempli
    /// les metriques. Deux profils avec les memes champs ont le meme
    /// id (content-addressed).
    pub fn computeId(self: *Self) ProfileId {
        var hasher = std.hash.Wyhash.init(0);
        hashField(&hasher, "wall_time", self.wall_time);
        hashField(&hasher, "cpu_time", self.cpu_time);
        hashField(&hasher, "rss", self.rss);
        hashField(&hasher, "peak_rss", self.peak_rss);
        hashField(&hasher, "energy", self.energy);
        hashField(&hasher, "instructions", self.instructions);
        hashField(&hasher, "allocations", self.allocations);
        // Canonical identity: explicit tags and little-endian integers.
        // Never hash native struct memory or host-endian representations.
        if (self.parent) |p| {
            hashInt(&hasher, u64, p);
        }
        hashInt(&hasher, u8, @intFromEnum(self.scope));
        self.id = hasher.final();
        return self.id;
    }

    /// Validate physical domains without changing content identity.
    /// Integer metrics are unsigned by construction; energy is the only
    /// floating-point metric in Profile and must be finite and non-negative.
    pub fn validateDomain(self: Self) DomainError!void {
        switch (self.energy) {
            .measured => |value| try validateEnergy(value),
            .estimated => |value| try validateEnergy(value),
            .unavailable => {},
        }
    }

    /// Nombre de metriques disponibles (mesurees ou estimees).
    pub fn availableCount(self: Self) u8 {
        var n: u8 = 0;
        if (self.wall_time.isAvailable()) n += 1;
        if (self.cpu_time.isAvailable()) n += 1;
        if (self.rss.isAvailable()) n += 1;
        if (self.peak_rss.isAvailable()) n += 1;
        if (self.energy.isAvailable()) n += 1;
        if (self.instructions.isAvailable()) n += 1;
        if (self.allocations.isAvailable()) n += 1;
        return n;
    }
};

/// Domain validation errors are deliberately distinct from identity errors.
pub const DomainError = error{
    NonFiniteEnergy,
    NegativeEnergy,
};

fn validateEnergy(value: f64) DomainError!void {
    const bits: u64 = @bitCast(value);
    const magnitude = bits & 0x7fffffffffffffff;
    const exponent = magnitude & 0x7ff0000000000000;
    if (exponent == 0x7ff0000000000000) return error.NonFiniteEnergy;
    // Negative zero is numerically zero and remains valid; all other
    // negative finite energy values violate the physical domain.
    if ((bits & 0x8000000000000000) != 0 and magnitude != 0) {
        return error.NegativeEnergy;
    }
}

/// Hash un champ Metric(T) : tag + valeur (si disponible).
fn hashField(hasher: *std.hash.Wyhash, name: []const u8, m: anytype) void {
    hasher.update(name);
    switch (m) {
        .measured => |v| {
            hashInt(hasher, u8, 1);
            hashMetricValue(hasher, v);
        },
        .estimated => |v| {
            hashInt(hasher, u8, 2);
            hashMetricValue(hasher, v);
        },
        .unavailable => {
            hashInt(hasher, u8, 3);
        },
    }
}

fn hashMetricValue(hasher: *std.hash.Wyhash, value: anytype) void {
    const T = @TypeOf(value);
    if (T == f64) {
        hashInt(hasher, u64, @as(u64, @bitCast(value)));
    } else {
        hashInt(hasher, T, value);
    }
}

fn hashInt(hasher: *std.hash.Wyhash, comptime T: type, value: T) void {
    var encoded: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &encoded, value, .little);
    hasher.update(&encoded);
}

// ─────────────────────────────────────────────────────────────
// Tests
// ─────────────────────────────────────────────────────────────

test "Profile : empty a tous les champs unavailable" {
    const p = Profile.empty();
    try std.testing.expectEqual(@as(u8, 0), p.availableCount());
    try std.testing.expect(!p.wall_time.isAvailable());
    try std.testing.expect(!p.energy.isAvailable());
}

test "Profile : availableCount compte les champs disponibles" {
    var p = Profile.empty();
    p.wall_time = .{ .measured = 1234 };
    p.rss = .{ .measured = 4096 };
    p.energy = .{ .estimated = 42.5 };
    try std.testing.expectEqual(@as(u8, 3), p.availableCount());
}

test "Profile : computeId est deterministe" {
    var p1 = Profile.empty();
    p1.wall_time = .{ .measured = 1000 };
    p1.rss = .{ .measured = 4096 };
    _ = p1.computeId();

    var p2 = Profile.empty();
    p2.wall_time = .{ .measured = 1000 };
    p2.rss = .{ .measured = 4096 };
    _ = p2.computeId();

    try std.testing.expectEqual(p1.id, p2.id);
}

test "Profile : computeId differe si une metrique differe" {
    var p1 = Profile.empty();
    p1.wall_time = .{ .measured = 1000 };
    _ = p1.computeId();

    var p2 = Profile.empty();
    p2.wall_time = .{ .measured = 2000 };
    _ = p2.computeId();

    try std.testing.expect(p1.id != p2.id);
}

test "Profile : computeId differe si la precision differe" {
    var p1 = Profile.empty();
    p1.energy = .{ .measured = 42.5 };
    _ = p1.computeId();

    var p2 = Profile.empty();
    p2.energy = .{ .estimated = 42.5 };
    _ = p2.computeId();

    // Meme valeur, precision differente -> id different
    try std.testing.expect(p1.id != p2.id);
}

test "Profile : computeId tient compte du parent et du scope" {
    var p1 = Profile.empty();
    p1.parent = 1234;
    p1.scope = .nested;
    _ = p1.computeId();

    var p2 = Profile.empty();
    p2.parent = 1234;
    p2.scope = .local;
    _ = p2.computeId();

    try std.testing.expect(p1.id != p2.id);
}

test "Profile : energy en f64" {
    var p = Profile.empty();
    p.energy = .{ .measured = 42.5 };
    try std.testing.expectEqual(@as(f64, 42.5), p.energy.valueOrNull().?);
}

// ─────────────────────────────────────────────────────────────
// ProfileDiff : comparaison structuree de deux profils
// ─────────────────────────────────────────────────────────────

/// Statut d'un champ dans un diff.
pub const FieldStatus = enum {
    /// Present dans les deux, meme precision, meme valeur.
    identical,
    /// Present dans les deux, meme precision, valeurs differentes.
    changed,
    /// Present dans les deux, precision differente (ex: measured vs
    /// estimated). La comparaison numerique est alors ambigue.
    precision_changed,
    /// Present dans p1, absent dans p2.
    only_in_left,
    /// Absent dans p1, present dans p2.
    only_in_right,
    /// Absent dans les deux.
    absent_both,

    pub fn isComparable(self: FieldStatus) bool {
        return switch (self) {
            // Rien a comparer : les deux profils sont muets sur ce champ.
            .absent_both => true,
            // Comparaison numerique possible.
            .identical, .changed => true,
            // Ambigu ou asymetrique.
            .precision_changed, .only_in_left, .only_in_right => false,
        };
    }
};

/// Resultat d'un diff : un statut par champ.
pub const ProfileDiff = struct {
    wall_time: FieldStatus,
    cpu_time: FieldStatus,
    rss: FieldStatus,
    peak_rss: FieldStatus,
    energy: FieldStatus,
    instructions: FieldStatus,
    allocations: FieldStatus,

    const Self = @This();

    /// Deux profils sont numeriquement comparables si tous leurs
    /// champs differents ont la meme precision.
    pub fn isFullyComparable(self: Self) bool {
        return self.field_statuses().allComparable();
    }

    pub fn field_statuses(self: Self) FieldStatuses {
        return .{
            .wall_time = self.wall_time,
            .cpu_time = self.cpu_time,
            .rss = self.rss,
            .peak_rss = self.peak_rss,
            .energy = self.energy,
            .instructions = self.instructions,
            .allocations = self.allocations,
        };
    }
};

pub const FieldStatuses = struct {
    wall_time: FieldStatus,
    cpu_time: FieldStatus,
    rss: FieldStatus,
    peak_rss: FieldStatus,
    energy: FieldStatus,
    instructions: FieldStatus,
    allocations: FieldStatus,

    pub fn allComparable(self: @This()) bool {
        return self.wall_time.isComparable()
            and self.cpu_time.isComparable()
            and self.rss.isComparable()
            and self.peak_rss.isComparable()
            and self.energy.isComparable()
            and self.instructions.isComparable()
            and self.allocations.isComparable();
    }
};

pub fn diff(p1: Profile, p2: Profile) ProfileDiff {
    return .{
        .wall_time = fieldDiff(u64, p1.wall_time, p2.wall_time),
        .cpu_time = fieldDiff(u64, p1.cpu_time, p2.cpu_time),
        .rss = fieldDiff(u64, p1.rss, p2.rss),
        .peak_rss = fieldDiff(u64, p1.peak_rss, p2.peak_rss),
        .energy = fieldDiff(f64, p1.energy, p2.energy),
        .instructions = fieldDiff(u64, p1.instructions, p2.instructions),
        .allocations = fieldDiff(u64, p1.allocations, p2.allocations),
    };
}

fn fieldDiff(comptime T: type, m1: Metric(T), m2: Metric(T)) FieldStatus {
    const a1 = m1.isAvailable();
    const a2 = m2.isAvailable();
    if (!a1 and !a2) return .absent_both;
    if (a1 and !a2) return .only_in_left;
    if (!a1 and a2) return .only_in_right;
    if (m1.precision() != m2.precision()) return .precision_changed;
    // Memes precisions : comparer valeurs.
    const v1 = m1.valueOrNull().?;
    const v2 = m2.valueOrNull().?;
    if (scalarEqual(T, v1, v2)) return .identical;
    return .changed;
}

/// Profile identity and ProfileDiff use the same bitwise equality for f64.
/// This keeps signed zero and NaN payload semantics consistent.
fn scalarEqual(comptime T: type, a: T, b: T) bool {
    if (T == f64) return @as(u64, @bitCast(a)) == @as(u64, @bitCast(b));
    return a == b;
}

// ─────────────────────────────────────────────────────────────
// Tests ProfileDiff
// ─────────────────────────────────────────────────────────────

test "diff : deux profils vides -> absent_both partout" {
    const p1 = Profile.empty();
    const p2 = Profile.empty();
    const d = diff(p1, p2);
    try std.testing.expectEqual(FieldStatus.absent_both, d.wall_time);
    try std.testing.expectEqual(FieldStatus.absent_both, d.energy);
}

test "diff : memes valeurs -> identical" {
    var p1 = Profile.empty();
    var p2 = Profile.empty();
    p1.wall_time = .{ .measured = 1000 };
    p2.wall_time = .{ .measured = 1000 };
    const d = diff(p1, p2);
    try std.testing.expectEqual(FieldStatus.identical, d.wall_time);
}

test "diff : valeurs differentes -> changed" {
    var p1 = Profile.empty();
    var p2 = Profile.empty();
    p1.rss = .{ .measured = 4096 };
    p2.rss = .{ .measured = 8192 };
    const d = diff(p1, p2);
    try std.testing.expectEqual(FieldStatus.changed, d.rss);
}

test "diff : f64 signed zero follows canonical bit identity" {
    var positive = Profile.empty();
    var negative = Profile.empty();
    positive.energy = .{ .measured = 0.0 };
    negative.energy = .{ .measured = -0.0 };
    try std.testing.expectEqual(FieldStatus.changed, diff(positive, negative).energy);
}

test "diff : equal NaN payloads are identical" {
    const nan: f64 = @bitCast(@as(u64, 0x7ff8000000000001));
    var left = Profile.empty();
    var right = Profile.empty();
    left.energy = .{ .measured = nan };
    right.energy = .{ .measured = nan };
    try std.testing.expectEqual(FieldStatus.identical, diff(left, right).energy);
}

test "diff : distinct NaN payloads are changed" {
    const nan_a: f64 = @bitCast(@as(u64, 0x7ff8000000000001));
    const nan_b: f64 = @bitCast(@as(u64, 0x7ff8000000000002));
    var left = Profile.empty();
    var right = Profile.empty();
    left.energy = .{ .measured = nan_a };
    right.energy = .{ .measured = nan_b };
    try std.testing.expectEqual(FieldStatus.changed, diff(left, right).energy);
}

test "diff : precisions differentes -> precision_changed" {
    var p1 = Profile.empty();
    var p2 = Profile.empty();
    p1.energy = .{ .measured = 42.5 };
    p2.energy = .{ .estimated = 42.5 };
    const d = diff(p1, p2);
    // Meme valeur, precision differente
    try std.testing.expectEqual(FieldStatus.precision_changed, d.energy);
}

test "diff : disponible d'un cote seulement" {
    var p1 = Profile.empty();
    const p2 = Profile.empty();
    p1.instructions = .{ .measured = 1000 };
    const d = diff(p1, p2);
    try std.testing.expectEqual(FieldStatus.only_in_left, d.instructions);
    // Inverse
    const d2 = diff(p2, p1);
    try std.testing.expectEqual(FieldStatus.only_in_right, d2.instructions);
}

test "diff : isFullyComparable sur champs comparables" {
    var p1 = Profile.empty();
    var p2 = Profile.empty();
    p1.wall_time = .{ .measured = 1000 };
    p2.wall_time = .{ .measured = 2000 };
    p1.rss = .{ .measured = 4096 };
    p2.rss = .{ .measured = 4096 };
    const d = diff(p1, p2);
    try std.testing.expect(d.isFullyComparable());
}

test "diff : isFullyComparable=false si precision change" {
    var p1 = Profile.empty();
    var p2 = Profile.empty();
    p1.energy = .{ .measured = 42.5 };
    p2.energy = .{ .estimated = 42.5 };
    const d = diff(p1, p2);
    try std.testing.expect(!d.isFullyComparable());
}

test "diff : isFullyComparable=true si champs absents des deux" {
    var p1 = Profile.empty();
    var p2 = Profile.empty();
    p1.wall_time = .{ .measured = 1000 };
    p2.wall_time = .{ .measured = 2000 };
    const d = diff(p1, p2);
    // energy absent des deux -> absent_both -> comparable
    try std.testing.expect(d.isFullyComparable());
}

// ─────────────────────────────────────────────────────────────
// Politiques d'acces par precision (validation P3)
// ─────────────────────────────────────────────────────────────
//
// P3 de _platform.md : le compilateur refuse les usages implicites
// d'une precision insuffisante. Dans un langage dynamique comme
// Zig, on ne peut pas empecher un caller de lire un champ
// estimated -- mais on peut lui FORCER a choisir une politique
// explicite pour chaque niveau de precision.

/// Resultat d'une lecture avec fallback.
pub fn Reading(comptime T: type) type {
    return struct {
        value: ?T,
        /// Vrai si la valeur provient d'une estimation, pas d'une
        /// mesure. Un caller qui traite le resultat doit decider
        /// quoi faire de ce flag.
        estimated: bool,

        pub fn hasValue(self: @This()) bool {
            return self.value != null;
        }

        pub fn isMeasured(self: @This()) bool {
            return self.value != null and !self.estimated;
        }
    };
}

/// Exige une mesure. Retourne null si le champ est estime ou
/// indisponible. A utiliser quand une valeur fausse est pire que
/// pas de valeur (benchmark, optimisation energetique).
pub fn requireMeasuredEnergy(p: Profile) ?f64 {
    return switch (p.energy) {
        .measured => |v| v,
        else => null,
    };
}

/// Politique de fallback : accepte une estimation, signale le fait.
/// A utiliser quand une valeur approximative est utile mais doit
/// etre annotee.
pub fn energyWithFallback(p: Profile) Reading(f64) {
    return switch (p.energy) {
        .measured => |v| .{ .value = v, .estimated = false },
        .estimated => |v| .{ .value = v, .estimated = true },
        .unavailable => .{ .value = null, .estimated = false },
    };
}

/// Idem pour le temps mural (u64).
pub fn wallTimeWithFallback(p: Profile) Reading(u64) {
    return switch (p.wall_time) {
        .measured => |v| .{ .value = v, .estimated = false },
        .estimated => |v| .{ .value = v, .estimated = true },
        .unavailable => .{ .value = null, .estimated = false },
    };
}

// ─────────────────────────────────────────────────────────────
// Tests politiques d'acces
// ─────────────────────────────────────────────────────────────

test "requireMeasuredEnergy : accepte measured" {
    var p = Profile.empty();
    p.energy = .{ .measured = 42.5 };
    try std.testing.expectEqual(@as(?f64, 42.5), requireMeasuredEnergy(p));
}

test "requireMeasuredEnergy : refuse estimated" {
    var p = Profile.empty();
    p.energy = .{ .estimated = 42.5 };
    try std.testing.expectEqual(@as(?f64, null), requireMeasuredEnergy(p));
}

test "requireMeasuredEnergy : refuse unavailable" {
    const p = Profile.empty();
    try std.testing.expectEqual(@as(?f64, null), requireMeasuredEnergy(p));
}

test "energyWithFallback : distingue measured et estimated" {
    var p1 = Profile.empty();
    p1.energy = .{ .measured = 42.5 };
    const r1 = energyWithFallback(p1);
    try std.testing.expect(r1.isMeasured());
    try std.testing.expectEqual(@as(f64, 42.5), r1.value.?);

    var p2 = Profile.empty();
    p2.energy = .{ .estimated = 40.0 };
    const r2 = energyWithFallback(p2);
    try std.testing.expect(r2.hasValue());
    try std.testing.expect(!r2.isMeasured());
    try std.testing.expect(r2.estimated);
    try std.testing.expectEqual(@as(f64, 40.0), r2.value.?);
}

test "energyWithFallback : unavailable -> pas de valeur" {
    const p = Profile.empty();
    const r = energyWithFallback(p);
    try std.testing.expect(!r.hasValue());
    try std.testing.expect(!r.isMeasured());
    try std.testing.expect(!r.estimated);
}

test "wallTimeWithFallback : u64" {
    var p = Profile.empty();
    p.wall_time = .{ .measured = 1234 };
    const r = wallTimeWithFallback(p);
    try std.testing.expect(r.isMeasured());
    try std.testing.expectEqual(@as(u64, 1234), r.value.?);
}


test "Profile : computeId encodes parent and metrics canonically" {
    var root = Profile.empty();
    root.wall_time = .{ .measured = 0x0102030405060708 };
    root.energy = .{ .estimated = 42.5 };
    const root_id = root.computeId();

    var equivalent = Profile.empty();
    equivalent.wall_time = .{ .measured = 0x0102030405060708 };
    equivalent.energy = .{ .estimated = 42.5 };
    try std.testing.expectEqual(root_id, equivalent.computeId());

    var child_a = Profile.empty();
    child_a.parent = root_id;
    child_a.scope = .nested;
    var child_b = child_a;
    try std.testing.expectEqual(child_a.computeId(), child_b.computeId());
    child_b.parent = root_id +% 1;
    try std.testing.expect(child_a.id != child_b.computeId());
}

test "Profile : computeId preserves distinct IEEE-754 signed zero bit patterns" {
    var positive = Profile.empty();
    positive.energy = .{ .measured = 0.0 };
    const positive_id = positive.computeId();

    var negative = Profile.empty();
    negative.energy = .{ .measured = -0.0 };
    const negative_id = negative.computeId();

    try std.testing.expect(positive_id != negative_id);
}


test "Profile : computeId preserves distinct NaN payloads without validating physical domain" {
    const nan_a: f64 = @bitCast(@as(u64, 0x7ff8000000000001));
    const nan_b: f64 = @bitCast(@as(u64, 0x7ff8000000000002));

    var first = Profile.empty();
    first.energy = .{ .measured = nan_a };
    const first_id = first.computeId();

    var second = Profile.empty();
    second.energy = .{ .measured = nan_b };
    const second_id = second.computeId();

    try std.testing.expect(first_id != second_id);
}

test "Profile : computeId distinguishes positive and negative infinity" {
    var positive = Profile.empty();
    positive.energy = .{ .measured = std.math.inf(f64) };

    var negative = Profile.empty();
    negative.energy = .{ .measured = -std.math.inf(f64) };

    try std.testing.expect(positive.computeId() != negative.computeId());
}


test "Profile domain: unavailable and zero energy are valid" {
    var p = Profile.empty();
    try p.validateDomain();
    p.energy = .{ .measured = 0.0 };
    try p.validateDomain();
    p.energy = .{ .measured = -0.0 };
    try p.validateDomain();
}

test "Profile domain: measured and estimated negative energy are rejected" {
    var p = Profile.empty();
    p.energy = .{ .measured = -1.0 };
    try std.testing.expectError(error.NegativeEnergy, p.validateDomain());
    p.energy = .{ .estimated = -0.25 };
    try std.testing.expectError(error.NegativeEnergy, p.validateDomain());
}

test "Profile domain: NaN and infinities are rejected" {
    var p = Profile.empty();
    const nan: f64 = @bitCast(@as(u64, 0x7ff8000000000001));
    p.energy = .{ .measured = nan };
    try std.testing.expectError(error.NonFiniteEnergy, p.validateDomain());
    const positive_inf: f64 = @bitCast(@as(u64, 0x7ff0000000000000));
    const negative_inf: f64 = @bitCast(@as(u64, 0xfff0000000000000));
    p.energy = .{ .estimated = positive_inf };
    try std.testing.expectError(error.NonFiniteEnergy, p.validateDomain());
    p.energy = .{ .measured = negative_inf };
    try std.testing.expectError(error.NonFiniteEnergy, p.validateDomain());
    const negative_subnormal: f64 = @bitCast(@as(u64, 0x8000000000000001));
    p.energy = .{ .measured = negative_subnormal };
    try std.testing.expectError(error.NegativeEnergy, p.validateDomain());
}
