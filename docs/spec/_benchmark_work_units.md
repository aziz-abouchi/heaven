# Contrat des unités de travail sémantiques des benchmarks

**Statut :** contrat du manifeste et du rapport GREEN & FAST. Les unités décrivent le travail déclaré par les fixtures ; elles ne prouvent pas à elles seules que deux implémentations ont une sémantique équivalente.

## Champs obligatoires

Chaque workload déclare :

- `work_unit_name` : nom stable et explicite de l'unité métier (par exemple `terms`, `element_accesses`, `messages` ou `bytes`).
- `work_units_per_invocation` : entier strictement positif, nombre exact d'unités effectuées par une invocation complète.

Le champ historique `unit` peut rester comme description lisible, mais n'est pas utilisé dans les calculs.

## Mesures distinctes

Pour une invocation, le runner mesure une durée murale incluant démarrage et terminaison du processus. Le rapport distingue :

- `invocations_per_second = 1 / median(wall_seconds)` ;
- `throughput_units_per_second = work_units_per_invocation / median(wall_seconds)` ;
- `invocations_requested` : nombre de répétitions demandé par `--runs` ;
- `invocations_effective` : nombre d'échantillons valides conservés après vérification de la sortie.

Le warmup est exclu des invocations effectives et du calcul des débits. Les échantillons invalides ne contribuent pas au débit.

## Comparabilité

Les implémentations d'un même workload héritent du même contrat de travail. Le manifeste doit documenter les entrées, la sortie attendue et les opérations sémantiques réellement effectuées. Une unité ne peut pas être déduite automatiquement d'une durée, d'une taille de source ou d'un nombre de processus.

Un débit n'est comparable que si :
1. le travail déclaré est identique ;
2. les sorties et effets observables attendus sont équivalents ;
3. les implémentations exécutent bien le nombre d'opérations annoncé ;
4. les profils d'exécution et conditions de mesure sont identifiés.

Les deux fixtures actuelles déclarent :
- `sum_squares_3m` : 3 000 000 `terms` ;
- `memory_touch_1m` : 2 000 000 `element_accesses` (1 000 000 écritures et 1 000 000 lectures).

Ces unités sont des comptes de travail déclarés, pas des compteurs matériels d'instructions ni une mesure de complexité asymptotique.

## Limites

- Le temps mural inclut encore le démarrage du processus frais.
- Le nombre d'invocations effectives indique les échantillons valides, pas le nombre de répétitions internes du programme.
- Le débit ne remplace ni les distributions de latence, ni CPU/RSS/énergie, ni l'analyse de profils.
- Une unité mal choisie peut masquer des différences de travail ; la revue du workload et ses fixtures restent nécessaires.
