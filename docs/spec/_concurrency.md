# Concurrence Heaven — conception

**Date** : 2026-09-29
**Statut** : SUPERSEDED 2026-10-19. MPST V0 (`stdlib/mpst.hvn`) + V1-runtime (`mpst_trace`) fonctionnels. Multipartite (V2) reste à faire (`_mpst_plan.md`).

> **Rectification d'état (2026-12-29).** Ce document conserve des décisions historiques, mais certaines formulations de C1 sur la préemption native décrivent une cible, pas une capacité démontrée. Le scheduler actuel sélectionne des tâches dans un coordinateur mono-thread ; il n'intègre pas encore un pool de workers OS et une continuation d'évaluateur reprenable de bout en bout n'est pas établie. Pour l'état réel et les gates, consulter `_preemptive_continuations_qtt.md` et `_parallelism_roadmap.md`. Ne pas déduire une exécution multi-cœur de l'existence des acteurs ou du scheduler.
**But** : figer la cible, poser les décisions, définir les prototypes.

## Constat

Heaven doit couvrir plusieurs modèles de programmation concurrente :

- Data parallelism (CPU/GPU)
- Streams (pipelines, I/O, événements)
- Actors (état isolé, messages)
- Relations (recherche parallèle, backtracking)
- Tasks/futures (concurrence structurée)
- Reactive (propagation de changements)
- Distributed (essaim)
- Supervision (résilience)

**Ces modèles ne doivent pas devenir 8 systèmes indépendants.**

## Hiérarchie

PROGRAMMATION    actors / reactive / async
    ↓
COMMUNICATION    channels / mailboxes / streams
    ↓
CONCURRENCY      fibers / coroutines / tasks / continuations
    ↓
SCHEDULING       workers / work-stealing / priorities
    ↓
EXECUTION        OS threads / WASM / CPU / GPU / peer

## Distinctions fondamentales

**Fiber** ≠ **Coroutine** ≠ **Generator** ≠ **Stream**

| Concept      | Définition                                 |
|--------------|--------------------------------------------|
| Fiber        | Unité d'exécution légère avec sa pile      |
| Coroutine    | Calcul suspendable (`resume`/`yield`)      |
| Generator    | Producteur de valeurs (`yield T`)          |
| Stream       | Abstraction de séquence (0..n valeurs)     |

## Noyau proposé — 5 primitives

Tout le reste (actor, channel, task, stream, future) doit émerger de :

| Primitive | Type                                | Rôle                    |
|-----------|-------------------------------------|-------------------------|
| `spawn`   | `(computation) → ProcessId`         | Créer un process        |
| `send`    | `(ProcessId, Message) → Unit`       | Envoyer à une mailbox   |
| `recv`    | `(ProcessId) → Message`             | Lire sa mailbox         |
| `yield`   | `() → Unit`                         | Suspendre le process    |
| `self`    | `→ ProcessId`                       | Identité                |

Dérivés :
- `Actor` = process + send/recv + état isolé + comportement
- `Channel` = send/recv + file + backpressure
- `Task` = spawn + send + await (recv résultat)
- `Stream<T>` = handler de l'effet `Yield<T>`
- `Future<T>` = process + send résultat
- `Supervisor` = process qui reçoit les crash events

**Zéro nouvelle primitive dans le noyau CIC** — ce sont des effets
algébriques, cohérents avec `perform`/`handle` existants.

## Le process Heaven

Heaven Process
 ├── état d'exécution (continuation/stack)
 ├── mailbox
 ├── process id (PID)
 ├── capabilities
 └── scheduling metadata

**Pas** : Heaven process = OS thread.

Des milliers/millions de processes multiplexés sur quelques workers OS.

## PID et distribution

PID = <NodeId, ProcessId, Generation>

`send(pid, msg)` est agnostique de la localité :
- même worker
- autre CPU
- autre nœud
- autre continent

Le runtime résout.

## Préemption

**Trois options** :

1. Safepoints instrumentés par le compilateur (5-15 % de surcoût)
2. Signaux + timer (fragile, spécifique plateforme)
3. Coopératif (yield, recv, allocations)

**État actuel** : `engine_expr.zig` a un `engine.fuel` (réduction
budget). En interprété, la préemption est déjà possible. En natif,
elle n'existe pas.

## Décisions à trancher (C1-C5)

### C1 — Stackful vs stackless (TRANCHÉE : hybride sémantique-unifiée)

**Décision** : un seul modèle sémantique, deux implémentations
runtime selon la cible.

**Modèle sémantique commun** :
- `spawn` / `tell` / `recv` / `yield` sont des effets algébriques.
- Le comportement observable est identique partout pour du code qui
  `yield` à intervalles raisonnables.
- L'utilisateur ne distingue pas les deux modes au niveau source.

**Sémantique garantie : coopérative**. Un process s'exécute jusqu'à
ce qu'il atteigne un point de suspension (`yield`, `recv` bloquant,
allocation majeure). **Pas de préemption garantie** — la préemption
native est un confort, pas un contrat.

**Implémentation native** :
- Stackful : chaque process a sa pile (~2-8 KB).
- Préemption **best-effort** via reduction budget + safepoints.
- Confort : un process CPU-bound ne bloque pas son worker.
- Nombre pratique : ~100k processes sur 32 GB.

**Implémentation WASM** :
- Stackless : continuation heap-allocated (~100-200 B).
- Transformation CPS au comptime (ou Asyncify, à évaluer).
- Strictement coopératif : un process qui ne `yield` jamais bloque
  son worker.
- Nombre pratique : ~1M processes sur 4 GB wasm memory.

**Ce qui reste unifié** :
- Le compilateur produit deux backends depuis une même source.
- Le frontend, MIR, elab, tactics : identiques.
- L'installation du handler par défaut est cible-spécifique.
- Les invariants sémantiques (FIFO, isolation, pas de shared mutable
  state) sont identiques.

**Ce qui diverge** :
- Le scheduler (préemptif vs coopératif).
- Le layout mémoire (stack vs continuation).
- Le coût du `spawn` (plus cher en stackful).

**Sous-décisions ouvertes** :
- Faut-il permettre à l'utilisateur de forcer un mode ? (Défaut :
  auto par cible, override possible pour tests.)
- Comment tester l'équivalence entre backends ? (Suggestion :
  `test_suite.hvn` partagé, exécuté sur les deux, contrainte : les
  tests doivent être coopératifs.)
- Comment gérer le CPU-bound en WASM ? (Suggestion : injection de
  safepoints par le compilateur à intervalles réguliers, coût ~5 %.)

**Justification du choix hybride plutôt que stackless partout** :
- Le natif préemptif est plus simple pour l'utilisateur (pas de
  « yield coloring »).
- Le stackful natif est éprouvé (BEAM, Go).
- Le stackless WASM est obligatoire (pas d'autre choix en WASM).
- Le coût de double maintenance est **concentré sur les schedulers**,
  pas sur la sémantique.

### C2 — Migration : gestion des `Id` (TRANCHÉE : cible Option D)

**Problème** : `Id` dans `expr.zig` est un `u32` index local dans
`Store.nodes`. Migrer un process entre nœuds invalide ses `Id`.

**Quatre options** :

| Opt | Mécanisme | Coût | Compatible hash-consing |
|-----|-----------|------|------------------------|
| A | Re-sérialiser tout le Store avec le process | ×1000 mémoire | ✅ (tout voyage) |
| B | `Id` content-addressed (`hash(structure)`) | Refonte `Store` | ❌ (perd le hash actuel) |
| C | Store distribué, `Id = (NodeId, LocalId)` | Complexité énorme | ❌ (latence partout) |
| D | **Lazy closure copy** | ∝ taille du process | ✅ (dedup à réception) |

**Décision** : **Option D** pour Prototype 4 (distribution).
Report de l'implémentation — pas nécessaire pour Prototype 3
(scheduler mono-node).

### Option D en détail

Un process ne référence **pas** tout le Store. Il référence :
- son état courant
- les messages de sa mailbox
- les closures des handlers (dans `engine.fns`)

À la migration :
1. Calculer la **clôture** des `Id` accessibles depuis ces racines.
2. Sérialiser ce sous-Store (avec re-numérotation locale).
3. Transmettre.
4. Décoder sur le nœud cible, en **re-hash-consant** contre le
   Store existant (dedup automatique si `nodeHash` correspond).
5. Traduire les `Id` du process vers les nouveaux `Id` locaux.

**Coût** : proportionnel à la taille de la clôture, pas à tout
le Store. Typiquement ~100x plus petit que Option A.

**Seed existant** : `proof_helpers.copyIdBetweenStores` fait déjà
une mini-version (copie un seul `Id` entre deux Stores). À
étendre récursivement pour Option D.

### Sous-décision actée

**Un process est lié à un Store instance à un instant donné.**
À la migration, ses `Id` sont **réécrits** vers le Store cible.
Le `Process` struct (Prototype 1/2-lite) reste tel quel — pas
de modification à faire tant que la migration n'est pas implémentée.

### Pré-requis pour Option D

1. ✅ `Store.applyArgs` (0f13f22) — itération propre sur les args.
2. ⏳ Migrer les 181 sites `span_a.slice` restants (progressif).
   Sans ça, la clôture d'un process peut contenir des nœuds
   mal-formés.
3. ⏳ `copyIdBetweenStores` → `copyClosureBetweenStores`
   (récursion sur tous les `Id` atteignables + dédup par hash).
4. ⏳ Format de sérialisation partielle (sous-Store) — extension
   de `serialize.zig` HVN1.

### Critère de bascule Option A → D

Option A (envoyer tout) reste viable tant que :
- Store total < ~10 MB
- Migration < ~10 ms de latence acceptable

Au-delà, Option D devient nécessaire. À évaluer à Prototype 4.

### C3 — Préemption native (TRANCHÉE : reduction budget + safepoints)

**Contexte C1** : sémantique garantie coopérative. La préemption
native est un **confort**, pas un contrat. Mais elle est nécessaire
pour ne pas bloquer un worker sur un process CPU-bound.

**Options** :
- Safepoints instrumentés par le compilateur (~5 % surcoût)
- Signaux + timer (fragile, plateforme-spécifique)
- Reduction budget uniquement (équivalent à coopératif enrichi)

**Décision** : **reduction budget + safepoints**.

**Mécanisme** :
1. **Reduction budget** : `engine.fuel` décrémenté **dans `evaluate`**
   (pas seulement à l'entrée `eval`, comme aujourd'hui). Chaque
   appel récursif consomme du budget.
2. **Safepoints natifs** : tous les N blocs de base (MIR), insertion
   d'un check `if (fuel == 0) suspend()`.
3. **WASM** : réduction budget seule (coopératif strict), pas de
   safepoints (pas de stack indépendante pour suspendre).

**Budget par défaut** : à calibrer. Proposition : 10⁶ unités
(≈ 100 μs sur hardware récent). Suspendu → requeue en fin de queue.

**Coût** : ~5 % en natif. Zéro en WASM (le programmeur `yield`
explicitement).

**Différé à Prototype 3** : implémenter la décroissance par
`evaluate` (facile), les safepoints MIR (chantier dans le backend
x86_64).

### C4 — Modèle de faute (TRANCHÉE : structured concurrency)

**Options** :
- BEAM (supervisors, let-it-crash, liens/monitors)
- Structured concurrency (Trio, Kotlin : scopes, pas de dangling)

**Décision** : **structured concurrency**.

**Raisons** :
1. Cohérent avec QTT (une tâche dans un scope `linear` ne peut pas
   survivre au scope).
2. Cohérent avec zéro GC (lifetime explicite, pas de supervision
   à la BEAM qui exige un runtime lourd).
3. Évite les processus orphelins (pas de « task leak »).
4. Compatible avec `spawn` (un `spawn` hors scope est une erreur de
   compilation).

**Sémantique** :
- `scope { t1; t2; t3 }` — tous les enfants doivent terminer avant
  que le scope retourne.
- Si un enfant crash : le scope crash (propagation par défaut).
- `try` / `catch` autour d'un scope pour rattraper.
- Annulation : un `yield` sur un scope annulé lève `Cancelled`.

**Pas de supervisor pattern** : pas de redémarrage automatique.
Un crash est une erreur propagée, pas un événement à surveiller.

**Différé à Prototype 3** : `scope` comme magic symbol ; la
propagation par défaut est déjà ce que fait un arbre d'exécution
synchrone.

### C5 — Relation/search vs tasks (TRANCHÉE : sous-scheduler dédié)

**Problème** : `miniKanren` fait déjà de l'`interleave` (alternance
de streams). C'est un scheduler pour la recherche. Unifier avec le
scheduler de tasks est un problème de recherche — coûteux.

**Options** :
- Unifier (scheduler unique)
- Sous-scheduler dédié
- Paralléliser branches racines

**Décision** : **sous-scheduler dédié**.

**Raisons** :
1. La recherche a un état propre (substitution, backtracking) qui
   n'a rien à voir avec les tasks.
2. L'interleave kanren est un choix algorithmique (fairness,
   complétude) ; ne pas le mélanger avec les priorités scheduler.
3. Le sous-scheduler **partage le même pool de workers** — c'est
   une politique, pas un runtime séparé.

**C'est l'exception assumée** au principe « un seul scheduler ».

**Concrètement** :
- `engine.logic_search` : listes de branches actives, prochain
  pas à exécuter par `interleave`.
- Intégration : `engine.scheduler.tick()` peut exécuter un pas
  logique si aucune task n'est prête.
- Politique par défaut : fifo interleave (comportement actuel).

**Parallélisation** : optionnelle. Deux branches indépendantes
peuvent être exécutées sur deux workers si `engine.logic_parallel`.

**Différé** : pas nécessaire avant Prototype 3 (le scheduler
mono-node peut laisser la logique séquentielle).


## Scheduler

Heaven Scheduler
 ├── Run Queue par worker
 ├── Work stealing
 └── Politiques : affinité, priorité, QTT, effets, énergie, thermique

**Contrainte architecturale** : aucun modèle de haut niveau ne doit
avoir son propre scheduler. Actor/coroutine/task/stream/relation sont
des modes d'usage du **même** scheduler.

## QTT et concurrence

QTT est **statique** (0/1/ω). Utile pour :
- Ownership (qui possède une tâche)
- Duplication (stream `1` vs `ω`)

**Pas** pour :
- Budget énergétique
- Migration
- Priorité

Ces derniers relèvent du **cost model runtime**, pas du type system.
À nommer séparément.

## Plan prototype

### Prototype 1 (1 session) — Modèle local minimal

- `spawn`, `send`, `recv` comme effets sur `perform`/`handle`
- Pas de préemption native
- Pas de migration
- Pas de distribution
- Objectif : valider que le modèle composable fonctionne

### Prototype 2 (2-3 sessions) — Scheduler + Yield

- Ajouter `yield` + scheduler à réduction budget
- 3-4 processes concurrents interprétés
- Comparer avec `runtime/actor/` existant
- Objectif : mesurer la surcharge du scheduler

### Prototype 3 (session dédiée) — Trancher C1

- Choisir stackful vs stackless
- Implémenter le scheduler qui va avec
- Objectif : premier benchmark million-process

## Découvertes — Prototype 1 (2026-09-29)

### Découverte 1 — QTT `linear` trop strict pour un handle concurrent

Un `ProcessId` est utilisé **deux fois** dans un cycle typique :
une fois pour `tell`, une fois pour `recv`. `let linear p = ...`
refuse (violation). Contournement actuel : `let many p = ...` dans
les tests.

**Conséquence pour Prototype 2+** : il faudra trancher une
multiplicité adaptée :
- `many` par défaut pour les ProcessId (simple, mais perd la
  discipline)
- nouvelle multiplicité (`linear-write`, `shared-read`...) — cohérent
  avec Rust (`self` vs `&mut self`)
- `tell` consomme, `recv` renvoie un nouveau handle (`linear` strict)

**À trancher avant le scheduler.**

### Découverte 2 — `spawn` ignore ses arguments

Signature actuelle : `spawn(handler, init_state)`. Les deux arguments
sont évalués puis **jetés**. Le process créé est une mailbox nue.

**Trois options pour Prototype 2** :
- **A** : `spawn(fn, init)` réveille le handler à chaque message
  (sémantique BEAM)
- **B** : `spawn()` 0 args, mailbox pure (état actuel)
- **C** : les deux, avec `spawn` vs `spawn_actor`

**Recommandation** : garder B pour Prototype 2 (le scheduler n'a pas
besoin de sémantique acteur), puis A pour Prototype 3.

## Prototype 2 — Scheduler + Yield (plan)

**Objectif** : valider que plusieurs processes peuvent se coordonner
sans bloquer le thread principal.

**Cible** :
- `yield()` : suspend le process courant, cède la main
- Scheduler à réduction budget : quand `engine.fuel` atteint 0,
  le process est suspendu et un autre prend la main
- Test : 3 processes qui s'envoient des messages en boucle

**Hors-scope** :
- Pas de préemption native
- Pas de threads OS
- Pas de distribution

## État des prototypes (2026-09-29)

| Prototype | Statut | Livré |
|---|---|---|
| **1** — spawn/tell/recv | ✅ | mailboxes FIFO, 3 tests |
| **2-lite** — spawn(fn,init) + run(pid) | ✅ | handler + state + drain, 2 tests |
| **2 (vrai)** — scheduler + yield | ⏳ | nécessite continuations |
| **3** — préemption native | ⏳ | dépend de C1 |

**Scope Prototype 1 + 2-lite** : validation du noyau 5-primitives
en mode **caller-driven, non-préemptif**. Le modèle mental « process
= mailbox + handler + state » fonctionne localement.

**Scope restant (Prototype 3)** : ce qui exige les décisions C1-C4
(stackful/stackless, préemption, faute, relation/search). Chantier
multi-sessions, à démarrer à froid.

## Ce qui existe déjà dans le code

- `runtime/actor/` — acteurs locaux (mailbox, lifecycle, registry)
- `engine_expr.zig::fuel` — réduction budget
- `logic/kanren.zig::Stream::interleave` — scheduler miniKanren
- `runtime/swarm/runtime.zig` — squelettes distribués
- `runtime/scheduling` — ébauches

**À réutiliser**, pas réinventer.

## Ne pas faire

- Migration distribuée avant Prototype 3
- Préemption native avant C3 tranché
- WebRTC/peer avant Prototype 2 vert
- Un scheduler par paradigme
- Confondre QTT (statique) et budget (runtime)

## Le vrai danger

Vouloir tout implémenter. Finir avec 30 000 lignes de Zig, aucun cas
d'usage validé. La discipline D1-D7 s'applique ici : 5 primitives,
prototype local, tests, puis élargir.
