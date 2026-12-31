# MCP stdio framing contract

## Problem

The MCP server reads stdin in chunks of up to 65,536 bytes. A read boundary is
not a protocol boundary: one JSON-RPC/NDJSON line may span several reads, and
one read may contain several complete lines. Treating each read as a complete
set of lines can therefore reject valid fragmented messages or lose message
boundaries.

## Contract

- Input is newline-delimited JSON-RPC (NDJSON).
- The receiver retains an incomplete suffix between reads.
- Every complete line is processed exactly once, in arrival order.
- Multiple complete lines in one read are processed independently.
- At EOF, a non-empty final line without LF is processed once.
- A frame larger than 1 MiB fails closed with \`error.FrameTooLarge\`.
- Empty/whitespace-only lines are ignored.
- Notifications produce no JSON-RPC response through the existing message handler.

## Implementation and trade-offs

The receiver uses one reusable \`ArrayListUnmanaged(u8)\` pending buffer and a
fixed 64 KiB read buffer. It scans for LF, processes complete slices, then
compacts the unconsumed suffix once per read. This avoids allocating a new
buffer for each read and avoids repeatedly shifting bytes for each line.

The 1 MiB limit bounds retained incomplete input. The implementation can
temporarily append one 64 KiB read before checking the limit, so its transient
buffer capacity may exceed the frame limit by at most one read chunk.

## Validation

Unit tests cover an incomplete fragment, multiple frames in one input slice,
and EOF without a trailing LF. These tests validate the delimiter helper and
boundary policy. Full process-level tests must additionally exercise actual
stdin fragmentation and stdout response ordering.

## Evidence classification

- Observed defect: the previous loop treated each \`readStdin\` result as if it
  ended on a line boundary.
- Implemented behavior: persistent buffering and explicit maximum frame size.
- Tested: delimiter-helper cases in the Zig unit-test suite, pending CI.
- Not claimed: end-to-end stdio integration validation, performance improvement,
  or a formal protocol proof.
