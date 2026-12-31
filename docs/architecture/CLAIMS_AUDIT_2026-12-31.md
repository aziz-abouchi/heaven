# Claims audit — 2026-12-31

> This is a point-in-time evidence register, not a certification of the repository. Audited against the GitHub `main` tree at `7eab7003af1342434ad9170ac63b7bd7ecf13292`. Commit presence proves integration into the tree; it does not by itself prove that every workflow passed or that a feature is complete.

## Verified changes present on main

| Area | Evidence | What is established | What is not established |
|---|---|---|---|
| LSP framing | `a5ff24a8`, `docs/spec/_lsp_frame_validation.md`, `lib/lsp/frame.hvn`, `tests/test_lsp.hvn` | Strict, bounded Content-Length framing and tests for malformed headers, offsets, body lengths, truncation, optional headers and scan budgets are present. | No blanket security certification of the LSP server; fuzzing, adversarial lifecycle tests and all transport boundaries remain separate evidence. |
| MCP tool dispatch | `3f16187b`, `docs/spec/_mcp_heaven_lazy_dispatch.md`, `lib/mcp/tools.hvn`, `src/runtime/mcp_server.zig` | Heaven tools are dispatched lazily; obsolete Zig tool definitions were removed from this MCP dispatch path. | This is not global Zig independence. The compiler, build, tests, runtime and bootstrap still have Zig dependencies. |
| Agent capability manifest | `4ca91eac`, `docs/spec/_agent_capability_manifest.md`, `docs/spec/agent-capability-manifest.schema.json`, `scripts/agent_capabilities.py`, `tests/mcp/test_agent_capabilities.py` | A versioned manifest, MCP initialization handshake metadata, schema validation and CI coverage are present. | Does not establish end-to-end authorization, capability confinement or a complete security model for all agents/tools. |
| MIR/QBE parser and Print | `7eab7003`, `src/commands/qbe_cmd.zig`, `src/core/mir/compile.zig`, `tests/diff/87-lambda-arg-print.hvn` | Root parsing uses the real parser with a fallback; native Print is handled in MIR; the WASM fixture is explicitly skipped as unsupported. | The commit message reports local fixture/unit results, not a complete CI proof or broad MIR parity. The AST path remains a separate concern until the MIR-default migration is implemented. |

## Cross-cutting truth constraints

### Zig independence

**Status: not achieved.** The current roadmap is `docs/spec/_zig_independence_roadmap.md`. Its Z0–Z5 gates remain normative:

- Z0: exhaustive inventory of Zig sources, imports, invocations, build/test/CI dependencies and generated artifacts.
- Z1: Heaven-owned frontend/Core/MIR/driver with differential evidence.
- Z2: Heaven-owned backend path and documented ABI/platform contracts.
- Z3: reproducible Stage 0 → Stage 1 → Stage 2 bootstrap.
- Z4: clean build/test/release in an environment where Zig is absent.
- Z5: remove or isolate the bootstrap only after Z4 is stable.

A local replacement, a Heaven-native module, a zero-Zig runtime artifact, or removal of Zig definitions from one subsystem must never be reported as full Zig independence. External tools such as QBE, linkers and SDKs must be declared separately.

### MIR execution

The existence of a MIR compiler/interpreter and a real MIR parser does not imply that MIR is the sole execution path. The default `heaven run` migration and retirement of `run-mir` remain tracked by issue #1013 until code, tests, CLI help and documentation prove the transition.

### FAST and GREEN

No performance superiority claim is made here. A benchmark claim requires the controlled paired protocol tracked by #946, including equivalent workloads, output verification, randomized order, sufficient pairs and uncertainty intervals. Energy and resource metrics must be reported as measured or explicitly unavailable; estimates must not be presented as measurements.

### Recursive optimizer

The optimizer tracked by #1011 remains a target until transformations carry provenance, semantic validation, resource measurements, security limits and a tested rollback path. Passing unit tests alone is not a general proof of semantics preservation.

## Documentation freshness defect

At the audited main SHA, `docs/status.json` declared `updated: 2026-12-25` despite four changes present on 2026-12-31. PR #1021 corrects the canonical JSON source with dated evidence and regenerates `docs/STATUS.md`; the generated Markdown was reproduced and compared byte-for-byte with `scripts/status_gen.py`. This correction is present on this PR branch, not yet on `main`, and its CI freshness check must pass on the exact head before integration. It does not certify every feature row in the status register.

Issue #1020 tracks the remaining feature-by-feature reconciliation and CI anti-drift checks. This file records verified deltas and their limits; it does not replace that full reconciliation.

## Illustrations and books

The previous audit found 172 SVGs repository-wide: 171 in the two book trees (92 in v1, 79 in v2), and one elsewhere. Three v2 SVGs received basic accessibility metadata in the documentation PR #983. This is only a first batch: it does not certify semantic correctness, accessibility, consistency with current syntax/semantics, or absence of obsolete diagrams across all illustrations.

The two books must distinguish:
- current normative semantics and supported behavior;
- partial/experimental features with explicit limits;
- roadmap proposals;
- dated historical snapshots that must not be silently rewritten as current truth.

## Required next steps

1. Reconcile `docs/status.json` with the current tree and regenerate `docs/STATUS.md` using the repository's canonical generator.
2. Add machine-checkable evidence fields for important feature claims (status, source/test, commit, last verified revision, known limits).
3. Reconcile both books and all specs against the same claim register.
4. Audit every SVG for meaning, labels, accessibility, and correspondence with current language/compiler behavior.
5. Keep #992 (Zig independence), #1010 (automated Zig inventory), #1011 (recursive optimizer), #1012 (GREEN metrology), #1013 (MIR single path), #986 (drift CI), #984/#990 (SVG audit) and #1020 (claim reconciliation) as distinct, linked workstreams.

## Verification boundary

This document was prepared from GitHub file and commit metadata. No local build, full test suite, book build, image-by-image semantic review, or fresh benchmark campaign was run as part of this audit. CI status must be checked on the exact PR head before merge.
