//! Target-independent MIR value metadata.
//!
//! This module deliberately separates logical type identity, QTT usage,
//! machine representation and target layout. It is an additive migration
//! foundation: the legacy MIR still executes its historical i64 profile until
//! producers, transformations, validators and backends migrate together.

pub const TypeId = u32;
pub const ExprId = u32;
pub const ProvenanceId = u32;

pub const Quantity = @import("expr").Quantity;

/// A logical type reference survives before and after type normalization.
/// Dependent expressions are retained by identity instead of being erased
/// into a machine type. Inference variables must be solved before lowering.
pub const LogicalTypeRef = union(enum) {
    interned: TypeId,
    dependent_expr: ExprId,
    inference_var: u32,
    unresolved,
};

pub const IntegerRepresentation = struct {
    bits: u16,
    signed: bool,
};

pub const FloatRepresentation = enum(u16) {
    f16 = 16,
    f32 = 32,
    f64 = 64,
    f128 = 128,
};

/// A representation decision, not a statement about source-level meaning.
pub const RepresentationClass = union(enum) {
    unselected,
    boolean,
    integer: IntegerRepresentation,
    float: FloatRepresentation,
    pointer,
    reference,
    aggregate,
    function,
    opaque_representation,
    unit,
};

/// Physical layout is deliberately separate from representation class.
/// A backend may choose a layout without changing the logical type.
pub const Layout = struct {
    size_bytes: ?u64 = null,
    alignment_bytes: ?u32 = null,
    field_offsets: ?[]const u64 = null,
    tag_bytes: ?u8 = null,

    pub const Error = error{
        ZeroAlignment,
        NonPowerOfTwoAlignment,
        SizeNotAligned,
        FieldOutsideObject,
        TagOutsideObject,
    };

    pub fn validate(self: Layout) Error!void {
        if (self.alignment_bytes) |alignment| {
            if (alignment == 0) return error.ZeroAlignment;
            if ((alignment & (alignment - 1)) != 0) return error.NonPowerOfTwoAlignment;
            if (self.size_bytes) |size| {
                if (size != 0 and size % alignment != 0) return error.SizeNotAligned;
            }
        }
        if (self.field_offsets) |offsets| {
            const size = self.size_bytes orelse return error.FieldOutsideObject;
            for (offsets) |offset| {
                if (offset >= size) return error.FieldOutsideObject;
            }
        }
        if (self.tag_bytes) |tag_size| {
            if (self.size_bytes) |size| {
                if (tag_size > size) return error.TagOutsideObject;
            }
        }
    }
};

pub const ValueMetadata = struct {
    logical_type: LogicalTypeRef,
    quantity: Quantity,
    representation: RepresentationClass = .unselected,
    layout: ?Layout = null,
    provenance: ?ProvenanceId = null,

    pub const Error = error{
        MissingLogicalType,
        UnresolvedInferenceVariable,
        MissingRepresentation,
        InvalidRepresentationWidth,
        InvalidLayout,
    };

    /// Required before representation selection. Does not require a layout.
    pub fn validateLogical(self: ValueMetadata) Error!void {
        switch (self.logical_type) {
            .interned, .dependent_expr => {},
            .inference_var => return error.UnresolvedInferenceVariable,
            .unresolved => return error.MissingLogicalType,
        }
    }

    /// Required before backend lowering. Layout remains optional for
    /// representations whose ABI/layout is supplied by a later target pass.
    pub fn validateForLowering(self: ValueMetadata) Error!void {
        try self.validateLogical();
        switch (self.representation) {
            .unselected => return error.MissingRepresentation,
            .integer => |integer| {
                if (integer.bits == 0) return error.InvalidRepresentationWidth;
            },
            else => {},
        }
        if (self.layout) |layout| layout.validate() catch return error.InvalidLayout;
    }
};

test "logical type and representation are independent" {
    const value = ValueMetadata{
        .logical_type = .{ .interned = 7 },
        .quantity = .one,
    };
    try value.validateLogical();
    try @import("std").testing.expectError(error.MissingRepresentation, value.validateForLowering());
}

test "dependent logical types survive without selecting a machine layout" {
    const value = ValueMetadata{
        .logical_type = .{ .dependent_expr = 91 },
        .quantity = .linear,
    };
    try value.validateLogical();
    try @import("std").testing.expect(value.layout == null);
}

test "lowering rejects zero-width integer representations" {
    const value = ValueMetadata{
        .logical_type = .{ .interned = 1 },
        .quantity = .omega,
        .representation = .{ .integer = .{ .bits = 0, .signed = true } },
    };
    try @import("std").testing.expectError(error.InvalidRepresentationWidth, value.validateForLowering());
}

test "layout alignment and field bounds are checked" {
    const testing = @import("std").testing;
    try @import("std").testing.expectError(error.NonPowerOfTwoAlignment, (Layout{
        .size_bytes = 12,
        .alignment_bytes = 3,
    }).validate());
    try testing.expectError(error.FieldOutsideObject, (Layout{
        .size_bytes = 8,
        .alignment_bytes = 8,
        .field_offsets = &.{ 0, 8 },
    }).validate());
    try (Layout{ .size_bytes = 16, .alignment_bytes = 8, .field_offsets = &.{ 0, 8 } }).validate();
    try testing.expectError(error.FieldOutsideObject, (Layout{
        .field_offsets = &.{0},
    }).validate());
    try testing.expectError(error.TagOutsideObject, (Layout{
        .size_bytes = 4,
        .tag_bytes = 8,
    }).validate());
}


/// Sparse metadata indexed by numeric MIR register id. Null entries are
/// intentional holes, never implicit i64 or unknown values. MirFunction owns
/// this table; signature lowering and register-remapping paths populate or
/// propagate it. Instruction-result inference remains incremental.
pub const ValueMetadataTable = struct {
    const RegisterRange = struct { start: u32, end_exclusive: u32 };

    entries: @import("std").ArrayListUnmanaged(?ValueMetadata) = .{},
    copied_ranges: @import("std").ArrayListUnmanaged(RegisterRange) = .{},

    pub const Error = error{
        RegisterIndexOverflow,
        OverlappingRegisterRange,
    };

    pub fn deinit(self: *ValueMetadataTable, allocator: @import("std").mem.Allocator) void {
        self.entries.deinit(allocator);
        self.copied_ranges.deinit(allocator);
    }

    pub fn len(self: *const ValueMetadataTable) usize {
        return self.entries.items.len;
    }

    pub fn get(self: *const ValueMetadataTable, reg: u32) ?ValueMetadata {
        const index: usize = reg;
        if (index >= self.entries.items.len) return null;
        return self.entries.items[index];
    }

    pub fn set(
        self: *ValueMetadataTable,
        allocator: @import("std").mem.Allocator,
        reg: u32,
        metadata: ValueMetadata,
    ) (@import("std").mem.Allocator.Error || Error)!void {
        const index: usize = reg;
        if (index == @import("std").math.maxInt(usize)) return error.RegisterIndexOverflow;
        const required = index + 1;
        if (required > self.entries.items.len) {
            const previous_len = self.entries.items.len;
            try self.entries.resize(allocator, required);
            @memset(self.entries.items[previous_len..], null);
        }
        self.entries.items[index] = metadata;
    }

    /// Copy a complete source register interval, including untyped trailing
    /// registers. The interval ledger prevents overlap even when the colliding
    /// portion contains no metadata entries.
    pub fn copyRemappedRange(
        self: *ValueMetadataTable,
        allocator: @import("std").mem.Allocator,
        source: *const ValueMetadataTable,
        register_offset: u32,
        source_register_count: u32,
    ) (@import("std").mem.Allocator.Error || Error)!void {
        const std = @import("std");
        if (source.entries.items.len > @as(usize, source_register_count)) return error.RegisterIndexOverflow;
        // An empty interval owns no destination slots. It is a no-op even for
        // self-remapping, and must not allocate or claim an interval.
        if (source_register_count == 0) return;
        if (self == source) return error.OverlappingRegisterRange;
        if (source_register_count > std.math.maxInt(u32) - register_offset) return error.RegisterIndexOverflow;
        const end_exclusive = register_offset + source_register_count;
        for (self.copied_ranges.items) |range| {
            if (register_offset < range.end_exclusive and range.start < end_exclusive) {
                return error.OverlappingRegisterRange;
            }
        }
        const offset: usize = register_offset;
        const required: usize = end_exclusive;
        const previous_len = self.entries.items.len;
        // Reserve the interval-ledger slot before mutating entries so an
        // allocation failure cannot leave a copied range untracked.
        try self.copied_ranges.ensureUnusedCapacity(allocator, 1);
        if (offset < previous_len) {
            const overlap_end = @min(required, previous_len);
            for (self.entries.items[offset..overlap_end]) |entry| {
                if (entry != null) return error.OverlappingRegisterRange;
            }
        }
        if (required > previous_len) {
            try self.entries.resize(allocator, required);
            @memset(self.entries.items[previous_len..], null);
        }
        @memcpy(self.entries.items[offset .. offset + source.entries.items.len], source.entries.items);
        self.copied_ranges.appendAssumeCapacity(.{
            .start = register_offset,
            .end_exclusive = end_exclusive,
        });
    }

    /// Compatibility helper. Uses the sparse table's highest indexed register;
    /// transformations with a known register count must call copyRemappedRange.
    pub fn copyRemapped(
        self: *ValueMetadataTable,
        allocator: @import("std").mem.Allocator,
        source: *const ValueMetadataTable,
        register_offset: u32,
    ) (@import("std").mem.Allocator.Error || Error)!void {
        if (source.entries.items.len > @as(usize, @import("std").math.maxInt(u32))) return error.RegisterIndexOverflow;
        try self.copyRemappedRange(allocator, source, register_offset, @intCast(source.entries.items.len));
    }
};

test "metadata table preserves explicit holes and remaps register ranges" {
    const std = @import("std");
    const allocator = std.testing.allocator;
    var source = ValueMetadataTable{};
    defer source.deinit(allocator);
    try source.set(allocator, 0, .{
        .logical_type = .{ .interned = 10 },
        .quantity = .one,
    });
    try source.set(allocator, 2, .{
        .logical_type = .{ .interned = 11 },
        .quantity = .omega,
    });

    var target = ValueMetadataTable{};
    defer target.deinit(allocator);
    try target.copyRemappedRange(allocator, &source, 4, 4);
    try std.testing.expectEqual(@as(usize, 8), target.len());
    try std.testing.expect(target.get(4) != null);
    try std.testing.expect(target.get(5) == null);
    try std.testing.expect(target.get(6) != null);
    try std.testing.expectError(error.OverlappingRegisterRange, target.copyRemappedRange(allocator, &source, 5, 4));
}

test "metadata table rejects self-remapping" {
    const allocator = @import("std").testing.allocator;
    var table = ValueMetadataTable{};
    defer table.deinit(allocator);
    try table.set(allocator, 0, .{
        .logical_type = .{ .interned = 1 },
        .quantity = .one,
    });
    try @import("std").testing.expectError(error.OverlappingRegisterRange, table.copyRemapped(allocator, &table, 2));
}


test "metadata table rejects overlap in trailing untyped registers" {
    const std = @import("std");
    const allocator = std.testing.allocator;
    var source = ValueMetadataTable{};
    defer source.deinit(allocator);
    try source.set(allocator, 0, .{
        .logical_type = .{ .interned = 1 },
        .quantity = .one,
    });

    var target = ValueMetadataTable{};
    defer target.deinit(allocator);
    try target.copyRemappedRange(allocator, &source, 8, 6);
    var trailing_only = ValueMetadataTable{};
    defer trailing_only.deinit(allocator);
    try trailing_only.set(allocator, 0, .{
        .logical_type = .{ .interned = 2 },
        .quantity = .omega,
    });
    try std.testing.expectError(
        error.OverlappingRegisterRange,
        target.copyRemappedRange(allocator, &trailing_only, 12, 1),
    );
}

test "metadata table rejects remapping range overflow" {
    const std = @import("std");
    const allocator = std.testing.allocator;
    var source = ValueMetadataTable{};
    defer source.deinit(allocator);
    var target = ValueMetadataTable{};
    defer target.deinit(allocator);
    try std.testing.expectError(
        error.RegisterIndexOverflow,
        target.copyRemappedRange(allocator, &source, std.math.maxInt(u32), 1),
    );
}


test "metadata table rejects collision inside a copied source hole" {
    const std = @import("std");
    const allocator = std.testing.allocator;
    var source = ValueMetadataTable{};
    defer source.deinit(allocator);
    try source.set(allocator, 0, .{
        .logical_type = .{ .interned = 10 },
        .quantity = .one,
    });

    var target = ValueMetadataTable{};
    defer target.deinit(allocator);
    try target.set(allocator, 5, .{
        .logical_type = .{ .interned = 99 },
        .quantity = .omega,
    });
    try std.testing.expectError(
        error.OverlappingRegisterRange,
        target.copyRemappedRange(allocator, &source, 4, 3),
    );
}


test "metadata table treats empty remapped ranges as allocation-free no-ops" {
    const std = @import("std");
    const allocator = std.testing.allocator;
    var source = ValueMetadataTable{};
    defer source.deinit(allocator);
    var target = ValueMetadataTable{};
    defer target.deinit(allocator);

    try target.set(allocator, 1, .{
        .logical_type = .{ .interned = 7 },
        .quantity = .one,
    });
    const previous_len = target.len();
    try target.copyRemappedRange(allocator, &source, std.math.maxInt(u32), 0);
    try std.testing.expectEqual(previous_len, target.len());
    try std.testing.expectEqual(@as(usize, 0), target.copied_ranges.items.len);
    try std.testing.expectEqual(@as(TypeId, 7), target.get(1).?.logical_type.interned);

    // Empty self-remapping has no source or destination slots to alias.
    try target.copyRemappedRange(allocator, &target, std.math.maxInt(u32), 0);
    try std.testing.expectEqual(previous_len, target.len());
    try std.testing.expectEqual(@as(usize, 0), target.copied_ranges.items.len);
}
