# MCP stdio transport

**Status:** bounded incremental newline-delimited framing, complete stdout writes and process-level initialize/tools-list framing tests are implemented; end-to-end echo fidelity and full protocol error-ID coverage remain open.

## Framing contract

- MCP JSON-RPC messages are newline-delimited UTF-8 JSON.
- Input reads are arbitrary byte fragments. The transport must not assume one OS read equals one message.
- The accumulator preserves incomplete tails and emits every complete frame, including multiple frames received in one read.
- A frame is limited to 1 MiB excluding its LF delimiter. CRLF is accepted. Empty lines are ignored by the server.
- EOF is valid only between frames. EOF with a non-empty tail, or a frame exceeding the limit, terminates the transport rather than attempting to resynchronize.

## Output contract

- stdout is reserved for JSON-RPC frames.
- Every response and delimiter is written completely; partial writes are retried.
- A zero-length write or stdout error is fatal. The server must not emit later frames after losing stream synchronization.
- Diagnostics belong on stderr.

## JSON-RPC behavior

- The `jsonrpc` member must be exactly `"2.0"`; malformed JSON, invalid requests, unknown methods and invalid parameters use distinct JSON-RPC error classes.
- String and numeric request IDs are serialized as JSON values, not coerced to null, including in error responses whenever the frame is parseable and the ID is valid.
- Notifications are identified by the absence of an ID, not by raw substring matching or method-name heuristics; a request carrying an ID is never silently discarded.
- Heaven string results are decoded from their JSON representation before being embedded in MCP results.

## Tool admission and schema validation

- The authoritative Heaven registry decides whether a tool is declared, exposed and dispatchable; a schema fallback never grants permission to call a tool.
- Argument validation uses the registry schema when present. For compiled-in native Zig tools only, the server may use the matching compiled schema if the registry export omits `inputSchema`.
- Malformed schemas fail closed, and unknown or disabled tools remain rejected before execution.

## Remaining acceptance work

- Add a process-level MCP echo test with quotes, backslashes, newlines and non-ASCII text and compare the exact returned string.
- Preserve request IDs in protocol error responses and validate malformed ID types.
- Add process-level echo fidelity coverage with quotes, backslashes, newlines and non-ASCII text; the current process harness validates initialize, authoritative `tools/list`, fragmented/batched frames, notification suppression, truncated EOF and the frame budget.
