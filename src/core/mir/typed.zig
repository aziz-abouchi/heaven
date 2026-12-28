//! Target-independent MIR value metadata.
//!
//! This module deliberately separates logical type identity, QTT usage,
//! machine representation and target layout. It is an additive migration
//! foundation: the legacy MIR still executes its historical i64 profile until
//! producers, transformations, validators and backends migrate together.

pub const TypeId = u32;
pub const ExprId = u32;
pub const ProvenanceId = u32;

pub const Quantity = enum(u8) {
    zero,
    one,
    omega,
    linear,
    erased,
};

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
    opaque,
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
    };

    pub fn validate(self: Layout) Error!void {
        const alignment = self.alignment_bytes orelse return;
        if (alignment == 0) return error.ZeroAlignment;
        if ((alignment & (alignment - 1)) != 0) return error.NonPowerOfTwoAlignment;
        if (self.size_bytes) |size| {
            if (size != 0 and size % alignment != 0) return error.SizeNotAligned;
            if (self.field_offsets) |offsets| {
                for (offsets) |offset| {
                    if (offset >= size) return error.FieldOutsideObject;
                }
            }
        } else if (self.field_offsets != null) {
            return error.FieldOutsideObject;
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
    try @import("std").testing.expectError(error.MissingRepresentation, value.validateForLowering);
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
    try @import("std").testing.expectError(error.InvalidRepresentationWidth, value.validateForLowering);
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
}
