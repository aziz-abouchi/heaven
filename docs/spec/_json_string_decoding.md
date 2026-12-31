# JSON string decoding migration

## Scope

This change replaces raw JSON string-body retention with decoding in
`stdlib/json/parse.hvn`.

Implemented behavior:
- decodes the JSON escapes for quote, reverse solidus, solidus, backspace,
  form feed, newline, carriage return and tab;
- decodes a four-hex-digit Unicode escape when it denotes a non-surrogate
  BMP scalar and encodes that scalar as UTF-8 (not as a truncated byte);
- rejects unknown escapes, malformed hexadecimal escapes, raw control
  characters and unterminated strings;
- releases each temporary UTF-8 byte buffer after `string_of_bytes` copies it.

## Deliberate limitation

UTF-16 surrogate-pair escapes are currently rejected. A valid JSON surrogate
pair therefore remains unsupported until the runtime's Unicode scalar and
UTF-8 string construction contract is confirmed. This is not a complete
JSON-string implementation and must not be described as such.

## Validation

Regression cases cover two-byte and three-byte UTF-8 output, ASCII preservation,
invalid hexadecimal digits and surrogate rejection in `tests/test_json_parse.hvn`.
CI and compiler
execution are still required before treating the behavior as validated.
The UTF-8 encoder uses one temporary allocation per decoded Unicode escape;
those buffers are released after copying, but the accumulated string is still
built incrementally. A single-buffer decoder remains a future optimization.
The status renderer remains separate; no claim of byte-for-byte parity or
performance improvement is made.
