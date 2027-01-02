# Backends — architecture cible et état réel

> État au 2026-12-03 : QBE et WASM/MIR sont implémentés ; LLVM reste
> prospectif. Ce document distingue les composants opérationnels,
> les limitations connues et les objectifs architecturaux.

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
| C (+TCC) | bootstrap, portabilité, FFI | conservé |
| JS / LaTeX | transpilation, représentation | maintenus, hors Green/Fast |
| x86/ARM Heaven natifs | recherche, optimisation ciblée | ultérieure |

Zig reste runtime et infrastructure, pas un backend de production.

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

## 10. Compilation multi-cible et réutilisation native

Le Core/MIR générique actuel reste un point de départ commun, pas un IR universel déjà typé. Les représentations et ABI spécifiques sont introduites dans des couches MIR ciblées sans contaminer le Core. `JVMIR` et `BEAMIR` sont des IR de lowering dédiés prévus par l'architecture, pas des composants présents. Les capacités de la JVM (JIT, bibliothèques, concurrence, heap) et de BEAM (processus, scheduler, OTP, distribution) ne sont réutilisées qu'après vérification de leur contrat : par exemple, thread JVM ≠ acteur River, et réception sélective BEAM ≠ dequeue FIFO.

Pour le statut des profils, des tests de compatibilité et des coûts, voir le contrat Target-Native First. Toute mesure doit comparer des sémantiques équivalentes et une baseline native de la cible.

## 11. Contrat bidirectionnel

Every backend and transpilation format must define both forward compilation and reverse reconstruction/import. A target emitter without a corresponding reverse path is incomplete as a bidirectional integration.

The reverse path may be exact only when the target representation retains enough information. Otherwise it must classify the result as Normalized, Partial or Lossy, preserve unsupported constructs as explicit foreign/opaque nodes, and report missing information rather than inventing Heaven semantics. Source/target round trips, semantic differential tests, provenance, metadata versioning and loss diagnostics are mandatory. The normative contract and fidelity classes are specified in docs/spec/_target_native_compilation.md, section 11.

This requirement does not promise byte-for-byte recovery of arbitrary machine code or stripped bytecode. It requires an honest, testable reverse transformation for every supported subset and a precise account of what cannot be recovered.


## 12. Référentiel actuel des backends

La séparation normative entre MIR typée commune, IR de lowering, backend et profil d'hôte est définie dans [`docs/spec/_target_ir_host_profiles.md`](spec/_target_ir_host_profiles.md). Le backend JavaScript est indépendant du navigateur : `js-standalone` et `js-browser` sont deux profils distincts, auxquels s'ajoutent Node, Deno et Bun. Le backend WASM distingue freestanding, WASI Preview 1 et WASI Component Model. Les familles JVM et BEAM disposent chacune de leur propre IR de lowering (`JVMIR`, `BEAMIR`), sans revendiquer d'émetteur opérationnel. Les états d'implémentation doivent être vérifiés sur les sources et CI, jamais déduits de ce contrat.


## 10. Backend C depuis MIR : état et contrat de migration (2027-01-02)

**État vérifié du dépôt : il n'existe pas encore de backend C consommant le MIR.**
Trois composants distincts ne doivent pas être confondus :

- `src/codegen/expr_c.zig` génère du C depuis `Expr.Store`. Il couvre un sous-ensemble d'expressions et de fonctions lambda, sans consommer `MirFunction` ; ce n'est donc pas le backend C du pipeline canonique.
- `src/backend/codegen.zig` est un émetteur d'expressions Core minimal, sans CFG, phi, fonctions MIR ni validation complète.
- `src/commands/compile_c_cmd.zig` construit un MIR, mais appelle actuellement `mir_qbe.emitQbe` et écrit du QBE dans le chemin de sortie demandé. Le nom `compile-c` ne constitue donc pas une preuve de génération C. Cette incohérence doit être corrigée avant toute revendication de backend C opérationnel.

### Contrat de la première implémentation

Le backend C doit être un consommateur en lecture seule de `src/core/mir.zig:MirFunction`, après le même lowering racine et le même `mir_validate.validate` que QBE/WAT. La première tranche doit couvrir explicitement :

1. constantes i64, add/sub/mul/div, cmp_lt/cmp_eq ;
2. registres MIR à stockage local C, avec noms générés et non dérivés des symboles source ;
3. blocs et terminators jump/branch/ret/fallthrough ;
4. phi abaissés par affectations sur les arêtes de contrôle, pas par une sélection approximative ;
5. rejet avant émission de tout octet pour chaque instruction ou forme non prise en charge.

La seconde tranche ajoute globals, appels `fn_defs`, récursion et appels indirects/closures. Les chaînes, allocations, syscalls et ABI doivent avoir des contrats séparés. Aucune fonction inconnue ne peut être émise comme appel C libre : cela contournerait le contrôle des capacités et créerait un risque d'injection/symbole non résolu.

### Sûreté de génération

- Les identifiants C sont exclusivement générés depuis des indices numériques internes ; les symboles Heaven ne sont jamais interpolés directement comme identifiants ou fragments C.
- Les littéraux et chaînes sont échappés par octet selon le standard C ; les longueurs et conversions entières sont vérifiées.
- L'émetteur valide l'ensemble du MIR avant d'écrire le premier octet. Toute instruction inconnue produit un rejet explicite.
- Le C produit est compilé avec un compilateur hôte choisi explicitement ; le compilateur C, ses options et sa version font partie de la provenance de l'artefact.
- Les tests différentiels comparent interpréteur AST, interpréteur MIR, QBE, WASM et C sur le même corpus, avec exclusions explicitement motivées.

### Mesures Green & Fast

Comparer sur des sémantiques identiques : coût d'émission, temps de compilation C, temps d'exécution, taille de binaire, allocations et octets alloués côté Heaven, RSS/peak memory, copies observables et énergie lorsque disponible. Séparer émission, compilation native et exécution. Publier les commandes, versions, matériel, nombre de répétitions et dispersion. Ne pas annoncer C plus rapide que QBE sans mesure.

### Migration vers Heaven

Le premier émetteur MIR-C peut être bootstrappé en Zig, mais son contrat, ses fixtures et son oracle différentiel doivent être conçus pour une réimplémentation Heaven. Le port Heaven devra être réellement invoqué par la commande de production derrière une option explicite, puis comparé octet-à-octet lorsque le format est déterministe et sémantiquement par exécution. Le bootstrap Zig ne sera retiré qu'après couverture et validation équivalentes.


## 13. Audit de couverture vérifié — 2027-01-02

Cette section prévaut sur les statuts historiques datés plus haut lorsqu'ils se contredisent. Elle décrit les capacités observées, pas les objectifs.

| Cible | État vérifié | Limite à ne pas masquer |
|---|---|---|
| QBE natif | Émetteur MIR opérationnel sur un sous-ensemble | Couverture MIR partielle ; validation et contrats ABI/externes à compléter |
| WASM/WAT | Émetteur MIR opérationnel sur un sous-ensemble | WASI Preview1 partiel ; Component Model non livré |
| JavaScript | Exporteur depuis Expr | Pas encore de backend depuis MIR |
| C | Exporteur depuis Expr | Pas encore de backend C depuis MIR ; le chemin nommé compile-c doit être audité séparément |
| LLVM | Recherche/prototype historique | Pas de backend de production |
| JVM | Planifié | Pas d'émetteur classfile opérationnel |
| BEAM | Planifié | Pas d'émetteur BEAM/OTP opérationnel |
| Heaven VM / HBC | Architecture cible | Pas de bytecode VM ni d'interpréteur opérationnel |

Le registre de sélection doit être fail-closed : une cible absente ou un couple backend/profil non validé est refusé avant émission. Les noms de cible, les entrées CLI et les documents d'architecture ne prouvent pas qu'un backend existe.

### Ordre de livraison

1. Rendre la validation MIR typée obligatoire sur tous les chemins de compilation et rejeter les appels mal formés avant émission.
2. Achever le sous-ensemble QBE et WASM avec couverture explicite, limites de ressources, ABI, tests négatifs et validation indépendante.
3. Développer JavaScript depuis MIR ; conserver l'exporteur Expr comme outil distinct jusqu'à parité.
4. Définir les contrats JVMIR et BEAMIR (types, mémoire, exceptions, capacités, ABI, concurrence) avant les émetteurs.
5. Construire Heaven VM/HBC avec format versionné, interpréteur à registres et vérificateur indépendant. Le JIT est hors périmètre avant stabilisation de ce socle.

La migration des émetteurs Zig vers Heaven suit `docs/spec/_heaven_native_backend_migration.md`. Une tranche n'est « migrée » que lorsqu'elle est branchée au chemin de production, différentiellement validée, fuzzée et mesurée ; un prototype isolé ne compte pas.
