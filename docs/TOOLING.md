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

## Zig independence — priority P0

Zig remains required by the current compiler/build/test path. The target is a Heaven-owned compiler and toolchain with a reproducible Stage 0 → Stage 1 → Stage 2 bootstrap, followed by CI jobs that prove build/test operation with Zig absent. The current Heaven-native doctor is only a limited first slice; it does not establish toolchain independence. Track the migration and its Z0–Z5 exit criteria in [issue #992](https://github.com/aziz-abouchi/heaven/issues/992) and [`_zig_independence_roadmap.md`](spec/_zig_independence_roadmap.md). Do not remove the Zig bootstrap before the replacement path is reproducible and differentially validated.

## Self-hosting requirement

The Python doctor and all current Zig/Python/shell tooling are transitional bootstrap implementations. The first Heaven-native slice now exists at `tools/doctor.hvn`: it checks the presence of core repository inputs, but it does not yet inspect host tool versions or process environment. Its execution is now validated by the main CI workflow: the built Heaven executable runs the file, and CI checks each required input marker and rejects any reported absence. This confirms execution and these six repository-presence checks only; it does not make the Heaven-native doctor a replacement for the bootstrap doctor, nor does it validate host tool versions, JSON diagnostics, or strict-mode behavior. The mandatory migration ledger, target module map, bootstrap stages and removal criteria are defined in [`docs/spec/_self_hosted_toolchain.md`](spec/_self_hosted_toolchain.md). No Heaven-specific tool is intended to remain implemented in a non-Heaven language. Host OS interfaces and external target toolchains remain integration boundaries; Heaven-owned orchestration and policy do not.

## Next implementation slices

1. Make diagnostics a shared structured schema across CLI, LSP and CI.
2. Replace the current LSP's ad-hoc JSON field extraction with bounded JSON-RPC framing and parsed JSON messages.
3. Add formatter idempotence, parser golden tests, and compiler differential test commands.
4. Add proof-status and proof-certificate inspection, keeping `tested`, `differentially validated`, `trusted`, and `proved` distinct.
5. Expose Core/MIR/QBE inspection and reproducible benchmark reports.
6. Move tool orchestration from Zig to Heaven as the language becomes self-hosting.
