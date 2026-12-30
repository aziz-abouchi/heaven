# GREEN & FAST — audit de suivi du 2026-12-30

## Statut de provenance

Le dernier baseline chiffré documenté reste l'artefact `18248456555`, run `52765271364`, associé au commit `1c71cbabf8dbfb48036f7d341674a9f8cf6a3d97`. Le rapport JSON déclare `environment.dirty=true`. Le SHA concorde avec le commit de référence, mais l'arbre n'est pas propre : ce jeu est diagnostique, pas une baseline publiable au sens strict de #938.

| Charge | Heaven | C | C++ | Rust | Zig |
|---|---:|---:|---:|---:|---:|
| sum_squares_3m | 4,781 ms | 3,876 ms | 2,648 ms | 2,712 ms | 2,669 ms |
| memory_touch_1m | 10,113 ms | 8,177 ms | 8,017 ms | 8,109 ms | 7,012 ms |
| fib_recursive_30 | 9,040 ms | 4,774 ms | 4,780 ms | 5,804 ms | 4,793 ms |

Ces valeurs sont des médianes de trois exécutions effectives, après trois warmups. Les intervalles bootstrap sont calculés sur un échantillon faible. Les ratios Heaven/C correspondants sont environ 1,23×, 1,24× et 1,89×. Ne pas en déduire une hiérarchie générale des langages.

Temps de build Heaven : 224, 234 et 227 ms. RSS rapporté : environ 13,6 MiB. Énergie par processus, allocations et octets copiés : non mesurés.

## Lecture du manifeste

- `sum_squares_3m` : Heaven utilise une récursion terminale, les références utilisent des boucles. La différence mesure notamment l'efficacité du lowering de récursion terminale.
- `memory_touch_1m` : Heaven utilise des fonctions récursives pour le remplissage et la lecture, les références des boucles. Les modèles mémoire et les stratégies diffèrent.
- `fib_recursive_30` : récurrence non terminale alignée, avec 2 692 537 appels théoriques selon le manifeste. C'est la charge la plus proche d'une comparaison de stratégie identique.

## Contrôle de fraîcheur

Le run CI `52772521122` sur le commit `fbb1f1e0e45b7b40fe436373ebb208a008c7f95f` a été inspecté : `static-contracts` et `vfs-manifest` sont réussis ; `build-and-test` était encore en cours lors de l'observation. Le job comporte une étape de smoke GREEN & FAST, mais aucun artefact n'était encore attaché au run au moment de l'inspection. Aucun nouveau résultat chiffré n'est donc revendiqué ici.

Les artefacts de branches examinés précédemment sont `dirty=true` et ne correspondent pas tous au HEAD exact de leur PR. Leurs écarts inter-runs, y compris sur C/C++/Zig, interdisent d'attribuer leurs variations au patch Heaven.

## Optimisations candidates, ordre de priorité

### O1 — TCO et lowering en boucle (#929)

Hypothèse : une récursion terminale directe admissible est actuellement plus coûteuse qu'une boucle native équivalente.

Transformation candidate : reconnaître les appels directs en position terminale, de même arité et types, puis les convertir en back-edge de CFG avec affectations parallèles des paramètres.

Préconditions : pas de changement d'ordre d'évaluation ; pas de franchissement d'une frontière d'effet/handler ; captures et continuations préservées ; appels indirects, non terminaux et cas non démontrés refusés.

Validation : tests de pile à grande profondeur, CFG/SSA, différentiel interpréteur/MIR/QBE/WASM, négatifs sur arité/types/effets/closures. Comparaison appariée boucle vs récursion terminale. Aucun gain n'est encore mesuré.

### O2 — SCC clairsemés (#928)

Le calcul dense de fermeture transitive a un coût asymptotique O(V³) et O(V²) en stockage. Construire le graphe d'appels admissibles en un passage, puis utiliser Tarjan/Kosaraju itératif en O(V+E). Préserver le tri déterministe, les règles singleton/self-loop et les échecs d'allocation. Comparer les ensembles SCC à l'ancien algorithme sur graphes générés avant de remplacer celui-ci.

### O3 — mémoire et copies

Créer deux variantes Heaven de `memory_touch` : récursive et itérative, mêmes allocation, ordre d'accès, valeurs et checksum. Instrumenter allocations, copies, appels, contrôles de bornes et code généré. Ne pas supposer que la récursion est la cause dominante avant profil.

### O4 — constant folding (#912, #926)

Conserver `HEAVEN_MIR_CONST_FOLD=1` opt-in. Le témoin local de réécriture ne constitue pas une preuve globale. L'expérience doit comparer désactivé/activé sur le même commit, avec ordre AB/BA randomisé, sorties différentielles et échantillons bruts.

## Protocole de mesure à appliquer

1. Checkout exact, `git status --porcelain=v2` avant/après build et campagne.
2. Capturer HEAD, tree, hashes des fixtures, toolchains, flags, CPU, gouverneur et télémétrie disponible.
3. Isoler les fichiers générés hors de l'arbre suivi ; un arbre dirty rend l'artefact non publiable.
4. Exécuter des paires sur le même runner, mêmes sources et mêmes toolchains ; préserver le calendrier AB/BA.
5. Séparer compilation, démarrage, exécution, CPU, RSS, allocations/copies et énergie attribuable.
6. Conserver les échantillons bruts ; null pour toute mesure indisponible.
7. Exiger l'équivalence observable avant de comparer les performances.

## Décisions

- Pas d'activation globale d'une passe sur la base de benchmarks non appariés.
- Pas de fusion de PR avec CI rouge ou en cours sur le HEAD exact.
- TCO et SCC restent des chantiers d'optimisation distincts, avec témoins et validations propres.
- Les chiffres ci-dessus restent explicitement historiques et diagnostiques tant que #938 n'a pas établi une provenance propre.
