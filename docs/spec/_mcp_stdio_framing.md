# MCP stdio framing and bounded transport

**Status:** implementation tranche; newline-delimited JSON-RPC over stdio.

The MCP server reads arbitrary stdin chunks. A read boundary is not a message
boundary: the transport accumulates a suffix until LF, and can process several
complete frames from one read without losing bytes.

Resource and failure contract:

- One JSON-RPC frame is limited to 1 MiB, excluding its LF delimiter.
- The limit is checked before appending each fragment to the pending frame.
- A frame exceeding the limit terminates the stdio session with
  `MessageTooLarge`; the server does not attempt to reinterpret the tail as a
  new request.
- EOF with a non-empty pending frame terminates with `TruncatedFrame`.
  Complete frames before EOF are processed normally.
- Empty lines are ignored; CR/LF and surrounding horizontal whitespace are
  trimmed before JSON parsing.
- Every response is written until all bytes are accepted. Interrupted system calls are retried; a zero-byte write
  or other I/O error terminates the transport instead of silently emitting a
  truncated JSON-RPC response.
- Notifications do not receive responses, including unknown methods without
  an `id`.

The regression harness covers fragmented writes, multiple frames in one
batch, incomplete EOF, and an over-budget frame. It does not claim to test
kernel-level partial writes deterministically; the write-all loop is the
runtime guard for that condition.
