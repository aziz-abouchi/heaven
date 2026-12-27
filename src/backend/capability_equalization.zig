//! First deterministic BCE planner slice.
//!
//! Descriptors are declarative. This module never loads or executes providers.
//! A provider may expose a source ecosystem's capability on a target backend,
//! but the planner accepts it only when its required primitives are available
//! and its declared fidelity is within the caller's bound.

const std = @import("std");

pub const Backend = enum(u8) {
    heaven_native,
    wasm,
    beam,
    jvm,
    javascript,
    llvm,
    qbe,
    /// Hab web application target; distinct from generic JavaScript emission.
    hab_web,
};


/// Runtime/ABI profile selected independently from the backend family.
/// A generic backend request never silently acquires browser or WASI imports.
pub const TargetProfile = enum(u8) {
    generic,
    javascript_standalone,
    javascript_browser,
    javascript_node,
    javascript_deno,
    javascript_bun,
    wasm_freestanding,
    wasm_wasi_preview1,
    wasm_wasi_component,
    jvm_classfile,
    beam_otp,
};

pub const Capability = enum(u8) {
    actors,
    supervision,
    async_streams,
    cancellation,
    filesystem,
    networking,
    tls,
    gpu_compute,
    proof_checking,
    dom,
    web_fetch,
    web_storage,
    web_workers,
    web_crypto,
};

pub const Delivery = enum(u8) {
    native,
    adapted,
    synthesized,
    emulated,
};

pub const Fidelity = enum(u8) {
    exact,
    normalized,
    partial,
    lossy,
};

pub const ProviderDescriptor = struct {
    id: []const u8,
    /// Ecosystem or implementation from which the capability originates.
    source_backend: Backend,
    /// Backend on which this provider makes the capability available.
    target_backend: Backend,
    target_profile: TargetProfile = .generic,
    capability: Capability,
    delivery: Delivery,
    fidelity: Fidelity,
    /// Relative planner cost. It is not a benchmark result.
    cost: u32 = 0,
    /// Required target primitives, represented by a stable capability bitset.
    required_primitives: u64 = 0,
};

pub const Request = struct {
    target_backend: Backend,
    target_profile: TargetProfile = .generic,
    capability: Capability,
    /// Maximum acceptable information/guarantee loss.
    max_fidelity: Fidelity = .exact,
    available_primitives: u64 = 0,
};

pub const Selection = struct {
    provider: ProviderDescriptor,
};

pub const RegistryError = error{
    EmptyProviderId,
    DuplicateProviderId,
};

fn lessBytes(a: []const u8, b: []const u8) bool {
    const n = @min(a.len, b.len);
    for (0..n) |i| {
        if (a[i] != b[i]) return a[i] < b[i];
    }
    return a.len < b.len;
}

fn hasRequirements(required: u64, available: u64) bool {
    return (required & available) == required;
}

fn deliveryRank(delivery: Delivery) u8 {
    return switch (delivery) {
        .native => 0,
        .adapted => 1,
        .synthesized => 2,
        .emulated => 3,
    };
}

fn fidelityRank(fidelity: Fidelity) u8 {
    return @intFromEnum(fidelity);
}

/// Checks stable provider identity before planning.
pub fn validateRegistry(providers: []const ProviderDescriptor) RegistryError!void {
    for (providers, 0..) |provider, index| {
        if (provider.id.len == 0) return error.EmptyProviderId;
        for (providers[0..index]) |previous| {
            if (std.mem.eql(u8, provider.id, previous.id)) return error.DuplicateProviderId;
        }
    }
}

/// Deterministic single-provider selection.
///
/// Native target implementations always outrank adaptations and emulations.
/// Among equal delivery classes, higher fidelity wins before lower declared
/// cost; provider ID provides the final stable tie-break. Fidelity and primitive
/// requirements are hard constraints, never ranking hints. Multi-provider composition is a later
/// planner phase and is deliberately not implied by this function.
pub fn select(
    providers: []const ProviderDescriptor,
    request: Request,
) ?Selection {
    var best: ?ProviderDescriptor = null;

    for (providers) |candidate| {
        if (candidate.target_backend != request.target_backend) continue;
        if (candidate.target_profile != request.target_profile) continue;
        // A provider cannot label a cross-backend bridge as native.
        if (candidate.delivery == .native and candidate.source_backend != candidate.target_backend) continue;
        if (candidate.capability != request.capability) continue;
        if (@intFromEnum(candidate.fidelity) > @intFromEnum(request.max_fidelity)) continue;
        if (!hasRequirements(candidate.required_primitives, request.available_primitives)) continue;

        if (best) |current| {
            const candidate_rank = deliveryRank(candidate.delivery);
            const current_rank = deliveryRank(current.delivery);
            if (candidate_rank > current_rank) continue;
            if (candidate_rank == current_rank and
                fidelityRank(candidate.fidelity) > fidelityRank(current.fidelity)) continue;
            if (candidate_rank == current_rank and
                fidelityRank(candidate.fidelity) == fidelityRank(current.fidelity) and
                candidate.cost > current.cost) continue;
            if (candidate_rank == current_rank and
                fidelityRank(candidate.fidelity) == fidelityRank(current.fidelity) and
                candidate.cost == current.cost and !lessBytes(candidate.id, current.id)) continue;
        }
        best = candidate;
    }

    return if (best) |provider| .{ .provider = provider } else null;
}

test "registry rejects empty and duplicate provider identities" {
    const empty = [_]ProviderDescriptor{.{
        .id = "",
        .source_backend = .beam,
        .target_backend = .javascript,
        .capability = .supervision,
        .delivery = .adapted,
        .fidelity = .exact,
    }};
    try std.testing.expectError(error.EmptyProviderId, validateRegistry(&empty));

    const duplicate = [_]ProviderDescriptor{
        .{
            .id = "provider.same",
            .source_backend = .beam,
            .target_backend = .javascript,
            .capability = .supervision,
            .delivery = .adapted,
            .fidelity = .exact,
        },
        .{
            .id = "provider.same",
            .source_backend = .heaven_native,
            .target_backend = .javascript,
            .capability = .supervision,
            .delivery = .native,
            .fidelity = .exact,
        },
    };
    try std.testing.expectError(error.DuplicateProviderId, validateRegistry(&duplicate));
}

test "native target provider wins over cheaper adapted provider" {
    const providers = [_]ProviderDescriptor{
        .{
            .id = "beam.supervision.bridge",
            .source_backend = .beam,
            .target_backend = .javascript,
            .capability = .supervision,
            .delivery = .adapted,
            .fidelity = .exact,
            .cost = 1,
        },
        .{
            .id = "javascript.supervision.native",
            .source_backend = .javascript,
            .target_backend = .javascript,
            .capability = .supervision,
            .delivery = .native,
            .fidelity = .exact,
            .cost = 90,
        },
    };
    const selected = select(&providers, .{
        .target_backend = .javascript,
        .capability = .supervision,
        .max_fidelity = .exact,
    }) orelse return error.MissingProvider;
    try std.testing.expectEqualStrings("javascript.supervision.native", selected.provider.id);
}

test "planner rejects a provider below the requested fidelity" {
    const providers = [_]ProviderDescriptor{.{
        .id = "js.stream.emulation",
        .source_backend = .heaven_native,
        .target_backend = .javascript,
        .capability = .async_streams,
        .delivery = .emulated,
        .fidelity = .partial,
    }};
    try std.testing.expect(select(&providers, .{
        .target_backend = .javascript,
        .capability = .async_streams,
        .max_fidelity = .normalized,
    }) == null);
}

test "planner requires every declared target primitive" {
    const providers = [_]ProviderDescriptor{.{
        .id = "portable.supervisor",
        .source_backend = .heaven_native,
        .target_backend = .wasm,
        .target_profile = .wasm_wasi_component,
        .capability = .supervision,
        .delivery = .synthesized,
        .fidelity = .exact,
        .required_primitives = 0b111,
    }};
    try std.testing.expect(select(&providers, .{
        .target_backend = .wasm,
        .target_profile = .wasm_wasi_component,
        .capability = .supervision,
        .available_primitives = 0b011,
    }) == null);
    try std.testing.expect(select(&providers, .{
        .target_backend = .wasm,
        .target_profile = .wasm_wasi_component,
        .capability = .supervision,
        .available_primitives = 0b111,
    }) != null);
}

test "higher fidelity wins before declared cost within one delivery class" {
    const providers = [_]ProviderDescriptor{
        .{
            .id = "cheap.partial",
            .source_backend = .heaven_native,
            .target_backend = .javascript,
            .capability = .async_streams,
            .delivery = .adapted,
            .fidelity = .partial,
            .cost = 1,
        },
        .{
            .id = "costly.exact",
            .source_backend = .heaven_native,
            .target_backend = .javascript,
            .capability = .async_streams,
            .delivery = .adapted,
            .fidelity = .exact,
            .cost = 100,
        },
    };
    const selected = select(&providers, .{
        .target_backend = .javascript,
        .capability = .async_streams,
        .max_fidelity = .partial,
    }) orelse return error.MissingProvider;
    try std.testing.expectEqualStrings("costly.exact", selected.provider.id);
}

test "equal candidates resolve by stable provider ID" {
    const providers = [_]ProviderDescriptor{
        .{
            .id = "provider.z",
            .source_backend = .beam,
            .target_backend = .javascript,
            .capability = .actors,
            .delivery = .adapted,
            .fidelity = .normalized,
            .cost = 7,
        },
        .{
            .id = "provider.a",
            .source_backend = .heaven_native,
            .target_backend = .javascript,
            .capability = .actors,
            .delivery = .adapted,
            .fidelity = .normalized,
            .cost = 7,
        },
    };
    const selected = select(&providers, .{
        .target_backend = .javascript,
        .capability = .actors,
        .max_fidelity = .normalized,
    }) orelse return error.MissingProvider;
    try std.testing.expectEqualStrings("provider.a", selected.provider.id);
}

test "planner rejects a cross-backend provider mislabeled as native" {
    const providers = [_]ProviderDescriptor{
        .{
            .id = "foreign.native.claim",
            .source_backend = .beam,
            .target_backend = .javascript,
            .capability = .actors,
            .delivery = .native,
            .fidelity = .exact,
        },
        .{
            .id = "portable.actor.adapter",
            .source_backend = .heaven_native,
            .target_backend = .javascript,
            .capability = .actors,
            .delivery = .adapted,
            .fidelity = .exact,
        },
    };
    const selected = select(&providers, .{
        .target_backend = .javascript,
        .capability = .actors,
    }) orelse return error.MissingProvider;
    try std.testing.expectEqualStrings("portable.actor.adapter", selected.provider.id);
}

test "Hab Web Target is distinct from generic JavaScript" {
    const providers = [_]ProviderDescriptor{
        .{
            .id = "javascript.dom.generic",
            .source_backend = .javascript,
            .target_backend = .javascript,
            .capability = .dom,
            .delivery = .native,
            .fidelity = .partial,
        },
        .{
            .id = "hab.web.dom",
            .source_backend = .hab_web,
            .target_backend = .hab_web,
            .capability = .dom,
            .delivery = .native,
            .fidelity = .exact,
        },
    };
    const selected = select(&providers, .{
        .target_backend = .hab_web,
        .capability = .dom,
        .max_fidelity = .exact,
    }) orelse return error.MissingProvider;
    try std.testing.expectEqualStrings("hab.web.dom", selected.provider.id);
}


test "JavaScript backend profile selection never leaks browser capabilities into standalone" {
    const providers = [_]ProviderDescriptor{
        .{
            .id = "js.browser.dom",
            .source_backend = .javascript,
            .target_backend = .javascript,
            .target_profile = .javascript_browser,
            .capability = .dom,
            .delivery = .native,
            .fidelity = .exact,
        },
        .{
            .id = "js.standalone.dom",
            .source_backend = .javascript,
            .target_backend = .javascript,
            .target_profile = .javascript_standalone,
            .capability = .dom,
            .delivery = .emulated,
            .fidelity = .lossy,
        },
    };
    try std.testing.expect(select(&providers, .{
        .target_backend = .javascript,
        .target_profile = .javascript_standalone,
        .capability = .dom,
        .max_fidelity = .exact,
    }) == null);
    const browser = select(&providers, .{
        .target_backend = .javascript,
        .target_profile = .javascript_browser,
        .capability = .dom,
        .max_fidelity = .exact,
    }) orelse return error.MissingProvider;
    try std.testing.expectEqualStrings("js.browser.dom", browser.provider.id);
}

test "WASM freestanding, WASI Preview 1 and WASI Component are distinct profiles" {
    const providers = [_]ProviderDescriptor{
        .{
            .id = "wasm.freestanding.host-imports",
            .source_backend = .wasm,
            .target_backend = .wasm,
            .target_profile = .wasm_freestanding,
            .capability = .filesystem,
            .delivery = .adapted,
            .fidelity = .partial,
        },
        .{
            .id = "wasm.wasi-preview1",
            .source_backend = .wasm,
            .target_backend = .wasm,
            .target_profile = .wasm_wasi_preview1,
            .capability = .filesystem,
            .delivery = .native,
            .fidelity = .partial,
        },
        .{
            .id = "wasm.wasi-component",
            .source_backend = .wasm,
            .target_backend = .wasm,
            .target_profile = .wasm_wasi_component,
            .capability = .filesystem,
            .delivery = .native,
            .fidelity = .exact,
        },
    };
    const profiles = [_]TargetProfile{
        .wasm_freestanding,
        .wasm_wasi_preview1,
        .wasm_wasi_component,
    };
    const expected = [_][]const u8{
        "wasm.freestanding.host-imports",
        "wasm.wasi-preview1",
        "wasm.wasi-component",
    };
    for (profiles, expected) |profile, provider_id| {
        const selected = select(&providers, .{
            .target_backend = .wasm,
            .target_profile = profile,
            .capability = .filesystem,
            .max_fidelity = .lossy,
        }) orelse return error.MissingProvider;
        try std.testing.expectEqualStrings(provider_id, selected.provider.id);
    }
}

test "generic backend requests do not select a profile-specific provider" {
    const providers = [_]ProviderDescriptor{.{
        .id = "js.browser.fetch",
        .source_backend = .javascript,
        .target_backend = .javascript,
        .target_profile = .javascript_browser,
        .capability = .web_fetch,
        .delivery = .native,
        .fidelity = .exact,
    }};
    try std.testing.expect(select(&providers, .{
        .target_backend = .javascript,
        .capability = .web_fetch,
    }) == null);
}


pub const PlanEntry = struct {
    request_index: usize,
    selection: Selection,
};

/// An all-or-nothing batch plan. Provider descriptors and their ID slices are
/// borrowed from the registry; the registry must outlive this plan.
pub const Plan = struct {
    allocator: std.mem.Allocator,
    entries: []PlanEntry,

    pub fn deinit(self: *Plan) void {
        self.allocator.free(self.entries);
        self.entries = &.{};
    }
};

pub const PlanError = RegistryError || error{
    DuplicateRequest,
    MissingCapability,
    OutOfMemory,
};

/// Resolve a set of independent capability requirements atomically.
///
/// Request order is preserved. Each request is selected with the same stable
/// single-provider ranking as select(). No partial plan escapes on failure.
/// This is batch planning, not multi-provider composition: every requested
/// capability must be satisfied by one descriptor.
pub fn planAll(
    allocator: std.mem.Allocator,
    providers: []const ProviderDescriptor,
    requests: []const Request,
) PlanError!Plan {
    try validateRegistry(providers);
    const entries = allocator.alloc(PlanEntry, requests.len) catch return error.OutOfMemory;
    errdefer allocator.free(entries);

    // Validate the request set before provider selection so an earlier
    // missing provider cannot mask a duplicate requirement later in the batch.
    for (requests, 0..) |request, request_index| {
        for (requests[0..request_index]) |previous| {
            if (previous.target_backend == request.target_backend and
                previous.capability == request.capability)
            {
                return error.DuplicateRequest;
            }
        }
    }

    for (requests, 0..) |request, request_index| {
        const selected = select(providers, request) orelse return error.MissingCapability;
        entries[request_index] = .{
            .request_index = request_index,
            .selection = selected,
        };
    }

    return .{ .allocator = allocator, .entries = entries };
}

test "batch planner preserves request order and chooses deterministic providers" {
    const providers = [_]ProviderDescriptor{
        .{
            .id = "js.dom.native",
            .source_backend = .javascript,
            .target_backend = .javascript,
            .capability = .dom,
            .delivery = .native,
            .fidelity = .exact,
        },
        .{
            .id = "beam.actors.adapter",
            .source_backend = .beam,
            .target_backend = .javascript,
            .capability = .actors,
            .delivery = .adapted,
            .fidelity = .exact,
        },
    };
    const requests = [_]Request{
        .{ .target_backend = .javascript, .capability = .actors },
        .{ .target_backend = .javascript, .capability = .dom },
    };
    var plan = try planAll(std.testing.allocator, &providers, &requests);
    defer plan.deinit();

    try std.testing.expectEqual(@as(usize, 2), plan.entries.len);
    try std.testing.expectEqual(@as(usize, 0), plan.entries[0].request_index);
    try std.testing.expectEqualStrings("beam.actors.adapter", plan.entries[0].selection.provider.id);
    try std.testing.expectEqual(@as(usize, 1), plan.entries[1].request_index);
    try std.testing.expectEqualStrings("js.dom.native", plan.entries[1].selection.provider.id);
}

test "batch planner fails atomically when any capability is unavailable" {
    const providers = [_]ProviderDescriptor{.{
        .id = "js.dom.native",
        .source_backend = .javascript,
        .target_backend = .javascript,
        .capability = .dom,
        .delivery = .native,
        .fidelity = .exact,
    }};
    const requests = [_]Request{
        .{ .target_backend = .javascript, .capability = .dom },
        .{ .target_backend = .javascript, .capability = .tls },
    };
    try std.testing.expectError(
        error.MissingCapability,
        planAll(std.testing.allocator, &providers, &requests),
    );
}

test "batch planner rejects duplicate target capability requirements" {
    const requests = [_]Request{
        .{ .target_backend = .javascript, .capability = .dom },
        .{ .target_backend = .javascript, .capability = .dom, .max_fidelity = .partial },
    };
    try std.testing.expectError(
        error.DuplicateRequest,
        planAll(std.testing.allocator, &.{}, &requests),
    );
}


test "JVM classfile profile is distinct from generic JVM backend" {
    const providers = [_]ProviderDescriptor{.{
        .id = "jvm.classfile.default",
        .source_backend = .jvm,
        .target_backend = .jvm,
        .target_profile = .jvm_classfile,
        .capability = .actors,
        .delivery = .native,
        .fidelity = .partial,
    }};
    try std.testing.expect(select(&providers, .{
        .target_backend = .jvm,
        .capability = .actors,
        .max_fidelity = .lossy,
    }) == null);
    const selected = select(&providers, .{
        .target_backend = .jvm,
        .target_profile = .jvm_classfile,
        .capability = .actors,
        .max_fidelity = .lossy,
    }) orelse return error.MissingProvider;
    try std.testing.expectEqualStrings("jvm.classfile.default", selected.provider.id);
}
