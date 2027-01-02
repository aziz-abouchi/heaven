# Interlude — Mesurer Heaven sans fabriquer de classement

> Ce chapitre décrit la méthode et l'état des outils de benchmark. Il ne revendique aucune supériorité de performance.

## Pourquoi mesurer par profils ?

Un binaire natif AOT, une application JVM avec JIT, un programme JavaScript optimisé à chaud et un processus BEAM ne partagent pas le même cycle de vie. Un classement unique mélangerait des coûts et des objectifs différents. Heaven doit donc être comparé par workload et par profil d'exécution.

## Ce qui est mesuré aujourd'hui

Le manifeste `bench/compare/manifest.json` de `main` contient trois workloads natifs : `sum_squares_3m`, `memory_touch_1m` et `fib_recursive_30`. Les deux premiers déclarent huit implémentations (Heaven/QBE, C, Rust, Zig, C++, Go, Java et JavaScript/Node.js) ; Fibonacci en déclare six (Heaven/QBE, C, Rust, Zig, C++ et Go). Les deux premiers workloads sont idiomatiques et leurs stratégies diffèrent ; Fibonacci est déclaré algorithmiquement contrôlé avec une récursion naïve non terminale commune.

Le runner compile les fixtures, vérifie la sortie exacte, effectue un warmup exclu puis des répétitions en processus frais. Il mesure le temps mural de build et le temps mural d'exécution. Sur POSIX, `wait4` fournit le CPU et le pic RSS du processus enfant direct. L'énergie RAPL, lorsqu'elle est disponible, reste une mesure du package matériel et non du processus. Le runner rejette les deltas si le domaine ou la plage du compteur change, ou si une lecture est hors plage. Les métriques indisponibles restent nulles. Le delta RAPL n'est calculé que si le domaine et la plage de compteur avant/après sont identiques et valides ; sinon il reste indisponible.

La CI générale conserve un smoke court. La campagne longue [run 52632170688](https://github.com/aziz-abouchi/heaven/actions/runs/52632170688) a produit l'artefact [18192550461](https://github.com/aziz-abouchi/heaven/actions/runs/52632170688). Elle contient 101 observations valides par implémentation, trois warmups exclus, et les douze couples workload/implémentation ont réussi.

| Workload, médiane en ms | Heaven/QBE | C | Rust | Zig |
|---|---:|---:|---:|---:|
| Somme des carrés, 3 M | 3,528 | 2,468 | 2,463 | 1,403 |
| Accès mémoire, 8 MiB | 5,622 | 4,523 | 4,530 | 4,524 |
| Fibonacci récursif(30) | 7,810 | 3,542 | 4,598 | 3,565 |

Sur cette campagne, Heaven est 2,52× plus lent que Zig sur la somme, environ 24 % plus lent que les solutions natives sur l'accès mémoire et 2,21× plus lent que C sur Fibonacci. Ce sont des résultats propres à ces fixtures, à leurs stratégies et à cet hôte, pas un classement universel. Le profil de somme et le profil mémoire sont idiomatiques et leurs stratégies diffèrent ; Fibonacci est le premier workload contrôlé algorithmiquement.

La PR [#739](https://github.com/aziz-abouchi/heaven/pull/739) étend le manifeste à C++ et Go, soit six implémentations sur les trois workloads. C++ utilise `g++ -O3` ; Go utilise `go build` avec sa version enregistrée explicitement. La fixture mémoire Go utilise une slice gérée par le runtime : elle reste dans le profil idiomatique et ne doit pas être interprétée comme un duel d'allocateurs équivalents. Les résultats de cette extension seront publiés seulement après une campagne valide.

**Réserve de provenance :** le rapport marque l'arbre comme dirty parce que `docs/STATUS.md` a été régénéré par le bootstrap. Le fichier `post-build-git-status.txt` confirme cette seule modification résiduelle après restauration de `README.md`. Le workflow a été corrigé pour restaurer aussi `docs/STATUS.md` ; une nouvelle campagne devra confirmer un état propre. Les fixtures restent identifiées par hashes. RAPL n'a fourni aucune mesure d'énergie ; les valeurs restent nulles. Le RSS est le pic du processus enfant direct, pas les allocations cumulées.

La campagne initiale exécutait les 101 répétitions d'une implémentation à la suite. Le runner est maintenant modifié dans la branche de campagne pour compiler d'abord toutes les implémentations puis exécuter warmups et mesures en rounds contrebalancés. Une permutation de base est tournée à chaque round, avec inversion du sens à chaque cycle complet. Le JSON conserve les ordres réellement utilisés. Cette méthode équilibre la position, sans prétendre éliminer autocorrélation ou dérive thermique ; la validation CI et une nouvelle campagne restent nécessaires.

![Ordonnancement contrebalancé des benchmarks](images/benchmark-counterbalanced-rounds.svg)

Java/JVM et JavaScript/Node.js font désormais partie du manifeste main pour les workloads `sum_squares_3m` et `memory_touch_1m`. Leur présence dans le manifeste ne garantit pas qu'une campagne complète récente ait été exécutée.

## Snapshot mesuré : scorecard v2 de la PR #442

Un artefact réel est disponible pour la PR [#442](https://github.com/aziz-abouchi/heaven/pull/442), run CI [52463896835](https://github.com/aziz-abouchi/heaven/actions/runs/52463896835), commit de merge `c53f6d8502fceb792bada5571d81d606c84d39a9`. Cette campagne n'est **pas encore intégrée à main**. Elle a comparé six implémentations natives sur trois workloads, avec 31 échantillons valides par implémentation, un warmup exclu, ordre de mesure mélangé à chaque round, et vérification exacte de stdout.

Hôte : AMD EPYC 7763, Linux 7.0.0-1020-azure, 4 CPU visibles. Les temps incluent le démarrage du processus, le calcul, la capture de sortie et la terminaison.

| Workload (médiane, ms) | Heaven/QBE | C | C++ | Rust | Zig | Go |
|---|---:|---:|---:|---:|---:|---:|
| Somme des carrés, 3 M | 2,574 | 1,732 | 2,346 | 0,838 | 0,316 | 2,791 |
| Mémoire, 8 MiB | 7,622 | 4,817 | 5,850 | 5,309 | 4,104 | 7,556 |
| Fibonacci récursif(30) | 5,890 | 1,879 | 2,500 | 2,993 | 2,862 | 6,467 |

| Workload | p95 Heaven | Plus rapide | Médiane plus rapide | Rapport Heaven / meilleur |
|---|---:|---|---:|---:|
| Somme des carrés | 2,619 ms | Zig | 0,316 ms | 8,16× |
| Mémoire | 8,121 ms | Zig | 4,104 ms | 1,86× |
| Fibonacci | 6,024 ms | C | 1,879 ms | 3,13× |

**Interprétation limitée.** Sur ces trois fixtures, Heaven est derrière les meilleures implémentations mesurées. Ce résultat est utile : il donne des cibles concrètes au travail d'optimisation, mais il n'identifie pas encore les causes. La somme des carrés compare la récursion terminale Heaven à des boucles natives ; Fibonacci compare une récursion naïve ; le test mémoire compare un parcours/allocation, mais pas des allocateurs ou modèles mémoire identiques.

Les builds ont été mesurés une seule fois : Heaven ~0,23–0,24 s, C ~0,05–0,06 s, C++ ~0,30–0,46 s, Rust ~0,08–5,74 s, Zig ~0,21–0,64 s, Go ~0,11–8,34 s selon le workload. Ces valeurs sont exploratoires et fortement sensibles au cache et à l'état des toolchains ; elles ne constituent pas une comparaison fiable des temps de compilation.

Le rapport n'a pas de RSS ni d'énergie package disponibles pour ces échantillons. Le CPU provient de `getrusage(RUSAGE_CHILDREN)` dans cette ancienne campagne et ne doit pas être confondu avec l'attribution wait4 du runner actuel. Les données de cet artefact historique ne doivent pas être présentées comme une nouvelle campagne.


## Ce que nous reprenons du Computer Language Benchmarks Game

Le [Computer Language Benchmarks Game](https://benchmarksgame-team.pages.debian.net/benchmarksgame/) fournit un corpus de petits problèmes avec des sources consultables, des implémentations communautaires et des mesures de temps, mémoire, CPU, charge CPU et taille compressée du code. Les familles incluent calcul numérique (spectral-norm, n-body, mandelbrot), arbres et récursion (binary-trees, fannkuch-redux), données textuelles (fasta, k-nucleotide, reverse-complement, regex-redux), concurrence (thread-ring, chameneos-redux) et calcul arbitraire (pidigits). Le projet encourage l'inspection des sources et permet plusieurs implémentations d'un même exercice.

Cette méthode est une base, pas un oracle. Les solutions peuvent utiliser des stratégies différentes, du SIMD manuel ou du parallélisme, et les benchmarks synthétiques ne représentent pas seuls les applications réelles. Heaven doit donc maintenir deux catégories distinctes : comparaisons idiomatiques et comparaisons algorithmiquement contrôlées. Nous devons compléter le corpus avec des workloads applicatifs, compilation, services long-vivants, streams, acteurs, réseau, WASI et consommation.

Le plan d'extension et les critères de validation sont suivis dans [l'issue #734](https://github.com/aziz-abouchi/heaven/issues/734).

### Détail du protocole CLBG

La documentation CLBG consultée pour la version 25.02 indique l'utilisation de BenchExec, avec cgroups Linux pour suivre les groupes de processus et namespaces utilisateurs pour limiter les interférences. L'hôte est isolé du réseau et laissé au repos ; caches de fichiers et swap sont réinitialisés avant chaque programme. La première mesure est exclue, puis le programme est mesuré onze fois de plus. Pour les programmes assez courts, le site publie soit le meilleur temps écoulé des douze mesures, soit un intervalle de confiance t-score à 95 % sur onze mesures de temps CPU ; les programmes très longs peuvent n'être mesurés qu'une fois.

Ce choix n'est pas universel et n'est pas directement comparable à notre médiane bootstrap : il faut publier la statistique choisie et la raison. Le point à retenir est surtout l'isolation du processus, la gestion explicite des caches, la validation de sortie et la conservation d'un protocole reproductible. Voir [la méthode officielle de mesure](https://benchmarksgame-team.pages.debian.net/benchmarksgame/how-programs-are-measured.html).

Le CLBG recommande également d'examiner les séquences de mesures, les réordonnancements, les graphes de retard et l'autocorrélation. Il avertit qu'un warmup arbitraire ne garantit pas une amélioration, notamment pour les JIT. Notre campagne v3 randomise l'ordre des implémentations, mais les répétitions d'une même implémentation restent groupées : les diagnostics de dérive et le contrebalancement par blocs restent à implémenter. Voir [pourquoi les toy benchmarks sont utilisés](https://benchmarksgame-team.pages.debian.net/benchmarksgame/why-measure-toy-benchmark-programs.html).


![Cartographie des familles de benchmarks et de leurs mesures](images/benchmark-corpus-map.svg)


### Combien de répétitions ?

101 répétitions sont un premier palier pour estimer la médiane, pas une garantie pour les queues. Avec la convention nearest-rank, avec 101 observations, le p99 nearest-rank est la deuxième valeur la plus élevée, pas le maximum ; il reste trop proche de l'extrémité pour caractériser correctement la queue. Pour les microbenchmarks courts, viser 501 répétitions ; pour un p99 exploitable, viser au moins 1 001 observations et un intervalle de confiance du quantile. Pour un service, collecter des milliers de latences par scénario, avec histogrammes et erreurs.

Un bootstrap étroit ne prouve pas l'absence de biais : il ne corrige ni dérive thermique, ni autocorrélation, ni ordre de passage, ni bruit d'un hôte partagé. Il faut regarder les séquences et les graphes de retard, pas seulement la médiane.

## Première instrumentation allocateur

Le CLI natif dispose maintenant d'un compteur process-level opt-in, activé par `HEAVEN_ALLOC_STATS=1`. Il rapporte les appels d'allocation réussis, les octets demandés cumulés par ces appels, les octets demandés vivants et leur pic, ainsi que les échecs d'allocation. Les opérations `resize` et `remap` réussies ajustent le volume vivant, sans augmenter le cumul des appels `alloc`. Le wrapper utilise des compteurs atomiques et n'est pas installé sur le chemin normal lorsque le flag est absent.

Cette première étape ne mesure ni les octets réservés par l'allocateur ou l'OS, ni le RSS, ni les copies sémantiques, ni les allocations des sous-processus. Elle n'attribue pas encore les coûts par phase compilateur/runtime. Le runner de campagne ne collecte pas encore automatiquement la ligne de diagnostic : aucune métrique d'allocation n'est donc publiée dans les scorecards à ce stade. Les mesures de temps et d'énergie doivent rester non instrumentées.

## Lire les résultats

- **Compilation** : temps de build et artefact, séparés de l'exécution.
- **Startup** : lancement et initialisation du processus ou de la VM.
- **Warmup** : phase d'échauffement exclue des mesures steady-state.
- **Steady-state** : exécutions répétées sur un environnement chaud.
- **Ressources** : CPU et RSS par processus quand le système les expose ; énergie package comme mesure de domaine matériel, non attribuée au processus.
- **Disponibilité** : une métrique absente est `null`, pas zéro.

La durée murale des processus frais inclut lancement, exécution, capture de sortie et terminaison. Le RSS échantillonné peut manquer les pics très courts. L'énergie RAPL package contient le bruit des autres processus. Ces limites doivent accompagner chaque rapport.

## Profils de comparaison

| Profil | Comparateurs | Particularités à séparer |
|---|---|---|
| Natif AOT | C, C++, Rust, Zig, Go, Pony, Carp, V, Heaven/QBE | Optimisation, runtime, allocateur, options et cible |
| Fonctionnel / ML | Haskell/GHC, Idris 2, OCaml | Backend, GC, compilation, spécialisations et RTS |
| JVM | Java | JDK, tiered JIT, warmup, GC, startup et steady-state |
| JavaScript | moteur + runtime identifiés | V8/SpiderMonkey/JavaScriptCore, Node/Deno/Bun, tiers JIT et déoptimisations |
| BEAM | Erlang/OTP, Elixir, Gleam | Processus, messages, supervision, GC par processus, distribution |
| Recherche | lys-lang, Goose, Rattle | Dépôt, commit, maturité, toolchain et profil exécutable à qualifier avant mesure |
| Portable | WASM/WASI | Runtime, version WASI, imports, startup, mémoire et coût de frontière |

Cette table est un registre de travail, pas une déclaration que tous les adaptateurs existent. Une entrée non qualifiée reste `unverified` ou `unavailable`.

## Deux types de comparaison

Un benchmark peut répondre à deux questions différentes. Le profil
**idiomatique** compare des solutions naturelles, même si leurs algorithmes
diffèrent. Le profil **contrôlé** compare des implémentations qui partagent un
algorithme et une définition du travail utile.

![Comparaison entre profils idiomatiques et algorithmiquement contrôlés](images/benchmark-comparison-profiles.svg)

Exemple : comparer une récursion terminale Heaven à une boucle C mesure des
solutions idiomatiques différentes. Comparer la même récursion non terminale
dans Heaven, C, Rust et Zig est plus contrôlé. Cela ne prouve toujours pas
l'équivalence des instructions machine : il faut examiner les sources, les
options, les sorties et les profils générés.

Le workload `fib_recursive_30` est désormais présent dans le manifeste de main depuis la consolidation du runner. Il est déclaré comme profil algorithmiquement contrôlé, mais cette déclaration reste un contrat à auditer et non une preuve d'équivalence du code machine. Les travaux suivants doivent ajouter des paires comparables pour les familles mémoire, parsing et appels indirects.

## Workloads à ajouter

1. Calcul entier, récursion et pattern matching.
2. Chaînes, parsing, transformation d'arbres et JSON.
3. Structures de données, localité, allocation, copie et libération.
4. Fonctions d'ordre supérieur, génériques et spécialisations.
5. Compilation cold/warm/incrémentale et premier diagnostic.
6. Startup court, long-running et warmup JIT.
7. Acteurs, mailboxes, supervision, reprise et coût par message.
8. Streams, backpressure, cancellation et débit.
9. Réseau local puis multi-nœuds, pertes et latences.
10. WASM/WASI, taille d'artefact et coût des appels d'interface.

Pour les services et runtimes long-vivants, ces familles doivent être exercées sous charge idle, nominale, burst, saturée et long-run. Il faut publier latence p50/p95/p99, débit servi et offert, erreurs/timeouts, CPU par requête, mémoire au plateau et coût de récupération après burst. L'énergie RAPL doit être publiée comme mesure package brute ; un coût énergétique par requête est seulement amorti au niveau package, jamais attribué au processus. Les détails et règles de comparabilité sont dans la spécification de matrice.

Chaque workload doit vérifier la sortie et les propriétés sémantiques avant toute mesure. Fournir une variante idiomatique et, lorsque pertinent, une variante algorithmique contrainte, clairement étiquetées.

## Règles de publication

- Fixer les versions et commits de Heaven, compilateurs, runtimes et dépendances.
- Garder les sources, commandes, flags, hashes et échantillons bruts.
- Contrebalancer l'ordre des mesures et documenter les warmups.
- Séparer compilation, chargement, startup, warmup, steady-state et teardown.
- Mesurer énergie, température, réseau et allocations uniquement avec une méthode documentée.
- Ne pas attribuer une mesure hôte à un processus.
- Publier les résultats négatifs et les toolchains indisponibles.
- Ne jamais transformer des métriques hétérogènes en score universel.
- Ne jamais annoncer un speedup sans comparer le même travail utile, les mêmes résultats et des configurations compétentes.

## Carte de lecture

Pour lancer le banc natif actuel, voir [bench/compare/README.md](../../../bench/compare/README.md). Pour les critères complets, lire [la charte Green & Fast](../../spec/_performance_charter.md) et [le contrat benchmark](../../spec/_bench.md). Le chantier d'extension de la matrice est suivi dans les issues #465, #627, #633, #635 et #734.


## Profilage et optimisation

Le runner GREEN & FAST répond à « combien ? », mais pas toujours à « pourquoi ? ». Le nouvel outil Linux `profile_perf.py` permet d'examiner cycles, instructions, branches, défauts de cache, changements de contexte et défauts de page, lorsque les permissions et le processeur le permettent. Il conserve les lignes brutes de perf sans inventer de valeurs pour les événements indisponibles.

![Boucle de profiling et d'optimisation](images/profiling-optimization-loop.svg)

Le cycle recommandé est : mesurer, diagnostiquer, modifier une cause à la fois, vérifier par différentiel et fuzzing, puis accepter ou annuler selon les résultats. Un compteur n'est pas une preuve causale. Le profilage ne prouve pas non plus la préservation sémantique d'une transformation. Les call graphs échantillonnés et le mapping des symboles vers Heaven/MIR/QBE restent un chantier futur suivi dans [#731](https://github.com/aziz-abouchi/heaven/issues/731).

Commande indicative depuis la racine du dépôt :

    python3 bench/compare/profile_perf.py --runs 5 --warmups 1 --output perf-report.json -- ./zig-out/bin/heaven run workload.hvn

Le temps mural de cet outil inclut le wrapper perf. Son rapport est diagnostique et ne doit pas être comparé directement au runner de benchmark. La spécification [`_profiling_toolchain.md`](../../spec/_profiling_toolchain.md) décrit les scopes, les limites et l'interprétation des compteurs.

### Attente sans polling du processus enfant

Sur Linux, le runner peut attendre la fin d'un échantillon via un pidfd et `poll`, puis appeler `wait4` pour collecter les ressources du processus enfant direct. Cela évite les réveils périodiques du parent pendant les exécutions courtes. Les systèmes sans pidfd conservent le fallback borné `wait4(WNOHANG)`/polling. Ce changement réduit le bruit et le travail du processus de mesure ; il ne change ni la portée CPU/RSS ni la portée matérielle des compteurs d'énergie.


## État comparatif vérifié au 2027-01-02

La dernière baseline comparative retenue ici est la campagne #165. Les mesures de smoke CI à trois répétitions sont des diagnostics et ne remplacent pas cette campagne. Les médianes publiées pour les trois workloads sont :

| Workload | Heaven/QBE | Référence | Rapport |
|---|---:|---:|---:|
| `sum_squares_3m` | 4,371 ms | Zig 2,048 ms | Heaven 2,13× plus lent |
| `memory_touch_1m` | 8,184 ms | Zig 6,449 ms | Heaven 1,27× plus lent |
| `fib_recursive_30` | 8,814 ms | C 4,288 ms | Heaven 2,05× plus lent |

Ces chiffres sont spécifiques aux fixtures, options et à l'hôte de la campagne #165. Ils ne constituent pas un classement universel et ne doivent pas être fusionnés avec les anciens tableaux issus d'autres runners. La liste de comparateurs déjà représentés dans la matrice comprend C, C++, Rust, Zig, Go, Java/HotSpot et JavaScript/Node, avec participation variable selon le workload.

Pony, Carp, Haskell/GHC, Idris 2, Lys, SWI-Prolog et Erlang/OTP sont des ajouts demandés et suivis dans le chantier d'instrumentation/adaptateurs ; ils ne sont pas encore des résultats comparatifs validés. Elixir et Gleam sont des extensions possibles pour la famille BEAM. Chaque adaptateur devra épingler versions et options, vérifier la sortie, conserver les échantillons bruts et déclarer les métriques absentes comme indisponibles.

Les comparaisons Heaven doivent aussi séparer les backends : QBE natif et WASM/WASI sur le sous-ensemble réellement commun ; JavaScript uniquement lorsque le lowering MIR existe ; JVM, BEAM et Heaven VM uniquement lorsqu'ils sont opérationnels. Il faut distinguer coût d'émission, compilation externe, startup, warmup/JIT, exécution steady-state, mémoire et énergie. Un backend planifié n'est pas un candidat benchmarkable.

À ce jour, aucune mesure énergétique fiable n'est revendiquée pour la campagne de référence. Le RSS de processus n'est pas équivalent aux allocations vivantes ou cumulées. Les optimisations doivent être appliquées et validées avant de relancer une campagne statistique complète ; aucun gain n'est présumé.


## Campagne native #182 — 2 janvier 2027 (validation de la branche #1187)

La campagne #182 (run [53290259958](https://github.com/aziz-abouchi/heaven/actions/runs/53290259958), artefact `heaven-green-fast-182-1`, SHA-256 `841653db5a98b4db60a5e059f9b8f30ae0a3d44a215b450047e0d258704a2849`) a terminé avec succès : 101 processus frais par implémentation, 3 warmups exclus, 4 000 itérations bootstrap et validation exacte de stdout. L'arbre mesuré est propre. Le commit de merge synthétique est `a7ebb054926b8acc6d152f448ae3cc17874ec12f`. Hôte : AMD EPYC 9V45, Linux Azure, 4 vCPU.

| Workload | Heaven/QBE | Zig | C | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,2081 ms | 1,8599 ms | 2,4470 ms | 2,1363 ms | 2,5162 ms | 3,6977 ms |
| memory_touch_1m | 5,8289 ms | 5,5472 ms | 6,0869 ms | 6,4307 ms | 6,0550 ms | 6,9687 ms |
| fib_recursive_30 | 5,1689 ms | 3,3247 ms | 3,7110 ms | 3,6992 ms | 3,9726 ms | 5,6298 ms |

Java et Node ont aussi été exécutés sur les deux premiers workloads : Java 33,4017/38,5495 ms et Node 36,7360/47,5607 ms (somme/mémoire). Le RSS médian Heaven est de 14 592/15 180/15 676 KiB, dans l'ordre des workloads. Il s'agit du pic RSS du processus enfant direct, non d'une mesure d'allocations attribuées.

**Interprétation :** Heaven reste derrière Zig sur les trois workloads. Sur l'accès mémoire, l'écart de médiane est d'environ 5,1 %. Cela décrit cette fixture et cet hôte ; cela ne démontre pas un gain causal de la transformation #1187. Le run #182 mesure la branche candidate dans la CI PR, mais ne contient pas une paire base/candidat exécutée sur le même runner.

**Limites :** aucune mesure `energy_package_uj` n'est disponible. Le profilage `perf stat` a été tenté mais refusé par `perf_event_paranoid=4`. Aucun gain énergétique ou de cycles n'est revendiqué. La campagne #180 utilisait un Intel Xeon Platinum 8573C ; #182 utilise un AMD EPYC 9V45. Les temps des deux campagnes ne doivent donc pas être soustraits pour annoncer une progression ou une régression.


## Campagne native #183 : validation du candidat QBE

Le run [53294520406](https://github.com/aziz-abouchi/heaven/actions/runs/53294520406) a terminé avec succès : 101 processus frais par implémentation, 3 warmups exclus, 4 000 itérations bootstrap et vérification exacte des sorties. Il mesure le candidat QBE, pas un A/B apparié avec la base.

| Charge | Heaven/QBE | Zig | C | C++ | Rust | Go |
|---|---:|---:|---:|---:|---:|---:|
| Somme de carrés | 2,4251 ms | 1,2260 ms | 1,9006 ms | 1,4945 ms | 1,7084 ms | 2,8734 ms |
| Accès mémoire | 4,5372 ms | 4,5255 ms | 4,3636 ms | 4,5648 ms | 5,2228 ms | 5,5010 ms |
| Fibonacci récursif | 6,5356 ms | 3,2084 ms | 2,9262 ms | 2,9325 ms | 3,6870 ms | 4,9079 ms |

Hôte GitHub Actions Linux x86_64, 4 vCPU. Les chiffres ne doivent pas être comparés directement à #182 : hôtes différents. Heaven est presque à égalité avec Zig sur l'accès mémoire dans cette fixture, mais reste derrière sur somme et Fibonacci. Ce n'est pas une preuve du gain de l'optimisation. Énergie package indisponible ; RSS reste un pic de processus, non une mesure d'allocations. Le prochain test nécessaire est un A/B base/candidat intercalé sur le même runner.


## Campagne native #185 — 2 janvier 2027

Le run [53297224784](https://github.com/aziz-abouchi/heaven/actions/runs/53297224784), artefact `heaven-green-fast-185-1`, a terminé avec succès sur AMD EPYC 7763 (4 vCPU), avec 101 processus frais, 3 warmups exclus, 4 000 itérations bootstrap et vérification exacte des sorties.

| Workload (médiane, ms) | Heaven/QBE | Zig | C | C++ | Rust | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Somme de carrés | 3,3451 | 1,7987 | 3,4896 | 2,0902 | 2,4265 | 4,7712 | 40,8706 | 52,4875 |
| Accès mémoire | 6,7525 | 6,6479 | 6,9072 | 6,9387 | 7,1269 | 8,8362 | 48,9100 | 71,0048 |
| Fibonacci récursif | 8,1724 | 4,3125 | 4,2579 | 4,2507 | 4,8855 | 7,5412 | — | — |

Heaven est proche de Zig sur l'accès mémoire, mais reste derrière sur les deux autres workloads. RSS médian Heaven : 14 528 / 15 120 / 15 616 KiB. Aucun compteur énergétique n'a fourni de mesure ; les allocations détaillées n'étaient pas activées. La campagne compare les langages avec des ordres contrebalancés, pas le candidat QBE contre la base. Elle ne permet donc pas de conclure à un gain causal de #1198.


## Campagne #186 : Java/Node sur les trois charges

Le run [53298996838](https://github.com/aziz-abouchi/heaven/actions/runs/53298996838) a terminé avec 101 processus frais par implémentation, 3 warmups exclus et validation exacte des sorties. Hôte : AMD EPYC 9V74, 4 vCPU. Les médianes (ms) sont :

| Charge | Heaven/QBE | Zig | C | C++ | Rust | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Somme de carrés | 3,5465 | 1,7565 | 2,1459 | 2,1849 | 2,1578 | 4,4482 | 34,4062 | 43,7417 |
| Accès mémoire | 6,8648 | 5,1701 | 5,6798 | 6,2242 | 6,6014 | 7,3235 | 42,4830 | 59,6537 |
| Fibonacci récursif | 7,2439 | 4,1414 | 3,8831 | 4,1489 | 4,6138 | 6,7182 | 35,3070 | 29,3815 |

Java/HotSpot et Node.js/V8 couvrent maintenant Fibonacci. Cette fixture applique la même récursion naïve non terminale ; somme et mémoire restent des comparaisons de stratégies différentes (récursion Heaven, boucles pour plusieurs références). RSS médian Heaven : 14 448/15 040/15 604 KiB ; ce sont des pics RSS, pas des allocations. Énergie indisponible. Aucun gain énergétique ou causal QBE n'est revendiqué. Hôte différent de #185 : les temps ne sont pas directement soustractibles.


## Campagne #188 — candidat QBE #1208

Le run [53300555593](https://github.com/aziz-abouchi/heaven/actions/runs/53300555593) a terminé avec 101 processus frais par implémentation, 3 warmups exclus, ordre randomisé et validation exacte des sorties. Hôte : AMD EPYC 9V74, 4 vCPU.

| Charge | Heaven/QBE | Zig | C | C++ | Rust | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Somme de carrés | 2,5997 ms | 1,5076 | 2,0261 | 2,0215 | 1,9464 | 4,2014 | 32,7156 | 42,2388 |
| Accès mémoire | 5,4312 ms | 4,8054 | 5,5358 | 5,5816 | 6,2670 | 6,8340 | 40,7330 | 57,7630 |
| Fibonacci récursif | 6,3911 ms | 3,7271 | 3,8215 | 3,6916 | 4,2931 | 6,2237 | 33,5825 | 27,9053 |

Heaven est proche de C/C++ sur l'accès mémoire dans cette campagne, mais reste derrière Zig sur les trois charges et derrière C/C++ sur Fibonacci. Le run porte le candidat QBE #1208, mais n'est pas un A/B apparié base/candidat : il ne prouve pas que le patch est la cause d'un éventuel changement. Énergie et compteurs `perf` indisponibles (politique hôte `perf_event_paranoid=4`). RSS médian Heaven : 14 532/15 128/15 692 KiB, sans équivalence avec les allocations vivantes.


Par rapport aux médianes #186, les médianes Heaven #188 sont inférieures d'environ 26,7 % (somme), 20,9 % (mémoire) et 11,8 % (Fibonacci). Même modèle EPYC 9V74, mais runner distinct : c'est un signal descriptif, pas un A/B causal ni une preuve que le patch QBE explique l'écart.


**Inspection du codegen #188 :** le corps Fibonacci contient deux comparaisons utilisées uniquement comme conditions de branchement. Dans la sortie MIR/QBE de la base, elles produisent `%t =w ceql ...`, puis `%r =l extsw %t`, puis `jnz %r`. Dans le candidat, l'extension et le registre i64 intermédiaire disparaissent : `%t =w ceql ...` est directement consommé par `jnz %t`. Le test négatif conserve le résultat i64 canonique dès qu'une comparaison a un autre usage. Cette différence est confirmée par les fichiers SSA et l'assembleur conservés dans l'artefact #188 ; elle prouve une réduction de code généré sur ces chemins, pas à elle seule une amélioration mesurée du temps total.
