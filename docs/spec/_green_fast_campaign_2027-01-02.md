# GREEN & FAST : baseline native à 101 échantillons

**Date de campagne :** 2027-01-01  
**Workflow :** GitHub Actions `53218969062`  
**Artefact brut :** `heaven-green-fast-167-1` (ID `18434040674`)  
**SHA testé :** `48b8fd06ec31ab099348d015cfff33c509032adf`  
**État Git avant/après :** propre ; campagne non instrumentée pour les allocations.

## Protocole observé

- 3 workloads natifs ; 101 exécutions par implémentation et 3 warmups.
- Ordre des implémentations randomisé, seed 167.
- 4 000 réplications bootstrap percentile pour l'IC à 95 % de la médiane.
- Temps mural et CPU du processus enfant direct par `wait4`, RSS médian du processus enfant direct.
- Énergie package indisponible ; compteurs d'allocations/copies non collectés.
- Le binaire Heaven est compilé par le chemin QBE natif du SHA de campagne.
- Les sorties exactes ont été validées pour chaque exécution retenue.

Ce protocole fournit une baseline statistique reproductible pour ce runner et ces sources. Il ne prouve pas une supériorité générale des langages et ne permet pas, à lui seul, d'attribuer causalement un écart à une passe précise du compilateur.

## Résultats Heaven / Zig

Temps en millisecondes ; IC bootstrap à 95 % de la médiane.

| Workload | Heaven | Zig | Ratio H/Z | CPU médian H/Z (ms) | RSS médian H/Z (KiB) |
|---|---:|---:|---:|---:|---:|
| `sum_squares_3m` | 3.556 [3.511, 3.788] | 1.755 [1.454, 1.804] | 2.027× | 3.244 / 1.298 | 14580 / 14580 |
| `memory_touch_1m` | 6.259 [6.193, 6.360] | 4.827 [4.770, 5.060] | 1.297× | 5.906 / 4.497 | 15172 / 15172 |
| `fib_recursive_30` | 6.910 [6.890, 6.918] | 3.677 [3.667, 3.687] | 1.880× | 6.594 / 3.366 | 15668 / 15672 |

Les ratios sont calculés à partir des médianes marginales. Pour Fibonacci, la comparaison appariée de 101 rounds est également disponible : ratio médian Zig/Heaven = 0.5325, IC bootstrap à 95 % [0.5310, 0.5337]. La formulation équivalente est que Heaven demande environ 1.88 fois le temps mural de Zig sur ce workload. Les deux autres workloads sont classés `same_result_different_control_flow` et ne disposent pas de comparaison appariée publiée.

## Lecture technique

1. Heaven est plus lent que Zig sur les trois workloads mesurés. L'écart est le plus faible sur le workload mémoire (environ 29.7 % de temps mural supplémentaire), puis Fibonacci (environ 88.0 %) et la somme (environ 102.7 %).
2. Le RSS médian est identique pour Heaven et Zig sur les deux premiers workloads ; Fibonacci présente 4 KiB d'écart en faveur de Heaven. Cela ne permet pas de conclure sur les allocations cumulées, les copies ou la consommation mémoire transitoire.
3. Le CPU médian suit le même ordre que le temps mural. L'attribution nécessite un profilage de compilation et d'exécution séparé, ainsi que l'inspection du code machine.
4. Le temps de build observé est distinct du temps d'exécution : Heaven 63–67 ms ; Zig 312–3225 ms selon la fixture et la commande. Ces chiffres ne doivent pas être agrégés avec le runtime en un score unique.

## Limites d'observabilité

Le diagnostic `profile_perf.py` a été exécuté sur Fibonacci, mais les événements matériels ont été refusés par le noyau : `perf_event_paranoid=4`, aucun événement supporté, permissions insuffisantes. Le JSON conserve ce refus ; aucune valeur de cycles, instructions ou cache miss n'est interprétée comme zéro.

L'énergie RAPL est `null`. Les compteurs d'allocations n'ont pas été demandés. Les octets copiés ne sont pas instrumentés. Ces absences doivent rester visibles dans toute comparaison.

## Décisions de travail

- Prioriser l'analyse du coût d'exécution Heaven/QBE, sans confondre temps de build et runtime.
- Ajouter des mesures d'allocations et de copies sur le compilateur CLI, hors chronométrage principal.
- Profiler les phases de lowering, validation MIR et émission QBE indépendamment.
- Conserver les sources, flags, hashes, sorties et échantillons bruts avec chaque campagne.
- Ne valider une optimisation qu'après tests différentiels et nouvelle campagne sur le même protocole.

**Statut :** campagne 101 échantillons terminée avec succès ; résultats extraits de l'artefact brut. Énergie et compteurs matériels indisponibles. Aucun gain de performance n'est revendiqué.
