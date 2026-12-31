# GREEN & FAST — campagne #126 appariée (2026-12-31)

> **Nature :** baseline descriptive inter-langages sur Fibonacci, avec comparaison appariée par rounds. Ce n'est pas une expérience A/B d'une transformation Heaven. Les résultats ne prouvent aucun gain causé par une optimisation.

## Provenance

- Workflow : [GREEN & FAST statistical campaign, run 53004337346](https://github.com/aziz-abouchi/heaven/actions/runs/53004337346).
- Artefact brut : `heaven-green-fast-126-1`, artifact ID `18346675874`.
- Commit exécuté : merge commit `b8c442e0c2f6343d6570100ac97fe659b47e1067`, tree `00ad2fe91eb3a4b4d4363317ad5fd15f4a3fd490`; parents `e1b5aa7a` et PR head `18e5adbe`.
- Arbre propre avant/après build : `dirty=false`.
- Hôte : Linux x86_64, noyau 7.0.0-1020-azure, glibc 2.39, 4 CPU, Python 3.12.3.
- Méthode : 3 warmups exclus, 101 processus frais par implémentation et workload, seed 126, ordre contrebalancé, 4 000 bootstrap rééchantillonnages, IC à 95 %.
- Les paires ne sont publiées que pour le workload `algorithmically_controlled` Fibonacci ; 101 paires valides pour chaque comparaison. Les sorties et statuts de processus ont été validés.

## Fibonacci récursif non terminal

Toutes les implémentations déclarent la stratégie `non_tail_recursive`, le même résultat attendu (`832040`) et le même nombre de work units. La déclaration est un contrat à auditer, pas une preuve formelle d'équivalence du code machine.

| Implémentation | Médiane wall (ms) |
|---|---:|
| Heaven | 8,972 |
| Zig | 4,581 |
| C | 4,512 |
| C++ | 4,558 |
| Rust | 5,179 |
| Go | 7,764 |

Le runner publie le ratio gauche/droite. Le tableau suivant exprime son inverse pour lire directement « Heaven est X fois plus lent que … » ; les bornes de l'IC sont inversées en conséquence.

| Comparaison appariée | Heaven plus lent | IC bootstrap 95 % |
|---|---:|---:|
| vs Zig | 1,962× | 1,955–1,975 |
| vs C | 1,988× | 1,970–2,000 |
| vs C++ | 1,971× | 1,958–1,984 |
| vs Rust | 1,739× | 1,726–1,749 |
| vs Go | 1,160× | 1,149–1,191 |

Ces intervalles sont calculés sur les 101 ratios/deltas appariés par index de round, pas sur deux séries indépendantes. Ils ne corrigent pas les différences d'implémentation au-delà du contrat de workload et de stratégie déclaré.

## Workloads idiomatiques — médianes descriptives

Ces deux workloads ne sont pas déclarés algorithmiquement contrôlés ; ils utilisent des stratégies et modèles mémoire différents selon les langages. Aucun IC apparié ni classement causal n'est publié.

| Workload | Heaven | Zig | Ratio Heaven/Zig |
|---|---:|---:|---:|
| `sum_squares_3m` | 4,344 ms | 1,949 ms | 2,23× |
| `memory_touch_1m` | 10,707 ms | 6,737 ms | 1,59× |

## GREEN et limites

- CPU et RSS du processus enfant direct sont mesurés ; RSS ne couvre pas l'arbre complet de processus.
- Énergie package indisponible sur cet hôte : valeur `null`, pas zéro.
- Allocations Heaven et octets copiés non instrumentés : valeurs `null`, pas zéro.
- Les médianes RSS observées sont proches entre implémentations natives pour ces workloads, mais la portée direct-child ne permet pas de conclure à une supériorité mémoire globale.
- Les temps de build sont conservés séparément de l'exécution.

## Décisions

1. **FAST :** profiler le chemin MIR/QBE de Fibonacci (appels, ABI, branches, spills, prologues/épilogues) avant toute transformation.
2. **FAST :** isoler la somme de carrés et l'accès mémoire avec des variantes strictement comparables ; les résultats idiomatiques actuels ne permettent pas d'attribuer l'écart à un coût précis.
3. **GREEN :** instrumenter les allocations/copies Heaven et la portée du processus complet ; ajouter une source énergie supportée ou laisser la mesure indisponible.
4. **Causalité :** pour chaque optimisation, comparer baseline/candidat sur le même SHA/hôte avec alternance AB/BA, au moins 101 paires valides, sorties exactes et phases build/startup/runtime séparées.

La campagne valide le calcul statistique apparié et donne une nouvelle baseline descriptive. Elle ne démontre ni supériorité globale ni gain d'une optimisation.