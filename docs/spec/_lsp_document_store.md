# LSP DocumentStore and JSON-RPC boundary

**Status:** bounded in-memory document lifecycle and parser/handler validation are implemented; full process-level editor interoperability remains open (#414).

## Resource limits

- At most 256 simultaneously open documents.
- At most 8 MiB of UTF-8 text per document.
- At most 32 MiB of aggregate document text.
- URI length is limited to 4,096 UTF-8 bytes and must be non-empty.
- At most 4,096 content changes in one didChange notification.
- Limits and arithmetic are checked before allocating replacement content; size calculations must not wrap.

## Document lifecycle

- didOpen rejects duplicate URIs and documents outside the resource budget.
- didChange validates document version and applies a batch atomically: any invalid edit leaves the previous document unchanged.
- didClose releases the stored text and updates aggregate accounting.
- The DocumentStore owns document text; callers must not retain slices across mutation or close.
- Closing or replacing one document must not invalidate unrelated document contents.

## Position and edit semantics

- LSP positions use zero-based UTF-16 code units; document storage and Tree-sitter columns use UTF-8 bytes.
- Conversion handles CRLF and supplementary-plane code points.
- An edit plan validates ranges and computes byte offsets and final size once; application reuses those offsets rather than rescanning the document.
- A UTF-16 position inside a surrogate pair is rejected or mapped according to the explicit conversion contract; it must never split a UTF-8 code point.
- Content-change batches are transactional.

## JSON-RPC boundary

- Request IDs preserve JSON string and integer types; invalid ID types are rejected.
- Notifications never receive responses. Known request methods without IDs are not dispatched.
- Malformed didChange notifications are logged to stderr and do not produce illegal JSON-RPC responses.
- stdout is protocol-only; diagnostics and logs belong on stderr.
- Diagnostics include document version where the LSP method supports it.
- OOM and transport failures are propagated rather than silently converted into successful empty results.

## Verification status

Unit tests cover document accounting, limits, atomic edits, UTF-16/UTF-8 conversion, CRLF, supplementary characters, JSON-RPC ID/type validation and malformed payloads. The real executable lifecycle (initialize, document notifications, requests, shutdown and exit) must also be exercised with fragmented and coalesced stdin writes, process timeouts and stdout protocol parsing before claiming full LSP end-to-end compatibility (#414).
