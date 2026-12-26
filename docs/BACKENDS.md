# Backends — architecture cible et état réel

> État documentaire révisé le 2026-12-26 : QBE et WASM/MIR sont implémentés ;
> LLVM, JVM et BEAM restent prospectifs comme backends Heaven. Ce document
> distingue les composants opérationnels, les limitations connues et les objectifs.

## 1. Vision

                    Heaven Core
                        │
                      Expr
                        │
                    Lowering
                        │
                       MIR
                        │
        ┌───────────────┼────────────────┐
        │               │                │
       WASM            QBE             LLVM
        │               │                │
     browser/WASI    native         optimized native
                        │                │
                  ┌─────┼─────┐      ┌───┼────┐
                  │     │     │      │   │    │
                 x86   ARM   RISC-V x86 ARM WASM

**MIR = contrat commun.** Un seul pipeline de lowering (tree-sitter →
syntax/ast → RFC-0001 → core/expr → MIR) et N consommateurs. Règle :
jamais de pipeline parallèle. On rebranche l'existant sur le hub.

## 2. Priorités

| Backend | Rôle | Priorité |
|---|---|---|
| WASM/WAT | portable, Web, distribué | **immédiate** |
| QBE | natif rapide, rapport effort/gain (x86-64/ARM64/RISC-V) | native |
| LLVM | optimisation avancée (PGO, vectorisation) | ultérieure |
| JVM | bytecode, bibliothèques et services natifs JVM | prospectif, MIR-JVM requis |
| BEAM | processus, OTP, supervision et distribution | prospectif, MIR-BEAM requis |
| C (+TCC) | bootstrap, portabilité, FFI | conservé |
| JS / LaTeX | transpilation, représentation | maintenus, hors Green/Fast |
| x86/ARM Heaven natifs | recherche, optimisation ciblée | ultérieure |

Zig est le bootstrap et l'adaptateur hôte transitoire, pas une dépendance durable
ni un backend de production. Toute capacité River actuellement portée par Zig
doit avoir une trajectoire Heaven-native ou être justifiée comme primitive hôte.

Les profils documentaires JVM/JDK 25 et BEAM/OTP 29 sont décrits dans
`docs/spec/_jvm_beam_capability_research.md`. Ils sont sourcés mais ne sont
ni des profils de build validés ni des backends exécutables. En particulier,
les virtual threads JVM ciblent surtout les opérations bloquantes et ne
garantissent pas la préemption CPU Heaven ; Structured Concurrency reste
preview en JDK 25. BEAM fournit processus et OTP natifs, mais son receive
sélectif n'est pas une mailbox FIFO stricte et son GC ne fournit pas QTT.

La stratégie de sélection n'est pas de réimplémenter chaque runtime : appliquer
**Target-Native First Compilation** ([contrat détaillé](spec/_target_native_compilation.md)).
Analyser les capacités et leur version, vérifier la compatibilité sémantique,
puis choisir Reuse, Adapt, Lower ou Implement capacité par capacité.

## 3. Stratégie Green/Fast

Sélection **explicite** : flag compile-time + profil runtime.
- **Fast** : pipeline complet, optimisations agressives (QBE puis LLVM).
- **Green** : passes minimales + instrumentation énergie branchée sur
  le profiler `green` existant (effets algébriques, roadmap #12).
## 4. Trois pipelines « WASM » (à ne pas confondre)

1. **heaven.wasm** : le compilateur lui-même compilé en WASM
   (`build.sh`, `-Dtarget=wasm32-freestanding`) pour le REPL web.
   Existant, fonctionnel.
2. **kernel-AST → WASM** (`src/backend/wasm.zig` + `test_wasm.zig`) :
   contenu computationnel des termes CIC **après effacement des
   preuves/quotients** (`class x` → `local.get`, `lift f p` émet `f`
   et jette la preuve). Ébauche (157 l.), fichier gelé.
3. **MIR → WAT / WASM** (`src/backend/mir_wat.zig`, `src/platform/wasm32_wasi.zig`, `src/vessel/wasi_main.zig`, mis à jour 2026-11-20) : émission WAT avec tas linéaire 8 octets (`memory.grow`, `i64.load`/`i64.store`) et compilation croisée `-Dtarget=wasm32-wasi` vérifiée.

## 5. État réel (mis à jour 2026-12-03)

| Composant | Fichier | État |
|---|---|---|
| MIR (IR + interp) | `src/core/mir.zig` | `compileExpr`, `execute`, `dump` ; `precompileUserFns` et `precompileReachableUserFns` ; commande `mir` |
| MIR -> WAT | `src/backend/mir_wat.zig` | M2a ✅ ; `compile-wasm`, `bench-wasm` |
| MIR -> QBE IL | `src/backend/mir_qbe.zig` | M3 ✅ ; `compile-qbe`, `bench-qbe` |
| C / JS / LaTeX | `src/codegen/{expr_c,expr_js,expr_latex}.zig` | depuis Expr, vivants |
| TCC | `vendor/tcc` + build.zig | compilé/linké ; usage runtime à auditer |
| x86-64 | `src/core/x86_64.zig` (37 l.) | stub `emitFromFunction(MirFunction)` |
| emitC minimal | `src/backend/codegen.zig` (70 l.) | doublon potentiel d'expr_c, vestige ? |
| LLVM | `src/legacy/vessel/llvm_gen.zig` (60 l.) | simulation, pas un backend |

**État du chantier MIR** : le lowering racine partagé est livré dans
`src/commands/mir_lower.zig` et sert à `compile-qbe`, `compile-wasm`
et `run-mir`. L'interpréteur MIR autonome est dans
`src/core/mir/interp.zig`. En revanche, `heaven run` conserve encore
l'interpréteur AST : l'unification de toutes les voies d'exécution
reste un objectif, pas un état achevé. Les générateurs C/JS/LaTeX
restent des chemins distincts depuis Expr.

## 6. Matrice de couverture MIR

| Construct | MIR | Note |
|---|---|---|
| lit | ✅ | i64 uniquement ; float/str à étendre |
| apply (binops, cmp) | ✅ | add/sub/mul/div + cmp_lt/eq |
| sym (load/store) | ✅ | |
| if / while / break | ✅ | blocks + branch + phi (tests mir.zig) |
| bind (fn user) | ⚠️ | sous-ensemble précompilé selon `reachableEligible` / `multiClauseEligible` ; clauses de même arité et clause unique gardée avec paramètres ; gardes uniques sans paramètre et arités mixtes hors support |
| lambda | ⚠️ | lowering/unlowering testés ; capture à vérifier |
| relation / data ctors | ❌ | aucun support |

Le « MIR ~40 % » du README est périmé dans les deux sens. Cette
matrice est la mesure réelle.

## 7. Jalons

- **M0** ✅ audit + ce document.
- **M1** geler le contrat : union `Instr` + invariants documentés.
- **M2** MIR→WAT puis binaire. **M2a ✅** émetteur texte
  (`src/backend/mir_wat.zig`) + 4 golden tests dans `zig build test`
  (dispatch trampoline, phis abattus, fn_defs, rejet explicite).
  M2b ✅ : oracle mir.execute vs wasmtime run — test_mir_wat.zig.
  **TCO (2026-10-01)** : meme transformation dans `mir_wat.zig`. `wasmtime run --invoke main` sur `count_down 10000000` retourne `10000000` **sans** le flag `-W max-wasm-stack=67108864`, qui n'est plus requis.
- **M3 ✅** QBE IL depuis MIR : `mir_qbe.zig` + `qbe_cmd.zig`.
  Migration QBE v1.2 (release officielle, miroir GitHub 2021
  abandonné). Commandes `compile-qbe` et `bench-qbe`. Fonctions
  utilisateur récursives compilables. fib(25) = 75025 en 1.15 ms
  (interprète 29 824 ms, ~26 000×).
  **TCO (2026-10-01, etendue 2026-10-02)** : les self-tail-calls sont transformes en boucle `jmp @b0`. La recursion mutuelle est traitee par fusion SCC au niveau MIR (`fuseTailSCCs`, `src/core/mir.zig`) : chaque SCC (2+ fonctions mutuellement recursives) devient une fonction `$scc_N` avec tag dispatch a N branches. `isEven 100000000 = 1` (2-cycle), `f 1000000 = 200` (3-cycle). **Non couvert** : trampolines generaux, SCC avec arites differentes (voir `docs/spec/_tco_mutual.md`).

  **Cross-compilation (2026-10-02)** : `compile-qbe <src> -o <out> [--target <name>]`. Sans `--target`, comportement natif (QBE + cc + binaire). Avec `--target`, QBE emet l'assembleur pour la cible et on s'arrete la (fichier `.s`). Cibles : `amd64_sysv`, `amd64_apple`, `arm64`, `arm64_apple`, `rv64`. Le binaire final pour cible etrangere necessite un cross-cc (non gere).
- **M4** flag Green/Fast + instrumentation énergie. Profiler
  étendu (RAPL energy, thermal_zone) ; reste à brancher sur un
  flag CLI `-Ogreen`/`-Ofast`.
- **M5** LLVM (décision dédiée requise, cf. vestige legacy/).

## 8. Coordination et limites

Les jalons historiques ci-dessus documentent les étapes déjà réalisées.
Le plan Leibniz-MIR du 2026-11-30 fixe la convergence progressive vers
un chemin d'exécution commun. P1 (lowering racine partagé) et
l'interpréteur `run-mir` sont livrés ; les étapes suivantes restent
à vérifier dans `docs/spec/_leibniz_mir_plan.md`.

Frontière du fuel Engine (2026-12-11) : `Heaven.evaluateExpr()` entre
désormais dans l'évaluation via `Engine.eval()`, ce qui conserve le fuel
entre appels et applique les contrôles d'épuisement et de préemption de
l'Engine. Cette modification ne fusionne pas les moteurs : `Heaven.eval()`
reste le dispatcher du langage, `engine_expr.evaluate` reste l'évaluateur
récursif interne, et `evalGreenExpr()` conserve son reset explicite du fuel.
Le fuel de l'Engine n'est pas consommé par les chemins MIR, QBE ou WASM.

## 9. Dettes documentaires

Les matrices de couverture et les limitations doivent être revérifiées
à chaque évolution de `src/core/mir.zig`, `src/core/mir/interp.zig`,
`src/backend/mir_qbe.zig` et `src/backend/mir_wat.zig`.

L'audit du 2026-09-29 listait quatre points, tous résolus ou erronés :
- README « 39 tests unitaires » → régénéré par `scripts/docgen.py`
  (422 tests Zig au 2026-11-12, cf. e494754).
- README « MIR ~40 % » → retiré.
- README « `zig build wasm` inexistant » → retiré ; chemin réel
  documenté (`bash build.sh` pour heaven.wasm).
- STATUS.md « lignes TCO et kernel CIC à rafraîchir » → non confirmé :
  `grep` des refs `d9d35ba`/`c620281` ne les trouve plus ; les lignes
  TCO 268-269 décrivent QBE/WASM de 2026-09-30/10-02, fraîches.

### Note (2026-10-08)
Tous les backends (QBE, WASM) consomment désormais exclusivement le MIR généré depuis 'core.Expr.Store', rendant 'SurvivalTranspiler' (C) obsolète.

## Session 2026-12-10 — Précompilation MIR atteignable

Le chemin de lowering utilise désormais `precompileReachableUserFns()` :
les dépendances `.call_user` et `.fn_ref` sont parcourues transitivement
depuis le MIR racine. Les fonctions levées (lambdas et trampolines) servent
de points de passage vers leurs dépendances ; elles ne sont pas recompilées.
Les fonctions utilisateur non éligibles restent hors de ce sous-ensemble.

Validation :
- `zig build` : réussi.
- Tests unitaires MIR : chaîne transitive, exclusion d'une fonction morte,
  cycle et trampoline levé référencé par `.fn_ref`.
- Sept fixtures de closures (`48`, `49`, `50`, `51`, `53`, `54`, `55`) :
  interpréteur, MIR, QBE et WASM passent ; aucun skip ni échec.
- QBE rejette explicitement les `.call_user` et `.fn_ref` absents de
  `fn_defs` (`UnsupportedCall`).

Cette validation ne signifie pas que toutes les fonctions utilisateur sont
compilables : les formes non éligibles restent soumises aux limites du
contrat MIR.

## Session 2026-12-11 — Résolution des fonctions zéro-argument

La résolution d'un symbole nu respecte désormais la priorité de l'`Env`
sur une fonction globale homonyme. En l'absence de liaison dans l'`Env`,
une fonction zéro-argument peut être appelée par son nom.

Pour une fonction composée de plusieurs clauses sans paramètres, le
compilateur MIR sélectionne la première clause sans garde. Une clause
gardée ne doit pas être choisie lors de la résolution d'un symbole nu.
La même sémantique est vérifiée entre l'interpréteur AST, MIR, QBE et WASM.

Validation :
- Tests MIR de priorité de l'`Env` et de sélection de clause.
- Fixture `63-zero-arity-multiclause.hvn`.
- Corpus différentiel complet : 68 fixtures, sans échec ni skip sur QBE,
  MIR et WASM.

Cette extension ne couvre ni les définitions à arités mixtes ni toutes les
formes de motifs et de gardes.


## 8. Compilation multi-cible et réutilisation native

Le Core/MIR générique actuel reste un point de départ commun, pas un IR universel déjà typé. Les représentations et ABI spécifiques sont introduites dans des couches MIR ciblées sans contaminer le Core. MIR-JVM et MIR-BEAM sont des objectifs architecturaux, pas des composants présents. Les capacités de la JVM (JIT, bibliothèques, concurrence, heap) et de BEAM (processus, scheduler, OTP, distribution) ne sont réutilisées qu'après vérification de leur contrat : par exemple, thread JVM ≠ acteur River, et réception sélective BEAM ≠ dequeue FIFO.

Pour le statut des profils, des tests de compatibilité et des coûts, voir le contrat Target-Native First. Toute mesure doit comparer des sémantiques équivalentes et une baseline native de la cible.

## Bidirectional contract

Every backend and transpilation format must define both forward compilation and reverse reconstruction/import. A target emitter without a corresponding reverse path is incomplete as a bidirectional integration.

The reverse path may be exact only when the target representation retains enough information. Otherwise it must classify the result as Normalized, Partial or Lossy, preserve unsupported constructs as explicit foreign/opaque nodes, and report missing information rather than inventing Heaven semantics. Source/target round trips, semantic differential tests, provenance, metadata versioning and loss diagnostics are mandatory. The normative contract and fidelity classes are specified in docs/spec/_target_native_compilation.md, section 11.

This requirement does not promise byte-for-byte recovery of arbitrary machine code or stripped bytecode. It requires an honest, testable reverse transformation for every supported subset and a precise account of what cannot be recovered.
