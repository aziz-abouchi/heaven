# Plan Leibniz-MIR — socle, inventaire, boussole

**Date** : 2026-11-30
**Statut** : décision architecturale (pas de code)
**Relie** : `_selfhosting_roadmap.md`, `_qtt_fn_design.md`, `_claims_vs_reality.md`, `_magics.md`

## Thèse

> Le terreau le plus fertile pour Heaven n'est pas un nouveau paradigme
> exotique, c'est d'**appliquer sérieusement** QTT, effets, acteurs typés
> et **une sémantique MIR unique** — les théories « OS du futur » et HoTT
> plein n'ont de sens qu'**après** ce socle.

Ce document acte cette thèse. Il ordonne l'inventaire des idées (sages et
farfelues) selon trois marqueurs ●/◐/○, recalibrés contre le code réel au
2026-11-30.

## Reconnaissance — 5 faits majeurs

1. **L'interpréteur MIR existe déjà.** `execute()` dans `src/core/mir.zig`
   matérialise `values: ArrayList(i64)`, gère blocs, phi, globals,
   `call_user`. Il n'est PAS câblé sur `heaven run` — il sert d'oracle
   aux tests (`test_mir_qbe.zig`, `test_mir_wat.zig`).
   → « MIR chemin unique » n'est pas farfelu : c'est câbler un
   interpréteur qui existe. Marqueur promu de ○ à ● en tête de séquence.

2. **130 magics** dans `src/core/engine_expr.zig`
   (`grep -c 'std.mem.eql(u8, op'` = 130). C'est l'ampleur de
   l'absorption MIR. Nommable et énumérable — pas infini.

3. **Deux `compileRoot` dupliqués** : `src/commands/qbe_cmd.zig:33` et
   `src/commands/wasm_cmd.zig:21`. La lowering racine MIR est dupliquée
   entre backends. Point d'unification évident.

4. **QTT est dans le type-checker, pas dans le runtime.**
   `src/core/types.zig:84-199` a `.zero/.one/.many`,
   `src/core/semantic.zig:18` a `multiplicity: f64 = 1.0`. Mais aucun
   `if multiplicity == .one` dans `math.zig` / `heaven_expr.zig` pour
   décider réutilisation/mémo/erase.
   → Marqueur ● « QTT → runtime » recalibré en ◐.

5. **Leibniz n'est mentionné nulle part** dans le code ou les docs.
   Les seules occurrences de « monad » sont du vocabulaire de théorie des
   catégories (`Comonad`, `Free monad`), pas de Leibniz. → Le présent
   document INTRODUIT Leibniz comme cadre de lecture. Ce n'est pas la
   documentation d'une intention existante.

## Carte Leibniz ↔ domaines Heaven

| Théorie Leibniz | Domaine Heaven | Statut réel | Référence |
|---|---|---|---|
| Calcul infinitésimal | `integrate` / `solve` / `deriveId` | **LIVRÉ** | `b615f69`, `_magics.md` |
| Arithmétique binaire | `band`/`bor`/`shl`/`shr` | **LIVRÉ** | `engine_expr.zig` |
| Characteristica universalis | S-expr + types + magics | **PARTIEL** — S-expr oui, « tout se dit » non (130 dialectes) | `_core_syntax.md` |
| Calculus ratiocinator | preuve / kernel / QTT / egraph | **PARTIEL** — egraph existe, noyau non consolidé | `_proof_soundness.md` |
| Identité des indiscernables | content-id + egraph | **DESIGN** — « design, aucune décision » | `_content_id.md` |
| Monadologie (substances isolées) | acteurs `mailbox.zig` + MPST | **PARTIEL** — isolation oui, harmonie préétablie (MPST→`elab.zig`) non | `mpst.zig`, `mailbox.zig` |
| Harmonie préétablie | OTP superviseurs | **PARTIEL** | `_otp.md` |
| Principe de raison suffisante | proof soundness | **ASPIRATIONNEL** — aucun `verified` sans noyau CIC | `_proof_soundness.md` |
| Mondes possibles | contrats / caps / effets | **NON IMPLÉMENTÉ** | — |
| Théodicée, meilleur des mondes | — | **HORS SCOPE** (métaphysique) | — |

Conclusion : Heaven concrétise Leibniz **là où il est calculable**
(calcul, arithmétique, logique du raisonnement), pas là où il est
métaphysique (théodicée, monadologie cosmologique).

## Socle — 4 décisions actées

### Décision 1 — MIR chemin unique (●)

**Énoncé** : à terme, `heaven run` exécute du MIR. L'AST n'est plus
évalué directement. Un seul chemin sémantique : AST → MIR → soit
`execute()`, soit `mir_qbe.zig` / `mir_wat.zig`.

**Séquence** :
1. ~~Unifier les deux `compileRoot` en un seul `src/core/mir_lower.zig`~~
   **Fait** `3eef653` : fichier final `src/commands/mir_lower.zig` (2026-11-30).
   (nouveau).
2. Câbler `execute()` sur `heaven run` en mode `--mir-interp`
   (opt-in d'abord).
3. Absorber les 130 magics : en instructions MIR natives (purements
   calculatoires), ou en `host_call` générique (effets : `@net_*`,
   `@fs_read`, `@spawn`). Le mécanisme `call_user` + fallback
   `engine.evalFunction` est l'amorce de `host_call`.
4. Retirer le fallback `evalFunction` du chemin par défaut
   (opt-in `--mir-strict`).
5. ~~`heaven run` sans flag = MIR.~~ **Câblé** ; la validation de parité
   et la migration des consommateurs AST restants continuent.

**Critères de sortie** :
- `heaven run f.hvn` ≡ `heaven compile-qbe f.hvn && ./out` sur 100 %
  des fixtures `tests/`.
- Zéro `error.UnsupportedCall` sur les fixtures de référence.
- Test différentiel `run` vs `compile-qbe` vs `compile-wasm` en CI.

**Note** : `MIR_CONTRACT.md` §6 est clair — « Un backend doit rejeter
(error explicite — jamais de repli silencieux) ». Discipline déjà
respectée (`31b5ba1`). La décision 1 l'étend : ce qui vaut pour les
backends vaut pour `run`.

### Décision 2 — QTT → runtime (◐)

**Énoncé** : multiplicités 0/1/ω pilotent erase / reuse Perceus / mémo.
Brancher `usage: AutoHashMap(name, Multiplicity)` (`types.zig`) sur le
codegen et l'évaluateur.

**Blocage** : `types.zig` calcule la multiplicité, mais ni `math.zig`
ni `heaven_expr.zig` ne la lisent.

### Décision 3 — Effets (◐)

**Énoncé** : clarifier shallow vs deep / `handle-rec` ; aligner livre
et runtime.

**Blocage** : `handle_rec` existe, mais la spécification (shallow ? deep ?
multi-shot ?) n'est pas figée.

### Décision 4 — Acteurs typés (◐)

**Énoncé** : `mailbox.zig` fiable (tests), MPST exécuté (pas seulement
`project_mult`).

**Blocage** : `mpst.zig` produit des projections, `elab.zig` ne les
vérifie pas. Le lien runtime mailbox ↔ protocole MPST n'est pas câblé.

## Inventaire complet — marqueurs recalibrés

Légende : **●** actionnable bientôt · **◐** moyen terme · **○**
spéculatif / recherche longue.

### 1. Langages & types

| Idée | Essence | Heaven | Recalibrage |
|---|---|---|---|
| QTT / linéarité | 0/1/ω | **◐** | type-level oui, runtime non (recon §4) |
| OTT / XTT | Égalité observationnelle | ◐ | — |
| Effect handlers | Effets comme valeurs | ◐ | `handle_rec` existe, spec shallow/deep non figée |
| Capabilities | Droits non forgeables | ◐ | — |
| Modalities / graded | Grades privacité/stages | ◐ | — |
| Session types / MPST | Protocoles typés | ◐ | `mpst.zig` existe, `elab.zig` non raccordé |
| Unification / constraints | Moteur partagé | ◐ | — |
| Algebraic subtyping | Unions/intersections | ○ | — |
| Refinement types | Predicates | ◐ | — |
| Language-oriented | Langages comme libs | ◐ | — |
| Content-addressed code | Code = hash | ○ | `_content_id.md` = design-only |
| Verification-aware compilation | Preuves liées aux passes | ◐ | — |

### 2. Compilation & IR

| Idée | Essence | Heaven | Recalibrage |
|---|---|---|---|
| Sea of nodes / SSA | Dépendances explicites | ● | `MIR_CONTRACT.md` §1-2 : pseudo-SSA confirmé |
| CPS / ANF | Contrôle comme données | ◐ | — |
| Partial evaluation / Futamura | Spécialiser l'interprète | ◐ | — |
| Differential testing | N cibles, même oracle | ● | `test_mir_qbe`, `test_mir_wat` |
| Semantic IR (MLIR) | IR par domaine | ○ | — |
| E-graphs | Réécritures optimales | ◐ | `egraph.zig` existe, pas pour simplify MIR |
| Tracing JIT | Compiler les chemins chauds | ○ | — |
| QBE-level IR as contract | Petit IL portable | ● | `MIR_CONTRACT.md` est exactement ceci |
| ABI & calling as types | Capsules d'appel | ◐ | — |
| LTO light | Voir tout le graphe | ◐ | — |
| Proof-carrying code | Binaire + preuve | ○ | — |
| Selective recompilation | Ne recompiler que le delta | ◐ | — |
| **Interpréteur MIR unique** | `run` = oracle des backends | **● tête de séquence** | promu de ○ (farfelu) à ● (recon §1) |

### 3. Mémoire, runtime, green & fast

| Idée | Essence | Heaven | Recalibrage |
|---|---|---|---|
| Perceus / FBIP | Réutilisation destructive si unicité | ◐ | QTT type-level oui, branchement multiplicity non (recon §4) |
| Region / arena | Libération O(1) par région | ● | doctrine acteurs |
| Escape analysis | Allouer sur pile si non fuyant | ◐ | — |
| Ownership types | Alias contrôlés | ◐ | — |
| RC optimisé | Compteurs là où ω | ◐ | — |
| Mémo vs recompute par type | 1 → jamais mémo ; ω → parfois | ◐ | même blocage que Perceus |
| Energy-aware scheduling | Choisir algo selon joules | ○ | — |
| Deterministic parallelism | Reproductibilité | ◐ | — |

### 4. Concurrence & systèmes

| Idée | Essence | Heaven | Recalibrage |
|---|---|---|---|
| Actor model | Isolation + messages | ◐ | `mailbox.zig` existe, fiabilité tests à prouver |
| Supervisor trees | Reboot local | ◐ | — |
| Scheduler activations | Kernel ↔ user | ○ | — |
| Exokernel / libOS | App contrôle abstractions | ○ | — |
| Singularity-like | Processus software-isolated | ◐ | — |
| Capability OS | Tout accès = cap | ◐ | — |
| Formal OS (seL4) | Preuve d'isolation | ○ | inspire le niveau de rigueur |
| Unikernels | App = image noyau | ○ | — |
| Effect-based concurrency | Threads = handlers | ◐ | — |
| CRDTs / CALM | Sync sans coordination | ○ | — |
| Deterministic replay | Debug distribué | ◐ | — |

### 5. Selfhost, méta, outillage

| Idée | Essence | Heaven | Recalibrage |
|---|---|---|---|
| Bootstrapping stages | stage0…stageN | ● | selfhost natif fonctionne (`_selfhosting_roadmap.md`) |
| Collapsing towers | Tours d'interprètes | ◐ | — |
| S-expr IR canonique | Dump comparable | ● | B0 |
| Property + differential testing | Générer des programmes | ● | 32/32 |
| LSP as effects | IDE = clients | ◐ | — |
| AI-assisted compile | LLM propose, noyau vérifie | ○ | — |

## Séquence & jalons

| Phase | Contenu | Critère de sortie |
|---|---|---|
| **P0** | Ce document + annotation ROADMAP + `spec/README` | mergé |
| ~~**P1**~~ ✅ | Unifier les 2 `compileRoot` → `mir_lower.zig` | **Fait** `3eef653` (2026-11-30) |
| **P2a** | Etat d'exécution MIR persistant entre évaluations : globals + région guest stable | une valeur écrite par une Machine est relue par la suivante ; les adresses guest persistent jusqu'au deinit de l'état |
| **P2b** | Câbler `execute()` sur la CLI `heaven run` | Première tranche livrée : `run` appelle `runRunMir`; CI de parité complète encore requise |
| **P3** | Absorber magics purement calculatoires en instructions MIR | magics `+`/`-`/`*`/`/`/`^`/`integrate`/`solve`/`expand` en MIR natif |
| **P4** | `host_call` générique pour effets (`@net_*`, `@spawn`) | zéro `error.UnsupportedCall` sur fixtures |
| **P5** | `heaven run` = MIR (retrait fallback) | CLI basculée ; consommateurs AST restants et parité intégrale non terminés |
| **P6** | QTT → runtime (Perceus sur multiplicity 1) | si `usage(x) == .one`, réutilisation destructive |

P1-P5 convergent vers un chemin sémantique MIR unique. Les chantiers HoTT/CIC,
OTP, scheduler, distribution, capacités, Hab/River, LSP/MCP, auto-optimisation
et FAST/GREEN avancent en parallèle, chacun avec ses critères de correction.
Le travail MIR est un chantier transversal et ne bloque pas leur conception,
leurs tests isolés ni leurs améliorations indépendantes.


### P2a — Etat MIR persistant (première tranche, 2026-12-26)

`Commands` alloue paresseusement un `RuntimeState` au premier `run-mir`,
associé au `Store` vivant : table des globals MIR et région guest bornée de
16 Mio dont les adresses restent stables. Deux mutex protègent l'initialisation paresseuse concurrente et sérialisent les Machines natives qui partagent cet état ; les deux sont sans opération sur WASM mono-thread.
Chaque `evalMir` crée toujours une `Machine` et détruit ses registres/trames,
mais réutilise cet état. La durée de vie des pointeurs guest est donc celle de
`Commands.mir_state`, pas celle d'une invocation. Le test d'interpréteur écrit
un global dans une première Machine et le relit dans une seconde ; il vérifie
également que la région guest n'est pas réinitialisée.

Le fallback de lecture dans `Env` reste mis en cache dans la Machine seulement,
afin qu'une mutation ultérieure de `Env` reste visible. Les écritures MIR `.store`
restent prioritaires et persistantes. L'initialisation est paresseuse : les
utilisateurs qui n'exécutent pas `run-mir` ne réservent pas la région guest.

Cette étape ne rend pas encore toutes les valeurs Heaven persistantes : le
contrat actuel des globals MIR reste un mot `i64` (entier ou adresse guest),
et les symboles sont valides dans le Store propriétaire. Les closures, les
objets structurés, la collecte/libération individuelle et la persistance entre
processus restent hors périmètre.


## Non-objectifs nommés

- **Théodicée / meilleur des mondes possibles** — métaphysique, pas de
  spécification PL possible.
- **Monadologie comme cosmologie** — idem.
- **Cubical HoTT complet avant socle MIR+QTT** — prématuré ; OTT/XTT
  sont l'alternative réaliste à court terme.
- **Unikernel / libOS avant selfhost** — prématuré.
- **Tracing JIT avant bytecode stable** — prématuré.

## Boussole — farfelues assumées

Garder en réserve, pas au backlog :

- Compilation selon empreinte carbone du datacenter.
- Types qui expirent (capabilities temporelles).
- MIR prouvé en Lean/Rocq générant QBE (double bootstrap).
- Acteurs = pages virtuelles logiques sans noyau.
- Programme = preuve d'équivalence énergétique avec une spec.

Utile comme boussole, toxique comme sprint.

---

*Ce document est une décision, pas un plan d'implémentation. Le code
vient en P1+, en sessions séparées, quand la séquence est actée.*

*Référence code* : `src/core/mir.zig` (`execute()`),
`src/commands/qbe_cmd.zig:33`, `src/commands/wasm_cmd.zig:21`,
`src/core/types.zig:84-199`, `src/core/semantic.zig:18`,
`src/runtime/actor/mailbox.zig`, `src/core/mpst.zig`.



## Audit des consommateurs de l'ancien évaluateur — 2026-12-30

La commande publique `heaven run` et l'ancien `--eval-file` natif sont
maintenant routés vers le lowering et l'interpréteur MIR. `run-mir` ne
constitue plus un second moteur : c'est un alias de compatibilité.
`--mir-interp` est accepté sans effet. Les gardes profondeur/fuites et les
smokes self-hosting natifs ont été migrés vers `run`. Le fuzzer différentiel
ne compare plus AST/MIR : MIR est l'oracle unique comparé à QBE/WASM. Le test CI
`tests/diff/fib25-smoke.sh` couvre `run`, l'alias et
`compile-qbe examples/fib.hvn`, avec le résultat attendu 75025.

**L'ancien évaluateur AST n'est PAS encore supprimable.** L'audit du code
identifie encore des consommateurs effectifs :
- `src/runtime/test_runner.zig` : `runTestFile` exécute les payloads de
  tests via `Heaven.eval`; `runEvalFile` reste accessible par
  `--eval-file`, mais n'est plus le chemin de `heaven run`.
- `src/commands/qbe_cmd.zig`, `wasm_cmd.zig` et
  `bench_interp.zig` utilisent `Heaven.eval` pour enregistrer certaines
  déclarations avant de parser/abaisser l'expression finale.
- `src/core/std_loader.zig`, `src/vessel/bridge.zig`,
  `src/runtime/shell/*`, `src/runtime/mcp_server.zig`,
  `src/runtime/swarm/runtime.zig` et `src/vessel/wasi_main.zig`
  conservent des chemins `Heaven.eval` pour chargement, REPL, outils,
  distribution ou exécution WASI.

**Migration nécessaire avant suppression** :
1. Extraire un frontend partagé qui parse les modules, résout imports,
   enregistre types/constructeurs/signatures/clauses et produit HIR/MIR
   sans exécuter le programme avec `Heaven.eval`.
2. Faire consommer ce frontend par QBE, WASM, benchs, stdlib, LSP/bridge,
   MCP et WASI ; les effets passent par des host-calls MIR typés et
   capability-scoped.
3. Migrer le runner de tests : assertions et blocs `test` doivent être
   abaissés en MIR avec diagnostics structurés, isolation et mesure ;
   garder un oracle AST temporaire uniquement dans les tests différentiels.
4. Migrer REPL/shell et les services runtime vers des sessions MIR
   persistantes, avec hôtes d'effets explicites.
5. Rechercher à nouveau tous les appels à `Heaven.eval`,
   `engine_expr.evaluate` et `evalFunction`. Supprimer l'ancien moteur
   seulement quand les consommateurs de production sont à zéro et que les
   suites de parité, effets, diagnostics, ownership et sécurité passent.

Ne pas confondre l'AST syntaxique (qui reste nécessaire au frontend) avec
l'évaluateur AST (qui doit disparaître). La bascule CLI ne constitue donc
pas la suppression complète de l'ancien évaluateur.


### Tranche complémentaire — suppression du runner natif AST

Le chemin natif `--eval-file -> runEvalFile -> Heaven.eval` a été supprimé.
Le flag reste toléré mais délègue maintenant à `heaven run` (MIR). Les
consommateurs natifs suivants ont été migrés vers `run` : garde de récursion,
garde de fuites, tests self-hosting lexer/parser et fuzzer différentiel.
Le fuzzer ne classe plus les écarts comme `AST_SYM`.

Cela ne retire toujours pas `runTestFile`, les usages interactifs/services de
`Heaven.eval`, ni l'enregistrement de déclarations préalables à QBE/WASM.
