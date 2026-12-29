# GREEN & FAST — comparaison native inter-langages

Ce banc compare des **programmes compilés**, pas des interpréteurs à des exécutables natifs. Trois tâches sont disponibles : `sum_squares(3_000_000)`, `memory_touch(1_000_000)` et une récursion naïve `fib(30)` appariée entre les quatre langages. Attention : Heaven utilise actuellement la récursion terminale pour la somme et des fonctions récursives pour le remplissage/lecture mémoire, tandis que C, Rust et Zig utilisent des boucles. Les sorties et comptes d'éléments sont comparables, mais les stratégies d'implémentation ne sont pas identiques. Ces mesures caractérisent les fixtures actuelles, pas un classement pur des langages. Chaque binaire Heaven/C/Rust/Zig doit produire exactement la sortie attendue sur stdout (un seul saut de ligne final est normalisé) avant que ses mesures soient acceptées ; stderr reste réservé aux diagnostics et ne peut pas valider un résultat.

## Lancer

Depuis la racine du dépôt, après avoir construit Heaven :

```sh
zig build -Doptimize=ReleaseFast
python3 bench/compare/run.py --runs 9 --require-all
```

Sans `--require-all`, un compilateur absent est signalé `unavailable` et les autres langages sont tout de même mesurés. Pour isoler un langage : `--language Heaven`, `--language C`, `--language Rust` ou `--language Zig`. Le nombre de répétitions est réglable avec `--runs`, le timeout avec `--timeout`, et le manifeste avec `--manifest`.

## Mesures

- **FAST** : durée murale par exécution, médiane et p95 (nearest-rank) des répétitions. Le rapport distingue invocations/s et unités de travail sémantiques/s. La durée de compilation est enregistrée séparément.
- **GREEN** : temps CPU utilisateur+système et RSS maximal du processus enfant direct via `wait4(2)`/`rusage` sur POSIX ; énergie package RAPL avant/après quand lisible. Sur les plateformes sans `wait4`, durée et sortie restent mesurées, mais CPU/RSS sont `null`.
- Les commandes, options, versions de compilateurs, SHA-256 des sources, commit, OS, architecture, processeur, répétitions, mesures brutes et méthodes/scope d'attribution CPU/RSS sont conservés dans le JSON.
- Les compteurs non disponibles restent `null`. Les allocations, octets alloués et octets copiés ne sont pas déduits du RSS : ils restent explicitement indisponibles jusqu'à instrumentation dédiée.
- L'énergie package inclut le bruit des autres processus de la machine. Elle est une mesure système indicative, pas une attribution parfaite au processus. Utiliser une machine au repos, répéter les campagnes et conserver les résultats bruts.
- Sur POSIX, `wait4` collecte le CPU et le `ru_maxrss` du processus enfant même s'il termine entre deux intervalles de polling. Le RSS est normalisé en KiB (macOS fournit des octets, Linux des KiB). Sur les autres systèmes POSIX, le CPU peut être mesuré, mais le RSS reste `null` tant que l'unité n'est pas explicitement prise en charge. Les descendants non explicitement suivis ne sont pas attribués. Sur les plateformes sans `wait4`, CPU/RSS restent `null` plutôt que d'être estimés par échantillonnage.
- Le front de Pareto utilise les axes mesurés en commun par toutes les implémentations réussies (durée, RSS, énergie). Il exige au moins deux axes partagés ; les axes utilisés sont consignés dans le JSON/CSV.

La durée murale mesurée par échantillon inclut le lancement du processus et sa terminaison (ainsi que la capture de sa sortie) : c'est une mesure de latence « processus frais », pas une mesure isolée du corps de la fonction. Une exécution de chauffe est exclue, puis chaque répétition démarre un nouveau processus. Pour les microcharges, publier aussi des lots suffisamment longs ou un mode boucle dédié avant d'interpréter de petits écarts.

## Contrat des fixtures et unités de travail

Chaque workload déclare un nom d'unité et un nombre d'unités par invocation. Le débit métier est calculé à partir de ce compte déclaré, tandis que le débit d'invocations reste séparé. Chaque source de fixture est épinglée par son identifiant Git blob SHA-1 ; le runner refuse de compiler une source modifiée tant que le manifeste n'a pas été révisé. Les chemins doivent rester dans la racine du dépôt : les chemins absolus et les échappements, y compris par lien symbolique, sont rejetés. Cette empreinte détecte une dérive de fichier, mais ne prouve pas à elle seule l'équivalence sémantique entre langages : le compte doit toujours être audité et les sorties exactes comparées.

## Équité et limites

Les implémentations produisent le même résultat observable sur la même entrée et des binaires optimisés pour la machine hôte. Elles ne suivent pas toutes la même stratégie algorithmique (récursion Heaven contre boucles C/Rust/Zig) : cette différence doit être conservée dans l'interprétation, et ne permet pas d'isoler le coût intrinsèque du langage. Chaque implémentation déclare aussi `algorithmic_strategy` (par exemple `tail_recursive`, `iterative_loop` ou `recursive_two_pass`). Cette information est conservée dans chaque ligne de résultat, y compris lorsque le compilateur est indisponible ou que la compilation échoue. Les versions et options restent visibles. Le workload initial est volontairement étroit : il valide la chaîne comparative, pas un classement universel des langages. Ajouter des workloads de croissance/réallocation, chaînes, parsing, I/O et concurrence avant toute conclusion générale. Le workload mémoire actuel mesure le RSS de processus mais pas encore les compteurs d'allocations/copies. Le workload `fib_recursive_30` applique la même récurrence non terminale dans Heaven, C, Rust et Zig ; C/Rust/Zig utilisent un attribut noinline pour conserver l'appel récursif.

Les résultats Heaven doivent être comparés au chemin **QBE natif compilé**. Le temps de compilation est séparé du temps d'exécution. L'interpréteur Heaven et WASM restent des profils distincts et ne sont pas mélangés à ce classement natif.

## Extension

Ajouter un workload dans `manifest.json` avec source, commande de compilation, commande d'exécution et sortie exacte attendue. Garder les sources de chaque langage côte à côte et documenter les différences de stratégie. Toute modification du workload doit préserver le même travail utile et la même sémantique observable.

Les fixtures algorithmiquement appariées sont suivies dans [l'issue #667](https://github.com/aziz-abouchi/heaven/issues/667). Les résultats actuels restent exploratoires pour isoler le coût du langage.


Le workload `fib_recursive_30` compte 2 692 537 appels récursifs selon la récurrence `C(0)=C(1)=1`, `C(n)=1+C(n-1)+C(n-2)`, soit `C(n)=2·F(n+1)-1`. Ce nombre est une unité sémantique du programme source, pas un nombre d'instructions machine. La fixture est appariée sur la récurrence, mais les détails d'optimisation et d'appel restent dépendants des compilateurs.

Le timeout est déclenché si le processus est encore vivant lors du contrôle après l'échéance. Si `wait4(WNOHANG)` observe déjà un enfant terminé, le résultat est conservé : l'API ne fournit pas l'instant de sortie et le retard de réveil du parent ne permet pas de prouver un dépassement.

Les fixtures Zig écrivent explicitement sur stdout avec `std.fs.File.stdout().writeAll`. `std.debug.print` est réservé au diagnostic stderr et ne satisfait pas le contrat de sortie exacte.


## Contrat de profil de comparaison du manifeste

Chaque workload déclare maintenant `comparison_profile` :

- `idiomatic` : stratégies différentes permises ; `algorithm_profile_id` doit être nul.
- `algorithmically_controlled` : `algorithm_profile_id` obligatoire et non vide ; toutes les implémentations doivent déclarer la même valeur `algorithmic_strategy`.

Le runner refuse les profils incomplets ou contradictoires avant compilation. Le rapport JSON et le CSV conservent le profil et l'identifiant d'algorithme pour empêcher qu'un rapport aval mélange implicitement les catégories.

Cette validation vérifie la cohérence des déclarations du manifeste. Elle ne prouve pas l'équivalence algorithmique des sources ni du code machine. La revue des fixtures, le compte de travail et les sorties exactes restent nécessaires.
