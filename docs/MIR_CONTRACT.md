# Contrat MIR — invariants pour les consommateurs (backends)

> Contrat descriptif des consommateurs MIR. État documentaire à
> revérifier avec `src/core/mir.zig`, `src/core/mir/interp.zig` et
> les backends à chaque évolution. Les détails historiques datés
> sont conservés lorsqu'ils décrivent une décision ou une correction.

## Carte des représentations — ne pas confondre les couches

Le dépôt contient plusieurs structures et étapes liées au compilateur, mais
elles ne sont pas plusieurs MIR sémantiquement indépendantes. La règle
architecturale est : **une MIR canonique porte la sémantique ; les formes
typées, spécialisées et optimisées sont des enrichissements ou dérivations
traçables de cette MIR.**

| Nom | Rôle exact | État observé |
|---|---|---|
| AST frontend | Syntaxe/parsing et source des analyses ; oracle temporaire de comparaison | Implémenté ; encore exécuté par `heaven run` sur l'état décrit par #676 |
| MIR exécutable historique | CFG, registres pseudo-SSA, instructions et profil runtime principalement i64 | Implémenté ; interpréteur MIR, QBE et WASM en consomment des sous-ensembles |
| Typed MIR metadata | Métadonnées latérales par registre : type logique, quantité, classe de représentation, layout éventuel, provenance | Fondation M1 partielle ; la table sparse existe, mais types de résultats/phi, propagation exhaustive et consommation typée par les backends restent incomplets (#777) |
| MIR SSA validation | Vérification de disponibilité/dominance des registres et contraintes phi | V0/V1 existe ; V1 est activable par `HEAVEN_VALIDATE_MIR_SSA=1`, opt-in, ne prouve ni types ni QTT et n'active aucune optimisation |
| Target MIR | Dérivation déterministe depuis la MIR canonique pour un triple/ABI/data layout/CPU précis | Architecture proposée, pas une famille de MIR indépendamment maintenues ; contrat et prototype à réaliser (#779, #782) |
| MIR optimisée | Résultat de passes conservatrices (SCC/TCO, folding, DCE/CSE/CFG, etc.) | Transformations ciblées existantes ; pas encore de pipeline général certifié. La fusion SCC est gated ; le certificat de folding local n'est pas branché au pipeline (#898) |
| E-graph / equality saturation | Représentation de classes d'équivalence et réécritures pour recherche/optimisation | Sous-système séparé ; ce n'est ni le format d'exécution MIR ni une preuve automatique de préservation de tous les effets |
| Kernel terms / Peano | AST et termes du noyau de preuve/typechecking | Système distinct de la MIR runtime ; ne pas appeler ces termes une MIR du compilateur |
| QBE / WebAssembly / LLVM | Cibles ou backends qui consomment une MIR validée ou un sous-ensemble | QBE et WASM présents ; LLVM est une cible planifiée (#775), pas un backend livré |

### Invariants de convergence

1. Une seule source de vérité sémantique : MIR canonique indépendante de la cible.
2. Typed metadata conserve type logique, QTT et provenance ; aucune valeur manquante
   n'est inventée comme `i64`, pointeur ou layout par défaut.
3. Target MIR ne peut être produit qu'avec une configuration cible immuable et
   identifiable ; les layouts physiques ne migrent pas silencieusement entre cibles.
4. Chaque passe annonce ses préconditions, invariants préservés, métadonnées
   transformées/effacées et erreurs de rejet. Les transformations doivent être
   déterministes et traçables.
5. Le validateur SSA, le vérificateur de certificat local et les tests
   différentiels ont des périmètres différents : aucun ne constitue à lui seul
   une preuve formelle du compilateur.
6. Les backends refusent explicitement le sous-ensemble qu'ils ne savent pas
   abaisser. Aucun fallback AST ou conversion de représentation silencieux.

### Chantiers reliés

- #676 : faire de MIR le chemin de `run` après parité sémantique.
- #679 : valeurs heap typées et égalité structurelle des ADT.
- #681 : relier QTT 0/1/ω à l'ownership et aux optimisations MIR.
- #777 : fermer la complétude Typed MIR avant lowering multi-cible.
- #779 / #782 : Target MIR et identité des layouts par cible.
- #898 : pipeline conservateur d'optimisations certifiées.
- #775 : backend LLVM, après validation des préconditions MIR.
- #882 : provenance, bornes et sûreté mémoire de l'interpréteur MIR.
- #926 / #928 / #929 : campagnes de benchmarks, complexité SCC et couverture TCO.


## 1. Modèle de valeurs
- Type unique : **i64** (const, arithmétique, cmp → 1/0).
- `Reg = u32` : indice dans une table conceptuelle de valeurs ;
  chaque reg est écrit par exactement une instruction le long d'un
  chemin (pseudo-SSA).
- L'interprète matérialise `values: ArrayList(i64)` avec resize
  paresseux — un backend peut l'ignorer : le graphe des regs suffit.

## 2. CFG
- `blocks: []BasicBlock` ; un bloc = instrs + **un unique
  terminator** (`jump | branch | ret | fallthrough`).
- `jump/branch/ret` existent dans l'union `Instr` mais ne doivent
  JAMAIS apparaître dans `instrs` (l'interprète : `unreachable`).
  Terminators only. Bloc 0 = entrée. `fallthrough` = retour 0.

## 3. Sémantique instruction par instruction
| Instr | Effet |
|---|---|
| `const_int d v` | `d := v` |
| `add/sub/mul/div d l r` | arithmétique ; div tronque vers 0 |
| `cmp_lt/cmp_eq d l r` | `d := 1/0` (i64) |
| `load d sym` | `d := global[sym]` (error si non défini) |
| `store sym r` | `global[sym] := r` |
| `call_user d name args` | voir §6 |
| `phi d incoming` | `d := valeur du prédécesseur exécuté` |

## 4. Phi
En tête du bloc cible ; sélection par prédécesseur réellement
emprunté (`prev_block` dans l'interprète). Dégénérés autorisés par le compileur : 1 incoming
(branche sœur = break), 0 incoming (les deux branches ont rompu) —
remplacé par `const_int 0`.

## 5. Globals
`load/store` adressent des variables globales par `Sym` (u32).
L'interprète les prend dans une `AutoHashMap(u32, i64)` fournie
par l'appelant. Non défini au load → `error.UndefinedVariable`.

**Note exécution** : `execute()` est destructif — `values` est
libéré en sortie ? **Non — corrigé au 2026-09-30** (commit e2fc04a).
`execute()` utilise désormais `clearRetainingCapacity` sur `values`
(pas `clearAndFree`) et ne detruit plus la liste. Un consommateur
peut appeler `deinit()` apres `execute()` — c'est le comportement
attendu. `deinit()` est l'unique proprietaire des allocations.
Les workarounds `deinitSansValues`/`freeInstrExtras` sont retires.

## 6. call_user — la vraie frontière
Deux résolutions, dans cet ordre :
1. `fn_defs[name]` : lambda compilée (via `bind` d'une lambda,
   `compileLambda` — engine absent, donc ces corps ne contiennent
   pas de call_user). **Compilable vers un backend.**
2. Sinon fallback `engine.evalFunction` — fonctions définies par
   équations qui ne sont pas compilées dans le sous-ensemble MIR.
   Le précompilateur accepte notamment les clauses multiples de même
   arité et les clauses uniques gardées avec paramètres. `needsDesugar`
   envoie ces dernières dans `desugarClauses`, qui abaisse motifs, champs,
   gardes et corps en conservant l'ordre des clauses. Les gardes sur une
   clause unique sans paramètre restent exclues du parcours atteignable,
   car le chemin zéro-argument ne doit pas ignorer leur condition. Les formes non
   éligibles restent hors de `fn_defs` ; un backend doit les rejeter
   explicitement (`error.UnsupportedCall`), jamais effectuer de repli
   silencieux.

**Résolution des symboles nus** : les liaisons de l'`Env` ont priorité
sur les fonctions globales homonymes. En l'absence de liaison, un symbole
peut résoudre une fonction zéro-argument. Pour une définition à plusieurs
clauses toutes sans paramètres, la première clause sans garde est choisie ;
une clause gardée n'est pas sélectionnée par une référence nue.
Ce comportement est couvert par les tests de soundness MIR et la fixture
`tests/diff/63-zero-arity-multiclause.hvn`.

**Limite** : cette prise en charge ne rend pas toutes les formes de
fonctions compilables. L'éligibilité des motifs et gardes dépend des formes
reconnues par `multiClauseEligible` et `desugarClauses` (motifs imbriqués
limités à huit niveaux). Les définitions mélangeant plusieurs arités et
les clauses à zéro argument hors du chemin dédié restent hors de ce support.
Le désucrage utilise actuellement une chaîne de conditions Core ordonnées ;
un arbre de décision partagé reste un chantier d'optimisation distinct.

Les fixtures `tests/diff/82-single-guard.hvn` et
`tests/diff/83-single-guard-multi-param.hvn` couvrent les clauses uniques
gardées avec un et plusieurs paramètres.

## 6bis. Closures échappantes : `fn_ref` / `call_indirect` (C1, 2026-12-08)

- `fn_ref dest, name` : `dest` = INDICE de `name` dans `ftab` (fonctions référencées, triées par symbole, sans doublon ; `MirFunction.collectFtab`). Même valeur dans run-mir, QBE (`data $__ftab`) et WASM (`table`/`elem`). `name` absent de `fn_defs` ⇒ rejet explicite (`UnsupportedCall`), comme `call_user`.
- `call_indirect dest, callee, args` : appelle `ftab[callee](args…)` ; `args[0]` = bloc de closure. `ftab` ne contient que des trampolines `__clo_<F>(env, p…)` qui lisent les captures puis appellent `F(p…, caps…)`.
- Closure = bloc tas `[fidx, arité, ncaps, caps…]` (mots de 8 octets). La lowering émet une garde d'arité avant chaque appel indirect : arité différente ⇒ `@abort` (QBE abort, run-mir `Aborted`, WASM trap).
- Limites : appliquer une valeur non-fonction est un comportement non défini (échec bruyant en pratique) ; une closure comme résultat FINAL du programme est rejetée (`UnsupportedExpr`) ; une closure ne peut pas en capturer une autre (rejet, v0).

## 6ter. Thunks `delay` / `force` (C2, 2026-12-08)

- `delay e` : bloc tas `[état, valeur, fidx, 0, ncaps, caps…]`, référence = `adresse | (0x5A5A << 48)`. `force v` : si `v >> 48 ≠ 0x5A5A` ⇒ identité (aucune lecture mémoire) ; sinon état 1 ⇒ valeur mémoïsée, état 2 ⇒ `@abort` (trou noir), état 0 ⇒ état := 2, `call_indirect`, mémoïsation, état := 1.
- Mêmes instructions que C1 (`fn_ref`, `call_indirect`, `shr`, `band`, `bor`) : aucun opcode nouveau, aucun changement des backends.
- `delay`/`force` ombrés par une fonction utilisateur ou une variable restent des appels ordinaires.

## 6quater. Précompilation des fonctions atteignables

`precompileReachableUserFns()` prépare les définitions nécessaires depuis le
MIR racine, au lieu de précompiler systématiquement toutes les fonctions
utilisateur :

- Parcours transitif des références `.call_user` et `.fn_ref`.
- Les fonctions déjà levées (`fn_defs`, notamment lambdas et trampolines)
  sont parcourues pour découvrir leurs propres dépendances, sans être
  recompilées.
- Les fonctions utilisateur éligibles sont compilées à la demande.
  Les fonctions à gardes ou motifs non pris en charge restent hors de ce
  sous-ensemble. Exception ciblée : pour une fonction dont toutes les
  clauses ont zéro paramètre, la première clause sans garde est compilée ;
  les clauses gardées ne sont pas retenues pour la résolution d'un symbole
  nu. Les définitions mélangeant plusieurs arités restent hors de cette
  prise en charge.
- Un ensemble `visited` garantit la terminaison du parcours en présence
  de cycles. Les définitions orphelines sont ensuite élaguées.
- Les chaînes des fonctions compilées sont transférées vers le pool racine.
  Les erreurs `OutOfMemory` sont propagées.

Les backends ne doivent pas transformer une référence non résolue en symbole
ou appel fictif. QBE vérifie explicitement les deux formes, `.call_user` et
`.fn_ref`, et retourne `error.UnsupportedCall` si la cible manque dans
`fn_defs`.

Tests : chaîne transitive, fonction morte exclue, cycle, trampoline référencé
par `.fn_ref`, et sept fixtures de closures validées en différentiel
(interpréteur, MIR, QBE et WASM). Voir T26 dans
`docs/spec/_claims_vs_reality.md`.

## 7. Divergences interprète → WASM (acceptées, documentées)
| Comportement | Interprète | WASM |
|---|---|---|
| div par 0 | error.DivisionByzero | **trap** |
| boucle infinie | error.TooManyIterations (1000) | boucle réelle |
| load global non défini | error.UndefinedVariable | global = 0 |
| globals d'un appel fn MIR | map fraîche par appel | **partagés** |
| perf des appels | cloneFunction par appel | call natif |

## 8. Sous-ensemble consommé par M2 (mir_wat.zig)
const_int, add, sub, mul, div, cmp_lt, cmp_eq, jump, branch, ret,
phi (→ local.set prédécesseur), load/store (→ globals WASM),
call_user restreint à fn_defs. **Rejet explicite sinon**
(conforme à §6) : `checkCallUsers` retourne `error.UnsupportedCall`
avant toute émission d'octet (`src/backend/mir_qbe.zig`,
`src/backend/mir_wat.zig`).

**Historique (2026-11-02 → 2026-11-12)** : stubs `ret 0` / `i64.const 0`
émis au lieu de rejeter (tag `mir-stub-contract`), pour débloquer les
programmes selfhost avec fn std non compilées. Révoqué par `31b5ba1`
(contrat §6 restauré, vérifié par 4 tests QBE/WAT base + transitif).

## 9. Interpréteur MIR (`src/core/mir/interp.zig`)

Depuis `2682109` (2026-11-30, plan Leibniz-MIR P1), un interpréteur MIR
standalone existe dans `src/core/mir/interp.zig` (~425 lignes). Il prend
une `MirFunction` racine et l'exécute **sans** passer par QBE ni WASM.

Point d'entrée CLI : `heaven run-mir <file.hvn>`.

Garanties (alignées sur ce contrat) :
- Modèle de valeurs comme §1 (registres i64, arithmétique mod 2^64).
- Blocs et terminators comme §2 (jump/branch/ret/fallthrough).
- Divergences §7 non applicables : `interp.zig` est l'oracle, pas WASM.

Rôle dans le plan Leibniz-MIR : `run-mir` est comparé à `run`, QBE et
WASM dans `tests/diff`. Cette comparaison vérifie l'équivalence des
résultats sur le corpus testé ; elle ne signifie pas que les quatre
commandes utilisent le même moteur. `run` utilise encore l'interpréteur
AST. Les écarts entre `run-mir` et les backends révèlent notamment des
gaps d'abaissement ou de couverture MIR — voir `_mir_let_gap.md`.

## 10. Frontière Engine et budget d'évaluation (2026-12-11)

La méthode `Heaven.evaluateExpr()` délègue désormais l'entrée dans
l'évaluation à `Engine.eval()`. Le budget de fuel de l'Engine est ainsi
conservé entre deux évaluations successives : une fois épuisé, un nouvel
appel échoue avec `RecursionLimitExceeded`, au lieu de réinitialiser
implicitement le budget à chaque expression.

Cette convergence concerne la frontière `evaluateExpr` → `Engine.eval`.
Elle ne signifie pas que tous les chemins d'évaluation du langage sont
unifiés : `Heaven.eval()` reste le dispatcher du langage et conserve
plusieurs branches d'entrée ; `engine_expr.evaluate` reste l'évaluateur
récursif interne. `evalGreenExpr()` conserve également son reset explicite
du fuel à 1 000 000 avant son évaluation.

Ce budget appartient à l'Engine. Il ne constitue pas un budget commun
aux exécutions MIR, QBE et WASM : ces backends suivent leurs propres chemins
d'exécution et ne consomment pas le fuel de `Engine.eval()`.

Validation du changement : test de conservation du fuel entre deux appels
à `evaluateExpr`, `zig build test`, `zig build test-mir-soundness` et
corpus différentiel complet (68 fixtures, sans échec ni skip sur MIR,
QBE et WASM ; aucun échec de l'interpréteur AST).


## 11. Validateur structurel indépendant (V0)

`src/core/mir/validate.zig` expose `validate(function)`, sans exécuter ni
modifier le MIR. Il vérifie actuellement :

- fonction et blocs présents ;
- cibles des terminateurs et des entrées `phi` dans les bornes ;
- registres opérandes et résultats dans `0..next_value` ;
- définitions d'instructions uniques (les registres de paramètres peuvent
  rester sans définition explicite dans le corps) ;
- absence de terminateur dans la liste des instructions ;
- `phi` placés avant les instructions ordinaires, avec une seule entrée
  au plus par bloc prédécesseur et uniquement depuis un prédécesseur réel ;

Les indices de constantes string ne sont pas contrôlés ici : après lifting,
une fonction enfant peut référencer le pool de la fonction racine.

Les `phi` à zéro ou une entrée restent acceptés : le compilateur produit
explicitement ces formes dégénérées (§4). Le validateur ne demande donc pas
encore une couverture exhaustive des prédécesseurs.

**Ce que V0 ne prouve pas :** dominance des définitions, absence d'usage
avant définition, validité des arités/cibles d'appels, typage, sûreté mémoire,
sémantique des opérations, équivalence entre MIR et AST/QBE/WASM, ni
préservation des transformations. Il s'agit d'un filtre structurel
indépendant, pas d'un validateur de preuve ni d'un certificat de compilation.

Les tests ciblés couvrent un bloc valide, cible CFG hors bornes, registre
hors bornes, double définition et entrée `phi` depuis un non-prédécesseur.

V0 est opt-in : aucun producteur, interprète ou backend ne l'appelle encore
implicitement. Son adoption dans le pipeline attend la validation du corpus
réel et l'extension des invariants SSA.
La validation CI de cette tranche doit être rattachée au SHA exact de la
branche dédiée.

## 12. Frontière générique / MIR ciblés (2026-12-26)

Ce contrat décrit le MIR actuellement présent dans le dépôt. Il ne constitue pas une garantie de typage universel : `Instr` expose aujourd'hui un jeu d'opérations principalement i64, avec chaînes indexées, mémoire explicite, appels et CFG. La validation structurelle de `validate.zig` vérifie des invariants de forme ; son propre contrat exclut explicitement dominance SSA, typage, sûreté mémoire et préservation sémantique.

Le MIR générique doit rester indépendant des détails de chaque cible. Les choix propres à une ABI, aux layouts, aux exceptions, à l'ordonnanceur, à la mémoire ou aux appels natifs appartiennent à des couches MIR-JVM, MIR-BEAM ou MIR-native dérivées du Core/MIR et d'un profil de capacités versionné. Ces couches sont prospectives : aucune n'est déclarée implémentée ici.

Un lowering ciblé doit être justifié par l'une des stratégies Reuse, Adapt, Lower ou Implement, et satisfaire les tests de compatibilité sémantique. Il doit conserver les informations de source nécessaires aux diagnostics et aux vérifications différentielles. Voir `spec/_target_native_compilation.md`.
