# GREEN & FAST — tableau comparatif multi-profils

Ce banc compare des **implémentations de programmes dans des profils d'exécution identifiés**, pas l'interpréteur Heaven à des exécutables natifs. Heaven/QBE, C, Rust et Zig sont compilés en natif ; Java est compilé en bytecode puis exécuté sur la JVM ; JavaScript est validé syntaxiquement puis exécuté par Node.js/V8. Deux workloads smoke sont disponibles : `sum_squares(3_000_000)` et `memory_touch(1_000_000)`. Le manifeste expose désormais `profile`, `comparison_class`, `comparability_notes`, la représentation numérique, le modèle mémoire et la stratégie d'accès pour chaque implémentation. Les adaptateurs couvrent Heaven, C, Rust, Zig, Java et JavaScript via Node.js. Chaque implémentation doit produire exactement la sortie attendue sur stdout (un seul saut de ligne final est normalisé) avant que ses mesures soient acceptées ; stderr reste réservé aux diagnostics et ne peut pas valider un résultat.

## Lancer

Depuis la racine du dépôt, après avoir construit Heaven :

```sh
zig build -Doptimize=ReleaseFast
python3 bench/compare/run.py --runs 9 --require-all
```

Sans `--require-all`, un compilateur absent est signalé `unavailable` et les autres langages sont tout de même mesurés. Pour isoler un langage : `--language Heaven`, `--language C`, `--language Rust`, `--language Zig`, `--language Java` ou `--language 'JavaScript (Node.js)'`. Le nombre de répétitions est réglable avec `--runs`, le timeout avec `--timeout`, et le manifeste avec `--manifest`.

## Mesures

- **FAST** : durée murale par exécution, médiane, p95 et p99 (nearest-rank) des répétitions. p95 reste `null` sous 20 échantillons et p99 sous 100 : un maximum observé sur trois exécutions smoke ne constitue pas une estimation crédible d'un quantile de queue. La durée de compilation est enregistrée séparément.
- **GREEN** : temps CPU du processus et RSS haut-water mark via procfs quand disponible ; énergie package RAPL avant/après quand lisible.
- Les commandes, options, versions des compilateurs, runtimes et moteurs (JVM/V8), SHA-256 des sources, commit, OS, architecture, processeur, répétitions et mesures brutes sont conservés dans le JSON.
- Les compteurs non disponibles restent `null`. Les allocations, octets alloués et octets copiés ne sont pas déduits du RSS : ils restent explicitement indisponibles jusqu'à instrumentation dédiée.
- L'énergie package inclut le bruit des autres processus de la machine. Elle est une mesure système indicative, pas une attribution parfaite au processus. Utiliser une machine au repos, répéter les campagnes et conserver les résultats bruts.
- Le RSS est échantillonné à 1 ms et peut manquer le pic d'un programme extrêmement court. La source et cette limite sont inscrites dans le rapport.
- Le front de Pareto utilise les axes mesurés en commun par toutes les implémentations réussies (durée, RSS, énergie). Il exige au moins deux axes partagés ; les axes utilisés sont consignés dans le JSON/CSV.

La durée murale mesurée par échantillon inclut le lancement du processus et sa terminaison (ainsi que la capture de sa sortie) : c'est une mesure de latence « processus frais », pas une mesure isolée du corps de la fonction. Pour Java, chaque échantillon démarre une nouvelle JVM ; ce protocole ne mesure donc pas le steady-state d'un service long-vivant ni le profil de warmup JIT. Pour JavaScript, `node --check` est une validation syntaxique, pas une compilation comparable à javac : `compile_kind=syntax_check_only` le signale et `build_seconds` ne doit pas être interprété comme un temps de compilation. Node/V8 est le seul profil JavaScript présent ici, pas une représentation de tous les moteurs. Une exécution de chauffe est exclue, puis chaque répétition démarre un nouveau processus. Pour les microcharges, publier aussi des lots suffisamment longs ou un mode boucle dédié avant d'interpréter de petits écarts.

## Équité et limites

Les implémentations produisent la même sortie exacte, mais les stratégies ne sont pas toutes identiques : Heaven utilise une récursion terminale sur le calcul, les autres des boucles ; JavaScript utilise BigInt pour conserver l'exactitude au-delà de 2^53. Le workload mémoire varie aussi entre allocateur explicite, Vec, GC et accès volatile/ordinaires. Les métadonnées rendent ces différences visibles ; elles ne transforment pas les workloads en comparaison stricte du même travail machine. Les versions et options restent visibles. Ces workloads restent des smoke descriptifs, pas un classement universel ni une comparaison pure de coût intrinsèque des langages. Ajouter des variantes sémantiquement mieux appariées avant toute conclusion. La présence de Java et Node.js constitue une première tranche des 15 langages demandés, pas la couverture complète de la matrice. Ajouter des workloads de croissance/réallocation, chaînes, parsing, I/O et concurrence avant toute conclusion générale. Le workload mémoire actuel mesure le RSS de processus mais pas encore les compteurs d'allocations/copies.

Les résultats Heaven doivent être comparés au chemin **QBE natif compilé**. Le temps de compilation est séparé du temps d'exécution. L'interpréteur Heaven et WASM restent des profils distincts et ne sont pas mélangés à ce classement natif.

## Extension

Ajouter un workload dans `manifest.json` avec source, commande de compilation, commande d'exécution et sortie exacte attendue. Les adaptateurs peuvent déclarer `compile_kind=syntax_check_only` lorsque le langage/runtime ne possède pas de phase de compilation séparée dans le protocole ; ces durées ne doivent pas être comparées aux compilations natives. Garder les sources de chaque langage côte à côte et documenter les différences de stratégie. Toute modification du workload doit préserver le même travail utile et la même sémantique observable.
