# Heaven diagnostic model

**Status:** source-level typed model and validation smoke test; full CLI/LSP adoption remains incremental.

## Data contract

A diagnostic carries a stable code, a severity from the closed `error`/`warning`/`info`/`hint` vocabulary, a human-readable message, source, optional URI and source range, a bounded related-information count, a proof status from a closed vocabulary, optional help text, and optional proof metadata.

Source positions use zero-based UTF-16 code units, matching LSP. Ranges must have non-negative coordinates and an end position that is not before the start. Optional strings, ranges and related information are validated before serialization or transport.

## Proof claims

Proof status is independent of diagnostic severity. A `proved` claim is valid only when evidence is present and contains non-empty kernel identity, kernel version and certificate digest. Other statuses must not carry proof evidence; this prevents an unverified claim from being promoted to a proof result.

## Diagnostic codes

Codes use an uppercase initial, a bounded alphanumeric body and three to five trailing digits. The validator rejects malformed and out-of-range values.

## Implementation boundary

The Heaven-native model is deliberately data-only. Producers must validate values at their boundary; consumers must not infer proof validity from severity, wording or a display label. The current smoke test exercises representative valid and invalid values. The shared model is not yet a claim that every CLI, LSP or runtime path has migrated.


## Resource bounds

The Heaven-native model caps related information at 64 entries per diagnostic. The source-level model validates the already-counted number of related entries and clamps its bounded counter to the 65 sentinel; transport adapters remain responsible for validating concrete entries and enforcing the limit before allocating or serializing them. Enum-like severity and proof-status values are represented as strings because the current Heaven data parser does not yet support multi-constructor declarations.