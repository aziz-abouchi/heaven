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
- La scorecard historique #442 couvre Heaven/QBE, C, C++, Rust, Zig et Go sur son périmètre propre. Ne pas fusionner ses chiffres avec un protocole différent.
- Les deux micro-workloads actuels ne permettent aucune conclusion de supériorité globale.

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

#465 matrice 15 langages ; #484 adaptateurs Java/JavaScript ; #480 profils natif/WASI/OCI/VM ; #495/#496/#497 équité et télémétrie ; #499 apprentissage concurrentiel ; #627 extension du registre ; #633 workloads appariés et profils JIT long-vivants ; #635 ressources de compilation et builds cold/warm/incrémentaux ; #636 archivage et scorecard.
