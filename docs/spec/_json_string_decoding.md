# JSON string decoding migration

## Scope

This change replaces raw JSON string-body retention with decoding in
`stdlib/json/parse.hvn`.

Implemented behavior:
- decodes the JSON escapes for quote, reverse solidus, solidus, backspace,
  form feed, newline, carriage return and tab;
- decodes a four-hex-digit Unicode escape when it denotes a non-surrogate
  code point;
- rejects unknown escapes, malformed hexadecimal escapes, raw control
  characters and unterminated strings.

## Deliberate limitation

UTF-16 surrogate-pair escapes are currently rejected. A valid JSON surrogate
pair therefore remains unsupported until the runtime's Unicode scalar and
UTF-8 string construction contract is confirmed. This is not a complete
JSON-string implementation and must not be described as such.

## Validation

Regression cases are added to `tests/test_json_parse.hvn`. CI and compiler
execution are still required before treating the behavior as validated.
The status renderer remains separate; no claim of byte-for-byte parity or
performance improvement is made.
