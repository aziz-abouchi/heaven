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


## Résultats campagne native #174 — fixture Fibonacci corrigée

La campagne #174 (run GitHub Actions 53221976237, artefact `heaven-green-fast-174-1`) a terminé avec succès : 101 échantillons par implémentation, 3 warmups et 4 000 itérations bootstrap. La fixture Heaven utilise maintenant la même condition de base `n < 2` que les autres implémentations. Les médianes ci-dessous sont en millisecondes ; les mesures sont des processus frais et les intervalles sont des IC bootstrap 95 %.

| Workload | Heaven | Comparateurs pertinents | Lecture |
|---|---:|---:|---|
| `sum_squares_3m` | 3,422 (3,410–3,432) | Zig 1,601 ; C++ 1,713 ; C 1,947 ; Rust 2,006 | Heaven est 2,14× plus lent que Zig. Profil idiomatique, pas preuve d'un écart algorithmique pur. |
| `memory_touch_1m` | 6,387 (6,245–6,458) | Zig 4,976 ; C 5,780 ; C++ 5,973 ; Rust 6,033 | Heaven est 1,28× plus lent que Zig et environ 1,06–1,11× plus lent que C/C++/Rust. Les modèles mémoire diffèrent. |
| `fib_recursive_30` | 5,925 (5,914–5,935) | C 3,610 ; C++ 3,621 ; Zig 3,693 ; Rust 4,143 ; Go 6,185 | Heaven est 1,60–1,64× plus lent que C/C++/Zig, 1,43× que Rust, et environ 4 % plus rapide que Go. Contrôle de flot de base aligné. |

Ces chiffres corrigent l'invalidité de la fixture #167 : Fibonacci est maintenant comparable au niveau de la condition de base et du calcul récursif, sans prétendre que les compilateurs, conventions ABI et runtimes sont identiques. Les workloads somme et mémoire restent des profils idiomatiques. Les RSS directs observés sont du même ordre de grandeur (environ 14–16 Mio selon le workload) et ne prouvent aucun avantage d'allocations runtime. Aucun compteur énergétique exploitable n'est fourni.

Le prochain travail de performance doit donc cibler le coût d'exécution natif de Heaven sur les trois profils, en commençant par l'inspection du code QBE émis, les appels runtime et les compteurs d'instructions disponibles sur un runner autorisé. Il faut établir un A/B apparié avant de revendiquer un gain.


## Optimisation QBE candidate after #174

The captured `fib_recursive` codegen shows a `w` comparison result extended to the canonical MIR `l` boolean and then consumed only by `jnz`. PR [#1187](https://github.com/aziz-abouchi/heaven/pull/1187) adds a conservative same-block optimization: retain the word-sized result only when a whole-function use scan proves it is consumed exactly once, solely as a branch condition. Additional uses (including phi inputs, calls, stores, returns and arithmetic) retain the original i64 path. Positive and negative emitter tests are included. This is a candidate optimization, not a measured improvement; CI and a paired before/after campaign are still required.


## Résultat QBE natif vs WASM Core — campagne #176

La campagne dédiée #176 (run 53287650517, artefact `heaven-qbe-wasm-176-1`) a réussi avec 101 échantillons par backend, 3 warmups et 4 000 rééchantillonnages bootstrap. Sur le même source Heaven `sum_squares_3m` :

| Backend | Médiane processus frais | IC bootstrap 95 % | RSS médian |
|---|---:|---:|---:|
| Heaven/QBE | 4,175 ms | 4,097–4,363 ms | 14 280 KiB |
| Heaven/WASM + Wasmtime | 14,199 ms | 13,942–14,563 ms | 26 548 KiB |

Le ratio apparié WASM/QBE est de 3,43 (IC bootstrap 95 % : 3,34–3,58). Sur ce workload, le profil WASM mesuré est donc environ 3,43× plus lent et utilise environ 1,86× le RSS direct-child de QBE. Cette campagne inclut le démarrage du processus et de Wasmtime ; elle ne sépare pas compilation, validation, instanciation, premier appel et steady-state. Elle ne représente pas WASI Preview 1 ni le Component Model. Les mesures d'énergie et les allocations runtime détaillées ne sont pas disponibles. Ne pas généraliser à d'autres workloads.
