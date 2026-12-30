# Heaven Studio — Formal Proof Workspace

**Status:** first browser integration slice; not a complete proof assistant UI.

## Product contract

The Proof Workspace has two synchronized reading levels:

- **Understand:** state the proposition, explain the exact engine outcome in accessible language, and state what the outcome does not establish.
- **Formal:** preserve the raw local engine response and expose formal metadata only when the engine bridge actually supplies it.
- **Source & provenance:** show the submitted editor snapshot and invalidate its result when the source changes.

The UI must never invent a proof tree, hypotheses, dependency list, kernel version, proof term or certificate. It must not infer kernel certification from successful tactics, canonical equality, an axiom, external trust, a test pass or an unclassified result.

## Current integration

The `/hab/ide` page hosts the editor and REPL as same-origin sibling frames. The editor sends a bounded `proof-evaluate` request over the existing same-origin BroadcastChannel. The REPL accepts only a theorem declaration and an optional `prove` command using the currently supported methods (`simplify`, `eval`, `induction`, `rewrite`). It executes these locally and returns a correlated response to the parent; the parent forwards it to the editor.

The response is interpreted conservatively:

| Engine status | User-facing meaning |
|---|---|
| `kernel_certified` | The engine reports that the exact proof term was accepted by the trusted kernel. |
| `solved` | Tactic goals were solved; this is not kernel certification. |
| `canonically_equivalent` | Canonical equivalence only; not kernel certification. |
| `axiom` | An assumption, not a derived proof. |
| `trusted` | External trust, not a local kernel proof. |
| `unclassified` / missing status | No certification claim can be made. |
| `rejected` | The attempt failed. |
| edited source / no response | Stale or unknown; never positive evidence. |

## Known limitations and next contracts

The current REPL response does not expose a replayable proof term, formal context, hypotheses, axiom/dependency closure, source-to-goal mapping or kernel build identity. The interface says so explicitly. The source extractor selects the nearest theorem at or before the editor caret. It currently supports a single-line theorem proposition and one `proof by ...` method line. Each attempt receives a fresh internal theorem identifier to prevent an earlier declaration from being reused; the REPL session is capped at 64 attempts to bound retained theorem state. It does not claim support for multiline elaboration, interactive tactic trees or arbitrary proof scripts.

Next implementation steps:
1. Add a typed proof-result DTO emitted directly by the proof core, including theorem identity, exact proposition, status, method, source snapshot, assumptions, dependencies and checker identity.
2. Expose a replayable certificate or a stable certificate digest that can be independently rechecked by the trusted kernel.
3. Add proof-state streaming for goals, hypotheses, case splits, substitutions and tactic history.
4. Link each pedagogical explanation step to a formal proof node and source range.
5. Add guided proof literacy lessons and counterexample exercises in Learn.
6. Add browser E2E tests for every status, malformed requests, response correlation, timeouts and stale source.

LLM explanations remain optional and non-authoritative. The trusted kernel alone certifies proof validity.
