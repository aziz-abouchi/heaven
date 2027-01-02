# Zig → Heaven migration: pure math syntax preprocessing

## First compiler-core port

Source: `src/core/math.zig`, public helper `Math.preprocessPower`.
Heaven destination: `core/preprocess_power.hvn`.

The helper is a useful first migration target because it is deterministic,
pure with respect to the host, has no allocator or Store dependency in its
contract, and is called by the symbolic differentiation path before parsing.

## Scope of this stage

- Normalize infix exponent syntax such as `x^2` to `(^ x 2)`.
- Preserve additive/multiplicative suffixes and parenthesized operands.
- Leave already-prefix exponent forms unchanged.
- Keep the implementation in Heaven and exercise it with regression cases.

## Compatibility limits

This staged port intentionally mirrors the current Zig scanner rather than
claiming a complete expression parser. Like the current helper, it is not
quote-aware and does not replace the Pratt parser. Inputs outside the covered
operator grammar remain subject to differential tests and follow-up work.

## Migration gates

1. Heaven regression tests pass on the exact commit.
2. Expand differential fixtures against the Zig implementation, including
   malformed parentheses, tabs, nested groups, chained exponents and strings.
3. Switch the production call site only after parity is established.
4. Remove the Zig helper only when no production caller remains and the
   Heaven path is measured and validated.

No runtime speed or memory improvement is claimed yet; this first stage
establishes a Heaven implementation and test surface.
