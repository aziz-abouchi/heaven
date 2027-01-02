# Matrice de benchmark GREEN & FAST

**Statut :** spécification de la matrice et des profils. La présence d'un langage dans le registre ne signifie pas que son adaptateur ou ses résultats sont disponibles.

## Registre cible

Quinze langages sont retenus : C, C++, Rust, Zig, Go, Haskell, Idris 2, Erlang/OTP, Pony, Carp, lys-lang, Goose, Rattle, Java et JavaScript.

| Langage | Profil | Particularités |
|---|---|---|
| C, C++, Rust, Zig | natif AOT | versions, flags, allocateurs, startup |
| Go | natif avec runtime | GC, goroutines, startup |
| Haskell/GHC | natif + RTS | -O0/-O2, GC, allocations, heap |
| Idris 2 | backend sélectionné | Chez/Racket/Gambit/JS/refc selon disponibilité |
| Erlang/OTP | BEAM | processus, GC par processus, distribution |
| Pony | natif actor | capabilities, scheduler, messages |
| Carp | natif expérimental | toolchain, gestion mémoire, maturité |
| lys-lang, Goose, Rattle | recherche | dépôt exact, commit, cible et commande à qualifier |
| Java | JVM | JDK, tiered JIT, GC, warmup, steady-state |
| JavaScript | moteur + runtime | V8/SpiderMonkey/JavaScriptCore et Node/Deno/Bun/navigateur |

Les projets expérimentaux non qualifiés restent `unverified` ou `unavailable`. Aucun résultat nul ou fictif ne doit être publié.

## Couverture observée sur main au 2026-12-29

- `bench/compare/manifest.json` contient trois workloads : `sum_squares_3m`, `memory_touch_1m` et `fib_recursive_30`.
- `sum_squares_3m` et `memory_touch_1m` déclarent huit implémentations : Heaven/QBE, C, Rust, Zig, C++, Go, Java et JavaScript/Node.js.
- `fib_recursive_30` déclare six implémentations : Heaven/QBE, C, Rust, Zig, C++ et Go. C++ suit les boucles/allocations explicites ; Go suit les boucles et une slice gérée pour le workload mémoire. Java et Node.js ne figurent pas dans Fibonacci.
- Les deux premiers workloads sont idiomatiques avec stratégies différentes. Fibonacci est déclaré `algorithmically_controlled` avec l'identifiant `naive_recursive_fibonacci_v1` et la stratégie `non_tail_recursive`.
- La CI exécute un smoke de trois répétitions. C'est un contrôle d'exécutabilité et de régression, pas une campagne statistique complète.
- Le runner mesure le temps mural de build, puis un warmup exclu et des répétitions de processus frais. CPU et pic RSS sont collectés avec `wait4` pour le processus enfant direct lorsque disponible. RAPL reste une mesure package. Les coûts CPU/RSS de compilation, les builds cold/warm/incrémentaux et le temps au premier diagnostic restent à implémenter (#635).
- Java/JVM et JavaScript/Node.js sont intégrés au manifeste de `main` pour les deux premiers workloads. Leur couverture effective doit néanmoins être confirmée par les campagnes correspondantes.
- La campagne historique de la PR #442 a comparé six langages sur trois workloads avec 31 échantillons valides par implémentation. Elle reste une campagne distincte et ne doit pas être confondue avec la baseline actuelle.

La campagne #442 avait mesuré les médianes suivantes (ms) :

| Workload | Heaven/QBE | C | C++ | Rust | Zig | Go |
|---|---:|---:|---:|---:|---:|---:|
| `sum_squares_3m` | 2,574 | 1,732 | 2,346 | 0,838 | 0,316 | 2,791 |
| `memory_touch_1m` | 7,622 | 4,817 | 5,850 | 5,309 | 4,104 | 7,556 |
| `fib_recursive_30` | 5,890 | 1,879 | 2,500 | 2,993 | 2,862 | 6,467 |

Ces chiffres sont un snapshot historique sur AMD EPYC 7763, Linux 7.0.0-1020-azure, quatre CPU visibles. Les temps incluent le lancement, le calcul, la capture de sortie et la terminaison. Le protocole avait 31 échantillons, un warmup exclu, un ordre contrebalancé et des intervalles bootstrap à 95 %. RSS et énergie package étaient indisponibles ; le CPU provenait de `getrusage(RUSAGE_CHILDREN)`. Les temps de build, mesurés une seule fois, sont exploratoires.

Sur ces fixtures uniquement, Heaven était 8,16× plus lent que Zig sur la somme, 1,86× sur le workload mémoire et 3,13× plus lent que C sur Fibonacci. Ce sont des rapports de médianes, pas des speedups généralisables ni une explication des causes. La campagne historique ne doit pas être fusionnée statistiquement avec d'autres protocoles ou hôtes.

## Profils de comparaison : idiomatique et contrôlé

Un profil d'exécution (natif, JVM, BEAM, WASI) ne suffit pas à caractériser
l'équité algorithmique. Chaque workload doit aussi déclarer un profil de
comparaison :

- `idiomatic` : chaque langage utilise une solution naturelle et compétente.
  Le résultat répond à la question « quel coût pour une solution idiomatique ? ».
- `algorithmically_controlled` : les implémentations partagent un algorithme,
  les mêmes entrées, la même sortie et une définition commune du travail.
  Le résultat répond à la question « quel coût à stratégie comparable ? ».

Ces profils ne partagent jamais un classement. Même un identifiant
`algorithm_profile` identique reste une déclaration de contrat à auditer,
pas une preuve que les compilateurs produisent les mêmes instructions.

Le workload `fib_recursive_30` est désormais présent dans le manifeste de main, intégré lors de la consolidation du runner. Il est déclaré `algorithmically_controlled` avec une stratégie `non_tail_recursive`. Le profil contrôlé est une déclaration revue, pas une preuve d'équivalence des instructions machine. L'issue [#678](https://github.com/aziz-abouchi/heaven/issues/678) suit les extensions des paires contrôlées et la séparation des rapports.

## Profils d'exécution séparés

### Natif AOT
C, C++, Rust, Zig, Pony, Carp et Heaven/QBE. Identifier allocateur, options, linker, bibliothèques et runtime résiduel. Go reste identifié comme natif avec runtime/GC.

### JVM
Séparer compilation javac, lancement JVM, baseline, tiered JIT, warmup, steady-state, déoptimisations, GC et mémoire retenue. Un profil AOT éventuel est distinct.

### JavaScript
Nommer moteur, version, runtime/hôte et flags. Séparer cold startup, baseline, optimisation JIT, déoptimisations et steady-state. Node, Deno, Bun et navigateur ne sont pas interchangeables.

### BEAM
Identifier séparément Erlang/OTP, Elixir et Gleam. Mesurer coût par processus, messages, latences p50/p95/p99, supervision, redémarrage, GC par processus et distribution.

### WASM/WASI
Profil distinct du natif : version runtime/WASI, imports, startup, mémoire, taille du module et coût des frontières d'appel.

## Workloads

1. Arithmétique entière, boucles, récursion et pattern matching.
2. Tableaux, structures, localité, allocations, copies et destruction.
3. Chaînes, parsing, JSON et transformation d'arbres.
4. Fonctions d'ordre supérieur, génériques, spécialisation et dispatch.
5. Compilation cold/warm/incrémentale et premier diagnostic.
6. Startup court, long-running, warmup et steady-state.
7. Acteurs, messages, supervision, reprise et coût par message.
8. Streams, backpressure, cancellation et débit.
9. Réseau, latence, pertes, retransmissions et multi-nœuds.
10. WASM/WASI et taille d'artefact.

Les workloads dépendants, QTT ou HoTT ne doivent pas être forcés dans les autres langages. Ce sont des profils de capacité séparés, avec comparaison uniquement lorsque le sens est défini.

## Schéma de mesure

Conserver commit, état dirty, hashes des sources et manifeste, versions compilateur/runtime, flags, dépendances, cible, OS, noyau, CPU, microcode, RAM, gouverneur et limites cgroup lorsque disponibles. Séparer build, load, startup, warmup, steady-state, teardown et end-to-end. Conserver les échantillons bruts, médiane, dispersion et p95/p99 pour les latences.

CPU, RSS/peak RSS, threads, allocations, octets copiés, énergie, réseau et température ne sont renseignés que si la méthode et la portée sont documentées. Valeur absente = `null`, jamais zéro. RAPL package n'est pas une énergie par processus ; RSS échantillonné n'est pas le nombre d'octets alloués ; température n'est pas puissance thermique.

## Équité expérimentale

- Vérifier les résultats avant de chronométrer.
- Utiliser des options de production documentées et compétentes.
- Épingler versions et dépendances ; conserver sources et commandes.
- Contrebalancer l'ordre et contrôler les conditions hôte.
- Définir les warmups par profil, pas arbitrairement identiques pour JIT et AOT.
- Ne pas comparer l'interpréteur Heaven avec un binaire natif concurrent.
- Ne pas agréger les profils en score universel.
- Déclarer explicitement unavailable, skipped, failed, wrong_output et timeout.

## Publication

Un rapport public inclut la couverture, les résultats bruts, la méthode, les limites, les toolchains indisponibles et les versions exactes. Un benchmark smoke CI valide l'exécutabilité, pas une conclusion statistique. Les campagnes longues sont reproductibles hors CI. Tout changement de compilateur, flags, workload ou runtime crée une configuration distincte.

## Chantiers liés

#465 matrice 15 langages ; #632 adaptateurs Java/JavaScript ; #480 profils natif/WASI/OCI/VM ; #495/#496/#497 équité et télémétrie ; #499 apprentissage concurrentiel ; #627 extension du registre ; #633 workloads appariés et profils JIT long-vivants ; #635 ressources de compilation et builds cold/warm/incrémentaux ; #636 archivage et scorecard ; #638 optimisation pilotée par les profils mesurés.


## Profils de charge opérationnels et consommation

Les microbenchmarks isolent une primitive ; ils ne représentent pas un service. Chaque famille runtime/applicative doit proposer des scénarios reproductibles avec un générateur de charge épinglé :

| Régime | Protocole | Mesures principales |
|---|---|---|
| Idle | Service démarré sans requête, puis faible débit | consommation package de base, CPU, RSS, threads, latence à faible charge |
| Nominal | Débit cible stable et distribution de payloads représentative | throughput utile, p50/p95/p99, CPU-seconds/requête, RSS plateau |
| Burst | Rafales puis retour au nominal | backlog, queue depth, p99, pertes, retries, temps de récupération |
| Saturation | Augmentation progressive de la concurrence jusqu'à la limite | débit maximal, p50/p95/p99, taux d'erreur, timeouts, CPU, mémoire |
| Long-run | Charge soutenue assez longue pour observer dérives | GC/JIT, fragmentation, residency, mémoire retenue, dérive de latence |
| Cold start | Scale-to-zero puis lancement et première requête | temps de lancement, premier diagnostic/résultat, mémoire initiale, teardown |

Pour chaque scénario, enregistrer les requêtes réussies, échouées, rejetées et expirées. Le throughput ne doit pas masquer les erreurs. Rapporter le nombre de clients, la concurrence, les distributions de payloads, le débit offert, le débit servi, les durées, les graines et les hashes.

### Normalisation des ressources

Lorsque les scopes et fenêtres sont compatibles, calculer en plus des valeurs brutes :

- CPU-seconds par requête réussie ;
- allocations et octets copiés par requête, seulement si instrumentés ;
- octets réseau entrants/sortants par requête ;
- mémoire résidente au plateau et pic RSS ;
- joules par requête ou par GiB traité, uniquement avec une fenêtre énergétique valide.

Pour RAPL, publier le delta package brut et le baseline idle séparément. Un ratio joules/requête dérivé doit être étiqueté **package-level amortized** : ce n'est pas une attribution énergétique au processus ou à l'acteur. Ne soustraire un baseline idle que si les fenêtres sont comparables, sur le même domaine et la même plage de compteur. Si la machine est partagée ou si les compteurs ne sont pas comparables, conserver les valeurs brutes et marquer le ratio indisponible.

Enregistrer le modèle CPU, le gouverneur/fréquence, les limites cgroup, le throttling et les températures lorsqu'ils sont disponibles. La température n'est ni puissance ni énergie. Une VM partagée ou un runner bruyant doit être marqué comme environnement perturbé/non comparable.

Les profils de charge doivent rester séparés des microbenchmarks et des comparaisons algorithmiquement contrôlées. Ils évaluent l'expérience opérationnelle complète, pas seulement la vitesse d'une primitive.


## Campagne statistique v3

Le runner `bench/compare/run.py` accepte désormais une campagne standard de 101 répétitions valides par implémentation, avec trois warmups exclus. Les paramètres sont explicites et conservés dans le rapport :
- `--runs`, `--warmups`, `--seed`, `--bootstrap-iterations` ;
- médiane, minimum, maximum, MAD, p90, p95 et p99 ;
- intervalle percentile-bootstrap à 95 % de la médiane, avec nombre de rééchantillonnages et seed ;
- ordre des implémentations randomisé par workload, seed et ordre effectivement exécuté ;
- JSON et CSV conservent les échantillons bruts.

**Ordonnancement désormais implémenté dans la branche de campagne :** après compilation de toutes les implémentations, les warmups et mesures sont exécutés en rounds contrebalancés. Une permutation de base, dérivée de la seed, est tournée d'une position à chaque round ; le sens est inversé à chaque cycle complet. Sur un cycle de N implémentations, chaque implémentation occupe chaque position une fois. Le JSON conserve `sample_order_strategy` et `sample_round_orders`. Cette méthode équilibre les positions, mais ne supprime pas l'autocorrélation, les effets de carry-over ni la dérive thermique : les séries temporelles et lag plots restent nécessaires. Validation CI de cette nouvelle version en attente.

101 n'est pas une garantie statistique universelle. Les campagnes doivent vérifier la stabilité, l'autocorrélation et les intervalles ; 501 répétitions peuvent être pertinentes pour des microbenchmarks courts et stables. Les mesures d'énergie package, RSS et CPU restent soumises aux limites de leur scope. Aucune valeur n'est extrapolée lorsque la mesure est indisponible.

L'issue [#734](https://github.com/aziz-abouchi/heaven/issues/734) pilote l'extension du corpus CLBG et des workloads d'usage réel.


## Référence CLBG et limites de transposition

La documentation CLBG 25.02 décrit BenchExec, cgroups Linux pour suivre les groupes de processus et namespaces utilisateurs pour limiter l'interférence avec l'hôte. Le protocole annoncé isole l'hôte du réseau et des charges concurrentes, réinitialise caches fichiers et swap, exclut la première mesure, puis répète onze fois. Pour les programmes courts, il publie selon le cas le meilleur temps écoulé des douze mesures ou un intervalle t-score à 95 % sur onze mesures CPU ; certains programmes très longs ne sont mesurés qu'une fois. La taille compressée du code source est également publiée.

Heaven ne doit pas copier aveuglément le choix « meilleur temps » : nous publierons médiane, dispersion et intervalles bootstrap, en conservant toutes les mesures brutes. Les environnements isolés et les workloads de production sont deux profils distincts. La documentation CLBG recommande aussi d'examiner les séquences, réordonnancements, lag plots et autocorrélations ; un warmup fixe ne garantit pas une amélioration JIT. Notre campagne v3 randomise l'ordre des implémentations, mais les répétitions d'une même implémentation restent groupées. L'analyse de dérive et le contrebalancement par blocs restent à implémenter.

Références : [méthode de mesure CLBG](https://benchmarksgame-team.pages.debian.net/benchmarksgame/how-programs-are-measured.html), [pourquoi les toy benchmarks](https://benchmarksgame-team.pages.debian.net/benchmarksgame/why-measure-toy-benchmark-programs.html).


### Interprétation des tailles d'échantillon

- 101 observations permettent une première estimation robuste de la médiane et un intervalle bootstrap exploratoire ; elles ne suffisent pas à caractériser finement les queues.
- Avec 101 observations et la convention nearest-rank utilisée par le runner, p99 est la 100e observation ordonnée, donc la deuxième valeur la plus élevée (et non le maximum). Il reste extrêmement instable : une seule observation au-dessus suffit à modifier fortement l'interprétation, et 101 points ne caractérisent pas correctement la queue à 1 %.
- Pour les microbenchmarks courts et stables, viser au moins 501 répétitions ; pour publier un p99 exploitable, viser 1 001 observations ou davantage, et calculer un intervalle de confiance du quantile.
- Pour les services, produire des milliers de mesures de latence par scénario et publier l'histogramme, p50/p95/p99 et les erreurs. Le nombre de requêtes ne remplace pas le nombre de répétitions indépendantes de la campagne.
- Les intervalles bootstrap décrivent la variabilité de l'échantillon observé ; ils ne corrigent pas une dérive thermique, une autocorrélation, un biais d'ordre ou l'interférence d'un hôte partagé.


### Métadonnées de version fiables

Une sortie `Unknown option: --version` ou une sortie d'aide n'est pas une version de compilateur. Le runner rejette maintenant ces diagnostics et renvoie `null` si le code de sortie est non nul ou si la première ligne ressemble à une erreur/usage. Le commit du compilateur, les hashes des fixtures, les commandes et les flags restent obligatoires pour la reproductibilité. Ajouter une commande Heaven native de version stable reste un chantier CLI.


### Niveaux de campagne et accounting des descendants

Le workflow GitHub Actions garde 101 observations pour les événements pull request et propose une campagne manuelle de 101/201/501 observations, avec 501 par défaut. Les campagnes 501 restent une étape distincte : ne pas confondre le paramètre configuré et un run réellement exécuté.

Le runner courant utilise `wait4` pour le processus enfant direct. Il ne couvre pas automatiquement l'arbre de processus d'un compilateur ou runtime qui engendre des descendants. Le chantier [#500](https://github.com/aziz-abouchi/heaven/issues/500) doit ajouter un backend Linux cgroup v2 pour le CPU/mémoire du groupe, tout en conservant le backend direct-child portable. Chaque rapport devra garder le scope d'accounting explicite ; cgroup memory peak, RSS et allocations cumulées sont des métriques différentes.


### Couverture WASM/WASI : statut explicite (2026-12-30)

Le libellé générique « WASM/WASI » dans la matrice est une famille de profils, pas une preuve de couverture homogène. Sur la branche de référence :

| Profil | Statut observé | Benchmark |
|---|---|---|
| WebAssembly Core exécuté par Wasmtime | backend/runner existant | `bench-wasm` existe ; le protocole actuel ne sépare pas toutes les phases du runtime |
| WASI Preview 1 | plateforme et entrée WASI existantes, subset | aucun profil dédié démontré par le runner historique ; ne pas assimiler `bench-wasm` à WASI |
| WASI Component Model 0.3.3 | cible Heaven non implémentée | non benchmarkable tant qu'un composant WIT valide et exécutable n'est pas produit |

La campagne doit traiter chaque profil comme une configuration indépendante avec runtime et versions épinglés. Mesurer séparément build, validation, instantiation, startup, premier appel, warmup, steady-state, appels hôte/Canonical ABI, teardown et end-to-end. Consigner le world WIT, imports, capabilities accordées, feature gates, taille d'artefact, mémoire, CPU, énergie et coûts de marshalling/copies lorsqu'ils sont instrumentés. Les valeurs absentes restent null.

L'ajout du profil Preview 1 exige un runner qui construit et exécute explicitement le binaire WASI avec les préopens et droits minimaux, vérifie le résultat attendu et classe distinctement unavailable, failed, timeout et wrong_output. Le profil Component Model 0.3.3 ne pourra entrer dans la campagne qu'après génération d'un composant depuis MIR, validation WIT/Component Model et exécution avec un runtime dont le support 0.3.3 est confirmé. Les benchmarks de composants doivent isoler le coût Canonical ABI et des interfaces async/future/stream ; ils ne doivent pas être comparés directement à un module Core sans préciser le travail et les frontières mesurés.

**État de cette mise à jour :** documentation du protocole et de la couverture, sans implémentation de runner WASI et sans résultat de performance nouveau.


## Smoke CI postérieur à la baseline #165 — 2027-01-02

L'artefact `green-fast-smoke` du run CI 53291097300 (commit testé `14f79820852d1501651cf4dfd58ccfa906b2b1aa`, Linux 7.0.0-1020-azure x86_64, 4 CPU visibles) apporte un diagnostic récent distinct de la baseline. Protocole : 3 warmups exclus, 3 processus frais par implémentation, ordre randomisé. Ce volume reste un smoke CI, pas une campagne statistique.

Médianes observées en ms :

| Workload | Heaven/QBE | Comparateurs présents |
|---|---:|---|
| `sum_squares_3m` | 3,057 | Zig 1,444 ; C++ 1,647 ; Rust 2,039 ; C 2,193 ; Go 3,849 ; Java 29,752 ; Node 35,765 |
| `memory_touch_1m` | 6,465 | Zig 5,308 ; C 5,815 ; C++ 6,216 ; Rust 6,284 ; Go 7,191 ; Java 41,107 ; Node 47,668 |
| `fib_recursive_30` | 5,523 | Zig 3,127 ; C 3,263 ; C++ 3,381 ; Rust 3,618 ; Go 5,677 |

Les sorties attendues sont correctes pour les échantillons conservés. Comparées aux médianes #165, ces valeurs sont plus basses pour Heaven, mais ce constat n'établit pas un gain causal : les campagnes ne sont pas un A/B apparié sur le même état et le même protocole. Ne pas remplacer la baseline #165 ni publier un speedup à partir de ce smoke.

CPU et pic RSS sont collectés avec `wait4` sur l'enfant direct. Énergie package indisponible (`null`). Le RSS n'est pas l'allocation cumulée ni le pic du process tree.

Le run séparé `--allocation-diagnostics` concerne le CLI Heaven pendant `compile_qbe`, pas le runtime généré : environ 11,853–12,123 allocations, 19.16–19.18 MB cumulés, 16.10 MB de pic live, zéro échec sur ces trois fixtures. Les copies sémantiques restent non instrumentées. Ces valeurs sont des diagnostics de compilation, pas un coût mémoire par exécution.

Conclusion : nouveau signal de diagnostic, aucune optimisation runtime revendiquée. Le prochain travail est d'identifier le coût de la récursion terminale dans QBE, puis le chemin allocation/adressage mémoire, avec profils, IR/désassemblage et A/B apparié après modification. La campagne longue reste conditionnée à une optimisation sémantiquement validée.


### Correction de l'audit QBE — récursion terminale et mémoire (2027-01-02)

Ne pas présumer que la récursion terminale est non optimisée : l'émetteur QBE contient déjà une transformation des self-tail-calls en boucle et une fusion partielle des SCC terminales. Le profiling doit examiner le QBE IL et l'assembleur émis, puis identifier un coût mesuré dans les boucles résultantes. Les primitives `__peek_int64`/`__poke_int64` sont également déjà abaissées en accès mémoire QBE directs avec tests ; leur réécriture n'est pas une action justifiée sans nouveau hotspot observé.

Le workload mémoire Heaven est idiomatique et non algorithmiquement contrôlé par rapport aux boucles C/Rust/Zig : il utilise deux parcours récursifs terminaux. Ajouter une fixture itérative Heaven distincte, conserver la fixture originale et vérifier les mêmes résultats. Le backend QBE utilise une région BSS statique de 16 MiB avec bump-pointer global et `raw_free` no-op ; ne pas présenter cette charge comme un test d'allocation/libération générale. Une stratégie avec restitution/réutilisation mémoire doit être évaluée séparément avec bornes, tests de sûreté et mesures runtime instrumentées.

Aucun gain runtime n'est revendiqué tant qu'une transformation ciblée n'a pas passé les tests différentiels, les tests de sécurité/mémoire et un A/B apparié sur le même environnement.
