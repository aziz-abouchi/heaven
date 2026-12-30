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


## Contrat des fixtures et unités sémantiques

Chaque implémentation du manifeste porte un identifiant Git blob SHA-1 de sa source. Avant compilation, le runner recalcule cet identifiant et refuse la mesure en cas de divergence. Cela empêche qu'une modification de fixture conserve silencieusement l'ancien compte de travail.

Le manifeste déclare aussi `work_unit_name` et `work_units_per_invocation`. Le rapport distingue `invocations_per_second`, nombre d'exécutions de processus par seconde, de `throughput_units_per_second`, unités sémantiques déclarées par seconde. Il expose également `invocations_requested` et `invocations_effective`.

**Limite épistémique :** le hash prouve seulement l'identité des octets de la fixture par rapport au manifeste. Il ne prouve ni le compte sémantique ni l'équivalence entre implémentations. Ces derniers exigent un audit du code, les mêmes résultats observables et, lorsque possible, des tests de contrat propres à chaque workload. Une modification de source nécessite une revue explicite du compte de travail et la mise à jour coordonnée du manifeste.

Les chemins de fixtures du manifeste doivent être relatifs à la racine du dépôt. Le runner résout le chemin et rejette les chemins absolus ainsi que toute résolution (y compris via un lien symbolique) qui sort de cette racine. Cela évite qu'un manifeste de benchmark lise ou compile silencieusement un fichier externe au corpus versionné.


## Équivalence observable et stratégie algorithmique

Une sortie identique et un nombre d'éléments identique ne suffisent pas à établir une équivalence de coût algorithmique. Dans les fixtures actuelles, Heaven utilise la récursion terminale pour `sum_squares` et des fonctions récursives pour `memory_touch`, tandis que C/Rust/Zig utilisent des boucles. Le runner compare les résultats observables, mais les écarts de temps peuvent refléter le lowering des appels récursifs, la transformation en boucle, ou les choix de l'implémentation, pas uniquement le langage.

Les rapports doivent donc identifier explicitement la stratégie de chaque fixture. Pour une comparaison plus causale, ajouter des paires de fixtures alignées (récursion dans tous les langages, boucle dans tous les langages) et des profils séparés. Les unités `terms` et `element_accesses` décrivent le travail sémantique déclaré, pas le nombre d'instructions ni une preuve de complexité égale.


Le manifeste exige `algorithmic_strategy` pour chaque implémentation. Le runner recopie cette valeur dans tous les résultats, y compris `unavailable`, `build_timeout` et `fixture_contract_mismatch`, afin que l'absence d'un compilateur ne fasse pas disparaître l'information sur la stratégie comparée. Cette étiquette est une déclaration revue, pas une analyse automatique du graphe de contrôle.


Le chantier de fixtures appariées (boucle contre boucle, récursion contre récursion, puis profils idiomatiques séparés) est suivi dans [#667](https://github.com/aziz-abouchi/heaven/issues/667). Les étiquettes de stratégie du manifeste sont une première traçabilité, pas un substitut à ces fixtures contrôlées.


Le validateur du manifeste exige maintenant, pour chaque implémentation, un nom de langage, un compilateur, un chemin source, une commande de compilation, une commande d'exécution, une stratégie algorithmique et une empreinte Git blob. `expected_stdout` doit être une chaîne, mais peut être vide : un programme silencieux est un résultat valide si le contrat du workload le prévoit. Les tests de `ru_maxrss` respectent les unités documentées par plateforme ; sur les autres systèmes POSIX, la valeur reste indisponible plutôt que supposée en KiB.


## Fixture récursive appariée

Le manifeste ajoute `fib_recursive_30` avec la même récurrence naïve non terminale dans Heaven, C, Rust et Zig. Le résultat attendu est `832040`. Le compte sémantique déclaré est 2 692 537 appels de fonction, obtenu par `C(0)=C(1)=1`, `C(n)=1+C(n-1)+C(n-2)` et donc `C(n)=2F(n+1)-1`. Ce compte caractérise le travail au niveau source ; il ne prétend pas mesurer le nombre d'appels conservés après optimisation ni les instructions machine. Les fixtures C, Rust et Zig déclarent explicitement `noinline` pour limiter les transformations par inlining. La comparaison doit rester interprétée comme une comparaison d'implémentations compilées, pas comme une preuve d'équivalence de code machine.


Le délai est un mécanisme d'arrêt best-effort piloté par les observations du parent. Si `wait4(WNOHANG)` signale que l'enfant est terminé, le runner accepte ce résultat : `wait4` ne fournit pas l'horodatage de sortie, et un réveil tardif du parent ne suffit pas à prouver que l'enfant a dépassé l'échéance. Si l'enfant est encore vivant lors du contrôle après l'échéance, le runner le tue puis le reap. Cette règle évite de classer comme timeout un processus qui a terminé avant que le parent soit réordonnancé.


## Contrat de sortie des fixtures

Le résultat observable du benchmark est exclusivement `stdout`. Les diagnostics et traces de débogage sur `stderr` ne valident jamais un résultat. Les fixtures Zig doivent écrire explicitement avec `std.fs.File.stdout().writeAll`; `std.debug.print` écrit sur stderr dans Zig 0.15.2 et ne convient donc pas au contrat. Le test du manifeste vérifie ce point pour chaque fixture Zig, en plus de l'empreinte Git blob.

Chaque workload ne peut déclarer qu'une implémentation par langage (comparaison insensible à la casse). Le validateur rejette les doublons afin d'éviter qu'une ligne remplace ou masque une autre implémentation dans les rapports.


## Provenance de l'arbre de travail (proposition 2026-12-30)

Le statut de l'arbre doit être capturé avant le build et après toutes les mesures, au format Git porcelain v2 avec les fichiers non suivis. Le rapport conserve les deux instantanés bruts. `dirty` vaut `true` si l'un des deux instantanés contient un changement, `false` seulement si les deux sont disponibles et vides, et `null` si l'un des contrôles n'a pas pu être exécuté. Une campagne statistique de référence exige `dirty=false`. Les sorties de rapport écrites après le snapshot final ne doivent pas contaminer ce contrôle.


La campagne conserve également le SHA de l'arbre Git (`tree_sha`), l'état des sous-modules et le SHA-256 du manifeste. L'identité du commit seule ne suffit pas à décrire un arbre de travail modifié ; ces champs complètent les snapshots porcelain v2 avant/après. Si Git ou le manifeste ne peut pas être lu, la valeur correspondante reste `null`.


## Campagne statistique clean-tree #43

La campagne #43 a achevé 101 échantillons effectifs par implémentation, après 3 warmups, sur le HEAD PR c51856d9563f8eb16199e54caa069cbf64e5aea2. Le rapport contient les snapshots porcelain v2 vides avant et après (dirty=false), le SHA d'arbre 27a20180a3edca4fc3e88406641840973cdef79a, l'état du sous-module et le SHA-256 du manifeste. L'artefact est propre et traçable pour ce commit précis ; il ne constitue pas automatiquement une mesure de main.

Les médianes Heaven/C/Zig sont respectivement 3,6565/2,5910/2,5824 ms pour somme, 7,9495/5,8343/5,9282 ms pour mémoire et 6,8414/3,6628/3,6620 ms pour Fibonacci. Les IC bootstrap 95 % Heaven sont 3,6456–3,7634, 7,9215–8,0709 et 6,8380–6,8451 ms. Les limites de comparabilité des deux premières charges sont maintenues ; énergie, allocations et octets copiés restent indisponibles.


## Campagne propre #52 et interprétation actuelle

La campagne #52 a terminé avec 101 échantillons effectifs par implémentation, trois warmups exclus, sur l'arbre d'intégration PR #944. Heaven mesure 3,4854 ms sur la somme des carrés, 6,7181 ms sur l'accès mémoire et 7,7543 ms sur Fibonacci récursif. Les ratios Heaven/C sont 1,407×, 1,439× et 2,194×. Les IC bootstrap 95 % Heaven sont respectivement 3,4791–3,4971, 6,6714–6,7538 et 7,7340–7,7916 ms.

Cette campagne est propre avant/après, mais mesure le commit de fusion synthétique `2f1957d36ca3bed96d414c90e7a3bb2857843bec`, pas main seul. Les résultats #43 et #52 ne sont pas appariés : leurs hôtes et commits diffèrent. Énergie par processus, allocations et octets copiés restent non mesurés.

## Intrinsics mémoire QBE : prototype expérimental

Le prototype #950 remplace les appels helpers de `__peek_int64` et `__poke_int64` par calcul d'adresse et `loadl`/`storel` inline à arité exacte. Il conserve l'évaluation préalable des arguments MIR et le résultat unité zéro. Il n'ajoute pas de contrôle de borne ni de garantie de sûreté pointeur.

La disparition d'un appel dans l'IL n'est pas une preuve de gain dans le binaire final. Il faut inspecter l'IL QBE, l'assembleur et le désassemblage, puis comparer avant/après avec le même SHA, les mêmes données, les mêmes sorties, l'ordre AB/BA et des intervalles bootstrap. La CI exacte et les tests différentiels sont des gates bloquants.


## Implémentation de la provenance propre et invalidation des résultats

Le garde-fou de provenance est intégré dans main par PR #944. Le runner capture les snapshots Git porcelain v2 avant et après, conserve les chemins modifiés et calcule dirty à trois états. Le workflow statistique transmet --require-clean-tree et refuse un arbre sale ou inconnu. La CI exacte et la campagne #52 ont réussi ; les détails sont dans docs/benchmarks/green-fast-2026-12-30-campaign-52.md.

Une modification du lowering MIR ou d'un backend peut invalider les conclusions d'un benchmark même si les fixtures ne changent pas. Les changements QBE/MIR doivent donc déclencher une campagne PR et conserver IL, assembleur, binaire et désassemblage comme artefacts de diagnostic. Ces captures ne remplacent ni un profil dynamique ni une comparaison appariée.


## Campagne #62 — codegen QBE et réserve checksum

La campagne #62 a terminé 101 mesures effectives, dirty=false avant/après, toutes les sorties validées. Artefact 18257748040, SHA-256 archive 7fc796447627c8a400f67f6d9326b7faa5dbea329763a23bc4282ef9c4f0c1ad, commit d'intégration 781a7bf175d7a74ce290b331d92035b5c9eff84d, tree d4c6901a57ca685fa09d57e478b4171c804660a4. L'IL et l'assembleur sont conservés dans le même artefact. Détails et limites dans docs/benchmarks/green-fast-2026-12-30-campaign-62-qbe-prototype.md.

Réserve détectée : le fichier codegen/toolchain.txt a été écrit après la génération de codegen/SHA256SUMS et n'était donc pas couvert. Le workflow de PR #950 ajoute maintenant son SHA-256 au manifeste après sa création. Cette correction est une amélioration de provenance, pas une modification du résultat de mesure #62.


### Identité du compilateur QBE dans les artefacts

La capture #62 a révélé que le workflow cherchait le binaire QBE sous zig-out alors que build.sh le construit dans vendor/qbe-1.3/qbe. Le fichier toolchain.txt #62 contient donc GCC/objdump mais pas l'identité binaire QBE. PR #950 corrige le chemin de découverte, enregistre la version épinglée et le SHA-256 du binaire, puis ajoute le SHA-256 de toolchain.txt à codegen/SHA256SUMS. Les artefacts antérieurs conservent explicitement cette limite.


## Campagne #86 — validation checksums et QBE

La campagne #86 (run 52794381662, artefact 18259781704) a terminé avec 101 mesures effectives par implémentation, trois warmups exclus, dirty=false avant/après. Archive SHA-256 : `e5b049e97e2e2625196aaf654ad7c68f379f254d3349a449c092eb65a66d6cfc`. Le JSON mesure le commit d'intégration `ec9382245ca1af27653fc4904d48c1760ca84e35`, tree `58807139b2e6e0946fdacc943708a9540d6a9444`, sur Intel Xeon 6975P-C, 4 CPU visibles.

L'audit indépendant confirme `sha256sum -c codegen/SHA256SUMS` pour les huit captures et `toolchain.txt`. QBE 1.3 est identifié à `vendor/qbe-1.3/qbe`, SHA-256 `157625e36262bbc5f185e8bab131a034f2779460e298e170b8a99c1fdc58f971`. L'IL memory_touch ne contient aucun callsite `__peek_int64` ni `__poke_int64`.

Médianes Heaven : 3,5408 ms sum_squares, 5,8158 ms memory_touch, 7,8023 ms fib_recursive. IC bootstrap 95 % : 3,5352–3,5466 ; 5,6221–6,6708 ; 7,7984–7,8078 ms. Énergie, allocations, octets alloués et copiés restent null. Le rapport complet est `docs/benchmarks/green-fast-2026-12-30-campaign-86-qbe-provenance.md`.

La campagne valide la provenance et le lowering statique, mais n'est pas appariée à la baseline. Les différences #62/#86 ne sont pas des deltas causaux. Une expérience A/B appariée dans le même job/hôte, AB/BA randomisé, mêmes fixtures et toolchain, au moins 101 paires et sorties validées est nécessaire avant d'attribuer un gain au prototype.


### Bootstrap : échec fermé après nettoyage des pages de statut

La capture #86 montre que `build.sh` modifie temporairement `README.md` et `docs/STATUS.md`. Le workflow enregistre ces chemins dans `build-generated-files.txt`, restaure les fichiers suivis (ou supprime les sorties non suivies), puis capture `post-build-git-status.txt`. Une nouvelle assertion échoue désormais si ce dernier fichier n'est pas vide. Cela transforme le statut post-bootstrap en gate explicite plutôt qu'en simple information d'artefact. Le snapshot final du runner reste nécessaire : cette assertion couvre uniquement la phase bootstrap, pas les étapes suivantes.
