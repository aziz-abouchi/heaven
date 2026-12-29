# Interlude — Heaven mesure et optimise Heaven

> **Statut :** architecture cible. Les exemples conceptuels de cet interlude ne sont pas tous exécutables. Le profiler actuel fournit une première tranche de mesures, mais ne réalise pas encore le pipeline décrit ici.

![Boucle d'observabilité et d'optimisation native](images/native-observability-loop.svg)

## Pourquoi l'outil doit appartenir au langage

Un langage qui veut optimiser ses propres programmes doit comprendre les mêmes notions que son compilateur et son runtime : fonction, portée, type, durée de vie, acteur, message, continuation, allocation et transformation.

Un script externe peut lire des compteurs matériels. Il ne devrait pas être l'autorité qui décide de la sémantique du profil, interprète les types ou valide une transformation. Dans Heaven, le modèle de données, l'analyse, les diagnostics et le moteur d'optimisation sont donc des capacités natives. Les interfaces Linux, Windows, macOS ou WASI ne sont que des adaptateurs de collecte.

## Du premier chronomètre au profil

Le parcours commence simplement :

```heaven
profile "parse" with [wall, cpu, memory] do
    parse source
```

Cette forme illustre une API cible, pas une syntaxe déjà prise en charge par le parser. Le résultat doit être une valeur Heaven typée, avec des unités, un scope, une provenance et un statut de disponibilité.

Trois mesures souvent confondues :

- **Wall time** : durée écoulée. Elle comprend l'attente, le scheduling et les pauses.
- **CPU time** : temps consommé par le processus ou thread dans le scope déclaré. Il peut dépasser le wall time si plusieurs threads travaillent simultanément.
- **RSS** : mémoire résidente observée. Le pic RSS n'est pas le total des allocations.

Une quatrième mesure est particulièrement délicate : l'énergie. RAPL mesure un domaine matériel, souvent le package CPU. Ce n'est pas une mesure d'énergie attribuée au processus. Une énergie par requête peut être estimée par amortissement, mais la baseline idle, la durée et le domaine doivent être indiqués.

## Lire un profil sans surinterpréter

| Observation | Hypothèse possible | Vérification nécessaire |
|---|---|---|
| CPU élevé, wall time élevé | calcul dominant | cycles, instructions, call graph |
| CPU faible, wall time élevé | attente ou contention | traces, queues, scheduling |
| cache misses élevés | mauvaise localité | accès mémoire et profil matériel |
| allocations nombreuses | pression allocateur | compteurs allocateur, durée de vie |
| p99 élevé, médiane stable | longues queues ou pauses | histogrammes, traces, GC, contention |
| énergie package élevée | charge CPU ou autres processus | baseline idle, isolation, répétitions |

Une corrélation n'est pas une cause. Un flamegraph échantillonné est une estimation statistique. Il ne prouve pas qu'une fonction est la cause unique d'une latence.

## Une boucle d'optimisation vérifiable

1. **Observer** : figer commit, workload, toolchain, hôte, flags et protocole.
2. **Diagnostiquer** : séparer faits, inférences et hypothèses.
3. **Proposer** : générer plusieurs transformations et expliquer les alternatives.
4. **Vérifier** : types, invariants, tests différentiels et preuves formelles lorsqu'elles existent.
5. **Mesurer** : comparer avant/après sur le même travail utile, avec plusieurs échantillons.
6. **Décider** : accepter seulement si le gain est reproductible et les contraintes respectées ; sinon rollback.
7. **Tracer** : conserver patch, mesures brutes, explication, risques et statut de preuve.

La correction, l'optimisation et le refactoring peuvent partager ce moteur transactionnel. Leurs critères ne sont pas identiques : corriger une erreur exige de satisfaire la spécification ; optimiser exige un gain mesuré ; refactoriser exige de préserver le comportement observable.

## Comment optimiser les résultats

- Si le coût est dans les instructions ou branches, inspecter le lowering MIR/QBE, les appels et les boucles.
- Si le coût est mémoire, examiner allocations, copies, taille des objets, localité et durée de vie.
- Si la latence vient des queues, mesurer backpressure, scheduling et cancellation avant d'ajouter des workers.
- Si l'énergie est élevée, vérifier d'abord le domaine et la baseline ; une valeur package ne permet pas de désigner un processus fautif.
- Si le profil est dominé par le startup, ne pas optimiser le steady-state en espérant corriger le temps de réponse court.

## Ce qui existe et ce qui reste à construire

Le module central actuel mesure déjà le temps mural, le temps CPU du processus, le pic RSS et une variation d'énergie optionnelle. Les cycles et instructions ne sont pas encore collectés. Le backend Linux contient une esquisse inachevée de `perf_event_open`. Le profilage d'appels et le mapping source → MIR → QBE restent des chantiers.

Le wrapper Linux `perf stat` et les scripts de benchmark sont des outils de bootstrap. La cible est une API, des commandes, des rapports et un moteur d'analyse écrits en Heaven. Les backends de plateforme restent du code système minimal, remplaçable et sans logique d'optimisation.

## Progression pédagogique

Le lecteur doit pouvoir mesurer une expression, profiler une fonction, distinguer wall/CPU/mémoire, comparer deux implémentations, identifier un hotspot, formuler une hypothèse, appliquer une optimisation locale, vérifier la sémantique puis mesurer à nouveau. Les profils acteurs, streams et réseau viennent ensuite, lorsque leurs métriques sont réellement collectées.

Voir la [spécification d'observabilité native](../../spec/_native_observability.md), le [contrat de profiling](../../spec/_profiling_toolchain.md) et le [runner de benchmark](../../../bench/compare/README.md).
