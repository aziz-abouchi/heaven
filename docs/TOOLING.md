# Heaven developer tooling

`heaven-doctor.py` is the first read-only environment diagnostic in the unified tooling track.

```sh
python3 tools/heaven-doctor.py
python3 tools/heaven-doctor.py --json
python3 tools/heaven-doctor.py --strict
```

- Exit code `0`: required repository structure and Zig version are valid.
- Exit code `1`: at least one required check failed; `--strict` also fails on warnings.
- JSON output is intended for editor integrations and CI. The tool does not install, mutate, or download anything.
- Missing vendored tools are warnings because `build.sh` is responsible for provisioning pinned dependencies.

## Tooling contract

The diagnostic is intentionally read-only. It checks the repository layout, exact Zig bootstrap version, Python and Git availability, QBE, and pinned vendor directories. It does not claim that a successful diagnosis proves the compiler, type checker, proof kernel, or runtime correct.

## Structured diagnostics

The shared JSON Schema is [`docs/spec/diagnostic.schema.json`](spec/diagnostic.schema.json), with semantics and LSP mapping in [`docs/spec/_diagnostic_contract.md`](spec/_diagnostic_contract.md). Proof status is explicit and orthogonal to diagnostic severity.

## Self-hosting requirement

The Python doctor and all current Zig/Python/shell tooling are transitional bootstrap implementations. The Heaven-native text and JSON reporters now share `tools/doctor_common.hvn` for file-presence semantics. The current `ReadFile` handler returns the sentinel string `ERROR: File not found or unreadable` when reading fails; a successful read of a zero-byte file returns an empty string. The shared predicate distinguishes these cases by comparing against that exact sentinel, not by testing content length. This contract is coupled to the current handler and must be revised if the effect is changed to return an explicit option/result. This is a readable-file predicate, not a metadata-level existence test, and unreadable files are reported absent. The native doctor still does not inspect host tool versions or process environment, so it is not yet a replacement for the bootstrap doctor. Its repository-input inventory is exercised by the main CI workflow; JSON schema and strict-mode parity remain separate migration gates. The mandatory migration ledger, target module map, bootstrap stages and removal criteria are defined in [`docs/spec/_self_hosted_toolchain.md`](spec/_self_hosted_toolchain.md). No Heaven-specific tool is intended to remain implemented in a non-Heaven language. Host OS interfaces and external target toolchains remain integration boundaries; Heaven-owned orchestration and policy do not.

## Next implementation slices

1. Make diagnostics a shared structured schema across CLI, LSP and CI.
2. Replace the current LSP's ad-hoc JSON field extraction with bounded JSON-RPC framing and parsed JSON messages.
3. Add formatter idempotence, parser golden tests, and compiler differential test commands.
4. Add proof-status and proof-certificate inspection, keeping `tested`, `differentially validated`, `trusted`, and `proved` distinct.
5. Expose Core/MIR/QBE inspection and reproducible benchmark reports.
6. Move tool orchestration from Zig to Heaven as the language becomes self-hosting.
