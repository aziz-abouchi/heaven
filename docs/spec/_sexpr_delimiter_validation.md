# Expression parser delimiter validation

## Problem

The S-expression tokenizer and the infix-operator scanners track nested parentheses with unsigned depth counters. A closing parenthesis at depth zero could underflow a counter. An unterminated nested expression could also leave tokenization incomplete and be mistaken for an empty expression.

## Contract

- A closing parenthesis is accepted only when the current nesting depth is positive in every scanner.
- The S-expression tokenizer and both infix scanners reject a nonzero nesting depth at end of input.
- Malformed delimiter sequences return `error.InvalidSyntax`.
- The tokenizer must not wrap its depth counter or reinterpret malformed input as the unit value.

## Alternatives

1. Keep relying exclusively on the outer expression scanner. This leaves the tokenizer's own precondition implicit and makes direct/internal callers fragile.
2. Use a signed depth counter. This would represent negative depth but still require a final validation and would weaken the existing nonnegative-depth invariant.
3. Validate before decrementing and validate zero at end of input. This keeps the counter unsigned and makes the local invariant explicit.

Option 3 is selected.

## Validation

The regression tests cover stray closing delimiters in S-expression tokenization and infix scans, plus unterminated nested expressions in all three paths.

This is a parser correctness hardening. No performance improvement is claimed. The exact commit's CI must pass before the change is considered validated.
