# QBE runtime footprint audit

**Scope:** source-level audit of `src/backend/mir_qbe.zig` at main
`fcedf229de6fcb8c1158379db1ef48fde9eb962c`. This is not a benchmark and
does not establish resident-memory savings or runtime improvements.

## Observed emitter behavior

The emitter currently writes these elements for every QBE program:

- `data $__heaven_data = align 16 { z 16777216 }`: a 16 MiB zero-filled
  static data region;
- `data $__heaven_data_top` and the `$__bump` allocator, including
  overflow and capacity checks;
- helper definitions for byte access, memory fill, indexed i64 access,
  string equality and raw allocation/free.

Additional helpers for byte-to-string conversion, raw syscalls, concatenation
and integer-to-string conversion are emitted when libc mode is enabled.
The `__peek_int64` and `__poke_int64` external calls with their expected
arities are already lowered inline by `emitInstr`; their helper definitions
are nevertheless emitted.

The static zero-filled segment is not equivalent to 16 MiB of immediately
resident physical memory. Depending on object format, linker and operating
system, it can primarily affect BSS / virtual address-space size. Measure
binary sections, virtual size and RSS separately before assigning a cost.

## Risks and constraints

- Removing the arena when no allocation is used requires a whole-program scan
  across root MIR and all emitted function definitions.
- The scan must include direct MIR `alloc` instructions and external calls
  whose helper bodies allocate through `$__bump`.
- A helper cannot be omitted merely because the source-level call is absent
  from the root function: emitted function definitions can call it.
- `no_libc` changes the emitted helper set and must be part of the dependency
  analysis.
- Function-pointer tables and indirect calls need separate validation; helper
  liveness must not infer reachability from only direct calls.
- Any unknown allocator-related external must fail closed or conservatively
  retain the allocator.

## Staged implementation

1. Introduce a pure whole-program runtime-requirement analysis over root MIR
   and eligible `fn_defs`. Its result is a compact bitset of required runtime
   facilities, not a string-name-based textual rewrite.
2. Keep the current emitter as the reference implementation and add tests for
   each facility in isolation, combinations, nested user functions, indirect
   calls and libc/freestanding profiles.
3. Emit the arena and allocator only when the analysis proves they are
   required. Retain the current conservative behavior for unknown externals.
4. Emit independent helpers only when required. Model helper-to-helper
   dependencies explicitly (for example, string helpers depend on the bump
   allocator).
5. Differentially compare interpreter, current QBE and optimized QBE outputs
   across fixtures and fuzz-generated programs. Reject any unsupported
   dependency before emitting bytes.
6. Measure generated IL bytes, object sections, executable size, compile time,
   peak RSS, runtime and allocations/copies where instrumentation is
   available. Record toolchain versions and exact source SHA.

## Acceptance criteria

- Identical observable results for all supported programs.
- No unresolved QBE symbols in libc or freestanding profiles.
- Unknown or malformed external calls retain conservative behavior or are
  rejected before output.
- No additional allocations or copies in the analysis beyond a documented
  bounded scratch representation.
- No performance or memory claim without repeatable before/after samples and
  confidence intervals.

**Status:** audit and implementation contract only. The dependency analysis,
selective emission and measurements are not yet implemented.
