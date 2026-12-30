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

### D1 — récursion terminale vers boucle MIR

**Priorité P0.** Les charges somme et mémoire opposent une récursion Heaven à des boucles natives. Ajouter une transformation limitée aux appels directs en position terminale, avec mêmes arité/types, ordre d'évaluation préservé, et refus par défaut aux frontières d'effets/handlers, captures ou continuations non démontrées sûres.

Validation : MIR avant/après, preuve témoin de transformation, interpréteur/MIR/QBE/WASM différentiels, validation CFG/SSA, grande itération sans croissance de pile, campagnes appariées boucle/récursion.

Issue : [#929](https://github.com/aziz-abouchi/heaven/issues/929).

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


## Rafraîchissement du statut, HEAD main ab5431759d504acd408d2c6ce7aa430b89fa5236

Ce point de contrôle évite de confondre les campagnes exécutées sur des arbres différents.

- Main a avancé jusqu'à ab5431759d504acd408d2c6ce7aa430b89fa5236 avec le merge de la tranche E2E Studio (#943). Le déploiement Book/WASM REPL associé a réussi ; la CI complète de ce commit était encore en cours lors de cette revue.
- La campagne statistique propre #43 reste disponible sur le commit de branche c51856d9563f8eb16199e54caa069cbf64e5aea2, pas sur main. Ses 101 échantillons effectifs et ses ratios ne doivent pas être présentés comme une mesure du HEAD main.
- La campagne #52 de la PR #944 est attachée au HEAD de PR 88bef2e0609eabdff1213200155abf411bd5abf0, antérieur au merge #943. Lors du dernier contrôle, le bootstrap natif Heaven/QBE était encore en cours et l'étape de mesure n'avait pas démarré. Aucun artefact statistique #52 n'était disponible.
- Le dernier smoke mainline documenté dans cette page reste diagnostique (dirty=true, trois répétitions effectives). Il ne devient pas une baseline propre par le seul fait que sa CI a réussi.

### Règle de promotion

Ne comparer une optimisation qu'à une baseline construite avec le même commit de référence, mêmes workloads, toolchains identifiées, protocole apparié et état propre. Si le bootstrap ou la campagne est annulé, conserver l'événement comme incident de campagne sans inventer de cause ni de résultat. Les mesures manquantes restent null.


## Campagne statistique propre #52, 2026-12-30 15:49 UTC

**Run terminé avec succès ; artefact inspecté ; arbre propre avant et après.** Cette campagne mesure l'arbre d'intégration de la PR #944, pas main seul.

- Run : https://github.com/aziz-abouchi/heaven/actions/runs/52783549321 ; artefact : 18253804938.
- HEAD de PR : 88bef2e0609eabdff1213200155abf411bd5abf0.
- Commit de fusion mesuré : 2f1957d36ca3bed96d414c90e7a3bb2857843bec, fusion de ce HEAD dans main ab5431759d504acd408d2c6ce7aa430b89fa5236.
- SHA de l'arbre mesuré : a10de8cebc99a3bfaaa9a645190f1c9acd2f11ca.
- dirty_before=false, dirty_after=false ; snapshots Git porcelain v2 avant/après vides.
- Manifeste SHA-256 : c539015b8baa04e10bc651dc91ae93c45e5142eceb793b85a3c77a839043794a.
- Archive SHA-256 : ce810a37a9be37dce090e9c2fdb0ab3a584707f62661fd7edd94c1ef8511673f.
- Hôte : Linux 7.0.0-1018-aws, Intel Xeon 6975P-C, 4 CPU visibles, Python 3.12.3.
- Protocole : 3 warmups exclus, 101 échantillons effectifs par implémentation, ordre équilibré/cyclique, seed 52, 4 000 bootstrap resamples, IC 95 %. Toutes les sorties attendues correspondent.
- Les implémentations Java et Node.js n'ont pas de résultat Fibonacci dans ce manifeste.

Médianes d'exécution en millisecondes :

| Charge | Heaven | C | C++ | Rust | Zig | Go |
|---|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,4854 | 2,4776 | 2,4639 | 2,4795 | 1,4342 | 3,4958 |
| memory_touch_1m | 6,7181 | 4,6679 | 5,5425 | 5,5894 | 4,5904 | 5,5972 |
| fib_recursive_30 | 7,7543 | 3,5345 | 3,5272 | 4,6121 | 3,5002 | 5,6737 |

Java : 27,5741 ms (somme), 32,4554 ms (mémoire). Node.js : 40,9906 ms (somme), 48,3497 ms (mémoire).

IC bootstrap 95 % Heaven :
- somme : 3,4791–3,4971 ms ;
- mémoire : 6,6714–6,7538 ms ;
- Fibonacci : 7,7340–7,7916 ms.

Ratios Heaven/C : 1,407× / 1,439× / 2,194×.
Ratios Heaven/Zig : 2,430× / 1,464× / 2,215×.
Ratios Heaven/Go : 0,997× / 1,200× / 1,367×.

CPU médian Heaven : 2,670 / 5,715 / 6,560 ms.
RSS maximal médian Heaven : 14 044 / 14 632 / 15 112 KiB.
Build Heaven : 40,02 / 40,36 / 39,00 ms.
p95 mur Heaven : 3,5764 / 7,8427 / 7,8255 ms.
Énergie, nombre d'allocations, octets alloués et copiés : null, donc non mesurés.

### Interprétation et limites

- Somme : Heaven est proche de Go sur cette charge (IC qui se recouvrent), mais derrière C/C++/Rust et surtout Zig. La stratégie de contrôle n'est pas identique entre implémentations ; le classement reste descriptif.
- Mémoire : Heaven est 1,44× plus lent que C et 1,46× que Zig. Les modèles mémoire et stratégies d'accès diffèrent ; ce résultat ne désigne pas encore l'allocateur ou les bounds checks comme cause.
- Fibonacci : écart le plus net et stratégie récursive plus proche entre implémentations ; priorité au profilage du code QBE généré (appels, branches, spills, prologue/épilogue, ABI). Il n'est pas terminal, donc le lowering self-tail-call n'explique pas directement ce cas.
- Comparaison #43/#52 : ne pas interpréter la variation comme un gain ou une régression. Les campagnes ont des commits et hôtes différents ; elles ne sont pas appariées.

### Actions d'optimisation dérivées

1. **Fibonacci, P0 investigation** : capturer le QBE et l'assembleur, profiler les instructions/appels/branches/spills, comparer à C et Zig avec outils identifiés. Ne modifier le backend qu'après attribution.
2. **memory_touch, P1** : ajouter une variante itérative Heaven strictement équivalente à la récursive, mêmes données, ordre d'accès, allocation et checksum ; comparer les deux dans le même binaire/protocole.
3. **sum_squares, P1** : conserver le comparatif avec Go et ajouter une variante de boucle Heaven ; inspecter le chemin TCO déjà présent dans QBE avant toute nouvelle transformation.
4. **SCC, P2 compilation** : mesurer V/E, temps de construction et temps SCC séparément ; l'optimisation sparse reste conditionnée par le coût réel.
5. **Typer, P0 correction** : maintenir #889/#907 prioritaires ; aucun tuning de cache avant correction de la soundness et des règles d'environnement.

Cette campagne fournit une nouvelle mesure propre de l'arbre d'intégration PR #944. Elle ne constitue pas une baseline main seule, et aucune amélioration de performance n'est revendiquée.


## Nouvelle piste statique issue de l'inspection du lowering mémoire (#946)

Le fixture Heaven `memory_touch.hvn` appelle `poke_int64` pour chaque écriture et `peek_int64` pour chaque lecture. Le compilateur MIR transforme ces opérations en `.extern_call`; l'émetteur QBE génère un `call $__poke_int64` ou `call $__peek_int64`. Les helpers QBE font chacun le calcul d'adresse et le store/load. Le workload contient donc jusqu'à deux millions d'appels helpers dans son chemin source/généré.

C'est un **candidat statique**, non une mesure de coût machine : l'IL final, l'assembleur et le profil doivent confirmer si ces appels persistent et sont significatifs. Issue [#946](https://github.com/aziz-abouchi/heaven/issues/946) : étudier une spécialisation inline limitée à ces deux intrinsics, préserver l'ordre d'évaluation et les règles mémoire, tester les quatre moteurs, puis lancer une campagne AB/BA appariée. Aucun gain n'est revendiqué à ce stade.
