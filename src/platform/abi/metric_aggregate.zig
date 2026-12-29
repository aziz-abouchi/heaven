//! Conservative aggregation for additive metric deltas.
//! This module does not aggregate gauges or cumulative counters.
const std = @import("std");
const envelope_mod = @import("profile_envelope.zig");
const clock_mod = @import("clock_identity.zig");

pub const Envelope = envelope_mod.Envelope;
pub const Kind = envelope_mod.Kind;
pub const Unit = envelope_mod.Unit;
pub const Scope = envelope_mod.Scope;
pub const Source = envelope_mod.Source;
pub const ClockIdentity = clock_mod.ClockIdentity;
pub const Window = clock_mod.Window;
pub const Metric = envelope_mod.Metric;
pub const Precision = envelope_mod.Precision;

pub const ValueSemantics = enum {
    delta,
    cumulative_counter,
    gauge,
    rate,
};

/// Collection-quality dimensions are accumulated independently. They are not
/// a total order: sampled, estimated and partial describe different facts.
pub const QualitySummary = struct {
    sampled: bool = false,
    estimated: bool = false,
    partial: bool = false,

    pub fn include(self: *QualitySummary, quality: envelope_mod.Quality) void {
        switch (quality) {
            .exact => {},
            .sampled => self.sampled = true,
            .estimated => self.estimated = true,
            .partial => self.partial = true,
        }
    }
};

pub const AggregateError = error{
    InvalidEnvelope,
    InvalidWindow,
    EmptyWindow,
    WindowLengthMismatch,
    UnsupportedKind,
    SemanticsMismatch,
    MetadataMismatch,
    DifferentClockOrigin,
    OverlappingWindows,
    UnavailableInput,
    Overflow,
    EmptyBatch,
    TooManyInputs,
    HashCollision,
    EvidenceCountMismatch,
    AttributionRejected,
    DuplicateInput,
};

pub const Sample = struct {
    envelope: Envelope,
    window: Window,
    semantics: ValueSemantics,

    pub fn validate(self: Sample) AggregateError!void {
        self.envelope.validate() catch return error.InvalidEnvelope;
        self.window.validate() catch return error.InvalidWindow;
        const duration = self.window.durationNs() catch return error.InvalidWindow;
        if (duration == 0) return error.EmptyWindow;
        if (duration != self.envelope.window_ns) return error.WindowLengthMismatch;
        if (self.envelope.clock_domain != self.window.clock.domain) return error.MetadataMismatch;
        if (!isAdditiveKind(self.envelope.kind)) return error.UnsupportedKind;
        if (self.semantics != .delta) return error.SemanticsMismatch;
        if (!self.envelope.value.isAvailable()) return error.UnavailableInput;
    }
};

pub const AggregateResult = struct {
    kind: Kind,
    unit: Unit,
    scope: Scope,
    source: Source,
    method_id: u32,
    clock: ClockIdentity,
    window: Window,
    /// Sum of the input window lengths, excluding gaps.
    covered_ns: u64,
    /// Bounding interval length. May exceed covered_ns when there are gaps.
    span_ns: u64,
    has_gaps: bool,
    value: Metric(u64),
    /// Collection quality is independent of numeric precision and coverage.
    quality: QualitySummary,
    /// Sorted to make aggregate identity independent of input order.
    input_ids: [2]u64,

    /// Stable content identity for this aggregate. This is a deterministic
    /// non-cryptographic identifier, not an authenticity or trust proof.
    pub fn computeId(self: AggregateResult) u64 {
        var h = std.hash.Wyhash.init(0);
        hashAggregateFields(&h, self.kind, self.unit, self.scope, self.source, self.method_id,
            self.clock, self.window, self.covered_ns, self.span_ns, self.has_gaps, self.value, self.quality);
        hashU64(&h, 2);
        hashU64(&h, self.input_ids[0]);
        hashU64(&h, self.input_ids[1]);
        return h.final();
    }
};

pub const MAX_BATCH_SAMPLES: usize = 64;

pub const BatchAggregateResult = struct {
    kind: Kind,
    unit: Unit,
    scope: Scope,
    source: Source,
    method_id: u32,
    clock: ClockIdentity,
    window: Window,
    covered_ns: u64,
    span_ns: u64,
    has_gaps: bool,
    value: Metric(u64),
    /// Collection quality is independent of numeric precision and coverage.
    quality: QualitySummary,
    input_ids: [MAX_BATCH_SAMPLES]u64,
    input_count: u8,

    /// Deterministic non-cryptographic identity over the canonical sorted inputs.
    pub fn computeId(self: BatchAggregateResult) u64 {
        var h = std.hash.Wyhash.init(0);
        hashAggregateFields(&h, self.kind, self.unit, self.scope, self.source, self.method_id,
            self.clock, self.window, self.covered_ns, self.span_ns, self.has_gaps, self.value, self.quality);
        hashU64(&h, self.input_count);
        // The public struct can be constructed by callers. Keep identity
        // computation total even for malformed input_count values; ingestion
        // rejects counts outside the fixed buffer.
        const bounded_count = @min(@as(usize, self.input_count), MAX_BATCH_SAMPLES);
        for (self.input_ids[0..bounded_count]) |id| hashU64(&h, id);
        return h.final();
    }
};

/// Accept only attribution decisions defined by the canonical envelope contract.
fn attributionAccepted(decision: envelope_mod.AttributionDecision) bool {
    return switch (decision) {
        .direct, .process_scoped, .hardware_scoped, .remote_reported => true,
        .unavailable, .scope_mismatch, .insufficient_evidence, .incompatible_source_or_clock => false,
    };
}

/// Guarded pair aggregation. Each sample is assessed at its declared scope
/// before arithmetic; evidence remains a collector/runtime claim.
pub fn sumDeltasGuarded(
    target_scope: Scope,
    a: Sample,
    evidence_a: envelope_mod.AttributionEvidence,
    b: Sample,
    evidence_b: envelope_mod.AttributionEvidence,
) AggregateError!AggregateResult {
    try a.validate();
    try b.validate();
    if (!attributionAccepted(envelope_mod.assessAttribution(a.envelope, target_scope, evidence_a)) or
        !attributionAccepted(envelope_mod.assessAttribution(b.envelope, target_scope, evidence_b)))
    {
        return error.AttributionRejected;
    }
    return sumDeltas(a, b);
}

/// Guarded bounded batch aggregation. Evidence is positionally paired with
/// samples and every entry is assessed before deduplication or reduction.
pub fn aggregateBatchGuarded(
    target_scope: Scope,
    samples: []const Sample,
    evidence: []const envelope_mod.AttributionEvidence,
) AggregateError!BatchAggregateResult {
    if (samples.len != evidence.len) return error.EvidenceCountMismatch;
    if (samples.len == 0) return error.EmptyBatch;
    if (samples.len > MAX_BATCH_SAMPLES) return error.TooManyInputs;
    for (samples, evidence) |candidate, proof| {
        try candidate.validate();
        if (!attributionAccepted(envelope_mod.assessAttribution(
            candidate.envelope,
            target_scope,
            proof,
        ))) return error.AttributionRejected;
    }
    return aggregateBatch(samples);
}

/// Bounded, permutation-independent reduction. Exact duplicate samples are
/// ignored; a 64-bit identity collision with different sample content fails.
pub fn aggregateBatch(samples: []const Sample) AggregateError!BatchAggregateResult {
    if (samples.len == 0) return error.EmptyBatch;
    if (samples.len > MAX_BATCH_SAMPLES) return error.TooManyInputs;

    var unique: [MAX_BATCH_SAMPLES]Sample = undefined;
    var ids: [MAX_BATCH_SAMPLES]u64 = undefined;
    var count: usize = 0;
    var total: u64 = 0;
    var covered: u64 = 0;
    var precision: Precision = .measured;
    var quality_summary = QualitySummary{};
    var start_ns: u64 = std.math.maxInt(u64);
    var end_ns: u64 = 0;

    for (samples) |candidate| {
        try candidate.validate();
        const id = computeSampleId(candidate);
        var duplicate = false;
        for (0..count) |i| {
            if (ids[i] == id) {
                if (!std.meta.eql(unique[i], candidate)) return error.HashCollision;
                duplicate = true;
                break;
            }
        }
        if (duplicate) continue;
        if (count == MAX_BATCH_SAMPLES) return error.TooManyInputs;

        if (count > 0) {
            const first = unique[0].envelope;
            if (candidate.envelope.kind != first.kind or
                candidate.envelope.unit != first.unit or
                candidate.envelope.scope != first.scope or
                candidate.envelope.source != first.source or
                candidate.envelope.method_id != first.method_id)
            {
                return error.MetadataMismatch;
            }
            if (!candidate.window.clock.sameOrigin(unique[0].window.clock)) return error.DifferentClockOrigin;
            for (unique[0..count]) |prior| {
                const overlaps = (Window.overlaps(candidate.window, prior.window) catch return error.InvalidWindow) orelse
                    return error.DifferentClockOrigin;
                if (overlaps) return error.OverlappingWindows;
            }
        }

        const amount = candidate.envelope.value.valueOrNull() orelse return error.UnavailableInput;
        total = std.math.add(u64, total, amount) catch return error.Overflow;
        const candidate_duration = candidate.window.durationNs() catch return error.InvalidWindow;
        covered = std.math.add(u64, covered, candidate_duration) catch return error.Overflow;
        precision = Precision.combine(precision, candidate.envelope.value.precision());
        quality_summary.include(candidate.envelope.quality);
        start_ns = @min(start_ns, candidate.window.start_ns);
        end_ns = @max(end_ns, candidate.window.end_ns);

        unique[count] = candidate;
        ids[count] = id;
        count += 1;
    }

    if (count == 0) return error.EmptyBatch;
    // Insertion-sort the fixed-size identity prefix. No allocator or unbounded sort.
    for (1..count) |i| {
        const key = ids[i];
        var j = i;
        while (j > 0 and ids[j - 1] > key) : (j -= 1) ids[j] = ids[j - 1];
        ids[j] = key;
    }

    const span = end_ns - start_ns;
    const value: Metric(u64) = switch (precision) {
        .measured => .{ .measured = total },
        .estimated => .{ .estimated = total },
        .unavailable => .unavailable,
    };
    var canonical_ids = [_]u64{0} ** MAX_BATCH_SAMPLES;
    @memcpy(canonical_ids[0..count], ids[0..count]);
    return .{
        .kind = unique[0].envelope.kind,
        .unit = unique[0].envelope.unit,
        .scope = unique[0].envelope.scope,
        .source = unique[0].envelope.source,
        .method_id = unique[0].envelope.method_id,
        .clock = unique[0].window.clock,
        .window = .{ .clock = unique[0].window.clock, .start_ns = start_ns, .end_ns = end_ns },
        .covered_ns = covered,
        .span_ns = span,
        .has_gaps = covered != span,
        .value = value,
        .quality = quality_summary,
        .input_ids = canonical_ids,
        .input_count = @intCast(count),
    };
}

/// Canonical identity of a validated sample, shared by pair and batch aggregation.
pub fn computeSampleId(sample_value: Sample) u64 {
    var h = std.hash.Wyhash.init(0);
    hashU64(&h, sample_value.envelope.computeId());
    hashU64(&h, @intFromEnum(sample_value.window.clock.domain));
    h.update(&sample_value.window.clock.instance);
    hashU64(&h, sample_value.window.clock.epoch);
    hashU64(&h, sample_value.window.start_ns);
    hashU64(&h, sample_value.window.end_ns);
    hashU64(&h, @intFromEnum(sample_value.semantics));
    return h.final();
}

/// Sum two non-overlapping deltas only when their measurement contracts match.
/// The result retains both source identities and the weaker input precision.
pub fn sumDeltas(a: Sample, b: Sample) AggregateError!AggregateResult {
    try a.validate();
    try b.validate();

    const a_id = computeSampleId(a);
    const b_id = computeSampleId(b);
    if (a_id == b_id) {
        if (!std.meta.eql(a, b)) return error.HashCollision;
        return error.DuplicateInput;
    }

    if (a.envelope.kind != b.envelope.kind or
        a.envelope.unit != b.envelope.unit or
        a.envelope.scope != b.envelope.scope or
        a.envelope.source != b.envelope.source or
        a.envelope.method_id != b.envelope.method_id)
    {
        return error.MetadataMismatch;
    }
    if (!a.window.clock.sameOrigin(b.window.clock)) return error.DifferentClockOrigin;
    const overlap = (Window.overlaps(a.window, b.window) catch return error.InvalidWindow) orelse
        return error.DifferentClockOrigin;
    if (overlap) return error.OverlappingWindows;

    const av = a.envelope.value.valueOrNull() orelse return error.UnavailableInput;
    const bv = b.envelope.value.valueOrNull() orelse return error.UnavailableInput;
    const total = std.math.add(u64, av, bv) catch return error.Overflow;
    const precision = Precision.combine(a.envelope.value.precision(), b.envelope.value.precision());
    var quality_summary = QualitySummary{};
    quality_summary.include(a.envelope.quality);
    quality_summary.include(b.envelope.quality);
    const value: Metric(u64) = switch (precision) {
        .measured => .{ .measured = total },
        .estimated => .{ .estimated = total },
        .unavailable => .unavailable,
    };

    const start_ns = @min(a.window.start_ns, b.window.start_ns);
    const end_ns = @max(a.window.end_ns, b.window.end_ns);
    const a_duration = a.window.durationNs() catch return error.InvalidWindow;
    const b_duration = b.window.durationNs() catch return error.InvalidWindow;
    const covered_ns = std.math.add(u64, a_duration, b_duration) catch return error.Overflow;
    const span_ns = end_ns - start_ns;
    return .{
        .kind = a.envelope.kind,
        .unit = a.envelope.unit,
        .scope = a.envelope.scope,
        .source = a.envelope.source,
        .method_id = a.envelope.method_id,
        .clock = a.window.clock,
        .window = .{ .clock = a.window.clock, .start_ns = start_ns, .end_ns = end_ns },
        .covered_ns = covered_ns,
        .span_ns = span_ns,
        .has_gaps = covered_ns != span_ns,
        .value = value,
        .quality = quality_summary,
        .input_ids = if (a_id <= b_id) .{ a_id, b_id } else .{ b_id, a_id },
    };
}

fn hashAggregateFields(
    h: *std.hash.Wyhash,
    kind: Kind,
    unit: Unit,
    scope: Scope,
    source: Source,
    method_id: u32,
    clock: ClockIdentity,
    window: Window,
    covered_ns: u64,
    span_ns: u64,
    has_gaps: bool,
    value: Metric(u64),
    quality: QualitySummary,
) void {
    hashU64(h, @intFromEnum(kind));
    hashU64(h, @intFromEnum(unit));
    hashU64(h, @intFromEnum(scope));
    hashU64(h, @intFromEnum(source));
    hashU64(h, method_id);
    hashU64(h, @intFromEnum(clock.domain));
    h.update(&clock.instance);
    hashU64(h, clock.epoch);
    hashU64(h, window.start_ns);
    hashU64(h, window.end_ns);
    hashU64(h, covered_ns);
    hashU64(h, span_ns);
    hashU64(h, @intFromBool(has_gaps));
    hashU64(h, @intFromEnum(value.precision()));
    hashU64(h, value.valueOrNull() orelse 0);
    hashU64(h, @intFromBool(quality.sampled));
    hashU64(h, @intFromBool(quality.estimated));
    hashU64(h, @intFromBool(quality.partial));
}

fn hashU64(h: *std.hash.Wyhash, value: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, value, .little);
    h.update(&bytes);
}

fn isAdditiveKind(kind: Kind) bool {
    return switch (kind) {
        .wall_time, .cpu_time, .energy, .instructions, .allocations, .network_bytes => true,
        .rss, .peak_rss, .temperature, .frequency => false,
    };
}

fn sample(
    kind: Kind,
    unit: Unit,
    scope: Scope,
    source: Source,
    clock: ClockIdentity,
    start_ns: u64,
    end_ns: u64,
    value: Metric(u64),
    semantics: ValueSemantics,
) Sample {
    const duration = end_ns - start_ns;
    return .{
        .envelope = .{
            .kind = kind,
            .unit = unit,
            .scope = scope,
            .source = source,
            .value = value,
            .clock_domain = clock.domain,
            .window_ns = duration,
            .quality = if (value.precision() == .estimated) .estimated else if (value.precision() == .measured) .exact else .partial,
            .availability_reason = if (value.isAvailable()) .none else .not_collected,
        },
        .window = .{ .clock = clock, .start_ns = start_ns, .end_ns = end_ns },
        .semantics = semantics,
    };
}

test "sumDeltas sums adjacent compatible measured windows" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{1} ** 16, .epoch = 4 };
    const a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 10, .{ .measured = 12 }, .delta);
    const b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 10, 20, .{ .measured = 18 }, .delta);
    const result = try sumDeltas(a, b);
    try std.testing.expectEqual(@as(u64, 30), result.value.valueOrNull().?);
    try std.testing.expectEqual(@as(u64, 20), result.covered_ns);
    try std.testing.expectEqual(@as(u64, 20), result.span_ns);
    try std.testing.expect(!result.has_gaps);
    try std.testing.expectEqual(@min(computeSampleId(a), computeSampleId(b)), result.input_ids[0]);
    try std.testing.expectEqual(@max(computeSampleId(a), computeSampleId(b)), result.input_ids[1]);
}

test "batch aggregate identity is total for malformed input count" {
    var aggregate: BatchAggregateResult = undefined;
    aggregate.input_ids = [_]u64{0} ** MAX_BATCH_SAMPLES;
    aggregate.input_count = std.math.maxInt(u8);
    aggregate.kind = .instructions;
    aggregate.unit = .count;
    aggregate.scope = .process;
    aggregate.source = .profiler;
    aggregate.method_id = 1;
    aggregate.clock = .{ .domain = .monotonic, .instance = [_]u8{1} ** 16, .epoch = 1 };
    aggregate.window = .{ .clock = aggregate.clock, .start_ns = 0, .end_ns = 1 };
    aggregate.covered_ns = 1;
    aggregate.span_ns = 1;
    aggregate.has_gaps = false;
    aggregate.value = .{ .measured = 1 };
    aggregate.quality = .{};
    _ = aggregate.computeId();
}

test "aggregate identity is deterministic and input-order independent" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{11} ** 16, .epoch = 2 };
    const a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 5, .{ .measured = 2 }, .delta);
    const b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 5, 10, .{ .measured = 3 }, .delta);
    const ab = try sumDeltas(a, b);
    const ba = try sumDeltas(b, a);
    try std.testing.expectEqual(ab.computeId(), ba.computeId());

    var changed = ab;
    changed.covered_ns += 1;
    try std.testing.expect(ab.computeId() != changed.computeId());
}

test "aggregateBatch deduplicates exact repeats and is permutation independent" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{12} ** 16, .epoch = 3 };
    const a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 5, .{ .measured = 2 }, .delta);
    const b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 5, 10, .{ .measured = 3 }, .delta);
    const input = [_]Sample{ a, b, a };
    const reversed = [_]Sample{ b, a };
    const result = try aggregateBatch(&input);
    const other = try aggregateBatch(&reversed);
    try std.testing.expectEqual(@as(u64, 5), result.value.valueOrNull().?);
    try std.testing.expectEqual(@as(u8, 2), result.input_count);
    try std.testing.expectEqual(result.computeId(), other.computeId());
    const pair = try sumDeltas(a, b);
    try std.testing.expectEqual(pair.input_ids[0], result.input_ids[0]);
    try std.testing.expectEqual(pair.input_ids[1], result.input_ids[1]);
    try std.testing.expectEqual(pair.computeId(), result.computeId());
}

test "aggregateBatch rejects empty oversized incompatible and overlapping batches" {
    try std.testing.expectError(error.EmptyBatch, aggregateBatch(&.{}));
    var too_many: [MAX_BATCH_SAMPLES + 1]Sample = undefined;
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{13} ** 16, .epoch = 1 };
    const one = sample(.network_bytes, .bytes, .node, .remote_agent, clock, 0, 1, .{ .measured = 1 }, .delta);
    @memset(&too_many, one);
    try std.testing.expectError(error.TooManyInputs, aggregateBatch(&too_many));

    const overlap = [_]Sample{
        sample(.network_bytes, .bytes, .node, .remote_agent, clock, 0, 5, .{ .measured = 1 }, .delta),
        sample(.network_bytes, .bytes, .node, .remote_agent, clock, 4, 8, .{ .measured = 1 }, .delta),
    };
    try std.testing.expectError(error.OverlappingWindows, aggregateBatch(&overlap));
}

test "sumDeltas rejects an exact duplicate instead of double counting" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{26} ** 16, .epoch = 1 };
    const repeated = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock,
        0, 10, .{ .measured = 7 }, .delta);
    try std.testing.expectError(error.DuplicateInput, sumDeltas(repeated, repeated));

    const evidence = envelope_mod.AttributionEvidence{
        .subject_id = 1, .worker_id = 2, .task_id = 1,
        .exclusive_window = true, .worker_task_binding = true, .provenance_bound = true,
    };
    try std.testing.expectError(
        error.DuplicateInput,
        sumDeltasGuarded(.task, repeated, evidence, repeated, evidence),
    );
}

test "aggregate preserves sampled collection quality independently of measured precision" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{31} ** 16, .epoch = 1 };
    var a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 5, .{ .measured = 2 }, .delta);
    var b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 5, 10, .{ .measured = 3 }, .delta);
    a.envelope.quality = .sampled;
    b.envelope.quality = .exact;
    const pair = try sumDeltas(a, b);
    try std.testing.expectEqual(Precision.measured, pair.value.precision());
    try std.testing.expect(pair.quality.sampled);
    try std.testing.expect(!pair.quality.estimated);
    try std.testing.expect(!pair.quality.partial);

    const batch = [_]Sample{ a, b };
    const aggregated = try aggregateBatch(&batch);
    try std.testing.expectEqual(pair.computeId(), aggregated.computeId());
    try std.testing.expectEqual(pair.quality, aggregated.quality);
}

test "aggregate preserves partial quality independently of numeric precision" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{32} ** 16, .epoch = 1 };
    var a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 5, .{ .measured = 2 }, .delta);
    var b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 5, 10, .{ .measured = 3 }, .delta);
    b.envelope.quality = .partial;
    const result = try sumDeltas(a, b);
    try std.testing.expectEqual(Precision.measured, result.value.precision());
    try std.testing.expect(result.quality.partial);
    try std.testing.expect(!result.quality.sampled);
    try std.testing.expect(!result.quality.estimated);
    a.envelope.quality = .sampled;
    const combined = try sumDeltas(a, b);
    try std.testing.expect(combined.quality.sampled);
    try std.testing.expect(combined.quality.partial);
    try std.testing.expect(result.computeId() != combined.computeId());
}

test "sumDeltas preserves estimated precision" {
    const clock = ClockIdentity{ .domain = .device, .instance = [_]u8{2} ** 16, .epoch = 1 };
    const a = sample(.energy, .picojoules, .hardware_domain, .hardware_counter, clock, 0, 5, .{ .measured = 20 }, .delta);
    const b = sample(.energy, .picojoules, .hardware_domain, .hardware_counter, clock, 5, 10, .{ .estimated = 30 }, .delta);
    const result = try sumDeltas(a, b);
    try std.testing.expectEqual(Precision.estimated, result.value.precision());
    try std.testing.expect(result.quality.estimated);
    try std.testing.expect(!result.quality.sampled);
    try std.testing.expect(!result.quality.partial);
    try std.testing.expectEqual(@as(u64, 50), result.value.valueOrNull().?);
}

test "sumDeltas rejects overlapping windows" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{3} ** 16, .epoch = 1 };
    const a = sample(.network_bytes, .bytes, .node, .remote_agent, clock, 0, 10, .{ .measured = 20 }, .delta);
    const b = sample(.network_bytes, .bytes, .node, .remote_agent, clock, 9, 20, .{ .measured = 30 }, .delta);
    try std.testing.expectError(error.OverlappingWindows, sumDeltas(a, b));
}

test "sumDeltas rejects different clock origins" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{4} ** 16, .epoch = 1 };
    var other = clock;
    other.epoch += 1;
    const a = sample(.network_bytes, .bytes, .node, .remote_agent, clock, 0, 10, .{ .measured = 20 }, .delta);
    const b = sample(.network_bytes, .bytes, .node, .remote_agent, other, 10, 20, .{ .measured = 30 }, .delta);
    try std.testing.expectError(error.DifferentClockOrigin, sumDeltas(a, b));
}

test "sumDeltas rejects gauges counters and non-additive kinds" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{5} ** 16, .epoch = 1 };
    const gauge = sample(.rss, .bytes, .process, .operating_system, clock, 0, 10, .{ .measured = 20 }, .delta);
    try std.testing.expectError(error.UnsupportedKind, sumDeltas(gauge, gauge));
    const counter = sample(.network_bytes, .bytes, .node, .remote_agent, clock, 0, 10, .{ .measured = 20 }, .cumulative_counter);
    try std.testing.expectError(error.SemanticsMismatch, sumDeltas(counter, counter));
}

test "sumDeltas rejects incompatible scopes and metadata" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{6} ** 16, .epoch = 1 };
    const a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 10, .{ .measured = 2 }, .delta);
    const b = sample(.cpu_time, .nanoseconds, .actor, .engine_counter, clock, 10, 20, .{ .measured = 3 }, .delta);
    try std.testing.expectError(error.MetadataMismatch, sumDeltas(a, b));
}

test "sumDeltas detects unsigned overflow" {
    const clock = ClockIdentity{ .domain = .device, .instance = [_]u8{7} ** 16, .epoch = 1 };
    const a = sample(.energy, .picojoules, .hardware_domain, .hardware_counter, clock, 0, 10, .{ .measured = std.math.maxInt(u64) }, .delta);
    const b = sample(.energy, .picojoules, .hardware_domain, .hardware_counter, clock, 10, 20, .{ .measured = 1 }, .delta);
    try std.testing.expectError(error.Overflow, sumDeltas(a, b));
}

test "sumDeltas rejects unavailable values and empty windows" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{8} ** 16, .epoch = 1 };
    const unavailable = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 10, .unavailable, .delta);
    try std.testing.expectError(error.UnavailableInput, sumDeltas(unavailable, unavailable));
    const empty = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 10, 10, .{ .measured = 1 }, .delta);
    try std.testing.expectError(error.EmptyWindow, sumDeltas(empty, empty));
}

test "sumDeltas reports gaps instead of claiming full interval coverage" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{9} ** 16, .epoch = 1 };
    const a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 5, .{ .measured = 2 }, .delta);
    const b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 10, 15, .{ .measured = 3 }, .delta);
    const ab = try sumDeltas(a, b);
    const ba = try sumDeltas(b, a);
    try std.testing.expectEqual(@as(u64, 10), ab.covered_ns);
    try std.testing.expectEqual(@as(u64, 15), ab.span_ns);
    try std.testing.expect(ab.has_gaps);
    try std.testing.expectEqual(ab.input_ids, ba.input_ids);
    try std.testing.expectEqual(@min(computeSampleId(a), computeSampleId(b)), ab.input_ids[0]);
}

test "sumDeltas rejects different source and method metadata" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{10} ** 16, .epoch = 1 };
    const a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 10, .{ .measured = 2 }, .delta);
    var b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 10, 20, .{ .measured = 3 }, .delta);
    b.envelope.source = .profiler;
    try std.testing.expectError(error.MetadataMismatch, sumDeltas(a, b));
    b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 10, 20, .{ .measured = 3 }, .delta);
    b.envelope.method_id = 1;
    try std.testing.expectError(error.MetadataMismatch, sumDeltas(a, b));
}

test "aggregateBatch accepts the exact fixed capacity" {
    const clock = ClockIdentity{ .domain = .monotonic, .instance = [_]u8{14} ** 16, .epoch = 1 };
    var inputs: [MAX_BATCH_SAMPLES]Sample = undefined;
    for (0..MAX_BATCH_SAMPLES) |i| {
        const start: u64 = @intCast(i * 2);
        inputs[i] = sample(.network_bytes, .bytes, .node, .remote_agent, clock,
            start, start + 1, .{ .measured = 1 }, .delta);
    }
    const result = try aggregateBatch(&inputs);
    try std.testing.expectEqual(@as(u8, @intCast(MAX_BATCH_SAMPLES)), result.input_count);
    try std.testing.expectEqual(@as(u64, MAX_BATCH_SAMPLES), result.value.valueOrNull().?);
}

test "aggregateBatch rejects total overflow without publishing a partial result" {
    const clock = ClockIdentity{ .domain = .device, .instance = [_]u8{15} ** 16, .epoch = 1 };
    const inputs = [_]Sample{
        sample(.energy, .picojoules, .hardware_domain, .hardware_counter, clock,
            0, 1, .{ .measured = std.math.maxInt(u64) }, .delta),
        sample(.energy, .picojoules, .hardware_domain, .hardware_counter, clock,
            1, 2, .{ .measured = 1 }, .delta),
    };
    try std.testing.expectError(error.Overflow, aggregateBatch(&inputs));
}


test "guarded aggregation requires task attribution evidence" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{21} ** 16, .epoch = 7 };
    const a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 5, .{ .measured = 2 }, .delta);
    const b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 5, 10, .{ .measured = 3 }, .delta);
    const evidence = envelope_mod.AttributionEvidence{
        .subject_id = 42,
        .worker_id = 9,
        .task_id = 42,
        .exclusive_window = true,
        .worker_task_binding = true,
        .provenance_bound = true,
    };
    const result = try sumDeltasGuarded(.task, a, evidence, b, evidence);
    try std.testing.expectEqual(@as(u64, 5), result.value.valueOrNull().?);

    var weak = evidence;
    weak.exclusive_window = false;
    try std.testing.expectError(error.AttributionRejected, sumDeltasGuarded(.task, a, weak, b, evidence));
}

test "guarded batch checks evidence cardinality and every sample before reduction" {
    const clock = ClockIdentity{ .domain = .thread_cpu, .instance = [_]u8{22} ** 16, .epoch = 8 };
    const a = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 0, 5, .{ .measured = 2 }, .delta);
    const b = sample(.cpu_time, .nanoseconds, .task, .engine_counter, clock, 5, 10, .{ .measured = 3 }, .delta);
    const inputs = [_]Sample{ a, b };
    const evidence = [_]envelope_mod.AttributionEvidence{
        .{ .subject_id = 1, .worker_id = 2, .task_id = 1, .exclusive_window = true, .worker_task_binding = true, .provenance_bound = true },
        .{ .subject_id = 3, .worker_id = 2, .task_id = 3, .exclusive_window = true, .worker_task_binding = true, .provenance_bound = true },
    };
    const result = try aggregateBatchGuarded(.task, &inputs, &evidence);
    try std.testing.expectEqual(@as(u64, 5), result.value.valueOrNull().?);
    try std.testing.expectError(error.EvidenceCountMismatch, aggregateBatchGuarded(.task, &inputs, evidence[0..1]));

    var rejected = evidence;
    rejected[1].provenance_bound = false;
    try std.testing.expectError(error.AttributionRejected, aggregateBatchGuarded(.task, &inputs, &rejected));
}

test "guarded aggregation never upgrades process CPU to task CPU" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{23} ** 16, .epoch = 2 };
    var forged_task = sample(.cpu_time, .nanoseconds, .process, .profiler, clock, 0, 5, .{ .measured = 2 }, .delta);
    forged_task.envelope.scope = .task;
    const task_claim = envelope_mod.AttributionEvidence{
        .subject_id = 7, .worker_id = 1, .task_id = 7,
        .exclusive_window = true, .worker_task_binding = true, .provenance_bound = true,
    };
    try std.testing.expectError(error.AttributionRejected, sumDeltasGuarded(.task, forged_task, task_claim, forged_task, task_claim));
}


test "guarded aggregation requires explicit target scope" {
    const clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{33} ** 16, .epoch = 1 };
    const a = sample(.cpu_time, .nanoseconds, .process, .profiler, clock, 0, 5, .{ .measured = 2 }, .delta);
    const b = sample(.cpu_time, .nanoseconds, .process, .profiler, clock, 5, 10, .{ .measured = 3 }, .delta);
    const evidence = envelope_mod.AttributionEvidence{ .provenance_bound = true };
    try std.testing.expectError(error.AttributionRejected, sumDeltasGuarded(.task, a, evidence, b, evidence));
    const batch = [_]Sample{ a, b };
    const batch_evidence = [_]envelope_mod.AttributionEvidence{ evidence, evidence };
    try std.testing.expectError(error.AttributionRejected, aggregateBatchGuarded(.task, &batch, &batch_evidence));
    const accepted = try sumDeltasGuarded(.process, a, evidence, b, evidence);
    try std.testing.expectEqual(Scope.process, accepted.scope);
}

test "guarded aggregation rejects hardware evidence for process target" {
    const clock = ClockIdentity{ .domain = .device, .instance = [_]u8{35} ** 16, .epoch = 1 };
    const a = sample(.energy, .picojoules, .hardware_domain, .hardware_counter, clock, 0, 5, .{ .measured = 20 }, .delta);
    const b = sample(.energy, .picojoules, .hardware_domain, .hardware_counter, clock, 5, 10, .{ .measured = 30 }, .delta);
    const evidence = envelope_mod.AttributionEvidence{ .subject_id = 4, .provenance_bound = true };
    try std.testing.expectError(error.AttributionRejected, sumDeltasGuarded(.process, a, evidence, b, evidence));
    const result = try sumDeltasGuarded(.hardware_domain, a, evidence, b, evidence);
    try std.testing.expectEqual(Scope.hardware_domain, result.scope);
}

test "guarded aggregation preserves process and hardware scopes" {
    const process_clock = ClockIdentity{ .domain = .process_cpu, .instance = [_]u8{24} ** 16, .epoch = 3 };
    const p0 = sample(.cpu_time, .nanoseconds, .process, .profiler, process_clock, 0, 5, .{ .measured = 2 }, .delta);
    const p1 = sample(.cpu_time, .nanoseconds, .process, .profiler, process_clock, 5, 10, .{ .measured = 3 }, .delta);
    const process_evidence = envelope_mod.AttributionEvidence{ .provenance_bound = true };
    const process_result = try sumDeltasGuarded(.process, p0, process_evidence, p1, process_evidence);
    try std.testing.expectEqual(Scope.process, process_result.scope);

    const device_clock = ClockIdentity{ .domain = .device, .instance = [_]u8{25} ** 16, .epoch = 3 };
    const e0 = sample(.energy, .picojoules, .hardware_domain, .hardware_counter, device_clock, 0, 5, .{ .measured = 20 }, .delta);
    const e1 = sample(.energy, .picojoules, .hardware_domain, .hardware_counter, device_clock, 5, 10, .{ .measured = 30 }, .delta);
    const energy_evidence = envelope_mod.AttributionEvidence{ .subject_id = 4, .provenance_bound = true };
    const energy_result = try sumDeltasGuarded(.hardware_domain, e0, energy_evidence, e1, energy_evidence);
    try std.testing.expectEqual(Scope.hardware_domain, energy_result.scope);
}
