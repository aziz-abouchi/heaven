# Mesurer le travail utile

Un benchmark ne mesure pas seulement une durée. Il doit aussi dire **quel travail a été accompli**.

Deux programmes peuvent chacun terminer en une milliseconde sans effectuer la même quantité de travail. Comparer leurs « opérations par seconde » sans définir une opération serait une précision de façade.

![Du nombre d'invocations au débit sémantique](images/benchmark-work-units.svg)

## Trois unités, trois workloads

Le manifeste GREEN & FAST déclare maintenant une unité sémantique par workload.

| Workload | Unité | Travail par invocation |
|---|---|---:|
| `sum_squares_3m` | terme | 3 000 000 |
| `memory_touch_1m` | accès d'élément | 2 000 000 |
| `fib_recursive_30` | appel récursif | 2 692 537 |

Pour le workload mémoire, le compte comprend un million d'écritures et un million de lectures. Ce n'est pas un compteur d'instructions CPU : c'est le travail utile défini par la fixture.

## Deux débits à ne pas confondre

Le runner publie deux valeurs :

`invocations_per_second = 1 / durée_médiane`

`throughput_units_per_second = unités_par_invocation / durée_médiane`

La première compte les programmes terminés. La seconde compte les unités de travail déclarées par seconde.

Le warmup est exclu. Le rapport indique aussi le nombre de répétitions demandé et le nombre d'échantillons valides réellement retenus. Un échantillon dont le résultat est faux ne contribue pas au débit.

## Quand une comparaison est-elle valable ?

Les implémentations d'un même workload doivent effectuer le même travail, sur les mêmes entrées, et produire le résultat attendu. Le nombre d'unités doit être vérifiable dans les fixtures, pas déduit du temps mesuré. Les sources sont épinglées par identifiant Git blob : toute modification force une revue du manifeste. Cette empreinte garantit l'identité des octets, pas l'équivalence sémantique.

Ces unités ne remplacent pas les mesures de latence, CPU, mémoire ou énergie. Elles les complètent. La durée du runner reste une latence de processus frais qui inclut son démarrage et sa terminaison.

## Exercice

Pour un workload qui traite 500 000 messages par invocation et dont la durée médiane est de 0,25 seconde :

- débit d'invocations : 4 invocations/s ;
- débit sémantique : 2 000 000 messages/s.

Vérifier que le compte de messages correspond au travail réellement réalisé avant de comparer deux langages.

**État :** le contrat des unités et le calcul sont implémentés dans le runner. L'extension du manifeste à d'autres workloads et langages reste progressive.


### Compter le travail n'est pas compter le coût

Deux programmes peuvent traiter le même million d'éléments et produire la même somme tout en utilisant des stratégies différentes : boucle, récursion terminale, appels de fonctions ou accès mémoire indirects. Le compte d'unités rend le travail observable explicite ; il ne rend pas les coûts internes identiques. Un rapport honnête doit conserver la stratégie algorithmique de chaque fixture et proposer des comparaisons alignées lorsque l'on veut isoler le coût du langage.


### Décrire la stratégie d'une fixture

Le manifeste doit préciser si une implémentation utilise une boucle, une récursion terminale, une récursion non terminale ou plusieurs passes. Cette étiquette permet d'interpréter le résultat même lorsque le compilateur n'est pas installé. Elle reste déclarative : elle doit être revue avec la source et ne remplace pas l'inspection du code généré.


Le chantier de fixtures appariées (boucle contre boucle, récursion contre récursion, puis profils idiomatiques séparés) est suivi dans [#667](https://github.com/aziz-abouchi/heaven/issues/667). Les étiquettes de stratégie du manifeste sont une première traçabilité, pas un substitut à ces fixtures contrôlées.


### Compter une récursion

![Arbre d'appels de Fibonacci pour n égal à 5](images/benchmark-recursion-tree.svg)


Pour le Fibonacci naïf, chaque appel non terminal lance deux appels enfants et chaque appel de base en lance zéro. Si `C(n)` compte l'appel courant, alors `C(0)=C(1)=1` et `C(n)=1+C(n-1)+C(n-2)`. Cette suite vaut `2F(n+1)-1` ; pour `n=30`, elle donne 2 692 537 appels. Ce compte décrit le programme source et ne doit pas être confondu avec les appels réellement conservés après optimisation du compilateur.
