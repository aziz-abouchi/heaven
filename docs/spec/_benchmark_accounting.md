# Contrat d'attribution des ressources du benchmark natif

**Statut :** implémentation du runner GREEN & FAST, limitée aux mesures disponibles sur la plateforme. Ce contrat ne constitue pas une garantie d'attribution pour un arbre de processus.

## Périmètre mesuré

Le runner mesure chaque exécutable comme un processus enfant direct distinct.

| Mesure | Source POSIX | Portée | Limite |
|---|---|---|---|
| Temps CPU | `wait4(2)` / `rusage.ru_utime + ru_stime` | enfant direct | descendants non suivis exclus |
| Pic RSS | `wait4(2)` / `rusage.ru_maxrss` | enfant direct | KiB sur Linux, octets convertis en KiB sur macOS, sinon `null` |
| Temps mural | horloge monotone du runner | lancement, exécution, capture et terminaison | inclut le coût de lancement |
| Énergie | compteur RAPL package | domaine matériel | bruit des autres processus, pas attribution processus |

Sur Linux, `ru_maxrss` est exprimé en KiB. Sur macOS, il est exprimé en octets et converti en KiB. Toute plateforme sans `fork/wait4` conserve la mesure murale et la validation de sortie, mais CPU/RSS restent indisponibles (`null`).

## Pourquoi wait4

L'échantillonnage de `/proc/<pid>` toutes les millisecondes peut manquer un processus court et son pic RSS. Une lecture après `Popen.poll()` peut aussi intervenir après le reap et la disparition de `/proc`. `wait4` retourne le statut et les ressources du même enfant dans une opération de collecte.

Le runner utilise donc `fork/exec` et un unique `wait4` propriétaire du reap sur POSIX. Il ne mélange pas `Popen.poll()` et un second reaper. Le fallback non-POSIX n'invente aucune attribution CPU/RSS.

## Sémantique et limites

- Le scope est `direct_child_process`, pas `process_tree`.
- Les temps CPU utilisateur et système sont additionnés.
- Le pic RSS est une valeur de haut-water mark rapportée par le noyau.
- Le coût du runner et de la capture stdout/stderr reste dans le temps mural, pas dans le CPU de l'enfant.
- Le compteur RAPL est package/hardware-domain, jamais renommé en énergie du processus.
- Les allocations, octets copiés, mémoire cumulée et énergie par processus restent non mesurés.
- Timeout et signal sont distingués du succès ; les ressources disponibles sont conservées après terminaison forcée.
- Les métriques indisponibles sont nulles avec leur méthode/source absente, jamais remplacées par zéro.

## Tests

La suite `bench/test_compare_runner.py` vérifie :
- enfant très court, sortie exacte, CPU/RSS non nuls via wait4 ;
- timeout avec conservation des ressources ;
- code de sortie non nul distinct du succès.

La CI exécute les tests Python sous `bench/test_*.py`. Ces tests valident le contrat sur le runner CI Linux, mais ne prouvent pas la portabilité des unités ou primitives sur toutes les plateformes.

## Traçabilité

- Fait observé : l'ancien runner échantillonnait procfs à 1 ms et pouvait manquer les processus courts.
- Choix : `wait4` sur POSIX pour collecter les ressources du processus enfant exact.
- Alternative écartée : `RUSAGE_CHILDREN` cumulatif, car son maximum RSS n'est pas un delta attribuable à un enfant individuel.
- Risque résiduel : les enfants descendants ne sont pas attribués ; les unités RSS non documentées restent indisponibles. Une interruption système de `wait4` est retentée ; une erreur terminale déclenche une tentative de terminaison et de reap avant retour `wait_failed`.
- Changement lié : PR de remplacement du prélèvement procfs par `wait4`.
