# Heaven diagnostic model

**Status:** Heaven-native field predicates and validation smoke test; the stable aggregate record type and full CLI/LSP adoption remain future work.

## Validated field groups

The current model validates diagnostic fields at the boundary rather than pretending that a single aggregate Heaven record is already supported. This is intentional: the present frontend's record/ADT construction and pattern-matching limits do not yet provide a reliable representation for the full diagnostic payload.

- Severity is restricted to `error`, `warning`, `info` and `hint`.
- Proof status is restricted to `not_applicable`, `tested`, `differentially_validated`, `trusted` and `proved`.
- Diagnostic codes are 5–13 ASCII characters: the first character must be `A`–`Z`, and all remaining characters must be `A`–`Z` or `0`–`9`. The Heaven-native predicate checks the complete bounded string.
- Positions are zero-based UTF-16 coordinates. Each coordinate must be non-negative; an end position must not precede its start.
- Related-information count is limited to 64.
- A `proved` claim requires explicit evidence with non-empty kernel identity, kernel version and certificate digest. Other statuses cannot carry proof evidence.

## Trust boundary

Proof status is independent of severity and message wording. A consumer must never infer a proof claim from display text. A producer must validate the concrete related-information entries, URI, source range and all serialized values before allocating or emitting an LSP/CLI payload.

The 28 CI probes exercise accepted and rejected field combinations. They do not establish that all CLI, LSP or runtime producers have migrated, and they are not a formal proof of the implementation.

## Next step

Introduce a compiler-supported immutable diagnostic record (or a validated constructor API) with bounded related entries and explicit proof evidence. Then migrate CLI, LSP and runtime producers through adapters and add end-to-end serialization tests.
