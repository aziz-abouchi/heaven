# GREEN & FAST: protocole de comparaison équitable

Statut : protocole de conception et d'évaluation. Les règles ci-dessous ne constituent pas une preuve de performance de Heaven.

## 1. Objet de la comparaison

Le banc mesure des implémentations et des configurations précises, pas une qualité intrinsèque et universelle d'un langage. Toute conclusion doit être formulée sous la forme :

> Pour le workload W, sur la machine H, avec les versions et options V, dans le profil d'exécution P, l'implémentation I présente les mesures M et l'incertitude U.

Une conclusion ne doit jamais être extrapolée à tous les programmes, toutes les machines ou toutes les versions du langage.

## 2. Deux niveaux d'équivalence

Chaque workload doit déclarer séparément :

- **Équivalence sémantique** : mêmes entrées, même domaine mathématique, mêmes règles de débordement/erreur, mêmes effets observables et même résultat.
- **Équivalence de représentation** : mêmes largeurs de mot, représentation des entiers, layout mémoire, stratégie d'allocation et encodage des données.

Une comparaison peut être sémantiquement équivalente sans être représentationnellement identique. Ce fait doit être visible dans le rapport. Par exemple, BigInt JavaScript exact n'a pas le même coût de représentation qu'un entier machine non signé 64 bits. Il ne faut ni le dissimuler, ni le déclarer automatiquement invalide : le workload doit préciser la question mesurée et, si nécessaire, proposer des variantes distinctes.

Les optimisations du compilateur ne doivent pas supprimer le travail mesuré. Les résultats doivent être observables, vérifiés et suffisamment dépendants de l'entrée pour empêcher le calcul constant ou l'élimination du programme.

## 3. Profils d'exécution non fusionnables

Au minimum, séparer :

| Profil | Ce qui est mesuré | Ce qui ne peut pas être inféré |
|---|---|---|
| Native AOT | binaire natif, processus frais | comportement JVM/JIT |
| JVM cold | lancement d'une JVM fraîche et workload court | débit steady-state |
| JVM warm | service/processus persistant après protocole de warmup explicite | coût de démarrage à froid |
| JavaScript/V8 | version Node/V8 et protocole indiqués | tous les moteurs JS |
| WASI | runtime, version WASI et profil de capacités | natif sans coût d'hôte |
| OCI | image, runtime, noyau hôte, limites | isolation d'une VM |
| VM | hyperviseur, image et configuration | coût d'un conteneur |

Les résultats d'un même profil peuvent être comparés directement lorsque les workloads et les métriques sont compatibles. Les comparaisons entre profils sont des scénarios end-to-end distincts, pas un classement universel des langages.

## 4. Compilation et exécution

Publier séparément :

- build propre à froid, sans cache réutilisé ;
- build chaud/incrémental, avec état du cache déclaré ;
- validation syntaxique seule ;
- temps de chargement/démarrage ;
- exécution du workload ;
- arrêt/teardown lorsque mesurable.

Une commande de vérification syntaxique ne doit jamais être présentée comme une compilation. Un temps de compilation ne doit pas être mélangé à une durée d'exécution. Pour les runtimes JIT, publier cold-start et steady-state sous deux protocoles distincts.

## 5. Ordre des essais et répétitions

- Déclarer avant la campagne le nombre d'échantillons, les warmups, les exclusions et la méthode statistique.
- Randomiser ou contrebalancer l'ordre des implémentations par round.
- Enregistrer la graine du plan d'exécution et l'ordre effectif.
- Intercaler les implémentations dans les rounds, plutôt que mesurer tous les échantillons d'un langage puis passer au suivant.
- Conserver tous les échantillons bruts, y compris les échecs, timeouts et valeurs indisponibles.
- Ne pas supprimer un outlier après observation sans règle préenregistrée et justification.
- Publier médiane, dispersion et intervalles adaptés au nombre d'échantillons. Ne pas publier p95 avec moins de 20 échantillons, ni p99 avec moins de 100.
- Les trois répétitions d'un smoke test CI valident le pipeline, pas un classement ni un speedup.

## 6. Portée des métriques

| Mesure | Portée et limite |
|---|---|
| Wall time | Inclut explicitement ou non lancement, capture stdout/stderr et teardown |
| CPU | Par processus si compteur OS fiable disponible ; sinon null |
| RSS | Pic résident par processus si mesure fiable ; préciser l'échantillonnage et les limites |
| Allocations/octets copiés | Instrumentation dédiée ; ne pas les déduire du RSS |
| RAPL énergie | Domaine matériel/package, potentiellement pollué par les autres processus |
| Réseau | Octets, paquets, retransmissions, latence et périmètre explicités |
| Température | Observation thermique, pas une mesure directe de puissance dissipée |

L'énergie package ne doit pas être attribuée à un processus isolé sans méthode d'isolation défendable. Une baseline idle et des répétitions améliorent l'interprétation, mais ne transforment pas automatiquement une mesure package en mesure par processus. Les compteurs non disponibles valent null, jamais zéro.

## 7. Environnement reproductible

Enregistrer au minimum :

- SHA du commit, état dirty, hash du manifeste et hashes des sources ;
- versions exactes des compilateurs, runtimes et dépendances ;
- commandes et flags complets ;
- modèle CPU, microcode si disponible, nombre de cœurs, RAM ;
- OS, noyau, architecture, gouverneur CPU et profil énergétique si disponibles ;
- runtime/hyperviseur et limites CPU/mémoire ;
- graine et ordre des échantillons ;
- état du cache, warmups, timestamps et données brutes ;
- température/throttling et charge de fond si les capteurs sont disponibles.

L'absence d'une information doit être signalée. Elle ne doit pas être inventée ni remplacée par une valeur nulle ambiguë.

## 8. Présentation des résultats

- Afficher les résultats par workload et profil.
- Garder visibles les implémentations unavailable, failed, timeout et invalid_result.
- Utiliser des axes de Pareto uniquement si les métriques sont réellement disponibles et comparables pour toutes les lignes du groupe.
- Ne pas construire un score global opaque. Si un score est proposé, publier sa formule, ses poids, ses sensibilités et les résultats non agrégés.
- Ne revendiquer aucun speedup ou gain énergétique sans protocole, échantillons, dispersion et comparateur équivalents.
- Publier les résultats défavorables et les limites avec la même visibilité que les meilleurs résultats.

## 9. État de la preuve

Distinguer systématiquement :

- **observé** : valeur issue d'une exécution identifiée ;
- **calculé** : statistique calculée sur les observations ;
- **inféré** : interprétation soutenue mais non directement mesurée ;
- **hypothèse** : explication à tester ;
- **garanti** : propriété démontrée par une preuve formelle appropriée.

Un benchmark, même reproductible, n'est pas une preuve formelle de correction générale. Une preuve de correction n'est pas une preuve de performance. Toute optimisation doit conserver une validation sémantique indépendante.

## 10. Traçabilité

Chaque campagne doit référencer le commit du runner, le manifeste, les sources, les commandes, les raw samples et la version de ce protocole. Toute modification du workload, du runner, du matériel ou des règles statistiques doit créer une nouvelle version de campagne ; ne pas écraser les résultats historiques.

Voir également [issue #495](https://github.com/aziz-abouchi/heaven/issues/495) pour les work packages d'implémentation.
