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

- `bench/compare/manifest.json` contient deux workloads : `sum_squares_3m` et `memory_touch_1m`.
- Les implémentations déclarées sont Heaven/QBE, C, Rust et Zig.
- `bench/compare/run.py` conserve le temps mural de build, effectue un warmup exclu et des répétitions en processus frais, puis collecte wall/CPU/RSS du processus exécuté et énergie package si disponibles. Le CPU/RSS compile et les campagnes cold/warm/incrémentales restent à implémenter (#635).
- Java/JVM et JavaScript/Node ont des fixtures/adaptateurs développés séparément dans la PR #632, encore ouverte. Ils ne sont pas intégrés au manifeste de main.
- La PR #442 a produit une campagne native distincte, exécutée avec succès (run CI [52463896835](https://github.com/aziz-abouchi/heaven/actions/runs/52463896835), commit de merge `c53f6d8502fceb792bada5571d81d606c84d39a9`) : trois workloads, six langages et 31 échantillons valides par implémentation. Elle n'est pas encore intégrée à main.
- Médianes observées sur cet artefact, en ms :

| Workload | Heaven/QBE | C | C++ | Rust | Zig | Go |
|---|---:|---:|---:|---:|---:|---:|
| `sum_squares_3m` | 2,574 | 1,732 | 2,346 | 0,838 | 0,316 | 2,791 |
| `memory_touch_1m` | 7,622 | 4,817 | 5,850 | 5,309 | 4,104 | 7,556 |
| `fib_recursive_30` | 5,890 | 1,879 | 2,500 | 2,993 | 2,862 | 6,467 |

- Dans cette campagne, Heaven est 8,16× plus lent que le meilleur résultat sur la somme des carrés, 1,86× sur le workload mémoire et 3,13× sur Fibonacci récursif. Ce sont des rapports de médianes de ces seules fixtures, pas des speedups généralisables.
- Hôte : AMD EPYC 7763, Linux 7.0.0-1020-azure, 4 CPU visibles. Les durées incluent lancement du processus, calcul, capture de sortie et terminaison. Le protocole utilise un warmup exclu, ordre contrebalancé, vérification exacte de stdout et intervalles bootstrap à 95 %.
- RSS et énergie package sont indisponibles dans cet artefact ; CPU est mesuré par delta `getrusage(RUSAGE_CHILDREN)`. Le temps de compilation n'a qu'un échantillon par implémentation et reste exploratoire.
- La scorecard #442 ne doit pas être fusionnée avec les chiffres du smoke courant sur main : manifestes, workloads et protocoles diffèrent. Les deux micro-workloads actuels ne permettent aucune conclusion de supériorité globale.

## Extension proposée dans la PR #671

La branche de consolidation ajoute une troisième fixture au manifeste courant :

| Workload | Stratégie Heaven | Stratégie C/Rust/Zig | Unité déclarée |
|---|---|---|---:|
| `fib_recursive_30` | récursion non terminale | récursion non terminale (`noinline`) | 2 692 537 appels source |

Sortie attendue : `832040`. Le nombre d'appels provient de
`C(0)=C(1)=1`, `C(n)=1+C(n-1)+C(n-2)`, soit
`C(n)=2F(n+1)-1`. Il compte le travail au niveau source et ne constitue
pas un compteur d'appels machine. Les deux workloads existants restent
stratégiquement non alignés (récursion Heaven contre boucles C/Rust/Zig).

La même PR remplace le polling procfs par `wait4` pour CPU et pic RSS du
processus enfant direct, renforce le schéma du manifeste et corrige les
fixtures Zig afin que leur résultat soit écrit sur stdout. Les tests de
sortie exacte restent stricts ; les diagnostics stderr ne valident pas un
résultat. La CI exécute le smoke natif et conserve ses artefacts, mais trois
répétitions de smoke ne constituent pas une campagne comparative statistique.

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


## Validation des profils déclarés

Le manifeste sépare désormais explicitement `idiomatic` et
`algorithmically_controlled`. Le second profil exige un
`algorithm_profile_id` et une stratégie identique déclarée par chaque
implémentation. Le premier interdit de revendiquer cet identifiant contrôlé.
Le runner valide ces invariants avant les compilations et conserve les deux
champs dans JSON/CSV.

Ce contrôle est structurel : il empêche les incohérences de métadonnées, mais
ne démontre pas que deux sources réalisent réellement le même algorithme.
