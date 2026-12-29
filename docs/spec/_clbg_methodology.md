# Méthodologie CLBG et protocole GREEN & FAST de Heaven

**Statut :** guide méthodologique. Il décrit des choix expérimentaux et des critères d'interprétation, pas des résultats de performance.

## 1. Ce que mesure le Computer Language Benchmarks Game

Le Computer Language Benchmarks Game (CLBG) rassemble des programmes courts couvrant plusieurs familles de calcul : récursion, mémoire, génération de données, chaînes, expressions régulières, calcul numérique, etc. Les implémentations doivent produire le résultat attendu et respecter les règles propres au programme. Les contributeurs peuvent optimiser leurs solutions ; les versions les plus rapides ne représentent donc pas nécessairement le style ordinaire d'un projet.

La méthodologie actuelle publiée par le CLBG utilise BenchExec. L'hôte est déchargé et isolé du réseau ; les cgroups et namespaces limitent les interférences et encadrent les processus. Les caches fichiers et le swap sont réinitialisés avant les mesures. Une première exécution est exclue, puis jusqu'à onze mesures supplémentaires sont réalisées pour les programmes qui terminent dans le cutoff. Les résultats publiés sont, selon le cas, le plus faible temps mural parmi douze mesures ou un intervalle de confiance à 95 % du temps CPU calculé sur onze mesures. Les programmes dépassant les seuils peuvent n'être mesurés qu'une seule fois.

Sources primaires :
- https://benchmarksgame-team.pages.debian.net/benchmarksgame/how-programs-are-measured.html
- https://benchmarksgame-team.pages.debian.net/benchmarksgame/why-measure-toy-benchmark-programs.html
- https://github.com/sosy-lab/benchexec
- https://www.sosy-lab.org/research/benchmarking/

Le CLBG est un corpus utile pour inspecter et comparer des solutions courtes. Il ne prouve pas qu'un langage est globalement plus rapide. Ses propres recommandations invitent à étudier les séquences de mesure, les tendances, l'autocorrélation et à compléter les petits programmes par des workloads réels issus d'applications et de dépôts publics.

## 2. Ce que Heaven reprend et ce qu'il adapte

Heaven reprend :
- la validation de la sortie avant l'admission d'un échantillon ;
- l'isolation des processus et la limitation explicite des ressources ;
- l'identification exacte des versions, options, sources et machines ;
- la conservation des résultats bruts ;
- la séparation entre mesures courtes et longues.

Heaven adapte :
- médiane, MAD, min/max, quantiles et intervalles de confiance plutôt que le seul meilleur temps ;
- ordre randomisé et contrebalancé par blocs, avec seed et ordre archivés ;
- campagnes de régression courtes, campagnes statistiques approfondies et tests de longue durée distincts ;
- profils idiomatiques et algorithmiquement contrôlés séparés ;
- mesure séparée de la compilation, du chargement, du démarrage, du warmup, du steady-state et de la terminaison ;
- mesures opérationnelles sous charge : idle, nominal, burst, saturation, soak et récupération.

Les répétitions ne corrigent pas une expérience biaisée. 501 répétitions d'un workload mal défini ou exécuté sur un hôte perturbé ne deviennent pas une preuve.

## 3. Niveaux de campagne et règle d'échantillonnage

| Niveau | Répétitions | Usage | Interprétation |
|---|---:|---|---|
| Smoke CI | 3 à 5 | Exécutabilité, sortie, régression grossière | Pas de conclusion statistique |
| Régression standard | 101 | Détecter un changement stable à coût raisonnable | Médiane et dispersion ; p99 seulement descriptif |
| Référence approfondie | 501 | Comparaison contrôlée de workloads courts | Quantiles plus informatifs, sous réserve d'indépendance |
| Queue/soak | durée pré-définie + fenêtres | Long-running, services, GC/JIT, dérive | Courbes temporelles et fenêtres, pas seulement agrégats |

Le nombre cible doit être pré-enregistré avant d'observer les résultats. Un arrêt anticipé n'est permis qu'avec une règle séquentielle spécifiée avant la campagne, une borne de précision et la conservation des données ayant déclenché l'arrêt. Ne jamais augmenter ou réduire le nombre d'échantillons après avoir vu quel langage gagne.

501 échantillons indépendants n'impliquent pas 501 observations indépendantes : vérifier les courbes d'ordre, lag plots, autocorrélation et changements de régime. En présence de dérive, rapporter les blocs temporels ou refaire la campagne après stabilisation au lieu de masquer la dérive dans une médiane globale.

## 4. Mesures : définition, portée et pièges

| Mesure | Ce qu'elle signifie | Ce qu'elle ne signifie pas |
|---|---|---|
| Wall time | Temps écoulé observé par le client | Temps CPU ou temps du seul calcul |
| CPU time | Temps CPU consommé par le scope mesuré | Temps mural ; ni nécessairement CPU de tous les descendants |
| Peak RSS | Pic de mémoire résidente du scope | Allocations cumulées, heap logique ou mémoire totale du système |
| Allocated bytes | Octets alloués, si instrumentés | RSS ; une allocation libérée reste comptée dans le cumul |
| Copies/bytes moved | Trafic de copie mesuré ou instrumenté | Bande passante mémoire totale |
| Cycles/instructions | Compteurs matériels sur le scope et événements disponibles | Une mesure universelle indépendante du CPU |
| Cache misses | Événements de cache définis par le PMU | Cause unique d'une lenteur ; événements dépendants de l'architecture |
| Joules RAPL | Énergie du domaine matériel exposé (souvent package) | Énergie propre au processus |
| Température | État thermique du capteur | Puissance dissipée ou énergie |
| Throughput | Travail utile terminé par unité de temps | Qualité si erreurs, rejets ou timeouts sont masqués |
| p50/p95/p99 | Quantiles de la distribution des latences | Une garantie de latence ou un maximum |

Chaque mesure doit inclure unité, scope, source, méthode, domaine matériel, fenêtre, résolution, disponibilité et limites. Une donnée absente vaut `null` avec une raison ; jamais zéro. Les mesures de processus enfant direct, arbre de processus, cgroup, thread et package sont des scopes distincts.

## 5. Consommation et attribution

Pour RAPL, conserver les lectures brutes, le domaine, la plage maximale, les timestamps et la validation du wraparound. Calculer un delta seulement si les lectures appartiennent au même domaine et à la même plage et sont valides. Une énergie package peut inclure le runner, le système et d'autres processus. Elle ne doit pas être présentée comme une énergie Heaven par processus.

Un ratio joules/requête peut être publié uniquement comme énergie package amortie sur une fenêtre de charge comparable, avec le baseline idle séparé. Si la machine est partagée ou si la fenêtre n'est pas fiable, laisser le ratio indisponible.

Pour comparer les services, publier simultanément :
- débit offert, débit réussi, erreurs, rejets et timeouts ;
- latence p50/p90/p95/p99 ;
- CPU-seconds par requête réussie ;
- RSS au plateau et pic RSS ;
- allocations et octets copiés par requête si instrumentés ;
- octets réseau et retransmissions ;
- énergie package brute et énergie amortie, si valides ;
- température, fréquence et throttling lorsqu'ils sont disponibles.

## 6. Corpus : de CLBG aux usages réels

Le corpus doit être stratifié, pas réduit à un score unique.

1. **Noyaux algorithmiques** : sum, Fibonacci, tri, recherche, spectral norm, n-body, mandelbrot, arbres binaires, permutations.
2. **Données et texte** : JSON, UTF-8, parsing, sérialisation, regex, transformation de fichiers, compression.
3. **Mémoire** : allocation, libération, structures compactes, graphes, localité, copies, fragmentation et long-run.
4. **Compilateur** : parse, typecheck, Core, MIR, QBE/WASM, cold/warm/incrémental, premier diagnostic, mémoire du compilateur.
5. **Fonctionnel et types** : closures, higher-order, génériques, spécialisation, pattern matching, récursion, structures persistantes.
6. **Acteurs et concurrence** : création, mailbox, fan-in/fan-out, supervision, redémarrage, cancellation, contention.
7. **Streams** : débit, backpressure, taille de queue, buffering, latence, cancellation et récupération.
8. **Réseau** : HTTP/RPC, sérialisation, petits/grands messages, latence, pertes, retransmissions, multi-nœuds.
9. **Déploiement** : AOT, JVM, BEAM, JavaScript runtime, WASI, taille artefact, cold start, steady-state.
10. **Applications réelles** : workloads extraits de dépôts publics avec licence, commit, configuration, tests et scénario d'usage conservés.

Pour chaque workload : ID stable, description, algorithme, complexité attendue, taille d'entrée, graine, checksum/sortie, unité de travail utile, stratégie par implémentation, profil de comparaison, limites et tests de correction. Les profils idiomatique et contrôlé sont analysés séparément. Si les stratégies ne sont pas comparables, l'écart est documenté et aucun classement contrôlé n'est produit.

## 7. Optimiser à partir des mesures

L'ordre de décision est obligatoire :

1. Vérifier la validité du résultat et la représentativité du workload.
2. Identifier le régime dominant : CPU, mémoire, allocation, copies, I/O, réseau, synchronisation ou startup.
3. Capturer un profil ciblé, avec overhead mesuré.
4. Formuler une hypothèse falsifiable et prédire une métrique qui doit changer.
5. Modifier une seule famille de causes à la fois.
6. Vérifier la préservation sémantique par tests différentiels, tests de propriétés et preuves indépendantes disponibles.
7. Refaire le benchmark contre la baseline avec le même protocole.
8. Accepter uniquement si le gain dépasse le bruit et si les régressions sur les autres axes restent dans le budget.
9. Conserver patch, profil avant/après, commandes, données brutes, explication, risques et décision ; rollback sinon.

Exemples de diagnostic :
- CPU élevé + instructions élevées : examiner lowering, appels, branches, spécialisation et algorithme.
- Cycles élevés + cache misses élevés : examiner localité, layout, parcours, allocation et copies.
- CPU faible + wall time élevé : rechercher attente I/O, lock, scheduling, backpressure ou contention.
- RSS élevé mais allocations inconnues : instrumenter l'allocateur avant d'accuser le GC ou le layout.
- Latence p99 qui monte avec le débit : inspecter queue depth, contention, pauses GC/JIT et saturation.
- Startup dominant : optimiser chargement, linking, initialisation et dépendances, pas le kernel chaud.
- Énergie élevée à débit identique : vérifier CPU-seconds/requête, fréquence, idle, copies, réseau et fenêtre package avant d'attribuer une cause.

Aucun profil ne prouve à lui seul la causalité. Les compteurs orientent l'expérience ; une optimisation est acceptée sur la base d'un changement reproductible et d'une sémantique préservée.

## 8. Provenance et reproductibilité

Archiver pour chaque run : commit complet, dirty state, hashes Git blob des fixtures et manifeste, versions toolchain/runtime, flags, commande argv, dépendances, OS/kernel, CPU/microcode, RAM, gouverneur, limites cgroup, environnement, seed, ordre, warmups, échantillons bruts, sorties, exit status, timeouts, instrumentation et versions des outils. Le rapport doit conserver les observations invalides avec leur raison.

Les campagnes Heaven, C, C++, Rust, Zig, Go, Haskell, Idris 2, Erlang/OTP, Pony, Carp, lys-lang, Goose, Rattle, Java et JavaScript sont qualifiées individuellement. Un projet ou runtime non identifié reste `unverified`, pas un point de données.

## 9. État d'implémentation et chantiers

Cette spécification n'implémente pas à elle seule les capacités décrites. Les chantiers de code existants sont suivis notamment dans #500, #635, #638, #699, #719, #721, #731, #734 et #739. La campagne contrebalancée de #739 doit être validée avant fusion ; l'extension du corpus de #734 est une feuille de route, pas une couverture déjà acquise.
