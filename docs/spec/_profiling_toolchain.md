# Outils de profiling et d'optimisation GREEN & FAST

**Statut :** outil diagnostic Linux `perf stat` fusionné dans main ; contrat d'indisponibilité des compteurs CPU corrigé dans #736. Cette spécification ne revendique pas une collecte exhaustive. Le contrat d'architecture cible est décrit dans [`_native_observability.md`](./_native_observability.md).

## Objectif

Relier les observations reproductibles aux transformations du compilateur et du runtime, sans transformer une métrique de portée inconnue en mesure de processus, d'acteur ou de tâche. Le profiling doit répondre à quatre questions distinctes :

1. Où le temps est-il consommé ?
2. Quelles ressources sont consommées, et par quel scope ?
3. Quelle transformation peut réduire ce coût sans changer la sémantique ?
4. Le gain est-il reproductible et ne déplace-t-il pas le coût vers une autre phase ?

## Couches de collecte

| Couche | Source | Mesures possibles | Portée et limites |
|---|---|---|---|
| Instrumentation Heaven | src/core/profiler.zig | wall, CPU process si backend disponible, peak RSS, énergie/température si provider | Principalement processus ; CPU indisponible reste null ; énergie RAPL hardware-domain |
| Comptabilité enfant | wait4 du runner | wall, user/system CPU, peak RSS | Enfant direct ; pas l'arbre de processus garanti |
| Compteurs Linux | perf stat via profile_perf.py | task-clock, cycles, instructions, branches, branch-misses, cache events, context switches, migrations, page faults | Portée perf stat de la commande ; héritage et permissions dépendent du noyau et de perf |
| Énergie | powercap/RAPL | delta package en µJ | Domaine matériel, jamais attribué au processus |
| Thermique | capteur explicitement sélectionné | instantané milli°C | Échantillon ponctuel, pas moyenne ni puissance dissipée |
| Runtime | snapshots typés Engine/Store et scheduler | compteurs locaux, compteurs task si attribués | Ne pas convertir un compteur process-wide en compteur task |

Les couches sont complémentaires. perf stat n'est pas un substitut à wait4, RAPL ou au profiler interne.

## Outil Linux profile_perf.py

Commande :

    python3 bench/compare/profile_perf.py --runs 5 --warmups 1 --output perf-report.json -- ./zig-out/bin/heaven run workload.hvn

Le programme accepte --event répété pour choisir les événements, --timeout, --expected-exit et --expect-stdout. Il exécute des warmups hors mesure, puis des invocations fraîches sous perf stat. Il conserve :
- commande exacte, version de perf, OS, architecture et modèle CPU lorsqu'il est disponible ;
- sortie, code retour et durée murale incluant le wrapper perf ;
- lignes CSV brutes de perf, y compris les valeurs not supported et les champs de multiplexage ;
- nombre de warmups et répétitions, événements demandés, statuts par échantillon.

Les compteurs ne sont pas normalisés automatiquement. Il faut conserver les champs bruts parce que les versions de perf et les formats d'événements peuvent différer. Un événement non pris en charge ou multiplexé doit être signalé, pas remplacé par zéro.

L'outil est Linux-only et facultatif. Sans perf ou sans permission perf_event, le résultat doit rester indisponible/échoué, sans repli silencieux vers une autre métrique. Ce profil est un diagnostic d'une commande, pas une scorecard inter-langages. Son temps mural inclut le démarrage de perf et ne doit pas être comparé directement au temps du runner GREEN & FAST.

## Protocole d'optimisation

1. **Fixer la baseline** : commit, hash de fixtures, toolchains, flags, cible, hôte, cache et workload.
2. **Valider le travail** : sortie exacte, code de sortie, nombre d'unités sémantiques et invariants.
3. **Mesurer** : exécution, compilation et ressources dans des rapports séparés.
4. **Profiler** : sélectionner les événements disponibles ; conserver les compteurs bruts et leur portée.
5. **Diagnostiquer** : distinguer coût CPU, attente, mémoire, allocation, copie, contention, I/O et startup.
6. **Formuler une hypothèse** : lier une cause à un site source, MIR, QBE ou code natif.
7. **Modifier une seule cause à la fois** : noter alternatives, effets attendus et risques.
8. **Vérifier** : tests, différentiel, fuzz, preuve quand disponible, puis campagne avant/après contrebalancée.
9. **Accepter ou rollback** : ne conserver que les gains reproductibles sans régression sémantique et avec les compromis explicités.

## Signaux utiles et interprétation

| Observation | Hypothèses à examiner | Ne pas conclure automatiquement |
|---|---|---|
| CPU élevé, wall élevé | calcul, appels, branches, instructions | que le backend seul est responsable |
| CPU faible, wall élevé | I/O, contention, attente, scheduler | que le programme est optimisé |
| cycles élevés / instruction | stalls, cache, dépendances, fréquence | qu'un IPC seul décrit la performance |
| branch-misses élevés | prédiction, structure de contrôle, données | qu'il faut supprimer le pattern matching |
| cache-misses élevés | localité, layout, pointer chasing | qu'un cache miss a le même coût partout |
| peak RSS élevé | heap, buffers, runtime, mappings | que ce sont les allocations cumulées |
| allocations élevées | churn, petits objets, copies | que RSS doit croître d'autant |
| RAPL package élevé | puissance du package, bruit système | énergie du processus ou de la tâche |
| température élevée | refroidissement, charge, throttling | puissance dissipée ou causalité applicative |

Aucun compteur isolé ne constitue un diagnostic causal. Croiser profils, désassemblage, traces et mesures de charge.

## Mesurer un usage réel

Le microbenchmark reste utile pour isoler une primitive, mais il ne représente pas un service. Le corpus doit comporter :
- CLI courte, compilation d'un petit projet, build complet et rebuild incrémental ;
- parsing/AST, collections, chaînes, JSON, sérialisation ;
- services long-vivants avec requêtes réalistes, concurrence, saturation et backpressure ;
- mémoire avec objets courts/longs, fragmentation, copies, cache locality et GC/ownership ;
- acteurs, supervision, crash/restart, mailbox et distribution ;
- WASI/OCI/VM avec startup, mémoire et coût des frontières ;
- profils JVM/JS/BEAM séparés avec warmup, GC, JIT et steady-state.

Rapporter p50/p95/p99 pour latences, débit utile, CPU, RSS, allocations, copies, énergie et réseau uniquement lorsque les scopes sont attribuables. Inclure les charges idle, nominale, burst et saturée. Publier les erreurs, timeouts et taux d'échec, pas seulement les requêtes réussies.

## Traçabilité

Chaque profil doit pouvoir être relié à : commit, hash source, workload, commande, flags, versions, environnement, scope, source, unité, fenêtre, précision, disponibilité, échantillons bruts et statut de validation. Les données absentes sont null/Unavailable. Les métriques estimées sont distinctes des mesures directes.

Le profilage guide les optimisations, mais ne les prouve pas. Une transformation sémantique nécessite sa propre validation ; les mesures établissent uniquement un effet empirique dans le contexte observé.

## État de livraison

- src/core/profiler.zig : wall, CPU process selon disponibilité du backend, peak RSS, énergie et température optionnelle ; compteurs CPU matériels, allocations, réseau et task scope non collectés par ce module. Les backends sans CPU time déclarent explicitement cette indisponibilité, plutôt que d'émettre un zéro trompeur.
- bench/compare/run.py : runner comparatif natif avec wait4 pour le processus enfant direct, build wall time, warmup et exécutions fraîches.
- bench/compare/profile_perf.py : outil diagnostic Linux facultatif, compteurs perf bruts conservés. Il ne fait pas partie du langage Heaven et reste un adaptateur de bootstrap.
- Profile / ProfileTree / MetricEnvelope : ABI et provenance en cours de consolidation dans les PRs de la série ABI.
- profile {} dans Heaven, instrumentation MIR/QBE intégrée, flamegraphs/trace spans, profils par tâche/acteur et optimisation automatique coût-guidée : non livrés par cette tranche.

## Liens

- _metrics.md : ABI et scopes de métriques.
- _benchmark_methodology.md : comparabilité et statistiques.
- _benchmark_matrix.md : matrice des langages et workloads.
- Issue #638 : optimisation sur profils mesurés.
- Issue #731 : call graphs échantillonnés et correspondance symboles → Heaven/MIR/QBE.
- Issue #635 : ressources de compilation et builds cold/warm/incrémentaux.
