# Mémoire — conception

**Date** : 2026-10-13
**Statut** : P0 livré (couche Heaven), vision bootstrap à implémenter.
**But** : formaliser la gestion mémoire de Heaven dans la lignée QTT
+ Perceus/FBIP, et tracer le chemin de la couche actuelle vers le
bootstrap complet.


## Roadmap mémoire 3 niveaux (2026-10-27)

Déclencheur : crash Debug du serveur HTTP natif sous charge
(`!gop.found_existing` dans debug_allocator = heap corruption,
pas un leak). Détail : `docs/spec/_http_debug_crash.md`.

- **Niveau 1** — Arena par requête HTTP (band-aid, ~40 lignes) :
  masque le symptôme, ne fixe pas les slices dangling du pool.
- **Niveau 2** — Arena par éval (band-aid, ~50 lignes) :
  réduit la surface, préserve "expression pure = tout disparaît".
- **Niveau 3** — QTT (fix réel, multi-sessions, D19) :
  `linear`/`erased`/`many` vérifiés statiquement, `store.pool`
  linéaire (plus de réallocation sous slice tenue), drop-reuse / FBIP.

C'est le Niveau 3 qui répond à l'exigence "Heaven gère sa mémoire
plus finement que Zig" : le langage cesse d'emprunter les patterns
Zig bas niveau (interner long-vivant, ArrayListUnmanaged growable,
slices brutes) et utilise ses propres multiplicités.


## Décision d'architecture — mémoire sans heap généraliste (2026-12-25)

La cible Heaven est désormais explicite :

- **aucun GC à balayage** ;
- **aucun heap généraliste** exposé au programme ;
- **aucun refcount** comme stratégie de durée de vie ;
- aucune allocation dynamique dont la durée de vie serait implicite.

« Sans heap » ne signifie pas « sans mémoire dynamique ». Les valeurs dynamiques
vivent dans des *data stacks* et régions possédées, à capacité et durée de vie
explicites. Le système d'exploitation peut fournir une réservation de pages ;
cette réservation est le support physique/virtuel des data stacks, pas un
allocateur d'objets du langage.

### Hiérarchie des régions

1. **Valeurs fixes** : registres, frame natif, stockage statique.
2. **Data stack de tâche/appel** : bump-pointer, adresses stables jusqu'au
   rewind du propriétaire, restitution par déplacement du sommet.
3. **Régions possédées** : actor, session, nœud ou continuation. Leur transfert
   est explicite ; elles ne sont pas globalement accessibles.
4. **Régions temporaires** : parsing, typechecking, unification, CAS et e-graph.
   Elles sont des sous-régions à reset collectif, jamais un deuxième modèle
   d'ownership.
5. **Stockage persistant** : données explicitement sérialisées et versionnées ;
   ce n'est pas une zone d'objets vivants du runtime.

Les régions sont imbriquées lorsque les durées de vie le permettent. Une valeur
ne peut pas être référencée depuis une région plus longue que celle qui la
possède. Une référence vers une allocation extensible doit rester stable :
réservation suffisante, segments chaînés ou indices relatifs validés. Une
réallocation qui déplace silencieusement les valeurs est interdite.

### Apports de Goose et de Rattle

**Goose** fournit les idées de data stacks, croissance par bump-pointer,
construction inline, références stables, et preuve statique des durées de vie.
Heaven ne reprend pas ses restrictions de langage telles quelles : closures,
thunks, continuations, acteurs et données distribuées imposent plusieurs
régions et des transferts explicites.

**Rattle** inspire la discipline de vérification : obligations explicites,
contrats, sûreté mémoire et vérification indépendante des transformations.
Rattle ne constitue pas un exemple de langage sans heap ; Heaven ne copie donc
pas son modèle d'allocation.

### Règles QTT et propriété

- 0 : preuves/valeurs effacées, aucune représentation runtime.
- 1 : propriétaire unique ; consommation ou transfert exactement une fois.
- ω : usage multiple, mais pas permission implicite de mutation partagée.
  Les données partagées sont immuables ou protégées par une capacité/synchronisation
  explicite.
- Un drop restitue une région ou un objet uniquement quand aucune référence
  valide ne peut encore le désigner.
- drop-reuse réutilise un bloc compatible seulement après preuve de
  consommation et de compatibilité de layout/alignment.
- Un reset de région est interdit tant qu'une continuation, un acteur, une
  closure ou une valeur externe possède une référence dans cette région.
- Une continuation one-shot transfère ses ressources linéaires ; une
  continuation multi-shot devra copier explicitement l'état clonable ou
  partager des données immuables. Pas de clonage implicite par refcount.

### Statut d'implémentation, sans embellissement

- **Livré dans cette tranche** : src/runtime/memory/data_stack.zig, une
  structure bornée, sans allocateur interne, avec alignement, mark/rewind,
  reset, mesure du pic et erreurs de dépassement.
- **Intégré au MIR interprété** : Machine réserve une région de données
  bornée via le page allocator de la plateforme ; les instructions MIR alloc,
  __raw_alloc, chaînes et argv utilisent ce data stack. La région est libérée
  en une fois à la fin de l'exécution. Taille par défaut : 16 MiB, configurable
  par Options.max_data_bytes.
- **Backends compilés** : QBE utilise désormais une région BSS statique de
  16 MiB, bump-pointer aligné à 16 octets, sans `malloc`/`free` par objet.
  WASM possédait déjà une région bump dans sa mémoire linéaire, alignée à
  8 octets, avec `memory.grow` à la demande. Ces régions sont globales au
  processus/à l'instance, pas encore par tâche ou acteur ; `raw_free` est
  un no-op dans les deux backends.
- **Réserve sur l'interpréteur MIR** : `DataStack` n'alloue pas lui-même,
  mais `Machine.init` réserve son backing storage via
  `std.heap.page_allocator.alloc` (16 MiB par défaut). Il n'y a pas
  d'allocation d'objet individuelle dans le DataStack, mais le support
  physique est encore obtenu par l'allocateur de pages Zig.
- **Non livré** : rewind automatique par portée, analyse d'échappement,
  placement statique du nombre de data stacks, segments de croissance,
  QTT réellement vérifié pour l'ownership mémoire, intégration acteurs et
  continuations. La réservation du DataStack doit encore être déplacée
  derrière un fournisseur de pages/régions explicite pour satisfaire
  strictement la cible sans allocateur généraliste.
- **Dette existante** : Env utilise un compteur de références ; il ne doit
  pas devenir le modèle d'ownership de Heaven. Il sera remplacé après audit des
  captures, thunks et continuations, pas par une suppression aveugle du compteur.

### Propriétés du data stack V0

- L'abstraction ne possède pas son stockage et n'alloue jamais.
- Toute allocation est bornée et alignée ; un dépassement retourne
  OutOfMemory sans modifier le sommet.
- Les adresses déjà émises restent stables jusqu'au rewind/reset du propriétaire.
- mark/rewind ne rend pas encore le rewind sûr vis-à-vis des références :
  cette garantie appartient à l'analyse de régions/QTT à venir.
- Le V0 ne grandit pas automatiquement. La croissance future devra utiliser
  des segments chaînés ou une réservation virtuelle suffisamment grande, sans
  déplacer les segments déjà référencés.

## Principe

En mode **bootstrap complet** (Heaven bare-metal, auto-hébergé),
le développeur n'écrit **jamais** `malloc` ni `free` manuellement,
et **aucun GC à balayage** n'intervient. La gestion dynamique est
distribuée entre :

- le **compilateur** (analyse QTT + Perceus/FBIP),
- le **système de types** (multiplicités 0/1/ω),
- la **couche plateforme** (`core/platform/mod.hvn`).

## Qui déclenche alloc et free

Les instructions sont **injectées par le compilateur** lors des
passes d'élaboration et de génération (MIR).

### Analyse QTT

Chaque ressource est étiquetée avec sa **multiplicité** :

- `0` — effacée (preuve, spécification) : 0 octet au runtime.
- `1` — linéaire : consommée exactement une fois, propriétaire
  unique.
- `ω` — libre : partagée ou réutilisable.

Deux règles en découlent :

- **`free` / `drop`** : injecté à la fin de portée d'une valeur
  linéaire (`1`) non réutilisée.
- **`alloc`** : injecté à l'instanciation d'un constructeur
  (`Cons`, `Tuple`, `Lambda`) si aucun bloc compatible n'est
  disponible dans la chaîne de réutilisation.

### Perceus / FBIP — drop-reuse

Si le compilateur détecte qu'une structure linéaire est détruite
juste avant qu'une nouvelle structure de même taille soit allouée
(ex. `map` sur une liste), la paire `free` + `alloc` est remplacée
par un **`drop-reuse`** : la mémoire est modifiée directement,
sans passage par l'allocateur système.

C'est le point-clé de l'approche « Functional But In-Place »
(FBIP) : des algorithmes fonctionnels purs, zéro réallocation
supplémentaire en régime permanent.

## Quand sont-ils déclenchés

- **`alloc`** : à l'évaluation d'un constructeur ou d'une lambda,
  si aucun bloc n'est réutilisable.
- **`free`** : au point de consommation finale (*last use*) d'une
  variable linéaire. La mémoire est restituée immédiatement —
  pas d'accumulation de mémoire morte, pas de pics GC.

## Comment au niveau bas niveau

En bootstrap autonome (sans libc hôte), les fonctions `alloc` et
`free` vivent dans `core/platform/mod.hvn` :

    alloc : Int -> Ptr
    free  : Ptr -> Int -> Unit

    alloc = sys.alloc
    free  = sys.free

Trois familles d'implémentation selon la cible :

### Linux x86_64 / ARM64

- `alloc size` → `@syscall mmap` (syscall 9 sur x86_64, 222 sur
  ARM64) : pages anonymes au noyau.
- `free ptr size` → `@syscall munmap` (11 sur x86_64, 215 sur
  ARM64) : restitution au système.

### Bare-metal / noyau d'OS (mode Vinix-like)

- `alloc` : allocateur de pages noyau (bump pointer ou buddy
  allocator).

### WASM (`wasm32-freestanding`)

- `alloc` : extension directe de la mémoire linéaire via
  `memory.grow`, ou gestionnaire de mémoire de l'hôte.

## Cas des calculs temporaires — arènes

Pour les structures éphémères (typage, unification miniKanren,
E-Graphs, sessions parsing), Heaven alloue les nœuds dans un
**`TermPool` par arène** (`std.ArrayListUnmanaged` côté Zig,
`Arena` côté Heaven).

Principe :

- **Aucun `free` individuel** pour chaque sous-terme logique.
- À la fin de la requête ou de la passe, **l'arène entière est
  libérée d'un seul bloc** via `arena.deinit()`.
- Zéro fuite par construction.

## État actuel (P0 — livré le 2026-10-13)

**`core/std/memory.hvn`** existe et fournit :

    alloc size         = (raw_alloc size)
    dealloc ptr size   = (raw_free ptr size)

    data Arena = MkArena Int Int Int
    arena_new cap
    arena_alloc a size    -- (pair ptr arena')
    arena_reset a
    arena_deinit a
    arena_used / arena_cap / arena_remaining

    memcpy64 src dst n

Chargé au boot via `std_loader.zig` (avant `list.hvn`).
Tests : `tests/test_memory.hvn` (14/14).

Ce qui est **livré** :

- couche mémoire Heaven, wrappers sur `raw_alloc`/`raw_free`,
- `Arena` bump-pointer immutable,
- `memcpy64` (encore naïf, à optimiser via un vrai magic).

Ce qui **reste à faire** :

- migrer `http.hvn`, `fs.hvn`, `net.hvn`, `json.hvn` vers la
  couche `memory.hvn`,
- exposer `engine.memory` (arène Zig contrôlée par Heaven) pour
  que `raw_alloc` pointe dedans,
- ajouter un magic `@mem_stats` pour le monitoring,
- QTT temps/énergie (hors scope actuel),
- auto-hébergement complet (phase E en cours).

## Premier consommateur cible — Vessel

**Vessel** (ancien serveur web, IDE, monitoring) est un vestige
en cours de remplacement par la stack HTTP Heaven-native. Il
utilise actuellement beaucoup d'allocations éphémères (E-Graph
viewer, monitoring process, ressources).

C'est le **premier client réel** de `memory.hvn` + `Arena` :
une arène par requête HTTP, libérée en bloc à la fin de la
requête.

## Dettes identifiées

- **Multi-shot continuations** : clonage d'environnement, à
  concevoir (voir `_continuations.md`).
- **QTT temps/énergie** : extension du système de multiplicités
  à des dimensions physiques (hors scope V0).
- **ABI C** : mentionnée dans le book, absente du code
  (remplacée par `@nom` + `raw_syscall`).


## Audit comparatif mémoire : Goose et Rattle

**Audit de conception réalisé le 2026-12-25.** Les principes transposables,
les différences et les limites sont décrits dans la décision d'architecture
ci-dessus. Le modèle Goose n'est pas copié à l'identique : Heaven doit prendre
en charge closures, thunks, continuations, acteurs et données distribuées.

Restent à mesurer avant toute optimisation :

- [ ] Baseline de mémoire et de temps sur la suite native et les tests diff.
- [ ] Attribution des octets par Store, MIR, E-Graph, Agent et runtime.
- [ ] Mesure du pic, du volume réservé, du volume réellement touché et des
      bytes retenus par continuation/acteur.
- [ ] Comparaison data-stack vs arènes existantes sur les charges réelles.
- [ ] Préserver le leak check, les tests différentiels et les invariants QTT.

La baseline historique (~2,0 Go sur la suite 98 tests, binaire Debug,
2026-11-24) n'est pas une mesure de référence reproductible tant que la
commande, le commit, la machine et la configuration ne sont pas consignés.
