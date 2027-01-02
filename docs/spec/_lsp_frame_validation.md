# LSP framing validation

## Problem

The Heaven LSP server previously extracted everything after the first
`\r\n\r\n` delimiter without checking the declared `Content-Length`.
A truncated frame could therefore be dispatched as if it were complete, and
bytes belonging to a following frame could be passed to the JSON handler.

## Change

- `parse_len_checked` accepts only a decimal Content-Length in the supported
  16 MiB bound and requires the complete header delimiter.
- `parse_frame_checked` computes the delimiter and length once and returns
  a validity flag with the bounded payload.
- `frame_valid` and `parse_body_checked` remain convenience projections of
  that combined result.
- `parse_body_checked` extracts exactly the declared body length.
- Offset-aware `parse_frame_from_checked` returns validity, the bounded
  payload and the next-frame offset in one scan. The individual
  `parse_len_from`, `frame_valid_from`, `parse_body_from_checked` and
  `frame_next_offset` functions are projections/helpers for callers.
- The obsolete permissive recursive length parser was removed; the checked
  decimal parser is now the sole implementation.
- `serve_once_buffer` consumes the combined parse result, avoiding a second
  scan of the same header before invoking a method handler.

## Invariants and limits

- A declared body longer than the available bytes is rejected.
- Bytes after the declared body are not included in the extracted payload.
  The original input buffer remains available to a caller implementing
  multi-frame buffering.
- The parser accepts the required Content-Length line plus optional CRLF-
terminated header lines such as Content-Type. Additional header values are
ignored after their field names and line boundaries are checked. The current `serve_once`
path still reads one bounded stdin buffer and does not yet retain a partial
frame across multiple reads or dispatch multiple coalesced frames. This patch
does not claim a complete streaming LSP loop.
- The Heaven-native parser and the native bootstrap reader use an 8 KiB aggregate header budget, a 256-byte per-line budget and a 16 MiB body budget. These are implementation policies, not LSP protocol maxima.
- `Content-Length` is case-insensitive, must appear exactly once, and accepts only a positive unsigned decimal value with optional horizontal whitespace after the colon and after the digits. Header field names must be non-empty printable ASCII without whitespace or control bytes. Bare LF, malformed extension fields and duplicate `Content-Length` declarations are rejected.
- The Heaven parser is a pure bounded parser over an available buffer. It does not replace the native stdio transport loop yet; partial reads, read deadlines and typed EOF/I/O/protocol outcomes remain separate migration gates.

## Validation

The Heaven tests cover complete frames, malformed lengths, truncated bodies,
payload extraction bounded by Content-Length, offset parsing of two
coalesced frames, malformed bytes before the header delimiter, and header
scan-budget boundaries. CI results for the exact
branch head remain the acceptance gate. No formal proof or performance gain
is claimed.

## Native stdio reader hardening

The Zig stdio reader applies separate limits before allocating a body:

- CRLF is required for every header line and for the terminating blank line; bare LF is rejected;
- 256 bytes maximum per header line;
- 8 KiB maximum for the complete header section, including line endings and the terminating blank line;
- exactly one case-insensitive Content-Length field, with an unsigned decimal value greater than zero;
- 16 MiB maximum for the declared body.

The aggregate header budget prevents an unbounded sequence of individually
short, valid extension headers from consuming unbounded input-processing time.
The reader rejects a frame as soon as the next byte would exceed the budget.
These checks bound memory and input work, but do not by themselves establish a
wall-clock read deadline or a complete streaming LSP implementation. EOF and
framing rejection still share the current nullable return path and remain a
known diagnostic limitation.
