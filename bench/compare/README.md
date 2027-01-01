# GREEN & FAST : comparaison native inter-langages

Ce banc compare des exécutables natifs compilés. Heaven est mesuré via QBE natif. L'interpréteur Heaven, WASM/WASI, JVM, JavaScript et BEAM sont des profils séparés et ne doivent pas être mélangés.

## Baseline intégrée à main

Sur `main`, le manifeste contient **trois workloads**. `sum_squares_3m` et `memory_touch_1m` ont **huit implémentations** (Heaven/QBE, C, Rust, Zig, C++, Go, Java et JavaScript/Node.js) ; `fib_recursive_30` en a **six** (les mêmes sauf Java et JavaScript). Cette couverture décrit les fixtures présentes, pas la disponibilité de résultats statistiquement publiables pour chaque campagne.

| Workload | Travail utile déclaré | Résultat exact |
|---|---|---:|
| `sum_squares_3m` | 3 000 000 termes | `9000004500000500000` |
| `memory_touch_1m` | 1 000 000 écritures + 1 000 000 lectures | `499999500000` |
| `fib_recursive_30` | Fibonacci naïf récursif, n=30 | `832040` |

Les deux premiers workloads sont idiomatiques et utilisent des stratégies différentes selon le langage. Fibonacci est déclaré algorithmiquement contrôlé avec la stratégie récursive non terminale commune. Cette étiquette est un contrat à auditer, pas une preuve d'équivalence du code machine.

### Limite du profil mémoire Heaven/QBE

Le backend QBE natif utilise actuellement une région BSS statique de 16 MiB et un bump-pointer global au processus. `raw_alloc` avance ce pointeur ; `raw_free` est un no-op dans cette version du backend. Le workload `memory_touch_1m` demande bien une libération, mais cela ne restitue pas la région et ne teste donc pas un allocateur général avec réutilisation/libération effective. La région QBE est également documentée comme non thread-safe et sans reset par acteur/tâche. Les résultats mémoire sont descriptifs du profil bump actuel ; ils ne démontrent ni la qualité d'un allocateur général, ni une propriété de mémoire récupérée, ni une capacité concurrente sûre. Voir `docs/spec/_memory.md` pour le statut exact du modèle mémoire.

La CI exécute un smoke benchmark de trois répétitions. Il vérifie la disponibilité des toolchains, les sorties et l'exécution du runner. Trois répétitions ne constituent pas une campagne statistique suffisante pour publier un classement.

### Extension C++ et Go

Les fixtures C++ sont compilées avec `g++ -O3 -DNDEBUG -march=native -std=c++20`. Les fixtures Go utilisent `go build -trimpath` et enregistrent explicitement `go version`. La somme et Fibonacci utilisent respectivement la boucle et la récurrence non terminale ; le workload mémoire Go utilise une slice gérée par le runtime, contrairement aux allocations explicitement libérées en C/C++/Rust/Zig. Cette différence est assumée dans le profil `idiomatic`, pas présentée comme une comparaison d'allocateurs à stratégie identique.

## Lancer une campagne

Depuis la racine du dépôt, après avoir construit Heaven :

```sh
zig build -Doptimize=ReleaseFast
python3 bench/compare/run.py --runs 101 --warmups 3 --seed 20261229 --require-all --require-clean-tree --output bench/compare/results-local.json
```

Le runner conserve des rapports JSON et CSV ainsi que les échantillons. `--language` permet d'isoler une implémentation, `--manifest` de sélectionner un manifeste et `--timeout` de borner les commandes. Une campagne publiable doit conserver les données brutes, les versions, les flags, les hashes et le profil de l'hôte.

`--require-clean-tree` refuse de démarrer si l'état Git est sale ou impossible à déterminer ; c'est le mode recommandé pour une campagne de référence. Le fichier `results-local.json` est un exemple de destination locale : ne pas le committer comme baseline sans revue de provenance et des résultats. Les 3 répétitions de CI restent un smoke test, distinct d'une campagne complète à 101 répétitions. La campagne mesure les performances du binaire existant ; elle ne constitue pas à elle seule une attribution causale ni une preuve de gain. Pour chaque hotspot, compléter par `profile_perf.py`, puis comparer avant/après sur le même SHA de fixtures et le même hôte.

## Profil expérimental MIR constant-folding

La passe certifiée block-local est opt-in et désactivée par défaut. Après avoir
construit le compilateur contenant le changement, comparer les profils sur le
même hôte et le même manifeste :

```sh
python3 bench/compare/run.py --language Heaven --runs 101 --warmups 3 --seed 20270102 --output /tmp/heaven-mir-fold-off.json
python3 bench/compare/run.py --language Heaven --mir-const-fold --runs 101 --warmups 3 --seed 20270102 --output /tmp/heaven-mir-fold-on.json
```

Le runner construit un environnement dédié à la compilation Heaven : le profil
ON injecte `HEAVEN_MIR_CONST_FOLD=1`, tandis que le profil OFF retire explicitement
cette variable même si le shell appelant l'avait définie. Le binaire mesuré ne
reçoit pas ce flag et les autres langages ne reçoivent jamais cette variable. Le rapport enregistre
le profil choisi dans la méthode et sur chaque ligne Heaven. Ces deux campagnes
sont une comparaison exploratoire séquentielle, pas un A/B apparié strict :
répéter dans les deux ordres ou employer un hôte isolé avant toute conclusion.
Le flag ne doit être utilisé qu'avec un compilateur contenant la passe
expérimentale. Ce protocole ne constitue pas un résultat de performance et
n'active pas l'optimisation par défaut.

## Mesures réellement collectées

| Mesure | Source | Portée | Limite |
|---|---|---|---|
| Temps mural d'exécution | Horloge monotone | Lancement, exécution, capture et terminaison | Inclut le coût de lancement |
| CPU | POSIX `wait4` | Processus enfant direct | Les descendants ne sont pas automatiquement inclus |
| Pic RSS | POSIX `wait4` | Processus enfant direct | Ce n'est ni les allocations cumulées ni les octets copiés |
| Énergie | RAPL package, si disponible | Domaine matériel | Pas d'attribution au processus |
| Temps de compilation | Horloge du runner | Commande de build | Un seul échantillon par implémentation dans le protocole actuel, donc exploratoire |

Les métriques indisponibles restent `null`. RAPL package ne doit jamais être présenté comme énergie du processus. Le delta n'est calculé que si le domaine et la plage de compteur avant/après sont identiques et valides ; sinon la mesure reste `null`. Le runner utilise `wait4` pour collecter CPU et pic RSS du processus enfant direct. Sous Linux, il attend la fin du processus via un pidfd pollable, sans réveil parent périodique ; les autres systèmes gardent un fallback `wait4` avec polling borné. Cela réduit le bruit d'ordonnancement ajouté par le parent sur les exécutions courtes, sans modifier la portée des compteurs du processus enfant. Il ne prétend pas mesurer CPU/RSS du compilateur séparément de ses éventuels sous-processus.

### Compteurs allocateur Heaven (diagnostic opt-in)

Le CLI natif expose un premier compteur process-level, désactivé par défaut :

```sh
HEAVEN_ALLOC_STATS=1 ./zig-out/bin/heaven compile-qbe workload.hvn -o /tmp/workload
```

La ligne `HEAVEN_ALLOC_STATS` est écrite sur stderr à la fin du processus. Elle rapporte les appels `alloc` réussis, les octets demandés cumulés par ces appels, les octets demandés encore vivants et leur maximum, ainsi que les échecs de `alloc`. Les `resize`/`remap` réussis ajustent le live/peak mais ne sont pas ajoutés au cumul `allocated_bytes`. Les compteurs couvrent l'allocateur principal du processus CLI, pas les processus enfants, les réservations internes du système, le RSS ni les copies sémantiques. `copied_bytes` reste indisponible.

Ce mode est destiné au diagnostic et à l'attribution, pas aux campagnes de temps/énergie : les atomiques et la sortie de diagnostic ajoutent un coût. Les mesures de performance standard restent en mode instrumentation désactivée.

Le runner collecte ces compteurs avec `--allocation-diagnostics` en rejouant **la commande du compilateur Heaven `compile-qbe`** dans un processus distinct, après les échantillons chronométrés, avec `HEAVEN_ALLOC_STATS=1`. Cela mesure les allocations du processus CLI pendant la compilation, pas celles du binaire QBE produit. Le binaire QBE natif est autonome et ne contient pas le `CountingAllocator` installé dans `src/main.zig` ; ses allocations d'exécution restent donc non instrumentées. Le processus de diagnostic est explicitement hors des échantillons wall/CPU/RSS/énergie et son temps n'est jamais utilisé dans les statistiques. Exemple de diagnostic ciblé :

```sh
python3 bench/compare/run.py --language Heaven --runs 3 --warmups 0 --allocation-diagnostics --output bench/compare/heaven-alloc-diagnostic.json
```

Le JSON conserve l'objet `allocation_diagnostics` avec `phase=compile`, la cible `heaven_cli_compile_qbe`, son périmètre et le fait que la mesure est hors chronométrage. Une collecte absente ou mal formée fait échouer le mode diagnostic au lieu de produire une fausse mesure. Les colonnes `allocation_count`, `allocated_bytes`, `allocation_live_bytes`, `allocation_peak_live_bytes` et `allocation_failures` sont remplies uniquement si une ligne complète, unique et valide a été reçue et si la sortie du programme reste correcte. Une ligne absente, dupliquée, tronquée ou mal formée reste indisponible avec une raison explicite ; elle n'est jamais convertie en zéro. `allocated_bytes` est le cumul des octets demandés par les appels `alloc` réussis ; les `resize`/`remap` ajustent live/peak sans contribuer à ce cumul. Le périmètre est l'allocateur principal du processus CLI du compilateur, pas les processus descendants QBE/cc, le binaire natif, ni les copies sémantiques. Les allocations du programme QBE restent indisponibles jusqu'à instrumentation de son véritable chemin d'allocation. `copied_bytes` reste indisponible.

L'option est opt-in afin que les campagnes de référence conservent leur chemin non instrumenté. Les compteurs de diagnostic ne doivent pas être comparés aux compteurs d'autres langages comme s'ils décrivaient leurs allocateurs avec la même portée.


### Comparaisons appariées par round

Pour les workloads déclarés `algorithmically_controlled`, le JSON expose
`paired_comparisons`. Chaque paire d'implémentations associe les mesures de
processus frais portant le même index de round, uniquement si les deux sorties
ont été validées et si les deux durées sont finies et strictement positives.
Un index dupliqué dans une implémentation est considéré ambigu et exclu
entièrement ; une durée booléenne n'est pas acceptée comme mesure numérique.
Le rapport conserve les indices et les ratios/deltas bruts, la médiane et un
bootstrap percentile à 95 % uniquement à partir de 101 paires valides.
En dessous, les médianes et échantillons bruts restent disponibles, mais les
intervalles sont `null` et `ci_eligibility` indique `insufficient_pairs`
ou `no_valid_pairs`. Le smoke CI à trois répétitions ne peut donc pas publier
un intervalle apparié trompeur.

Le ratio est `left_wall_seconds / right_wall_seconds` : une valeur supérieure
à 1 indique que l'implémentation droite a un temps mural inférieur. Le delta
est `left_wall_seconds - right_wall_seconds` : une valeur positive indique
également que la droite est plus rapide. Avec moins de 101 paires valides, aucun
intervalle bootstrap n'est publié. Les paires ne sont pas construites pour les
profils idiomatiques, dont les stratégies peuvent différer.

Cette analyse par blocs appariés ne remplace pas un protocole d'optimisation
A/B dédié sur le même binaire/source contrôlé, avec alternance AB/BA, mesure
des phases séparées et vérification de l'overhead. Elle ne justifie aucun
classement causal entre algorithmes différents.

## Extension de couverture : langages fonctionnels et acteurs

La couverture actuelle du manifeste natif ne comprend pas encore Pony, Carp,
Haskell, Idris ou Erlang. Leur ajout est requis pour une comparaison plus
représentative de Heaven, mais ils ne doivent pas être présentés comme une seule
catégorie homogène.

### Matrice de couverture à intégrer

| Langage | Profil à mesurer | Toolchain à enregistrer | Statut |
|---|---|---|---|
| Pony | Natif, acteurs, allocation/GC et messages | ponyc + runtime Pony | À intégrer |
| Carp | Natif, langage fonctionnel à gestion mémoire explicite/contrôlée | carp + LLVM/toolchain réellement utilisée | À intégrer |
| Haskell | Natif, strictness/optimisation, GC et runtime RTS | GHC + version RTS | À intégrer |
| Idris 2 | Natif via backend disponible et séparément interpréteur si pertinent | Idris 2 + backend/version | À intégrer |
| Lys (lys-lang) | WebAssembly (WASM) ; coût du compilateur TypeScript/Node et du runtime WASM séparés | Révision du dépôt lys-lang, compilateur et backend exacts | À intégrer après audit |
| Prolog | VM logique, un moteur de référence initial (SWI-Prolog), puis autres moteurs séparément | SWI-Prolog + version ; moteurs distincts, flags et JIT/indexing | À intégrer |
| Erlang/OTP | BEAM, processus légers, messages, GC par processus | Erlang/OTP + BEAM | À intégrer |

Lys et Prolog exigent des profils dédiés : le dépôt lys-lang décrit Lys comme
un langage qui compile vers WebAssembly ; mesurer séparément compilation,
validation/exécution WASM et runtime hôte, sans le classer comme natif LLVM.
Carp émet du C puis appelle un compilateur C externe : enregistrer le C généré,
le compilateur (par défaut Clang sur Linux/macOS selon la documentation Carp)
et ses flags, sans attribuer au seul Carp les performances du backend. Ne pas
traiter « Prolog » comme un compilateur unique. SWI-Prolog constitue un premier
moteur explicitement nommé, et tout autre moteur (par exemple GNU Prolog) doit
être une implémentation distincte avec ses propres options et capacités.
Les benchmarks logiques doivent inclure unification, backtracking, indexing,
tail recursion, contraintes/CLP si disponibles et un résultat exact validé.

Les versions exactes, options de compilation, backend et runtime doivent être
capturés dans les artefacts. Ne pas supposer qu'un paquet système est stable ou
équivalent entre runners. Pour Carp et Idris, vérifier d'abord la disponibilité
reproductible d'une toolchain épinglée et le backend effectif avant d'activer
`--require-all`.

### Profils de comparaison obligatoires

1. **Algorithme contrôlé** : même algorithme, entrées, sorties exactes et
   sémantique observable. Fibonacci récursif peut être conservé comme fixture
   de contrôle, avec validation de la récursion réellement générée et sans
   transformer silencieusement le benchmark en boucle ou mémoïsation.
2. **Idiomatic runtime** : structures de données et gestion mémoire idiomatiques.
   Ces résultats décrivent le coût d'une solution idiomatique complète, pas
   une hiérarchie intrinsèque des langages.
3. **Acteurs et messages** : workloads distincts pour création de processus,
   envoi/réception, fan-out, supervision si disponible, backpressure et arrêt.
   Comparer River aux modèles Pony et Erlang/OTP sur les mêmes contrats de
   travail, en séparant latence, débit, mémoire et coût de démarrage.
4. **Compilation** : compiler cold/warm/incrémental et taille des artefacts
   constituent une campagne distincte des temps d'exécution.

### Workloads spécifiques à ajouter

| Famille | Workload proposé | Mesures et contrôles |
|---|---|---|
| Fonctionnel | map/filter/fold sur séquence déterministe | même cardinalité, checksum exact, allocations et copies si instrumentables |
| Fonctionnel | parcours d'arbre équilibré et dégénéré | mêmes nœuds visités, profondeur, stack et temps |
| Fonctionnel | fermeture/capture et appels de fonctions d'ordre supérieur | mêmes appels et résultats, coût d'allocation/capture |
| Mémoire | construction et parcours d'une collection | structure idiomatique identifiée, live/peak, GC ou ownership documentés |
| Logique | unification de termes plats et composés | mêmes substitutions, occurs-check documenté, nombre de résolutions |
| Logique | backtracking sur N-Queens ou graphe de contraintes | même nombre de solutions et ordre/stratégie de recherche déclaré |
| Logique | requêtes sur base de faits avec sélectivité variable | mêmes réponses, indexation/JITI et temps de construction séparés |
| Acteurs | ping-pong, fan-out et fan-in | même nombre de messages acquittés, latence p50/p95/p99, débit |
| Acteurs | saturation + backpressure + arrêt/annulation | bornes mémoire, messages rejetés/perdus, temps de drainage |

Pour Prolog, chaque résultat doit identifier le moteur (initialement SWI-Prolog),
sa version, les flags, le JIT indexing, le nombre de clauses et le mode de
compilation. Pour Lys, le workload WASM doit comparer le même module et le même
runtime hôte (Node ou navigateur/headless), et publier compilation séparément
de l'exécution. Pour Carp, archiver le C généré et enregistrer le compilateur C
exact ; un test A/B de Carp ne peut attribuer au langage une variation due à
Clang ou GCC. Pour Haskell, enregistrer les flags GHC et RTS ; comparer les
modes GC/RTS dans des sous-profils distincts.

### Règles d'intégration et de publication

- Ajouter des fixtures séparées par workload ; ne pas réutiliser une fixture
  seulement parce que son nom ou sa sortie est identique.
- Vérifier les résultats exacts, les débordements, la récursion, les allocations
  et la terminaison avant toute mesure.
- Enregistrer les versions de compilateur, runtime, backend, flags, hashes des
  sources et environnement.
- Garder les profils natifs, BEAM, interprétés et JVM/WASM séparés dans les
  rapports ; ne jamais masquer le coût du runtime ou du GC.
- Une toolchain absente doit faire échouer explicitement la campagne complète
  `--require-all`, et non être omise silencieusement.
- Le smoke CI vérifie seulement l'intégration. Une campagne publiable exige au
  moins 101 processus frais par implémentation, données brutes et intervalles
  bootstrap, sur un runner identifié.
- N'ajouter les toolchains au runner statistique qu'après un test de
  reproductibilité, un budget de durée maîtrisé et une revue de sécurité des
  actions d'installation.

L'ajout de ces langages est une extension de couverture, pas une preuve de
performance. La campagne de référence doit être relancée après les optimisations
validées et sur un commit propre ; conserver l'ancienne campagne comme baseline
historique et publier la comparaison avant/après sans écraser ses artefacts.

## Lire les chiffres sans les surinterpréter

- **Compilation** : durée de la commande de build, séparée de l'exécution. Le protocole actuel ne suffit pas à comparer proprement les builds cold, warm et incrémentaux.
- **Startup** : le temps mural d'un processus frais inclut son lancement et son initialisation.
- **Warmup** : un warmup est exclu avant les répétitions d'exécution.
- **Steady-state** : il n'est pas mesuré par les processus frais actuels ; il exige un protocole long-vivant distinct.
- **Ressources** : CPU/RSS du processus enfant direct lorsque disponibles ; énergie package avec portée matérielle explicite.
- **Débit utile** : le débit d'unités sémantiques déclarées est distinct du débit d'invocations. Le compte déclaré doit être audité.

Une médiane n'est pas une explication causale. Si Heaven est plus lent sur une fixture, il faut d'abord examiner le profil CPU, les appels, les branches, le lowering QBE, les copies, les allocations et la localité mémoire. Ne pas optimiser à l'aveugle.

## Profils de comparaison

- **Idiomatique** : chaque langage utilise une solution naturelle et compétente. Les stratégies peuvent différer.
- **Algorithmiquement contrôlé** : les implémentations partagent un algorithme, les entrées, la sortie et une définition du travail utile.

Ne mélangez jamais ces profils dans un même classement. Une sortie égale ne prouve pas que deux programmes réalisent le même travail interne. Un identifiant de profil algorithmique est une déclaration revue, pas une preuve formelle.

## Extensions et chantiers

Les workloads de service doivent être mesurés en régimes idle, nominal, burst, saturation et long-run, avec p50/p95/p99, erreurs/timeouts, coût CPU par requête et énergie package brute. Les ratios énergétiques par requête sont seulement amortis au niveau package. Voir la section « Profils de charge opérationnels et consommation » dans la matrice. Les call graphs échantillonnés et le mapping symboles → Heaven/MIR/QBE sont suivis dans [#731](https://github.com/aziz-abouchi/heaven/issues/731).

- [#635](https://github.com/aziz-abouchi/heaven/issues/635) : compiler cold/warm/incrémental, premier diagnostic, CPU/RSS du compilateur et séparation des phases.
- [#719](https://github.com/aziz-abouchi/heaven/issues/719) : acteurs, mailboxes, streams, backpressure et latences.
- [#638](https://github.com/aziz-abouchi/heaven/issues/638) : optimisation du compilateur et du runtime pilotée par des profils mesurés.
- [#465](https://github.com/aziz-abouchi/heaven/issues/465) : matrice des 15 langages et profils d'exécution distincts.
- [#632](https://github.com/aziz-abouchi/heaven/pull/632) : adaptateurs Java/JVM et JavaScript/Node, encore séparés de la baseline main tant que la PR n'est pas intégrée.

## Règles de publication

1. Vérifier les résultats avant de chronométrer.
2. Épingler les versions, commits, flags, dépendances, cibles et hashes.
3. Contrebalancer l'ordre des mesures par blocs, conserver chaque ordre de round et les échantillons bruts.
4. Séparer build, load, startup, warmup, steady-state et teardown.
5. Mesurer CPU, RSS, allocations, énergie, réseau et température uniquement avec une méthode documentée.
6. Publier les toolchains indisponibles et les métriques absentes, sans les remplacer par zéro.
7. Ne jamais annoncer un speedup sans comparer le même travail utile avec des configurations compétentes.
8. Ne pas transformer des profils hétérogènes en score universel.

Pour le contrat d'attribution, voir [`_benchmark_accounting.md`](../../docs/spec/_benchmark_accounting.md). Pour la matrice cible et les statuts de couverture, voir [`_benchmark_matrix.md`](../../docs/spec/_benchmark_matrix.md).


## Profilage CPU Linux

Le runner comparatif mesure wall/CPU/RSS du processus enfant direct, mais ne révèle pas à lui seul les causes d'un coût. Pour un diagnostic ciblé, l'outil facultatif `profile_perf.py` exécute une commande sous Linux `perf stat` et conserve les compteurs bruts : cycles, instructions, branches, cache misses, context switches et page faults lorsque disponibles.

    python3 bench/compare/profile_perf.py --runs 5 --warmups 1 --output perf-report.json -- ./zig-out/bin/heaven run workload.hvn

Le rapport inclut le coût du wrapper perf dans le temps mural et n'est pas une scorecard. Les événements indisponibles restent visibles dans les données brutes. Les permissions du noyau peuvent empêcher la collecte. Voir [`_profiling_toolchain.md`](../../spec/_profiling_toolchain.md) pour l'interprétation et le cycle mesure → diagnostic → transformation → vérification.

![Boucle de profiling et d'optimisation](images/profiling-optimization-loop.svg)

### Ordonnancement contrebalancé

Le runner utilise un ordre cyclique équilibré par rounds : une permutation de base est fixée par la seed, chaque round la fait tourner d'une position, puis le sens est inversé au cycle suivant. Sur chaque cycle complet de N implémentations, chacune occupe chaque position une fois. Les ordres effectifs sont enregistrés dans `sample_round_orders`. Cela réduit la confusion entre identité du langage et dérive temporelle, mais ne supprime ni l'autocorrélation ni les effets de carry-over ; les séries temporelles restent à examiner.


### Provenance des versions

Le runner ne conserve une chaîne `compiler_version` que si `--version` retourne réellement une version avec un code de sortie nul. Les réponses d'erreur ou d'aide comme `Unknown option: --version` sont désormais représentées par `null`, pas par une fausse version. Le commit source, le hash de fixture, les commandes et les flags restent les éléments de provenance obligatoires. Pour Heaven, une commande de version native stable devra être ajoutée au CLI ; jusque-là, l'absence de version est explicite.


### Campagnes GitHub Actions

La campagne déclenchée par une PR reste à 101 observations pour fournir un retour raisonnable en CI. Le workflow manuel propose 101, 201 et 501 observations, avec 501 comme choix par défaut. Utiliser 501 pour les microbenchmarks courts et stables ; cela ne suffit pas à lui seul pour publier un p99 fiable ni à compenser une VM partagée ou une dérive temporelle. Les résultats manuels doivent être archivés comme campagne distincte, avec son propre run ID et ses métadonnées.

La première campagne appariée de 101 rounds (#126, seed 126) est documentée dans [`green-fast-2026-12-31-campaign-126-paired.md`](../../docs/benchmarks/green-fast-2026-12-31-campaign-126-paired.md). Elle fournit des IC appariés pour Fibonacci ; les workloads idiomatiques restent descriptifs et l'énergie/allocation/copies restent indisponibles.


## Revue mainline du 2026-12-30

Les résultats smoke du commit `1c71cbabf8dbfb48036f7d341674a9f8cf6a3d97` sont détaillés dans [la revue GREEN & FAST du 30 décembre](../../docs/benchmarks/green-fast-2026-12-30.md). Le rapport source indique `environment.dirty=true` et ne doit pas servir de baseline propre. La CI du run 5282 a conclu success, sans lever cette réserve de provenance. Les décisions TCO, SCC et profilage sont suivies dans [`_optimization_decisions_2026-12-30.md`](../../docs/spec/_optimization_decisions_2026-12-30.md).


## Heaven multi-backend benchmark matrix

A language comparison that measures only Heaven/QBE is incomplete. Heaven backends are
separate execution targets with different startup, runtime, ABI, memory and compilation
costs. Never combine their samples into one "Heaven" row.

| Heaven execution path / host profile | Required measurement | État vérifié |
|---|---|---|
| Native QBE (`compile-qbe`) | compile time, startup, wall/CPU, RSS, output, binary size | Émetteur MIR→QBE réel ; campagne native existante |
| WASM Core/WAT (`compile-wasm`) | compile time, WAT/WASM size, validation, instantiation, execution, linear-memory peak | Émetteur MIR→WAT présent ; sous-ensemble partiel ; runner statistique dédié requis |
| Interpréteur AST (`heaven run`) | parse/load, startup, execution, allocations, RSS | Chemin opérationnel ; à mesurer séparément |
| Interpréteur MIR (`run-mir`) | lowering, interpreter startup, execution, allocations, RSS | Chemin opérationnel ; à mesurer séparément et différentiellement |
| HVM/HBC bytecode VM | bytecode generation/size, load+verify, cold start, warm execution, fuel, CPU/RSS/allocations | Cible prévue dans `_heaven_vm_architecture.md` ; HBC/HVM R0 non implémentés, ne pas bench-er ni compter comme disponible |
| JavaScript expression codegen (`expr_js`) | generation time, JS size, exactness and execution in named engine | Générateur Expr présent ; pas de backend MIR→JS complet établi |
| Browser WASM / JS host | download, compile/instantiate, cold/warm, linear-memory/heap, browser version | Profil d'hôte à valider avec parité end-to-end ; ne pas le compter comme backend indépendant |


### Audit du dépôt (main, 2027-01-01)

L'état des backends a été vérifié dans `docs/BACKENDS.md`,
`src/backend/mir_qbe.zig`, `src/backend/mir_wat.zig`,
`src/commands/wasm_cmd.zig` et `docs/spec/_javascript_backend_plan.md`.

- QBE natif : chemin MIR→QBE réel, utilisé par le benchmark natif actuel.
- WASM : `mir_wat.zig` et `compile-wasm` émettent WAT ; la couverture MIR est
  partielle. WASI Preview 1, freestanding, WASI Component Model et navigateur
  sont des profils d'hôte/ABI distincts, pas une preuve d'égalité de couverture.
- Interpréteurs : `heaven run` utilise encore l'interpréteur AST ; `run-mir`
  exécute la MIR. Ces chemins ne doivent pas être fusionnés dans une seule ligne.
- JavaScript : `expr_js.zig` génère depuis Expr ; il n'existe pas encore de
  backend MIR→JS complet. Node, Bun et navigateur seront des moteurs/profils
  distincts après réalisation et validation de ce backend.
- LLVM, JVMIR et BEAMIR : prospectifs/architecturaux, pas des émetteurs
  opérationnels revendiqués dans l'état vérifié.
- HVM/HBC : une spécification de VM Heaven à registres SSA existe (`docs/spec/_heaven_vm_architecture.md`), mais le bytecode portable, son vérificateur et son interpréteur R0 ne sont pas livrés. Le MIR interpreter existant n'est pas cette VM. Le prérequis est le MIR typé et validé ; le JIT reste un palier ultérieur facultatif.

La matrice doit afficher « non implémenté », « implémenté non benché »,
« smoke validé » et « statistiquement mesuré » comme états distincts. Un nom
présent dans l'architecture ou un fichier de génération ne suffit pas à
qualifier un backend de production.

### Required parity rules

- Every target must execute the same semantic workload and validate the same exact result.
- Keep native QBE, WASI, JavaScript, interpreter and browser measurements in separate
  result groups. A backend unavailable for a workload is reported as unavailable, never
  silently omitted from a required matrix.
- Record compiler commit, backend revision, target triple, optimization flags, runtime
  and engine versions, host/browser, module/binary/source size and fixture hashes.
- Separate compilation, loading, startup, warmup, steady-state, execution and teardown.
  Do not compare a cold interpreter process with a warmed native loop as if equivalent.
- For WASI, record the runtime (for example Wasmtime or Wasmer) and version. Do not treat
  WASI as a single runtime. Record fuel only when the runtime exposes a documented,
  calibrated counter; fuel is not CPU time or energy.
- For JavaScript, identify whether execution is Node/V8, Bun/JSC or a browser engine.
  Generated JS syntax checking is not a performance measurement.
- For browser targets, pin browser build and automation version, isolate background load,
  and report both cold and warm runs. Browser measurements are a distinct campaign from
  native Linux measurements.
- Measure allocations/copies only when the backend exposes reliable counters. Otherwise
  publish null and state the instrumentation gap; do not infer allocations from RSS.
- Keep a shared workload core where semantics permit, plus backend-specific adapters.
  Audit integer overflow, recursion, tail-call behavior, host calls, memory bounds and
  observable side effects before labeling a workload algorithmically controlled.

### Rollout gates

1. Audit which backends are implemented and maintained at the selected Heaven commit;
   a planned or experimental backend must not be listed as available.
2. Add one smoke fixture per supported backend and exact-output validation.
3. Add resource/time limits and malformed-input tests to WASM/JS host adapters.
4. Add statistical runner profiles with at least 101 fresh-process samples; use longer
   steady-state runs for JIT runtimes and browser engines.
5. Only after backend correctness, security checks and optimization A/B validation,
   run the 501-sample reference campaign. Preserve raw artifacts and compare against the
   previous baseline without overwriting it.

The next reference report must publish a backend-by-backend table, not a single Heaven
aggregate. At minimum it must show availability, correctness, wall time, CPU, peak RSS,
artifact size, compilation time, runtime/engine, and missing metrics for each target.
