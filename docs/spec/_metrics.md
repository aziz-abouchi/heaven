<!--
Cette spec utilise la notation pseudo-Heaven de _platform.md
(signatures descriptives, marqueurs de precision). Voir le
preambule de _platform.md.
-->

# Métriques et profiling Heaven — conception

**Date** : 2026-09-30
**Statut** : spécification avec fondations ABI et profilage natif partiellement implémentés. La collecte exhaustive et l'effet `profile {}` restent à réaliser.
**But** : fixer le contrat du profiling, du typage des métriques,
et de la boucle `Metrics → EGraph → Proof`.
Dépend de `_platform.md` (P1-P5, précision) et `_runtime.md`
(§Contraintes imposées à `_metrics.md`).

## État d'implémentation — 2026-12-25

Le modèle ABI `Precision`, `Metric`, `Profile`, `ProfileTree` et HVP1 existe déjà
dans `src/platform/abi/`. Les collecteurs OS exposent des mesures partielles
(Linux : usage processus, énergie RAPL et température thermique ; macOS
et Windows : usage processus, énergie/température indisponibles).

Le correctif du 2026-12-25 dans `src/core/profiler.zig` ferme une
ambiguïté importante : une lecture énergétique échouée ou un compteur
qui repart à zéro ne produit plus une consommation artificielle de
zéro. `ResourceMetrics` expose des valeurs optionnelles ; les compteurs
non implémentés restent indisponibles. Le temps CPU est calculé à
partir de l'usage processus, et le RSS utilise le champ normalisé en
octets.

**Ce n'est pas encore un moniteur complet.** Il manque notamment :
attribution réseau par processus, RSS courant, compteurs CPU matériels,
compteurs d'allocations, températures multi-capteurs, puissance
instantanée et budgets effectivement appliqués par le scheduler. Les
mesures globales de `/proc/net/dev` ne devront jamais être présentées
comme une attribution à un processus.
## Constat

`src/core/profiler.zig` implémente `Profiler{start, stop}`
retournant un `ResourceMetrics`. Depuis le 2026-12-25, les mesures
non disponibles sont représentées par `null` et non par zéro ; les
champs non collectés (cycles, instructions, allocations, réseau)
restent explicitement indisponibles. Le pic RSS est normalisé en octets
et la température n'est lue que si l'appelant choisit explicitement
une zone thermique. L'énergie RAPL reste une mesure du domaine matériel
(package), pas une attribution au processus :

    ResourceMetrics {
        energy_joules            : ?f64,
        memory_peak_bytes        : ?u64,
        cpu_cycles               : ?u64,
        cpu_instructions         : ?u64,
        memory_allocations       : ?u64,
        memory_bytes             : ?u64,
        network_bytes_sent       : ?u64,
        network_bytes_recv       : ?u64,
        wall_time_ns             : ?u64,
        cpu_time_ns              : ?u64,
        cpu_usage_percent        : ?f64,
        temperature_millicelsius : ?i64,
    }

`src/platform/profiler_linux.zig` lit RAPL directement :
`/sys/class/powercap/intel-rapl/intel-rapl:0/energy_uj`, sans
capability, sans distinguer mesure de l'estimation. Un appelant qui
reçoit `energy_joules = 0.0` ne peut pas savoir si :
- l'énergie mesurée est réellement 0 (impossible physiquement),
- RAPL n'existe pas sur cette machine,
- la lecture a échoué silencieusement (`catch 0`).

Quatre problèmes structurants :

1. **Pas de précision typée**. `f64` et `u64` nus — contrairement
   à `_platform.md` P3.
2. **Pas de capability**. La lecture RAPL est un accès device qui
   exige `EnergyCap` (`_platform.md` P1).
3. **Pas scopé**. `start()` / `stop()` manuels violent la
   contrainte 1 de `_runtime.md` : `Profile` doit être un effet
   scopé (`bracket`).
4. **Pas un terme**. `ResourceMetrics` est un struct C non
   réifiable : impossible de le hasher, comparer, stocker, ou
   l'injecter dans un `EGraph`.

## Décision structurante — `Profile` est un terme

Un `Profile` est une **valeur du langage**, pas un log :

    Profile {
        id          : ProfileId,           // hash stable
        parent      : Option<ProfileId>,   // pour les profils imbriqués
        metrics     : Map<MetricKind, Metric>,
        scope_kind  : ScopeKind,           // local | remote | ...
    }

Propriétés requises :

1. **Hashable**. `id = hash(scope_kind || metrics)` — deux profils
   identiques ont le même `id`.
2. **Comparable**. `profile.diff(p1, p2) : ProfileDiff` — compare
   les métriques disponibles dans les deux.
3. **Stockable**. `store.put(profile_id, profile)` — la sérialisation
   est une extension de `serialize.zig` HVN1 (voir `_serialize.md`).
4. **Injectible**. `profile.metrics` peut alimenter un `EGraph` —
   voir §Boucle Metrics → EGraph → Proof.

Un `Profile` n'est **pas** un `ResourceMetrics` réifié. C'est une
structure qui porte des métriques **typées par précision et par
disponibilité**, avec son identité stable et sa relation de
parenté.


### Implémentation (2026-09-30)

Voir `src/platform/abi/profile.zig` : `Profile` est une struct
avec 7 champs `Metric(T)` + `id`, `parent`, `scope`. `computeId()`
fait le hash content-addressed (Wyhash sur les 7 champs + parent +
scope). 22 tests.

`ProfileId` = `u64`. `ScopeKind` = `local | remote | nested`.

## Typage des métriques

Chaque métrique porte **trois informations** : sa valeur, sa
précision, sa source. Conforme à `_platform.md` P3.

### Types de précision

    Precision = Measured | Estimated | Unavailable

Pour les durées :

    Monotonic<Rigorous>   // insulated, monotone, garanti
    Monotonic<Standard>   // monotone, peut subir NTP/freq
    Monotonic<Unavailable>

### Types de métrique

    Metric<T, P: Precision> =
        | Value(T)         // mesure disponible à precision P
        | Unavailable     // plateforme ne fournit pas

Une opération qui exige `Measured` ne peut pas utiliser un résultat
`Estimated` sans un `.promote()` explicite (qui documente
l'approximation). Le compilateur refuse les usages implicites.

### Catalogue (à aligner sur `_platform.md` §Familles)

| Métrique | Type | Précision native | WASI | Browser |
|---|---|---|---|---|
| `wall_time` | `Duration<Monotonic<Rigorous>>` | Rigorous | Rigorous | Standard |
| `cpu_time` | `Duration<Monotonic<Standard>>` | Standard | Unavailable | Unavailable |
| `rss` | `Bytes<Measured>` | Measured | Unavailable | Unavailable |
| `peak_rss` | `Bytes<Measured>` | Measured | Estimated | Estimated |
| `energy` | `Energy<Measured>` | Measured (RAPL/SMC) | Unavailable | Unavailable |
| `instructions` | `Count<Measured>` | Measured | Unavailable | Unavailable |
| `allocations` | `Count<Measured>` | Measured | Measured | Estimated |

### Accès aux métriques

Une métrique est lue **au sein d'un profil actif** :

    profile.metric::<Energy>() : Metric<Energy, P>

Si la plateforme retourne `Unavailable`, l'accès produit
`Metric<Energy, Unavailable>`. Pas de `0.0` sentinelle, pas de
`null`, pas d'erreur levée. C'est P3 + P4 de `_platform.md`.

## Capabilities requises

Chaque famille de métrique est associée à une capability :

| Métrique | Capability |
|---|---|
| `wall_time` | aucune (implicite) |
| `cpu_time`, `rss`, `peak_rss` | `ProcessCap` (lecture du process courant) |
| `energy`, `power` | `EnergyCap` |
| `instructions`, `cycles` | `ProcessCap` (perf_event sur Linux) |
| `network_bytes` | `NetCap` |
| `allocations` | aucune (compteur interne) |

Sans capability, l'accès retourne `Metric<_, Unavailable>`. Le
programme peut l'ignorer, mais il ne reçoit pas de valeur inventée.

### Note énergie

`EnergyCap` est **runtime**, pas QTT (`_concurrency.md` §QTT et
concurrence). Elle porte :
- `read_meters : Set<MeterId>` — quels compteurs peuvent être lus
- `budget : Option<Energy>` — budget énergétique optionnel
- `interval : Option<Duration>` — si le budget est lu par polling

Un acteur sans `EnergyCap` reçoit `Energy<Unavailable>` sur toute
lecture. Aucune exception.


### Implémentation (2026-09-30)

Voir `src/platform/abi/precision.zig` (types `Precision`,
`Monotonic`, `Value(T, P)` compile-time, `Metric(T)` runtime) et
`src/platform/abi/metric.zig` (`Metric(K, P)`, 7 Kinds :
`WallTime`, `CpuTime`, `Rss`, `PeakRss`, `Energy`, `Instructions`,
`Allocations`).

`Scalar(K)` : `Energy` en `f64`, les autres en `u64`.

`Metric(K, .unavailable)` n'a pas de champ `value`. `.init(v)` et
`.as()` sont des `@compileError` explicites, pas des panics
runtime.

## `Profile` = effet scopé

Contrainte 1 de `_runtime.md` : `Profile` doit s'exprimer avec
`bracket`, pas comme primitive runtime.

### Sémantique

    profile(name) {
        body
    }

se traduit en :

    bracket(
        setup    = fn () -> ProfileHandle { open_profile(name) },
        body     = fn () -> T { ... },
        teardown = fn (h: ProfileHandle) -> Profile { close_profile(h) }
    )

- **`setup`** : démarre les compteurs, crée un `ProfileHandle`
  (capture les valeurs initiales des compteurs cumulatifs).
- **`body`** : code profilé. Toutes les métriques lues dans ce
  scope sont associées au `ProfileHandle` courant.
- **`teardown`** : arrête les compteurs, calcule les deltas,
  construit le `Profile` final (hashable, comparable, stockable).

### Profils imbriqués

    profile("outer") {
        a();
        profile("inner") { b() };
        c();
    }

L'`id` du profil inner a le profil outer comme `parent`. Le
`teardown` inner s'exécute **avant** le `teardown` outer. Le
`Profile` inner est accessible au profil outer via son handle —
permet une hiérarchie (arbre de profils).

### Contrainte 2 — Pas de traversée de safepoint

Un safepoint (`_concurrency.md` C3) est un point de préemption.
Un `profile` ouvert **ne peut pas** être traversé par un safepoint
sans redéfinir son scope.

Raisons :
1. Un safepoint peut changer de process — la mesure serait
   attribuée au mauvais acteur.
2. Les compteurs cumulatifs du process suspendu ne sont plus lus
   pendant la suspension — la mesure serait faussée.
3. Un `throwCont` (`_continuations.md` D8) qui traverse un
   `profile` ferait fuir le `ProfileHandle`.

**Conséquence technique** : `open_profile` installe un **prompt**
(`_continuations.md` §3a-1). Toute capture de continuation entre
`setup` et `teardown` est bornée à ce prompt. Un `throwCont` qui
tenterait de traverser échoue (ou force une fermeture propre — à
trancher en Prototype 3a-2).

### `profile` et capabilities

Un `profile` peut exiger des capabilities en paramètre :

    profile(name, caps: {EnergyCap, ProcessCap}) { body }

Sans les capabilities listées, les métriques correspondantes sont
`Unavailable` — pas d'erreur, pas de refus. Le `Profile` final
contient les métriques que la plateforme peut fournir, et marque
les autres `Unavailable`.


### Implémentation (2026-09-30)

`Profile` est un terme réifiable (`profile.zig`), mais la syntaxe
`profile { body }` n'est pas encore implémentée. La structure
`bracket` est en place (`_effects.md`), l'articulation avec le
prompt (contrainte 2) dépend du Prototype 3a-2 (`captureCont`).

Politique d'accès explicite (`profile.zig`) :
`requireMeasuredEnergy` refuse les estimations,
`energyWithFallback` les annote (`Reading(T) { value: ?T,
estimated: bool }`). C'est la validation empirique de P3 dans un
langage dynamique : le caller doit choisir une politique, il n'y a
pas d'accès silencieusement mélangé.

## Boucle `Metrics → EGraph → Proof`

C'est le point différenciant de Heaven : ne pas seulement mesurer,
mais **exploiter** la mesure dans le moteur de transformation.

### Pipeline

    programme avec profile { body }
        ↓
    Profile { metrics, id, parent }
        ↓
    egraph.add_profile(profile)
        ↓
    Optimiseur : cherche des réécritures qui minimisent une métrique
        ↓
    Proof : certifie que la réécriture préserve la sémantique
        ↓
    Nouveau programme + Profile' + preuve

### Ce que `EGraph` reçoit

Un `Profile` injecté dans l'`EGraph` est représenté comme un **terme
annoté** :

    node(
        kind  = profile,
        scope = <hash of body>,
        cost  = { energy, time, rss, ... }
    )

Le `scope` est un hash du `body` profilé — deux profils sur le même
corps de code ont le même `scope`, ce qui permet à l'EGraph de
comparer leurs coûts. Le `cost` est un vecteur de métriques.

### Optimisations visées

- **`optimize for energy`** : chercher une réécriture équivalente
  qui minimise `energy.total()`.
- **`optimize for latency`** : minimiser `wall_time`.
- **`optimize for memory`** : minimiser `peak_rss`.
- **`optimize for throughput`** : maximiser un rapport entre
  `instructions` et `wall_time`.

Ces optimisations ne sont possibles que si :
1. Le coût est dans l'`EGraph` (fait par `add_profile`).
2. La réécriture est **prouvable équivalente** (`_proof.md`) — on
   ne remplace pas un programme par un autre « qui marche » sans
   preuve.

### Lien avec le noyau CIC

`Profile` est **orthogonal** au noyau (`_runtime.md` §Invariant
fondateur). L'ajout d'un `Profile` à l'EGraph n'ajoute aucune
primitive à `initNatAxioms`. Le noyau reste à 7 primitifs
(`Nat`, `zero`, `succ`, `add`, `mul`, `nat_ind`, `eq_rect_nat`).

La preuve `profile(A) ≈ profile(B)` est une preuve d'équivalence
de coût — elle se réduit, dans le noyau, à une égalité dans le
modèle arithmétique (arithmétique de Peano + lemmes de coût).

## Sérialisation

Un `Profile` doit pouvoir être stocké et transmis :

    serialize(profile) : Bytes
    deserialize(bytes) : Result<Profile, DecodeError>

Format proposé : extension de `serialize.zig` HVN1 avec une section
`Profile` dédiée. Le hash `id` est **content-addressed** : deux
profils identiques sérialisent au même `id`, permettant la dédup.

Pré-requis : `_serialize.md` doit acter l'extension (section
`Profile` du format HVN1).


### Implémentation (2026-09-30)

Voir `src/platform/abi/profile_ser.zig` et l'extension
`_serialize.md` §Profils (HVP1) :

Format HVP1 v1 : magic `"HVP1"` + parent flag + parent `u64` (opt)
+ scope + 7 champs (tag + valeur). 6 octets vide, 77 octets rempli.

L'`id` n'est **pas** sérialisé : `deserialize` le recalcule par
`computeId()`. Content-addressed : deux profils identiques
produisent les mêmes bytes et le même id.

8 tests dont 3 cas de corruption (`BadMagic`, `BadTag`,
`BadScope`).

Non implémenté (v2) : index optionnel de profils dans HVN1
(`profile_count` + chunks HVP1 self-contained).

## Non-goals (explicites)

- **`console.time()`** — API de log, pas de profiling.
- **`performance.mark()`** — équivalent navigateur, non réifiable.
- **`Profile` comme primitive runtime** — viole `_runtime.md`
  contrainte 1.
- **Métriques `null`** — voir `_platform.md` P4. Toujours `Value`
  ou `Unavailable`, jamais `null`.
- **`0.0` sentinelle** pour « indisponible » — viole P4. Un zéro
  physique (rare mais possible) et un « je ne sais pas » sont
  distincts.
- **Traversée de safepoint en cours de profil** — viole la
  contrainte 2 de `_runtime.md`.
- **Profiler le remote sans capability** — un acteur distant ne
  peut pas être profilé sans `RemoteProfileCap` (à spécifier en
  sécurité).

## Prochaine étape

Cette spec clôt la cascade `_platform.md` → `_runtime.md` →
`_metrics.md`. Chantiers qui en découlent :

1. **Extension `_serialize.md`** — section `Profile` dans HVN1.
2. **Spec sécurité future** — capabilities d'audit, `RemoteProfileCap`,
   propagation d'identité.
3. **Implémentation Prototype 4** — `add_profile` dans l'EGraph,
   optimisations coût-guidées.
4. **Kernel** — dériver les lemmes de coût (`add` et `mul` sur les
   métriques) comme théorèmes, pas axiomes.

Aucun code `src/metrics/` n'est écrit avant ces étapes.

## Références

- `_platform.md` — P1-P5, précision, capabilities, ABI
- `_runtime.md` — contraintes 1-3, effets scopés, safepoints
- `_proof.md` — équivalence prouvable
- `_serialize.md` — format HVN1, à étendre
- `src/core/profiler.zig` — état actuel (à refactorer)
- `src/platform/profiler_{linux,darwin,windows}.zig` — mesures brutes


## Consommation par Hab — décision 2026-12-25

Les métriques sont une source de données du Workbench Hab (IDE, E-Graph Studio,
Runtime Observatory), et non un système de dashboard parallèle.

La collecte et l'affichage restent séparés :

- les providers natifs collectent les données et déclarent leur portée ;
- l'API Heaven expose des snapshots versionnés et des événements ;
- les modèles Hab consomment ces données via des messages MVU ;
- le renderer Hab affiche le modèle sans accéder directement aux API OS.

Les scopes doivent rester distincts : `host`, `process`, `actor`, `task`
et `node`. En particulier, une énergie RAPL mesurée au niveau du package
matériel n'est pas une énergie du processus ; un trafic d'interface réseau
n'est pas un trafic attribué à un acteur.

Le contrat complet, les règles de transport et les critères d'intégration
sont décrits dans [`_hab_workbench.md`](./_hab_workbench.md).

**État actuel :** le profiler processus fournit des mesures partielles ; le
dashboard existant écoute encore des BroadcastChannels et le panneau process
affiche des compteurs WASM/événements navigateur. Aucun HostSnapshot Linux
complet ni flux métrique unifié vers Hab n'est encore déclaré disponible.

## Benchmark harness data-integrity corrections — 2026-12-28

`bench/metrics.py` must preserve the distinction between an unavailable measurement and a measured zero. In particular, a valid 0 °C temperature reading is available data, while a failed Git status query makes `git_dirty` unknown (`null`), not clean (`false`). Numeric parsing uses strict decimal forms so malformed strings cannot abort report generation. These invariants are covered by a standard-library Python regression suite in `tests/test_bench_metrics.py` and run in CI.


## Versioned per-metric evidence envelope (v2 building block)

`profile_envelope.Envelope` is the first code tranche for the versioned evidence model tracked in #517. It is separate from the legacy HVP1 `Profile` wire format: this change does not reinterpret or silently upgrade HVP1 payloads.

Each envelope carries one typed metric and its unit, attribution scope, source, collection method identifier, clock domain, observation timestamp, window, quality, availability reason and fixed-size provenance digest. Its content identity hashes each field using explicit little-endian scalar encoding rather than native struct layout. The v2 enum tags are explicitly numbered and regression-tested; existing values must never be reordered or reused. New values are append-only and require a schema-version decision.

Validation rejects:
- metric/unit mismatches;
- unavailable values without a reason, or available values with an unavailable reason;
- measured/estimated quality that contradicts the `Metric` precision;
- timestamps for metrics whose required clock domain is unavailable;
- unsupported schema versions;
- quality claims attached to unavailable values (unavailable is represented as `partial`, never as exact or estimated).

The provenance field is a digest supplied by the collector, not proof of authenticity. Authentication, provider identity/version, canonical HVP2 wire encoding, bounded decoding, ProfileTree aggregation and HVP1 compatibility remain follow-up work in #517. No ProfileTree insertion is performed by this tranche.


## Identité d'origine d'horloge et fenêtres (contrat additif)

Le type `ClockDomain` de HVP2 v2 décrit une famille d'horloges, pas une
origine temporelle. Le module additif `clock_identity.zig` introduit
`ClockIdentity = (domain, instance[16], epoch)`. Deux timestamps ne sont
comparables que si les trois composantes sont identiques et que le domaine
n'est pas `unavailable`. Une origine indisponible ne peut jamais servir de
preuve de comparabilité. Une instance et une
epoch sont fournies par le collecteur ; ce type ne prétend pas authentifier
leur provenance.

`Window` représente l'intervalle semi-ouvert `[start_ns, end_ns)` dans une
origine identifiée. Une fenêtre inversée est rejetée. Une fenêtre de longueur
nulle est valide et représente explicitement une durée nulle, pas une mesure
absente. La durée est calculée par soustraction après vérification de l'ordre,
sans addition susceptible de déborder.

Cette première tranche ne définit pas encore la synchronisation inter-nœuds,
la dérive, l'incertitude, le délai de transport, ni la conversion entre
domaines. Elle ne modifie pas les champs ni les octets HVP2 v2. Le codec v2
ne sérialise pas encore `ClockIdentity` : son transport exige une version
ultérieure ou un conteneur versionné distinct. Aucune comparaison inter-origines
n'est autorisée par `Window.compareStart`.


### Validation des fenêtres avant comparaison

La tranche #534 a été durcie dans #536 : `Window.validate()` rejette
également une origine `unavailable`. `durationNs()` ne produit donc pas une durée
à partir de timestamps dont l'origine n'est pas identifiée. `compareStart()`
valide les deux fenêtres avant toute comparaison ; une fenêtre inversée ou
non identifiée produit une erreur, tandis que deux fenêtres valides d'origines
différentes produisent `null`. Une absence de comparabilité n'est ainsi pas
confondue avec une fenêtre mal formée.

Les identifiants d'instance et d'époque restent des assertions du collecteur,
pas une preuve d'authenticité. Le contrat ne valide pas non plus la synchronisation
entre horloges distinctes.


`Window.overlaps(a, b)` applique les mêmes validations et retourne
`null` si les origines diffèrent. Pour une origine commune, le chevauchement
suit la sémantique des intervalles semi-ouverts : deux fenêtres adjacentes
ne se chevauchent pas, et une fenêtre vide ne chevauche aucune fenêtre.
Cette primitive permet aux futurs agrégateurs de refuser l'addition naïve
de fenêtres qui se recouvrent ; elle ne prouve pas que deux fenêtres
constituent une partition ni que leurs mesures sont additives.


`Window.intersection(a, b)` calcule l'intersection non vide de deux
fenêtres valides partageant la même origine. Elle retourne `null` si les
origines diffèrent ou si l'intersection est vide (fenêtres disjointes,
adjacentes ou de longueur nulle). Les deux opérandes sont validés avant
calcul. Cette opération est une primitive géométrique sur les fenêtres ;
elle ne signifie pas que les valeurs métriques associées sont additives,
ni qu'une observation peut être découpée sans règle propre au fournisseur.


La comparabilité de deux fenêtres exige l'égalité des trois composantes de
`ClockIdentity` : domaine, identifiant d'instance et epoch. L'égalité du seul
`ClockDomain` (par exemple `monotonic`) ne suffit pas : deux horloges
monotones distinctes, ou deux sessions de la même horloge après redémarrage,
ne partagent pas nécessairement une origine. Les tests de `compareStart`
exercent l'ordre total des timestamps uniquement dans le cas d'une origine
identique et refusent les comparaisons entre instances ou domaines différents.


## Agrégation conservative des deltas (première tranche)

Le module `metric_aggregate.zig` expose `sumDeltas(a, b)`, une primitive
volontairement limitée à deux deltas non chevauchants. Elle n'agrège pas les
gauge (RSS, température, fréquence) ni les compteurs cumulatifs, qui exigent
respectivement une règle de sélection/échantillonnage ou un calcul de delta
entre observations ordonnées.

Chaque entrée doit :
- être une enveloppe structurellement valide et disponible ;
- porter une fenêtre identifiée, non vide, dont la durée égale `window_ns` ;
- avoir un `ClockDomain` égal à celui de l'origine de sa fenêtre ;
- utiliser une sémantique `delta` explicite et un Kind additif autorisé.

Les deux entrées doivent partager Kind, Unit, Scope, Source et MethodId, et
leurs fenêtres doivent avoir la même origine d'horloge sans se chevaucher.
Les fenêtres adjacentes sont admises. Les additions utilisent une opération
vérifiée : un dépassement retourne `Overflow`, jamais un wraparound.

La précision résultante est la moins forte des deux précisions : une entrée
estimée rend le résultat estimé. Une entrée indisponible est rejetée et n'est
jamais assimilée à zéro. Les identifiants des deux enveloppes d'entrée sont
conservés et triés pour rendre l'ordre des arguments sans effet sur cette
partie de l'identité.

Le résultat expose séparément :
- `covered_ns`, somme des durées effectivement couvertes ;
- `span_ns`, durée de l'intervalle englobant ;
- `has_gaps`, vrai si l'intervalle englobant contient des trous.

Cette distinction évite de présenter deux fenêtres disjointes comme une
couverture continue. Elle ne constitue pas encore une preuve d'exhaustivité,
d'indépendance statistique ou d'attribution correcte au Scope annoncé.
Les consommateurs doivent valider l'attribution et la provenance en amont.

**Limites de cette tranche :** pas d'agrégation de plus de deux entrées, pas
de réduction déterministe d'une collection, pas de dédoublonnage, pas de
fusion d'histogrammes, pas de moyenne, pas de gestion d'incertitude et pas
d'authentification cryptographique de provenance. HVP2 v2 n'est pas modifié.


### Identité déterministe des agrégats

Chaque `AggregateResult` expose `computeId()`. L'identité est calculée à partir
des métadonnées typées, de l'origine et de la fenêtre d'horloge, de la couverture,
de la précision, de la valeur et des identifiants d'entrée triés. Ainsi, inverser
l'ordre des deux échantillons ne change pas l'identité de l'agrégat.

Cette identité est un identifiant de contenu déterministe non cryptographique.
Elle ne prouve ni l'authenticité des mesures, ni l'indépendance des sources, ni
la véracité de l'attribution. Les collisions restent théoriquement possibles ;
un consommateur qui stocke les agrégats doit comparer le contenu en cas de
collision au lieu d'écraser silencieusement une entrée existante.


### Agrégation bornée de lots

La première réduction de lots utilise un tableau fixe de 64 échantillons au maximum.
Elle ne fait aucune allocation dynamique. Les entrées strictement identiques sont
dédupliquées avant addition ; une collision entre identifiants d'échantillon et
contenus différents est rejetée. Les identifiants retenus sont triés, ce qui rend
l'identité du résultat indépendante de l'ordre d'arrivée.

Les fenêtres doivent partager la même origine d'horloge, être compatibles en
métadonnées et ne pas se chevaucher. Les trous restent visibles par
`covered_ns`, `span_ns` et `has_gaps`. Cette première API refuse les lots
vides, les lots dépassant 64 entrées, les mesures indisponibles et les
contributions incompatibles.

La déduplication ne prouve pas l'indépendance des sources. L'identité repose sur
un hash 64 bits non cryptographique ; elle ne constitue pas une authentification.


### Identité canonique des échantillons

Les API d'agrégation par paire et par lot utilisent désormais la même fonction
`computeSampleId`. L'identité couvre l'identité de l'enveloppe, le domaine,
l'instance et l'époque d'horloge, les bornes de la fenêtre et la sémantique
(`delta`, `gauge`, etc.). Deux échantillons ayant une enveloppe identique
mais des fenêtres ou sémantiques différentes ne sont donc pas confondus.
L'identifiant reste un hash 64 bits non cryptographique ; il ne remplace ni
une comparaison de contenu en cas de collision, ni une validation d'attribution.


### Identité commune des résultats d'agrégation

L'agrégation par paire et l'agrégation par lot partagent maintenant un encodage
canonique des champs de résultat. Le nombre d'entrées est inclus explicitement
dans les deux identités : une paire utilise la cardinalité 2, comme un lot
contenant exactement les deux mêmes échantillons. À contenu équivalent, les
deux API produisent donc le même identifiant de résultat. Le test de parité
vérifie à la fois les identifiants d'entrée et l'identité finale.

Le hachage commun évite que les deux implémentations dérivent sur l'ordre ou
l'encodage des champs. Il reste non cryptographique. La capacité exacte de
64 entrées et le débordement de somme sont couverts par des tests de frontière ;
ces tests ne constituent pas une preuve formelle de sûreté.


### Agrégation protégée par attribution

Les API `sumDeltasGuarded` et `aggregateBatchGuarded` imposent une
évaluation par `assessAttribution` avant l'agrégation. Le tableau d'évidences
est associé positionnellement aux échantillons et doit avoir exactement la
même cardinalité. Chaque échantillon, y compris un doublon qui sera ensuite
dédupliqué, doit passer le contrôle.

Les décisions acceptées sont `direct`, `process_scoped`,
`hardware_scoped` et `remote_reported`. Les autres décisions entraînent
`AttributionRejected`. Les API bas niveau `sumDeltas` et
`aggregateBatch` restent disponibles, mais leur appelant assume explicitement
la validation d'attribution en amont.

Le contrat d'attribution est inclus ici pour rendre cette branche autonome.
Il reste distinct de `Envelope.validate()` et ne modifie pas le wire format
HVP2 v2. Les preuves d'exclusivité, de liaison worker/tâche et de provenance
sont des déclarations du collecteur/runtime, pas des attestations
cryptographiques. Les métriques autres que CPU et énergie restent
`insufficient_evidence` jusqu'à définition de contrats spécifiques.

Tests : attribution CPU tâche acceptée avec les éléments requis ; rejet d'une
fenêtre sans exclusivité ou provenance ; rejet d'une requalification processus
vers tâche ; conservation des scopes processus et matériel ; cardinalité
d'évidence exacte ; rejet atomique d'un lot si une seule entrée échoue.


### Idempotence des agrégations par paire

Les API par paire et par lot appliquent désormais la même règle aux répétitions :
- un lot ignore une répétition exacte d'un échantillon déjà présent ;
- l'API par paire rejette un doublon exact avec `DuplicateInput`, car son résultat à deux entrées ne peut pas représenter honnêtement un seul échantillon ;
- une collision d'identité 64 bits avec un contenu différent produit `HashCollision` ;
- les API gardées effectuent l'évaluation d'attribution avant cette décision.

Cette distinction évite le double comptage silencieux sans inventer une sémantique de réduction pour une paire qui ne contient qu'une observation distincte. L'identifiant reste non cryptographique ; l'égalité de contenu est vérifiée en cas de collision.


### Première extension de l'attribution par famille métrique

Le contrat d'attribution couvre maintenant quelques familles supplémentaires sans modifier le format HVP2 v2 :

- `wall_time` : processus (profiler/OS, horloge monotone ou realtime, fenêtre non nulle) et nœud distant (agent distant, fenêtre non nulle, provenance déclarée).
- `rss` et `peak_rss` : uniquement observations ponctuelles de processus provenant du profiler ou de l'OS ; elles ne sont pas rendues additives.
- `temperature` et `frequency` : uniquement scope device/hardware_domain avec compteur matériel et horloge device ; aucune requalification en métrique processus.
- `cpu_time` : scope tâche/acteur avec compteur moteur, horloge thread CPU, fenêtre exclusive et liaisons worker/tâche/acteur ; scope processus avec source profiler/OS et horloge process CPU. `allocations` utilise une horloge monotone, avec liaison exclusive au scope tâche/acteur ou compteur profiler/OS au scope processus. `instructions` reste refusé tant que le provider ne décrit pas multiplexage, échantillonnage, filtres de privilège et reset.
- `network_bytes` reste refusé : HVP2 v2 ne porte pas la direction, l'identité interface/socket, ni les sémantiques retransmission/framing nécessaires pour éviter le double comptage.

Cette première tranche est une politique d'acceptation, pas une preuve d'exactitude du collecteur. Les booléens et identifiants d'évidence restent des déclarations non authentifiées. Les métriques RSS/peak RSS restent des gauges/high-water marks et ne sont pas admissibles dans les primitives additives existantes. Les compteurs allocations/instructions ne sont acceptés que si le provider fournit le contrat de compteur correspondant ; la matrice devra encore être affinée par provider avant toute attribution plus fine.


#### Raffinement des horloges par sémantique de compteur

Les compteurs d'allocations ne sont pas des compteurs de temps CPU. Leur fenêtre d'observation utilise une horloge monotone, y compris au scope tâche/acteur, avec une association exclusive worker/tâche. Les compteurs CPU et instructions peuvent utiliser une horloge thread CPU au scope tâche/acteur et une horloge process CPU au scope processus. Les observations RSS/peak RSS doivent porter une horloge monotone identifiée et une présence de timestamp explicitement déclarée dans l'évidence ; une valeur ponctuelle sans repère temporel déclaré n'est pas suffisamment attribuable. Cette politique est conservatrice et ne prétend pas résoudre les identités d'horloge entre nœuds, qui restent traitées par le contrat ClockIdentity.


#### Refus conservateur des compteurs d'instructions

Le compteur `instructions` reste `insufficient_evidence` dans la matrice v2 actuelle, y compris au scope processus. Les providers de compteurs d'instructions peuvent multiplex(er) des événements, échantillonner, appliquer des filtres de privilège ou exposer des règles de reset différentes. Le couple source/horloge générique de HVP2 v2 ne suffit pas à caractériser ces propriétés. L'acceptation est différée à un contrat provider-aware versionné (issue #550), plutôt que déduite d'une source OS ou d'une horloge CPU.


#### Limite de représentation de la température dans HVP2 v2

HVP2 v2 encode la valeur numérique sous forme non signée `u64`. Pour `temperature/millidegrees_celsius`, cela ne représente donc que les valeurs supérieures ou égales à zéro. Les températures négatives ne peuvent pas être encodées fidèlement dans cette version. Elles ne doivent pas être décalées implicitement vers une autre échelle ni converties en Kelvin sans que l'unité et la transformation soient explicites. Le futur contrat signé de #537 devra prendre en charge les valeurs négatives avec des tags et unités versionnés. La matrice d'attribution v2 ne lève pas cette limitation de représentation.


#### Fenêtre temporelle des métriques matérielles ponctuelles

Les observations `temperature` et `frequency` sont des points de mesure dans HVP2 v2 : elles exigent une horloge `device`, un identifiant de sujet matériel, une provenance déclarée, `timestamp_present = true` dans l'évidence et `window_ns = 0`. À l'inverse, `energy` est une mesure de delta et exige une fenêtre non nulle. La présence du timestamp est distincte de sa valeur : `observed_at_ns = 0` peut être un timestamp valide selon l'origine et l'époque. Le booléen `timestamp_present` est une déclaration du collecteur, pas une preuve d'authenticité de l'horloge ni de synchronisation. Les tests vérifient explicitement le rejet d'une température non horodatée.


#### Présence du timestamp et valeur zéro

HVP2 v2 encode `observed_at_ns` comme un entier non signé sans bit de présence.
La valeur zéro ne peut donc pas servir de sentinelle « timestamp absent » :
elle peut représenter un instant valide au début d'une origine monotone ou
d'une époque. Le contrat d'évidence additif expose désormais
`timestamp_present` séparément de la valeur. Les contrôles RSS/peak RSS et
les gauges matérielles exigent cette déclaration, mais acceptent
`observed_at_ns = 0` lorsque le collecteur déclare le timestamp présent.
Cette déclaration reste non authentifiée. Une future version du wire format
devra encoder la présence de façon native plutôt que dépendre d'un booléen
hors enveloppe.


## Contrat provider-aware initial (additif, sans changement HVP2 v2)

Le module `provider_contract.zig` introduit un descripteur déclaratif
`ProviderContract`, distinct de l'enveloppe d'observation. Il associe
l'identité/version du provider, Kind/Unit/Scope/ClockDomain, la sémantique
(`delta`, `cumulative`, `gauge`, `high_water_mark`, `rate`), la politique
de reset/wraparound, le mode d'échantillonnage et les exigences de timestamp
ou de calibration.

Le validateur rejette les identités/version absentes, les unités ou
sémantiques incompatibles, les politiques de reset manquantes, les largeurs
de wraparound incohérentes, les couples scope/horloge incompatibles et
l'absence de calibration pour température/fréquence. Les compteurs doivent
déclarer une politique de reset ; un wrap exige une largeur de 1 à 64 bits.
Les gauges/high-water marks déclarent `not_applicable` pour le reset.
Les gauges RSS, température et fréquence exigent explicitement un timestamp.

Cette première structure ne prouve pas que le provider respecte sa
déclaration. Elle ne mesure pas la perte d'échantillons, ne vérifie pas la
calibration, n'authentifie pas l'identité et n'autorise pas encore
automatiquement l'attribution d'instructions ou de réseau. Le champ
`sampling` décrit la méthode déclarée ; il ne rend pas une mesure
multiplexée exacte. Le contrat est additif et ne modifie pas les octets
HVP2 v2. Les preuves cryptographiques, les règles de reset observées et
la liaison entre descripteur et chaque enveloppe restent à implémenter.


La variante `rate` est réservée dans le vocabulaire, mais n'est acceptée
par aucune famille dans cette première version : il manque une unité
dimensionnelle explicite « quantité par durée » et un contrat de fenêtre
approprié. Elle ne doit pas être interprétée comme un delta ou une gauge.


### Liaison contract-observation

Le contrat provider contient aussi la famille `Source`. La méthode
`validateObservation` valide d'abord le contrat et l'enveloppe, puis exige
l'égalité exacte de Kind, Unit, Scope, ClockDomain et Source. La présence
temporelle est transmise séparément, afin de ne pas déduire l'absence de
timestamp de la valeur zéro.

Le contrat expose un identifiant déterministe non cryptographique calculé
sur l'ensemble de ses champs, avec encodage little-endian des scalaires et
marqueur explicite pour la calibration optionnelle. Cet identifiant détecte
les changements de configuration, mais ne prouve ni l'identité du provider
ni l'intégrité de l'observation. La validation Source/ClockDomain reste une
matrice conservative de familles ; elle ne remplace pas l'évidence
d'attribution et ne lie pas encore cryptographiquement une observation à
un contrat.


Le contrat distingue désormais `provider_version` de `contract_version` :
la première identifie la version déclarée du fournisseur, la seconde la
version du schéma de contrat. Les deux participent à l'identité canonique.
La liaison d'une observation vérifie aussi la famille Source, en plus de
Kind/Unit/Scope/ClockDomain. Cela reste une vérification déclarative :
sans liaison authentifiée, un provider peut mentir sur son identité ou ses
capacités.


### Suivi borné des compteurs cumulatifs

`CounterTracker` est un état local borné, sans allocation dynamique. Il ne
traite que les contrats `cumulative` et refuse les providers `multiplexed`
tant qu'une correction de multiplexage fiable n'est pas spécifiée.

- Le premier échantillon établit une baseline et ne produit aucun delta.
- Un delta est calculé uniquement pour le même identifiant de contrat et la
  même origine d'horloge (domaine, instance, époque).
- Les nouvelles séquences doivent être strictement croissantes. La répétition
  exacte de la dernière séquence et de sa valeur retourne `duplicate`, sans
  mutation ni second delta. La même séquence avec une autre valeur renvoie
  `SequenceConflict` ; une séquence plus ancienne reste rejetée. Tout trou
  abandonne l'ancien intervalle et établit une nouvelle baseline, sans calculer
  de delta. Aucun booléen fourni par l'appelant ne peut autoriser le franchissement
  d'un trou ; une future API exigera une évidence typée liée aux bornes exactes.
- Une baisse sous politique `wraps` est calculée selon la largeur déclarée,
  avec validation de la plage et arithmétique bornée.
- Une baisse sous une politique autorisant un reset renvoie
  `counter_discontinuity` et réinitialise la baseline. La baisse seule ne
  permet pas de conclure à un reset : elle ne devient jamais un delta négatif.
  La confirmation causale d'un reset exige une preuve d'événement typée, suivie
  dans #564.
- Une baisse sous `never` est une régression et renvoie une erreur sans modifier
  l'état précédemment accepté. La séquence rejetée n'est pas consommée ; un
  échantillon ultérieur qui saute cette séquence provoque un rebasage sans delta.
- Un changement de contrat ou d'origine d'horloge est rejeté ; l'appelant
  doit réinitialiser explicitement le tracker pour commencer une nouvelle
  série.

Le résultat `duplicate` est idempotent et ne rafraîchit aucun état. Le tracker
ne conserve que le dernier échantillon : les replays plus anciens sont rejetés,
et une séquence identique avec une valeur différente est un conflit. Cela ne
constitue pas une authentification de l'émetteur. Les résultats conservent la
distinction `exact` / `sampled`. Les valeurs
multiplexées sont refusées : aucun facteur de correction n'est inventé.
Le tracker ne prouve pas l'honnêteté du provider ni la continuité déclarée
par le collecteur. L'ancienne assertion booléenne a été retirée : elle ne permettait pas de
lier une déclaration de continuité à l'intervalle exact. Jusqu'à l'arrivée
d'une évidence typée, tout trou provoque un rebasage sans delta.

Les tests couvrent baseline, delta, wrap 8 bits, reset, régression, trou de
séquence, rejet d'une continuité non établie, changement de contrat/époque,
sémantique non cumulative, multiplexage, replay exact, conflit de séquence
et absence de mutation après replay rejeté. Leur exécution reste à confirmer
par CI sur la tête exacte de la PR.


Contrôles supplémentaires : la largeur déclarée est vérifiée sur chaque
valeur, y compris la baseline et les valeurs croissantes. Une régression
sous `never` est rejetée de façon atomique : baseline et dernière séquence
acceptée restent inchangées. Si un échantillon ultérieur saute la séquence
rejetée, le tracker rebase sans delta. Le tracker conserve aussi la structure
complète du contrat en mémoire et compare son contenu, en plus de son ID
64 bits, afin qu'une collision Wyhash ne puisse pas faire accepter un
contrat différent comme identique.


Le tracker est mutable et n'embarque aucun verrou. Il exige un propriétaire
unique par flux de compteur, ou une sérialisation externe des appels
`observe`. Le partager simultanément entre workers sans protocole
d'ownership est incorrect. L'intégration de cet ownership avec acteurs,
continuations et scheduler est suivie séparément.


### Ownership exclusif des flux de compteurs

Le module `counter_ownership.zig` fournit un lease mono-écrivain borné,
avec génération monotone et tickets de transfert one-shot. Un transfert
gèle l'ancien propriétaire avant commit ; le commit émet un nouveau token
et invalide les tokens précédents. L'annulation restaure le token initial.
La libération incrémente aussi la génération, afin qu'une réclamation
ultérieure ne réactive pas un ancien token.

Cette primitive ne constitue pas un verrou et n'est pas thread-safe par
elle-même : les mutations doivent être sérialisées par le propriétaire
d'exécution. Elle empêche les usages obsolètes dans un protocole correctement
sérialisé, mais ne résout pas une data race sur la structure. Les identités
nulles de flux, de propriétaire et de destination de transfert sont refusées.
L'épuisement de l'identifiant de transfert est détecté avant le gel, sans
modifier l'état du lease. La génération est seulement
locale à cette instance : elle ne fournit pas de fencing durable après
redémarrage, restauration ou partition. L'epoch persistant, les snapshots
anti-rollback et la récupération transactionnelle sont suivis dans #569.
L'intégration aux continuations, à la migration de workers et au scheduler
reste suivie dans #563. Aucun verrou global n'est ajouté au chemin de mesure.


### Handle de stream avec ownership

`OwnedCounterStream` compose le lease mono-écrivain et le `CounterTracker`
dans un handle unique. Chaque observation valide le token de lease avant
d'appeler le tracker. Pendant un transfert pending, l'ancien propriétaire
ne peut plus observer. Un commit remet un token de nouvelle génération au
propriétaire cible tout en conservant la baseline du tracker ; une annulation
restaure l'accès à la baseline existante. Les transferts invalides échouent
avant toute mutation du tracker. Les contrats non cumulatifs et les providers
multiplexés sont refusés dès la construction du handle, plutôt qu'au premier
appel d'observation. Les replays exacts du dernier échantillon sont transmis
comme `duplicate` sans mutation ni double delta ; les conflits de séquence
restent des erreurs.

Cette composition est une primitive locale et synchrone. Elle ne rend pas
les accès concurrents thread-safe : le handle complet doit être sérialisé
par un propriétaire d'exécution. **Limite d'encapsulation actuelle :** les
membres mutables `lease` et `tracker` de la structure sont directement
accessibles aux appelants Zig ; un appelant peut donc contourner le wrapper
et appeler le tracker directement. Le handle fournit aujourd'hui une discipline
d'API, pas une frontière d'autorisation non contournable. La fermeture de ce
chemin est suivie dans #576 ; ne pas utiliser ce type comme frontière de
sécurité tant que #576 n'est pas résolu. Elle ne fournit ni persistance, ni fencing
après redémarrage, ni transfert inter-processus. Ces garanties restent
distinctement suivies dans #563 et #569. La libération efface également la baseline locale après invalidation du token,
ce qui empêche une éventuelle réutilisation du handle de relier deux périodes
de possession séparées. Une libération rejetée (token obsolète ou transfert
en attente) ne touche pas à la baseline : le lease doit d'abord accepter
l'opération, puis seulement le tracker est réinitialisé. Une restauration après crash devra établir une
baseline conservatrice.


### Ingestion de BoundObservation dans OwnedCounterStream

Le chemin `observeBound` relie désormais l'enveloppe validée au compteur cumulatif
et à son lease. Il vérifie le token avant toute mutation, valide le snapshot
complet du contrat, puis extrait la valeur mesurée depuis l'enveloppe. Le
contrat lié doit être identique à celui du stream ; une simple égalité de hash
n'est pas suffisante.

Le tracker actuel ne sait représenter que des deltas `exact` ou `sampled`.
Le chemin lié accepte donc uniquement la paire cohérente :
`sampling = exact` avec `quality = exact`, ou `sampling = sampled` avec
`quality = sampled`. Les valeurs estimées, indisponibles, partielles et les
qualités qui ne peuvent pas être conservées sont rejetées avant mutation.
Cette restriction est volontaire : elle évite de transformer silencieusement
une observation estimée/partielle en delta exact. L'API brute `observe`
reste disponible pour compatibilité, mais ne transporte pas la provenance
de l'enveloppe ; le chemin lié est préférable pour l'ingestion provider.

Les tests vérifient la baseline et le delta lié, le refus de contrat différent,
la préservation de la qualité sampled et le rejet atomique des valeurs ou
qualités non représentables. Ce contrôle reste structurel : il ne prouve ni
l'authenticité du provider, ni la vérité de ses déclarations, ni la continuité
cryptographiquement attestée. Les accès concurrents restent soumis à la
sérialisation externe et l'encapsulation des champs mutables est suivie dans
#576. Exécution locale/CI à confirmer sur le SHA exact.


Le point d'entrée typé `observeSample` accepte un `BoundCounterSample`
qui associe explicitement le numéro de séquence à la `BoundObservation`.
L'origine `ClockIdentity` n'est pas fournie à chaque appel : elle est fixée
à la construction du stream. Cela réduit les possibilités de substituer
accidentellement une autre origine d'horloge entre deux échantillons.
L'ancienne méthode `observeBound(token, sequence, bound)` reste disponible
comme primitive interne/publique de transition ; les appels applicatifs
devraient privilégier `observeSample`.

Le contrat provider distingue aussi désormais les compteurs bruts
`cumulative` des quantités `delta` déjà calculées : seuls les premiers
exigent une politique de reset et peuvent être suivis par `CounterTracker`.
Un `delta` déjà dérivé déclare `reset = not_applicable` et
`wrap_bits = 0`. La largeur et la politique de wrap appartiennent au
compteur source en amont, pas à la quantité delta.


La validation du contrat provider interdit également à un chemin de collecte
`sampled` ou `multiplexed` de publier une qualité `exact`. La qualité
`estimated` ou `partial` peut rester légitime même pour un provider déclaré
`exact`, car elle peut refléter une autre limite de mesure. Le tracker
cumulatif ne sait toutefois pas encore propager ces deux qualités : son
adaptateur `observeSample` les refuse plutôt que de les réduire à un delta
`exact` ou `sampled`. La propagation complète relève de #585.


### Idempotence des observations liées

Le replay d'une observation liée ne doit pas être réduit à l'égalité de la séquence
et de la valeur cumulative. Une enveloppe porte aussi le timestamp, la provenance,
la qualité et les autres champs qui définissent l'observation. Le
`OwnedCounterStream` conserve donc la dernière `BoundObservation` acceptée et
n'accepte un replay sur la même séquence que si la structure complète est égale.
Le digest ne sert pas d'autorité d'égalité.

Si la dernière observation est passée par l'API brute `observe`, son identité
d'enveloppe est inconnue : un replay typé sur cette séquence est refusé avec
`BoundReplayIdentityUnavailable`. Une observation liée différente sur la même
séquence est refusée avec `BoundReplayConflict`, même si sa valeur numérique
est identique. Un conflit de valeur conserve l'erreur `SequenceConflict`.
Le transfert de lease conserve l'identité de la baseline ; `release` l'efface
avec le tracker.

Cette règle est locale et structurelle. Elle ne protège pas contre un provider
malveillant qui forge une provenance, et ne remplace pas l'anti-rejeu
cryptographique suivi dans #567. Elle est suivie dans #587.


### Séparer l’horloge de la métrique de celle de la collecte

`Envelope.clock_domain` et le `ClockIdentity` du `OwnedCounterStream` décrivent
l’horloge qui produit la valeur du compteur. Ils ne décrivent pas nécessairement
l’horloge utilisée pour dater la lecture de cette valeur. Par exemple, un compteur
`thread_cpu` peut être collecté à un instant de l’horloge `monotonic`.

`BoundObservation.initAt` lie désormais `observed_at_ns` à une identité
`observation_clock` distincte. Le chemin strict `observeBound` exige cette
identité ; le constructeur historique `init` reste disponible pour les usages
structurels transitoires, mais ses observations ne sont pas acceptées par le
stream strict tant qu’elles ne portent pas d’origine temporelle. Le timestamp
zéro reste valide lorsque l’origine est identifiée. Une identité d’horloge avec
un domaine indisponible ou une instance entièrement nulle est rejetée.

L’identité de collecte participe à l’identité complète du binding et donc à la
comparaison des replays. Le `ClockIdentity` du stream reste réservé à la
continuité du compteur. Les comparaisons entre instants de collecte d’origines
différentes ne sont pas définies. Cette évolution est additive en mémoire et ne
modifie pas le codec ni les octets HVP2 v2. Elle ne prouve pas l’authenticité de
l’horloge déclarée ; cette question reste liée à #567. La sémantique complète
des fenêtres reste coordonnée avec #583 ; suivi spécifique dans #588.


### Continuité de l'horloge de collecte dans un stream

Le stream dérive le dernier `Instant` accepté depuis `last_bound_observation`, sans stocker une seconde copie de l'identité d'horloge et du timestamp. Pour les observations liées successives, l'origine de collecte (domaine, instance et epoch) doit rester identique et le timestamp doit être non décroissant. Les timestamps égaux sont admis afin de tenir compte de la résolution/coalescence de l'horloge ; un timestamp qui recule ou un changement d'origine est rejeté avant toute mutation du tracker. L'instant dérivé ne change qu'après acceptation de l'observation.

L'API brute `observe` efface l'observation liée précédente ; l'instant de collecte dérivé devient donc inconnu, tout comme l'identité de replay liée. Le compteur peut ensuite continuer à produire des deltas arithmétiques, mais aucun intervalle temporel ne doit être inféré à travers cette frontière : un consommateur de taux doit exiger deux instants liés et compatibles. `release` efface le tracker, l'identité liée et l'instant. Les changements d'origine temporelle nécessitent un nouveau cycle de vie explicite. Ces contrôles sont structurels et n'authentifient pas l'horloge ; la sémantique complète des fenêtres reste suivie dans #583 et le chantier dédié dans #590.


### Handle opaque à stockage fourni par l'appelant

`OwnedCounterStreamHandle` fournit une façade opaque au-dessus de l'état mutable du stream. L'appelant fournit une zone de mémoire de taille `STORAGE_SIZE` et d'alignement `STORAGE_ALIGNMENT` ; l'initialisation vérifie longueur et adresse avant toute écriture. L'état interne contient le lease, le tracker, le contrat et les identités temporelles, sans exposer de pointeur mutable vers ces membres via l'API typée. Le handle ne réalise aucune allocation et ne possède pas le buffer.

Le buffer doit rester vivant, immobile, non chevauchant et exclusivement affecté au handle jusqu'à `destroy`. L'initialisation ne doit être appelée qu'une fois sur une zone sans handle vivant ; cette précondition ne peut pas être vérifiée en lisant une mémoire non initialisée. `destroy(token)` libère un lease actif uniquement avec son token courant, puis invalide le handle. Après un `release` explicite, `destroyReleased()` termine le cycle de vie sans accepter de token périmé. Les deux opérations refusent un transfert en attente ; `destroyReleased()` refuse aussi un lease encore actif. La synchronisation concurrente reste externe : l'opacité ne crée pas de mutex ni de thread-safety.

Cette façade évite les accès accidentels par l'API typée, mais n'est pas une frontière de sécurité contre `@ptrCast`, l'aliasing illégal ou la corruption mémoire dans du Zig unsafe. La migration des call sites et le retrait éventuel de l'ancienne struct publique restent progressifs ; suivi dans #591 et #576.


### Propagation des qualités dans les agrégats

La précision numérique (`Metric`: measured/estimated/unavailable), la qualité de collecte (`Envelope.quality`), la couverture temporelle (`covered_ns`, `span_ns`, `has_gaps`) et l'authenticité/provenance sont des dimensions distinctes. Un agrégat ne doit pas réduire ces dimensions à un score unique.

`AggregateResult` et `BatchAggregateResult` portent un `QualitySummary` qui conserve séparément la présence d'entrées `sampled`, `estimated` et `partial`. `exact` n'ajoute aucun marqueur. La précision numérique reste portée par `Metric`, tandis que les trous restent décrits par la couverture temporelle. Le résumé participe à l'identité canonique ; pair et batch doivent converger pour les mêmes entrées.

Cette propagation est conservative, mais ne constitue pas un modèle d'incertitude numérique : elle ne fournit ni intervalle ni borne d'erreur, et n'autorise pas à soustraire des valeurs estimées. Elle ne prouve pas l'authenticité des données. Un digest stable n'est pas une signature. Les évolutions de budget et de profil devront consommer ces dimensions explicitement, sans promotion silencieuse. Suivi dans #593 et #585.


### Portée cible explicite pour l'agrégation guarded

Les API `sumDeltasGuarded` et `aggregateBatchGuarded` exigent une `target_scope` fournie par l'appelant. Chaque enveloppe est évaluée contre cette portée avant toute déduplication ou réduction. Comparer une enveloppe à sa propre portée ne constitue pas un contrôle d'attribution ; l'ancienne forme tautologique est supprimée. Les primitives non guarded restent disponibles pour les appels bas niveau qui assument explicitement la responsabilité de la portée. Les éléments d'évidence restent des déclarations structurelles, pas une authentification. Suivi dans #595, en lien avec #552 et #543.



### Dérivation exacte des taux

Le module `metric_rate.zig` fournit une dérivation commune des taux à partir d'une valeur de delta et d'une `Window` identifiée. Il n'accepte que le domaine d'horloge `monotonic` et une durée strictement positive. Les fenêtres absentes doivent être traitées par l'appelant comme une absence de taux, jamais remplacées par zéro.

La représentation canonique `Rate` conserve le rationnel exact `amount / duration_ns`, sans flottant ni allocation. `floorPerSecond()` est une projection explicitement avec perte, arrondie vers le bas, utilisant un intermédiaire `u128` et un contrôle de débordement avant conversion en `u64`. Elle ne prouve ni l'exactitude de la mesure source ni l'adéquation du compteur à une interprétation physique particulière.

Les horloges `realtime`, `process_cpu`, `thread_cpu` et `device` ne sont pas acceptées pour cette dérivation elapsed-time. Le contrat ne modifie pas HVP2 v2.


### Taux dérivés typés

`DerivedRate` enveloppe le primitive arithmétique `Rate` avec les métadonnées sémantiques de l'agrégat : kind, unité du numérateur, portée, source, méthode, origine d'horloge, fenêtre englobante, couverture, qualité de collecte, précision numérique et identité de l'agrégat.

Lorsque les fenêtres agrégées contiennent des trous, le dénominateur est `covered_ns`, pas `span_ns`. Le résultat représente donc le taux moyen sur le temps effectivement couvert ; `has_gaps` et `span_ns` restent visibles pour que l'appelant ne confonde pas ce taux avec un débit continu sur toute la fenêtre englobante. Les entrées estimées restent estimées ; les valeurs indisponibles sont rejetées. Les marqueurs sampled/partial restent indépendants de la précision numérique.

L'identité dérivée est déterministe et non cryptographique. Elle ne constitue pas une attestation. Les unités de taux sont encore représentées par le couple unité du numérateur / seconde, sans réinterprétation implicite de l'unité source. Suivi dans #617.

### Évaluation exacte d'un plafond de taux

`RateLimit` compare un `DerivedRate` à un plafond rationnel de même kind, unité du numérateur et portée. La comparaison utilise les produits croisés en `u128` :

`observed.amount × limit.duration_ns` comparé à `limit.amount × observed.duration_ns`.

Les deux facteurs sont des `u64`, donc leur produit maximal est strictement inférieur à (2^{128}) et tient exactement dans `u128`. Aucun flottant, arrondi ou saturation n'intervient. L'égalité est admise comme `within_limit`.

La politique de qualité est stricte par défaut : valeurs estimées, collectes échantillonnées, partielles ou avec trous sont rejetées, sauf autorisation explicite dimension par dimension. La validation préalable exige la cohérence entre précision numérique et marqueur `quality.estimated`.

Ce contrat évalue un taux moyen sur la durée couverte. Il ne définit ni quota cumulatif, ni fenêtre glissante, ni débit instantané, ni enforcement du scheduler. Ces politiques nécessitent des contrats distincts. Il ne transforme pas une mesure de processus en mesure de tâche et ne constitue pas une preuve de l'exactitude du provider.

### Fenêtres de collecte des deltas liés

Le `Delta` du `CounterTracker` reste compact et ne porte aucun champ temporel : le tracker brut ne connaît pas les timestamps de collecte. Le `Delta` exposé par `OwnedCounterStream` ajoute `collection_window: ?Window`. Le chemin `observe` brut laisse ce champ à `null`; `observeBound` le remplit uniquement lorsqu'un delta contigu est produit entre deux observations liées acceptées de même origine de collecte. La fenêtre est half-open `[previous_observed_at, current_observed_at)` et n'est publiée que si l'horloge de collecte est `monotonic`. Une horloge `realtime` peut subir des corrections ou des sauts vers l'avant ; ses timestamps restent liés et contrôlés, mais ne produisent pas de `collection_window`. Un timestamp identique sur une horloge monotone donne une fenêtre vide explicite : le delta numérique reste valide, mais un taux ne peut pas être calculé sur une durée nulle.

Les gaps et resets n'émettent pas de delta ; une observation brute efface l'instant précédent, donc le delta suivant n'a pas de fenêtre liée. `collection_window` est distinct de `Envelope.window_ns`, qui représente la durée de mesure déclarée par le provider. L'intervalle de collecte ne prouve pas la durée réelle de mesure. Voir #609 et la sémantique globale #583.
