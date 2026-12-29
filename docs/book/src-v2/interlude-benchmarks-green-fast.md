# Interlude — Mesurer Heaven sans fabriquer de classement

> Ce chapitre décrit la méthode et l'état des outils de benchmark. Il ne revendique aucune supériorité de performance.

## Pourquoi mesurer par profils ?

Un binaire natif AOT, une application JVM avec JIT, un programme JavaScript optimisé à chaud et un processus BEAM ne partagent pas le même cycle de vie. Un classement unique mélangerait des coûts et des objectifs différents. Heaven doit donc être comparé par workload et par profil d'exécution.

## Ce qui est mesuré aujourd'hui

Le manifeste `bench/compare/manifest.json` de la branche principale contient trois workloads natifs :
- `sum_squares_3m` : calcul entier ;
- `memory_touch_1m` : parcours d'un buffer de 8 MiB ;
- `fib_recursive_30` : Fibonacci naïf non terminal, n=30.

Les implémentations actuellement inscrites sont Heaven/QBE, C, Rust et Zig. Le runner `bench/compare/run.py` compile chaque implémentation, vérifie la sortie exacte, effectue un warmup exclu puis des répétitions en processus frais. Il conserve le temps mural de build, la durée murale d'exécution, CPU et RSS du processus exécuté lorsque disponibles, ainsi que l'énergie package RAPL lorsqu'elle est lisible. Le CPU/RSS du processus de compilation, les builds cold/warm/incrémentaux et le temps jusqu'au premier diagnostic ne sont pas encore mesurés par ce runner ; voir #635.

Java/JVM et JavaScript/Node ont des fixtures et adaptateurs développés séparément dans la PR #632, mais cette PR est encore ouverte. Ils ne doivent pas être comptés comme couverture intégrée de la branche principale avant intégration et exécution des campagnes.

![Phases de mesure selon le profil d'exécution](images/benchmark-lifecycle.svg)

Cette illustration est un schéma de phases, pas une échelle temporelle. Les durées doivent être mesurées indépendamment pour chaque runtime.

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

Le rapport n'a pas de RSS ni d'énergie package disponibles pour ces échantillons. Le CPU provient de `getrusage(RUSAGE_CHILDREN)` dans la campagne historique #442 ; il comptabilise les enfants terminés collectés par le processus parent et ne constitue pas une garantie générale de mesure de tout arbre de processus. Les données brutes et les intervalles bootstrap à 95 % sont conservés dans l'artefact du run.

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

Le workload `fib_recursive_30` est désormais présent dans le manifeste de main. Il est déclaré algorithmiquement contrôlé avec une stratégie récursive non terminale commune ; cette déclaration reste un contrat à auditer, pas une preuve d'équivalence du code machine. L'issue [#678](https://github.com/aziz-abouchi/heaven/issues/678) suit les variantes appariées pour les autres familles.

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

## Profilage et optimisation

Le runner GREEN & FAST répond à « combien ? », mais pas toujours à « pourquoi ? ». Le nouvel outil Linux `profile_perf.py` permet d'examiner cycles, instructions, branches, défauts de cache, changements de contexte et défauts de page, lorsque les permissions et le processeur le permettent. Il conserve les lignes brutes de perf sans inventer de valeurs pour les événements indisponibles.

![Boucle de profiling et d'optimisation](images/profiling-optimization-loop.svg)

Le cycle recommandé est : mesurer, diagnostiquer, modifier une cause à la fois, vérifier par différentiel et fuzzing, puis accepter ou annuler selon les résultats. Un compteur n'est pas une preuve causale. Le profilage ne prouve pas non plus la préservation sémantique d'une transformation.

Commande indicative depuis la racine du dépôt :

    python3 bench/compare/profile_perf.py --runs 5 --warmups 1 --output perf-report.json -- ./zig-out/bin/heaven run workload.hvn

Le temps mural de cet outil inclut le wrapper perf. Son rapport est diagnostique et ne doit pas être comparé directement au runner de benchmark. La spécification [`_profiling_toolchain.md`](../../spec/_profiling_toolchain.md) décrit les scopes, les limites et l'interprétation des compteurs.

## Carte de lecture

Pour lancer le banc natif actuel, voir [bench/compare/README.md](../../../bench/compare/README.md). Pour les critères complets, lire [la charte Green & Fast](../../spec/_performance_charter.md) et [le contrat benchmark](../../spec/_bench.md). Le chantier d'extension de la matrice est suivi dans les issues #465, #627, #633 et #635.
