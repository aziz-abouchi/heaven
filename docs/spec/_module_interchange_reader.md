# Heaven module-interchange reader

**Status:** initial Heaven-native envelope validator, not a module reconstruction implementation.

## Scope

`lib/module_interchange.hvn` consumes the versioned S-expression emitted by
`src/core/module_dump.zig`. It validates:

- the outer `module` form, module name and format version;
- the presence and shape of `types` and `functions` sections;
- declaration-kind boundaries (`type` in `types`, `function` in
  `functions`);
- rejection of malformed input, unsupported versions and trailing tokens.

The parsed declaration forms remain `HP.Expr` values. This deliberately
preserves their structure and order without pretending that Heaven can
already reconstruct `TypeRegistry` or `Engine.fns`.

## Not yet implemented

- decoding escaped string payloads from the current Heaven lexer;
- validation of every nested parameter, constructor, runtime metadata,
  clause, guard, return type and body field;
- reconstruction of typed Core expressions and runtime registries;
- dump → read → rebuild → dump round-trip;
- CLI integration and differential comparison with the Zig writer.

The reader is therefore an initial B3.1 boundary, not B3.1 completion,
not compiler self-hosting, and not a Zig-independent build.

## Validation

`tests/test_module_interchange.hvn` covers the empty envelope, ordered
declaration counts, unsupported versions, wrong declaration kinds and
malformed input. The tests establish only the behaviors asserted by those
fixtures.
