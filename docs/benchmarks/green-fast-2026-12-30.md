# GREEN & FAST — revue mainline du 2026-12-30

## Provenance

- Dépôt : `aziz-abouchi/heaven`
- Branche mesurée : `main`
- Commit : `1c71cbabf8dbfb48036f7d341674a9f8cf6a3d97`
- Workflow CI : run `52765271364`, run number 5282, conclusion **success**
- Déploiement livre/WASM : run `52765271279`, conclusion **success**
- Artefact : `18248456555`, `green-fast-smoke-1c71cbabf8dbfb48036f7d341674a9f8cf6a3d97`
- SHA-256 artefact : `ed6fb968b55da15912c413d43a36944fb46ab2bef7ca929a3405dfe802de0302`
- Horodatage des données : 2026-12-30 14:14:46 UTC
- **Réserve de provenance :** le JSON indique `environment.dirty=true`. Le SHA du rapport correspond au HEAD de main, mais l'arbre de travail du runner était signalé modifié. Ces résultats sont une photographie diagnostique, pas une baseline propre et publiable.

## Protocole observé

- 3 warmups exclus, puis 3 exécutions effectives par implémentation.
- Processus frais, ordre d'exécution contrebalancé et seed 20261229.
- Médiane, MAD et intervalle bootstrap à 95 % calculé sur 4 000 rééchantillonnages.
- Hôte : Ubuntu 24.04, Linux 7.0.0-1020-azure, x86_64, 4 CPU visibles.
- Les intervalles sur trois observations sont très peu informatifs : ils ne remplacent pas une campagne de 31, 101 ou 501 répétitions.
- CPU et RSS proviennent de `wait4` pour le processus enfant direct.
- Énergie, allocations cumulées et octets copiés sont indisponibles et restent non mesurés.

## Résultats

Temps médians d'exécution en ms. Les intervalles entre parenthèses sont les IC bootstrap à 95 % en ms.

### sum_squares_3m

| Implémentation | Médiane (IC95 %) | CPU ms | RSS KiB |
|---|---:|---:|---:|
| Heaven | 4,781 (4,776–4,812) | 3,767 | 13 632 |
| C | 3,876 (3,789–3,885) | 3,175 | 13 636 |
| C++ | 2,648 (2,638–2,695) | 1,832 | 13 636 |
| Rust | 2,712 (2,641–2,725) | 2,110 | 13 636 |
| Zig | 2,669 (2,650–2,677) | 1,547 | 13 636 |
| Go | 6,075 (6,056–6,150) | 5,596 | 13 632 |

Travail déclaré : 3 000 000 termes, résultat exact `9000004500000500000`. Heaven utilise la récursion terminale ; C/Rust/Zig utilisent des boucles. Il s'agit d'une comparaison de stratégies, pas d'une comparaison à flot de contrôle identique.

### memory_touch_1m

| Implémentation | Médiane (IC95 %) | CPU ms | RSS KiB |
|---|---:|---:|---:|
| Heaven | 10,113 (10,095–10,169) | 9,254 | 13 704 |
| C | 8,177 (8,164–8,183) | 6,759 | 13 700 |
| C++ | 8,017 (6,968–8,042) | 6,703 | 13 704 |
| Rust | 8,109 (8,024–8,306) | 6,935 | 13 700 |
| Zig | 7,012 (6,986–7,020) | 6,027 | 13 700 |
| Go | 9,267 (9,119–9,378) | 10,134 | 13 700 |

Travail déclaré : allocation de 8 MiB, 1 000 000 écritures, 1 000 000 lectures, libération, résultat `499999500000`. Heaven emploie des fonctions récursives de remplissage/lecture, les références C/Rust/Zig des boucles. La comparaison est donc également une comparaison de stratégies.

### fib_recursive_30

| Implémentation | Médiane (IC95 %) | CPU ms | RSS KiB |
|---|---:|---:|---:|
| Heaven | 9,040 (9,019–9,042) | 8,371 | 13 748 |
| C | 4,774 (4,774–4,797) | 3,892 | 13 752 |
| C++ | 4,780 (4,778–4,781) | 3,886 | 13 752 |
| Rust | 5,804 (5,801–5,844) | 4,555 | 13 748 |
| Zig | 4,793 (4,771–4,800) | 4,036 | 13 748 |
| Go | 7,996 (7,899–8,035) | 8,046 | 13 748 |

Récurrence naïve non terminale identique `fib(n)=n` pour `n<2`, sinon `fib(n-1)+fib(n-2)`. C/Rust/Zig utilisent `noinline` pour conserver les appels récursifs. C'est la charge la plus proche d'une comparaison de stratégie alignée.

## Rapports de performance

| Charge | Heaven / C | Heaven / Zig |
|---|---:|---:|
| sum_squares_3m | 1,23× | 1,79× |
| memory_touch_1m | 1,24× | 1,44× |
| fib_recursive_30 | 1,89× | 1,89× |

Ces ratios décrivent uniquement ces fixtures, ce binaire et cet hôte. Ils ne constituent pas un classement universel des langages.

## Compilation et mémoire

Temps de build Heaven : 223,8 ms (sum), 233,6 ms (memory), 227,4 ms (fib). Le protocole ne prend qu'un échantillon de compilation par implémentation : valeurs exploratoires, non statistiquement comparables.

RSS Heaven : 13 632, 13 704 et 13 748 KiB. Ce sont des pics du processus enfant direct, pas les allocations cumulées.

## Diagnostic et décisions

### D1 — audit de la TCO backend existante

**Priorité P0 de diagnostic, pas de réimplémentation.** Le backend QBE contient déjà un prépass self-tail-call qui émet une boucle `jmp @b0` avec phi de paramètres ; le backend WASM émet `return_call` pour les tail-calls éligibles. La fusion SCC des récursions mutuelles est distincte et se trouve dans `src/core/mir.zig`.

Action : identifier les fixtures exactes, conserver les dumps MIR/QBE/WASM, confirmer que les chemins TCO sont utilisés, vérifier l'ordre d'évaluation et les arguments, puis mesurer boucle et récursion dans Heaven au même SHA. Aucun patch TCO supplémentaire n'est justifié avant cet audit.

### D2 — SCC creuses et itératives

**Priorité P0 compilateur.** La découverte SCC actuelle utilise Floyd-Warshall dense, O(V³) temps et O(V²) mémoire. Étudier une construction d'adjacence O(V+E), puis Kosaraju itératif O(V+E). Garder l'ancien calcul comme oracle jusqu'à équivalence exacte.

Validation : graphes générés et MIR réels, profondeur extrême, déterminisme, doublons, cycles, échec d'allocation, débordements, mesure séparée construction/SCC.

Issue : [#928](https://github.com/aziz-abouchi/heaven/issues/928).

### D3 — profilage QBE/Fibonacci

**Priorité P1.** Fibonacci est la charge la plus comparable et l'écart est de 1,89× face à C/Zig. Avant de modifier le backend, recueillir désassemblage, cycles, instructions, branches, cache misses, appels, spills et coût du prologue/épilogue. Vérifier la disponibilité réelle de `perf` et conserver les événements indisponibles comme null.

Suivi : [#638](https://github.com/aziz-abouchi/heaven/issues/638), [#899](https://github.com/aziz-abouchi/heaven/issues/899).

### D4 — mémoire

**Priorité P1.** Créer des variantes Heaven récursive et itérative, à données et résultat identiques. Isoler indexation, bounds checks, représentation, copies, allocations et localité. Ne pas attribuer l'écart à l'allocateur sans mesure.

### D5 — optimisations MIR certifiées

Conserver le constant folding opt-in tant que la sémantique exacte des décalages et les cas limites i64 ne sont pas comparés sur tous les moteurs. Un témoin local de réécriture n'est pas une preuve globale du programme.

Suivi : [#912](https://github.com/aziz-abouchi/heaven/pull/912), [#898](https://github.com/aziz-abouchi/heaven/issues/898).

## Autres axes de la roadmap

| Axe | Priorité et prochain incrément | Critère de sortie |
|---|---|---|
| A. Langage, Core, MIR, backend, self-hosting | TCO direct, SCC creuses, transfert du CLI et du parser | Parité différentielle et suppression démontrée du bootstrap remplacé |
| B. River, continuations, scheduler, acteurs | Frontière de capture, mailbox admission, supervision et budgets | Tests adversariaux de fairness, reprise, ownership et distribution |
| C. QTT et mémoire | Séparer multiplicité, ownership, borrow, régions et destruction | Vérification statique et tests de durée de vie |
| D. Hab, HKT/HIT | Référence stdlib et contrats des modules | API documentée, exemples exécutables, capacités explicites |
| E. Studio/HDE | DTO de preuve versionné, provenance et invalidation | Aucun statut certifié sans vérification kernel indépendante |
| F. Recherche, HoTT/Cubical, CAS, e-graphs, World Model | Formaliser les interfaces et les niveaux de maturité | Preuves du noyau, benchmarks, provenance et limites explicites |

## Chantiers documentaires connexes

- [#935](https://github.com/aziz-abouchi/heaven/issues/935) : rendre le livre v2 référence complète du langage et de la stdlib.
- [#936](https://github.com/aziz-abouchi/heaven/issues/936) : fixer les sémantiques de bord de `path.hvn` et éviter les copies de sous-chaînes répétées.
- [#925](https://github.com/aziz-abouchi/heaven/pull/925) : inventaire du self-hosting.
- [#927](https://github.com/aziz-abouchi/heaven/pull/927) : collections et chemins en Heaven.

## Actions GitHub et statut

Cette revue a été rattachée à l'état main observé le 2026-12-30. Les issues #928 et #929 décrivent les optimisations de compilateur ; elles ne signifient pas que les algorithmes ont déjà été implémentés. Les commentaires de suivi et les spécifications ne remplacent pas les tests.

La CI main run 5282 a conclu **success** après le benchmark. Le benchmark lui-même reste `dirty=true`; le statut CI vert ne corrige pas cette réserve de provenance.

## Suivi de la réserve de provenance

L'anomalie `dirty=true` est suivie dans [#938](https://github.com/aziz-abouchi/heaven/issues/938). Sa cause reste inconnue ; aucune hypothèse n'est élevée au rang de diagnostic. Une campagne propre devra produire `dirty=false` et conserver les preuves d'état de l'arbre.

## Mesures absentes

Énergie par processus, allocations, octets copiés, p95/p99 et profils détaillés du backend : **non mesurés dans cette campagne**. Ne pas interpréter une valeur absente comme zéro.


## Mise à jour diagnostique — artefact PR #939, 2026-12-30 14:45 UTC

Cette seconde extraction est postérieure à la revue mainline ci-dessus, mais elle provient du run PR #939 `52771778001` et du commit embarqué `8aeb325cd16dba3df3f7a1bfc63985669539d632`. Elle ne doit pas être présentée comme une mesure de main ni comme une comparaison avant/après de la PR : le JSON indique encore `environment.dirty=true`.

Protocole : 3 warmups exclus, 3 exécutions effectives, processus frais, ordre équilibré, 4 000 rééchantillonnages bootstrap à 95 %. Hôte Linux 7.0.0-1018-aws x86_64, 4 CPU visibles, Python 3.12.3.

Médianes d'exécution en ms :

| Charge | Heaven | C | C++ | Rust | Zig |
|---|---:|---:|---:|---:|---:|
| `sum_squares_3m` | 3,518 | 2,392 | 2,428 | 2,446 | 1,342 |
| `memory_touch_1m` | 6,667 | 5,698 | 5,552 | 5,766 | 4,472 |
| `fib_recursive_30` | 7,757 | 3,510 | 3,475 | 4,568 | 3,434 |

Ratios Heaven/C : 1,47×, 1,17×, 2,21×. Ratios Heaven/Zig : 2,62×, 1,49×, 2,26×. CPU médian Heaven : 2,575 ms, 5,466 ms, 6,597 ms. RSS maximal observé : 13 624, 13 704 et 13 752 KiB. Temps de build Heaven : 121, 124 et 125 ms. Énergie, allocations et octets copiés : `null`, donc non mesurés.

Les charges somme et mémoire opposent encore récursion Heaven et boucles de référence. Fibonacci reste le meilleur candidat au profilage de code généré. Les trois observations par implémentation ne suffisent pas à une conclusion statistique robuste. Ce résultat est un diagnostic supplémentaire, pas une baseline propre.

Le run CI exact du HEAD PR #939 a passé `static-contracts`, `vfs-manifest` et `build-and-test`. Cela valide le code de cette PR sur son HEAD, mais ne rend pas propre l'environnement du benchmark extrait.


## Campagne statistique propre #43, 2026-12-30 15:27 UTC

**Campagne terminée avec succès. Artefact admissible comme mesure propre du HEAD de branche PR, pas comme baseline de main.**

- Run : https://github.com/aziz-abouchi/heaven/actions/runs/52779721167 ; artefact 18252838003.
- HEAD mesuré : c51856d9563f8eb16199e54caa069cbf64e5aea2 ; arbre : 27a20180a3edca4fc3e88406641840973cdef79a.
- Manifeste SHA-256 : c539015b8baa04e10bc651dc91ae93c45e5142eceb793b85a3c77a839043794a.
- dirty_before=false, dirty_after=false ; les deux snapshots porcelain v2 sont vides.
- Hôte : Linux 7.0.0-1020-azure x86_64, 4 CPU visibles, Python 3.12.3.
- Protocole : 3 warmups exclus, 101 échantillons effectifs par implémentation, ordre randomisé, seed 43, 4 000 bootstrap resamples, IC 95 %.

Médianes d'exécution en millisecondes :

| Charge | Heaven | C | C++ | Rust | Zig | Go |
|---|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,6565 | 2,5910 | 2,6359 | 2,6116 | 2,5824 | 3,6538 |
| memory_touch_1m | 7,9495 | 5,8343 | 6,9487 | 5,8429 | 5,9282 | 6,9311 |
| fib_recursive_30 | 6,8414 | 3,6628 | 3,6670 | 4,7255 | 3,6620 | 5,7829 |

Java : 30,7610 / 37,4094 ms sur somme/mémoire ; JavaScript (Node.js) : 34,3745 / 45,1577 ms. Ces deux toolchains n'ont pas fourni Fibonacci dans ce manifeste.

IC bootstrap 95 % pour Heaven : somme 3,6456–3,7634 ms ; mémoire 7,9215–8,0709 ms ; Fibonacci 6,8380–6,8451 ms. CPU médian Heaven : 3,016 / 6,872 / 5,558 ms. RSS maximal médian : 14 076 / 14 652 / 15 140 KiB. Temps de build Heaven : 54,23 / 54,50 / 57,95 ms. Énergie, allocations et octets copiés restent null (non mesurés).

Ratios Heaven/C : 1,411× / 1,362× / 1,868×. Ratios Heaven/Zig : 1,416× / 1,341× / 1,868×. Les ratios sont descriptifs. sum_squares oppose récursion terminale Heaven à des références itératives ; memory_touch oppose aussi des modèles mémoire différents. Fibonacci est le workload le plus proche en stratégie, mais son résultat ne localise pas la cause dans le backend. Aucun gain d'optimisation n'est revendiqué.

### Décisions dérivées

1. Auditer les chemins TCO déjà présents : self-tail-call QBE, `return_call` WASM et fusion SCC mutuelle dans le MIR ; vérifier leur activation réelle dans les fixtures avant toute modification.
2. Créer une variante memory_touch itérative Heaven strictement équivalente, avec allocation, ordre d'accès, checksum et durée de vie identiques.
3. Profiler Fibonacci au niveau MIR/QBE/assembleur : appels, prologues/épilogues, spills, branches et ABI.
4. Mesurer SCC séparément comme coût de compilation en fonction de V et E ; ne pas lui attribuer les écarts d'exécution ci-dessus.
5. Conserver les métriques énergie/allocation/copies comme inconnues tant qu'elles ne sont pas instrumentées avec une portée attribuable.

La campagne est propre pour le commit de branche cité. La CI PR exacte (run 52779721350) était encore en cours lors de la publication de cet addendum ; validation du code et admissibilité de la mesure sont deux statuts distincts.


## Rectification après audit du lowering TCO (2026-12-30)

L'audit confirme que la TCO n'est pas une fonctionnalité à implémenter depuis zéro : `src/backend/mir_qbe.zig` détecte les self-tail-calls et émet une boucle QBE (`jmp @b0`/phi de paramètres), tandis que `src/backend/mir_wat.zig` détecte les tail-calls éligibles et émet `return_call`. La découverte et la fusion de SCC mutuellement récursives se trouvent, elles, dans `src/core/mir.zig`. `docs/BACKENDS.md` décrit ces chemins.

La recommandation antérieure « ajouter le lowering self-tail-call » est donc retirée. Le chantier #929 doit être recentré sur l'audit de couverture et la preuve que les fixtures GREEN & FAST empruntent réellement le chemin TCO attendu. Il faut conserver des dumps MIR avant/après, vérifier les backedges et la préservation des arguments/effets, puis mesurer une variante Heaven itérative et une variante récursive sur le même commit. Le gap mesuré ne peut pas être imputé à l'absence de TCO.

L'audit confirme aussi que `findTailSCCs` utilise toujours une matrice dense `n*n` et Floyd-Warshall. Le ticket #928 propose une découverte sparse en O(V+E), mais sa priorité doit être arbitrée par un benchmark de compilation sur plusieurs tailles V/E : le commentaire actuel du code indique un usage visé inférieur à 100 fonctions. Aucun gain n'est donc présumé.

Le Typer demeure un risque de correction séparé : les règles placeholder et l'unification permissive décrites dans #889, ainsi que le cache indexé uniquement par ID de nœud décrit dans #907, doivent être traités avant de promouvoir les résultats de typage comme garanties HM.


## Campagne #44 interrompue (2026-12-30 15:36 UTC)

- Run : `52781587801`, HEAD initial `78f02332bb09fc30493969d6ac1f4f218aaf0472`.
- Le bootstrap natif a commencé : installation des dépendances, compilation de QBE 1.3, compilation native Heaven et plusieurs tests ont été exécutés.
- L'opération a été annulée pendant l'étape de génération documentaire (`docgen`) ; le job a ensuite marqué l'étape benchmark comme ignorée.
- Artefact `18254166125` : uniquement `host.txt` (1 546 octets), sans JSON/CSV de mesures.
- Hôte observé : Linux 7.0.0-1018-aws, Intel Xeon 6975P-C, 4 CPU visibles. Ces métadonnées ne sont pas un résultat de benchmark.
- CI associée `52781587840` : `static-contracts` et `vfs-manifest` ont réussi ; `build-and-test` a été annulé pendant `Prepare vendor + build`.

Conclusion : aucune mesure #44 n'est admissible. Le log indique une annulation, mais n'établit pas sa cause racine ; ne pas l'attribuer à un défaut de code ou à une limite de temps sans preuve. La campagne #43 reste le dernier jeu statistique complet disponible. Une nouvelle exécution doit partir d'un HEAD exact et être observée jusqu'à la fin du bootstrap, de la mesure et de l'upload.


## Correctif du workflow de campagne (proposé)

L'audit du workflow sur la branche PR a trouvé deux écarts de contrat : l'option `--require-clean-tree` existait dans `bench/compare/run.py`, mais n'était pas passée par `.github/workflows/benchmark-campaign.yml` ; et `cancel-in-progress: true` pouvait interrompre une campagne longue lors d'un nouveau déclenchement dans le même groupe de concurrence. Le workflow a été corrigé pour activer le contrôle strict et préserver une campagne déjà démarrée. La validation reste en attente du run exact ; aucun résultat n'est présumé.


## Addendum — campagne statistique propre #52

La campagne #52 a depuis terminé avec succès : 101 échantillons effectifs par implémentation, snapshots Git avant/après vides, sur le commit d'intégration synthétique 2f1957d36ca3bed96d414c90e7a3bb2857843bec. Le commit d'intégration porte un identifiant distinct du commit squash de main, mais son tree SHA est identique à celui du HEAD main 17849ed090d7b30b1d7058230752c1e84fa89b2e (a10de8cebc99a3bfaaa9a645190f1c9acd2f11ca) : le contenu source mesuré correspond exactement à l'arbre main actuel. Le rapport détaillé, les médianes, intervalles, ratios, provenance et limites sont publiés dans [le rapport de campagne #52](green-fast-2026-12-30-campaign-52.md).

Cette mise à jour ne transforme pas les résultats en comparaison appariée avec #43 et ne revendique aucun gain du prototype QBE #947. Énergie par processus, allocations et octets copiés restent non mesurés.


## Campagne #62 — prototype QBE inline

La campagne #62 a terminé avec 101 mesures effectives, dirty=false avant/après, et des captures IL/assembleur/binaire. Les callsites memory_touch n'appellent plus les helpers mémoire. Les résultats, le codegen, les limites de comparabilité avec #52 et la réserve de checksum toolchain sont documentés dans [le rapport #62](green-fast-2026-12-30-campaign-62-qbe-prototype.md). Aucun gain n'est revendiqué sans A/B apparié.
