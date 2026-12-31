# LSP framing validation

## Problem

The Heaven LSP server previously extracted everything after the first
`\r\n\r\n` delimiter without checking the declared `Content-Length`.
A truncated frame could therefore be dispatched as if it were complete, and
bytes belonging to a following frame could be passed to the JSON handler.

## Change

- `parse_len_checked` accepts only a decimal Content-Length in the supported
  16 MiB bound and requires the complete header delimiter.
- `frame_valid` verifies that the declared body length is available before
  dispatch.
- `parse_body_checked` extracts exactly the declared body length.
- Offset-aware `parse_len_from`, `frame_valid_from`,
  `parse_body_from_checked` and `frame_next_offset` support strict parsing
  of coalesced frames in an existing buffer.
- The obsolete permissive recursive length parser was removed; the checked
  decimal parser is now the sole implementation.
- `serve_once_buffer` rejects malformed or truncated frames before invoking
  a method handler.

## Invariants and limits

- A declared body longer than the available bytes is rejected.
- Bytes after the declared body are not included in the extracted payload.
  The original input buffer remains available to a caller implementing
  multi-frame buffering.
- The current `serve_once` path still reads one bounded stdin buffer and does
  not yet retain a partial frame across multiple reads or dispatch multiple
  coalesced frames. This patch does not claim a complete streaming LSP loop.
- The 16 MiB limit is an implementation policy, not an LSP protocol maximum.

## Validation

The Heaven tests cover complete frames, malformed lengths, truncated bodies,
payload extraction bounded by Content-Length, and offset parsing of two
coalesced frames. CI results for the exact
branch head remain the acceptance gate. No formal proof or performance gain
is claimed.
