# MIR constant folding V1

Status: experimental, opt-in, not enabled by default.

## Pipeline position

The pass runs in the shared AST-to-MIR lowering path, after reachable function construction and optional tail-SCC fusion, and before structural MIR and typed-SSA validation. It is applied to the root function and every lifted function.

Enable explicitly with:

```sh
HEAVEN_MIR_CONST_FOLD=1
```

Unset or `0` preserves the previous lowering behavior.

## V1 transformation

Within each basic block, scan instructions in source order and track only integer constants defined earlier in that same block. When a supported pure binary integer instruction has two known constant operands, replace that instruction with a `const_int` using the exact same destination register.

The original operand definitions are retained. This avoids use-def rewriting and DCE in the first version.

Supported operations: add, subtract, multiply, signed truncating division, remainder, bitwise AND/OR, left shift, arithmetic right shift, signed less-than and equality.

Arithmetic follows the current certificate's i64 profile: add/subtract/multiply wrap modulo 2^64; division by zero and signed division/remainder overflow are declined; shift counts outside [0, 63] are declined rather than masked. The pass never folds across blocks, phi nodes, calls, loads, stores or function boundaries.

## Verification and failure behavior

Each candidate is checked using `constant_fold_certificate.verifyMirRewriteAt`, binding the actual function block, source instruction positions, operation, register identities and replacement destination/value. A verifier rejection leaves the instruction unchanged. Allocation failure is propagated before any rewrite. The caller subsequently runs the existing structural MIR and typed-SSA metadata validation.

This local witness does not prove full CFG dominance, memory/effect equivalence or whole-program semantics. The pass's block-local scan establishes the local definition condition for its own candidates; broader propagation requires explicit CFG and dominance analyses.

## Tests

The dedicated `zig build test-mir-constant-fold` step covers:
- successful same-block folding with destination preservation;
- no propagation across basic-block boundaries;
- declining division by zero, signed remainder overflow and invalid shift counts.

The certificate module retains its own independent arithmetic and register-witness tests.

## Expected effects and limitations

Expected: fewer dynamic integer operations in the interpreter and potentially simpler QBE/WASM input for programs containing local constant arithmetic.

Not established: runtime speedup, reduced code size, energy savings, or improved compilation time. No performance claim is made. Input constant definitions are deliberately not removed, so this pass may increase no instruction count reduction beyond replacing an operation and may leave redundant constants for later DCE.

## Rollout

Keep opt-in until:
1. the exact-head CI test suite passes;
2. AST/MIR/QBE/WASM differential tests cover the supported subset;
3. raw before/after MIR and backend outputs are retained;
4. repeated benchmark campaigns show benefit without correctness, compile-time, memory or code-size regressions.

Follow-up passes (constant propagation across CFG, DCE, CSE and CFG simplification) remain separate work and must not be silently bundled into V1.
