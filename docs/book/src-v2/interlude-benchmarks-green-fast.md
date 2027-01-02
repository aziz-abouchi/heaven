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

## État vérifié au 2027-01-02 — ne pas confondre avec les campagnes historiques

Les tableaux précédents décrivent des campagnes historiques identifiées par leurs artefacts. Ils ne constituent pas la baseline actuelle à annoncer sans préciser leur date et leur commit. La dernière campagne statistique terminée est #167 : 101 échantillons par implémentation, 3 warmups et 4 000 bootstrap. Les médianes Heaven/QBE sont :

| Workload | Heaven/QBE | Comparateur | Médiane comparateur | Rapport |
|---|---:|---|---:|---:|
| `sum_squares_3m` | 3,556 ms | Zig | 1,755 ms | 2,03× |
| `memory_touch_1m` | 6,259 ms | Zig | 4,827 ms | 1,30× |
| `fib_recursive_30` | 6,910 ms (brut) | — | — | Non comparable |

Ces valeurs sont propres aux workloads. Les campagnes #165/#166/#167 sont toutes postérieures à #1088 ; les captures SSA et assembleur QBE de `memory_touch` sont identiques entre elles et ne contiennent aucun callsite vers `__peek_int64`/`__poke_int64`. La baisse des temps absolus dans #167 concerne également les comparateurs : elle ne prouve donc pas un gain causal de #1088. Le résultat Fibonacci de #167 est conservé comme observation brute uniquement : la fixture Heaven utilisait deux clauses de motifs (`fib 0`, `fib 1`), tandis que C/C++/Rust/Zig/Go utilisaient une condition unique `n < 2`. Le contrôle de flot source n'était donc pas identique. La PR #1178 aligne la condition de base, mais le premier essai #168 a échoué car la forme `fn fib(n)` n'était pas acceptée. La fixture est maintenant en syntaxe Heaven native `fib n = if ...` et une nouvelle campagne est en cours ; ne pas publier de ratio Fibonacci avant sa réussite.

Heaven/QBE reste derrière les comparateurs indiqués. Le RSS direct-child Heaven est respectivement 14 580, 15 172 et 15 668 KiB ; ce n'est pas une mesure d'allocations runtime et cela ne démontre aucun avantage mémoire. Énergie indisponible, diagnostics d'allocation non activés et copies non attribuées. Ne pas remplacer ces absences par des estimations.

La matrice courante inclut C, C++, Rust, Zig, Go, Java/HotSpot et JavaScript/Node en plus de Heaven/QBE, selon les workloads effectivement présents. Pony, Carp, Haskell/GHC, Idris 2, Lys, SWI-Prolog et Erlang/OTP restent des ajouts à réaliser et qualifier. Une entrée dans une matrice ne vaut pas résultat : chaque toolchain doit compiler, passer les contrôles de sortie et publier ses échecs.

La campagne statistique élargie est volontairement différée jusqu'à ce que des optimisations soient implémentées et validées. La prochaine publication devra conserver les échantillons bruts, versions, flags, warmups, ordre randomisé/contrebalancé, mesures mémoire et provenance des compteurs énergétiques. Voir [l'audit des backends et de la matrice du 2027-01-02](../../benchmarks/2027-01-02-backend-and-language-gap-audit.md).


Une campagne distincte QBE natif vs WASM Core est en préparation dans la PR [#1183](https://github.com/aziz-abouchi/heaven/pull/1183). Elle utilise le même source Heaven, valide la sortie à chaque échantillon et mesure des processus frais. Son premier workload inclut le coût de démarrage Wasmtime ; ce n'est ni un benchmark WASI ni une mesure steady-state. Aucun résultat n'est encore publié.
