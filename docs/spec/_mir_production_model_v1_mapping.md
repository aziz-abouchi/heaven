# MIR V1 mapping audit against the production Zig representation

**Audit target:** `src/core/mir/types.zig`, `src/core/mir.zig`, `src/core/mir/typed.zig` on `main` at the audit base.

This document is a field inventory for the Heaven-native interchange model. It is not a claim that the current V1 model is lossless.

## 1. Instruction and control-flow mapping

| Production field / variant | V1 representation | Status |
|---|---|---|
| `Reg = u32`, `BlockId = u32` | `Int` | Partial: V1 must reject negative and out-of-range values and define unsigned bounds |
| `const_int(dest, i64)` | `M1ConstInt` | Partial: signed i64 range must be checked |
| `const_str(dest, sym)` | `M1ConstStr` | Partial: symbol namespace and pool ownership unresolved |
| `add/sub/mul/div/rem/band/bor/shl/shr/cmp_lt/cmp_eq` | `M1Binary` | Represented |
| `jump/branch/ret` | `M1Jump/M1Branch/M1Return` | Represented as terminators |
| `phi(dest, incoming[])` | `M1Phi` | Represented |
| `load/store/alloc/load_at/store_at` | matching M1 variants | Represented |
| `call_user/extern_call` | `M1CallUser/M1ExternCall` | Partial: names are integer IDs in production, not necessarily strings |
| `fn_ref/call_indirect` | matching M1 variants | Represented |
| `BasicBlock.instrs` | `MirBlockV1.instructions` | Represented |
| `BasicBlock.terminator` | `MirBlockV1.terminator` | Represented, including fallthrough |

The production terminator is separate from `Instr`. The V1 schema preserves this distinction. The legacy V0 model does not.

## 2. Function and definition fields

| Production field | V1 field | Status |
|---|---|---|
| `blocks` | `MirFunctionV1.blocks` | Represented |
| `next_value`, `next_block` | first two V1 integers | Represented, range validation required |
| `fn_defs` | `MirFnDefListV1` | Represented structurally |
| `FnDef.fn_mir` | `MirFnDefV1.function` | Represented |
| `FnDef.param_names`, `param_regs` | `MirParameterListV1` | Partial: symbol namespace and exact arity invariants required |
| `FnDef.signature.signature_index/status` | `MirSignatureBindingV1` | Partial: signature contents are not yet represented |
| `str_pool` | `MirStringPoolV1` | Partial: shared/root-owned pool semantics must be preserved |
| `argv_sym` | `MirOptionalIntV1` | Represented as optional integer; symbol identity still needs mapping |

## 3. Typed and QTT metadata

Production `typed_values` is a sparse register-indexed `ValueMetadataTable`. Each present entry contains:

- `logical_type`: interned type ID, dependent expression ID, inference variable, or unresolved;
- `quantity`: `zero`, `one`, `omega`, `linear`, or `erased`;
- `representation`: unselected, boolean, integer(width/signed), float, pointer, reference, aggregate, function, opaque, or unit;
- optional `layout`: size, alignment, field offsets, tag bytes;
- optional `provenance` ID.

V1 currently represents only a subset of logical type states and QTT quantities. It does **not** yet preserve representation class, layout, provenance, sparse holes, or copied register-range ledger. The adapter must reject such entries until the schema is extended, or extend the schema before claiming lossless projection. It must not silently erase representation or provenance.

## 4. Closure, lifting and compiler-state fields

| Production field | Meaning | V1 status |
|---|---|---|
| `loop_exit_block` | active loop exit context | Not represented; likely transient, but lifetime/semantic use must be audited |
| `break_values` | loop break phi inputs | Not represented |
| `values` | legacy MIR values | Not represented; determine whether semantically live or obsolete before dropping |
| `lift_root`, `is_root`, `lam_count` | lifted-function topology | Not represented |
| `capture` | active capture context with outer MIR pointer, locals map, symbol/register lists | Not represented; process-local pointer cannot be serialized |
| `clos` | statically known closure metadata | Partial: V1 closure record is not proven field-equivalent |
| `clos_vals` | closure-valued registers | Not represented |
| `reg_kinds` | static field-kind metadata per register | Not represented |
| `pending` | lifted definitions awaiting insertion | Not represented |
| `owns_fn_defs` | ownership/lifecycle flag | Not semantic MIR; must be handled by adapter lifecycle, not serialized blindly |
| `allocator`, `store`, `engine`, `store_ref` | process-local services/pointers | Excluded from portable MIR; adapter must resolve needed semantic data and report excluded runtime handles |

## 5. Required next schema extension

Before implementing the production adapter, extend V1 with:
1. exact symbol IDs and pool identity/ownership;
2. complete function signature parameter/result type and QTT data;
3. all typed metadata representation/layout/provenance variants and sparse absence;
4. closure/lifting fields that affect emitted code or call ABI;
5. loop/break metadata where still semantically live at the projection point;
6. an explicit distinction between portable semantic MIR and process-local compiler state.

Each excluded field must have a written classification: semantic, derived/recomputable, lifecycle-only, or obsolete. Unknown classification means reject.

## 6. Security, resource and performance conditions

- Validate all integer conversions and arithmetic before allocation or indexing.
- Bound blocks, instructions, call arguments, string bytes, definitions and total work.
- Reject duplicate or ambiguous symbol mappings.
- Reject unresolved fallthrough before backend emission.
- Never treat an incomplete projection as complete.
- Keep full QBE emission as the reference while the projection and runtime liveness scan are compared.
- Measure projection time and peak memory separately from QBE emission; avoid adding a second full copy if a bounded visitor can suffice.
- Report allocation counts and copied bytes where instrumentation exists. No performance gain is claimed by this schema.

## Validation status

This is a source inventory and migration contract. It does not establish semantic preservation or prove that V1 covers all production state. The next code change should extend the schema based on this table, then implement a bounded adapter with an explicit loss/rejection result.
