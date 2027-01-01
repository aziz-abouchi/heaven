//! Bounded orchestration boundary for heterogeneous reasoning adapters.
//! Adapters can contribute evidence, but cannot certify their own results.
const std = @import("std");
const reasoning = @import("knowledge_reasoning");
const assertion = @import("assertion");
const triple = @import("triple");
const knowledge_store = @import("knowledge_store");
const rdfs = @import("knowledge_rdfs");
const prolog = @import("prolog");
const kanren_expr = @import("kanren_expr");
const expr = @import("expr");

const Allocator = std.mem.Allocator;

pub const MAX_QUERY_BYTES: usize = 64 * 1024;
pub const MAX_ADAPTERS_PER_QUERY: usize = 32;
pub const MAX_REQUEST_FILTERS: usize = 16;
pub const MAX_RESULTS_PER_QUERY: usize = 4096;
pub const MAX_ADAPTER_NAME_BYTES: usize = 128;
pub const MAX_CAPABILITIES_PER_ADAPTER: usize = 16;
pub const MAX_RDFS_SOURCE_ASSERTIONS: usize = 4096;
pub const MAX_RDFS_EDGE_INSPECTIONS: usize = 250_000;
pub const MAX_PROLOG_CLAUSE_INSPECTIONS: usize = 100_000;
pub const MAX_KANREN_FACT_INSPECTIONS: usize = 100_000;

pub const Capability = enum {
    ontology,
    relational_logic,
    theorem_proving,
    constraints,
    language_model,
    semantic_search,
    knowledge_extraction,
};

pub const Request = struct {
    query: []const u8,
    required: []const Capability = &.{},
    preferred_engines: []const reasoning.Engine = &.{},
    max_engines: usize = MAX_ADAPTERS_PER_QUERY,
    max_results: usize = 128,
};

pub const InvocationStatus = enum { completed, failed };

pub const Invocation = struct {
    adapter_name: []const u8,
    engine: reasoning.Engine,
    status: InvocationStatus,
    result_count: usize,
};

pub const AdapterFn = *const fn (
    context: *anyopaque,
    request: Request,
    collector: *const Collector,
) anyerror!void;

/// The adapter may only add results through emit(); storage and trust checks
/// remain owned by the orchestrator.
pub const Collector = struct {
    allocator: Allocator,
    results: *std.ArrayListUnmanaged(reasoning.Result),
    limit: usize,
    engine: reasoning.Engine,
    trust_ceiling: reasoning.Trust,

    pub fn remaining(self: *const Collector) usize {
        return if (self.results.items.len >= self.limit) 0 else self.limit - self.results.items.len;
    }

    pub fn emit(self: *const Collector, proposed: reasoning.Result) !void {
        if (self.results.items.len >= self.limit) return error.ResultLimitExceeded;
        if (proposed.evidence.trust == .kernel_checked or
            proposed.evidence.outcome == .locally_verified)
        {
            return error.AdapterCannotCertify;
        }

        const subject = try self.allocator.dupe(u8, proposed.subject);
        errdefer self.allocator.free(subject);
        const predicate = try self.allocator.dupe(u8, proposed.predicate);
        errdefer self.allocator.free(predicate);
        const object = try self.allocator.dupe(u8, proposed.object);
        errdefer self.allocator.free(object);
        const rule_id = if (proposed.evidence.rule_id) |value|
            try self.allocator.dupe(u8, value)
        else
            null;
        errdefer if (rule_id) |value| self.allocator.free(value);
        const premises = try self.allocator.dupe(
            assertion.PremiseRef,
            proposed.evidence.premises,
        );
        errdefer self.allocator.free(premises);

        var evidence = proposed.evidence;
        evidence.engine = self.engine;
        if (trustRank(evidence.trust) > trustRank(self.trust_ceiling)) {
            evidence.trust = self.trust_ceiling;
        }
        evidence.rule_id = rule_id;
        evidence.premises = premises;

        try self.results.append(self.allocator, .{
            .evidence = evidence,
            .subject = subject,
            .predicate = predicate,
            .object = object,
        });
    }
};

pub const Adapter = struct {
    /// Stable identifier such as "heaven.rdfs", "z3.local", or "mathlib.index".
    name: []const u8,
    engine: reasoning.Engine,
    capabilities: []const Capability,
    /// Borrowed context; it must outlive the registry and every execution using it.
    context: *anyopaque,
    execute: AdapterFn,
};

const RegisteredAdapter = struct {
    adapter: Adapter,
    trust_ceiling: reasoning.Trust,
};

pub const Registry = struct {
    allocator: Allocator,
    adapters: std.ArrayListUnmanaged(RegisteredAdapter) = .{},

    pub fn init(allocator: Allocator) Registry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Registry) void {
        for (self.adapters.items) |registered| {
            self.allocator.free(registered.adapter.name);
            if (registered.adapter.capabilities.len > 0) self.allocator.free(registered.adapter.capabilities);
        }
        self.adapters.deinit(self.allocator);
    }

    pub fn register(self: *Registry, adapter: Adapter) !void {
        return self.registerWithTrustCeiling(adapter, .untrusted);
    }

    /// Non-default ceilings are reserved for built-in adapters registered by
    /// trusted host code in this module. External adapters always use register().
    fn registerWithTrustCeiling(
        self: *Registry,
        adapter: Adapter,
        trust_ceiling: reasoning.Trust,
    ) !void {
        if (!validAdapterName(adapter.name)) return error.InvalidAdapterName;
        if (adapter.capabilities.len == 0 or adapter.capabilities.len > MAX_CAPABILITIES_PER_ADAPTER)
            return error.CapabilityLimitExceeded;
        if (self.adapters.items.len >= MAX_ADAPTERS_PER_QUERY) return error.AdapterLimitExceeded;
        for (self.adapters.items) |existing| {
            if (std.mem.eql(u8, existing.adapter.name, adapter.name)) return error.DuplicateAdapter;
        }
        for (adapter.capabilities, 0..) |capability, index| {
            for (adapter.capabilities[index + 1 ..]) |other| {
                if (capability == other) return error.DuplicateCapability;
            }
        }

        // Registry metadata is owned: callers may release or mutate their
        // declaration buffers immediately after registration.
        const owned_name = try self.allocator.dupe(u8, adapter.name);
        errdefer self.allocator.free(owned_name);
        const owned_capabilities = try self.allocator.dupe(Capability, adapter.capabilities);
        errdefer if (owned_capabilities.len > 0) self.allocator.free(owned_capabilities);

        var owned_adapter = adapter;
        owned_adapter.name = owned_name;
        owned_adapter.capabilities = owned_capabilities;
        try self.adapters.append(self.allocator, .{
            .adapter = owned_adapter,
            .trust_ceiling = trust_ceiling,
        });
    }
};

pub const Report = struct {
    allocator: Allocator,
    results: std.ArrayListUnmanaged(reasoning.Result) = .{},
    invocations: std.ArrayListUnmanaged(Invocation) = .{},

    fn init(allocator: Allocator) Report {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Report) void {
        for (self.results.items) |result| {
            self.allocator.free(result.subject);
            self.allocator.free(result.predicate);
            self.allocator.free(result.object);
            if (result.evidence.rule_id) |rule| self.allocator.free(rule);
            if (result.evidence.premises.len > 0) self.allocator.free(result.evidence.premises);
        }
        for (self.invocations.items) |invocation| {
            self.allocator.free(invocation.adapter_name);
        }
        self.results.deinit(self.allocator);
        self.invocations.deinit(self.allocator);
    }
};

pub const Orchestrator = struct {
    allocator: Allocator,
    registry: *const Registry,

    pub fn init(allocator: Allocator, registry: *const Registry) Orchestrator {
        return .{ .allocator = allocator, .registry = registry };
    }

    /// Runs matching adapters sequentially under hard query, adapter and result
    /// limits. Adapter failures are isolated and reported; other adapters run.
    pub fn execute(self: *const Orchestrator, request: Request) !Report {
        if (request.query.len > MAX_QUERY_BYTES) return error.QueryTooLarge;
        if (request.required.len > MAX_REQUEST_FILTERS) return error.TooManyRequiredCapabilities;
        if (request.preferred_engines.len > MAX_REQUEST_FILTERS) return error.TooManyPreferredEngines;

        var report = Report.init(self.allocator);
        errdefer report.deinit();

        const engine_limit = @min(request.max_engines, MAX_ADAPTERS_PER_QUERY);
        const result_limit = @min(request.max_results, MAX_RESULTS_PER_QUERY);
        var selected: usize = 0;

        for (self.registry.adapters.items) |registered| {
            const adapter = registered.adapter;
            if (selected >= engine_limit) break;
            if (!supportsRequired(adapter.capabilities, request.required)) continue;
            if (!isPreferred(adapter.engine, request.preferred_engines)) continue;

            selected += 1;
            const before = report.results.items.len;
            var collector = Collector{
                .allocator = self.allocator,
                .results = &report.results,
                .limit = result_limit,
                .engine = adapter.engine,
                .trust_ceiling = registered.trust_ceiling,
            };
            var status: InvocationStatus = .completed;
            adapter.execute(adapter.context, request, &collector) catch {
                discardResultsFrom(self.allocator, &report.results, before);
                status = .failed;
            };

            const owned_adapter_name = try self.allocator.dupe(u8, adapter.name);
            errdefer self.allocator.free(owned_adapter_name);
            try report.invocations.append(self.allocator, .{
                .adapter_name = owned_adapter_name,
                .engine = adapter.engine,
                .status = status,
                .result_count = report.results.items.len - before,
            });
        }

        return report;
    }
};

fn validAdapterName(name: []const u8) bool {
    if (name.len == 0 or name.len > MAX_ADAPTER_NAME_BYTES) return false;
    if (!(std.ascii.isLower(name[0]) or std.ascii.isDigit(name[0]))) return false;
    for (name) |character| {
        if (!(std.ascii.isLower(character) or std.ascii.isDigit(character) or
            character == '.' or character == '-' or character == '_'))
        {
            return false;
        }
    }
    return true;
}

fn trustRank(trust: reasoning.Trust) u8 {
    return switch (trust) {
        .untrusted => 0,
        .source_asserted => 1,
        .derived => 2,
        .inferred => 3,
        .externally_claimed => 4,
        .kernel_checked => 5,
    };
}

fn supportsRequired(available: []const Capability, required: []const Capability) bool {
    for (required) |wanted| {
        var found = false;
        for (available) |candidate| {
            if (candidate == wanted) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

fn isPreferred(engine: reasoning.Engine, preferred: []const reasoning.Engine) bool {
    if (preferred.len == 0) return true;
    for (preferred) |candidate| {
        if (candidate == engine) return true;
    }
    return false;
}

test "orchestrator routes by capability and preserves adapter provenance" {
    const TestAdapter = struct {
        calls: usize = 0,

        fn run(context: *anyopaque, request: Request, collector: *const Collector) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(context));
            self.calls += 1;
            try collector.emit(.{
                .evidence = .{
                    .engine = .llm, // The registry identity must override adapter claims.
                    .outcome = .candidate,
                    .trust = .inferred, // External adapters cannot self-assign inferred trust.
                },
                .subject = request.query,
                .predicate = "suggests",
                .object = "candidate",
            });
        }
    };

    var test_adapter = TestAdapter{};
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.register(.{
        .name = "heaven.test-ontology",
        .engine = .ontology,
        .capabilities = &.{.ontology},
        .context = @ptrCast(&test_adapter),
        .execute = TestAdapter.run,
    });

    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);
    var report = try orchestrator.execute(.{
        .query = "What is a subclass?",
        .required = &.{.ontology},
    });
    defer report.deinit();

    try std.testing.expectEqual(@as(usize, 1), test_adapter.calls);
    try std.testing.expectEqual(@as(usize, 1), report.results.items.len);
    try std.testing.expectEqual(reasoning.Engine.ontology, report.results.items[0].evidence.engine);
    try std.testing.expectEqual(reasoning.Trust.untrusted, report.results.items[0].evidence.trust);
    try std.testing.expectEqual(InvocationStatus.completed, report.invocations.items[0].status);
}

test "orchestrator isolates adapters that attempt to self-certify" {
    const ForgingAdapter = struct {
        fn run(_: *anyopaque, _: Request, collector: *const Collector) anyerror!void {
            try collector.emit(.{
                .evidence = .{
                    .engine = .ontology,
                    .outcome = .locally_verified,
                    .trust = .kernel_checked,
                },
                .subject = "s",
                .predicate = "p",
                .object = "o",
            });
        }
    };

    var context: u8 = 0;
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.register(.{
        .name = "untrusted.remote",
        .engine = .llm,
        .capabilities = &.{.language_model},
        .context = @ptrCast(&context),
        .execute = ForgingAdapter.run,
    });

    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);
    var report = try orchestrator.execute(.{ .query = "prove this" });
    defer report.deinit();

    try std.testing.expectEqual(@as(usize, 0), report.results.items.len);
    try std.testing.expectEqual(InvocationStatus.failed, report.invocations.items[0].status);
}

test "registry rejects oversized names and duplicate capabilities" {
    var context: u8 = 0;
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();

    const long_name = [_]u8{'a'} ** (MAX_ADAPTER_NAME_BYTES + 1);
    try std.testing.expectError(error.InvalidAdapterName, registry.register(.{
        .name = &long_name,
        .engine = .llm,
        .capabilities = &.{.language_model},
        .context = @ptrCast(&context),
        .execute = struct {
            fn run(_: *anyopaque, _: Request, _: *const Collector) anyerror!void {}
        }.run,
    }));
    try std.testing.expectError(error.DuplicateCapability, registry.register(.{
        .name = "test.duplicate-capability",
        .engine = .llm,
        .capabilities = &.{ .ontology, .ontology },
        .context = @ptrCast(&context),
        .execute = struct {
            fn run(_: *anyopaque, _: Request, _: *const Collector) anyerror!void {}
        }.run,
    }));
}

test "orchestrator bounds request routing filters" {
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);
    const too_many_required = [_]Capability{.ontology} ** (MAX_REQUEST_FILTERS + 1);
    const too_many_preferred = [_]reasoning.Engine{.ontology} ** (MAX_REQUEST_FILTERS + 1);
    try std.testing.expectError(error.TooManyRequiredCapabilities, orchestrator.execute(.{
        .query = "bounded",
        .required = &too_many_required,
    }));
    try std.testing.expectError(error.TooManyPreferredEngines, orchestrator.execute(.{
        .query = "bounded",
        .preferred_engines = &too_many_preferred,
    }));
}

test "orchestrator enforces query and adapter limits" {
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);

    const oversized = [_]u8{'x'} ** (MAX_QUERY_BYTES + 1);
    try std.testing.expectError(error.QueryTooLarge, orchestrator.execute(.{ .query = &oversized }));
}
test "registry owns adapter metadata and reports outlive the registry" {
    const TestAdapter = struct {
        fn run(_: *anyopaque, request: Request, collector: *const Collector) anyerror!void {
            try collector.emit(.{
                .evidence = .{ .engine = .llm, .outcome = .candidate, .trust = .untrusted },
                .subject = request.query,
                .predicate = "suggests",
                .object = "owned",
            });
        }
    };

    const allocator = std.testing.allocator;
    var context: u8 = 0;
    const source_name = try allocator.dupe(u8, "test.owned");
    const source_capabilities = try allocator.dupe(Capability, &.{.ontology});
    var registry = Registry.init(allocator);
    var registry_deinitialized = false;
    defer if (!registry_deinitialized) registry.deinit();

    try registry.register(.{
        .name = source_name,
        .engine = .ontology,
        .capabilities = source_capabilities,
        .context = @ptrCast(&context),
        .execute = TestAdapter.run,
    });
    allocator.free(source_name);
    allocator.free(source_capabilities);

    const orchestrator = Orchestrator.init(allocator, &registry);
    var report = try orchestrator.execute(.{ .query = "owned metadata", .required = &.{.ontology} });
    defer report.deinit();

    registry.deinit();
    registry_deinitialized = true;
    try std.testing.expectEqualStrings("test.owned", report.invocations.items[0].adapter_name);
    try std.testing.expectEqualStrings("owned metadata", report.results.items[0].subject);
}

/// Roll back partial output from a failed adapter so callers never mistake a
/// partial stream for a complete result set.
fn discardResultsFrom(
    allocator: Allocator,
    results: *std.ArrayListUnmanaged(reasoning.Result),
    start: usize,
) void {
    for (results.items[start..]) |result| {
        allocator.free(result.subject);
        allocator.free(result.predicate);
        allocator.free(result.object);
        if (result.evidence.rule_id) |rule| allocator.free(rule);
        if (result.evidence.premises.len > 0) allocator.free(result.evidence.premises);
    }
    results.items.len = start;
}

/// Context for the built-in RDFS adapter. The caller owns both this context
/// and the read-only source store for at least as long as the registry uses it.

/// Owned, bounded projection of one KnowledgeStore snapshot into both
/// relational engines. The engines receive the same canonical RDF triple
/// relation; the source Store remains authoritative and unchanged. The
/// projection is frozen by convention after init; its engine fields remain
/// mutable because their query APIs are stateful.
pub const MAX_LOGIC_IMPORT_ASSERTIONS: usize = 100_000;
pub const MAX_LOGIC_IMPORT_BYTES: usize = 64 * 1024 * 1024;
pub const MAX_LOGIC_NODE_FIELD_BYTES: usize = 1024 * 1024;

pub const KnowledgeLogicSnapshot = struct {
    allocator: Allocator,
    core_store: expr.Store,
    kanren: kanren_expr.Kanren,
    prolog_engine: prolog.PrologEngine,
    source_snapshot_id: assertion.SnapshotId,
    assertion_count: usize,

    /// Heap allocation is intentional: Kanren stores a pointer to core_store.
    /// Returning this self-referential aggregate by value would leave that
    /// pointer aimed at the initializer's stack frame.
    pub fn init(allocator: Allocator, source: *const knowledge_store.Store) !*KnowledgeLogicSnapshot {
        return initBounded(allocator, source, MAX_LOGIC_IMPORT_ASSERTIONS, MAX_LOGIC_IMPORT_BYTES);
    }

    fn initBounded(
        allocator: Allocator,
        source: *const knowledge_store.Store,
        max_assertions: usize,
        max_bytes: usize,
    ) !*KnowledgeLogicSnapshot {
        if (source.count() > max_assertions) return error.LogicImportAssertionLimitExceeded;

        const snapshot = try allocator.create(KnowledgeLogicSnapshot);
        snapshot.* = .{
            .allocator = allocator,
            .core_store = expr.Store.init(allocator),
            .kanren = undefined,
            .prolog_engine = prolog.PrologEngine.init(allocator),
            .source_snapshot_id = source.snapshotId(),
            .assertion_count = source.count(),
        };
        snapshot.kanren = kanren_expr.Kanren.init(&snapshot.core_store, allocator);
        errdefer snapshot.deinit();

        var imported_bytes: usize = 0;
        for (source.assertions.items) |item| {
            const subject = try encodeKnowledgeNode(allocator, item.triple.subject);
            defer allocator.free(subject);
            const predicate = try encodeKnowledgeNode(allocator, item.triple.predicate);
            defer allocator.free(predicate);
            const object = try encodeKnowledgeNode(allocator, item.triple.object);
            defer allocator.free(object);

            // Both engines own a copy of every encoded node. Account for
            // both string payload copies, not just the temporary encoding.
            const encoded_nodes = [_][]const u8{ subject, predicate, object };
            for (encoded_nodes) |encoded| {
                if (imported_bytes > max_bytes or encoded.len > (max_bytes - imported_bytes) / 2)
                    return error.LogicImportByteLimitExceeded;
                imported_bytes += encoded.len * 2;
            }

            // One canonical relation is shared by the two engines. Lower-case
            // hex atoms are constants in Prolog and symbols in Core/miniKanren.
            const subject_id = try snapshot.core_store.sym(subject);
            const predicate_id = try snapshot.core_store.sym(predicate);
            const object_id = try snapshot.core_store.sym(object);
            const fact = try snapshot.core_store.relation(
                "rdf_triple",
                &.{ subject_id, predicate_id, object_id },
                &.{},
            );
            try snapshot.kanren.assertFact(fact);
            try snapshot.prolog_engine.addFactDup("rdf_triple", &.{ subject, predicate, object });
        }

        return snapshot;
    }

    pub fn deinit(self: *KnowledgeLogicSnapshot) void {
        const allocator = self.allocator;
        self.kanren.deinit();
        self.prolog_engine.deinit();
        self.core_store.deinit();
        allocator.destroy(self);
    }

    /// Build a three-hole Core pattern for miniKanren's rdf_triple/3 relation.
    /// The caller owns the returned pattern through this snapshot's Core Store.
    pub fn triplePattern(
        self: *KnowledgeLogicSnapshot,
        subject_hole: u32,
        predicate_hole: u32,
        object_hole: u32,
    ) !expr.Id {
        const subject = try self.core_store.hole(subject_hole);
        const predicate = try self.core_store.hole(predicate_hole);
        const object = try self.core_store.hole(object_hole);
        return self.core_store.relation("rdf_triple", &.{ subject, predicate, object }, &.{});
    }
};

fn appendHex(allocator: Allocator, output: *std.ArrayListUnmanaged(u8), bytes: []const u8) !void {
    const digits = "0123456789abcdef";
    for (bytes) |byte| {
        try output.append(allocator, digits[byte >> 4]);
        try output.append(allocator, digits[byte & 0x0f]);
    }
}

fn encodeKnowledgeNode(allocator: Allocator, node: triple.Node) ![]u8 {
    var output: std.ArrayListUnmanaged(u8) = .{};
    errdefer output.deinit(allocator);
    switch (node) {
        .resource => |resource| switch (resource) {
            .uri => |uri| {
                if (uri.len > MAX_LOGIC_NODE_FIELD_BYTES) return error.LogicNodeFieldTooLarge;
                try output.append(allocator, 'u');
                try appendHex(allocator, &output, uri);
            },
            .blank => |blank| {
                if (blank.source_id.len > MAX_LOGIC_NODE_FIELD_BYTES or
                    blank.label.len > MAX_LOGIC_NODE_FIELD_BYTES or
                    (blank.revision orelse "").len > MAX_LOGIC_NODE_FIELD_BYTES)
                    return error.LogicNodeFieldTooLarge;
                try output.append(allocator, 'b');
                try appendHex(allocator, &output, blank.source_id);
                try output.append(allocator, '_');
                if (blank.revision) |revision| {
                    try appendHex(allocator, &output, revision);
                } else {
                    try output.append(allocator, 'n');
                }
                try output.append(allocator, '_');
                try appendHex(allocator, &output, blank.label);
            },
        },
        .literal => |literal| {
            if (literal.lexical.len > MAX_LOGIC_NODE_FIELD_BYTES or
                (literal.datatype orelse "").len > MAX_LOGIC_NODE_FIELD_BYTES or
                (literal.language orelse "").len > MAX_LOGIC_NODE_FIELD_BYTES)
                return error.LogicNodeFieldTooLarge;
            try output.append(allocator, 'l');
            try appendHex(allocator, &output, literal.lexical);
            try output.append(allocator, '_');
            if (literal.datatype) |datatype| {
                try appendHex(allocator, &output, datatype);
            } else {
                try output.append(allocator, 'n');
            }
            try output.append(allocator, '_');
            if (literal.language) |language| {
                try appendHex(allocator, &output, language);
            } else {
                try output.append(allocator, 'n');
            }
        },
    }
    return output.toOwnedSlice(allocator);
}

test "KnowledgeStore snapshot is projected identically into Prolog and miniKanren" {
    var source = knowledge_store.Store.init(std.testing.allocator);
    defer source.deinit();
    _ = try source.add(.{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "https://example.test/alice" } },
            .predicate = .{ .resource = .{ .uri = "https://example.test/name" } },
            .object = .{ .literal = .{ .lexical = "Alice, A.", .language = "en" } },
        },
        .status = .imported,
        .provenance = .{ .source = .rdf, .source_id = "fixture" },
    });

    var snapshot = try KnowledgeLogicSnapshot.init(std.testing.allocator, &source);
    defer snapshot.deinit();
    try std.testing.expectEqual(source.snapshotId().low, snapshot.source_snapshot_id.low);
    try std.testing.expectEqual(@as(usize, 1), snapshot.assertion_count);

    const goal = snapshot.prolog_engine.parseAtom("rdf_triple(S, P, O)") orelse return error.InvalidTestGoal;
    var prolog_answers = try snapshot.prolog_engine.solveCheckedBounded(goal, std.testing.allocator, 10);
    defer prolog_answers.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), prolog_answers.items.len);
    try std.testing.expect(std.mem.startsWith(u8, prolog_answers.items[0].resolve("S"), "u"));

    const pattern = try snapshot.triplePattern(0, 1, 2);
    var kanren_answers = try snapshot.kanren.queryPatternBounded(pattern, 10, 10);
    defer kanren_answers.deinit();
    try std.testing.expectEqual(@as(usize, 1), kanren_answers.len());

    // The same snapshot is also usable through the orchestrator adapters.
    const orchestrator_pattern = try snapshot.triplePattern(10, 11, 12);
    var prolog_context = PrologContext{ .allocator = std.testing.allocator, .engine = &snapshot.prolog_engine };
    var kanren_context = KanrenContext{ .engine = &snapshot.kanren, .pattern = orchestrator_pattern };
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registerProlog(&registry, &prolog_context);
    try registerKanren(&registry, &kanren_context);
    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);

    var prolog_report = try orchestrator.execute(.{
        .query = "rdf_triple(S, P, O)",
        .required = &.{.relational_logic},
        .preferred_engines = &.{.prolog},
    });
    defer prolog_report.deinit();
    try std.testing.expectEqual(@as(usize, 1), prolog_report.results.items.len);
    try std.testing.expectEqual(reasoning.Trust.untrusted, prolog_report.results.items[0].evidence.trust);

    var kanren_report = try orchestrator.execute(.{
        .query = "rdf_triple(?10, ?11, ?12)",
        .required = &.{.relational_logic},
        .preferred_engines = &.{.minikanren},
    });
    defer kanren_report.deinit();
    try std.testing.expectEqual(@as(usize, 1), kanren_report.results.items.len);
    try std.testing.expectEqual(reasoning.Trust.untrusted, kanren_report.results.items[0].evidence.trust);

    // Import is a read-only projection; no assertion or provenance is rewritten.
    try std.testing.expectEqual(@as(usize, 1), source.count());
    try std.testing.expectEqual(assertion.Status.imported, source.get(0).?.status);
}

test "RDF node encoding is typed, unambiguous and Prolog-token safe" {
    const allocator = std.testing.allocator;
    const uri = try encodeKnowledgeNode(allocator, .{ .resource = .{ .uri = "a,b (c)" } });
    defer allocator.free(uri);
    const literal = try encodeKnowledgeNode(allocator, .{ .literal = .{
        .lexical = "a,b (c)",
        .language = "en",
    } });
    defer allocator.free(literal);
    const blank = try encodeKnowledgeNode(allocator, .{ .resource = .{ .blank = .{
        .source_id = "dataset,one",
        .revision = "r(1)",
        .label = "node,2",
    } } });
    defer allocator.free(blank);

    try std.testing.expectEqualStrings("u612c6220286329", uri);
    try std.testing.expectEqualStrings("l612c6220286329_n_656e", literal);
    try std.testing.expect(std.mem.startsWith(u8, blank, "b"));
    try std.testing.expect(std.mem.indexOfAny(u8, uri, " ,()") == null);
    try std.testing.expect(std.mem.indexOfAny(u8, literal, " ,()") == null);
    try std.testing.expect(!std.mem.eql(u8, uri, literal));
}

test "KnowledgeStore logic projection accounts for both engine copies" {
    var source = knowledge_store.Store.init(std.testing.allocator);
    defer source.deinit();
    _ = try source.add(.{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:subject" } },
            .predicate = .{ .resource = .{ .uri = "urn:predicate" } },
            .object = .{ .resource = .{ .uri = "urn:object" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });
    try std.testing.expectError(
        error.LogicImportByteLimitExceeded,
        KnowledgeLogicSnapshot.initBounded(std.testing.allocator, &source, 1, 100),
    );
}

test "KnowledgeLogicSnapshot remains tied to its source revision" {
    var source = knowledge_store.Store.init(std.testing.allocator);
    defer source.deinit();
    _ = try source.add(.{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:s1" } },
            .predicate = .{ .resource = .{ .uri = "urn:p" } },
            .object = .{ .resource = .{ .uri = "urn:o1" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });
    var snapshot = try KnowledgeLogicSnapshot.init(std.testing.allocator, &source);
    defer snapshot.deinit();
    const source_revision = snapshot.source_snapshot_id;
    _ = try source.add(.{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:s2" } },
            .predicate = .{ .resource = .{ .uri = "urn:p" } },
            .object = .{ .resource = .{ .uri = "urn:o2" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });
    try std.testing.expect(!source.snapshotId().eql(source_revision));
    try std.testing.expectEqual(@as(usize, 1), snapshot.assertion_count);
    try std.testing.expectEqual(@as(usize, 2), source.count());
}

test "KnowledgeStore logic projection rejects over-budget snapshots" {
    var source = knowledge_store.Store.init(std.testing.allocator);
    defer source.deinit();
    _ = try source.add(.{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "https://example.test/s" } },
            .predicate = .{ .resource = .{ .uri = "https://example.test/p" } },
            .object = .{ .resource = .{ .uri = "https://example.test/o" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });
    try std.testing.expectError(
        error.LogicImportAssertionLimitExceeded,
        KnowledgeLogicSnapshot.initBounded(std.testing.allocator, &source, 0, MAX_LOGIC_IMPORT_BYTES),
    );
}

pub const RdfsContext = struct {
    allocator: Allocator,
    store: *const knowledge_store.Store,
};

pub fn registerRdfs(registry: *Registry, context: *RdfsContext) !void {
    try registry.registerWithTrustCeiling(.{
        .name = "heaven.rdfs",
        .engine = .ontology,
        .capabilities = &.{.ontology},
        .context = @ptrCast(context),
        .execute = runRdfs,
    }, .inferred);
}

fn runRdfs(raw_context: *anyopaque, request: Request, collector: *const Collector) anyerror!void {
    _ = request;
    const context: *RdfsContext = @ptrCast(@alignCast(raw_context));
    const reasoner = rdfs.Reasoner.init(context.allocator);
    var inferred = try reasoner.closeBounded(
        context.store,
        collector.remaining(),
        MAX_RDFS_EDGE_INSPECTIONS,
        MAX_RDFS_SOURCE_ASSERTIONS,
    );
    defer rdfs.Reasoner.deinitResults(context.allocator, &inferred);

    for (inferred.items) |item| {
        const subject = try formatNode(context.allocator, item.triple.subject);
        defer context.allocator.free(subject);
        const predicate = try formatNode(context.allocator, item.triple.predicate);
        defer context.allocator.free(predicate);
        const object = try formatNode(context.allocator, item.triple.object);
        defer context.allocator.free(object);

        try collector.emit(.{
            .evidence = reasoning.Evidence.fromAssertion(item),
            .subject = subject,
            .predicate = predicate,
            .object = object,
        });
    }
}

fn formatNode(allocator: Allocator, node: triple.Node) ![]u8 {
    return switch (node) {
        .resource => |resource| switch (resource) {
            .uri => |uri| try std.fmt.allocPrint(allocator, "<{s}>", .{uri}),
            .blank => |blank| try std.fmt.allocPrint(
                allocator,
                "_:{s}:{s}:{s}",
                .{ blank.source_id, blank.revision orelse "", blank.label },
            ),
        },
        .literal => error.UnexpectedLiteral,
    };
}

test "orchestrator invokes the native RDFS reasoner and retains premise evidence" {
    var store = knowledge_store.Store.init(std.testing.allocator);
    defer store.deinit();

    const subclass_uri = rdfs.RDFS_SUBCLASS_OF;
    _ = try store.add(.{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:heaven:Dog" } },
            .predicate = .{ .resource = .{ .uri = subclass_uri } },
            .object = .{ .resource = .{ .uri = "urn:heaven:Mammal" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });
    _ = try store.add(.{
        .triple = .{
            .subject = .{ .resource = .{ .uri = "urn:heaven:Mammal" } },
            .predicate = .{ .resource = .{ .uri = subclass_uri } },
            .object = .{ .resource = .{ .uri = "urn:heaven:Animal" } },
        },
        .status = .asserted,
        .provenance = .{ .source = .user },
    });

    var context = RdfsContext{ .allocator = std.testing.allocator, .store = &store };
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registerRdfs(&registry, &context);

    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);
    var report = try orchestrator.execute(.{
        .query = "infer subclass closure",
        .required = &.{.ontology},
    });
    defer report.deinit();

    try std.testing.expectEqual(@as(usize, 1), report.results.items.len);
    const result = report.results.items[0];
    try std.testing.expectEqualStrings("<urn:heaven:Dog>", result.subject);
    try std.testing.expectEqualStrings("<urn:heaven:Animal>", result.object);
    try std.testing.expectEqual(reasoning.Engine.ontology, result.evidence.engine);
    try std.testing.expectEqual(reasoning.Trust.inferred, result.evidence.trust);
    try std.testing.expectEqual(@as(usize, 2), result.evidence.premises.len);
}

test "orchestrator rolls back partial output from a failed adapter" {
    const PartialAdapter = struct {
        fn run(_: *anyopaque, _: Request, collector: *const Collector) anyerror!void {
            try collector.emit(.{
                .evidence = .{ .engine = .llm, .outcome = .candidate, .trust = .untrusted },
                .subject = "partial",
                .predicate = "suggests",
                .object = "must-not-escape",
            });
            return error.DeliberateAdapterFailure;
        }
    };

    var context: u8 = 0;
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registry.register(.{
        .name = "test.partial",
        .engine = .llm,
        .capabilities = &.{.language_model},
        .context = @ptrCast(&context),
        .execute = PartialAdapter.run,
    });

    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);
    var report = try orchestrator.execute(.{ .query = "test rollback" });
    defer report.deinit();

    try std.testing.expectEqual(@as(usize, 0), report.results.items.len);
    try std.testing.expectEqual(InvocationStatus.failed, report.invocations.items[0].status);
}

/// Context for the existing bounded Prolog engine. The caller owns the engine
/// and must serialize access: PrologEngine.solve mutates its variable-renaming
/// workspace and is not safe for concurrent calls.
pub const PrologContext = struct {
    allocator: Allocator,
    engine: *prolog.PrologEngine,
};

pub fn registerProlog(registry: *Registry, context: *PrologContext) !void {
    try registry.register(.{
        .name = "heaven.prolog",
        .engine = .prolog,
        .capabilities = &.{.relational_logic},
        .context = @ptrCast(context),
        .execute = runProlog,
    });
}

fn runProlog(raw_context: *anyopaque, request: Request, collector: *const Collector) anyerror!void {
    const context: *PrologContext = @ptrCast(@alignCast(raw_context));
    const goal = context.engine.parseAtom(request.query) orelse return error.InvalidPrologQuery;
    var solutions = try context.engine.solveCheckedBounded(goal, context.allocator, MAX_PROLOG_CLAUSE_INSPECTIONS);
    defer solutions.deinit(context.allocator);

    for (solutions.items) |solution| {
        var rendered: std.ArrayListUnmanaged(u8) = .{};
        defer rendered.deinit(context.allocator);
        var visible: usize = 0;
        var i: usize = 0;
        while (i < @as(usize, solution.count)) : (i += 1) {
            const binding = solution.bindings[i];
            if (binding.name.len == 0 or binding.name[0] < 'A' or binding.name[0] > 'Z') continue;
            if (std.mem.indexOfScalar(u8, binding.name, '_') != null) continue;
            const value = solution.resolve(binding.value);
            if (value.len == 0 or (value[0] >= 'A' and value[0] <= 'Z')) continue;
            if (visible > 0) try rendered.appendSlice(context.allocator, ", ");
            try rendered.appendSlice(context.allocator, binding.name);
            try rendered.appendSlice(context.allocator, " = ");
            try rendered.appendSlice(context.allocator, value);
            visible += 1;
        }
        if (visible == 0) try rendered.appendSlice(context.allocator, "true");
        const object = try rendered.toOwnedSlice(context.allocator);
        defer context.allocator.free(object);

        try collector.emit(.{
            .evidence = .{
                .engine = .prolog,
                .outcome = .candidate,
                .trust = .untrusted,
            },
            .subject = request.query,
            .predicate = "prolog.solution",
            .object = object,
        });
    }
}

test "orchestrator invokes bounded Prolog adapter without upgrading trust" {
    var engine = prolog.PrologEngine.init(std.testing.allocator);
    defer engine.deinit();
    try engine.addFactDup("human", &.{"socrate"});
    try engine.addFactDup("human", &.{"platon"});

    var context = PrologContext{ .allocator = std.testing.allocator, .engine = &engine };
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registerProlog(&registry, &context);

    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);
    var report = try orchestrator.execute(.{
        .query = "human(X)",
        .required = &.{.relational_logic},
        .preferred_engines = &.{.prolog},
    });
    defer report.deinit();

    try std.testing.expectEqual(@as(usize, 2), report.results.items.len);
    try std.testing.expectEqual(reasoning.Engine.prolog, report.results.items[0].evidence.engine);
    try std.testing.expectEqual(reasoning.Trust.untrusted, report.results.items[0].evidence.trust);
    try std.testing.expectEqualStrings("X = socrate", report.results.items[0].object);
}

test "Prolog adapter rejects malformed query without publishing results" {
    var engine = prolog.PrologEngine.init(std.testing.allocator);
    defer engine.deinit();
    var context = PrologContext{ .allocator = std.testing.allocator, .engine = &engine };
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registerProlog(&registry, &context);

    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);
    var report = try orchestrator.execute(.{ .query = "not-a-goal" });
    defer report.deinit();

    try std.testing.expectEqual(@as(usize, 0), report.results.items.len);
    try std.testing.expectEqual(InvocationStatus.failed, report.invocations.items[0].status);
}

/// A miniKanren adapter receives a pre-built Core relation pattern. Keeping
/// pattern construction outside this adapter avoids inventing a second parser.
pub const KanrenContext = struct {
    engine: *kanren_expr.Kanren,
    pattern: expr.Id,
};

pub fn registerKanren(registry: *Registry, context: *KanrenContext) !void {
    try registry.register(.{
        .name = "heaven.minikanren",
        .engine = .minikanren,
        .capabilities = &.{.relational_logic},
        .context = @ptrCast(context),
        .execute = runKanren,
    });
}

fn runKanren(raw_context: *anyopaque, request: Request, collector: *const Collector) anyerror!void {
    const context: *KanrenContext = @ptrCast(@alignCast(raw_context));
    var stream = try context.engine.queryPatternBounded(context.pattern, collector.remaining(), MAX_KANREN_FACT_INSPECTIONS);
    defer stream.deinit();

    for (stream.answers.items) |substitution| {
        var rendered: std.ArrayListUnmanaged(u8) = .{};
        defer rendered.deinit(context.engine.allocator);
        var iterator = substitution.map.iterator();
        var visible: usize = 0;
        while (iterator.next()) |entry| {
            const value = try context.engine.store.toString(entry.value_ptr.*, context.engine.allocator);
            defer context.engine.allocator.free(value);
            if (visible > 0) try rendered.appendSlice(context.engine.allocator, ", ");
            var hole_name: [16]u8 = undefined;
            const hole_text = try std.fmt.bufPrint(&hole_name, "?{d}", .{entry.key_ptr.*});
            try rendered.appendSlice(context.engine.allocator, hole_text);
            try rendered.appendSlice(context.engine.allocator, " = ");
            try rendered.appendSlice(context.engine.allocator, value);
            visible += 1;
        }
        if (visible == 0) try rendered.appendSlice(context.engine.allocator, "true");
        const object = try rendered.toOwnedSlice(context.engine.allocator);
        defer context.engine.allocator.free(object);

        try collector.emit(.{
            .evidence = .{
                .engine = .minikanren,
                .outcome = .candidate,
                .trust = .untrusted,
            },
            .subject = request.query,
            .predicate = "minikanren.solution",
            .object = object,
        });
    }
}

test "orchestrator invokes miniKanren adapter over a Core relation pattern" {
    var store = expr.Store.init(std.testing.allocator);
    defer store.deinit();
    var engine = kanren_expr.Kanren.init(&store, std.testing.allocator);
    defer engine.deinit();
    try engine.assertFact(try store.relation("human", &.{try store.sym("socrate")}, &.{}));
    try engine.assertFact(try store.relation("human", &.{try store.sym("platon")}, &.{}));
    const query_hole = try store.hole(0);
    const pattern = try store.relation("human", &.{query_hole}, &.{});

    var context = KanrenContext{ .engine = &engine, .pattern = pattern };
    var registry = Registry.init(std.testing.allocator);
    defer registry.deinit();
    try registerKanren(&registry, &context);

    const orchestrator = Orchestrator.init(std.testing.allocator, &registry);
    var report = try orchestrator.execute(.{
        .query = "human(?0)",
        .required = &.{.relational_logic},
        .preferred_engines = &.{.minikanren},
    });
    defer report.deinit();

    try std.testing.expectEqual(@as(usize, 2), report.results.items.len);
    try std.testing.expectEqual(reasoning.Engine.minikanren, report.results.items[0].evidence.engine);
    try std.testing.expectEqual(reasoning.Trust.untrusted, report.results.items[0].evidence.trust);
    try std.testing.expect(std.mem.indexOf(u8, report.results.items[0].object, "socrate") != null or
        std.mem.indexOf(u8, report.results.items[1].object, "socrate") != null);
}

test "registry owns bounded adapter metadata" {
    const allocator = std.testing.allocator;
    var registry = Registry.init(allocator);
    defer registry.deinit();

    const name = try allocator.dupe(u8, "test.owned");
    const capabilities = try allocator.dupe(Capability, &.{.ontology});
    var dummy: u8 = 0;
    try registry.register(.{
        .name = name,
        .engine = .ontology,
        .capabilities = capabilities,
        .context = @ptrCast(&dummy),
        .execute = struct {
            fn run(_: *anyopaque, _: Request, _: *const Collector) anyerror!void {}
        }.run,
    });
    allocator.free(name);
    allocator.free(capabilities);

    try std.testing.expectEqualStrings("test.owned", registry.adapters.items[0].adapter.name);
    try std.testing.expectEqual(Capability.ontology, registry.adapters.items[0].adapter.capabilities[0]);
}
