# GREEN & FAST — backend and language snapshot (2027-01-02)

**Evidence status:** this snapshot records completed campaigns and explicitly separates measured facts from unavailable measurements. It is not a universal language ranking.

## Native language matrix

The completed corrected campaign #174 used 101 fresh-process samples per implementation, 3 warmups and 4,000 bootstrap iterations. The available implementations are Heaven/QBE, C, C++, Rust, Zig, Go, Java/HotSpot and JavaScript/Node.js for the first two workloads; Fibonacci includes Heaven, C, C++, Rust, Zig and Go.

| Workload | Heaven/QBE | Zig | C | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3.422 ms | 1.601 ms | 1.947 ms | 1.713 ms | 2.006 ms | 4.003 ms |
| memory_touch_1m | 6.387 ms | 4.976 ms | 5.780 ms | 5.973 ms | 6.033 ms | 6.718 ms |
| fib_recursive_30 | 5.925 ms | 3.693 ms | 3.610 ms | 3.621 ms | 4.143 ms | 6.185 ms |

These are medians from fresh processes on the campaign host. The sum and memory workloads are idiomatic profiles, not strict algorithmic equivalence. Fibonacci's Heaven fixture was corrected to use the same `n < 2` base condition and recursive recurrence. Heaven is behind the best native comparators on all three workloads; it is slightly faster than Go on Fibonacci. These are fixture-specific results.

Pony, Carp, Haskell/GHC, Idris 2, Lys, SWI-Prolog and Erlang/OTP are not yet measured. They must be added with pinned toolchains and explicit unavailable/failure reporting rather than silently omitted.

## Heaven backend comparison: QBE vs WASM Core

Campaign #176, artifact `heaven-qbe-wasm-176-1`, completed with 101 paired fresh-process samples, 3 warmups and 4,000 bootstrap iterations. It compiles the same pinned Heaven source and checks the same expected output on every sample.

| Backend | Median | Bootstrap 95% CI | Direct-child peak RSS median |
|---|---:|---:|---:|
| Heaven/QBE | 4.175 ms | 4.097–4.363 ms | 14,280 KiB |
| Heaven/WASM + Wasmtime 52.0.1 | 14.199 ms | 13.942–14.563 ms | 26,548 KiB |

The paired WASM/QBE wall-time ratio is 3.429 (bootstrap 95% CI 3.336–3.585). This one-workload cold-process test includes Wasmtime process startup. It does not isolate validation, instantiation, first-call or steady-state costs, and it is not a WASI Preview 1 or Component Model benchmark. The energy field is unavailable; allocation diagnostics are disabled. RSS is direct-child peak RSS, not runtime allocation attribution.

## Backend maturity (do not confuse registry with implementation)

- QBE native: operational for a subset; not complete MIR coverage.
- WASM Core/WAT: partial MIR emitter and host profile.
- JavaScript: expression exporter; not a validated full MIR backend.
- C: expression exporter; not a complete MIR backend.
- JVM: no operational classfile backend.
- BEAM: no operational BEAM backend or OTP integration backend.
- LLVM: research/investigation, not a production backend.
- Heaven VM/HBC: architecture proposal; no stable bytecode format, verifier or complete VM.

Each backend needs a target IR contract, host/capability import policy, validator, fail-closed unsupported-feature handling, conformance suite and differential tests. Do not mark a backend complete based on a registry entry.

## Performance, memory and energy gates

The next native optimization candidate is #1187: avoid extending a comparison result to canonical i64 when a whole-function use scan proves it is consumed only as a branch condition. It has positive and negative emitter tests. It is not yet a measured speedup; full CI and paired A/B measurement must pass first.

The QBE runtime footprint remains a known issue: the current native runtime uses a static 16 MiB BSS bump region and `raw_free` is a no-op in that profile. This is not equivalent to a general-purpose reusable allocator. The Heaven-native runtime-needs analysis (#1188) is an abstract first tranche and is not yet connected to MIR collection or QBE emission.

No reliable energy result is available from these campaigns. Do not infer energy from wall time, CPU time or RSS. The runner must report unavailable counters as null. Memory reporting must distinguish process RSS, allocator-requested bytes, live/peak bytes, and semantic copies.

## Workload expansion plan

Add language and backend comparisons in distinct profiles:

- Pony: actors, messaging, supervision and native compute.
- Carp: native compute, ownership/region and allocation behavior.
- Haskell/GHC and Idris 2: functional workloads, allocation/GC and compile cost.
- Lys: native compilation and, when supported, WASM.
- SWI-Prolog: unification, recursion, indexing and backtracking.
- Erlang/OTP: BEAM startup, lightweight processes, message throughput, supervision and recovery.
- Heaven/QBE and Heaven/WASM: same-source backend tests, cold startup and separately measured steady-state.
- Heaven/JavaScript, JVM, BEAM, LLVM and Heaven VM: benchmark only after the respective backend can execute the same eligible workload correctly.

Use multiple workload families: arithmetic, recursion, memory/allocation, parsing, data structures, compilation, startup, long-lived services, actors/messages, streams, networking and WASI. Keep idiomatic and algorithmically controlled comparisons separately labeled.

## Implementation and migration status

The compiler frontend, typed MIR, QBE/WAT emitters and low-level runtime remain substantially Zig. The Heaven-native doctor is a first migration tranche; the Heaven-native MIR validator and QBE runtime-needs analysis are prototypes, not production replacements. Migrate deterministic pure logic first, then diagnostics and repository tooling, and only later compiler/emitters after typed MIR validation is mandatory and differential parity is established. Keep bootstrap and low-level host/FFI boundaries until replacements are proven.

The dependent/HoTT kernel remains incomplete: PathP, transp, hcomp, Glue and HIT are not delivered. Studio's REPL exists, but debugger, profiler, process/resource management, integrated TDD and complete LSP/Git workflows remain unfinished. Hab remains a general web framework; River needs dedicated actor/message and resilience benchmarks.

## Reproducibility

Campaign references:
- Native corrected campaign #174: GitHub Actions run 53221976237, artifact `heaven-green-fast-174-1`.
- QBE/WASM campaign #176: GitHub Actions run 53287650517, artifact `heaven-qbe-wasm-176-1`.
- QBE branch-only comparison optimization: PR #1187 (candidate; no gain claimed).
- Heaven-native runtime needs analysis: PR #1188 (not yet connected to production).


## Nouvelle campagne #180 — 2 janvier 2027 (branche QBE #1187)

La campagne #180 a terminé avec succès : 101 processus frais par implémentation, 3 warmups exclus, 4 000 itérations bootstrap et validation exacte de stdout. Commit mesuré : `28ddd3bf935a1f731d1981872925afd4634c7650`. L'artefact brut est `heaven-green-fast-180-1` (run 53288852118).

| Workload | Heaven/QBE | Zig | C | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 2,938 ms | 1,396 ms | 2,301 ms | 1,764 ms | 1,855 ms | 4,416 ms |
| memory_touch_1m | 5,751 ms | 5,238 ms | 5,722 ms | 5,716 ms | 6,693 ms | 7,430 ms |
| fib_recursive_30 | 8,467 ms | 3,866 ms | 3,977 ms | 3,977 ms | 4,468 ms | 6,531 ms |

Java et Node sont également présents pour les deux premiers workloads ; leurs médianes sont respectivement 37,252/44,936 ms pour Java et les résultats Node sont conservés dans le JSON brut. RSS médian Heaven : 14 464 KiB, 15 056 KiB et 15 544 KiB dans l'ordre des workloads. Ces chiffres sont des pics RSS du processus enfant direct, non des allocations attribuées.

**Comparabilité temporelle :** le précédent #174 s'est exécuté sur un hôte AMD EPYC 7763, tandis que #180 s'est exécuté sur Intel Xeon Platinum 8573C. Les chiffres #180 ne doivent donc pas être soustraits à #174 pour annoncer un speedup ou une régression. La campagne #180 confirme le niveau actuel sur son propre hôte, pas le gain causal de la transformation #1187. Le QBE capturé contient bien des comparaisons word-size consommées directement par `jnz` dans le code généré, mais il manque encore un A/B base-vs-candidat apparié sur le même runner pour isoler l'effet.

L'énergie package est indisponible sur les 303 échantillons Heaven ; les compteurs perf sont bloqués par `perf_event_paranoid=4`. Pas de revendication énergétique ou de gain de cycles. La campagne reste utile comme nouvelle ligne de base multi-langages, avec les limites d'hôte explicitées.


## Campagne native #182 — 2 janvier 2027 (validation de la branche #1187)

La campagne #182 (run [53290259958](https://github.com/aziz-abouchi/heaven/actions/runs/53290259958), artefact `heaven-green-fast-182-1`, SHA-256 `841653db5a98b4db60a5e059f9b8f30ae0a3d44a215b450047e0d258704a2849`) a terminé avec succès : 101 processus frais par implémentation, 3 warmups exclus, 4 000 itérations bootstrap et validation exacte de stdout. L'arbre mesuré est propre. Le commit de merge synthétique est `a7ebb054926b8acc6d152f448ae3cc17874ec12f`. Hôte : AMD EPYC 9V45, Linux Azure, 4 vCPU.

| Workload | Heaven/QBE | Zig | C | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,2081 ms | 1,8599 ms | 2,4470 ms | 2,1363 ms | 2,5162 ms | 3,6977 ms |
| memory_touch_1m | 5,8289 ms | 5,5472 ms | 6,0869 ms | 6,4307 ms | 6,0550 ms | 6,9687 ms |
| fib_recursive_30 | 5,1689 ms | 3,3247 ms | 3,7110 ms | 3,6992 ms | 3,9726 ms | 5,6298 ms |

Java et Node ont aussi été exécutés sur les deux premiers workloads : Java 33,4017/38,5495 ms et Node 36,7360/47,5607 ms (somme/mémoire). Le RSS médian Heaven est de 14 592/15 180/15 676 KiB, dans l'ordre des workloads. Il s'agit du pic RSS du processus enfant direct, non d'une mesure d'allocations attribuées.

**Interprétation :** Heaven reste derrière Zig sur les trois workloads. Sur l'accès mémoire, l'écart de médiane est d'environ 5,1 %. Cela décrit cette fixture et cet hôte ; cela ne démontre pas un gain causal de la transformation #1187. Le run #182 mesure la branche candidate dans la CI PR, mais ne contient pas une paire base/candidat exécutée sur le même runner.

**Limites :** aucune mesure `energy_package_uj` n'est disponible. Le profilage `perf stat` a été tenté mais refusé par `perf_event_paranoid=4`. Aucun gain énergétique ou de cycles n'est revendiqué. La campagne #180 utilisait un Intel Xeon Platinum 8573C ; #182 utilise un AMD EPYC 9V45. Les temps des deux campagnes ne doivent donc pas être soustraits pour annoncer une progression ou une régression.
