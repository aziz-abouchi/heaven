//! Native package metadata primitives for Heaven.
//!
//! This module is deliberately independent from the runtime import loader:
//! imports load source files, while packages describe immutable, verifiable
//! dependency graphs. The first version provides canonical identities and
//! lockfile validation; filesystem and registry transports are layered above.

const std = @import("std");

pub const Digest = [32]u8;
pub const schema_version: u32 = 1;

pub const Dependency = struct {
    name: []const u8,
    requirement: []const u8,
};

pub const Manifest = struct {
    schema: u32 = schema_version,
    name: []const u8,
    version: []const u8,
    edition: u32 = 2026,
    dependencies: []const Dependency = &.{},
    requested_capabilities: []const []const u8 = &.{},

    pub fn validate(self: Manifest) Error!void {
        if (self.schema != schema_version) return error.UnsupportedSchema;
        if (!validPackageName(self.name)) return error.InvalidPackageName;
        if (!validVersion(self.version)) return error.InvalidVersion;
        if (self.edition == 0) return error.InvalidEdition;

        for (self.dependencies, 0..) |dep, i| {
            if (!validPackageName(dep.name)) return error.InvalidDependencyName;
            if (!validRequirement(dep.requirement)) return error.InvalidRequirement;
            if (std.mem.eql(u8, dep.name, self.name)) return error.SelfDependency;
            if (i > 0 and std.mem.order(u8, self.dependencies[i - 1].name, dep.name) != .lt)
                return error.DependenciesNotCanonical;
        }

        for (self.requested_capabilities, 0..) |cap, i| {
            if (!validCapability(cap)) return error.InvalidCapability;
            if (i > 0 and std.mem.order(u8, self.requested_capabilities[i - 1], cap) != .lt)
                return error.CapabilitiesNotCanonical;
        }
    }

    /// BLAKE3 over an explicit, length-prefixed canonical field sequence.
    /// Input slices must be sorted as required by validate().
    pub fn digest(self: Manifest) Error!Digest {
        try self.validate();
        var h = std.crypto.hash.Blake3.init(.{});
        hashField(&h, "heaven.package.manifest.v1");
        hashU32(&h, self.schema);
        hashField(&h, self.name);
        hashField(&h, self.version);
        hashU32(&h, self.edition);
        hashU64(&h, @intCast(self.dependencies.len));
        for (self.dependencies) |dep| {
            hashField(&h, dep.name);
            hashField(&h, dep.requirement);
        }
        hashU64(&h, @intCast(self.requested_capabilities.len));
        for (self.requested_capabilities) |cap| hashField(&h, cap);
        var out: Digest = undefined;
        h.final(&out);
        return out;
    }
};

pub const LockedPackage = struct {
    name: []const u8,
    version: []const u8,
    manifest_digest: Digest,
    source: Source,
    dependencies: []const []const u8 = &.{},
};

pub const Source = union(enum) {
    registry: []const u8,
    git: GitSource,
};

pub const GitSource = struct {
    url: []const u8,
    revision: []const u8,
};

pub const Lockfile = struct {
    schema: u32 = schema_version,
    packages: []const LockedPackage,

    /// Requires a single canonical order and complete dependency references.
    /// This makes equivalent lockfiles byte-for-byte reproducible once encoded.
    pub fn validate(self: Lockfile) Error!void {
        if (self.schema != schema_version) return error.UnsupportedSchema;
        for (self.packages, 0..) |pkg, i| {
            if (!validPackageName(pkg.name)) return error.InvalidPackageName;
            if (!validVersion(pkg.version)) return error.InvalidVersion;
            if (i > 0 and std.mem.order(u8, self.packages[i - 1].name, pkg.name) != .lt)
                return error.PackagesNotCanonical;

            switch (pkg.source) {
                .registry => |registry| {
                    if (registry.len == 0) return error.InvalidSource;
                },
                .git => |git| {
                    if (git.url.len == 0 or !validRevision(git.revision))
                        return error.InvalidSource;
                },
            }

            for (pkg.dependencies, 0..) |dep_name, j| {
                if (!validPackageName(dep_name)) return error.InvalidDependencyName;
                if (std.mem.eql(u8, dep_name, pkg.name)) return error.SelfDependency;
                if (j > 0 and std.mem.order(u8, pkg.dependencies[j - 1], dep_name) != .lt)
                    return error.DependenciesNotCanonical;
                if (!containsPackage(self.packages, dep_name))
                    return error.MissingLockedDependency;
            }
        }
    }

    pub fn digest(self: Lockfile) Error!Digest {
        try self.validate();
        var h = std.crypto.hash.Blake3.init(.{});
        hashField(&h, "heaven.package.lockfile.v1");
        hashU32(&h, self.schema);
        hashU64(&h, @intCast(self.packages.len));
        for (self.packages) |pkg| {
            hashField(&h, pkg.name);
            hashField(&h, pkg.version);
            h.update(&pkg.manifest_digest);
            switch (pkg.source) {
                .registry => |registry| {
                    hashU32(&h, 0);
                    hashField(&h, registry);
                },
                .git => |git| {
                    hashU32(&h, 1);
                    hashField(&h, git.url);
                    hashField(&h, git.revision);
                },
            }
            hashU64(&h, @intCast(pkg.dependencies.len));
            for (pkg.dependencies) |dep| hashField(&h, dep);
        }
        var out: Digest = undefined;
        h.final(&out);
        return out;
    }
};

pub const Error = error{
    UnsupportedSchema,
    InvalidPackageName,
    InvalidVersion,
    InvalidEdition,
    InvalidDependencyName,
    InvalidRequirement,
    InvalidCapability,
    InvalidSource,
    InvalidRevision,
    DependenciesNotCanonical,
    CapabilitiesNotCanonical,
    PackagesNotCanonical,
    SelfDependency,
    MissingLockedDependency,
};

pub fn validPackageName(name: []const u8) bool {
    if (name.len == 0 or name.len > 128) return false;
    var segment_len: usize = 0;
    for (name) |c| {
        if (c == '/') {
            if (segment_len == 0) return false;
            segment_len = 0;
            continue;
        }
        if (!(std.ascii.isLower(c) or std.ascii.isDigit(c) or c == '-' or c == '_'))
            return false;
        segment_len += 1;
    }
    return segment_len > 0;
}

fn validVersion(version: []const u8) bool {
    var parts = std.mem.splitScalar(u8, version, '.');
    var count: usize = 0;
    while (parts.next()) |part| {
        if (part.len == 0 or (part.len > 1 and part[0] == '0')) return false;
        for (part) |digit| {
            if (!std.ascii.isDigit(digit)) return false;
        }
        _ = std.fmt.parseInt(u64, part, 10) catch return false;
        count += 1;
    }
    return count == 3;
}

fn validRequirement(req: []const u8) bool {
    if (req.len == 0 or req.len > 128) return false;
    // V1 intentionally supports exact versions and simple semver operators.
    const value = if (std.mem.startsWith(u8, req, "^") or std.mem.startsWith(u8, req, "~") or std.mem.startsWith(u8, req, "="))
        req[1..]
    else
        req;
    return validVersion(value);
}

fn validCapability(cap: []const u8) bool {
    if (cap.len == 0 or cap.len > 128) return false;
    var segment_len: usize = 0;
    for (cap) |character| {
        if (character == ':') {
            if (segment_len == 0) return false;
            segment_len = 0;
            continue;
        }
        if (!(std.ascii.isLower(character) or std.ascii.isDigit(character) or
            character == '-' or character == '_' or character == '.'))
        {
            return false;
        }
        segment_len += 1;
    }
    return segment_len > 0;
}

fn validRevision(revision: []const u8) bool {
    if (revision.len != 40 and revision.len != 64) return false;
    for (revision) |c| {
        if (!(std.ascii.isDigit(c) or (c >= 'a' and c <= 'f'))) return false;
    }
    return true;
}

fn containsPackage(packages: []const LockedPackage, name: []const u8) bool {
    // Packages are sorted, so binary search keeps validation O(log n) per edge.
    var lo: usize = 0;
    var hi: usize = packages.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        switch (std.mem.order(u8, packages[mid].name, name)) {
            .lt => lo = mid + 1,
            .gt => hi = mid,
            .eq => return true,
        }
    }
    return false;
}

pub fn digestHex(digest: Digest) [64]u8 {
    const alphabet = "0123456789abcdef";
    var out: [64]u8 = undefined;
    for (digest, 0..) |byte, i| {
        out[i * 2] = alphabet[byte >> 4];
        out[i * 2 + 1] = alphabet[byte & 0x0f];
    }
    return out;
}

pub fn verifyContent(expected: Digest, bytes: []const u8) bool {
    var actual: Digest = undefined;
    std.crypto.hash.Blake3.hash(bytes, &actual, .{});
    return std.mem.eql(u8, &expected, &actual);
}

fn hashU32(h: *std.crypto.hash.Blake3, value: u32) void {
    var bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &bytes, value, .little);
    h.update(&bytes);
}

fn hashU64(h: *std.crypto.hash.Blake3, value: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, value, .little);
    h.update(&bytes);
}

fn hashField(h: *std.crypto.hash.Blake3, value: []const u8) void {
    hashU64(h, @intCast(value.len));
    h.update(value);
}

test "manifest identity is deterministic and includes dependency and capability data" {
    const deps = [_]Dependency{
        .{ .name = "heaven/math", .requirement = "^1.2.0" },
        .{ .name = "heaven/net", .requirement = "~2.0.1" },
    };
    const caps = [_][]const u8{ "net:connect", "net:dns" };
    const manifest = Manifest{
        .name = "acme/app",
        .version = "1.0.0",
        .dependencies = &deps,
        .requested_capabilities = &caps,
    };
    const first = try manifest.digest();
    const second = try manifest.digest();
    try std.testing.expectEqualSlices(u8, &first, &second);

    var changed = manifest;
    changed.version = "1.0.1";
    const changed_digest = try changed.digest();
    try std.testing.expect(!std.mem.eql(u8, &first, &changed_digest));
}

test "manifest rejects noncanonical dependencies and implicit capability order" {
    const deps = [_]Dependency{
        .{ .name = "zeta", .requirement = "1.0.0" },
        .{ .name = "alpha", .requirement = "1.0.0" },
    };
    const manifest = Manifest{
        .name = "app",
        .version = "1.0.0",
        .dependencies = &deps,
    };
    try std.testing.expectError(error.DependenciesNotCanonical, manifest.validate());
}

test "manifest rejects invalid names versions and capability identifiers" {
    const bad_name = Manifest{ .name = "../escape", .version = "1.0.0" };
    try std.testing.expectError(error.InvalidPackageName, bad_name.validate());
    const bad_version = Manifest{ .name = "app", .version = "01.0.0" };
    try std.testing.expectError(error.InvalidVersion, bad_version.validate());
    const signed_version = Manifest{ .name = "app", .version = "+1.0.0" };
    try std.testing.expectError(error.InvalidVersion, signed_version.validate());
    const bad_cap = [_][]const u8{"filesystem:*"};
    const bad_cap_manifest = Manifest{
        .name = "app",
        .version = "1.0.0",
        .requested_capabilities = &bad_cap,
    };
    try std.testing.expectError(error.InvalidCapability, bad_cap_manifest.validate());

    const empty_scope = [_][]const u8{"net::read"};
    const empty_scope_manifest = Manifest{
        .name = "app",
        .version = "1.0.0",
        .requested_capabilities = &empty_scope,
    };
    try std.testing.expectError(error.InvalidCapability, empty_scope_manifest.validate());
}

test "lockfile validates canonical package order and dependency closure" {
    const digest = [_]u8{0x42} ** 32;
    const app_deps = [_][]const u8{"heaven/math"};
    const packages = [_]LockedPackage{
        .{
            .name = "heaven/math",
            .version = "2.0.0",
            .manifest_digest = digest,
            .source = .{ .registry = "https://packages.heaven.dev" },
        },
        .{
            .name = "acme/app",
            .version = "1.0.0",
            .manifest_digest = digest,
            .source = .{ .registry = "https://packages.heaven.dev" },
            .dependencies = &app_deps,
        },
    };
    const lock = Lockfile{ .packages = &packages };
    // Lexical order is required, so this intentionally invalid ordering is rejected.
    try std.testing.expectError(error.PackagesNotCanonical, lock.validate());
}

test "lockfile accepts canonical closure and rejects missing dependencies" {
    const digest = [_]u8{0x24} ** 32;
    const packages = [_]LockedPackage{
        .{
            .name = "heaven/math",
            .version = "2.0.0",
            .manifest_digest = digest,
            .source = .{ .registry = "https://packages.heaven.dev" },
        },
        .{
            .name = "my/app",
            .version = "1.0.0",
            .manifest_digest = digest,
            .source = .{ .registry = "https://packages.heaven.dev" },
            .dependencies = &.{"heaven/math"},
        },
    };
    const lock = Lockfile{ .packages = &packages };
    try lock.validate();
    _ = try lock.digest();

    const missing_deps = [_][]const u8{"missing/lib"};
    var broken = packages;
    broken[1].dependencies = &missing_deps;
    try std.testing.expectError(error.MissingLockedDependency, (Lockfile{ .packages = &broken }).validate());
}

test "git lock entries require a full immutable commit revision" {
    const digest = [_]u8{0x11} ** 32;
    const packages = [_]LockedPackage{.{
        .name = "my/app",
        .version = "1.0.0",
        .manifest_digest = digest,
        .source = .{ .git = .{
            .url = "https://github.com/example/app",
            .revision = "main",
        } },
    }};
    try std.testing.expectError(error.InvalidSource, (Lockfile{ .packages = &packages }).validate());

    var uppercase = packages;
    uppercase[0].source.git.revision = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    try std.testing.expectError(error.InvalidSource, (Lockfile{ .packages = &uppercase }).validate());
}

test "content verification uses cryptographic BLAKE3" {
    var expected: Digest = undefined;
    std.crypto.hash.Blake3.hash("hello", &expected, .{});
    try std.testing.expect(verifyContent(expected, "hello"));
    try std.testing.expect(!verifyContent(expected, "hello!"));
    try std.testing.expectEqualStrings(
        "ea8f163db38682925e4491c5e58d4bb3506ef8c14eb78a86e908c5624a67200f",
        &digestHex(expected),
    );
}


test "manifest and lockfile identities use distinct domains" {
    const manifest = Manifest{ .name = "app", .version = "1.0.0" };
    const lockfile = Lockfile{ .packages = &.{} };
    const manifest_digest = try manifest.digest();
    const lockfile_digest = try lockfile.digest();
    try std.testing.expect(!std.mem.eql(u8, &manifest_digest, &lockfile_digest));
}
