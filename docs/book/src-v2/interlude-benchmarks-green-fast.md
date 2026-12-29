# Interlude — Mesurer Heaven sans fabriquer de classement

> Ce chapitre décrit la méthode et l'état des outils de benchmark. Il ne revendique aucune supériorité de performance.

## Pourquoi mesurer par profils ?

Un binaire natif AOT, une application JVM avec JIT, un programme JavaScript optimisé à chaud et un processus BEAM ne partagent pas le même cycle de vie. Un classement unique mélangerait des coûts et des objectifs différents. Heaven doit donc être comparé par workload et par profil d'exécution.

## Ce qui est mesuré aujourd'hui

Le manifeste `bench/compare/manifest.json` de la branche principale contient deux workloads natifs :
- `sum_squares_3m` : calcul entier ;
- `memory_touch_1m` : parcours d'un buffer de 8 MiB.

Les implémentations actuellement inscrites sont Heaven/QBE, C, Rust et Zig. Le runner `bench/compare/run.py` compile chaque implémentation, vérifie la sortie exacte, effectue un warmup exclu puis des répétitions en processus frais. Il conserve le temps mural de build, la durée murale d'exécution, CPU et RSS du processus exécuté lorsque disponibles, ainsi que l'énergie package RAPL lorsqu'elle est lisible. Le CPU/RSS du processus de compilation, les builds cold/warm/incrémentaux et le temps jusqu'au premier diagnostic ne sont pas encore mesurés par ce runner ; voir #635.

Java/JVM et JavaScript/Node ont des fixtures et adaptateurs développés séparément dans la PR #632, mais cette PR est encore ouverte. Ils ne doivent pas être comptés comme couverture intégrée de la branche principale avant intégration et exécution des campagnes.

![Phases de mesure selon le profil d'exécution](images/benchmark-lifecycle.svg)

Cette illustration est un schéma de phases, pas une échelle temporelle. Les durées doivent être mesurées indépendamment pour chaque runtime.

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

## Carte de lecture

Pour lancer le banc natif actuel, voir [bench/compare/README.md](../../../bench/compare/README.md). Pour les critères complets, lire [la charte Green & Fast](../../spec/_performance_charter.md) et [le contrat benchmark](../../spec/_bench.md). Le chantier d'extension de la matrice est suivi dans les issues #465, #627, #633 et #635.
