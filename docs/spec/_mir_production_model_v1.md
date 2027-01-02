# Production-facing MIR interchange model V1

**Status:** Heaven-native schema prototype. It is not a serializer, a production adapter, or a replacement for the Zig MIR.

## Purpose

The V0 model mixed control-flow terminators with ordinary instructions and omitted most metadata on `MirFunction`. V1 makes the most important boundary distinctions explicit so a later adapter cannot accidentally erase them.

## Represented in V1

- The current integer instruction families, including shifts and comparisons.
- Ordinary instructions separated from the block terminator.
- Explicit `jump`, `branch`, `ret` and unresolved `fallthrough` terminators.
- Block IDs and order, function counters, root plus function definitions.
- String-pool bytes and symbol/index references.
- Logical-type states and QTT quantity constructors.
- Function signature binding status and parameter register mapping.
- Closure and capture records.

## Deliberate exclusions and open mapping work

This schema is not yet a lossless projection of `MirFunction`. In particular, the adapter still needs an audited mapping for:
- actual symbol identity and the distinction between symbol IDs and string-pool indices;
- full signature parameter types and quantities, including absent versus unresolved data;
- all closure/lifting fields, including root/lift relationships, pending lifted definitions, captured symbol/register correspondence and register kinds;
- string-pool ownership/sharing across lifted functions;
- provenance and source spans if present at the Core/MIR boundary;
- process-local allocator, Store and Engine pointers, which must not be serialized as ordinary MIR data.

A production adapter must return either a complete projection with a machine-readable loss report or a deterministic rejection. It must not silently fill missing metadata with defaults. The V1 constructors are a schema scaffold, not evidence that these mappings are implemented.

## Acceptance gates

1. Inventory every field and union case in the current production Zig MIR.
2. Add a mapping table with exact source and target fields, including explicit treatment of process-local pointers.
3. Reject unknown variants and unsupported metadata.
4. Bound total blocks, instructions, arguments, string bytes and recursive traversal.
5. Differentially compare projected MIR against source MIR summaries and independently validate the projected structure.
6. Only then route the runtime scanner through this projection.
7. Keep full QBE runtime emission as the reference until semantic differential tests and reproducible size/time/RSS measurements justify pruning.

## Validation status

The Heaven schema and focused constructor tests are added in this tranche. CI is the authority for compilation and test status. No production integration, semantic proof, security guarantee, runtime-size reduction or performance improvement is claimed.
