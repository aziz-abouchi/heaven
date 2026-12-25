# Layout mémoire des valeurs Heaven

**Date** : 2026-12-16
**Statut** : audit du layout et des mécanismes régionaux existants (2026-12-25). Décrit les chemins réellement intégrés ; le contrat de durées de vie reste incomplet. Contexte et décisions : `_representation_model.md`.

Statuts : **mesuré** (`bench/representation/results.md`), **lu** (code, avec chemin),
**calculé** (arithmétique sur des mesures ou sur une formule vérifiée), **non mesuré**.

## 1. Règles actuelles

- L'unité est le **mot de 8 octets** ; toute valeur du MIR est un `i64` (`mir/types.zig`, lu).
- `load_at` / `store_at` lisent et écrivent **toujours un mot** à `base + offset` ; aucune
  instruction ne porte de largeur (lu). Les accès à l'octet passent par des primitives dédiées :
  `peek_byte`, `poke_byte`, `memset`.
- Un objet tas est une suite de mots sans remplissage. Un champ = un mot, quel que soit son type
  logique (booléen, petit entier, pointeur).
- Un constructeur nullaire n'occupe pas le tas : c'est un immédiat `< 4096` (son tag).

## 2. Objets

| Objet | Disposition (mots) | Utile | Natif QBE (data region) | WASM (data region) | Interp. MIR (data stack) |
|---|---|---:|---:|---:|---:|
| entier, booléen, unité, constructeur nullaire | immédiat | 0 | 0 | 0 | 0 |
| `cons` / `pair` | `[h, t]`, **sans tag** | 16 o | 16 o (région bump, sans en-tête) | 16 o (calculé) | 16 o (calculé ; 2,00 mots par `cost-run`) |
| constructeur n-aire, n champs | `[tag, f1…fn]` | 8(n+1) o | n=3 : 32 o (région bump) | 32 o (calculé) | n=3 : 32 o (mesuré) |
| fermeture à k captures | `[fidx, arity, ncaps, c1…ck]` | 24 + 8k o | voir §3 | idem utile | idem utile |
| chaîne littérale | octets + NUL, en données statiques | 0 de tas | 0 | 0 | 0 |
| résultat de `string_concat` | copie octet par octet, NUL final | len + 1 | data region, alignement 16 | région bump linéaire, alignement 8 | data stack, alignement 1 |
| résultat de `int_to_string` | buffer de 32 octets | ≤ 21 o | data region, 32 o réservés | — | — |
| `raw_alloc n` | bump-pointer borné | n | data region, alignement 16 | région bump linéaire, alignement 8 | data stack, alignement 16 |

Le bump WASM est déjà présent dans `src/backend/mir_wat.zig` : `region_top`, `__bump`, `__raw_alloc`, alignement 8 et croissance par pages via `memory.grow`. Il n'est pas à réimplémenter ; il reste à lui donner le contrat de région commun et des durées de vie explicites.

Le DataStack MIR est borné et sans allocateur interne, mais `Machine.init` réserve actuellement son stockage par `std.heap.page_allocator.alloc`. Il s'agit d'une réservation de backing store, pas d'une allocation par objet ; elle reste toutefois une dépendance à un allocateur Zig qu'il faudra isoler derrière un fournisseur de pages/régions.

Le tag d'un constructeur n-aire est un mot entier. Aucun objet n'a d'en-tête de genre ni de
longueur ; c'est ce qui rend l'égalité structurelle et `string_length` impossibles sans type
(cf. `_representation_model.md` §5).

## 3. Référence historique : formule de l'allocateur glibc avant C1

Avant le passage QBE à la région bump (C1), glibc rendait un bloc de `max(32, (n + 8 + 15) & ~15)` octets pour une demande de `n` octets. Ces mesures expliquent le coût de l'ancien chemin, elles ne décrivent plus le backend actuel.
**Vérifiée** par deux mesures : n = 16 → 32 (mesuré 32,1) et n = 32 → 48 (mesuré 48,0).

| Demande `n` (o) | 8 | 16 | 24 | 32 | 40 | 48 | 56 | 64 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Bloc réel (o) | 32 | 32 | 32 | 48 | 48 | 64 | 64 | 80 |
| Surcoût vs `n` | ×4,0 | ×2,0 | ×1,33 | ×1,5 | ×1,2 | ×1,33 | ×1,14 | ×1,25 |

Conséquence **calculée** : ajouter un mot d'en-tête à `cons` (16 → 24 o) ou à un nœud à 3 champs
(32 → 40 o) **ne change pas** le bloc natif (32 et 48 o). Le même mot coûte 8 o en arène et en
WASM.

## 4. Structures du compilateur (mesuré, `@sizeOf`)

| Type | Taille | Remarque |
|---|---:|---|
| `expr.Node` | 28 o | tag 1 o, `payload` 4, `aux` 4, deux `Span` de 8 |
| `expr.Lit` | 16 o | union : `int`/`float` 8 o + étiquette |
| `expr.Span` | 8 o | `start: u32`, `len: u16` |
| `mir.Instr` | 32 o | union ; `call_user`, `extern_call`, `phi` portent une tranche |
| `mir.BasicBlock` | 40 o | |
| `mir.PhiEntry` | 8 o | |
| `mir.Reg` | 4 o | indice de registre, pas la valeur |

Un entier du moteur AST vaut 44 o (nœud + `Lit`, `addLit` n'interne pas : lu,
`expr.zig:671`). Ces tailles pèsent sur le compilateur et l'interpréteur de référence, non sur
les programmes compilés.

## 5. Lignes de cache (calculé, non mesuré)

Ligne de 64 o :

| Contenu | Éléments par ligne |
|---|---:|
| drapeaux `poke_byte` | 64 |
| drapeaux `poke_int64` | 8 |
| cellule `cons` native (bloc 32 o) | 2 |
| cellule `cons` sans en-tête malloc (16 o) | 4 |
| nœud 4 mots natif (bloc 48 o) | 1,33 |

Seul indice mesuré : le crible à 1 o/drapeau tourne en environ la moitié du temps du crible à
8 o/drapeau (5 M drapeaux : 5 Mo contre 40 Mo). Cette machine déclare L2 = 2 Mio par cœur et
L3 = 260 Mio (hôte virtualisé) : les 40 Mo tiennent dans le L3 déclaré. L'écart de temps mélange
donc **trois effets non séparés** : défauts de cache L2, débit mémoire, et première touche de
≈ 8 600 pages de 4 Kio supplémentaires (défaut de page + mise à zéro par le noyau). Pour isoler
le cache, il faut des compteurs matériels (`perf stat` sur une machine avec PMU).

## 6. Pistes de compaction, classées par rapport gain / risque

Les gains sont des **bornes hautes calculées** sur les mesures ci-dessus. Aucune n'est décidée.

| # | Piste | Gain maximal | Touche le MIR ? | Risque | Expérience qui la valide |
|---|---|---|---|---|---|
| **C1** | Allocation native par région *bump* bornée, sans en-tête | `cons` 32 → 16 o ; nœud 48 → 32 o (gains de layout calculés, benchmark à refaire) | **implémenté** dans `mir_qbe.zig` ; WASM possède déjà son bump régional distinct | moyen | valider les programmes allouant, mesurer RSS/temps, vérifier le dépassement 16 MiB et comparer interpreter/QBE/WASM |
| **C2** | Tableau de bits en bibliothèque Heaven (`band`, `shl`, `shr` existent dans le MIR) | drapeaux 1 o → 0,125 o (×8 de plus), soit 5 M drapeaux en 0,6 Mo | **non** | faible | `core/std/bitset.hvn`, même crible ; comparer au crible octet |
| **C3** | Fusion comparaison + branchement dans le backend QBE | 4 à 5 instructions de moins par condition (F6) ; pas de gain mémoire | non | faible | mesurer `fib 32` natif avant / après |
| **C4** | TCO à travers plusieurs jointures `phi` (F3) | supprime le plantage des fonctions à clauses sur 1 M éléments | non | moyen | `list_ints` version à clauses à 1 M |
| **C5** | En-tête d'objet (genre + longueur) | O(1) pour `string_length`, égalité sûre ; **coûte 8 o** en arène et en WASM, 0 o en glibc (§3) | **oui** (layout) | moyen | `string_len` : 11 µs/appel → O(1) ; `list_ints` en arène : 16 → 24 o |
| **C6** | Largeur de champ par type (`i8`/`i16`/`i32` dans les constructeurs) | dépend du type de données : aucun benchmark du dépôt n'a de champ petit | **oui** (classes de représentation, A2) | élevé | nécessite D1 et un type de données réel à champs petits |
| **C7** | Tag sur 1 octet fusionné avec un petit champ | un constructeur à 1 champ booléen : 16 → 8 o | **oui** | élevé | idem C6 |

Ordre conseillé : **C3 et C4** (corrections sans modèle), **C1** (gain le plus fort pour le moins
de risque, sans toucher au MIR), **C2** (Heaven seul), puis décision D2 avant C5 et A2 avant C6/C7.

## 7. Non mesuré

- défauts de cache et compteurs matériels (conteneur sans PMU) ;
- RSS du backend WASM (pas de `wasmtime` réel dans cet environnement : un *shim* Python seulement) ;
- coût de la distribution de clauses (`cons`/ADT) comparé à `if` : seul le plantage F3 est établi ;
- autres cibles que Linux x86-64 (`--target aarch64`, macOS) ;
- allocation de fermetures et de thunks (layout lu, coût non mesuré) ;
- proportionnalité de `string_length` à la longueur (un seul point, 1 MiB).

## 8. Reproduire

    bash bench/representation/run.sh /chemin/heaven ReleaseFast

Programmes dans `bench/representation/programs/` (`flags_u8`, `flags_i64`, `list_ints`,
`tree_adt`, `string_len`, `fib_control`), résultats dans `results.md` et `results.json`.
`list_ints` somme avec `head`/`tail` et non avec des clauses, à cause de F3.
