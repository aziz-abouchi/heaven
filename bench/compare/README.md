# GREEN & FAST — comparaison native inter-langages

Ce banc compare des **exécutables natifs compilés**. Heaven est mesuré via QBE natif. L'interpréteur Heaven, WASM/WASI, JVM, JavaScript et BEAM sont des profils séparés : leurs résultats ne doivent pas être mélangés.

## Baseline intégrée à `main`

Le manifeste `manifest.json` couvre actuellement trois workloads et quatre implémentations :

| Workload | Travail utile | Résultat exact |
|---|---|---:|
| `sum_squares_3m` | Somme des carrés de 1 à 3 000 000 | `9000004500000500000` |
| `memory_touch_1m` | Buffer 8 MiB, un million d'écritures puis lectures | `499999500000` |
| `fib_recursive_30` | Fibonacci naïf non terminal, n=30 | `832040` |

Langages : Heaven/QBE, C, Rust et Zig. La CI exécute actuellement un smoke de trois répétitions ; c'est un contrôle d'exécutabilité et de régression, pas une campagne statistique complète.

## Lancer la baseline

Depuis la racine du dépôt, après avoir construit Heaven :

```sh
zig build -Doptimize=ReleaseFast
python3 bench/compare/run.py --runs 31 --require-all
```

Le runner conserve JSON et CSV. `--language` permet d'isoler une implémentation ; `--manifest` sélectionne un autre manifeste ; `--timeout` borne les commandes. Une campagne publiée doit garder les fichiers bruts et les métadonnées, pas seulement la sortie console.

## Mesures et limites de la baseline

- Temps de build mesuré une fois par implémentation, séparément du runtime. Il est sensible au cache et reste exploratoire.
- Un warmup est exclu, puis chaque mesure relance un processus frais. Le temps mural inclut startup, exécution, capture stdout/stderr et terminaison.
- Le runner utilise `wait4` pour le CPU et le pic RSS du processus enfant direct lorsque disponible. Il ne garantit pas la mesure de l'arbre de processus complet.
- L'énergie RAPL est celle d'un domaine matériel package, pas une énergie attribuée au processus.
- Les métriques indisponibles restent `null`. RSS n'est pas le nombre d'octets alloués ; les allocations et copies ne sont pas déduites.
- Sortie exacte exigée avant acceptation d'un échantillon. Seul stdout constitue le résultat ; stderr reste diagnostique.

Pour une campagne plus robuste, la PR [#442](https://github.com/aziz-abouchi/heaven/pull/442) ajoute un scorecard v2 : six langages (Heaven/QBE, C, C++, Rust, Zig, Go), trois workloads, 31 échantillons, ordre contrebalancé, bootstrap CI95 et mesure CPU par `getrusage(RUSAGE_CHILDREN)`. Cette PR est encore séparée de `main`. Son sampler n'attribue pas de RSS par processus et ne publie pas d'énergie quand le compteur est indisponible. Voir les résultats mesurés dans [l'interlude du livre](../../docs/book/src-v2/interlude-benchmarks-green-fast.md) et la [matrice de référence](../../docs/spec/_benchmark_matrix.md).

## Deux profils, deux interprétations

- **Idiomatique** : chaque langage est écrit dans un style naturel et compétent.
  C'est utile pour comparer l'expérience pratique, mais les stratégies peuvent
  différer.
- **Algorithmiquement contrôlé** : les implémentations partagent un algorithme
  et une définition du travail utile. C'est plus informatif sur le coût de
  compilation/exécution à stratégie comparable.

Ne mélangez jamais ces deux profils dans le même classement. Une sortie égale
ne prouve pas que deux programmes réalisent le même travail interne. Un
identifiant de profil algorithmique est un contrat à auditer, pas une preuve
d'équivalence machine.

La PR [#671](https://github.com/aziz-abouchi/heaven/pull/671) propose le premier
workload récursif apparié `fib_recursive_30`. Il ne devient pas une partie de
la baseline de `main` avant fusion. Les workloads existants de somme et de
mémoire restent des comparaisons idiomatiques aux stratégies différentes.
Le chantier [#678](https://github.com/aziz-abouchi/heaven/issues/678) suit les
paires contrôlées et la séparation des rapports.

## Profilage CPU Linux

Le runner comparatif mesure wall/CPU/RSS du processus enfant direct, mais ne révèle pas à lui seul les causes d'un coût. Pour un diagnostic ciblé, l'outil facultatif `profile_perf.py` exécute une commande sous Linux `perf stat` et conserve les compteurs bruts : cycles, instructions, branches, cache misses, context switches et page faults lorsque disponibles.

    python3 bench/compare/profile_perf.py --runs 5 --warmups 1 --output perf-report.json -- ./zig-out/bin/heaven run workload.hvn

Le rapport inclut le coût du wrapper perf dans le temps mural et n'est pas une scorecard. Les événements indisponibles restent visibles dans les données brutes. Les permissions du noyau peuvent empêcher la collecte. Voir [`_profiling_toolchain.md`](../../spec/_profiling_toolchain.md) pour l'interprétation et le cycle mesure → diagnostic → transformation → vérification.

![Boucle de profiling et d'optimisation](images/profiling-optimization-loop.svg)


## Équité expérimentale

- Même travail utile, mêmes entrées et sorties vérifiées.
- Options de production compétentes et enregistrées pour chaque langage.
- Séparer variantes idiomatiques et variantes algorithmique-contrôlées.
- Contrebalancer l'ordre des implémentations et enregistrer les versions, flags, hashes et profil hôte.
- Distinguer cold startup, warmup, steady-state et durée end-to-end.
- Ne pas présenter un écart sur deux micro-workloads comme une supériorité générale.

## Prochaines extensions

Les chantiers [#633](https://github.com/aziz-abouchi/heaven/issues/633), [#635](https://github.com/aziz-abouchi/heaven/issues/635) et [#636](https://github.com/aziz-abouchi/heaven/issues/636) couvrent respectivement les workloads appariés/JIT long-vivant, les ressources et builds cold/warm/incrémentaux, puis l'archivage des campagnes. Pour le diagnostic Linux des cycles, instructions, branches et caches, voir `profile_perf.py` et la spécification [`_profiling_toolchain.md`](../../docs/spec/_profiling_toolchain.md). L'issue [#638](https://github.com/aziz-abouchi/heaven/issues/638) transforme les écarts mesurés en travail d'optimisation profilé du compilateur et du backend.

La matrice des langages cibles est spécifiée dans [`_benchmark_matrix.md`](../../docs/spec/_benchmark_matrix.md). Un langage inscrit dans cette matrice n'est pas nécessairement déjà implémenté dans le runner.


## Attribution et unités de travail

Le runner utilise `wait4` pour le CPU et le pic RSS du processus enfant direct lorsque disponible. Les unités sémantiques déclarées sont distinctes des instructions machine. Voir [`docs/spec/_benchmark_accounting.md`](../../docs/spec/_benchmark_accounting.md) et l'interlude [Mesurer le travail utile](../../docs/book/src-v2/interlude-benchmark-work-units.md).
