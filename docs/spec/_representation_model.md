# Modèle de représentation — type logique, représentation MIR, layout mémoire

**Date** : 2026-12-16
**Statut** : audit de représentation et des chemins mémoire intégrés (2026-12-25). Les mécanismes régionaux sont en place sur MIR/QBE/WASM ; ownership et durées de vie restent incomplets.
**Lien** : `_memory_layout.md` (layouts et coûts mesurés), `bench/representation/`
(mesures reproductibles), `_resources_analysis.md` (modèle de coût A/T/D).

## 0. Principe

Une valeur Heaven porte trois choses distinctes, aujourd'hui confondues dans un `i64` :

| Couche | Question | Qui la décide | Aujourd'hui |
|---|---|---|---|
| **Type logique** | Que *signifie* la valeur ? (entier, booléen, chaîne, constructeur de `Tree`…) | front-end, système de types | perdu avant le moteur (§2) |
| **Classe de représentation** | Comment le MIR la manipule-t-il ? (`i1 i8 i16 i32 i64 f32 f64 ptr`) | passe de typage du MIR | une seule classe : `i64` |
| **Layout mémoire** | Combien d'octets, quel alignement, quels offsets dans un objet ? | politique de layout, backend | un mot de 8 octets par champ |

Règles de travail :

1. **Aucune refonte du MIR avant mesure.** Ce document établit où est réellement le coût.
2. **Un seul MIR**, riche en types et en layout, que chaque backend (QBE, WASM, interpréteur)
   spécialise. Pas de MIR compact pour QBE et un autre pour WASM : cela casserait la
   convergence interpréteur / compilateur et le différentiel (`tests/diff/run.sh`).
3. Chaque affirmation de ce document porte un statut : **mesuré** (bench reproductible),
   **lu** (dans le code, avec chemin), **calculé** (arithmétique sur des mesures), **non mesuré**.

## 1. Matrice des représentations

| Étage | Entier | Booléen | Chaîne | `cons` / `pair` | Constructeur n-aire | Fonction / fermeture |
|---|---|---|---|---|---|---|
| **AST** (`Store`, `expr.zig`) | `Lit.int` : nœud 28 o + `Lit` 16 o = **44 o**, non internés (lu) | `Lit.boolean` ou tag `true`/`false` (lu) | `Lit.str` = symbole interné (lu) | nœud `apply` du `Store` | nœud `apply` du `Store` | nœud `lambda` |
| **HIR** (`syntax/ast.zig`) | — | — | — | — | `DataDecl`/`DataConstructor` | `FunctionDecl` avec `FunctionParam.ty` et `quantity` (lu) |
| **Core Store** (`expr.zig`) | types logiques en Id | — | — | — | — | `FunctionSignature` conserve types, quantités et retour ; TypeChecker exploite les signatures complètement typées (PR de propagation en validation) |
| **MIR** (`mir/types.zig`) | `Reg` = `u32` indexant un `i64` (lu) | `i64` valant 0/1, produit par `cmp_lt`/`cmp_eq` (lu) | `i64` = adresse d'octets NUL-terminés, `const_str` (lu) | `alloc 16`, champs aux offsets 0 et 8, **sans tag** (lu) | `alloc 8·(n+1)`, tag à l'offset 0 (lu) | `fn_ref` = indice dans `ftab` ; fermeture = `[fidx, arity, ncaps, caps…]` (lu, `DESIGN_CLOSURES_THUNKS.md`) |
| **QBE** (`backend/mir_qbe.zig`) | `l` (64 bits) partout (lu) | `csltl`/`ceql` donnent un `w`, puis `extsw` vers `l`, puis `jnz` (lu) | adresse `l`, `$str_N` en données ; `strlen` à chaque `string_length` (lu) | région statique 16 MiB, bump aligné 16 octets | région statique 16 MiB, bump aligné 16 octets, `loadl`/`storel` | `$__ftab` de `l` ; `call` indirect (lu) |
| **WASM** (`backend/mir_wat.zig`) | `i64` ; paramètres et résultats `i64` (lu) | `i64` 0/1 | adresse **32 bits** dans un `i64` (`i32.wrap_i64`) (lu) | allocateur *bump* 8 o, sans en-tête, jamais libéré (lu) | idem | table de fonctions |
| **Interp. MIR** (`mir/interp.zig`) | `regs: []i64` par trame (lu) | `i64` 0/1 | pointeur réel dans un `i64` ; `cstr` suppose « entier > 4096 = pointeur » (lu) | `DataStack` borné de 16 MiB par défaut ; backing réservé via `std.heap.page_allocator` à l'initialisation, libéré à la fin | idem | `ftab` d'`MirFunction` |
| **Runtime Zig** (`src/runtime`) | non audité en A0 : hors chemin d'exécution MIR (acteurs, ordonnanceur ; `Task` porte des `u64`) | | | | | |

Tailles des structures du compilateur (**mesuré**, `@sizeOf`, Zig 0.15.2) :
`expr.Node` 28 o, `expr.Lit` 16 o, `expr.Span` 8 o, `mir.Instr` 32 o (union à étiquette, certaines
variantes portent une tranche), `mir.BasicBlock` 40 o, `mir.PhiEntry` 8 o, `mir.Reg` 4 o.
WASM possède déjà un allocateur bump : `region_top`/`__bump`, alignement 8, calculs de bornes en `i64`, croissance par pages via `memory.grow`; `__raw_free` est no-op. QBE utilise sa région BSS statique de 16 MiB, alignement 16, avec `__bump`; l'interpréteur utilise le `DataStack` borné. Aucun de ces trois mécanismes ne constitue encore une région isolée par acteur/tâche ni une preuve de non-échappement.

Le MIR n'a **aucune opération flottante** : `Lit.float` est rejeté par `compileExpr`
(`UnsupportedLiteral`, `compile.zig:1046`).

## 2. Où le type logique est perdu

Le HIR (`syntax/ast.zig`) conserve le type des paramètres (`FunctionParam.ty`), leur quantité
QTT (`quantity`) et le type de retour. La tranche M0a les conserve désormais aussi dans
`expr.Store.FunctionSignature` ; le TypeChecker peut inférer un Π et vérifier les arguments
lorsque tous les types sont présents. Les quantités sont stockées mais pas encore vérifiées.
Le moteur historique (`engine_expr.FunctionClause`) ne reçoit pas encore cette signature, et le
MIR ne la transporte pas encore. La frontière Core → moteur/MIR reste donc le prochain passage
à traiter, sans confondre conservation des métadonnées et enforcement QTT.

## 3. Mesures (build ReleaseFast, Xeon 2,1 GHz, 2 cœurs ; `bench/representation/results.md`)

Mémoire par élément = (RSS à N − RSS à N minuscule) / éléments. Le lanceur `rssrun.c` évite le
plancher de RSS hérité du processus parent (Python : 14 Mo ; mesuré avec `/bin/true`).

| Programme | Natif QBE | Calcul |
|---|---|---|
| Drapeaux 1 octet (`poke_byte`), 5 M | **1,0 o / drapeau**, 6,4 Mo | — |
| Drapeaux 8 octets (`poke_int64`), 5 M | **8,0 o / drapeau**, 39,8 Mo | **×8** en mémoire, ≈ **×2** en temps (cause non isolée, cf. ci-dessous) |
| Liste de 1 M entiers (`cons`) | **32,1 o / cellule** | charge utile 16 o (2 mots, `cost-run`) : **×2** |
| Arbre complet profondeur 18 (262 143 nœuds `Node`) | **48,0 o / nœud** | charge utile 32 o (4 mots, `cost-run`) : **×1,5** |
| `fib 32` | 1,6 Mo, 0 allocation | témoin : calcul pur en registres |

Dans l'interpréteur MIR, le nœud d'arbre pèse **32,1 o** : l'arène n'ajoute pas d'en-tête. Les
boucles y coûtent environ **170 o par itération**, ce qui ne dit rien de la représentation : la
profondeur de pile `D` croît avec N (cf. F5).

Les temps varient d'environ 30 % d'une exécution à l'autre sur cette machine : seuls les ordres de
grandeur sont fiables. **Non mesuré** : défauts de cache, compteurs matériels (indisponibles dans
ce conteneur). Le rapport de temps drapeaux 1 o / 8 o mêle défauts de cache, débit mémoire et
première touche de pages (les 40 Mo tiennent dans le L3 déclaré de 260 Mio) : il ne prouve pas
un effet de cache.

## 4. Constats

| # | Constat | Statut |
|---|---|---|
| **F1** | Tout est `i64`. Un booléen occupe 8 o dans un registre, dans un champ ou dans un tableau écrit par `poke_int64` ; un stockage 1 o existe déjà par `poke_byte` mais seulement pour les tampons, pas pour les champs de constructeurs. | lu + mesuré |
| **F2** | Le backend QBE n'alloue plus chaque objet avec `malloc` : il utilise une région statique BSS de 16 MiB, bump-pointer aligné 16 octets, avec arrêt par le terminateur `hlt` au dépassement (piège dépendant de la cible). `raw_free` est un no-op ; la région est restituée à la fin du processus. WASM conserve son bump-pointer en mémoire linéaire (déjà présent avant cette migration). L'interpréteur utilise désormais le DataStack borné de la PR #44 fusionnée, dont le backing est réservé via le page allocator Zig. | code lu (`mir_qbe.zig`, `mir_wat.zig`) |
| **F3** | Une fonction à clauses `nil`/`cons` récursive terminale **n'est pas transformée en boucle** en natif : la distribution génère un repli `abort()`, donc l'appel traverse deux jointures `phi` avant le `ret`. Sur 1 M éléments, le programme plante (SIGSEGV, pile de 8 Mo) ; 400 000 passent. Le même programme écrit avec `head`/`tail` et `if` est une boucle et passe à 1 M. | mesuré (`list_ints` avec clauses) + lu (SSA) |
| **F4** | Une chaîne est une suite d'octets NUL-terminée **sans longueur** : `string_length` est un `strlen` à chaque appel (11 µs pour 1 MiB en natif ; proportionnalité à la longueur lue dans le code, un seul point de mesure). Pas de chaîne UTF-8 structurée, pas de tranche (`substring` copie). | mesuré (1 point) + lu |
| **F5** | L'interpréteur MIR n'élimine pas l'appel terminal sous un `if` : `D` vaut environ N pour une boucle de N itérations (1002 pour N = 1000, `cost-run`), à environ 170 o de trame par itération. Ses chiffres mémoire par élément mesurent donc la pile, pas la valeur. | mesuré |
| **F6** | Un booléen est **matérialisé** en 64 bits puis retesté : `n < 2` donne `cmpq, setl, movzbl, movslq, cmpl $0, jnz` au lieu de `cmp` + `jl` (4 à 5 instructions de trop par condition). `>=` se code `1 − (a<b)`. | lu (assembleur généré de `fib`) |
| **F7** | Le discriminant « immédiat ou pointeur » est `valeur < 4096` (constructeurs nullaires = tags). Un entier ≥ 4096 est indiscernable d'un pointeur. | lu |
| **F8** | Un entier du moteur AST coûte 44 o (nœud + `Lit`, sans internement). Cela concerne la mémoire du compilateur et de l'interpréteur de référence, pas celle des programmes compilés. | lu + calculé |
| **F9** | Les programmes cherchent `core/std` relativement au répertoire courant : lancés ailleurs qu'à la racine du dépôt, `nil` et `cons` sont inconnus. | constaté pendant les mesures |

## 5. La première raison d'agir est la correction, pas la mémoire

F7 est la cause commune de quatre problèmes déjà rencontrés :

- **égalité structurelle** (T16) : le MIR compare deux valeurs de type inconnu comme des entiers ;
  chaînes et types algébriques divergent de l'interpréteur AST (26 divergences mesurées avant le
  refus des `==` non sûrs) ;
- **`is_str` rejeté** : un test dynamique « est-ce un pointeur ? » est faux pour un entier ≥ 4096 ;
- **plantage de `test_lsp.hvn`** : `cstr` lit un entier > 4096 comme un pointeur de chaîne ;
- **filtrage de `cons`/`pair`** : sans tag, il faut compter les constructeurs frères pour rester
  sûr (`ctor_data_nary`).

Une classe `ptr` distincte de `i64` règle F7. Elle ne suffit pas pour l'égalité : un pointeur
vers une chaîne et un pointeur vers un constructeur se comparent différemment. Il faut en plus le
**type logique** (statique) ou un **en-tête d'objet** (dynamique), cf. décision D2.

## 6. Corrections aux idées reçues

| Affirmation | Ce que montre la mesure |
|---|---|
| « Bool = 8 octets » | Vrai pour un booléen en registre, en champ de constructeur et dans un tableau `poke_int64` (8,0 o). Faux pour un tampon d'octets (1,0 o). Dépend de la structure de données, pas du type. |
| « ×64 de mémoire » | **×8** face à un octet, mesuré. ×64 supposerait un tableau de bits, non mesuré. |
| « 8 valeurs par ligne de cache » | Vrai pour des mots contigus. Pour des cellules `cons` natives : 32 o par bloc, soit **2 cellules par ligne de 64 o** (calculé), contre 4 sans en-tête malloc. |
| « i64 empêche le 32 bits » | Contrainte d'architecture, pas impossibilité : aucune instruction MIR ne porte de largeur, donc rien dans l'IR n'empêche d'en ajouter. Le coût est dans les backends et dans le `ptr`. |
| « `@panic` coûte cher » | Non mesuré. Le coût observé est indirect : le repli `abort()` des clauses casse le TCO (F3), par la forme du graphe de blocs. |
| « QTT = classes d'allocation » | Non : la multiplicité contraint l'usage d'une ressource, elle ne fixe pas sa durée de vie. Un lien existe : une valeur linéaire consommée une fois **peut** être libérée à sa consommation, si un protocole de propriété est défini. |

## 7. Plan et critères d'entrée

| Étape | Contenu | À démontrer avant d'y entrer |
|---|---|---|
| **A0** (ce document) | Audit, mesures, matrice | — |
| **A1 — layout** | Compacter les champs de constructeurs (largeur par champ), éventuellement l'en-tête. Mesurer cas par cas. | Un type de données réel dont les champs sont majoritairement petits (drapeaux, tags, octets). Aujourd'hui aucun benchmark du dépôt n'en contient. |
| **A2 — classes de représentation** | Distinguer au minimum `i1`, `i64`, `ptr` ; élargir (`i8`…`i32`, `f64`) ensuite. Source des types : HIR (§2). | §5 : la correction justifie déjà cette étape, indépendamment de la mémoire. |
| **A3 — allocation et durées de vie** | Arènes et libération là où les durées sont bornées ; lien avec QTT. | F2 : un programme natif long qui sature la mémoire. |
| **A4 — SIMD et optimisations** | Vectorisation, fusion `cmp` + `branch`. | A1 et A2 stabilisés. |

À court terme et indépendamment des étapes, deux corrections sans changement de modèle
rapporteraient plus que toute compaction : la **fusion comparaison + branchement** dans le
backend QBE (F6) et la **TCO à travers plusieurs jointures** (F3).

## 8. Décisions à prendre par l'auteur

| # | Décision | Options |
|---|---|---|
| **D1** | Faut-il rendre obligatoires les signatures (`sig`) pour compiler en natif ? | oui (types statiques partout) / non (inférence) / mixte (types là où ils sont déclarés) |
| **D2** | Comment trancher l'égalité et la taille d'une chaîne ? | (a) type logique statique ; (b) mot d'en-tête par objet tas (genre, longueur) ; (c) mixte : statique si connu, en-tête sinon. Coût de (b) : +8 o par objet. **Calculé** d'après la formule de glibc `max(32, (n+8+15) & ~15)` (confirmée par 32,1 et 48,0) : `cons` 24 o → toujours 32 o, nœud 40 o → toujours 48 o ; l'en-tête est donc **gratuit avec malloc** pour ces deux objets, mais coûte 8 o en arène ou en WASM. |
| **D3** | Sur quel backend expérimenter A1 en premier ? | QBE (mesurable par RSS, allocateur le plus coûteux) / interpréteur MIR (itération rapide) |
| **D4** | Politique d'allocation native | `malloc` actuel / arène *bump* sans en-tête / arène par région liée à QTT |
| **D5** | Les corrections hors représentation (F3, F6, F9) passent-elles avant A1 ? | oui (recommandé) / non |

## 9. Reproduire

    zig build -Dnetwork=false -Doptimize=ReleaseFast -p /tmp/heaven-rel
    bash bench/representation/run.sh /tmp/heaven-rel/bin/heaven ReleaseFast

Écrit `bench/representation/results.md` et `results.json`. Le script vérifie que les backends
donnent la même réponse avant de mesurer, et lance `heaven` depuis la racine du dépôt (F9).
