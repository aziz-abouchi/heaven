# Heaven-native status document renderer

## Scope

`tools/status_render.hvn` is the pure rendering core for
`docs/status.json` → `docs/STATUS.md`. It accepts the parsed JSON value
and produces Markdown. The existing Python entry point remains responsible
for process invocation, filesystem access and command-line compatibility.

This is an intentional first migration slice: rendering policy and formatting
logic move into Heaven before process and file orchestration are replaced.
The Python implementation remains the reference until byte-for-byte
differential tests cover every section kind, column count, escaping case,
optional text field and empty feature list.

## Current limitations

- The Heaven JSON parser currently retains escaped string contents; complete
  JSON escape decoding is required before it can consume every possible
  status document losslessly.
- Focused tests cover maturity labels, Markdown pipe escaping, empty tables,
  and three-/four-column feature rows. Full-corpus differential coverage is
  still missing.
- The Python wrapper has not yet been changed to call this renderer.
- No performance or memory improvement is claimed.

## Removal gate

Remove `scripts/status_gen.py` only after the Heaven CLI can read and write
the required files, the renderer matches the Python output byte-for-byte on
the repository corpus, malformed JSON and schema errors fail closed, and
CI invokes the Heaven implementation directly.
