# JSON string decoding

## Scope

`stdlib/json/parse.hvn` decodes JSON string bodies into UTF-8. The caller
passes the byte index immediately after the opening quote; the scanner returns
the closing-quote index and the parser resumes immediately after it.

Implemented behavior:

- decodes quote, reverse solidus, solidus, backspace, form feed, newline,
  carriage return and tab escapes;
- decodes `\\uXXXX` BMP scalars and valid UTF-16 high/low surrogate pairs;
- encodes Unicode scalars as UTF-8 bytes, rejecting surrogate code points and
  values outside U+0000..U+10FFFF;
- validates unescaped UTF-8, including continuation bytes, overlong forms,
  surrogate encodings, truncated sequences and the U+10FFFF upper boundary;
- accepts a valid multi-byte scalar whose final byte is immediately before
  the closing quote;
- rejects unknown escapes, malformed hex, unescaped control bytes, isolated
  surrogates, malformed surrogate pairs and unterminated strings.

## Allocation and lifetime

The active decoder allocates one scratch buffer per JSON string, sized from
the source span plus any existing prefix. Raw UTF-8 bytes are copied into this
buffer; escapes and Unicode scalars are emitted directly into it. The final
string is materialized once with `string_of_bytes`, rather than repeatedly
concatenating intermediate strings.

The implementation calls `raw_free` after materialization. In the current
interpreter, QBE and WASM backends, `raw_free` is a no-op, so the scratch
buffer remains live until the execution region is reclaimed. This is one
scratch allocation per decoded string, not one allocation per escape. The
compatibility encoder helpers used by tests have their own bounded four-byte
scratch buffer and are not used by the active decode loop.

## Deliberate limitations

This parser implements the string escape and UTF-8 validation behavior listed
above; it is not a claim of complete RFC 8259 conformance. Broader JSON grammar,
number precision, duplicate-key policy and adversarial resource budgets remain
separate validation work.

## Validation

`tests/test_json_parse.hvn` covers:
- JSON escapes and BMP Unicode escapes;
- two-, three- and four-byte UTF-8 boundaries;
- raw valid UTF-8 preservation and invalid continuation positions;
- overlong encodings, truncated sequences, encoded surrogates and values above
  U+10FFFF;
- valid and invalid UTF-16 surrogate pairs;
- empty, plain ASCII, mixed escaped/raw and long string payloads.

The tests must pass on the exact PR head. Differential QBE/MIR/WASM success
does not replace direct parser tests. No latency, allocation-count, peak-memory
or energy improvement is claimed without a reproducible measurement.
