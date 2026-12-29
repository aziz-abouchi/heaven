# Charte de performance — Green & Fast

**Date :** 2026-12-26  
**Statut :** contrat de mesure et objectifs d'ingénierie. Aucune supériorité globale n'est revendiquée à ce stade.

## 1. Ambition

Heaven vise à surpasser ses concurrents sur des familles de charges de travail explicites : C, C++, Rust, Zig, Go, Haskell, Idris, Erlang, Pony, Carp, lys-lang, Goose, Rattle, Java et JavaScript. Cette ambition se mesure par profils et workloads, jamais par un classement universel. Les temps de compilation, chargement, démarrage, warmup et steady-state sont séparés. Les langages expérimentaux ne sont inclus qu'après identification de leur dépôt, version et commande reproductible.

Cette ambition n'est pas une garantie universelle. Les comparaisons doivent identifier les versions des compilateurs, options, bibliothèques, commits Heaven, cibles et workloads. Un nom de langage seul ne constitue pas une baseline reproductible.

La correction, la sûreté mémoire, la fidélité sémantique et les garanties de preuve priment sur un gain de vitesse non justifié.

## 2. Définition opérationnelle de « zéro coût »

Une abstraction est zéro coût relativement à une implémentation directe de référence lorsque sa présence n'ajoute pas de coût observable dans le périmètre mesuré : allocation, copie, boxing, indirection, branche, dispatch dynamique, synchronisation ou travail de runtime.

Ce n'est pas une promesse que l'opération sous-jacente est gratuite. Le coût nécessaire à la sémantique reste compté. Une optimisation n'est pas zéro coût parce qu'elle est générique, inline, typée ou prouvée logiquement : le code généré et les mesures doivent le confirmer.

Pour chaque abstraction, conserver :
- une version directe de référence ;
- une version abstraite équivalente ;
- une comparaison des sorties et effets ;
- une inspection du code machine ou du WASM ;
- les allocations, copies, branches et indirections observées ;
- le coût de compilation et la taille de code induits.

## 3. Axes de performance séparés

Ne jamais réduire la performance à un score unique. Mesurer séparément :

1. **Compilation** : clean build, build incrémental, temps à froid/chaud, latence premier diagnostic, débit de modules, pic RSS et taille du cache.
2. **Exécution (FAST)** : durée murale, latence, débit ; démarrage est isolé comme coût distinct. **GREEN** : CPU, cycles/instructions si disponibles, allocations, octets copiés, RSS, énergie et taille binaire.
3. **Runtime concurrent** : coût par tâche/message, latence de réveil, temps de scheduling, équité, contention, coût de capture/reprise et débit sous charge.
4. **Distribution** : coût de sérialisation, copies, latence, débit, allocations, retransmissions, ACK et déduplication, avec pertes et partitions contrôlées.
5. **Écologie** : énergie mesurée sur matériel instrumenté, durée d'activité, mémoire retenue et travail évité. À défaut d'instrumentation, afficher « non mesuré », jamais une estimation déguisée en mesure.
6. **Développement** : temps de build, tests ciblés, diagnostic, démarrage de l'IDE et consommation de Hab. Cet axe ne remplace pas la performance des programmes compilés.

## 4. Corpus de référence

Le corpus doit être versionné, déterministe et couvrir au minimum :

- calcul scalaire et boucles numériques ;
- récursion, TCO et appels de fonctions ;
- tableaux, slices, tuples, records et accès mémoire ;
- allocations, durée de vie, transferts d'ownership et destruction ;
- génériques et abstractions statiquement spécialisables ;
- dispatch de motifs, clauses et pattern matching ;
- CAS, normalisation, e-graphs et réécriture ;
- parsing, élaboration, type checking et compilation de projets ;
- effets, continuations, capture/reprise et scheduler ;
- acteurs, mailboxes, supervision et messages ;
- protocoles et workloads réseau locaux puis multi-nœuds ;
- workloads WASM, démarrage et taille du module.

Chaque programme doit avoir une spécification de résultat, une version de référence simple et des tests de correction. Les benchmarks micro et macro sont publiés séparément. Éviter les suites de benchmarks qui favorisent une seule architecture.

## 5. Comparateurs

- **C, C++, Rust, Zig, Go** : profils natifs/AOT ou natifs avec runtime ; versions, flags, allocateurs et bibliothèques doivent être consignés.
- **Haskell, Idris, Erlang, Pony, Carp** : profils distincts selon leur runtime et backend ; documenter GC, VM, actors, compilation et maturité.
- **Java** : JDK/JVM, tiered JIT, warmup, GC et steady-state séparés ; AOT est un profil distinct.
- **JavaScript** : moteur et hôte runtime identifiés, cold startup, baseline, optimisation JIT et déoptimisations séparés.
- **lys-lang, Goose et Rattle** : références expérimentales ; aucun résultat avant qualification du projet exact et d'une commande reproductible.
- Les comparaisons WASM/WASI, OCI et VM sont des profils d'exécution distincts du natif.
- Pour chaque langage, conserver le code source du benchmark, le script de build, les paramètres et les résultats bruts. Les optimisations manuelles doivent être documentées et équivalentes en intention.

## 6. Protocole expérimental

- Machine dédiée ou environnement contrôlé ; préciser CPU, microcode, RAM, OS, noyau, gouverneur, température et état énergétique si disponibles.
- Épingler les versions et commits, compiler dans les mêmes conditions et isoler les processus concurrents.
- Faire un échauffement défini, plusieurs répétitions, publier médiane et dispersion (p.ex. p95 pour latences), pas seulement le meilleur run.
- Séparer compilation à froid/chaud, exécution à froid/chaud et caches.
- Utiliser les mêmes entrées et vérifier les résultats avant de chronométrer.
- Conserver les sorties brutes, scripts et métadonnées ; toute comparaison doit être reproductible.
- Déclarer les mesures indisponibles, les limites du compteur et les facteurs de bruit.
- Aucun résultat isolé ne justifie une affirmation générale de supériorité.

## 7. Budgets de coût et régressions

Pour chaque composant critique, établir une baseline avant optimisation. CI doit commencer par des seuils de régression robustes aux fluctuations ; les seuils stricts ne sont activés qu'après collecte de variance.

Budgets à suivre :
- allocations et octets alloués par opération ;
- octets copiés et allocations temporaires ;
- branches, indirections et dispatch dans les chemins chauds ;
- temps CPU et latence ;
- mémoire maximale et rétention après libération ;
- taille du binaire/module et temps de compilation.

Une régression doit être attribuée et expliquée. Ne pas accepter un gain d'un microbenchmark si le coût global, la taille du code, le temps de compilation ou l'énergie se dégradent fortement.

## 8. Architecture du compilateur pour Green & Fast

Priorités d'investigation, à valider par mesure :

- Core et MIR compacts, typés et canoniques ; éviter les conversions répétées et les arbres clonés.
- Monomorphisation sélective et spécialisation guidée par usage ; contrôler l'explosion de code.
- QTT et analyse d'ownership pour éliminer les copies et libérer déterministement, sans GC implicite.
- Effets et capacités résolus statiquement lorsque c'est possible ; coûts de handlers dynamiques explicites.
- Fusion de passes et e-graph avec budgets de temps/mémoire, extraction coût-aware et préservation de preuve.
- Layouts de données compacts, allocation par région/arena lorsque la durée de vie le justifie, fast paths sans allocation.
- Cache de compilation explicite, versionné et invalidable.
- Backends natif et WASM avec mêmes fixtures sémantiques ; inspecter le code généré avant de conclure.
- Runtime minimal : pas de scheduler, mailbox, instrumentation ou polling sur le chemin séquentiel quand il n'est pas utilisé.

La compilation du langage lui-même doit rester rapide : l'optimiseur doit avoir des budgets et un mode de compilation rapide, avec profil de compilation optimisée séparé.

## 9. Règle de conception

Toute nouvelle abstraction ou fonctionnalité doit répondre à ces questions :
1. Quel coût direct remplace-t-elle ?
2. Quel est son coût à la compilation et à l'exécution ?
3. Peut-elle être résolue statiquement ?
4. Peut-elle éviter allocation, copie, boxing, dispatch ou synchronisation ?
5. Quel coût reste nécessaire et comment l'utilisateur le voit-il ?
6. Quelle fixture compare abstraction et version directe ?
7. Quelle preuve/test confirme que l'optimisation préserve la sémantique ?

Une abstraction sans modèle de coût explicite n'entre pas dans le chemin critique par défaut.

## 10. Trajectoire de validation

- **P0 — Mesurabilité** : corpus, scripts, métadonnées et premières baselines Heaven/C/Rust/Zig.
- **P1 — Hot paths** : profiler, allocations, copies, branches et code généré pour Core, MIR, QBE/WASM et runtime.
- **P2 — Zéro coût démontré** : tests différentiels abstraction/direct, inspection binaire et budgets.
- **P3 — Comparaisons externes** : Goose/Rattle épinglés, benchmarks reproductibles et résultats publiés.
- **P4 — Optimisation adaptative** : spécialisation, fusion, caches et choix de représentation guidés par les mesures.
- **P5 — Green** : énergie et efficacité mesurées sur matériel instrumenté, sans extrapolation non documentée.

## 11. État initial honnête

Au 2026-12-27, le dépôt possède un premier harness natif Heaven/C/Rust/Zig et deux workloads contrôlés : calcul entier et allocation/accès/libération d'un buffer de 8 MiB. Il ne constitue pas encore une suite complète : les workloads de réallocation, chaînes, copies, I/O et concurrence restent à ajouter ; les compteurs fiables d'allocations/copies ne sont pas encore raccordés. Les continuations R1 et le scheduler ne doivent pas être présentés comme des gains tant que leurs coûts ne sont pas mesurés.

La priorité suivante est d'étendre le corpus et d'instrumenter allocations et copies, puis d'établir des baselines par cible. Objectif ambitieux, mesures modestes et falsifiables.
