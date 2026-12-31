# Zig independence and Heaven self-hosting

**Status:** long-term architectural target, not an implemented capability.

## 1. Decision

Zig is Heaven's current implementation and bootstrap language. It is not part of Heaven's language definition, Core semantics, IR contracts, proof kernel, or long-term ABI.

Two goals must remain distinct:

1. **Self-hosting:** a Heaven compiler can compile its own source.
2. **Zig independence:** the supported compiler, build, test, and runtime path works without a Zig compiler, Zig standard library, Zig runtime, or Zig build system.

A self-hosted compiler that emits Zig source and then invokes Zig is still Zig-dependent. The migration is incremental: the existing Zig implementation remains the bootstrap/reference until replacements pass explicit compatibility and differential checks.

## 2. Definition of Zig independence

A release may claim Zig independence only for a declared host/target matrix and only when:

- The compiler frontend, elaborator, Core construction, type checking, optimization, and driver are implemented in Heaven or in documented low-level target components.
- The compiler compiles its own sources without invoking Zig.
- Build and test orchestration does not require build.zig, zig build, or Zig package resolution.
- Shipped executables and runtimes do not link the Zig standard library or depend on Zig-generated artifacts.
- Native and WebAssembly artifacts are generated through documented non-Zig paths.
- A clean bootstrap procedure is reproducible from published artifacts and source.
- CI proves these properties in an environment where Zig is not installed.

This does not mean independence from every external tool. QBE, a linker, assembler, libc, SDK, or WASI toolchain may remain dependencies. They must be named and versioned rather than hidden behind the claim.

## 3. Compiler pipeline and boundaries

The normative pipeline should be expressed through language-neutral contracts:

Surface → AST → HIR → Core → MIR → Backend

- AST/HIR own syntax and desugaring.
- Core owns canonical semantic structure.
- MIR owns explicit control flow, data layout, effects, and resource metadata.
- Backends implement target-specific code generation.

The contracts and serialized fixtures matter more than preserving current Zig module boundaries. Zig modules are implementation details, not specifications.

The proof kernel is a separate trust boundary. Reimplementing it in Heaven must preserve its judgments and rejection behavior. A self-hosted compiler does not by itself establish kernel soundness.

## 4. Staged migration

### Z0 — Inventory and freeze boundaries

- Inventory Zig dependencies across compiler phases, runtime, CLI, build scripts, code generation, platform abstraction, tests, generators, and developer tools.
- Classify each component as semantic, build infrastructure, target-specific low-level code, or temporary bootstrap.
- Define stable Core/MIR serialization and golden fixtures.
- Record every Zig invocation in CI and scripts.
- Establish baselines for diagnostics, output equivalence, performance, and test coverage.

**Exit:** a dependency map and explicit contracts exist.

### Z1 — Heaven-owned compiler pipeline

- Complete the Heaven parser path and compare it with the Zig parser on the supported corpus.
- Implement Core reconstruction and validation in Heaven.
- Implement MIR construction and verification in Heaven.
- Implement compiler driver, diagnostics, module loading, and deterministic build graph in Heaven.
- Keep Zig as a reference/bootstrap while running differential tests.

**Exit:** Heaven produces equivalent Core and MIR for the declared corpus, including negative cases. This is not yet a Zig-free release.

### Z2 — Heaven-owned backend path

- Implement QBE emission in Heaven against the stable MIR contract.
- Keep QBE as an external tool initially. QBE is not Zig, but it remains a separate dependency.
- Preserve and compare the existing WebAssembly backend.
- Specify ABI, calling convention, object layout, relocations, platform interfaces, and runtime entry points independently of Zig.
- Add a direct backend only when measurements or deployment constraints justify it.

**Exit:** native and WASM artifacts can be produced without invoking Zig, although the Zig bootstrap may still be needed to build the compiler.

### Z3 — Reproducible self-hosting fixed point

Use three compiler generations:

- **Stage 0:** existing Zig bootstrap compiler.
- **Stage 1:** Heaven compiler built by Stage 0.
- **Stage 2:** Heaven compiler built by Stage 1.

Compare Stage 1 and Stage 2 using deterministic artifact hashes where byte identity is meaningful, and semantic/differential checks where paths, timestamps, or platform metadata prevent byte identity.

The fixed-point test must include compiler sources, standard library, build scripts, generated tables, and required tools. It must not compare only a toy frontend.

**Exit:** Stage 1 and Stage 2 satisfy the declared reproducibility contract across clean builds.

### Z4 — Zig-free bootstrap and distribution

- Publish a Stage 2 compiler binary for each supported host, with source revision, target, build recipe, and provenance.
- Build and test from a clean environment with Zig absent.
- Replace Zig build orchestration with a Heaven-owned build driver or a minimal documented host-independent bootstrap procedure.
- Remove Zig from required CI jobs and installation instructions.
- Retain the Zig implementation as optional reference code until its removal is separately justified.

**Exit:** users can build, test, and use the supported Heaven toolchain without installing Zig.

### Z5 — Remove or isolate the Zig bootstrap

Only after Z4 is stable:

- Decide whether to archive the Zig bootstrap, retain it as a non-normative reference, or remove it.
- Keep unavoidable assembly, C ABI shims, linker, assembler, QBE, WASI SDK, or platform SDK dependencies explicit.
- Do not claim independence from the entire toolchain if the project is only independent from Zig.

**Exit:** Zig is no longer required, imported, or part of the supported build path.

## 5. Claims that must not be conflated

| Claim | What it proves | What it does not prove |
|---|---|---|
| Parser self-hosted | Heaven parses its own syntax | Compiler self-hosting |
| Core/MIR self-hosted | Heaven constructs its representations | Native code generation |
| QBE emitter self-hosted | Heaven emits QBE IL | Zig-free bootstrap |
| Stage 1 builds Stage 2 | A compiler-generation transition works | Reproducible fixed point |
| Stage 1 equals Stage 2 | Fixed-point evidence under a defined comparison | Correctness of all transformations |
| Zig-free CI | The tested path does not require Zig | Independence from QBE, linker, SDKs, or OS |
| Zig-independent release | Declared toolchain works without Zig | Universal portability to every architecture |

## 6. Architecture constraints

- No Zig syntax in normative specifications. Zig examples must be labeled as current implementation.
- No Zig-shaped ABI. Core and MIR contracts must not expose Zig allocator, slice, error-union, or calling-convention assumptions.
- Heaven's memory/resource model defines ownership and lifetime. A temporary Zig allocator must not define language semantics.
- Syscalls, clocks, files, sockets, threads, atomics, and dynamic loading belong behind explicit platform contracts.
- The proof checker remains independently buildable and auditable. Tactics and compiler optimizations are not trusted merely because they are self-hosted.
- QBE, WASM, and future native backends are choices behind MIR, not part of language semantics.
- No big-bang rewrite. Replace components only after contracts and differential tests are stable.

## 7. CI gates

1. Zig bootstrap job: current baseline.
2. Cross-implementation job: Zig and Heaven consume the same fixtures.
3. Differential job: compare AST, Core, MIR, diagnostics, and execution results.
4. Fixed-point job: Stage 0 → Stage 1 → Stage 2.
5. Zig-absent job: clean image with no Zig installation.
6. Reproducibility job: rebuild from pinned sources and compare declared artifacts.

A failed gate blocks the corresponding independence claim. Skipping a target or silently falling back to Zig invalidates the gate.

## 8. Immediate next work

1. Complete current self-hosting milestones B0/B3/B2/B1/B4 with exact scope and test evidence.
2. Extend the dependency inventory to all build, test, runtime, and code-generation paths.
3. Define Core/MIR interchange fixtures before moving more implementation.
4. Design the Heaven build driver as a separate deliverable, not an incidental side effect of the compiler.
5. Add a first Zig-absent CI probe only after a real non-Zig compiler artifact exists.

The first milestone is not deleting build.zig. It is producing one end-to-end compiler path whose correctness can be compared and whose execution does not invoke Zig. Removing the bootstrap comes later.

## 9. État de migration vérifié — 2026-12-31

**État : Zig reste requis. L'indépendance n'est pas acquise.** Le dépôt conserve `build.zig`, `zig build`, la bibliothèque standard Zig et des implémentations Zig du compilateur, du runtime, des commandes et des tests. La présence d'un exécutable Heaven/QBE qui s'exécute sans runtime Zig ne prouve pas que le compilateur ou le chemin de construction soit indépendant de Zig.

La décision de désengagement est suivie par [l'issue #992](https://github.com/aziz-abouchi/heaven/issues/992). Elle est un chantier P0 de l'architecture et doit rester visible dans les roadmaps, les livres et les critères de release.

| Étape | État au 2026-12-31 | Preuve exigée avant clôture |
|---|---|---|
| Z0 inventaire | Partiel : plusieurs contrats et tables de migration existent ; inventaire exhaustif automatisé non démontré | Liste des invocations, modules, jobs CI et dépendances avec propriétaires et remplaçants |
| Z1 contrats neutres | Partiel : contrats Core/MIR et frontière bootstrap existent ; audit complet des fuites Zig non démontré | Fixtures/ABI sans types, allocateurs ou erreurs Zig |
| Z2 outils et pipeline Heaven-native | Partiel : doctor Heaven-native limité ; compilateur, CLI, build et tests dépendent encore de Zig | Tranches verticales différentielles, diagnostics et parité |
| Z3 bootstrap Stage0/1/2 | Non démontré | Rebuild complet du compilateur et des outils, comparaison reproductible |
| Z4 CI sans Zig | Non démontré | Job clean sans Zig, sans fallback, couvrant build/test/compiler |
| Z5 retrait du bootstrap | Non commencé | Suppression après réussite de Z3/Z4 et procédure de récupération éprouvée |

**Premier relevé statique de Z0 (main `4fe87c9`, 2026-12-31) :** 286 fichiers suivis en `.zig` : 274 sous `src/`, 4 sous `tests/`, 3 sous `bench/`, 3 sous `vendor/`, 1 sous `scripts/` et `build.zig` à la racine. `build.zig.zon` et les manifests vendor sont des dépendances de build supplémentaires, non incluses dans ce nombre de sources. Ce comptage ne couvre pas encore les invocations indirectes, imports, jobs CI, caches, artefacts générés ni références documentaires ; il ne constitue donc pas la clôture de Z0.

**Automatisation de Z0 :** l'inventaire reproductible des sources, invocations, dépendances et jobs CI est suivi dans [#1010](https://github.com/aziz-abouchi/heaven/issues/1010). Cette automatisation ne vaut pas migration : chaque entrée doit encore être classée, possédée et dotée d'un remplaçant et d'un critère de retrait.

**Travaux liés :** [#1011](https://github.com/aziz-abouchi/heaven/issues/1011) porte l'optimiseur récursif vérifiable ; [#1012](https://github.com/aziz-abouchi/heaven/issues/1012) porte la métrologie GREEN. Ils doivent accompagner la migration Heaven-native sans repousser le jalon P0 de désengagement Zig (#992).

**Règle de communication :** employer « exécution sans runtime Zig » uniquement pour le cas effectivement vérifié ; employer « self-hosting partiel » pour les tranches Heaven qui construisent/exécutent leurs propres artefacts ; réserver « indépendant de Zig » à la réussite de Z4 sur la matrice publiée. Le retrait des sources Zig est une étape ultérieure, distincte.
