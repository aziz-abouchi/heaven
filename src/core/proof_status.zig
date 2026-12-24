const std = @import("std");

pub const Status = enum {
    proposed,
    solved,
    axiom,
    canonically_equivalent,
    trusted,
    kernel_certified,
    legacy_unclassified,
};

pub fn isCertified(s: Status) bool {
    return s == .kernel_certified;
}

pub fn statusFromLegacy(v: bool) Status {
    return if (v) .legacy_unclassified else .proposed;
}

/// Session files contain status metadata but no replayable proof certificate.
/// Never restore a positive claim as trusted state from an editable file.
pub fn statusFromSession(s: Status) Status {
    return switch (s) {
        .proposed => .proposed,
        .solved, .axiom, .canonically_equivalent, .trusted, .kernel_certified, .legacy_unclassified => .legacy_unclassified,
    };
}

/// True only when the theorem has a proof term accepted by the kernel.
/// Axioms, external trust and canonical equality are not kernel proofs.
pub fn isProved(s: Status) bool {
    return s == .kernel_certified;
}

pub fn displayLabel(s: Status) []const u8 {
    return switch (s) {
        .proposed => "[ ]",
        .solved => "[SOLVED]",
        .axiom => "[AXIOM]",
        .canonically_equivalent => "[EQ]",
        .trusted => "[TRUSTED]",
        .kernel_certified => "[PROVED]",
        .legacy_unclassified => "[LEGACY]",
    };
}

test "isCertified only for kernel_certified" {
    try std.testing.expect(isCertified(.kernel_certified));
    try std.testing.expect(!isCertified(.proposed));
    try std.testing.expect(!isCertified(.solved));
    try std.testing.expect(!isCertified(.axiom));
    try std.testing.expect(!isCertified(.canonically_equivalent));
    try std.testing.expect(!isCertified(.trusted));
    try std.testing.expect(!isCertified(.legacy_unclassified));
}

test "isProved means kernel proof, not axiom or trust" {
    try std.testing.expect(isProved(.kernel_certified));
    try std.testing.expect(!isProved(.proposed));
    try std.testing.expect(!isProved(.solved));
    try std.testing.expect(!isProved(.axiom));
    try std.testing.expect(!isProved(.canonically_equivalent));
    try std.testing.expect(!isProved(.trusted));
    try std.testing.expect(!isProved(.legacy_unclassified));
}

test "statusFromLegacy true -> legacy_unclassified" {
    try std.testing.expectEqual(Status.legacy_unclassified, statusFromLegacy(true));
}

test "statusFromLegacy false -> proposed" {
    try std.testing.expectEqual(Status.proposed, statusFromLegacy(false));
}

test "displayLabel kernel -> PROVED" {
    try std.testing.expectEqualStrings("[PROVED]", displayLabel(.kernel_certified));
}

test "displayLabel legacy -> LEGACY not PROVED" {
    try std.testing.expectEqualStrings("[LEGACY]", displayLabel(.legacy_unclassified));
    try std.testing.expect(!std.mem.eql(u8, displayLabel(.legacy_unclassified), "[PROVED]"));
}

test "session status cannot restore an unverified positive claim" {
    try std.testing.expectEqual(Status.proposed, statusFromSession(.proposed));
    try std.testing.expectEqual(Status.legacy_unclassified, statusFromSession(.solved));
    try std.testing.expectEqual(Status.legacy_unclassified, statusFromSession(.axiom));
    try std.testing.expectEqual(Status.legacy_unclassified, statusFromSession(.canonically_equivalent));
    try std.testing.expectEqual(Status.legacy_unclassified, statusFromSession(.trusted));
    try std.testing.expectEqual(Status.legacy_unclassified, statusFromSession(.kernel_certified));
    try std.testing.expectEqual(Status.legacy_unclassified, statusFromSession(.legacy_unclassified));
}
