# MCP stdio framing contract

## Problem

The MCP server reads stdin in chunks of up to 65,536 bytes. A read boundary is
not a protocol boundary: one JSON-RPC/NDJSON line may span several reads, and
one read may contain several complete lines. Treating each read as a complete
set of lines can reject valid fragmented messages or lose message boundaries.

## Contract

- Input is newline-delimited JSON-RPC (NDJSON).
- The receiver retains an incomplete suffix between reads.
- Every complete line is processed exactly once, in arrival order.
- Multiple complete lines in one read are processed independently.
- At normal EOF, a non-empty final line without LF is processed once.
- A frame larger than 1 MiB fails closed with `error.FrameTooLarge`.
- Empty or whitespace-only lines are ignored.
- The JSON-RPC version must be exactly `2.0`.
- A JSON-RPC message without an `id` is a notification and produces no response,
  including when its method is unknown.
- The `notifications/initialized` method is accepted only as a notification;
  attaching an ID is an invalid request.
- A present request `id` must be a string or integer. `null`, booleans,
  fractional numbers, arrays, and objects are rejected as invalid request IDs.
- Error responses preserve a valid request ID. Malformed JSON produces a
  parse-error response with `id: null`; a parsed but invalid request produces
  `-32600` and retains its usable ID; an unknown method produces `-32601`.
- A stdin read error is propagated. It is not treated as normal EOF, and a
  buffered partial frame is not dispatched after an input failure.
- Stdout writes are retried until the complete response and its newline are
  sent; errors are propagated.
- A zero-length successful write fails explicitly with `error.WriteZero`,
  avoiding an infinite loop or silent truncation.
- A writer returning more bytes than requested fails with
  `error.InvalidWriteCount`.

## Implementation and trade-offs

The receiver uses one reusable `ArrayListUnmanaged(u8)` pending buffer and a
fixed 64 KiB read buffer. It scans for LF, processes complete borrowed slices,
then compacts the unconsumed suffix once per read. This avoids allocating a new
buffer for each frame and avoids repeatedly shifting bytes for each line.

The 1 MiB limit bounds retained incomplete payload. A complete 64 KiB read is
appended before frame validation, so the temporary pending byte length can
exceed the limit by at most one read chunk before rejection. The allocator's
capacity-growth policy may reserve more than the current payload length; the
exact capacity is allocator-dependent. No per-frame heap copy is required.

## Validation

Unit tests cover fragmented input across reads, multiple frames in one read,
a final frame without LF at EOF, oversized complete and incomplete frames,
partial stdout writes, zero-length and impossible stdout write counts,
invalid JSON-RPC versions, invalid request-ID types, unknown-method ID
preservation, parsed-invalid request error correlation, and rejection of IDs
on notification-only methods.

`tests/test_mcp_stdio.py` launches the actual `heaven mcp` process. It writes
the first request in fragments separated by delays, sends multiple frames in
the same process, includes a notification that must not produce a response,
and checks error codes and request-ID correlation. CI invokes it after the MCP
registry lifecycle test. This is subprocess-level integration coverage; it
does not replace unit-level buffer tests or prove arbitrary scheduler/read
fragmentation.

## Evidence classification

- Observed defect: the previous loop treated each `readStdin` result as if it
  ended on a line boundary and swallowed read/write failures.
- Implemented behavior: persistent buffering, bounded frames, and propagated
  transport errors.
- Tested in source: buffer and writer regression cases, plus a subprocess test
  now wired into CI. The current commit's CI result remains the authority for
  whether compilation and execution actually passed.
- Not claimed: performance gain or formal protocol proof.
