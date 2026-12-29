//! ProfileTree : hierarchie de profils (docs/spec/_metrics.md
//! §Profils imbriques).
//!
//! Un `Profile` porte un `parent: ?ProfileId`. `ProfileTree`
//! materialise la relation : elle indexe plusieurs profils et
//! permet de naviguer (enfants, ancetres, racine).
//!
//! Invariants :
//! - Un profil ajoute est content-addressed : son `id` est calcule
//!   par `computeId()` a l'ajout.
//! - Un parent reference doit exister dans l'arbre, sauf si c'est
//!   le premier (racine). Ajouter un enfant orphelin est une erreur.
//! - Aucun cycle (un parent ne peut pas etre son propre ancetre).

const std = @import("std");
const profile_mod = @import("profile.zig");

pub const Profile = profile_mod.Profile;
pub const ProfileId = profile_mod.ProfileId;

pub const TreeError = error{
    /// Parent reference inexistant.
    OrphanProfile,
    /// Le parent creerait un cycle.
    CycleDetected,
    /// A 64-bit content identifier is already occupied by different content.
    HashCollision,
    /// A profile contains a metric outside its declared physical domain.
    InvalidMetricDomain,
};

pub const ProfileTree = struct {
    profiles: std.AutoHashMapUnmanaged(ProfileId, Profile),
    allocator: std.mem.Allocator,

    const Self = @This();

    pub fn init(allocator: std.mem.Allocator) Self {
        return .{
            .profiles = .empty,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Self) void {
        self.profiles.deinit(self.allocator);
    }

    /// Ajoute un profil a l'arbre. Recalcule son `id` (content-
    /// addressed). Le parent doit deja exister ou etre null (racine).
    pub fn add(self: *Self, p_: Profile) !ProfileId {
        var p = p_;
        p.validateDomain() catch return TreeError.InvalidMetricDomain;
        _ = p.computeId();

        if (p.parent) |parent_id| {
            if (!self.profiles.contains(parent_id)) {
                return TreeError.OrphanProfile;
            }
            // Verifier l'absence de cycle : le nouveau profil ne doit
            // pas etre un ancetre du parent declare.
            var current: ?ProfileId = parent_id;
            while (current) |cur_id| {
                if (cur_id == p.id) return TreeError.CycleDetected;
                const cur = self.profiles.get(cur_id) orelse break;
                current = cur.parent;
            }
        }

        if (self.profiles.get(p.id)) |existing| {
            // Identical content is an idempotent insertion. A hash collision
            // must never silently replace an existing profile.
            if (!profileContentEqual(existing, p)) return TreeError.HashCollision;
            return p.id;
        }
        try self.profiles.put(self.allocator, p.id, p);
        return p.id;
    }

    pub fn get(self: *const Self, id: ProfileId) ?Profile {
        return self.profiles.get(id);
    }

    pub fn count(self: *const Self) u32 {
        return self.profiles.count();
    }

// ─────────────────────────────────────────────────────────────
// Navigation
// ─────────────────────────────────────────────────────────────

/// Retourne les enfants directs d'un profil. Alloue le slice.
    pub fn children(
    self: *const ProfileTree,
    parent_id: ProfileId,
    allocator: std.mem.Allocator,
) ![]ProfileId {
    var out = std.ArrayList(ProfileId).empty;
    errdefer out.deinit(allocator);

    var it = self.profiles.valueIterator();
    while (it.next()) |p| {
        if (p.parent) |pid| {
            if (pid == parent_id) {
                try out.append(allocator, p.id);
            }
        }
    }
    return out.toOwnedSlice(allocator);
}

/// Retourne la chaine d'ancetres d'un profil, du parent direct
/// jusqu'a la racine. Ne contient pas le profil lui-meme.
    pub fn ancestors(
    self: *const ProfileTree,
    id: ProfileId,
    allocator: std.mem.Allocator,
) ![]ProfileId {
    var out = std.ArrayList(ProfileId).empty;
    errdefer out.deinit(allocator);

    var current = self.profiles.get(id) orelse return out.toOwnedSlice(allocator);
    while (current.parent) |pid| {
        try out.append(allocator, pid);
        current = self.profiles.get(pid) orelse break;
    }
    return out.toOwnedSlice(allocator);
}

/// Retourne l'id de la racine de la chaine contenant `id`.
/// Si le profil n'existe pas, retourne null.
    pub fn rootOf(self: *const ProfileTree, id: ProfileId) ?ProfileId {
    var current = self.profiles.get(id) orelse return null;
    while (current.parent) |pid| {
        current = self.profiles.get(pid) orelse return current.id;
    }
    return current.id;
}

/// Retourne la profondeur (nombre d'ancetres) d'un profil.
/// Racine = 0. Profil inexistant -> null.
    pub fn depth(self: *const ProfileTree, id: ProfileId) ?u32 {
        var current = self.profiles.get(id) orelse return null;
        var d: u32 = 0;
        while (current.parent) |pid| {
            d += 1;
            current = self.profiles.get(pid) orelse break;
        }
        return d;
    }
};

fn scalarEqual(comptime T: type, a: T, b: T) bool {
    if (T == f64) return @as(u64, @bitCast(a)) == @as(u64, @bitCast(b));
    return a == b;
}

fn metricEqual(comptime T: type, a: profile_mod.Metric(T), b: profile_mod.Metric(T)) bool {
    return switch (a) {
        .unavailable => b == .unavailable,
        .measured => |av| switch (b) {
            .measured => |bv| scalarEqual(T, av, bv),
            else => false,
        },
        .estimated => |av| switch (b) {
            .estimated => |bv| scalarEqual(T, av, bv),
            else => false,
        },
    };
}

fn profileContentEqual(a: Profile, b: Profile) bool {
    return a.parent == b.parent and
        a.scope == b.scope and
        metricEqual(u64, a.wall_time, b.wall_time) and
        metricEqual(u64, a.cpu_time, b.cpu_time) and
        metricEqual(u64, a.rss, b.rss) and
        metricEqual(u64, a.peak_rss, b.peak_rss) and
        metricEqual(f64, a.energy, b.energy) and
        metricEqual(u64, a.instructions, b.instructions) and
        metricEqual(u64, a.allocations, b.allocations);
}

// ─────────────────────────────────────────────────────────────
// Tests
// ─────────────────────────────────────────────────────────────

const testing = std.testing;

fn emptyProfile() Profile {
    return Profile.empty();
}

test "ProfileTree : ajout d'une racine" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var p = emptyProfile();
    p.wall_time = .{ .measured = 100 };
    const id = try tree.add(p);

    try testing.expectEqual(@as(u32, 1), tree.count());
    try testing.expect(tree.get(id) != null);
    try testing.expectEqual(@as(?ProfileId, id), tree.rootOf(id));
    try testing.expectEqual(@as(?u32, 0), tree.depth(id));
}

test "ProfileTree : ajout d'un enfant valide" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var root = emptyProfile();
    root.wall_time = .{ .measured = 100 };
    const root_id = try tree.add(root);

    var child = emptyProfile();
    child.wall_time = .{ .measured = 50 };
    child.parent = root_id;
    child.scope = .nested;
    const child_id = try tree.add(child);

    try testing.expectEqual(@as(u32, 2), tree.count());
    try testing.expectEqual(@as(?ProfileId, root_id), tree.rootOf(child_id));
    try testing.expectEqual(@as(?u32, 1), tree.depth(child_id));
}

test "ProfileTree : refus d'un parent inexistant" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var p = emptyProfile();
    p.parent = 0xDEADBEEF;
    try testing.expectError(TreeError.OrphanProfile, tree.add(p));
}

test "ProfileTree : children" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var root = emptyProfile();
    root.wall_time = .{ .measured = 100 };
    const root_id = try tree.add(root);

    var c1 = emptyProfile();
    c1.wall_time = .{ .measured = 10 };
    c1.parent = root_id;
    c1.scope = .nested;
    const c1_id = try tree.add(c1);

    var c2 = emptyProfile();
    c2.wall_time = .{ .measured = 20 };
    c2.parent = root_id;
    c2.scope = .nested;
    const c2_id = try tree.add(c2);

    const kids = try tree.children(root_id, testing.allocator);
    defer testing.allocator.free(kids);

    try testing.expectEqual(@as(usize, 2), kids.len);
    var found_c1 = false;
    var found_c2 = false;
    for (kids) |k| {
        if (k == c1_id) found_c1 = true;
        if (k == c2_id) found_c2 = true;
    }
    try testing.expect(found_c1);
    try testing.expect(found_c2);
}

test "ProfileTree : ancestors d'un petit-fils" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var root = emptyProfile();
    root.wall_time = .{ .measured = 100 };
    const root_id = try tree.add(root);

    var child = emptyProfile();
    child.wall_time = .{ .measured = 50 };
    child.parent = root_id;
    child.scope = .nested;
    const child_id = try tree.add(child);

    var grandchild = emptyProfile();
    grandchild.wall_time = .{ .measured = 25 };
    grandchild.parent = child_id;
    grandchild.scope = .nested;
    const gc_id = try tree.add(grandchild);

    const anc = try tree.ancestors(gc_id, testing.allocator);
    defer testing.allocator.free(anc);

    try testing.expectEqual(@as(usize, 2), anc.len);
    // ordre : parent direct d'abord, puis grand-parent
    try testing.expectEqual(child_id, anc[0]);
    try testing.expectEqual(root_id, anc[1]);
}

test "ProfileTree : depth sur trois niveaux" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var root = emptyProfile();
    root.wall_time = .{ .measured = 100 };
    const root_id = try tree.add(root);

    var child = emptyProfile();
    child.wall_time = .{ .measured = 50 };
    child.parent = root_id;
    child.scope = .nested;
    const child_id = try tree.add(child);

    var gc = emptyProfile();
    gc.wall_time = .{ .measured = 25 };
    gc.parent = child_id;
    gc.scope = .nested;
    const gc_id = try tree.add(gc);

    try testing.expectEqual(@as(?u32, 0), tree.depth(root_id));
    try testing.expectEqual(@as(?u32, 1), tree.depth(child_id));
    try testing.expectEqual(@as(?u32, 2), tree.depth(gc_id));
}

test "ProfileTree : rootOf sur trois niveaux" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var root = emptyProfile();
    root.wall_time = .{ .measured = 100 };
    const root_id = try tree.add(root);

    var child = emptyProfile();
    child.wall_time = .{ .measured = 50 };
    child.parent = root_id;
    child.scope = .nested;
    const child_id = try tree.add(child);

    var gc = emptyProfile();
    gc.wall_time = .{ .measured = 25 };
    gc.parent = child_id;
    gc.scope = .nested;
    const gc_id = try tree.add(gc);

    try testing.expectEqual(@as(?ProfileId, root_id), tree.rootOf(gc_id));
    try testing.expectEqual(@as(?ProfileId, root_id), tree.rootOf(child_id));
}

test "ProfileTree : dedup content-addressed" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var p1 = emptyProfile();
    p1.wall_time = .{ .measured = 100 };
    const id1 = try tree.add(p1);

    var p2 = emptyProfile();
    p2.wall_time = .{ .measured = 100 };
    const id2 = try tree.add(p2);

    // Meme contenu -> meme id -> une seule entree (insertion idempotente).
    try testing.expectEqual(id1, id2);
    try testing.expectEqual(@as(u32, 1), tree.count());
}

test "ProfileTree : profils differents -> ids differents" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var p1 = emptyProfile();
    p1.wall_time = .{ .measured = 100 };
    const id1 = try tree.add(p1);

    var p2 = emptyProfile();
    p2.wall_time = .{ .measured = 200 };
    const id2 = try tree.add(p2);

    try testing.expect(id1 != id2);
    try testing.expectEqual(@as(u32, 2), tree.count());
}


test "ProfileTree : refuses to overwrite different content on id collision" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var incoming = emptyProfile();
    incoming.wall_time = .{ .measured = 100 };
    const id = incoming.computeId();

    var occupied = emptyProfile();
    occupied.wall_time = .{ .measured = 200 };
    occupied.id = id;
    try tree.profiles.put(testing.allocator, id, occupied);

    try testing.expectError(TreeError.HashCollision, tree.add(incoming));
    try testing.expectEqual(@as(u32, 1), tree.count());
    try testing.expectEqual(@as(?u64, 200), tree.get(id).?.wall_time.valueOrNull());
}


test "ProfileTree content equality compares NaN payloads by bits" {
    const nan_a: f64 = @bitCast(@as(u64, 0x7ff8000000000001));
    const nan_a_copy: f64 = @bitCast(@as(u64, 0x7ff8000000000001));
    const nan_b: f64 = @bitCast(@as(u64, 0x7ff8000000000002));

    var first = emptyProfile();
    first.energy = .{ .measured = nan_a };
    var same = emptyProfile();
    same.energy = .{ .measured = nan_a_copy };
    var different = emptyProfile();
    different.energy = .{ .measured = nan_b };

    // Invalid-domain profiles are not inserted into ProfileTree, but the
    // collision comparator must still use canonical bit identity.
    try testing.expect(profileContentEqual(first, same));
    try testing.expect(!profileContentEqual(first, different));
}

test "ProfileTree: signed zero energy identities remain distinct" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var positive = emptyProfile();
    positive.energy = .{ .measured = 0.0 };
    var negative = emptyProfile();
    negative.energy = .{ .measured = -0.0 };

    const positive_id = try tree.add(positive);
    const negative_id = try tree.add(negative);
    try testing.expect(positive_id != negative_id);
    try testing.expectEqual(@as(u32, 2), tree.count());
}


test "ProfileTree: invalid energy domain is rejected before insertion" {
    var tree = ProfileTree.init(testing.allocator);
    defer tree.deinit();

    var invalid = emptyProfile();
    invalid.energy = .{ .measured = -1.0 };
    try testing.expectError(TreeError.InvalidMetricDomain, tree.add(invalid));
    try testing.expectEqual(@as(u32, 0), tree.count());
}
