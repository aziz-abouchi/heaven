# Mémoire — conception

**Date** : 2026-12-25
**Statut** : wrappers Heaven P0 livrés ; DataStack MIR, région QBE et bump WASM intégrés ; contrat commun et ownership statique encore partiels.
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
- **Niveau 3** — objectif long terme, non livré : QTT vérifiée,
  ownership et durées de vie prouvés, `store.pool` stable, drop-reuse / FBIP.
  Les quantités sont conservées dans le Core pour les signatures prises
  en charge, mais leur enforcement n'est pas encore implémenté.

C'est cette cible qui répond à l'exigence "Heaven gère sa mémoire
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

- **Interpréteur MIR — livré, PR #44 fusionnée** : `DataStack` borné,
  réservation via le page allocator, alignement configurable, adresses stables,
  `mark/rewind/reset`, mesure du pic et erreurs de dépassement. Capacité par
  défaut : 16 MiB, configurable par `Options.max_data_bytes`.
- **QBE natif — livré, PR #45 fusionnée** : région BSS statique de 16 MiB,
  bump-pointer aligné sur 16 octets, contrôles de taille négative, overflow et
  capacité ; `raw_free` est un no-op. L'épuisement termine explicitement par
  `hlt` dans le profil freestanding. La région est globale au processus et
  non thread-safe.
- **WASM — livré, PR #46 fusionnée** : bump-pointer `$__bump` dans la mémoire
  linéaire, curseur `$region_top`, alignement 8 octets, calculs contrôlés et
  croissance par `memory.grow`. `raw_free` est un no-op. La région est monotone
  à l'échelle de l'instance ; aucun reset par acteur/tâche n'est encore fourni.
- **Non livré** : rewind automatique par portée, analyse d'échappement,
  placement statique du nombre de régions, propriété par tâche/acteur,
  transferts de régions, intégration aux continuations et enforcement QTT
  pour l'ownership mémoire.
- **Dette existante** : `Env` utilise encore un compteur de références.
  Il ne doit pas devenir le modèle d'ownership de Heaven ; sa suppression
  attend l'audit des captures, thunks et continuations.
- **Important** : les trois backends utilisent des bump allocators, mais pas
  le même allocateur physique. Ils doivent converger sur un contrat commun,
  pas sur une implémentation unique.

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

- relier `core/std/memory.hvn` au contrat de régions commun, sans faire
  de `raw_alloc` un accès implicite à une région globale,
- exposer des snapshots structurés des régions (`used`, `capacity`, `peak`,
  propriétaire, génération) via l'API d'observabilité Hab,
- ajouter un magic ou provider `@mem_stats` avec portée explicitement identifiée,
- QTT temps/énergie (hors scope actuel),
- auto-hébergement complet (phase E en cours).

## Consommateurs actuels et intégration future

Les trois régions ont déjà des consommateurs distincts : l'interpréteur MIR,
le backend QBE et le backend WASM. Elles ne constituent pas encore un contrat
unique de runtime. Le CAS/E-Graph, le serveur HTTP Heaven et le Workbench Hab
sont des consommateurs prioritaires pour les régions temporaires et les
snapshots bornés.

La migration ne doit pas créer une arène globale par requête sans preuve de
non-échappement. Chaque région devra être associée à un propriétaire réel
(exécution, tâche, acteur, session ou passe de compilation) et à une durée de
vie vérifiable.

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


## MemoryCore — contrat cible et frontières de preuve (2026-12-30)

Le chantier #850 formalise la convergence entre QTT, ownership, régions, continuations, acteurs et budgets. Cette section précise les décisions qui servent de garde-fous pendant l'audit et l'implémentation ; elle ne décrit pas des fonctionnalités déjà livrées.

### Vocabulaire normatif

- **Multiplicité QTT** : contrainte sur le nombre d'utilisations d'une valeur. Elle ne prouve pas, à elle seule, où se trouve la valeur ni qui la détruit.
- **Ownership** : autorité unique de déplacer, détruire ou transférer une ressource. Un move invalide l'accès du propriétaire source.
- **Borrow partagé** : accès en lecture dont la durée est bornée par celle du propriétaire ; il ne confère aucun droit de mutation.
- **Borrow exclusif** : accès mutable unique, incompatible avec tout autre emprunt vivant qui pourrait observer ou modifier la même ressource.
- **Région** : domaine de stockage possédé, avec génération, capacité, durée de vie et règle de destruction explicites.
- **Destruction** : opération déterministe, exactement une fois, sur tous les chemins normaux et d'erreur couverts. Elle n'est pas synonyme de reset d'arène si des références peuvent encore s'échapper.

### Décisions de séparation

1. QTT 0/1/ω et ownership sont deux analyses liées mais distinctes. 0 permet l'effacement uniquement si aucune obligation runtime ou effet n'est supprimé ; 1 impose une consommation/transmission unique ; ω n'autorise ni mutation partagée implicite ni durée de vie illimitée.
2. Heaven n'expose pas de heap d'objets généraliste avec durée de vie implicite. Des providers internes peuvent néanmoins réserver des pages et implémenter des data stacks, régions, pools/slabs ou buffers spécialisés. Le choix du provider reste explicite et mesurable.
3. Les références portent une provenance de région et une contrainte de durée de vie. Une valeur ne peut pas s'échapper vers un propriétaire plus long sans transfert, copie ou preuve de prolongation valide.
4. Les continuations possèdent les régions et ressources qu'elles capturent. Capture, restauration, annulation et destruction doivent avoir des transitions distinctes et générationnelles. Une continuation one-shot transfère ses ressources linéaires ; le multi-shot exige une stratégie explicite de copie ou de partage immuable.
5. Un message accepté dans une mailbox transfère l'ownership uniquement au point de linéarisation de l'admission. Un message rejeté laisse l'ownership au producteur. Le transport réseau distingue move local, copie et sérialisation distante.
6. Les régions temporaires de compilation peuvent être reset en bloc seulement après vérification de l'absence d'échappement. Elles ne constituent pas une exception au modèle d'ownership.

### Tranches d'implémentation et ordre de dépendance

- **A — Audit** : inventorier allocations, propriétaires, frees, compteurs de références, captures, buffers et allocateurs. Résultat attendu : matrice fichier/symbole/propriétaire/durée de vie/risque, sans changement sémantique.
- **B — Core contract** : définir les formes Core des régions, moves, emprunts, drops et provenance ; spécifier les erreurs et chemins de contrôle.
- **C — Validator** : vérifier les chemins normaux, branches, retours, erreurs, captures et cycles ; produire des diagnostics négatifs minimaux.
- **D — MIR** : préserver les obligations d'ownership et de région jusqu'aux backends, avec vérification indépendante des transformations.
- **E — Runtime** : intégrer successivement data stacks, acteurs, mailboxes, continuations et I/O. Les migrations sont gated par leurs contrats de concurrence et d'annulation (#723, #724, #726, #793).
- **F — Optimisations** : drop-reuse, fusion de régions et placement statique seulement après validation sémantique et mesures reproductibles.

### Statuts et interdictions de revendication

À ce jour, les data stacks et bump regions existants ne prouvent pas l'ownership statique, l'absence d'échappement ni la sûreté du rewind. La fusion de #847 corrige le cycle de vie des buffers possédés par ProofCore, mais ne clôt pas #823 et ne démontre pas la sûreté mémoire globale. Les tests, fuzzers et différentiels apportent des éléments de validation, pas une preuve formelle générale. Chaque propriété devra être marquée séparément : spécifiée, implémentée, testée, validée différentiellement ou formellement prouvée.
