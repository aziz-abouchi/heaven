# Benchmark and backend status audit — 2027-01-02

This is an evidence-bounded planning snapshot. It does not replace a fresh benchmark run or CI validation.

## Existing benchmark evidence

The latest completed statistical campaign is **#167** (101 fresh-process samples per implementation, 3 warmups, 4,000 bootstrap iterations). The native matrix contains Heaven/QBE, C, C++, Rust, Zig, Go, Java/HotSpot and JavaScript/Node for the first two workloads; Fibonacci currently has six implementations (Heaven, C, C++, Rust, Zig and Go).

| Workload | Heaven/QBE | Best measured comparator | Comparator median | Heaven / comparator |
|---|---:|---|---:|---:|
| sum_squares_3m | 3.556 ms | Zig | 1.755 ms | 2.03x slower |
| memory_touch_1m | 6.259 ms | Zig | 4.827 ms | 1.30x slower |
| fib_recursive_30 | 6.910 ms (raw) | — | — | **Not comparable** |

The #167 Fibonacci medians are retained as raw observations only, not as a valid cross-language comparison: inspection found that Heaven used two pattern clauses (`fib 0`, `fib 1`) while C/C++/Rust/Zig/Go used a single `n < 2` condition. This made the source-level control flow different despite the same recurrence. PR #1178 first tried an unsupported `fn fib(n)` form and the Heaven compile failed; the fixture now uses the compiler's native `fib n = if ...` definition and a new campaign is running. Do not publish a Fibonacci ratio until that campaign succeeds. The first two workloads remain idiomatic comparisons, not strict algorithmically controlled pairs.

Campaigns #165, #166 and #167 used the same declared runner class (Ubuntu 24.04, AMD EPYC 9V74, 4 vCPU, Zig 0.15.2 and identical QBE binary hash), but absolute medians shifted across runs for all implementations. #167's lower absolute medians therefore must not be presented as a Heaven-only speedup. More importantly, #165 and #166 were already descendants of QBE optimization #1088. Their captured memory_touch.ssa and memory_touch.qbe.s SHA-256 values are identical to #167, and no __peek_int64/__poke_int64 callsites are present in the generated workload code. The campaign does not demonstrate a causal benefit from #1088. The #167 raw Fibonacci ratio (C/Heaven 0.5197, 95% CI 0.5181–0.5214) is superseded as a comparative claim by the discovered fixture mismatch; the first #168 attempt failed on unsupported recursive-definition syntax; the corrected native `fib n = if ...` fixture is now being remeasured in #1178.

The direct-child peak RSS medians for Heaven are 14,580 KiB, 15,172 KiB and 15,668 KiB respectively. They do not establish a memory advantage: this is process RSS, not runtime allocation attribution. Energy is unavailable; allocation diagnostics were disabled; semantic copied bytes remain uninstrumented. Do not infer energy or allocations from missing counters. These are workload-specific observations, not a language ranking, and must not be extrapolated to all programs or targets.

## Required language expansion

Add independently versioned and reproducible toolchains for Pony, Carp, Haskell (GHC), Idris 2, Lys, SWI-Prolog and Erlang/OTP. Elixir and Gleam are useful additional BEAM comparisons. Record compiler/runtime versions, flags, CPU governor, OS, host, warmup, sample count, raw samples and failures. Avoid silently omitting languages that cannot compile a workload: report the reason.

Workloads must cover arithmetic, recursion, allocation/GC, data structures, parsing, concurrency/message passing, startup/compile time and memory pressure. Compare equivalent semantics and include language-idiomatic implementations; do not force every language into one artificial coding style.

## Heaven backend matrix — actual scope

- QBE native: operational for a subset; not complete MIR coverage.
- WASM: partial MIR emission and partial host profiles; not a complete WebAssembly implementation.
- JavaScript: existing expression exporter is not a validated MIR backend. The MIR backend begins as a separately scoped implementation.
- C: expression exporter, not a complete MIR backend.
- JVM: no operational classfile backend.
- BEAM: no operational BEAM backend or OTP integration backend.
- Heaven VM/HBC: architecture proposal only; no complete VM or stable bytecode format.
- LLVM: research/investigation, not a production backend.

Every backend needs an explicit target IR, host profile, capability/import contract, validator, unsupported-feature rejection, conformance suite, differential tests and artifact-level tests. A registry entry is not proof of implementation.

## Benchmark each Heaven target separately

Report native/QBE, WASM (freestanding and WASI separately), JavaScript (Node and browser separately), C export, JVM, BEAM and Heaven VM only when each target can execute the same eligible workload correctly. Never compare a backend that cannot run a workload by substituting another backend's result. Include compile time, startup, steady-state latency, throughput, peak RSS, allocation/copy counts and energy only where measured with a trustworthy instrument.

## Optimization gates before the next statistical campaign

1. Land optimizations behind explicit flags or guarded passes with semantic-preservation tests.
2. Run differential AST/MIR/QBE/WASM tests and adversarial validator tests.
3. Establish allocation/copy instrumentation and memory peak methodology.
4. Record machine and energy measurement provenance; if energy instrumentation is unavailable, mark energy unavailable.
5. Run paired, randomized A/B trials on the same host with raw samples, warmups and confidence intervals.
6. Publish regressions as well as improvements. Do not cherry-pick workloads or samples.

The full statistical expansion is intentionally blocked until optimization changes are implemented and validated. Existing results remain the baseline; no new performance improvement is claimed by this document.

## Migration priorities

Migrate pure, deterministic logic first: MIR cost model, diagnostics, scope/symbol utilities, rational arithmetic, then logic/e-graph passes. Keep Zig bootstrap, build orchestration and platform/FFI adapters until Heaven has differential parity and CI coverage. Migrate QBE/WASM lowering only after the common MIR contract and validator are mandatory and complete for the relevant opcode subset.

## Related tracking

- Backend completion epic: #1151
- JavaScript MIR backend: #1152
- Typed MIR validator and common gate: #1154
- Documentation and Book v2 synchronization: #1157
- Benchmark harness and protocol: #465


## Mesure QBE natif vs WASM Core : campagne dédiée

La PR [#1183](https://github.com/aziz-abouchi/heaven/pull/1183) ajoute un manifeste distinct qui compile **le même fichier Heaven** vers QBE natif et WAT/Core, puis vérifie la même sortie sur chaque warmup et chaque échantillon de processus frais. Elle réutilise le runner statistique (101/201/501 échantillons, 3 warmups, ordre contrebalancé, bootstrap et artefacts bruts). Le premier workload est `sum_squares_3m` uniquement.

Cette mesure inclut le démarrage du processus et de Wasmtime ; elle ne sépare pas encore validation, instantiation, premier appel et steady-state. Elle ne représente pas WASI Preview 1 ni Component Model. Aucun résultat n'est disponible avant la fin du run #1183, et aucun avantage WASM/QBE n'est revendiqué.


## Mise à jour après le contrôle CI de la campagne WASM

La première implémentation du job QBE/WASM (#1183) a été rejetée avant mesure : le manifeste déclarait des `algorithmic_strategy` différentes pour les deux backends, alors que le runner exige une stratégie identique pour un workload contrôlé. La CI a également détecté des champs DOCGEN périmés dans le README. La correction est portée par [#1185](https://github.com/aziz-abouchi/heaven/pull/1185), recréée sur le `main` courant avec une stratégie commune et des faits README actualisés. La campagne #1185 est en cours ; aucun résultat backend ne doit être publié avant validation.


## Mise à jour après le contrôle CI de la campagne WASM

La première implémentation du job QBE/WASM (#1183) a été rejetée avant mesure : le manifeste déclarait des `algorithmic_strategy` différentes pour les deux backends, alors que le runner exige une stratégie identique pour un workload contrôlé. La CI a également détecté des champs DOCGEN périmés dans le README. La correction est portée par [#1185](https://github.com/aziz-abouchi/heaven/pull/1185), recréée sur le `main` courant avec une stratégie commune et des faits README actualisés. La campagne #1185 est en cours ; aucun résultat backend ne doit être publié avant validation.
