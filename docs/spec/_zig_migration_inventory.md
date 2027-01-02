# Zig-to-Heaven migration inventory

**Snapshot:** 2027-01-02  
**Baseline:** `main` at `ee18af4b13b62c59f4c98d8d7be8735bb8cca7da`  
**Purpose:** identify implementation that can move to Heaven without weakening the trusted computing base, bootstrap reproducibility, or target portability.

This inventory separates *language-owned policy and orchestration* from *host primitives and target-specific machinery*. The goal is not to translate every Zig line mechanically. It is to make Heaven own its compiler semantics, tools, diagnostics, policy and orchestration while retaining small, auditable host adapters where necessary.

## Migration classification

| Area | Current Zig / other implementation | Can migrate? | Priority | Guardrail / exit condition |
|---|---|---:|---:|---|
| Repository doctor and diagnostics | `tools/heaven-doctor.py`, partial `tools/doctor*.hvn` | Yes, incrementally | P0 | Heaven implementation must match JSON/text schema, exit codes, strict mode, missing-tool and timeout behavior. Keep Python oracle until differential tests pass. Process/environment probes need a bounded host process capability; do not fake them with file-presence checks. |
| STATUS/documentation inventory | Python generator; draft Heaven port PR #1121 | Yes | P0 | Deterministic output, same input set, exact `--check` semantics and clean generated diff. Merge only after exact-head CI and generated-output parity. |
| Small deterministic source utilities | `scripts/check_parens.py`, related scripts | Yes | P0 | Good first standalone migration: bounded file reads, comment handling, exact line/column diagnostics, nonzero exit on malformed input. Add corpus and adversarial tests before replacing Python entry point. |
| CLI policy and dispatch | `src/commands/*.zig`, `src/core/commands/*.zig`, `bin/heaven.hvn` prototype | Yes, in layers | P1 | Heaven owns command routing, options, diagnostics and exit policy. Keep host adapters for filesystem/process/signal operations until capability contracts exist. |
| LSP and JSON-RPC policy | Zig command and transport modules | Yes, in layers | P1 | Heaven owns protocol state, JSON-RPC validation, document versions, cancellation and diagnostics. Keep bounded byte-stream and OS process adapters as minimal host primitives. Do not migrate before framing/parser tests pass. |
| Formatter and source analysis | Zig Tree-sitter adapter and formatter | Partially | P1 | Formatter policy and transforms can move; Tree-sitter grammar/parser C ABI may remain an external host dependency initially. Require golden corpus, idempotence and no-write-on-parse-error tests. |
| Test orchestration / differential runner | Python and shell under `tests/**`, Zig test harness | Yes, incrementally | P1 | Heaven should own test discovery, result model, budgets, reporting and differential policy. Keep compiler/build invocation behind an explicit host capability; preserve timeouts and process isolation. |
| Benchmark orchestration and report analysis | Python `bench/**`, Zig benchmark commands | Yes, in layers | P1 | Heaven can own manifest, workload selection, statistics/report schemas and comparisons. Keep monotonic clock, process isolation, affinity and hardware-counter access in host adapters. Never fabricate unavailable energy/allocation metrics. |
| Compiler frontend / Core / typer / MIR | Zig `src/core`, compiler modules | Yes; core objective | P2 | Move semantics only after stable serialized fixtures, golden diagnostics, positive/negative differential tests and MIR verifier. No big-bang rewrite. |
| QBE/WAT/WASM emitters | Zig `src/backend` | Yes, after MIR contract | P2 | Heaven can own emitters; retain QBE, assembler, linker and WASI SDK as explicit external tools. Compare emitted code and execution against Zig reference. |
| Proof kernel / dependent conversion | Zig `src/kernel`, `src/core/proof*.zig` | Technically, but high risk | P3 | Do not move until kernel judgments, substitution/ownership, conversion and rejection behavior have independent properties and audit coverage. A self-hosted kernel is not automatically sound. |
| Runtime allocators, scheduler, atomics, syscalls | Zig platform/runtime modules | Not as a direct rewrite | P3 | Keep minimal low-level host/target adapters until Heaven has explicit ownership, memory, atomic, scheduler and capability contracts. River remains the scheduler authority. |
| Build bootstrap and linker/assembler integration | `build.zig`, `build.sh`, external toolchains | Partially | P2 | Heaven may own orchestration and policy; retain a minimal Stage-0 bootstrap and external compiler/linker/assembler dependencies until Stage-1/Stage-2 fixed-point and Zig-absent CI pass. |

## Recommended execution order

### Batch 0 — immediately migratable tools

1. Complete the current Heaven STATUS generator migration (#1145, successor to #1121) and prove exact output parity.
2. Port `scripts/check_parens.py` to a Heaven CLI utility. It is small, deterministic, has no subprocess dependency, and exercises bounded file reads, string scanning, line/column diagnostics and exit codes.
3. Extend the existing Heaven doctor only for checks supported by existing safe primitives. Keep process/environment checks in Python until a bounded, capability-scoped process API is implemented.
4. Add a migration gate that compares Heaven output with the current bootstrap implementation on the same fixtures.

### Batch 1 — Heaven-owned orchestration

5. Move test discovery, test result aggregation and benchmark report analysis into Heaven. Keep process spawning, monotonic clocks, hardware counters and isolation behind explicit host interfaces.
6. Move CLI command policy and LSP protocol state into Heaven after bounded framing and structured JSON parsing are validated.
7. Move formatter policy while retaining Tree-sitter as a declared external parser dependency if needed.

### Batch 2 — compiler self-hosting

8. Stabilize and serialize AST/Core/MIR fixtures.
9. Move parser/elaboration/Core/MIR construction and verification in separate differential slices.
10. Move QBE/WAT/WASM emitters only after MIR semantics and verifier are stable.
11. Establish Stage 0 → Stage 1 → Stage 2 reproducible compiler builds before claiming self-hosting.

### Batch 3 — trusted and low-level components

12. Reassess proof-kernel migration only with independent soundness evidence.
13. Retain the smallest necessary host/target primitives for memory, process, filesystem, networking, atomics and scheduling. Their policy and orchestration should be Heaven-owned, but their existence does not make the language non-self-hosted.

## First implementation slice: parenthesis checker

The first new code migration should be `scripts/check_parens.py` → `tools/check-parens.hvn`.

Required compatibility:
- accept one or more source paths through `@argv`;
- ignore `--` line comments, but do not misinterpret comment markers inside string literals;
- detect an unmatched closing parenthesis at its exact 1-based line and column;
- report a positive remaining depth at EOF;
- preserve deterministic output and return nonzero if any input is invalid;
- reject unreadable/oversized inputs safely and never write to source files.

The existing Python implementation strips comments with a regular expression before scanning, which also strips `--` inside string literals. The Heaven replacement must correct that behavior, with regression fixtures, rather than preserve the bug.

**Do not delete the Python implementation** until Heaven output/exit behavior passes the shared fixture corpus and CI invokes the Heaven utility. A later cleanup commit removes the bootstrap script and its tests only after parity is established.

## Measurement and acceptance

Every migration records:
- old and new implementation paths;
- behavior/CLI compatibility and intentional bug fixes;
- positive, negative, boundary and adversarial tests;
- differential results and exact source SHA;
- build/test runtime and memory impact where measurable;
- bootstrap dependency retained or removed.

Migration is not automatically a performance optimization. Measure cold/warm startup, wall/CPU time and peak RSS on representative inputs. Keep the simpler or safer implementation if Heaven is slower until an optimization is justified. Energy remains unavailable unless a trustworthy, attributable measurement source exists.

See also `docs/spec/_self_hosted_toolchain.md` and `docs/spec/_zig_independence_roadmap.md`.

## Benchmark expansion plan

The current native language comparison contains Heaven, C, C++, Rust, Zig, Go,
Java and Node.js. The following requested candidates are **not yet measured**:
Pony, Carp, Haskell, Idris 2, Lys, Prolog/SWI-Prolog, Erlang/OTP, Elixir and
Gleam. They must be added as separate implementations only where equivalent
semantics and a reproducible toolchain can be established; missing workloads
must be marked unsupported, never silently omitted from the report.

Heaven backends must be benchmarked independently rather than represented by a
single "Heaven" row:

| Heaven execution path | Current status | Benchmark gate |
|---|---|---|
| AST interpreter | Operational | Shared semantic suite; startup and steady-state |
| MIR interpreter | Operational | Same workload inputs and output validation |
| QBE native | Operational | Native compiler/runtime split; executable and toolchain provenance |
| WASM/WASI | Partial coverage; WASI E2E is separate from emitter tests | Wasmtime/WASI profile, module size, startup, wall/CPU/RSS |
| JavaScript | Legacy Expr generator only; not a complete MIR backend | Do not label a full Heaven JS backend until MIR coverage and semantic parity exist |
| Heaven VM / HBC | Architecture proposal, not implemented | No benchmark row until a runnable verified implementation exists |
| JVM / BEAM | No Heaven backend | Compare JVM/BEAM runtimes as language baselines, not as Heaven targets |

The first backend campaign should use the same validated workload corpus and
record compilation time separately from execution. Report unsupported cases,
runtime versions, host/kernel/CPU, warmups, sample count, output checksums,
wall/CPU time and peak RSS. Record energy only when a trustworthy per-process
or attributable host measurement is available. Do not mix AST/MIR interpreter
numbers with optimized native results in a single ranking.

The next benchmark gate is a paired 101-sample A/B on the same host after a
production optimization has passed correctness tests. The 501-sample campaign
is reserved for a measured improvement that survives that gate. PR #912
(constant folding) and PR #978 (sparse SCC discovery) are candidates, not
performance wins until their exact-head checks and before/after measurements
succeed. PR #1136/#1138 improve evidence capture/validation, not execution speed.

## Active implementation slices (2027-01-02)

| Slice | Heaven implementation | Zig/bootstrap still responsible for | Acceptance state |
|---|---|---|---|
| STATUS generator | PR #1145: `tools/status_gen.hvn` and `tools/status_gen_lib.hvn` | Python generator remains the parity oracle and CI gate | New exact-head CI `53213546024` is in progress; Developer tooling passed. Four parser/accessor isolation tests were added in commit `1b50fd2`; no result yet for the failing validation cases and parity is not established |
| LSP framing policy | PR #1146: `lib/lsp/frame.hvn`, with strict framing tests | Zig still owns stdin transport, partial reads, writes, parser startup and the live LSP loop | Exact-head CI `53212684015` failed 5 tests involving optional headers (`Content-Type`, `Content-Length-Extra`, body extraction and offset parsing). Root cause identified: the CRLF ending the final optional field is also the first CRLF of the terminating CRLFCRLF separator, but the validator rejected `line_end == sep`. Commit `541298b2` accepts and validates that final field once; documentation records the boundary invariant in `c34a2334`. Fresh exact-head CI for `c34a2334` was not yet returned at inventory refresh, so the correction is not validated and no protocol migration claim is made |
| Math power preprocessing | PR #1147: `core/preprocess_power.hvn` | Zig implementation remains authoritative | CI failed: 8/9 tests; output parity not established |
| Parenthesis checker | PR #1148: `tools/check-parens.hvn` | Python oracle and multi-file CLI remain active | Commit `55b6b79e` fixes a follow-up syntax issue after the `ScanState` arity refactor. Developer tooling run `53213409879` passed; exact-head full CI `53213409880` is in progress with `vfs-manifest` and `static-contracts` passed. Scanner fixtures, differential parity and multi-file CLI remain unvalidated |
| Self-hosted parser failure handling | PR #1149: `parse_file_checked` in `lib/heaven_parse.hvn`; `heaven_eval.run` now uses typed `RunOk` / `RunErr` | Legacy `parse_file` remains for compatibility and other direct callers must migrate | CI differential fails on malformed trailing token: interpreter diverges from QBE/WASM |
| Backend registry | PR #1150: `lib/backend/registry.hvn` and host-admission contract | Existing Zig emitters remain authoritative; registry is not a lowering implementation | Exact-head run `53213336473` was cancelled during `build-and-test`; `static-contracts` and `vfs-manifest` passed. Backend migration is not established |\n| Repository inventory | PR #1144: this migration ledger | Existing Python/Zig tools remain active | Documentation only, not implementation parity |

The LSP slice is deliberately not labelled as a complete migration. The Heaven parser validates an already available buffer; the next gates are a Heaven-owned bounded stream buffer, typed transport/protocol outcomes, multi-frame dispatch, and differential tests against the native reader. No Zig source is removed until those gates pass.

The migration order remains incremental: port policy and deterministic semantics first, isolate host effects behind explicit capabilities, then switch the production entry point after differential parity. A source file written in Heaven is not sufficient evidence that the production execution path uses it.

## CI evidence snapshot — 2027-01-02

This snapshot records the exact pull-request heads inspected during the migration review. A green static-contract or VFS job is not equivalent to a passing compiler/test job.

| PR | Exact head | CI run | Current evidence | Decision |
|---|---|---:|---|---|
| #1144 migration inventory | 03ca92862f04ce4e77503e1f6da2b9cacd300360 | 53213889429 | vfs-manifest and static-contracts passed; build-and-test was still running at inspection | Pending |
| #1145 STATUS generator | 1b50fd215e21ac538cba823225ab13076ad7c8df | 53213546024 | vfs-manifest and static-contracts passed; build-and-test was still running at inspection | Pending |
| #1146 LSP framing | c34a23346fc37f054251f02c2f1f690b23185db3 | 53213871774 | vfs-manifest and static-contracts passed; build-and-test was still running at inspection | Pending |
| #1148 parenthesis checker | 55b6b79ef6005dee5c8c1f8a92378541c9d3ae16 | 53213409880 | Static/VFS passed, but build-and-test failed in the Heaven-native checker smoke step. The log shows InvalidSyntax followed by ExecutionFailed; expected diagnostics were not produced. | Not accepted |
| #1149 fail-closed parser | dd26eafaac97b0eb5211aec84693b7ba7668016a | 53210362005 | Static/VFS passed, but the interpreter/QBE/WASM differential test failed: malformed source after a valid prefix produced a non-sentinel interpreter result while QBE and WASM returned -1. | Not accepted |
| #1150 backend registry | 86f9ba4c5424eb2fe1142aff05d65401418dc1de | 53213336473 | vfs-manifest and static-contracts passed; build-and-test was still running at inspection | Pending |

The #1148 failure is not evidence that the Python oracle is wrong or that the Heaven checker is equivalent. The Heaven CLI smoke test must first load and execute the .hvn source successfully. The #1149 mismatch must be fixed at the interpreter/parser semantic boundary; weakening the differential assertion would hide a real disagreement.

These are time-of-inspection states, not final outcomes. Re-fetch the run associated with each exact head before changing an acceptance label. No PR listed as pending or not accepted should be merged on the basis of this snapshot.

### Follow-up after the snapshot

- #1148 advanced to `80433c9b6fdfef51173051b747880a2807ce99e4`. The scanner state now nests the three Boolean flags in a `ScanFlags` constructor, keeping the outer `ScanState` constructor to five fields. This is a bounded syntax/representation simplification in response to the failed Heaven-native smoke test; it is **not yet validated**. No workflow run was returned for this exact head at the time of this follow-up.
- #1144 advanced to `1aabacf09dd618486721b7a631cdbf057698379c` to record the exact-head CI evidence above. Its CI run `53214041018` was in progress at inspection.
- The earlier #1148 and #1149 failures remain the last completed test evidence for their respective earlier heads. Do not transfer those conclusions to a later head, and do not mark the later heads green without their own completed runs.

## Backend migration reconnaissance — 2027-01-02

Source inspection on the default branch confirms the first substantial compiler-backend migration boundary:

| Source | Observed size | Public entry point | Current contract |
|---|---:|---|---|
| `src/backend/mir_qbe.zig` | 985 lines | `emitQbe(allocator, root)` and `emitQbeLoop(allocator, root, loop_count)` | Reads `MirFunction`, emits QBE IL, rejects unresolved user calls and unsupported externs. |
| `src/backend/mir_wat.zig` | 570 lines | `emitWat(allocator, root)` and `emitWatLoop(allocator, root, loop_count)` | Reads `MirFunction`, lays out string data, emits WAT including control flow, calls, globals and phi stores. |

These are not equivalent to the expression-only C/JavaScript exporters. They are the two production MIR emitters and are therefore the correct first targets for a real Heaven migration.

### Porting sequence

1. Define a Heaven-visible, immutable MIR read interface covering function definitions, blocks, instructions, terminators, register IDs, string pool and symbol resolution. Avoid exposing Zig container layouts as the permanent contract.
2. Port a small deterministic QBE vertical slice: constants, integer arithmetic, register naming and a single return block. Keep the existing Zig emitter as the differential oracle.
3. Add branch/phi lowering, calls, globals, strings, and explicit rejection paths in separate slices. Do not silently map unsupported MIR instructions to defaults.
4. Route one existing production compilation command through the Heaven emitter behind an explicit feature gate. Compare generated QBE and execution results against Zig before making it the default.
5. Repeat for WAT, then remove Zig emitter dependencies only after the Heaven implementation covers the production matrix and differential gates.

### Allocation and performance constraints

The inspected emitters return allocated byte buffers and construct temporary maps/tables for unresolved calls, function references, globals, tail-call pairs and string layout. These are candidate measurement points, not proof of waste. Before redesigning them, instrument allocation count/bytes, peak live bytes, output size and elapsed time on the same MIR corpus. Compare at least: current Zig emitter, Heaven emitter, and a bounded-writer/arena variant where semantics permit. Keep instrumentation outside timed regions.

Do not port Zig's collection APIs mechanically. The Heaven implementation should first establish whether the MIR can be traversed without materializing duplicate function tables or temporary collections, and whether output can be emitted into a caller-owned bounded sink. Any sink must report capacity exhaustion explicitly and must not truncate an artifact.

### Current evidence update

- #1148 head `93cba618749730c6e78874a7501a221291eff7f4`: the Developer tooling workflow completed successfully. Its `tooling-tests` job ran 46 tests, all passing, including eight Python scanner oracle tests and file-size enforcement. The separate CI workflow for this exact head was queued at the time of inspection. Therefore the Python tooling tests are **tested**, while the Heaven-native checker and full CI remain **pending**.
- #1145 STATUS CI `53213546024`, #1146 LSP CI `53213871774`, and #1150 backend-registry CI `53213336473` remained in progress at the time of inspection. Their static-contract and VFS jobs had passed; build-and-test had not completed.
- #1149 exact head `dd26eafaac97b0eb5211aec84693b7ba7668016a` remains failed on the interpreter/QBE/WASM differential mismatch described above.

All workflow states above are snapshots. Re-fetch exact-head runs before changing acceptance labels.


## Actualisation de suivi — 2027-01-02

Cette actualisation remplace les états précédents uniquement pour les HEADs
explicitement indiqués ci-dessous. Elle ne transforme pas un job en cours en
validation réussie.

| PR | HEAD inspecté | Dernier état vérifié | Décision |
|---|---|---|---|
| #1144 inventaire | `b74730ce62b677387df6d960bdabb1e668b8192e` | CI `53214315462` en cours | En attente |
| #1145 STATUS | `1b50fd215e21ac538cba823225ab13076ad7c8df` | `tooling-tests` vert ; CI complète `53213546024` en cours | Pas de parité complète démontrée |
| #1146 LSP framing | `c34a23346fc37f054251f02c2f1f690b23185db3` | CI `53213871774` en cours | Correctif non encore validé |
| #1147 math preprocessing | `1e73aa4d357bd00a33e155cd71d77eb1b27e6e25` | CI précédente en échec, 8/9 tests | Bloqué |
| #1148 parenthesis checker | `93cba618749730c6e78874a7501a221291eff7f4` | `tooling-tests` vert ; CI complète `53214233443` en cours | Syntaxe du scanner corrigée, validation native en attente |
| #1149 fail-closed parser | `dd26eafaac97b0eb5211aec84693b7ba7668016a` | Différentiel AST/interpréteur/QBE/WASM en échec | Bloqué |
| #1153 profil benchmark MIR | `0ea8b88650a6da7ec6e0bfdf762e4e2a8456eaec` | PR draft dépendant de #912 ; aucun workflow déclenché sur cette branche de base | Pas de résultat de test ni de benchmark |

### Correctifs et garde-fous récents

- #1148 : le scanner Heaven a reçu une correction de fermeture d'expression
  dans le chemin de lecture de fichier. Un contrôle lexical des parenthèses
  sur le fichier complet donne maintenant un solde nul ; seul le CI Heaven
  natif peut confirmer que le parseur et le runtime acceptent effectivement
  le programme.
- #1153 : le profil OFF retire explicitement
  `HEAVEN_MIR_CONST_FOLD` de l'environnement de compilation, même si le shell
  appelant l'avait exportée. Cela évite de comparer deux campagnes qui auraient
  toutes deux activé l'optimisation par accident. Le profil ON est limité au
  processus de compilation Heaven ; les autres langages et le binaire mesuré
  ne reçoivent pas cette variable.
- #1153 : le contrat d'environnement a des tests unitaires dédiés et une étape
  CI explicite. La PR est volontairement draft et dépend de #912, car sans le
  compilateur qui lit ce flag le profil ON serait un no-op trompeur.
- #912 : malgré son ancien CI vert, la PR reste draft et ne doit pas être
  fusionnée. Sa base doit être resynchronisée avec `main`, les statistiques
  `folded_instructions` sont encore ignorées à l'intégration, et les
  différences de sémantique des shifts doivent être résolues dans toute la
  chaîne interpréteur/certificat/QBE/WASM. Les tests de bord et différentiels
  exigés restent à fournir. Aucun gain de performance n'est établi.

La prochaine campagne 101 échantillons reste bloquée jusqu'à ce qu'une
optimisation soit intégrée, validée sur son HEAD exact, et qu'un protocole
avant/après reproductible soit prêt. La campagne 501 échantillons reste
réservée à une amélioration confirmée par le premier A/B.


### Résultats CI postérieurs — 2027-01-02

| PR | HEAD | Résultat actualisé |
|---|---|---|
| #1144 | `0e20febad69d7e9b38451972068de4ca1177cd29` | Documentation seule ; aucun workflow associé à ce commit n'a été retourné. |
| #1145 | `1b50fd215e21ac538cba823225ab13076ad7c8df` | CI complète `53213546024` terminée en échec : 8/11 tests du générateur passent ; 3 échouent autour de `status_valid_document` (document valide, tableau vide et JSON malformé). Les jobs static-contracts et vfs-manifest sont verts. |
| #1146 | `c34a23346fc37f054251f02c2f1f690b23185db3` | CI `53213871774` toujours en cours lors de la dernière lecture. |
| #1148 | `93cba618749730c6e78874a7501a221291eff7f4` | Le job tooling est vert ; CI complète `53214233443` toujours en cours. La correction syntaxique a donc un contrôle lexical local, mais pas encore de validation par le compilateur Heaven. |
| #1153 | `0ea8b88650a6da7ec6e0bfdf762e4e2a8456eaec` | PR draft sans workflow retourné, car elle dépend de la branche #912. Aucun test de cette PR n'est revendiqué. |

Analyse #1145 : les deux tests de cardinalité échouent en sens inverse de l'attendu
et le cas JSON malformé déclenche `InvalidSyntax`. Ne pas inverser les assertions
pour faire passer la CI. Il faut déterminer si le défaut vient de la forme
`JRes/JOk/JErr`, du contrat de retour du parseur ou de l'accès aux valeurs,
puis ajouter des tests ciblés sur le résultat parseur et le curseur de fin.
Le parseur doit retourner une erreur typée sur un document malformé ; le
générateur ne doit ni paniquer ni accepter un document vide.

Aucun de ces états ne justifie une fusion. La migration STATUS, LSP et checker
reste en cours jusqu'à validation complète sur le HEAD exact et comparaison
avec les sorties de référence.


## Verification refresh — 2027-01-02 23:xx UTC

This section supersedes earlier CI snapshots in the active-slice table above. Statuses are for the exact PR head SHAs shown here; they are not claims about later pushes.

| PR | Exact head | Latest evidence at refresh | Interpretation |
|---|---|---|---|
| #1144 inventory | `e15cc5b65b4428bc98236de0425844cc59422499` | `build-and-test` still running; `static-contracts` and `vfs-manifest` passed | Documentation PR remains unmerged; wait for full CI. |
| #1145 STATUS generator | `1b50fd215e21ac538cba823225ab13076ad7c8df` | Main CI run `53213546024` failed; three validation tests fail | Do not call the migration complete. JSON parser/result handling and malformed-input behavior need correction. |
| #1146 LSP framing | `c34a23346fc37f054251f02c2f1f690b23185db3` | Run `53213871774` failed at `python3 scripts/docgen.py --check` because generated `README.md` facts are stale (`test_files=1863/1863`, `test_regression=97/97`, `tests_zig=1099`). LSP framing tests shown in the same job passed (34/34); this run does not demonstrate a framing regression. Regenerate the README from canonical sources and rerun the gate. |
| #1147 math power preprocessing | `1e73aa4d357bd00a33e155cd71d77eb1b27e6e25` | Run `53209394924` failed | Not equivalent to the Zig reference; keep draft. |
| #1148 parenthesis checker | `2bcbce997e7d1ea4da78f4852811a798c6fa83e4` | Tooling run `53215165951` passed; full run `53215165953` still running at refresh | The checker source delimiter was corrected in this head. Do not merge until the complete build/test run passes. It still accepts only one path because no supported argv-count primitive has been established. |
| #1149 fail-closed parser | `dd26eafaac97b0eb5211aec84693b7ba7668016a` | Run `53210362005` failed | Interpreter/QBE/WASM error behavior still diverges. |
| #1153 MIR benchmark profile | `0ea8b88650a6da7ec6e0bfdf762e4e2a8456eaec` | No workflow run associated with this head | Draft harness only; no A/B result or optimization gain. Depends on #912. |
| #912 MIR constant folding | `b603c36ed494478f92e19e28c0c4eab10e48ceb1` | Workflow run `52784968919` passed | Passing CI is not sufficient for activation: semantic boundary tests, shift semantics, integrated folded counters and paired performance evidence remain required. |

## Documentation and book freshness audit — 2027-01-02

A repository snapshot audit found that the editorial metadata is not fully synchronized with the current work:

- `docs/STATUS.md` still says its last update was 2026-12-31 and is generated from `docs/status.json`; update the source/generator, not the generated file by hand.
- The v2 book source `docs/book/src-v2/SUMMARY.md` still labels its editorial state 2026-12-31 and reports 36 chapters. Confirm the current chapter inventory and build before changing the count.
- `docs/spec/_backend_strategy.md` and `docs/spec/_targets_status.md` explicitly contain historical snapshots and caveats; do not present their older target tables as current backend support.
- The book build/link history does not prove that every technical claim, SVG or code sample is semantically correct. Preserve the audit caveats in `docs/STATUS.md` and track a separate chapter-by-chapter verification pass.

The next documentation gate is to regenerate STATUS from its canonical input, run the v1 and v2 mdBook builds, validate internal/external links and code snippets where executable, and update the v2 changelog only for changes that passed those checks. No successful mdBook build or full editorial audit is claimed by this inventory update.


### Follow-up log inspection

The failed #1146 job log was inspected after the table above was written. Its LSP-specific suite reported **34/34 passing**. The build job later failed at the repository-wide documentation freshness gate: `scripts/docgen.py --check` reported stale generated values in `README.md`. This is a documentation synchronization failure, not evidence that the framing tests failed. Keep the PR unmerged until the generated README is refreshed and the full exact-head CI is green.

The #1148 full CI run `53215165953` was still running at this follow-up; its `static-contracts` and `vfs-manifest` jobs had passed, and the separate `tooling-tests` run `53215165951` passed. The one-path CLI limitation remains documented above.


### Documentation-gate repair on #1146 — 2027-01-02

After identifying the failing `docgen.py --check` gate, refreshed the generated README markers on the LSP branch in commit `317b1abe26484093cdb7db61b2f5cb338ac29832`: Heaven test total 1937 → 1960 and test-file count 1840/1840 → 1863/1863, matching the CI extraction log. The new head had not yet produced a workflow run at the time of this note. This is a generated-documentation repair; it does not add LSP protocol coverage. Re-run the exact-head CI before considering #1146 validated.


## Backend C et suivi des tranches — 2027-01-02

### Backend C : état réel

- PR #1155 définit le contrat MIR→C11 : entrée MIR validée, variables locales
  pour les registres, blocs/terminateurs explicites, affectations de φ-nœuds
  sur les arêtes, validation exhaustive avant émission, rejet des opérations
  non supportées et validation différentielle.
- PR #1156 corrige le comportement de `compile-c` : l'ancien chemin écrivait
  du QBE IL dans le fichier demandé comme C. Le nouveau chemin refuse
  explicitement l'émission tant que MIR→C n'existe pas. Un premier défaut de
  compilation Zig (discard redondant de `mf`, déjà utilisé par defer) a été
  corrigé dans le commit `885bbf259310018d91bcef8cea1d9a4d7adcaaac`.
- Ces deux PR ne constituent pas encore un backend C. L'émetteur et ses tests
  d'intégration restent à implémenter. Le contrat impose notamment des
  identifiants générés, une sortie bornée et aucun appel au shell avec des
  arguments interpolés.

### Registre des backends

La PR #1150 a introduit un registre Heaven-native. Son premier CI a révélé
des échecs de tests sur l'admission des profils et sur des assertions
combinées. Les fonctions d'admission ont été réécrites sous forme curryfiée
et les assertions combinées séparées dans les commits
`edadfab6edf5a09a78827ffca0b50a6d538b051c` et
`3ba42b91a4f797dade5f05d2564dbf9fc8c3824a`. Le nouveau HEAD doit encore
passer le CI exact ; aucune correction n'est considérée validée avant ce
résultat.

### Performance et frugalité

Le dernier baseline comparatif conservé pour trois charges reste défavorable
à Heaven face à Zig : sum_squares_3m (3,680823 ms contre 1,533353 ms),
memory_touch_1m (6,307475 ms contre 5,024602 ms), fib_recursive_30
(5,790506 ms contre 3,116973 ms). Ces chiffres sont des observations de la
campagne existante, pas des mesures de ce HEAD. Les allocations, copies et
énergie n'étaient pas mesurées. Aucun gain ultérieur n'est revendiqué ici.

La prochaine tranche de mesure doit isoler le coût de compilation, lowering
MIR, émission, exécution et instrumentation ; rapporter allocations, octets
alloués, mémoire maximale, copies, taille d'artefact et énergie uniquement
si la mesure est disponible. Les profils ON/OFF doivent être appariés et
reproductibles, avec l'environnement d'optimisation contrôlé.

### État CI des nouvelles tranches

| PR | HEAD inspecté | État observé au 2027-01-02 | Conclusion |
|---|---|---|---|
| #1150 registre backend | `3ba42b91a4f797dade5f05d2564dbf9fc8c3824a` | Correctifs poussés ; aucun run exact-head retourné au moment de l'actualisation | Validation en attente |
| #1155 contrat MIR→C | `4921a6f47ea205fe9604d104b07431db4d2380b9` | Build-and-test en cours lors de la dernière lecture | Contrat documentaire seulement |
| #1156 compile-c fail-closed | `885bbf259310018d91bcef8cea1d9a4d7adcaaac` | Nouveau run CI en cours lors de la dernière lecture | Correctif non encore validé |



## Suivi complémentaire — 2027-01-02 (commit de test compile-c)

- PR #1156 a reçu le commit `c3514f59a337aca3795f61f6832239d065dd6d6b`.
- Le test `compile-c preserves an existing output when MIR-to-C is unavailable` vérifie que l'échec explicite `CBackendNotImplemented` ne tronque ni ne remplace un fichier de sortie préexistant.
- Cette régression couvre la préservation du fichier existant ; elle ne démontre pas à elle seule l'absence de création d'un nouveau fichier lorsque le chemin n'existe pas.
- Au moment de cette mise à jour, le run CI exact `53215970714` est en cours : `vfs-manifest` et `static-contracts` sont réussis, `build-and-test` est encore en cours. Aucun résultat final n'est revendiqué.
- Le backend MIR→C reste non implémenté. Le contrat de `docs/spec/_mir_c_backend.md` est une spécification, pas un émetteur opérationnel.
- Les PR #1150, #1155, #1144 et #1146 ont également un job `build-and-test` en cours au moment de ce relevé ; leurs validations ne sont donc pas encore considérées comme acquises.


## Vérification des têtes et des échecs — 2027-01-02 23:27 UTC

Cette section actualise les observations précédentes à partir des têtes PR
relues et de leurs workflows. Les statuts sont attachés aux SHA exacts.

| PR | HEAD exact | Workflow / preuve | Conclusion |
|---|---|---|---|
| #1144 inventaire | `f536fdd4694cd66042bc9c4a2ddbe15912b6f466` | CI `53216184468` en cours ; aucun résultat final | En attente |
| #1145 STATUS | `1b50fd215e21ac538cba823225ab13076ad7c8df` | CI `53213546024` terminée en échec ; jobs static-contracts et vfs-manifest réussis | 8/11 tests du module STATUS réussissent ; trois échouent |
| #1146 LSP | `317b1abe26484093cdb7db61b2f5cb338ac29832` | CI `53215679886` en cours | Correctif docgen précédent intégré, nouvelle validation en attente |
| #1148 parenthesis checker | `2bcbce997e7d1ea4da78f4852811a798c6fa83e4` | Developer tooling `53215165951` réussi ; CI `53215165953` échouée au smoke test Heaven natif | Non accepté |
| #1149 parser fail-closed | `dd26eafaac97b0eb5211aec84693b7ba7668016a` | CI `53210362005` échouée sur le différentiel | Non accepté |
| #1150 registre backend | `3ba42b91a4f797dade5f05d2564dbf9fc8c3824a` | CI `53215689970` en cours | En attente |
| #1155 contrat MIR→C | `4921a6f47ea205fe9604d104b07431db4d2380b9` | CI `53214867502` en cours | Spécification seulement, aucun émetteur C |
| #1156 compile-c fail-closed | `84022195acb67f8f1763cf4c1b37720c3f9db20d` | CI `53216191517` en cours | Tests de non-écriture ajoutés, validation en attente |

### Analyse des échecs confirmés

**#1145 — STATUS.** Le journal montre précisément :
- le document valide avec une section non vide est rejeté ;
- le document valide avec une liste vide est accepté ;
- le JSON malformé déclenche `InvalidSyntax` au lieu d'un résultat d'erreur exploitable.

Les tests ne doivent pas être inversés. Le correctif doit isoler le contrat de `json_parse`, la forme de `JRes`, l'accès au tableau et le comportement sur une entrée malformée. Le générateur doit convertir l'erreur de parsing en rejet contrôlé, sans panique ni acceptation par défaut.

**#1148 — scanner de parenthèses.** Les tests de l'outillage Python réussissent, mais la CI principale échoue au smoke test Heaven. Le journal indique que le lancement de `tools/check-parens.hvn` produit `InvalidSyntax`, puis `ExecutionFailed`, avant que les assertions de diagnostic puissent être vérifiées. Cela ne prouve pas une erreur dans l'algorithme de scan : le programme Heaven ne franchit pas encore correctement l'analyse/exécution. La priorité est de réduire le fichier à un cas minimal accepté par le compilateur, puis de réintroduire les fonctions une à une. Ne pas modifier les diagnostics attendus pour masquer cette erreur.

**#1149 — parser fail-closed.** Le différentiel complet rapporte toujours un cas isolé : sur une source contenant un token fermant supplémentaire, QBE et WASM renvoient `-1`, tandis que l'interpréteur renvoie le texte de l'expression de test au lieu d'une valeur. Les autres cas du corpus affiché passent. Le résultat suggère un défaut de chemin d'évaluation/extraction dans le harnais ou dans l'interpréteur ; il ne suffit pas à incriminer `parse_file_checked` seul. Conserver le test différentiel et instrumenter séparément le résultat de parsing, l'évaluation de l'expression externe et la sérialisation du résultat.

### Décisions de migration

1. Ne fusionner aucune des PR ci-dessus tant que son HEAD exact n'a pas passé les contrôles requis.
2. Corriger les deux défauts d'intégration Heaven (#1145, #1148) avant d'étendre leur périmètre fonctionnel.
3. Ne pas déclarer le parser fail-closed terminé tant que le différentiel #1149 n'est pas résolu.
4. Continuer l'implémentation MIR→C uniquement avec un validateur exhaustif et une émission atomique/bornée ; le fail-closed de #1156 reste le comportement correct tant que l'émetteur manque.
5. Pour le portage des émetteurs QBE/WAT, la prochaine étape technique reste l'interface MIR immuable et un vertical slice Heaven réellement branché sur une commande de compilation. Un fichier Heaven non appelé par le chemin de production ne compte pas comme remplacement de Zig.

Les mesures de performance précédentes restent le seul baseline chiffré cité ici.
Aucun gain de vitesse, d'allocations, de mémoire ou d'énergie n'est revendiqué
par ces corrections de tests et de documentation.


## Vérification complémentaire — contrats backend et sécurité compile-c

### PR #1155 — contrat MIR→C

Le HEAD `4921a6f47ea205fe9604d104b07431db4d2380b9` a passé le workflow CI
`53214867502` : les trois jobs `build-and-test`, `vfs-manifest` et
`static-contracts` sont terminés avec succès. Le job principal a notamment
exécuté les tests unitaires, le différentiel interpréteur/QBE/Wasmtime, le
fuzz smoke à 50 graines, les tests Hab, les contrôles de preuve et de trust
base, le contrôle de fraîcheur documentaire et les tests navigateur Studio.

Cette validation confirme que le contrat documentaire et son intégration
n'introduisent pas de régression détectée par cette CI. Elle ne constitue
toujours pas une implémentation du backend MIR→C : aucun code émetteur C
n'est livré par cette PR.

### PR #1156 — refus sûr du backend C absent

Le HEAD `84022195acb67f8f1763cf4c1b37720c3f9db20d` a un workflow
`53216191517` dont les jobs `static-contracts` et `vfs-manifest` sont
réussis. Au dernier relevé, `build-and-test` était encore en cours, à
l'étape de préparation/build native et WASM. Le résultat final n'est pas
connu et ne doit pas être anticipé.

Les tests ajoutés couvrent la préservation d'un fichier existant et le refus
de créer une sortie lorsque MIR→C n'est pas disponible. Le comportement
fail-closed reste requis jusqu'à l'implémentation réelle et validée du backend.

### Conséquence pour la suite homogène

Les contrôles CI de #1155 montrent que le socle courant exécute déjà des
vérifications transversales de Heaven, Hab et Studio. Ils ne démontrent pas
encore que River, Hab et Studio reposent sur une implémentation intégralement
auto-hébergée. Les frontières de responsabilité restent :

- Heaven : sémantique du langage, compilation, outils natifs, politiques de
  capacités et contrats d'exécution ;
- River : cycle de vie des tâches/acteurs, scheduling, supervision,
  annulation, backpressure et transport ;
- Hab : composition d'applications Web, rendu, réactivité et frontières
  de sécurité Web ;
- Studio : application Hab qui compose édition, build, tests, diagnostics,
  preuves, débogage et observabilité.

Les API communes doivent transporter des identités, versions, événements,
résultats typés, capacités et budgets explicites. Elles ne doivent pas
introduire un second runtime, une seconde autorité de ressources ou des
formats concurrents. Cette frontière est une règle d'architecture cible,
pas une déclaration d'implémentation complète.

Aucune performance n'est revendiquée à partir de la réussite CI : les
benchmarks de smoke ne remplacent pas une campagne A/B dédiée et ne
fournissent pas de comparaison avant/après pour les changements de #1155.



## Revue de suivi — 2027-01-02 (23:30 UTC)

Cette section remplace les états précédents uniquement pour les HEAD et
workflows explicitement vérifiés ci-dessous.

| PR | HEAD exact | Workflow / observation | État |
|---|---|---|---|
| #1144 inventaire | `5e97438f580c740698c45c41f8ec729140a64aa7` | CI `53216551474` en cours | En attente |
| #1145 STATUS | `1b50fd215e21ac538cba823225ab13076ad7c8df` | CI `53213546024` échouée ; 8/11 tests du module | Non accepté |
| #1146 LSP framing | `317b1abe26484093cdb7db61b2f5cb338ac29832` | CI `53215679886` en cours ; les 34 tests LSP dédiés du job inspecté passent | Validation globale en attente |
| #1147 preprocessing puissance | `1e73aa4d357bd00a33e155cd71d77eb1b27e6e25` | CI `53209394924` échouée ; 1/9 tests passe | Non accepté |
| #1148 parenthesis checker | `2bcbce997e7d1ea4da78f4852811a798c6fa83e4` | CI `53215165953` échouée ; smoke test Heaven termine sur `InvalidSyntax` avant les fixtures | Non accepté |
| #1149 fail-closed parser | `dd26eafaac97b0eb5211aec84693b7ba7668016a` | CI `53210362005` échouée sur le différentiel interpréteur/QBE/WASM | Non accepté |
| #1153 profil A/B constant folding | `0ea8b88650a6da7ec6e0bfdf762e4e2a8456eaec` | Aucun workflow associé à ce HEAD | Brouillon, aucun résultat A/B |
| #912 constant folding MIR | `b603c36ed494478f92e19e28c0c4eab10e48ceb1` | Ancien workflow `52784968919` vert | Toujours draft ; preuves sémantiques et A/B manquantes |

### Diagnostic des échecs confirmés

- **#1148** : le journal confirme que `heaven --run-tests tests` échoue
  avec `InvalidSyntax` au lancement du programme Heaven. Les fixtures du
  scanner ne sont pas atteintes. Le diagnostic précédent qui attribuait
  probablement le problème aux formes `if` était une hypothèse, pas une
  cause démontrée. La réduction syntaxique par bissection doit identifier la
  première construction rejetée avant de modifier l'algorithme.
- **#1145** : les trois défauts restent distincts : un document valide avec
  une section non vide est rejeté, une liste de sections vide est acceptée,
  et un JSON malformé lève `InvalidSyntax`. Le contrat du parseur JSON et
  la gestion d'erreur doivent être corrigés ; aucune assertion ne doit être
  inversée pour obtenir artificiellement le vert.
- **#1147** : les cas sans exposant et déjà en notation préfixe échouent
  également. Le problème porte donc sur le contrat de conservation et de
  reconstruction de l'expression, pas seulement sur la reconnaissance de
  `^`. Le portage n'est pas équivalent à la référence Zig.
- **#1149** : le cas de parenthèse fermante surnuméraire donne une valeur
  interprétée différente de QBE/WASM. Conserver le test différentiel et
  localiser si l'écart vient du parseur, du résultat évalué ou de son
  extraction ; ne pas assouplir le test.

Quatre commentaires techniques ont été publiés dans les PR #1145, #1147,
#1148 et #1149 pour consigner ces observations et les critères de correction.

### Benchmarks : décision de campagne

La campagne comparative #152 (101 échantillons) reste la référence
reproductible actuellement connue : Heaven, C, C++, Rust, Zig, Go, Java et
Node.js sont les huit implémentations mesurées. Les résultats disponibles
restent défavorables à Heaven face aux meilleurs natifs sur les trois
charges publiées. Pony, Carp, Haskell, Idris 2, Lys, Prolog/SWI-Prolog,
Erlang/OTP, Elixir et Gleam sont des candidats non encore mesurés.

Aucun commit des tranches listées ici n'est une optimisation runtime mesurée.
La campagne A/B 101 échantillons ne doit démarrer qu'après une optimisation
intégrée, validée sur son HEAD exact, avec un profil OFF/ON contrôlé et des
résultats de correction identiques. La campagne 501 échantillons reste
conditionnée au succès de ce premier A/B. Ne pas présenter les compteurs
d'allocations du compilateur CLI comme des allocations du programme QBE
exécuté ; ne pas présenter une mesure d'énergie indisponible comme zéro.

### Conséquence

Aucune PR de migration ci-dessus n'est prête à être fusionnée sur la seule
base des jobs statiques. Les migrations restent incrémentales et les
implémentations Zig/Python de référence restent actives jusqu'à parité
différentielle, validation de sécurité et CI complète verte sur le HEAD exact.
