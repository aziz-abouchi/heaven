# JSON string decoding migration

## Scope

This change replaces raw JSON string-body retention with decoding in
`stdlib/json/parse.hvn`.

Implemented behavior:
- decodes the JSON escapes for quote, reverse solidus, solidus, backspace,
  form feed, newline, carriage return and tab;
- decodes four-hex-digit Unicode escapes for BMP scalars and valid UTF-16
  surrogate pairs, encoding the resulting Unicode scalar as UTF-8 (not as a
  truncated byte);
- rejects unknown escapes, malformed hexadecimal escapes, raw control
  characters, malformed UTF-8 byte sequences (including overlong encodings,
  surrogate encodings, truncated sequences and values above U+10FFFF), and
  unterminated strings;
- copies each temporary UTF-8 byte buffer with `string_of_bytes`; `raw_free` is currently a no-op in the interpreter, QBE and WASM backends, so temporary allocations remain live until the execution region is reclaimed.

## Deliberate limitation

Unpaired high and low surrogates are rejected, as are malformed or truncated
pairs. The decoder still constructs strings incrementally, and the complete
JSON string grammar remains subject to broader conformance testing. This is
not a claim of full RFC 8259 compliance.

## Validation

Regression cases cover two-, three- and four-byte UTF-8 output, valid
surrogate-pair decoding, unpaired/malformed surrogate rejection, valid raw
four-byte UTF-8 preservation, malformed raw UTF-8 rejection, ASCII
preservation and invalid hexadecimal digits in `tests/test_json_parse.hvn`.
The new raw UTF-8 checks and fixtures require exact-head CI and compiler
execution before treating the behavior as validated.
The UTF-8 encoder uses one temporary allocation per decoded Unicode escape.
The current interpreter, QBE and WASM `raw_free` implementations are no-ops;
these buffers therefore remain in the execution region until its lifetime ends. The
accumulated string is still built incrementally. A single-buffer decoder remains a future optimization.
The status renderer remains separate; no claim of byte-for-byte parity or
performance improvement is made.
