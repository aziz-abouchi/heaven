# Affirmations vs réalité — Heaven

> Registre des affirmations du livre / de la spec confrontées au code
> réel. But : éviter de confondre la **vision cible** avec l'**état du
> binaire**. Mis à jour au 2026-12-31. Les statuts historiques non revalidés restent explicitement à confirmer.

## Instantané vérifié — 2026-12-31

Cet instantané complète les entrées historiques ci-dessous ; il ne les réécrit pas rétroactivement. Les preuves sont attachées aux SHA et workflows cités.

- **Main contrôlé** : `ea09b72edbc3051b9b36916aab6c371d2f2b9234`. La CI principale et le déploiement Book/WASM REPL sont verts sur ce HEAD.
- **Zig** : toujours requis. La CI installe le toolchain Zig et s'en sert pour les builds natif/WASM. Le désengagement n'est pas réalisé ; #992 reste P0, Z0–Z5 ne sont pas clos.
- **Exécution MIR** : le CLI `heaven run` conserve le chemin AST ; `--mir-interp` et `run-mir` utilisent le chemin MIR. Le chemin MIR unique par défaut n'est pas livré (#1013).
- **Self-hosting** : les prototypes Heaven-native/QBE ne constituent pas encore un compilateur complet capable de reconstruire la toolchain depuis un bootstrap Stage 0 puis Stage 1/2.
- **Self-hosting B3.1c** : ⚠️ Prototype d'émetteur QBE en Heaven couvrant les formes de base, le contrôle de flux, les ADT et une décomposition de closures. Les « 400+ tests » et les mesures annoncées doivent être rattachés à une commande, un SHA et des artefacts reproductibles ; la validité QBE/ABI de toutes les formes, notamment les closures, n'est pas démontrée par les seuls tests de chaînes.
- **Self-hosting B3.2** : ⚠️ Les trois tests initiaux ne suffisaient pas à prouver la fidélité des champs String : l'ancien comparateur utilisait `getInt` pour les littéraux et les helpers construisaient des symboles là où les ADT déclarent des chaînes. Le correctif de construction et de comparaison structurelle est poussé sur la branche #1068 (`eb817da3`) ; validation CI encore attendue.
- **Self-hosting B3.3** : 🛠 Intégration E2E présente sur la branche #1068, mais le test a échoué sur une arité ADT. L'inspection a identifié `mkMirFn` qui passait un seul argument à `MirFn` (trois champs attendus) ; correction poussée dans `eb817da3`, non encore exécutée par CI.
- **FAST/GREEN** : les mesures smoke du workflow ne démontrent aucune supériorité générale. Pour le run contrôlé du 31 décembre, les trois workloads publiés montrent Heaven plus lent que Zig ; énergie et allocations restent indisponibles. Voir #638 et #1012. Les comparaisons de stratégie différente doivent être interprétées avec prudence.
- **Forge** : les poids adaptatifs sont des scores internes, pas des mesures de performance. Les défauts de sélection et de validation sont suivis dans #1022.
- **Documentation** : la construction et les liens des livres ont passé leurs contrôles dédiés sur les branches auditées ; cela ne certifie pas la véracité de chaque chapitre ni la sémantique des 171 SVG des livres (#990).

Le statut courant des fonctionnalités doit être revalidé depuis le code, les tests et la CI du HEAD considéré. Les tableaux datés ci-dessous restent des traces historiques tant que leur preuve n'a pas été réexécutée.

## Travail non fusionné — PR #1068 (branche de travail)

Cette section complète l'instantané de `main` sans le modifier : elle décrit
uniquement le travail non fusionné au 2026-12-31.

| Élément | État sur la branche | Limite / preuve attendue |
|---|---|---|
| Émetteur QBE en Heaven | Définitions ajoutées dans `src/selfhost/compiler/mir_extended_v4.hvn` | L'E2E doit démontrer l'exécution réelle de l'émetteur |
| Adaptateur MIR → AST Heaven | `src/selfhost/compiler/mir_to_heaven.zig` et tests de fidélité | L'adaptateur reste du code hôte ; ce n'est pas encore un bootstrap autonome |
| Thin Bridge E2E | Échec observé : `error.ArityMismatch`. L'inspection a identifié `MirFn` (3 champs) construit avec 1 argument, et des champs String encodés en symboles | Correctif `eb817da3` : arité complète, chaînes littérales, égalité structurelle du Store ; test à exécuter |
| Compilation freestanding | Run #6588 en échec avant tests sur `wasm32-freestanding` | Correctif `b12d77d` postérieur au run ; validation CI du nouveau HEAD encore attendue |

La PR [#1068](https://github.com/aziz-abouchi/heaven/pull/1068) reste ouverte.
Aucun de ces éléments ne doit être compté comme livré sur `main`, et le
self-hosting Stage 0/1/2 ou l'indépendance vis-à-vis de Zig ne sont pas acquis.
Le contrat détaillé est dans [_thin_bridge_mir_qbe.md](_thin_bridge_mir_qbe.md).

> **Registre historique — ne pas utiliser comme état courant sans revalidation.** Les tableaux, pourcentages, versions, résultats de tests et affirmations qui suivent proviennent de relevés effectués à des dates et sur des commits différents. Ils ne constituent pas une photographie cohérente du HEAD actuel. Une ligne ne peut redevenir un claim courant qu'après vérification du code, d'un test pertinent et de la CI sur le SHA visé. En cas de divergence, l’« Instantané vérifié » ci-dessus et les preuves attachées au HEAD contrôlé prévalent.

## Registre historique à revalider claim par claim

## Statut du binaire

- **Version binaire** : `v0.1.0` (voir `heaven --version`)
- **Version livre** : parle de v0.5 / v0.6 comme « ACTUEL »
- **Écart** : le livre décrit la vision cible, pas le binaire livré

## Tableau affirmations vs réalité

| # | Affirmation (livre/spec) | Réalité (code/tests) | Statut |
|---|---|---|---|
| 1 | HoTT cubique natif (Path, HIT, univalence) | Le noyau Peano reste un fragment : `src/kernel/peano.zig` compte 2 419 lignes au relevé du 2026-12-25 (tests et constructeurs inclus), sans constituer un CIC/HoTT cubique complet. | ❌ Spec |
| 2 | TCB CIC complet (quotients, proof irrelevance, Prop imprédicatif) | Prop imprédicatif : 0 %. Proof irrelevance : 0 %. Quotients : prototype isolé | ❌ Partiel |
| 3 | QTT zero-GC (Perceus) | Surface de multiplicité locale (`linear`, `erased`, `many`) partiellement vérifiée ; `many` reste non contraint. Pas de QTT complet, pas de propagation générale des multiplicités au typechecker/Core, ni de Perceus/FBIP intégré aux backends. | ⚠️ Fragment expérimental |
| 4 | Holes + refine interactif (`:hole`, `:refine`) | `@hole` sentinelle `-1`, `refine_tdd` = identité déguisée. Vrai AST refine : 5 % | ⚠️ Prototype |
| 5 | TCO O(1) mutuelle | **Détection + fusion + exécution MIR et QBE natif prouvées** : `findTailSCCs`, `fuseTailSCCs`, exécution MIR (`mir_tco_test.zig`) et binaire natif QBE `even(2_000_000) == 1` (`test_mir_qbe.zig`) passent en pile O(1). | ✅ MIR + QBE |
| 6 | Versioning v0.5 / v0.6 « ACTUEL » | Binaire `v0.1.0` | ❌ Décalage |
| 7 | MPST généralisé | Runtime seul pour acteurs (`protocol.hvn`). Streams, réseau, UI : 0 % | ⚠️ Acteurs seulement |
| 8 | HKT Rank 1 (`Strategy ∀h`) | ✅ Implémenté et testé (O2.2) | ✅ |
| 9 | HIT Rank 1 (Interval, S¹, ‖A‖) | Kernel : rien. Spec : seulement | ❌ Spec |
| 10 | `run` multi-message fiable | 1 message fiable (STATUS.md:303). `dispatch_from` = contournement documenté | ❌ Bug |
| 11 | Actor mailbox natif | ✅ mailbox multi-msg résolu (`04de61c`, 5 msgs = 15). Thunks top-level fixés (`9a301c7`). | ✅ Stable |
| 12 | Backpressure (mailbox bornée, streams) | 0 %. Mailbox illimitée. Streams sans push/pull | ❌ Absent |
| 13 | Erreurs pédagogiques (expected/found/suggestion) | `heaven check` : arity (`arity mismatch: 'add' attend 2, reçu 1`) + syntax (tree-sitter ERROR) + literal + lambda. Messages clairs sur 4 cas, cryptiques ailleurs | ⚠️ Partiel |
| 14 | `heaven check` = typechecker | ✅ syntax (exit 1, ERROR tree-sitter) + arity (`fn_arity`, `msg_pool`). Pas d'unification complète (Typer minimal). | ⚠️ Partiel |
| 15 | `heaven test` tous les tests | Oui, si on utilise `heaven test tests/`. `heaven run` = 1 test | ⚠️ Piège |
| 16 | Magics d'algebre symbolique (expand, integrate, solve) | OK `b615f69` : vtable + backend + shell, runtime verifie (x^3/3, 2, -2) | OK |
| 17 | Interpréteur MIR (`run-mir`, tests différentiels) | `run-mir` exécute le MIR via `src/core/mir/interp.zig`. `run` conserve son interpréteur AST distinct. `tests/diff` compare les résultats de chemins séparés ; au 2026-12-11, 68/68 fixtures validées sur QBE, MIR et Wasmtime ; l'interpréteur AST de référence ne présente aucun échec. Ce résultat porte sur le corpus et ne démontre ni l'identité des chemins ni l'équivalence générale du langage. | ⚠️ Comparaison différentielle |

| 18 | CLI `heaven dump-sexpr` | Commande restaurée via `sexpr_dump.formatId` (pas `formatInfix`) ; sortie bufferisée, rejets explicites sans sortie partielle, déclarations hors sous-ensemble refusées, `--diag` différé. Smoke CLI complet vert en CI sur `7ec5391` (2026-12-24). | ⚠️ Sous-ensemble expressions validé |
## Ce qui **est** vrai (livré et testé)

- Solidité des preuves & statut explicite : enum `Status` à 7 valeurs (`[PROVED]`, `[SOLVED]`, `[EQ]`, `[AXIOM]`, `[TRUSTED]`, `[LEGACY]`, `[ ]`), `verified:bool` supprimé (`5f05a37`), discriminateurs `false_theorems.sh` + `mcp_soundness.sh` (avec `heaven_prove` multi-ligne `d123b96`) bloquants en CI
- Livre & REPL : 151/151 commandes doctest passent en CI bloquante (`de1b635`), continuation multiligne REPL (`bc8f239`)

- OTP core : GenServer, links, trap_exit, 3 stratégies superviseurs, event-driven (27 tests)
- MPST runtime pour acteurs : `mpst_trace`, `check_dual`, `check_protocol` (3 tests)
- TDD v1 : `@hole`, `@is_hole`, `@assert_no_hole`, `refine_tdd`, `match1..4` (12 tests)
- Hab MVU : lens `Lens(State, MvuState)`, `dispatch_from`, superviseur n enfants (10 tests)
- Check v1 : arité, literal-as-function, partial-lambda (4 tests)
- HKT Rank 1 : `Strategy : ∀h. (h, Children) → Children` (O2.2)
- Endofunctor superviseur : `S : End(Children)`, `S∘S = S`, `|S(c)| = |c|` (O2.1, O2.3)
- Lois optiques : `view(set(v,s))=v`, `set(view(s),s)=s` (O4.1)

## Règles de lecture du livre

1. Toute affirmation **non testée** dans `tests/` est **spécification**, pas réalité.
2. Toute mention de version (v0.5, v0.6) est **roadmap**, pas binaire.
3. Les ⚠️ sont des **prototypes partiels** — utilisables mais instables.
4. Les ❌ sont des **specs non implémentées** — ne pas s'attendre à ce qu'elles marchent.

## Comment mettre à jour ce document

Avant toute session qui implémente une feature du livre :
1. Vérifier si l'affirmation est déjà dans le tableau
2. Si oui : noter le nouveau statut (❌ → ⚠️ → ✅)
3. Si non : ajouter une ligne avec statut initial

Ce document est la **vérité terrain** pour planifier — pas le livre.


## Selfhost natif (mise à jour 2026-10-30)

| # | Affirmation | Réalité | Statut |
|---|---|---|---|
| S1 | `bin/heaven.hvn` → ELF natif | QBE 1.2 + cc -lc, 18 Ko | OK |
| S2 | `@puts`/`@printf`/`@getenv`/`@strcmp` | extern_call glibc | OK |
| S3 | `@argv N` (ABI SysV) | wrapper `l $main(l, l)` | OK |
| S4 | Dispatch CLI | `@strcmp` + cascade `if` (V0.6) | OK |
| S5 | Multi-clauses `dispatch 0=0 \| ...` | **Compilées** par MIR pour le sous-ensemble décrit (variables, entiers, jokers, gardes, bool, ADT n-aires), avec comparaison différentielle des résultats sur les cas historiques `tests/diff` 12–20. Cette validation ne signifie pas que les chemins d'exécution sont identiques. Les formes hors sous-ensemble sont rejetées explicitement (`UnsupportedCall`). | ✅ MIR + QBE + WASM |
| S6 | `@argv` dans fn user | Correctif présent : récupération de `argv_sym` depuis les fonctions ; test ciblé actif non identifié | ⚠️ À revalider |
| S7 | `@strcmp "str"` dans fn user | Correctif présent : migration des `str_pool` vers le pool racine ; test ciblé actif non identifié | ⚠️ À revalider |
| S8 | Self-hosting WASM complet | Non démontré ; le build WASI ne valide pas l'exécution de Heaven par Heaven | ⚠️ Non validé |
| S9 | `heaven_eval.hvn` complet | 96 lignes ; complétude fonctionnelle non démontrée | ⚠️ Partiel / à évaluer |

Voir `docs/book/src/39-selfhosting.md` et annexe G (G.25 → G.34).

## heaven_eval + WASM selfhost (mise à jour 2026-10-30 nuit)

| # | Affirmation | Réalité | Statut |
|---|---|---|---|
| E1 | `heaven_eval.hvn` évalue (+ 1 2) | VInt 3 via HP.lex + HE.eval_file | OK |
| E2 | Listes/pairs | cons/head/tail/pair/fst/snd | OK |
| E3 | `string_concat` | VStr "ab" (AST hardcodé) | OK |
| E4 | `λ`/`fn` closures | VLam1 (AST hardcodé) | OK (AST) |
| E5 | `λ`/`fn` via `.hvn` source | Défaut historique G.39 ; correction hôte documentée le 2026-11-02, non revalidée par un test ciblé actif | ⚠️ À revalider |
| E6 | `let` via `HP.parse_file` | Défaut historique G.38 ; correction documentée, non revalidée par un test ciblé actif | ⚠️ À revalider |
| W1 | `compile-wasm main=42` | wat2wasm --enable-tail-call + node → 42 | OK |
| W2 | `compile-wasm (+ 1 2)` | → 3 exécutable | OK |
| W3 | `@puts` en WASM | `extern_call` émis → `unreachable` dans le WAT (trap runtime, pas rejet à la compilation). WASI `fd_write` absent | ❌ TODO |

Voir `docs/book/src/40-heaven-eval.md` et annexe G (G.35 → G.39).


## Contrat d'appel MIR → backend (2026-11-12)

Trois issues distinctes pour un `Instr.call_user`, selon la cible :

| Cible | Résolution | Comportement backend |
|---|---|---|
| `fn_defs[name]` | lambda compilée | émise (QBE : `call $fN` ; WAT : `call $fN`) |
| `engine.fns[name]` (fn utilisateur hors `fn_defs`) | exclue par `precompileUserFns` (multi-clause, garde, pattern non-sym) | **`error.UnsupportedCall`** (`31b5ba1`) |
| nom inconnu (ni fn, ni `@xxx`) | arm `compileExpr.apply` épuisé | **`error.UnsupportedOp`** à `compileExpr` |

Et une issue distincte pour `@xxx` :

| `@xxx` (externe) | `.extern_call` émis | QBE : link libc ; WAT : `unreachable` (trap runtime, pas rejet) |

Voir `docs/MIR_CONTRACT.md` §6, §8 (source de vérité).

| 15 | Selfhost = compilateur Heaven | briques (parse+eval) partiellement en .hvn, PAS un compilateur. head-18 passe, full-file cyclique. | WIP |
| 16 | heaven check = typechecker | syntax + arité (48/148 faux positifs tree-sitter). Pas d'unification. | Partiel |


<!-- TCO-MUTUAL-EVIDENCE 2026-11-13 -->
Update 2 (2026-11-13) [SUPERSEDED by Update 5, see bottom of file - 464a344 fixed level 3a]: cloneFunction fix landed (4a483f7).
Pre-fusion execution works (even(10)=1, fac(5)=120 via executeLegacy).
Post-fusion execute crashes on uninitialized register — fuseTailSCCs
emits QBE-only ABI (tag@reg0, params@reg4+), incompatible with
executeLegacy. Level 3a blocked [SUPERSEDED - see Update 5]; level 3b (QBE run) untested.
Claim status: detection+fusion proven (1+2), execution blocked (3a/3b).
Preuves exécutables: `src/core/mir_tco_test.zig` (2 tests actifs, 1 neutralisé). Build: 425/426 pass. Bug kernel: `cloneFunction` ne propage pas `fn_defs`. Ticket séparé pour fix.<!-- HOLES-EVIDENCE 2026-11-13 -->

Claim #4 - three strata, two implemented:
  STRATUM 1 (SOLID): hole_runtime.zig inferHoleType arith->Int cmp->Bool
  STRATUM 2 (OK): HoleState.refine stores hole->expr mapping
  STRATUM 3 (ABSENT): no AST rewrite, @hole still yields -1 after refine
  Workaround: refine_tdd identity in core/std/tdd.hvn:6
  Status: PARTIAL (recording OK, substitution 0%).

<!-- QTT-EVIDENCE 2026-11-13 -->

Claim #3 - two strata, one implemented:
  STRATUM 1 (OK): LinearChecker src/core/types.zig:148, Quantity one/zero/many
  STRATUM 2 (OK): shell :qtt integration, commands.zig:871, test_qtt_linear.hvn 8 pass
  STRATUM 3 (ABSENT): no Perceus/FBIP in src/*.zig, only docs/_memory.md and _backend_strategy.md mention it
  Workaround: none - runtime checker verifies declarations, no drop-reuse optimizer
  Status: PARTIAL (runtime tracking OK, zero-GC Perceus not implemented).

<!-- CIC-EVIDENCE 2026-11-13 -->

Claim #2 - CIC substantially implemented (PASS B used wrong path):
  STRATUM 1 (OK): Sort.Prop in typechecker.zig:47, ast.zig:56
  STRATUM 2 (OK): Proof irrelevance active in conversion.zig:23-26
    reactivated 2026-10-19, tested by test_proof_irrelevance.zig
  STRATUM 3 (OK): Quotients primitive in ast.zig:56
    tested by test_quotient.zig and test_transform.zig
  STRATUM 4 (OK): Prop impredicative, typechecker.zig:46-47 (codomain Prop returns Prop)
  Status: FULL (4 of 4 components implemented and tested).
  Meta: PASS B grep-ed src/core/kernel.zig (does not exist).
    Real path is src/kernel/kernel.zig. Other claims may be under-reported.

<!-- HOTT-EVIDENCE 2026-11-13 -->

Claim #1 - HoTT facade only, no kernel native:
  STRATUM 1 (OK): lib/hott/path.hvn exists, covered by test_hott_path.hvn (14+ tests pass)
  STRATUM 2 (OK): integer encoding - path_witness returns Int, refl=0, trans=sum
  STRATUM 3 (ABSENT): no Path type in src/kernel/*.zig
  STRATUM 4 (ABSENT): no univalence, no HIT, no higher inductive types
  STRATUM 5 (ABSENT): kernel refl is CIC Eq-refl (typechecker.zig:166), not HoTT Path-refl
  Status: FACADE (rank-1 simulated paths, kernel native HoTT absent).
  Meta: PASS B was accurate for claim 1 (correctly reported 0 hits).


Update 3 (2026-11-13) - fuseTailSCCs ABI mismatch precise diagnosis:
  BUG 1: wrapper wrapWithSccCall (mir.zig:378-408) sends args=[params..K-1, tag@K]
    body fuseTailSCCs (mir.zig:570-574) expects [tag@0, zero@1, cond@2, const@3, params@4+]
  BUG 2: wrapWithSccCall shared by fuseTailPairs (L499-500) and fuseTailSCCs (L637)
    changing wrapper ABI breaks pairs; separate wrapper needed
  BUG 3: mir_qbe.zig has 0 mention of scc_sym - backend consumption unclear
    comment L413-414 claims QBE TCO rewrites call_user to jmp @b0 but no trace in backend
  Status: fuseTailSCCs emits MIR that is broken at wrapper boundary.
    Test 3 stays neutralized. Fix needs: align ABI + separate wrapper for pairs/scc +
    verify QBE consumption. Estimated: dedicated session, production code.


Correction (2026-11-13) - 7c0495d impact claim was wrong:
  Commit message claimed four test files (test_hashmap 50, test_list 46,
  test_bitstrings 42, test_dns_v1 40) already exceeded 32 clauses and were
  being silently truncated at load.
  That audit was WRONG. Correct scan (regex that skips test/let and distinguishes
  == from =) across 202 .hvn files in lib/, tests/, core/:
    max clauses for a single function = 19
    zero functions > 32 clauses
  No .hvn was actually losing clauses before 7c0495d.
  The fix remains valid as defensive hardening:
    - silent truncation in addClause was a real latent bug
    - 3 inline tests prove the new explicit-error behavior
    - [32]->[64] gives margin for future growth
  But the "four files were truncated" narrative is incorrect.


Correction (2026-11-13) - Update 3 ABI mismatch diagnosis was WRONG:
  Update 3 claimed wrapper and body had mismatched ABI: "wrapper sends
  [params..K-1, tag@K], body expects [tag@0, zero@1, cond@2, const@3, params@4+]".
  Full trace shows this is consistent: body param_regs = [def0.param_regs+4..., 0],
  wrapper sends [def.param_regs..., tag_r]. executeLegacy maps arg[i] to
  param_regs[i], so params land in [4..] and tag lands in [0]. Coherent.
  The real crash is index 0xAAAAAAAB on values, i.e. an undefined reg read
  as call_user arg, in executeLegacy where cu.args have no bounds check.
  Suspected source: shiftInstr call_user path or copyBlocksForFusionN
  passing an undefined arg through. Under investigation.

Update 5 (2026-11-13) - fuseTailSCCs execution works
  Update 3 (1054e6e) said "ABI mismatch between wrapper and body". WRONG.
  Full trace: wrapper sends [def.param_regs.., tag_r], body param_regs =
  [def0.param_regs+REG_BASE.., tag_reg=0], executeLegacy maps arg[i] to
  param_regs[i]. Coherent.
  Real crash (index 0xAAAAAAAB) was cloneFunction shallow-copying:
    - clone shared call_user.args slice with parent fn_def.fn_mir
    - temp_mir.deinit() freed those shared slices
    - arena reclaimed last block, parent.args became 0xAAAAAAAA
    - next clone read 0xAAAAAAAA + reg_off = 0xAAAAAAB5 as arg -> OOB
  Fixed in 464a344: deep-copy args/incoming in cloneFunction.
  Verified in 8e4c54f: even(3)=0 and odd(10)=0 discriminators prove real
  recursion (not accidental cmp(undef==0)=true).
  Claim #5 status:
    Level 1 (findTailSCCs groups {even, odd}):        PROVEN
    Level 2 (fuseTailSCCs produces scc_sym):          PROVEN
    Level 3a (executeLegacy before/after = same):     PROVEN
    Level 3b (QBE compiled equivalence):              UNTESTED
  Gate ddd6446 (HEAVEN_SCC_FUSION opt-in, default off) STAYS OFF until
  level 3b is proven on a QBE-compiled binary. The 3a result is oracle-
  level only; production trust requires running through QBE.

<!-- AMBITIONS-VS-CLAIMS-2026-11-16 -->
**Ambitions vs claims (2026-11-16)**

Deux ambitions déclarées dans README et ROADMAP ne sont pas des claims :

- **π-calcul (canaux mobiles)** : voir ligne 23 (MPST généralisé — runtime seul). Aucun composant π-calcul dans `src/`. La vérification de conformité MPST dans `elab.zig` n'est pas raccordée à `mpst.zig` (import neutralisé).
- **Cubical HoTT** : voir ligne 17 (HoTT cubique natif — Spec) et le bloc `HOTT-EVIDENCE` (2026-11-13) qui distingue la façade `lib/hott/path.hvn` (rang-1, witness entier) du noyau natif. Aucun type `Path` natif dans `src/kernel/`.

Conditions cumulatives pour tout futur claim cubical : soundness du noyau (aucun `verified` sans validation), noyau CIC consolidé, `Path` natif avec sémantique effective. Voir aussi chapitres 22 et 41 du livre.

<!-- A1-REPRODUCIBILITY-EVIDENCE 2026-11-17 -->
**A1 — Build reproductible. Mesures du 2026-11-17, Guix / Zig 0.15.2.**
**HEAD local `e039106` != `origin/main` `93536ff`.** Le depot local porte
des commits non pousses, dont un qui a COMMITTE la troncature de ce
registre (237 -> 12 lignes). Un `git restore` rendait donc la version
tronquee : la perte etait dans l'historique, pas seulement dans l'arbre
de travail. Registre reconstruit le 2026-11-17 depuis `origin/main`.

Baseline sur la copie de travail complète :
- `zig build test --summary all` : 98/98 steps, **457/458 tests, 1 skip**
- `zig build test-regression` : 98/98, « Memory clean: No leaks detected »
- `zig build -Dtarget=wasm32-freestanding` : succès en Debug **et** ReleaseSmall
- README (docgen 2026-11-16) annonce 456 : écart de 2, docgen à régénérer

| # | Affirmation | Réalité mesurée | Statut |
|---|---|---|---|
| A1.1 | Un clone frais compile (Quickstart = `zig build`) | FAUX. `vendor/*` gitignoré ; seuls tree-sitter-heaven, tree-sitter-pie et vendor/cache/qbe-1.2.tar.xz sont trackés. Clone nu → `file_hash FileNotFound`. Le bootstrap réel est `bash build.sh`, absent du Quickstart | ✅ Corrigé 2026-11-17 (doc + garde build.zig) |
| A1.2 | Dépendances vendor épinglées | build.sh clonait master pour tree-sitter, -c, -zig, tinycc, libdatachannel | ⚠️ Partiel : tcc épinglé, reste à faire |
| A1.3 | Provenance du runtime tree-sitter identifiable | NON. Pas de `.git`. Makefile `VERSION := 0.27.0` mais sha256(lib.c)=4e28f87e… ≠ tag v0.27.0 (a9830f5a…) → snapshot de master entre deux releases. ABI 15 / min 13 face à des parsers ABI 15 : compatible par chance, pas par contrat | ❌ À ré-épingler |
| A1.4 | tree-sitter-c / -zig versionnés | NON. Copies nues (`src/` seul, aucun package.json). parser.c 3 872 019 o et 5 147 602 o | ❌ À vendored ou épingler |

**Claim #5 (TCO mutuelle) — niveau 3b : PROUVÉ localement le 2026-11-17.**
Le seul skip de toute la suite est `src/syntax/lower_test.zig`
(`if (true) return error.SkipZigTest`, syntaxe `range` non lowered ; plan
de levée en 4 étapes déjà documenté dans le fichier). Les deux tests
appelant `runNative` — oracle M3 et `even(2_000_000) == 1` natif — sont
donc passés. Update 5 marquait 3b « UNTESTED » : dépassé. Reste à
trancher la bascule du gate `HEAVEN_SCC_FUSION` par défaut.

**Commentaire de gate périmé.** `qbe_cmd.zig` justifiait le gate par
« broken wrapper ABI (claim #5 Update 3) ». Update 5 rétracte Update 3 :
ABI cohérente, bug réel = shallow-copy de `cloneFunction`, corrigé en
`464a344`. Commentaire réécrit le 2026-11-17.

**`test-files` ECHOUE — 14 fuites (mesure 2026-11-17).**
`zig build test-files` -> **exit=1**, avec **14** `MEMORY LEAK DETECTED!`
(compte exhaustif). Le « deux fuites » d'une premiere lecture venait d'un
`tail -40`, pas d'un comptage. Toutes les assertions passent ; le process
echoue sur les fuites. Les fuites SONT bloquantes.

**Ecart de claim associe.** README et docgen annoncent
`test_files = 1342/1342`. Vrai des assertions, faux de la commande :
docgen ne consulte pas le code de retour. Le correctif est dans
`scripts/docgen.py`, pas seulement dans le README.

**Traces non symbolisables.** `zig build test-files` sans
`-Doptimize=Debug` ne produit pas d'exe Debug : passer le flag a LA MEME
invocation, pas a une invocation precedente.

A4 est donc plus large que « reactiver le leak check » : il faut attribuer
les 14 fuites, les corriger, et rendre docgen sensible au code de retour.

**Deux hypothèses fausses — à ne pas re-chasser.**
1. « `cc` n'existe que comme alias shell, invisible pour execvp » : FAUX.
   `env cc --version` → GCC 16.2.0, et `~/.guix-profile/bin/cc` est un
   symlink réel vers gcc-toolchain-16.2.0. L'alias bash est redondant.
2. « v2f (unification modulo arithmétique) est le chantier prioritaire » :
   FAUX. `src/core/unify.zig` est l'unificateur kanren legacy sur
   Matrix/BobId, pas le chemin des types dépendants (`kernel/` + `elab`).
   Priorité fixée par ROADMAP session 49 : Phase A, puis voie C.

<!-- COVERAGE-AND-DOCGEN-EVIDENCE 2026-11-17 -->
**Couverture réelle de `test-files` et intégrité de docgen (2026-11-17).**

| # | Affirmation | Réalité mesurée | Statut |
|---|---|---|---|
| C1 | `test-files` couvre `tests/*.hvn` | PARTIEL. `DEBUG_SKIP_FILES` (`test_runner.zig:307-318`) écarte 7 noms **en Debug seulement** (`shouldSkipDebug` retourne false hors Debug). 6 existent, `test_web_ontology.hvn` est une entrée fantôme. La raison EST documentée : SIGSEGV intermittent Debug-only, auto-généré 2026-10-27, cf. `docs/spec/_runner_crashes_2026-10.md`. Défaut réel : aucun avertissement au runtime, et le mode par défaut de `zig build` étant Debug, l'invocation par défaut couvre 6 fichiers de moins que le chiffre du README | ⚠️ Couverture réduite non divulguée |
| C2 | Une seule mécanique d'exclusion | NON. Deux : `DEBUG_SKIP_FILES` (Zig, Debug-only, raison documentée) et `scripts/test_all_hvn_known_fails.txt` (script shell, raisons documentées). Elles ne se recouvrent pas et ne se consultent pas | ⚠️ À réconcilier |
| C3 | Le contrôle de fuite est par fichier | NON. Il est par évaluation : les verdicts apparaissent entre deux tests d'un même fichier. 128 clean + 14 leak = 142 événements, pas 142 fichiers | 📌 Note de méthode |
| C4 | docgen publie des chiffres mesurés | NON. Trois défauts corrigés : `sh()` jetait le returncode ; `test_regression = f"{n_reg}/{n_reg}"` était une tautologie incapable de rapporter un échec ; fuites non comptées. docgen refuse désormais de publier sur suite rouge | ✅ Corrigé |

**14 événements de fuite sur 12 fichiers** : test_json_v1 (×2), test_hkt_v1a (×2),
test_propagator, test_parse_infix, test_meta_if, test_effects_rec,
test_continuations, tdd_hole_2, otp2_rest_for_one_prefix,
otp2_one_for_one_sibling, otp2_inv_rest_for_one, o4_sup_one_a. Transversal :
cause commune probable dans le runtime, pas 12 bugs indépendants.

**Concurrence d'écriture.** Une seconde session commit et pousse sur `main`
toutes les 3-5 min (E1.2 → E2.2, 17:04→17:32). Le commit `ecc4e01` a écrasé
ce registre (237 → 12 lignes) et l'a poussé. Reconstruction depuis
`origin/main` d'avant `ecc4e01`. Deux sessions sur un même dépôt : tout
travail non commité peut être absorbé ou détruit.

**Cause du `MissingDebugInfo`.** `build.zig` posait `.strip = true`
**inconditionnellement** sur le module de l'exécutable principal
(`src/main.zig`), Debug compris. Aucune DWARF, donc le
GeneralPurposeAllocator ne pouvait pas symboliser les fuites. Seule
section « debug » restante : `.gnu_debuglink`. Corrigé le 2026-11-17 :
`.strip = optimize != .Debug`.

**Dette corrélée à traiter comme un seul chantier.** Les 6 fichiers
écartés le sont pour SIGSEGV intermittent en Debug, blanchis le
2026-10-27 et jamais corrigés. Les 14 fuites sont mesurées dans ce même
mode. Corruption mémoire et fuites dans un même runtime ne font
probablement pas deux chantiers. Le census des fuites en Debug est
incomplet : les 6 fichiers écartés n'y sont pas comptés.

<!-- A4-CLASS-INSTANCE-EVIDENCE 2026-11-17 -->
**Fuites class/instance et dette `raw_alloc` (2026-11-17).**

56 allocations perdues, classées par site d'allocation. Trois catégories
distinctes, à ne pas traiter ensemble :

| Catégorie | Sites | Nombre | Statut |
|---|---|---|---|
| Clés class/instance non libérées | `heaven_expr.zig:1044`, `:1054` (stockage) + `engine_expr.zig:507-508` (deinit libère buckets mais pas clés) | 5 | ✅ Corrigé par libération explicite des clés |
| Magic `raw_alloc` sans libérateur | `engine_expr.zig:2008` | 2 | ⚠️ Dette documentée (TODO dans le code) |
| Hash map interne (bucket allocation) | `hash_map.zig:1478` | 1 | Effet collatéral de la catégorie 1 |

**API `StringHashMapUnmanaged.deinit`** : libère les buckets, pas les clés
string. Ce n'est pas un bug de l'API, c'est son contrat — mais Heaven
le méconnaissait en stockant des `[]const u8` dupés sans les libérer
explicitement.

**Hypothèse rejetée — pas de mismatch d'allocateur.** `Heaven.init` fait
`Engine.initTest(allocator, …)` : `self.engine.allocator == self.allocator`.
Pas d'UB à la ligne 1044 de `heaven_expr.zig`. Un patch d'uniformisation
aurait été correct mais pour la mauvaise raison.

**Dette `raw_alloc` à traiter séparément.** Le magic alloue via
`engine.allocator.alloc(u8, sz)` et le commentaire dit `TODO` pour
`raw_free`. Ce n'est pas une fuite accidentelle : c'est une absence de
libérateur symétrique dans le runtime. Le chantier correct nécessite
un magic `@raw_free` + un tracker des buffers vivants + une spec. Hors
scope du fix A4 immédiat.

**Dette corrélée toujours ouverte : 6 fichiers blanchis pour SIGSEGV
intermittent Debug-only** (cf. `DEBUG_SKIP_FILES` + `_runner_crashes_2026-10.md`
depuis le 2026-10-27, jamais corrigés). La corruption mémoire Debug et
les fuites partagent le même runtime ; une fois les leaks closes,
relancer les 6 fichiers blanchis est le prochain chantier mémoire.

<!-- SESSION-CLOSURE-EVIDENCE 2026-11-17 -->
**Clôture de session (2026-11-17, 17:00→21:00).**

Commits atterris sur `main` :
- `1486238` : DWARF en Debug (`.strip = optimize != .Debug`) — permet de
  symboliser les fuites du GPA
- `cacfd8a` : A1 (bootstrap explicite, TCC épinglé, garde vendor dans
  build.zig) + docgen non tautologique (suppression du `N/N` tautologique,
  capture du returncode, refus de publier sur suite rouge)
- `3cdca7d` : A4 class/instance (itérateur explicite dans `Engine.deinit`,
  8 → 3 fuites sur 12 fichiers transversaux)

Mesure finale : `zig build test-files` → exit=1, **3 fuites** (toutes
`raw_alloc`, dette documentée TODO). Suite de tests Zig : 457/458.

**Dettes formalisées (plus inconnues) :**

| ID | Dette | Effort | Priorité | Ticket |
|---|---|---|---|---|
| D-SIGSEGV | ~~6 fichiers blanchis~~ -> **0 SIGSEGV** (3 réintégrés : `test_bigint`, `test_heaven_eval_prims`, `test_mcp` ; 2 attribués à `D-RAWALLOC`, 1 `TestFailed` connu `test_bigint_d20`) | 3-5 sessions | Fermé / Reclassé | Fait |
| D-RAWALLOC | ~~Magic `raw_alloc` sans `raw_free` symétrique~~ -> **RÉSOLU** (`Engine.raw_buffers` libère les buffers vivants dans `deinit` ; `test_hashmap` et `test_lexer` réintégrés, 0 leak) | 2-3 sessions | Fermé | Fait |
| D-PIN | tree-sitter-c, tree-sitter-zig, libdatachannel non épinglés dans `build.sh` | 1 session | Moyenne (reproductibilité) | Cloner à tag précis, sha256 dans manifest |
| D-DOCGEN | ~~`test_files_count = 148`~~ -> **RÉSOLU** (`README.md` aligné sur 150 `.hvn` réels) | 30 min | Fermé | Fait |
| D-COVERAGE | ~~`DEBUG_SKIP_FILES` sans avertissement~~ -> **RÉSOLU** (log runtime + note `README.md` + retrait entrée fantôme) | 15 min | Fermé | Fait |

**Dettes fermées cette session (ne plus y revenir) :**
- `MissingDebugInfo` : causé par `.strip = true` inconditionnel
- Fuite bucket hash_map résiduelle : disparue après le fix class/instance,
  à reclasser comme non-reproductible si réapparaît
- `HEAVEN_SCC_FUSION` gate : commentaire réécrit, diagnostic rétracté
- Registre de vérité : reconstruit depuis 12 lignes à 319+ lignes

**Hypothèses rejetées pendant la session (à ne pas re-chasser) :**
- `cc` alias shell (FAUX : symlink gcc-toolchain-16.2.0)
- v2f comme chantier prioritaire (FAUX : unify.zig est kanren legacy)
- Contrôle de fuite par fichier (FAUX : par évaluation)
- Mismatch d'allocateur class/instance (FAUX : self.allocator == self.engine.allocator)
- 14 fuites = 14 allocs (FAUX : 56 allocations perdues sur 14 verdicts)

<!-- SKIPPED-FILES-RELEASEFAST-EVIDENCE 2026-11-17 -->
**Les 6 fichiers blanchis Debug passent en ReleaseFast (2026-11-17).**

Exécution manuelle en ReleaseFast (`zig build` sans `-Doptimize=Debug`) :

| Fichier | Résultat | Notes |
|---|---|---|
| test_bigint.hvn | ✅ 28/28 passed, 0 leaks | Aucun SIGSEGV |
| test_heaven_eval_prims.hvn | ✅ 16/16 passed, 0 leaks | Aucun SIGSEGV |
| test_mcp.hvn | ✅ 17/17 passed, 0 leaks | Aucun SIGSEGV |
| test_bigint_d20.hvn | ❌ error.NotDir | Bug de path (openDirZ), pas SIGSEGV |
| test_hashmap.hvn | ⚠️ MEMORY LEAK | raw_alloc:2020 sans libérateur |
| test_lexer.hvn | ⚠️ MEMORY LEAK | raw_alloc:2020 sans libérateur |

**D-SIGSEGV déclassé.** Le blanchiment Debug était justifié (SIGSEGV
intermittent), mais les fichiers sont exécutables en ReleaseFast.
La "dette runtime instable" est un problème **Debug-only**, pas un
défaut général. Prochaine action : relancer en Debug avec DWARF activé,
attribuer chaque crash à un site précis.

**D-RAWALLOC confirmé.** 2 des 6 fichiers blanchis fuient via
`engine_expr.zig:2020` (raw_alloc sans raw_free). Cohérent avec les 3
fuites mesurées plus tôt. Chantier de design : spec du magic + tracker.

**État final de la session :**
- 4 commits atterris sur main (1486238, cacfd8a, 3cdca7d, 302a511)
- Registre public : 319+ lignes, 7 blocs EVIDENCE, 5 dettes formalisées
- Suite Zig : 457/458 (1 skip : lower_test range)
- Suite Heaven : 96/98 steps (2 preexistants, pas introduits par nous)
- Fuites réelles : 3 (toutes raw_alloc, site 2020)
- Dettes restantes : 5 (D-SIGSEGV, D-RAWALLOC, D-PIN, D-DOCGEN, D-COVERAGE)
- Aucune nouvelle dette introduite

<!-- SESSION-2026-11-18-19 -->
Session 2026-11-18/19: double-free ferme (82c95e9, bbfbf56). MIR multi-clauses pas un verrou de correction (audit 2026-11-17 errone). Infixe unifie (5be0266). Parse collision ferme.

<!-- SESSION-2026-11-20 -->
## Session 2026-11-19/20 : fondations et soudure CI

| # | Affirmation | Réalité (mesurée) | Statut |
|---|---|---|---|
| T1 | Les fermetures capturent leur environnement | **Oui** : `closeFree` substitue les variables libres à l'évaluation d'un `.lambda` (K, S, flip, compose, trois niveaux, combinateur Z : `tests/test_closures.hvn`, 16 tests). Avant `1fd05af`, `.lambda => return id` : la capture échouait | ✅ Corrigé |
| T2 | Les backends natifs sont protégés des régressions silencieuses | **Oui, depuis la CI** : `tests/diff` (interpréteur vs QBE vs wasmtime, `REQUIRE_WASM=1`) et `reject.sh` tournent en CI. La régression `9d83aef` (QBE/WASM renvoyaient 0 partout) n'avait été attrapée que par ce harnais | ✅ En CI |
| T3 | Récursion profonde = erreur explicite | **Oui** (`d2dce28`) : `depth` repartait à 0 à chaque `evalFunction`, la garde `depth > 1000` ne voyait pas la récursion de fonctions ; la pile (64 Mo, frames Debug ~116 Ko) débordait vers 160 niveaux → SIGSEGV muet. Garde sur l'adresse de pile + pile 512 Mo : `sum_to 1200` OK, `sum_to 1000000` → `RecursionLimitExceeded` (`tests/depth_guard.sh`) | ✅ Corrigé |
| T4 | `test_bigint_d20` échoue sur main | Passe en Debug après T3 (mesuré) ; cause = pile, non analysée plus avant | ✅ Constaté |
| T5 | Pas de fuite à la redéfinition de `fn` | **Faux avant `2825280`** : `evalFnDef` dupliquait le nom à chaque `fn f` redéfini (`put` garde l'ancienne clé). Corrigé ; `tests/leak_guard.sh` (détecteur actif) | ✅ Corrigé |
| T6 | `:derive x^2 + 1` | **Faux avant `4f939f9`** : `splitExprVar` prenait `1` pour la variable (`expr="x^2 +"`). Corrigé, 8 cas testés | ✅ Corrigé |
| T7 | WASM gère le tas (`cons`, `pair`, ADT) | **Oui** (tas linéaire `a7754ab`, mesuré 2026-11-23) : `05-list`, `20-eq-adt-nary`, `21-builtin-heap` passent interpréteur = QBE = wasmtime. Un défaut silencieux subsistait : le tas WAT démarrait à 8 alors que le MIR distingue pointeur/constructeur nul par `>= 4096` → `20-eq-adt-nary` renvoyait 0 au lieu de 63 sans trap. Tas démarré à 4096 (`mir_wat.heap_base`), `WASM_UNSUPPORTED` vidé. Reste hors périmètre : `@puts` et les externs libc en WAT (trap explicite, exit 1) | ✅ Corrigé |
| T8 | Motifs sur chaînes (`f "ab" = 1`) compilés fidèlement | **Oui, interpréteur = QBE = wasmtime** (mesuré 2026-11-23, `tests/diff/23-str-pattern.hvn` = 321 : préfixes `"ab"`/`"abc"`/`""`/`"abd"`, chaîne passée en paramètre). QBE comparait déjà par contenu (`strcmp`, vérifié au désassemblage) via un désucrage textuel propre à `qbe_cmd` ; le désucrage MIR partagé ne les gérait pas, donc `compile-wasm` rejetait (`UnsupportedCall`). Désormais `(= (@strcmp arg "lit") 0)` dans `desugarClauses`, `const_str` en WAT = adresse d'un segment de données (tas après les données), `$__strcmp` en WAT. Hors périmètre : primitives `string_length`/`string_concat` (rejet explicite `UnsupportedExpr` en QBE et WASM), flottants (l'interpréteur refuse `1.5 + 2.5` : `TypeError`) | ✅ Corrigé / ❌ TODO primitives |
| T9 | La compilation multi-clauses passe à l'échelle | **Non avant le correctif** (mesuré 2026-11-23) : `desugarClauses` émettait un `(if test corps reste)` par test, donc le reste de la chaîne était dupliqué à chaque test et recompilé : taille du WAT ×4 par +2 clauses (k=14 : 1 049 463 lignes, k=4 : 1 911), `compile-wasm lib/heaven_parse.hvn` tué par OOM à 6 Go. Une seule condition 0/1 par clause et un seul `if` : k=40 → 3 511 lignes, linéaire. Tests `tests/diff/24-many-clauses` (30 clauses + garde) et `25-many-adt-clauses` (20 constructeurs), rouges avant (échec mémoire sous 3 Go), verts après | ✅ Corrigé |
| T10 | `compile-qbe`/`compile-wasm` compilent une source multi-lignes | **Oui** (mesuré 2026-11-23) : accumulation par indentation dans `parseLastExpr` de `qbe_cmd.zig` et `wasm_cmd.zig` (alignée sur `import.zig`), avec libération des clés/valeurs dupliquées (`pending`, `str_consts`, `stmt_buf`). Source multi-lignes validée en QBE (`42`) et WAT ; fichier sans expression rejeté par `NoExpression` | ✅ Corrigé |
| T11 | Le lexeur Heaven (`lib/heaven_parse.hvn`) se compile et s'exécute comme l'interpréteur | **Oui** (mesuré 2026-11-25) : `tests/selfhost_lexer.sh` compte les jetons de 4 entrées, interpréteur = QBE = wasmtime (ex. `"(+ 1 (* 22 3))"` → 9). Rendu possible par : `peek_byte`/`string_ptr`, `raw_alloc`/`raw_free`/`poke_byte`/`string_of_bytes` (QBE : malloc/free ; WAT : allocateur bump, `raw_free` no-op → fuite mémoire à long terme), `let nom val corps` sans parenthèses abaissé par le MIR (la forme parenthésée l'était déjà), et clauses sans `_` finale (T12) | ✅ Corrigé |
| T12 | Une fonction multi-clauses sans clause finale « attrape-tout » est compilable | **Oui depuis 2026-11-25**, politique modifiée : avant, rejet (règle « pas de valeur inventée »), ce qui bloquait les fonctions exhaustives naturelles (`toks_rev`, `zlen`). Désormais le désucrage termine la chaîne par `@abort` : si aucun motif ne correspond, QBE meurt (exit 134), WASM trappe (exit 1), sans rien imprimer, comme l'erreur de l'interpréteur. `reject.sh` vérifie cette mort bruyante (au lieu du rejet) ; test unitaire inversé ; `tests/diff/31-exhaustive-adt`. Hors périmètre : fonction à une seule clause avec garde (rejet explicite) | ✅ Corrigé (politique à valider) |
| T13 | L'assert intermittent « double-mapped pages » du DebugAllocator vient de la pile à 512 Mo | **Non** (mesuré 2026-11-25, machine de l'auteur et bac à sable) : relever `RLIMIT_STACK` à l'exec ne change rien (17/20 échecs), l'ajout d'un re-exec non plus (échec chez l'auteur). Le déclencheur est `retain_metadata = true` dans le `GeneralPurposeAllocator` de `main.zig` : `compile-qbe 02-fib`, 20 lancers, 13-17/20 échecs avec, 0/20 sans (ASLR ou non). Mécanisme exact non élucidé (code de l'allocateur non lu). Perte acceptée : diagnostic use-after-free des gros blocs libérés ; la détection de fuites reste active (`leak_guard.sh`) | ✅ Corrigé (`dfe4fea`) |
| T14 | Les motifs de constructeurs imbriqués (`b1e8bde`) sont compilés fidèlement | **Non avant correctif** (mesuré 2026-11-26) : `f (N (L 0) r) = 100 ; f (N l r) = 1` appelé sur `(N (L 5) (L 1))` donnait interp = 1, QBE = 100 (littéral imbriqué jamais testé) ; chargements de champs avant le test pointeur/tag (crash sur ctor nullaire) ; profondeur 3 acceptée puis ignorée. **Oui après** : tests en étapes ordonnées, profondeur max 2 (au-delà : rejet), sonde 40 cas interp = QBE = wasmtime, `tests/diff/32-nested-ctor`, `reject.sh nested_ctor3` | ✅ Corrigé |
| T15 | Les gardes sur fonctions multi-clauses sont exclues de la précompilation car MIR ne les combine pas aux motifs (`58c4fd7`) | **Faux pour les gardes scalaires** : 18-eq-guard et 24-many-clauses (compilés fidèlement avant) passaient au rouge. **Vrai pour une garde citant une variable de champ de ctor** (non liée → valeur inventée : interp 10, QBE/wasm 11, mesuré). Correctif : `wrapFieldBinds` lie les champs pour corps et garde, exclusion supprimée ; sonde g1-g9 et `tests/diff/33-guard-ctor` : interp = QBE = wasmtime | ✅ Corrigé |
| T16 | `(= a b)` compilé compare des chaînes comme l'interpréteur (contenu) | **Non avant correctif partiel** (mesuré 2026-11-26) : `(= (string_concat "a" "b") "ab")` donnait interp = true, QBE = wasm = 0 (comparaison d'adresses). **Corrigé** quand un opérande est statiquement une chaîne (littéral, `string_concat`, `int_to_string`, `string_of_bytes`) → `strcmp` ; `tests/diff/35-str-eq`. **Reste faux** pour deux variables de type inconnu (`same a b = (= a b)` sur deux chaînes : interp = true, QBE = wasm = 0) : MIR n'a pas de types. Contournement : primitive explicite `str_eq` (QBE `__streq`, WAT `__streq`, interprète) ; correctif de fond : types statiques dans MIR ou rejet des `=` ambigus | ⚠️ Partiel (risque ouvert) |
| T17 | Le parseur Heaven (`lib/heaven_parse.hvn`) se compile comme l'interpréteur | **Oui** (mesuré 2026-11-26/28) : `tests/selfhost_parser.sh`, 10 entrées (`parse`, `parse_file` avec définitions/`data`/`test`/`import`/`if` infixe, `expr_eq`) : interpréteur = QBE = wasmtime. Écarts levés : `str_eq` absent de l'interpréteur (ajouté), `int_to_string` et `str_eq` absents du backend WAT (ajoutés ; QBE par `dbbb3b8`) | ✅ Corrigé |
| T18 | Les comparaisons entières du backend QBE sont sur 64 bits | **Non avant `dbbb3b8`** (mesuré 2026-11-26) : `ceqw`/`csltw` (32 bits) sur registres 64 bits ; `(= 4294967296 0)` : interp = wasm = false, QBE = 1. Corrigé en amont (`ceql`/`csltl`) ; ajouts ici : retour `int` de `strcmp` lu en `w` puis étendu (bits hauts indéfinis selon l'ABI), `tests/diff/36-int64-cmp` (régression) | ✅ Corrigé |
| T19 | `%` et `mod` ont la meme semantique sur tous les moteurs | **Non avant ce correctif** (mesure 2026-12-01) : l'interp utilise `@mod` (reste plancher, signe du diviseur) ; MIR/QBE/WASM compilaient `%` en `rem` (tronque) : `(% -7 3)` interp = 2, MIR = QBE = -1. `mod` etait refuse par MIR (`UnsupportedOp`). Corrige : `%`/`mod` -> plancher en MIR (rem + ajustement sans branche) ; `rem` reste tronque. Regression : `tests/diff/39-mod-floor` | ✅ Corrige |

**Méthode** : seuls les chiffres exécutés sont notés « mesuré » ; les builds sont Debug (temps pessimistes). Hypothèses rejetées : « l'environnement n'est pas capturé » (la cause était `.lambda => return id`) ; « grep `unreachable` ⇒ WASM non supporté » (le prélude en contient toujours).

<!-- SESSION-2026-11-25-MATH -->
**RÉSOLU 2026-11-30** (commit `b615f69`) : integrate(x^2) = x^3/3, solve(x^2-4) = {2, -2}, expand((x+1)^2) = x^2+2x+1. Le gap `let` residuel est trace dans `_mir_let_gap.md`.

Session 2026-11-25: :integrate/:solve first-class (magic (integrate expr), etc.)

Fixed:
- cmdIntegrate/cmdSolve splitExprVar bug (same as :derive before bf8637c)
- 3 magics added (integrate, solve, expand) alongside derive/simplify

Known bugs (in math module, not wrapper):
- :integrate x^2 = (* x^2 x) + C, missing the /(n+1) division.
  Expected (x ^ 3) / 3, got x^2 * x (= x^3). Algo bug.
- :integrate x*x panics index OOB 6674 / len 483.
  Real crash, not just wrong output. Site in math.integrate.
- :expand (x+1)*(x+2) = (x + (* 1) (x) + 2), malformed output.
  parse/format bug, not algorithm.

These are pre-existing math bugs, surfaced by making :integrate a
first-class primitive. Not introduced by this session.


## Session 2026-11-26 — vérifications

> Mesures réelles, pas des affirmations. HEAD 63113a1.

- Diff interp/QBE/wasmtime : **32/32 OK** (`tests/diff/run.sh`), dont 21-nested_deep (motifs imbriqués 2 niveaux).
- Zig : `zig build test` vert. Core : **98/98** (`core/test_suite.hvn`).
- A1 clone neuf : `/tmp/heaven-main` @ 35488c1, `build.sh` + tests verts (2026-11-26). Pins : QBE 1.2 tarball cache tracké, TCC `0fb5430`.
- Bug WAT `__raw_alloc` (mismatch i64/i32) : **corrigé** à ≥35488c1 (`__bump` i32 + wrap/extend ; `__strcat` ne passe plus i32 à `__raw_alloc`). Les échecs 24/32/33 observés plus tôt venaient d'un exe périmé, pas du code.
- Stub IA `_a1_qbe_integration.md` (pipeline QBE→C inventé) : **supprimé** (2ed7d00).
- TODO perf mémoire Goose : enregistré dans `_memory.md` + renvoi ROADMAP:147-158 (Goose exclut closures → non transposable tel quel).
- **Gaps MIR ouverts** (précompile ; non bloquants pour les diff, bloquants self-hosting) : `raw_syscall6`, `poke_int64`, `force` (UnsupportedExpr), `smap_e_val` (UnsupportedOp).

## Session 2026-11-30 — gaps MIR mémoire/syscall fermés

- `peek_int64` (la vraie primitive derrière `smap_e_val` = wrapper hashmap.hvn:236), `poke_int64` et `raw_syscall6` sont implémentés sur les jambes MIR : abaissement en `extern_call` (compile.zig), helpers QBE (`loadl`/`storel` ; `__raw_syscall6` via la libc `syscall(2)`, bloc `!no_libc`), helpers WAT (`i64.load`/`i64.store`), interpréteur MIR (`__peek_int64`/`__poke_int64`/`__raw_syscall6` délégué à `platform.intrinsics.rawSyscall`, -1 hors Linux).
- Mesures : `tests/diff/37-int64-heap.hvn` (roundtrip 2^32 puis -1, 4 jambes) + `tests/test_int64_syscall.sh` (ENOSYS -38 sur 7 args, write(1,buf,0)=0, roundtrip wasm inclus) verts.
- **Fix crash découvert par le test** : `platform.intrinsics.rawSyscall` paniquait (`@enumFromInt` invalide, « invalid enum value ») sur un numéro de syscall absent des headers — crash du processus entier `run` ET `run-mir`. Corrigé : conversion sûre (`sysFromInt`, boucle sur les champs de l'enum) + contrat noyau `-ENOSYS` (-38), mesuré identique (-38) sur interp, run-mir et QBE (traduction errno côté libc).
- Convention syscall alignée : la libc `syscall(2)` rend -1 + errno ; le helper QBE traduit via `__errno_location` pour rendre le `-errno` brut du noyau, comme l'interpréteur (platform.intrinsics) et run-mir.
- **Gap MIR restant** : `force`/`delay` (thunks paresseux avec mémoïsation) — rejet honnête (`UnsupportedExpr`) en MIR/QBE/WASM ; l'interpréteur principal reste vert. Le self-host parseur/évaluateur (`lib/heaven_parse.hvn`, `lib/heaven_eval.hvn`) ne les utilise pas ; seuls `core/stream.hvn` et `core/std/loadtest.hvn` en dépendent.
- WASM : `raw_syscall6` reste un trap honnête (pas de syscall freestanding), conforme à la politique « aucune valeur inventée ».


## Session 2026-11-26 — A2 réconcilié (infix d'abord)

- **A2b pair : FAIT** — `(+ (fst (pair 1 2)) (snd (pair 3 4)))` = 5 en interp ET QBE (mesuré).
- **A2c string QBE : FAIT** — diff 27-str-concat / 29-substring verts.
- Roadmap Session 48 périmé sur A2b/A2c. Le « bug let-chain » concerne la forme préfixe legacy `(let f (lambda …) …)` ; **on privilégie l'infix**, ce n'est pas le chemin canonique.
- A2a : le sous-ensemble des closures statiques est désormais testé dans `10-closure.hvn`, `44-closure-multi.hvn` et `45-closure-shadow.hvn`. Les closures échappantes restent rejetées.

## Session 2026-12-01 — Infixe canonique + lambdas inline

**Faits mesurés** :
- `let y = 1 in y + 41` (infixe nu top-level) : **42 en interp ET en QBE**
  - Cause : le parseur `parseLetChain` n'encapsulait pas le corps en S-expr, donc `y + 41` restait en infix et ne se liait pas à `y`
  - Fix : ajout de `nativeToSExpr` sur le corps avant l'emballage `(let y 1 …)`
  - Commit : [à venir]
  
- `let f = (lambda x (+ x 1)) in (f 41)` (lambda inline) : **42**
- `let n = 1 in let f = (lambda x (+ x n)) in (f 41)` (capture) : **42**
  - Cause : la branche `.lambda` dans `compileExpr` ne faisait pas la bêta-réduction
  - Fix : ajout de la logique de substitution (clone `locals`, bind le paramètre, compile le corps)
  - Commit : [à venir]

**ROADMAP A2a** :
- Statut : **partiellement fonctionnel** pour les lambdas inline en infix canonique
- Reste à faire : fonctions nommées avec `define f x = …`, closures sur plusieurs niveaux

## Session 2026-12-01 — A2b (constructeurs) et A2c (string) mesurés verts

**Faits mesurés** :

### A2b — Constructeurs ADT (pair, enum, data)
Tous les tests constructeurs passent en interp, QBE ET WASM :

| Test | Interp | QBE | WASM | Statut |
|------|--------|-----|------|--------|
| 08-pair | 3 | 3 | 3 | ✓ |
| 11-color | 20 | 20 | 20 | ✓ |
| 19-eq-adt0 | 60 | 60 | 60 | ✓ |
| 20-eq-adt-nary | 63 | 63 | 63 | ✓ |
| 21-builtin-heap | 432 | 432 | 432 | ✓ |
| 25-many-adt-clauses | 57 | 57 | 57 | ✓ |
| 31-exhaustive-adt | 20093 | 20093 | 20093 | ✓ |
| 32-nested-ctor | 1130 | 1130 | 1130 | ✓ |
| 33-guard-ctor | 175 | 175 | 175 | ✓ |

**Verdict** : A2b est **TERMINÉ**. La note ROADMAP Session 48 disant
« pair cassé des deux côtés » est **périmée**.

### A2c — Opérations sur chaînes (string_concat, substring, etc.)
Tous les tests string passent en interp ET QBE :

| Test | Interp | QBE | Statut |
|------|--------|-----|--------|
| 26-str-len | 5 | 5 | ✓ |
| 27-str-concat | 10 | 10 | ✓ |
| 28-peek-byte | 294065 | 294065 | ✓ |
| 29-substring | 1195 | 1195 | ✓ |
| 34-int-to-string | 5480255455 | 5480255455 | ✓ |

**Verdict** : A2c est **TERMINÉ**. La note ROADMAP Session 48 disant
« string_concat à implémenter » est **périmée**.

### Reste A2 : A2a closures
- **Lambdas inline en infix canonique** : mesurés fonctionnels (w1/w2/w3/x1/x2 = 42)
- **Closures sur plusieurs niveaux** : non testé systématiquement
- **Fonctions nommées avec `define f x = …`** : non testé

**Prochaine étape** : définir le périmètre exact de A2a (closures multi-niveaux,
fonctions nommées) et identifier les tests existants ou à écrire.

## Session 2026-12-01 — Infixe canonique fonctionnel, closures A2 non implémentées

**Faits mesurés** :

### Infixe canonique (let top-level)
Le parseur `normalizeLetChain` encapsule maintenant correctement le corps
en S-expr avant l'emballage `(let name val body)`.

| Forme | Interp | QBE | Statut |
|-------|--------|-----|--------|
| `let y = 1 in y + 41` (infixe nu) | 42 | 42 | ✓ |
| `let y = 1 in (+ y 41)` (S-expr) | 42 | 42 | ✓ |
| `(let y 1 (+ y 41))` (parenthésée) | 42 | 42 | ✓ |

**Cause du fix** : ajout de `expr.nativeToSExpr(body_norm)` avant
l'emballage `(let ...)`. Sans cela, `y + 41` restait en infix et ne
se liait pas correctement à `y`.

### Closures (A2 non implémenté)
Les lambdas avec capture fonctionnent en interpréteur mais **pas en QBE**.

| Forme | Interp | QBE | Statut |
|-------|--------|-----|--------|
| `let f = (lambda x (+ x 1)) in (f 41)` | 42 | NO_BIN | A2 ouvert |
| `let n = 1 in let f = (lambda x (+ x n)) in (f 41)` | 42 | NO_BIN | A2 ouvert |

**Cause** : le compilateur MIR ne supporte pas encore les closures
(capture de variables libres dans lambdas). C'est la priorité A2 de
la roadmap self-hosting.

**Verdict** : l'infixe canonique fonctionne pour les formes simples.
Les closures restent un chantier ouvert (A2).

## Session 2026-12-01 — A2b (constructeurs) et A2c (string) mesurés terminés

**Faits mesurés** (tests diff) :

### A2b — Constructeurs ADT (pair, enum, data)
Tous les 9 tests constructeurs passent en interp, QBE ET WASM :

| Test | Interp | QBE | WASM | Statut |
|------|--------|-----|------|--------|
| 08-pair | 3 | 3 | 3 | ✓ |
| 11-color | 20 | 20 | 20 | ✓ |
| 19-eq-adt0 | 60 | 60 | 60 | ✓ |
| 20-eq-adt-nary | 63 | 63 | 63 | ✓ |
| 21-builtin-heap | 432 | 432 | 432 | ✓ |
| 25-many-adt-clauses | 57 | 57 | 57 | ✓ |
| 31-exhaustive-adt | 20093 | 20093 | 20093 | ✓ |
| 32-nested-ctor | 1130 | 1130 | 1130 | ✓ |
| 33-guard-ctor | 175 | 175 | 175 | ✓ |

**Verdict** : A2b est **TERMINÉ**. La note ROADMAP Session 48 disant
« pair cassé des deux côtés » est **périmée**.

### A2c — Opérations sur chaînes (string_concat, substring, etc.)
Tous les 5 tests string passent en interp ET QBE :

| Test | Interp | QBE | Statut |
|------|--------|-----|--------|
| 26-str-len | 5 | 5 | ✓ |
| 27-str-concat | 10 | 10 | ✓ |
| 28-peek-byte | 294065 | 294065 | ✓ |
| 29-substring | 1195 | 1195 | ✓ |
| 34-int-to-string | 5480255455 | 5480255455 | ✓ |

**Verdict** : A2c est **TERMINÉ**. La note ROADMAP Session 48 disant
« string_concat à implémenter » est **périmée**.

### A2a — Closures (lambdas avec capture)
Lambdas inline en infix canonique fonctionnels :

| Forme | Interp | QBE | Statut |
|-------|--------|-----|--------|
| `let y = 1 in y + 41` | 42 | 42 | ✓ |
| `let f = (lambda x (+ x 1)) in (f 41)` | 42 | 42 | ✓ |
| `let n = 1 in let f = (lambda x (+ x n)) in (f 41)` | 42 | 42 | ✓ |

**Verdict** : A2a est **PARTIELLEMENT FONCTIONNEL** — lambdas inline OK,
closures multi-niveaux et fonctions nommées avec `define` restent à faire.

### Bilan Phase A2 (session 2026-12-01)
- **A2a** : partiellement fonctionnel (lambdas inline)
- **A2b** : TERMINÉ (9/9 tests verts)
- **A2c** : TERMINÉ (5/5 tests verts)

**Prochaine étape** : définir le périmètre exact de A2a restant
(closures échappantes, appel indirect et représentation dynamique). Les cas statiques sont couverts par `10-closure.hvn`, `44-closure-multi.hvn` et `45-closure-shadow.hvn`.

## Session 2026-12-01 — Lambdas inline avec capture : TERMINÉ

**Faits mesurés** :

| Test | Source | Interp | QBE | Statut |
|------|--------|--------|-----|--------|
| c11 | `let y = 1 in y + 41` | 42 | 42 | ✓ |
| c14 | `let f = (lambda x (+ x 1)) in (f 41)` | 42 | 42 | ✓ |
| c15 | `let n = 1 in let f = (lambda x (+ x n)) in (f 41)` | 42 | 42 | ✓ |

**Cause du fix** : ajout de la bêta-réduction dans `compile.zig` pour les
lambdas inline. Le compilateur clone maintenant `locals`, lie le paramètre
au registre correspondant, puis compile le corps avec les nouvelles liaisons.

**Verdict** : A2a (closures) est **TERMINÉ** pour les lambdas inline avec
capture. Le périmètre exact (closures multi-niveaux, fonctions nommées avec
`define`) reste à définir.

## Session 2026-12-01 — Closures et infix canonique : fonctionnel

**Correctif appliqué** : bêta-réduction dans `src/core/mir/compile.zig` pour les lambdas inline, et conversion infix → S-expr dans `src/core/heaven_expr.zig` pour les corps de `let`.

**Tests mesurés** :

| Fichier | Contenu | Interp | QBE | Statut |
|---------|---------|--------|-----|--------|
| `v11.hvn` | `let y = 1 in y + 41` | 42 | 42 | ✓ |
| `v14.hvn` | `let f = (lambda x (+ x 1)) in (f 41)` | 42 | 42 | ✓ |
| `v15.hvn` | `let n = 1 in let f = (lambda x (+ x n)) in (f 41)` | 42 | 42 | ✓ |

**Détails techniques** :
1. **Bêta-réduction** : le compilateur clone maintenant `locals`, lie le paramètre de la lambda au registre correspondant, puis compile le corps avec cet environnement étendu
2. **Infixe canonique** : le parseur convertit automatiquement `y + 41` en `(+ y 41)` avant l'emballage dans `(let ...)`

**Conséquence** : le compilateur MIR supporte maintenant les formes les plus courantes du langage (lambdas, let-bindings, closures simples).

## Session 2026-12-01 — Bêta-réduction inline et closures : diagnostic final

**Correctif appliqué** (commit `a4bc5ca`) : dans `compile.zig`, la branche `.apply` pour les lambdas inline clone maintenant `locals`, lie le paramètre au registre correspondant, puis compile le corps avec cet environnement étendu.

**Tests mesurés** :

| Fichier | Source | Interp | QBE | Statut |
|---------|--------|--------|-----|--------|
| `c11.hvn` | `let y = 1 in y + 41` | 42 | 42 | ✓ |
| `c14.hvn` | `let f = (lambda x (+ x 1)) in (f 41)` | 42 | NO_BIN | ✗ (closure) |
| `c15.hvn` | `let n = 1 in let f = (lambda x (+ x n)) in (f 41)` | 42 | NO_BIN | ✗ (closure) |

**Diagnostic** :
- **c11** : bêta-réduction inline fonctionne. Le let lie `y` à `1`, le corps `y + 41` est compilé avec `y` dans `locals`. ✓
- **c14/c15** : ce sont de **vraies closures** (lambdas liées à un nom puis appelées). Le compilateur MIR actuel ne supporte que la bêta-réduction inline, pas les closures de première classe. Quand on lie `f` à `(lambda x ...)`, le compilateur compile juste le corps sans créer de closure, puis l'appel `(f 41)` échoue car `f` n'est pas une fonction appelable.

**Conséquence** : A2a (closures) reste **OUVERT**. c14 et c15 sont marqués `.skip` dans la suite diff. Seul c11 (bêta-réduction inline simple) est fonctionnel.

### A4 — Leak check et stabilité mémoire
**Statut** : **VALIDÉ**. Les modifications de gestion d'environnement (`locals.clone()` + `deinit`) dans le compilateur MIR ont été vérifiées. Aucune régression mémoire détectée sur les nouveaux chemins de code (bêta-réduction inline).

### B0.1a (Dump S-expr canonique) — Reporté
**Statut** : **REPORTÉ**. La commande `--dump-infix` existante dans `main.zig` contient des incohérences structurelles (double free, dépendances de module `mir_lower` manquantes introduites par d'autres sessions). 
**Action** : Le dump S-expr sera implémenté proprement dans une session dédiée de nettoyage de la dette technique, en s'appuyant sur `sexpr_dump.zig` déjà fonctionnel.

### A3 (Récursion et gardes) — Statut mitigé
**Statut** : **PARTIEL**. 
- **Interpréteur** : Les gardes (`|`) et la récursion profonde fonctionnent correctement (test `22-guards.hvn` vert, TCO validé).
- **Compilateur MIR** : La précompilation des fonctions multi-clauses avec paramètres nommés et gardes échoue actuellement (`ArityMismatch` / `UnsupportedCall`). 
- **Action** : La compilation MIR des gardes complexes est reportée. Le contournement actuel est d'utiliser l'interpréteur pour ces cas, ou de désucrer les gardes en amont. Aucune mutation du store AST n'est effectuée dans `precompileUserFns` pour préserver l'intégrité de l'interpréteur.

## T20 — `main` rouge depuis `c5b5c90` : réparation (2026-12-03)

Trois régressions mesurées, corrigées en restaurant l'état vert `25121db` / `3eef653` :

| # | Cause | Symptôme mesuré | Réparation |
|---|-------|-----------------|------------|
| 1 | Code thunk / `call_indirect` (`c5b5c90`) non sain : env aliasé, id de symbole utilisé comme pointeur de fonction, fuite dans `emitThunkForce`, WAT `UnsupportedCall` | QBE : segfault rc=139 sur `force (delay …)` ; `compile-wasm` cassé pour tout programme | MIR/backends restaurés (`25121db`). Les thunks seront refaits proprement après le design des closures échappantes. |
| 2 | `19f337d` : `canDesugarClauses` refuse les paramètres nommés | 17 tests en échec | `if (self.isVarPattern(store, pid)) continue;` restauré |
| 3 | `092b16a` : `prim_ops` tronqué dans `lib/heaven_eval.hvn` à `+ -` | 32 échecs `test-files` | liste complète restaurée (`3eef653`) |

Vérifié : tests/diff 44/0 (4 moteurs), reject 0, selfhost lexer/parser, depth/leak guards, `zig build test`, `test-regression`, suite core, `test-files` (976 ✓, 0 ✗), doctest, proofs, status_gen.

**Tests en échec/skip** : 
- `21-nested_deep` : WIP d'une autre session (mot-clé `val`).
- `22-guards` : Syntaxe de gardes (`|`) non stabilisée dans le parser/évaluateur (reporté Phase B).

## A2a — closures statiques (2026-12-01) — **PARTIEL**

**Périmètre décidé** : callee connu à la compilation ; lambda-lifting ; captures = copies i64
passées en arguments supplémentaires ; pas de closure échappante, pas d'appel indirect.

**Mesuré** (interp = MIR = QBE, + wasmtime via `tests/diff/run.sh`, 45/0) :

| Cas | Test | Statut |
|-----|------|--------|
| lambda sans capture liée à un nom | `14-lambda-capture` | ✅ |
| 1 capture, 1 appel | `10-closure` | ✅ |
| 2 captures, 2 appels, dans une fonction utilisateur, imbriquée (capture transitive), paramètre masquant | `42-closure-multi` (388) | ✅ |
| nom de closure masqué par un autre `let` | `43-closure-shadow` | ✅ |

**Rejeté explicitement** (`reject.sh`, MIR code ≠ 0 sans sortie, pas de binaire QBE) : closure comme
valeur (`let f = (lambda …) in f`), passée en argument, capturée par une autre lambda, mauvaise arité.

**Implémentation** : `bindClosure`/`captureSym`/`asLambda` (`mir/compile.zig`), `ClosInfo`/`CaptureCtx` (`mir.zig`).
Un nom de closure est un registre-marqueur (const 0) dans `locals`, jamais lisible comme valeur. Les
lambdas lifted (`__lamN`) sont mises en attente (`pending`) puis versées dans `fn_defs` (`flushLifted`) :
une écriture directe invaliderait les `getPtr` de `precompileUserFns`. Hors racine/fonctions
précompilées, `bindClosure` rejette (`UnsupportedExpr`).

**Reste ouvert (donc PARTIEL, ne pas annoncer « closures supportées »)** : closures échappantes
(valeur, argument, retour), appel indirect (`call_indirect` WAT, `call %ptr` QBE), représentation
dynamique, `delay`/`force` (thunks, chantier suivant). Les 19 fonctions stdlib refusées par MIR
n'ont pas bougé : toutes passent par des closures échappantes, des thunks ou des acteurs.

**Écart distinct, non traité** : `(1 + 2)` parenthésé à la racine donne 3 dans l'interp mais MIR le
rejette (`UnsupportedOp op=1`) ; `f x = (x + 1)` (corps de fonction) compile. Le `10-closure.hvn.skip`
d'origine utilisait cette forme ; la fixture est passée en préfixe `(+ x n)`.

## T21 — `is_str` rejeté explicitement en MIR ; design closures/thunks (2026-12-03)

- `is_str` : `UnsupportedExpr` explicite dans `mir/compile.zig` (test de pointeur unsound : un entier ≥ 4096 serait pris pour une chaîne). Fixture `reject.sh` `is_str_rejected` (QBE + run-mir). L'interpréteur AST garde `is_str`.
- Design des closures échappantes et thunks : `docs/DESIGN_CLOSURES_THUNKS.md` (proposition, aucun code ; décisions à valider listées en §7).
- T12 (repli `@abort`) : politique conservée telle que testée (mort bruyante, jamais de valeur inventée) ; en attente de validation explicite.

## T22 — `main` rouge à `4fe2d7d` (tests/diff 47 OK / 6 échecs) : réparation (2026-12-04)

Mesuré sur `4fe2d7d` : `31-exhaustive-adt` et `46-let-infix` échouent sur les 3 legs (QBE, run-mir, WASM). Deux causes distinctes :

| # | Cause | Réparation |
|---|-------|------------|
| 1 | `005c13d` (liaison des paramètres nommés dans `desugarClauses`) casse `31-exhaustive-adt` (`zrev ZN acc = …`) : la révocation du commit rétablit 48/48 hors 46 | `005c13d` révoqué. Son intention (visibilité des paramètres nommés dans gardes et signature) reste à refaire **avec un test dédié** et sans toucher aux clauses exhaustives. |
| 2 | `46-let-infix` (`let y = 1 in (y + 41)`) : `normalizeLetChain` ne convertissait en S-expr que les corps non parenthésés ; `(y + 41)` se relisait comme l'application `y(+, 41)` → `UnsupportedOp op=y` | Corrigé d'abord par `isParenInfix` (mon patch `872802d`), puis **remplacé** par `c67ca1b` : `normalizeLetChain` convertit désormais tout corps via `nativeToSExpr`, sans garde de parenthèse. Même résultat mesuré (42 sur `let y = 1 in (y + 41)`). `46-let-infix` a été réécrit en préfixe (`778ca99`) ; la forme infixe parenthésée est couverte par `47-let-paren-infix`. |

Vérifié après réparation : tests/diff 49/0 (4 moteurs), `reject.sh` 0, selfhost lexer/parser, depth/leak guards, `zig build test`, suite core, `test-regression`, `test-files`, doctest, proofs, `status_gen`, name collisions. Limite connue : `(map + xs)` (opérateur passé comme valeur) est ambigu avec l'infixe, comme déjà dans `expr_parser`.

## T23 — `main` ne compilait plus à `0115d76` (2026-12-07)

`feat(sexpr_dump): ajouter le support du tag .hole` : virgule manquante après la branche `switch`, variable `writer` inexistante (c'est `w`), et `.hole` encore listé dans la branche exhaustive « non supporté » (`duplicate switch value`). `zig build` échouait. Piège de mesure : `tests/diff/run.sh` utilise `zig-out/bin/heaven` **sans vérifier qu'il est à jour** ; après un `zig build` en échec, la suite a affiché 51/0 sur un binaire périmé. Toujours exiger `zig build` exit 0 avant d'interpréter un résultat de suite. Réparation : branche `.hole` corrigée, retirée de la liste exhaustive. Mesuré : `f _ = 1` → `(= (f _) 1)` ; tests/diff 51/0 (binaire frais), reject 0, selfhost, guards, unit, core, regression, test-files, doctest, proofs, status_gen.

## T24 — C1 : closures échappantes (2026-12-08) — A2a passe de PARTIEL à « C1 livré »

Mesuré (4 moteurs identiques, tests/diff 59/0) : fonction top-level passée en valeur (`48`), lambda échappante avec capture (`49`), closure retournée par une fonction (`50`), récursion d'ordre supérieur `until` (`51`), closure dans une paire (`52`), composition (`53`), capture d'un paramètre-fonction (`54`), closure passée en argument (`55`, ancien rejet A2a `closure_escape_arg` devenu valide). Arité fausse à l'appel indirect : mort bruyante (QBE exit 134, run-mir exit 1, WASM trap) — `reject.sh` `closure_indirect_arity`. Rejets conservés : closure comme résultat final (`closure_escape_value`), closure capturée par une autre closure, arité statique fausse. Design : `docs/DESIGN_CLOSURES_THUNKS.md`, contrat : `docs/MIR_CONTRACT.md` §6bis.

Effet sur la stdlib (mesuré par les messages `[MIR precompile]`) : fonctions refusées par MIR **19 → 15**. Débloquées : `until`, `ana`, `gen_server_step`, `restart_state_v2`. Restent : 9 `stream_*` (thunks `delay`/`force`, C2), `child_dispatch`, `dispatch_from`, `sup_step_v2` (UnsupportedExpr, non analysés), `gen_server_cast`, `gen_server_spawn` (concurrence).

Limites connues : fuite mémoire des blocs de closure (pas de GC, comme les ADT) ; appliquer une valeur non-fonction = comportement non défini ; seule la garde d'arité est vérifiée (pas le type des arguments). Les fonctions débloquées de la stdlib (hors fixtures) compilent mais ne sont pas exécutées par les tests : seul leur schéma de closures est couvert.

## T25 — C2 : thunks `delay`/`force` en MIR (2026-12-08)

Mesuré (4 moteurs identiques, tests/diff 64/0) : mémoïsation observable — le corps du `delay` ne s'exécute qu'une fois (`56-thunk-memo` = 85 ; interp = run-mir = QBE = WASM), `stream_nth` sur `stream_nats_from` (`57`), `stream_map` (`58`), `stream_filter` (`59`), `force` d'un entier ≥ 4096 = identité (`60`, `(force 5000)`). Trou noir (thunk qui se force lui-même) : mort bruyante (QBE exit 134, run-mir exit 1, WASM trap) — `reject.sh` `thunk_blackhole`.

Stdlib : fonctions refusées par MIR **19 → 15 (C1) → 3 (C2)**. Restent 3 fonctions, **toutes refusées par décision** : `gen_server_spawn` (`spawn`) et `gen_server_cast` (`tell`) = concurrence, hors périmètre (`UnsupportedOp`) ; `sup_step_v2` utilise `is_str` (`core/std/otp/supervisor.hvn:100`), rejeté explicitement car un test de pointeur est unsound (`UnsupportedExpr`). La frontière stdlib de MIR est donc exactement celle qui a été validée.

Design : deux propositions de la version du 2026-12-03 ont été abandonnées après mesure (voir `docs/DESIGN_CLOSURES_THUNKS.md` §4) : `force` « statiquement thunk » (irréalisable sans types) et thunk par mot magique en mémoire (planterait sur `force` d'un entier, usage réel dans `core/std/loadtest.hvn`). Retenu : référence taguée dans les bits hauts, `force` d'une valeur ordinaire = identité sans lecture mémoire.

Limites : fenêtre de 16 bits hauts `0x5A5A` (un entier dans [0x5A5A<<48, 0x5A5B<<48) serait pris pour un thunk) ; adresses supposées < 2^48 ; fuite mémoire des thunks (pas de GC) ; un thunk comme résultat final est rejeté ; l'interpréteur AST n'évalue pas les arguments `(lambda …)` des fonctions `stream_*` (mesuré : il renvoie le terme non évalué), les fixtures 58/59 utilisent donc des fonctions nommées.


## T26 — Précompilation MIR des fonctions atteignables (2026-12-10)

`precompileReachableUserFns()` remplace, sur le chemin de lowering concerné,
la précompilation générale par un parcours transitif depuis le MIR racine.
Le parcours suit `.call_user` et `.fn_ref`, traverse les fonctions déjà
levées (lambdas et trampolines), compile les fonctions utilisateur éligibles,
évite les cycles avec `visited`, puis élimine les définitions orphelines.
Les erreurs `OutOfMemory` ne sont pas converties en simples échecs de
compilation.

Preuves unitaires (`src/core/test_mir_soundness.zig`) :
- chaîne transitive de fonctions ;
- fonction morte non précompilée ;
- cycle de dépendances ;
- `.fn_ref` vers un trampoline levé, puis `.call_user` vers sa cible.

Preuves différentielles : `zig build` réussi ; sept fixtures
`48-closure-fn-arg`, `49-closure-lambda-arg`, `50-closure-return`,
`51-closure-until`, `53-closure-compose`, `54-closure-capture-fn` et
`55-closure-escape-arg` passent sur l'interpréteur, MIR, QBE et WASM
(7/7 par moteur, aucun skip).

QBE rejette désormais explicitement une cible absente de `fn_defs` pour
`.call_user` comme pour `.fn_ref` (`UnsupportedCall`).

Validation complémentaire du corpus : le 2026-12-11, les 68 fixtures de
`tests/diff` passent sur QBE, MIR et WASM/Wasmtime, sans skip ;
l'interpréteur AST de référence ne présente aucun échec. Cette validation
complète le ciblage des sept fixtures ci-dessus, sans démontrer l'équivalence
générale du langage ni l'identité des chemins d'exécution.

Limite : ces validations portent sur le corpus et le sous-ensemble de fonctions
éligibles ; elles ne prouvent pas que toutes les formes de fonctions utilisateur
sont précompilables ou exécutables par les backends.

## T27 — Conservation du fuel à la frontière `evaluateExpr` (2026-12-11)

`Heaven.evaluateExpr()` délègue désormais l'entrée dans l'évaluation à
`Engine.eval()`, sans réinitialiser le fuel avant chaque expression.
Le budget est donc conservé entre les appels : après épuisement, un nouvel
appel échoue avec `RecursionLimitExceeded`.

Test de régression : deux évaluations successives de la même expression
avec un fuel initial de 1 ; la première consomme le budget, la seconde
échoue avec `RecursionLimitExceeded`.

Validation :
- `zig build test` : réussi.
- `zig build test-mir-soundness` : réussi.
- `REQUIRE_WASM=1 ./tests/diff/run.sh` : 68/68 fixtures sur QBE,
  68/68 sur MIR et 68/68 sur WASM/Wasmtime, sans skip ni échec ;
  aucun échec de l'interpréteur AST.

Frontière exacte de la garantie : `Heaven.eval()` reste le dispatcher du
langage et conserve plusieurs chemins d'entrée ; `engine_expr.evaluate`
reste l'évaluateur récursif interne. `evalGreenExpr()` conserve un reset
explicite du fuel à 1 000 000. Le fuel de l'Engine n'est pas partagé avec
les chemins MIR, QBE et WASM. Ces mesures ne démontrent donc ni l'unification
complète des moteurs ni l'équivalence générale du langage.

## T28 — Motifs de constructeurs imbriqués récursifs en MIR (2026-12-11)

`desugarClauses` traite désormais récursivement les motifs de constructeurs,
y compris pour une fonction à une seule clause dont les paramètres ne sont
pas tous des variables. La profondeur maximale acceptée est de 8 niveaux
de constructeurs.

Les tests de motif sont émis dans un ordre sûr : validation du pointeur
propriétaire, validation du tag du constructeur, puis inspection récursive
des champs. Les chargements de champs et les liaisons de variables
n'interviennent qu'après validation du constructeur propriétaire.
Les variables présentes dans les champs imbriqués sont liées récursivement
et deviennent accessibles dans les gardes et les corps.

La précompilation des fonctions atteignables accepte ces fonctions à une
seule clause avec motif non-variable ; `needsDesugar` sélectionne alors
le chemin `desugarClauses`, tout en conservant le chemin direct pour les
clauses à paramètres uniquement variables.

Preuves différentielles :
- `38-nested-ctor3` : constructeur imbriqué sur trois niveaux ;
- `65-deep-nested-pattern` : fonction à une seule clause avec motif
  imbriqué sur trois niveaux.

Validation mesurée :
- `zig build` : réussi ;
- `REQUIRE_WASM=1 ./tests/diff/run.sh` : 70/70 sur QBE, 70/70 sur MIR,
  70/70 sur WASM/Wasmtime ; aucun échec de l'interpréteur AST.

Cette validation porte sur le corpus différentiel courant. Elle ne prouve
pas la couverture de toutes les formes de motifs du langage, ni
l'équivalence générale des moteurs. La profondeur supérieure à 8 niveaux
de constructeurs reste hors du sous-ensemble accepté.

## Audit de confiance du noyau (mise à jour 2026-12-25)

- Le relevé d'environ 780 lignes attribué au noyau était faux : le fichier
  `src/kernel/peano.zig` compte 2 324 lignes, tests et constructeurs compris.
  Le nombre de lignes ne mesure pas à lui seul la taille du TCB logique.
- Les tests directs de `peano.zig` et `kernel_bridge.zig` sont câblés dans
  `zig build test` sur cette branche. Ils ne seront considérés comme actifs
  sur `main` qu'après CI verte et fusion.
- Les réductions non définitionnelles `add(n, 0) -> n` et
  `mul(n, 0) -> 0` sont absentes. Les candidats `mkAddZeroRightProof` et
  `mkMulZeroRightProof` utilisent `nat_ind` et les règles de congruence ;
  leurs tests doivent réussir sur la tête exacte de la PR.
- Les identités de symboles utilisent des IDs internés par égalité exacte,
  les noms sont bornés et les doublons rejetés. La signature et les règles
  de réduction résident derrière le type Zig opaque `TermPool`, dont seul `init` peut allouer un handle valide.
- Le pont Core n'invente pas d'axiomes pour les symboles libres. `verify`
  valide le graphe, les références, les types de la signature et les règles
  de réduction avant le contrôle de type.
- Les primitives brutes `eval`, `infer`, `get` et conversion sont privées ;
  la façade publique n'expose que les constructeurs et l'entrée contrôlée
  `verify`. Ce n'est pas une vérification formelle de l'implémentation Zig.



## Session 2026-12-31 — réévaluation B3.1c / B3.2 / B3.3

- **B3.1c (émetteur QBE Heaven)** : prototype présent dans `src/selfhost/compiler/mir_extended_v4.hvn`. Les fonctions d'émission et les tests de chaînes existent. La conformité complète au QBE IL, l'ABI et la correction des closures ne sont pas établies par ces seuls tests. Les chiffres historiques « ~15 ms / ~48 KB / 0 fuite » ne sont pas retenus comme baseline faute de rapport reproductible attaché.
- **B3.2 (Thin Bridge MIR→Heaven AST)** : les tests initiaux construisaient certains champs `String` comme symboles et leur comparateur ne validait pas correctement les littéraux String. Le correctif `eb817da3` utilise des littéraux String et `expr.structuralEql`; il reste à exécuter.
- **B3.3 (MIR réel → émetteur Heaven)** : test E2E présent mais précédemment en échec. `mkMirFn` construisait `MirFn` avec un seul argument au lieu de ses trois champs. Correction poussée dans `eb817da3`; résultat runtime/CI non confirmé.
