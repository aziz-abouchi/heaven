# Self-hosted parser: fail-closed file parsing

## Problem

The compatibility function `parse_file` in `lib/heaven_parse.hvn` returns the
AST accumulated before the first `PErr`. It also stops after its 5,000-form
guard by returning the accumulated prefix. Both cases are ambiguous with a
valid shorter file and can cause downstream evaluation to accept a truncated
program.

## Change

`parse_file_checked` returns an explicit `FileRes`:

- `FileOk Exprs`: every top-level form was parsed and the token stream was
  consumed;
- `FileErr Str`: the first parser error, a no-progress condition, or the
  5,000-form resource limit was reached.

The checked parser is fail-closed. It never exposes a partial AST as success.
The evaluator entry point `run` now uses this checked result and returns a
`VErr` on parse failure rather than evaluating a valid prefix.

The legacy `parse_file` remains temporarily for source compatibility. It is
not an accepted boundary for untrusted or production source. Callers must
migrate to `parse_file_checked`; removal of the compatibility path is a
separate migration gate.

## Resource and complexity notes

The parser retains the existing 5,000 top-level-form budget. The checked path
adds a progress check to prevent a malformed parser branch from looping without
consuming tokens. This check is linear in the token suffix in the worst case
because it uses structural token-list equality; it is deliberately correctness-
first and should be replaced by an explicit consumed-token cursor when the
parser representation supports one. No performance gain is claimed.

## Validation

`tests/selfhost_parser.sh` adds interpreter/QBE/WASM cases for:

1. a valid multi-form file;
2. a valid prefix followed by an unexpected closing parenthesis;
3. a non-empty token stream at the configured form limit.

The expected result is complete AST size for case 1 and the explicit error
sentinel for cases 2 and 3. The exact-head CI and differential run remain the
acceptance gate. These tests are not a formal proof.
