//! Canonical QTT quantity vocabulary shared by Core, MIR and runtime contracts.
pub const Quantity = enum(u8) {
    zero,
    one,
    omega,
    linear,
    erased,
};
