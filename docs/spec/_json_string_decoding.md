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
  characters and unterminated strings.

## Literal token validation

The parser also requires exact `null`, `true` and `false` tokens followed by a
JSON value delimiter (whitespace, comma, closing array or closing object).
Prefixes and suffixes such as `nul`, `truex` and `falsex` are rejected
instead of being accepted as valid values. This closes a token-boundary
ambiguity; it does not by itself establish complete JSON grammar compliance.

## Complete-document parsing

`json_parse_complete` is the strict entry point for a standalone JSON
document: it accepts trailing JSON whitespace and rejects any other trailing
bytes. `json_parse` remains the lower-level value parser and intentionally
returns the next input offset for callers parsing within a larger buffer.

## Container separator grammar

Array and object parsers require a value or member after every comma.
Trailing commas such as `[1,]` and `{"a":1,}` are rejected. Empty
containers remain valid. Regression cases cover both rejection and ordinary
multi-element/multi-member containers. This closes a strict-grammar gap; it
does not establish complete RFC 8259 compliance.

## Numeric representation limitation

The current `JNum` representation is an `Int`. Numeric parsing therefore
accepts signed integer tokens only, including negative values, and rejects
leading-zero forms, decimal fractions and exponent notation rather than
accepting a numeric prefix. Full JSON number support requires a representation
that can preserve the required range and precision; it is not claimed here.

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
The status renderer remains separate; no claim of byte-for-byte parity or
performance improvement is made.
