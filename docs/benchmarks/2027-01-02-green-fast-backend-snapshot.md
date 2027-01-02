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


## Campagne native #183 — candidat QBE #1197, 2 janvier 2027

La campagne #183 (run [53294520406](https://github.com/aziz-abouchi/heaven/actions/runs/53294520406), artefact `heaven-green-fast-183-1`, SHA-256 `5411c2d6fbf703ab4ad588777d5af08cb870178030c8ad9403e4f5d234a5b101`) a terminé avec succès : 101 processus frais par implémentation, 3 warmups exclus, 4 000 itérations bootstrap et validation exacte de stdout. Commit mesuré : `5d8188b787cc657c413bd05712366b2ed252f8c8`, arbre `a6876caf21d15aafa723840ae56b488c9b235148`. Hôte : runner GitHub Actions Linux x86_64, 4 vCPU.

| Workload | Heaven/QBE | Zig | C | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 2,4251 ms | 1,2260 ms | 1,9006 ms | 1,4945 ms | 1,7084 ms | 2,8734 ms |
| memory_touch_1m | 4,5372 ms | 4,5255 ms | 4,3636 ms | 4,5648 ms | 5,2228 ms | 5,5010 ms |
| fib_recursive_30 | 6,5356 ms | 3,2084 ms | 2,9262 ms | 2,9325 ms | 3,6870 ms | 4,9079 ms |

Java et Node ont été exécutés sur les deux premiers workloads : Java 27,4866/33,6569 ms et Node 40,8954/49,5159 ms (somme/mémoire). RSS médian Heaven : 14 500/15 092/15 592 KiB. Ce sont des pics RSS du processus enfant direct, pas des allocations.

**Interprétation stricte :** la campagne valide l'exécution du candidat et ses sorties, mais ne mesure pas le gain causal de la transformation. Le runner #183 n'est pas comparé à la base sur le même runner dans une séquence A/B appariée ; les chiffres #182/#183 ne doivent pas être soustraits pour conclure à une progression, car les hôtes diffèrent. Heaven reste derrière Zig sur somme et Fibonacci ; l'accès mémoire est quasiment à égalité avec Zig (écart médian d'environ 0,26 %), mais ce constat n'isole pas l'effet de l'optimisation QBE. Énergie package indisponible sur les échantillons ; aucune conclusion énergétique. Le vrai prochain test est un protocole base/candidat intercalé sur un runner identique.


## Campagne native #186 — baseline étendue, 2 janvier 2027

La campagne #186 (run [53298996838](https://github.com/aziz-abouchi/heaven/actions/runs/53298996838), artefact `heaven-green-fast-186-1`) a terminé avec succès sur le commit mesuré `75904896f960b3963b13766e0afdef8dd67af8ab`. L'arbre était propre avant et après la campagne (`dirty=false`). Protocole : 101 processus frais par implémentation, 3 warmups exclus, ordre d'exécution randomisé, 4 000 itérations bootstrap et validation exacte de stdout. Hôte : Linux Azure x86_64, noyau 7.0.0-1020-azure, 4 vCPU.

Cette campagne complète la fixture Fibonacci avec Java/HotSpot et JavaScript/Node.js. Les trois workloads disposent désormais de huit implémentations chacun.

| Workload | Heaven/QBE | Zig | C | C++ | Rust | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,5465 ms | 1,7565 ms | 2,1459 ms | 2,1849 ms | 2,1578 ms | 4,4482 ms | 34,4062 ms | 43,7417 ms |
| memory_touch_1m | 6,8648 ms | 5,1701 ms | 5,6798 ms | 6,2242 ms | 6,6014 ms | 7,3235 ms | 42,4830 ms | 59,6537 ms |
| fib_recursive_30 | 7,2439 ms | 4,1414 ms | 3,8831 ms | 4,1489 ms | 4,6138 ms | 6,7182 ms | 35,3070 ms | 29,3815 ms |

Les intervalles bootstrap à 95 % et les échantillons bruts sont conservés dans le JSON/CSV de l'artefact. Heaven reste derrière les meilleurs comparateurs sur les trois fixtures : environ 2,02× le temps de Zig sur somme, 1,33× sur mémoire, et 1,87× le temps de C sur Fibonacci. Ces ratios sont des rapports de médianes propres à cette campagne, pas des ratios universels ni une mesure A/B de l'effet d'une optimisation.

Le RSS médian du processus enfant direct pour Heaven est de 14 448 / 15 040 / 15 604 KiB, dans l'ordre des workloads. Ce n'est pas une attribution des allocations du runtime. L'énergie est `null` pour tous les échantillons : aucune conclusion énergétique n'est possible. Les compteurs d'allocations restent ceux du processus CLI de compilation, collectés séparément ; les octets copiés sémantiquement ne sont pas mesurés.

**Interprétation et limites :** #186 valide une nouvelle ligne de base et l'extension de couverture Java/Node sur Fibonacci. Elle ne contient pas une paire base/candidat intercalée et ne démontre aucun gain de performance causé par une optimisation. Ne pas comparer directement les temps de #186 avec #182 ou #183 pour annoncer une progression : les hôtes et/ou conditions diffèrent. Les profils mémoire restent idiomatiques et ne constituent pas une comparaison d'allocateurs à stratégie identique.


## Candidat QBE #1208 — campagne #188, 2 janvier 2027

La campagne [#188](https://github.com/aziz-abouchi/heaven/actions/runs/53300555593), artefact `heaven-green-fast-188-1`, s'est terminée avec succès (101 processus frais par implémentation, 3 warmups exclus, ordre équilibré, sorties exactes). Elle mesure le candidat QBE du commit `750105c965c6d1c5b49cbbf1ebaa9e3c5e94c72f`, arbre propre. Les toolchains et le profil hôte rapportés sont les mêmes familles que #186 (Azure Linux, AMD EPYC 9V74, 4 vCPU), mais il s'agit d'une autre exécution GitHub Actions et non d'une paire base/candidat intercalée.

| Workload | Heaven candidat | Zig | C | C++ | Rust | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 2,5997 ms | 1,5076 ms | 2,0261 ms | 2,0215 ms | 1,9464 ms | 4,2014 ms | 32,7156 ms | 42,2388 ms |
| memory_touch_1m | 5,4312 ms | 4,8054 ms | 5,5358 ms | 5,5816 ms | 6,2670 ms | 6,8340 ms | 40,7330 ms | 57,7630 ms |
| fib_recursive_30 | 6,3911 ms | 3,7271 ms | 3,8215 ms | 3,6916 ms | 4,2931 ms | 6,2237 ms | 33,5825 ms | 27,9053 ms |

Le codegen conservé montre bien l'effet structurel attendu : dans la fonction Fibonacci, deux comparaisons exclusivement consommées par un branchement passent de `%t =w ceql ...` suivies de `%r =l extsw %t` et `jnz %r` à `%t =w ceql ...` suivi directement de `jnz %t`. L'extension de signe et le registre MIR i64 intermédiaire sont éliminés pour ces cas. Les usages supplémentaires conservent le chemin booléen i64 canonique, couvert par un test négatif.

**Interprétation stricte :** #188 valide l'exécution, les sorties et la génération de code du candidat ; les médianes de Heaven sont inférieures à celles de #186 sur ces trois workloads, mais les autres implémentations ont également changé de temps entre les exécutions. Ces écarts inter-campagnes ne sont donc pas une mesure causale du gain QBE. Aucune fusion ni affirmation de gain ne doit reposer sur cette comparaison. Il faut une campagne A/B dédiée, base et candidat compilés sur le même runner, échantillons appariés/intercalés, ordre randomisé et au moins 101 paires valides.

RSS médian du processus enfant direct pour Heaven : 14 532 / 15 128 / 15 692 KiB. Énergie indisponible pour tous les échantillons. Le diagnostic `perf stat` est également indisponible : la politique hôte expose `perf_event_paranoid=4` et refuse les compteurs matériels. Ces limites ne doivent pas être interprétées comme une consommation nulle.
