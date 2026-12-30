# Décisions d'optimisation GREEN & FAST — 2026-12-30

## Statut

Document de coordination et de décision. Les propositions ci-dessous ne décrivent pas des transformations déjà livrées. Référence de mesure : [rapport benchmark](../benchmarks/green-fast-2026-12-30.md). Livre : [interlude de mesure et d'optimisation](../book/src-v2/interlude-green-fast-2026-12-30.md).

## Base de mesure

HEAD main observé : `1c71cbabf8dbfb48036f7d341674a9f8cf6a3d97`. Artefact smoke `18248456555`, run `52765271364`, 3 warmups exclus et 3 répétitions effectives, 4 000 bootstrap resamples. Le rapport source déclare `environment.dirty=true`. Il est diagnostic, non baseline propre. CI run 5282 a ensuite conclu success. Le statut CI ne change pas la réserve de propreté de l'artefact.

Médianes Heaven : somme 4,781 ms, mémoire 10,113 ms, Fibonacci 9,040 ms. Ratios Heaven/C : 1,23×, 1,24×, 1,89×. Ratios Heaven/Zig : 1,79×, 1,44×, 1,89×. Les deux premiers workloads opposent des stratégies de contrôle différentes ; Fibonacci est le plus proche d'une comparaison alignée.

## Décisions

### OPT-001 — TCO direct vers backedge MIR

- Statut : **proposé, issue ouverte #929**.
- Périmètre initial : appel direct à soi-même, position terminale, arité/types identiques.
- Précondition : évaluer tous les arguments selon l'ordre actuel avant de réaffecter les paramètres.
- Exclusions : frontières handler/effect/continuation, captures ou contextes dont la préservation n'est pas établie.
- Validation : tests positifs/négatifs, MIR avant/après, témoin de transformation, interpréteur/MIR/QBE/WASM différentiels, CFG/SSA, grande itération et stack-safety.
- Mesure : comparer variantes boucle et récursion dans Heaven, compilation et exécution séparées.
- Risque : changement de sémantique des effets, de l'ordre d'évaluation, des traces ou de la gestion des budgets.

### OPT-002 — SCC sparse itératif

- Statut : **proposé, issue ouverte #928**.
- Remplacement envisagé : graphe d'adjacence O(V+E), Kosaraju itératif O(V+E).
- Conserver Floyd-Warshall comme oracle de test jusqu'à équivalence exacte.
- Exiger ordre déterministe, arithmétique de capacité vérifiée, échec d'allocation géré et limites de ressources.
- Mesurer séparément construction du graphe et calcul SCC, sur graphes creux/denses et tailles croissantes.
- Risque : changer la politique des singletons ou des appels admissibles, ou confondre découverte SCC et validité de fusion.

### OPT-003 — Profilage QBE/native

- Statut : **diagnostic demandé, pas de cause démontrée**.
- Cible prioritaire : Fibonacci, plus comparable entre langages.
- Collecter désassemblage, cycles, instructions, branches, cache misses, spills et coût d'appel lorsque disponibles.
- Toute métrique indisponible reste null ; ne pas assimiler compteurs matériels et attribution par processus.

### OPT-004 — Mémoire et parcours

- Statut : **hypothèse à tester**.
- Ajouter des variantes récursive/itérative Heaven sur données identiques.
- Isoler indexation, checks, représentation, allocation, copie et localité.
- Ne pas attribuer l'écart à une cause unique sans expérience contrôlée.

### OPT-005 — Constant folding

- Statut : **opt-in dans PR #912**.
- Maintenir désactivé par défaut jusqu'à vérification des opérations i64, notamment décalages et cas limites, dans interpréteur, certificat, QBE et WASM.
- Un témoin local de réécriture ne constitue pas une preuve whole-program.

## Axes roadmap

| Axe | Contrat transversal | Prochain point de contrôle |
|---|---|---|
| Langage/Core/MIR/self-hosting | sémantique, provenance, parité, coût de bootstrap | TCO, SCC, inventaire de transfert |
| River/runtime | continuations, ownership, budgets, supervision | capture/resume, mailbox linearization, fairness |
| QTT/mémoire | multiplicité distincte de l'ownership et des régions | tests durée de vie, transferts et destruction |
| Hab/HKT/HIT | API typée, capacités, exemples testés | référence stdlib, contrats list/path |
| Studio/HDE | certification kernel-only, DTO versionné | provenance et invalidation de preuve |
| Recherche/HoTT/Cubical/CAS/e-graphs/World Model | statut épistémique et confiance explicites | noyau, calcul cubique, préservation de preuve |

## Publication et promotion

Une optimisation ne passe de proposée à implémentée qu'avec un patch et des tests. Elle ne passe à validée que lorsque les tests et le différentiel passent sur le SHA exact. Elle ne passe à prouvée que si un argument formel ou certificat vérifié couvre effectivement le périmètre revendiqué. Elle ne passe à optimisée qu'après campagne appariée reproductible et publication des échantillons, intervalles et limites.

### OPT-006 — Provenance benchmark clean-tree

- Statut : **issue ouverte #938**.
- Observation : l'artefact mainline #18248456555 est SHA-concordant mais indique `environment.dirty=true`.
- Cause : inconnue ; ne pas l'attribuer sans inspection du workflow et des chemins modifiés.
- Action : capturer le statut tracked/untracked avant/après, enregistrer les chemins, distinguer les sorties ignorées, et rendre non publiable toute campagne dirty tout en autorisant un smoke diagnostique étiqueté.
- Promotion : baseline propre uniquement si `dirty=false`, arbre/fixtures identifiés et CI exacte verte.


### OPT-013, séparer baseline propre, smoke diagnostique et campagne de branche

- Statut : règle de publication adoptée pour les prochains rapports ; aucune nouvelle mesure promue.
- Main courant observé : ab5431759d504acd408d2c6ce7aa430b89fa5236 (merge #943). La CI complète était encore en cours au contrôle ; le déploiement Book/WASM REPL était réussi.
- Campagne #43 : propre mais exécutée sur le commit de branche c51856d9563f8eb16199e54caa069cbf64e5aea2, donc non représentative du HEAD main courant.
- Campagne #52 : lancée sur le HEAD de PR 88bef2e0609eabdff1213200155abf411bd5abf0 ; bootstrap natif en cours, mesures non démarrées au dernier contrôle.
- Le smoke mainline dirty à trois répétitions reste un diagnostic, jamais une baseline propre.
- Action : déclencher une campagne sur un HEAD aligné avec main, exiger --require-clean-tree, inspecter l'artefact brut et publier les SHA de code, arbre, fixtures et toolchains.
- Interdiction : aucune comparaison avant/après entre la campagne #43 et un nouveau patch ne doit être décrite comme appariée, car les commits et potentiellement les environnements diffèrent.


### OPT-014 — Campagne clean-tree #52 sur l'arbre d'intégration PR #944

- Statut : **mesure propre terminée et artefact inspecté ; pas une baseline main seule**.
- Run 52783549321, artefact 18253804938, archive SHA-256 ce810a37a9be37dce090e9c2fdb0ab3a584707f62661fd7edd94c1ef8511673f.
- HEAD PR 88bef2e0609eabdff1213200155abf411bd5abf0 ; commit de fusion mesuré 2f1957d36ca3bed96d414c90e7a3bb2857843bec ; base main ab5431759d504acd408d2c6ce7aa430b89fa5236.
- Arbre a10de8cebc99a3bfaaa9a645190f1c9acd2f11ca ; dirty_before=false, dirty_after=false ; snapshots porcelain v2 vides.
- 101 échantillons effectifs, 3 warmups, seed 52, ordre équilibré, 4 000 bootstrap, IC 95 % ; sorties attendues validées.
- Médianes Heaven : somme 3,4854 ms, mémoire 6,7181 ms, Fibonacci 7,7543 ms. Ratios Heaven/C : 1,407×, 1,439×, 2,194×. Ratios Heaven/Zig : 2,430×, 1,464×, 2,215×.
- Décisions : profiler Fibonacci avant modification backend ; ajouter une comparaison récursive/itérative équivalente pour memory_touch et sum_squares ; mesurer SCC comme coût de compilation séparé ; maintenir la soundness du Typer en P0.
- Limites : commits et hôtes différents de #43, donc pas de comparaison appariée ; énergie, allocations, octets copiés non mesurés ; les stratégies de somme/mémoire ne sont pas strictement identiques.
- Promotion : résultat propre pour le commit de fusion cité, jamais comme baseline du main seul. Aucun gain d'optimisation revendiqué.


### OPT-015 — Lower indexed i64 memory intrinsics inline in QBE

- Statut : **hypothèse statique ouverte, issue #946 ; aucun patch ni gain mesuré**.
- Observation : `memory_touch.hvn` effectue 1 M de `poke_int64` et 1 M de `peek_int64`. `src/core/mir/compile.zig` les transforme en `.extern_call`. `src/backend/mir_qbe.zig::emitInstr` émet un appel externe pour chaque opération ; le module définit des helpers qui calculent `index * 8` puis exécutent `loadl` / `storel`.
- Hypothèse : une émission inline ciblée de l'adresse et du load/store peut supprimer jusqu'à 2 M appels helpers dans cette fixture. Il faut d'abord vérifier l'IL QBE et l'assembleur ; l'optimiseur peut modifier le coût effectif.
- Alternative préférée : spécialisation étroite de `__peek_int64` / `__poke_int64` dans l'émetteur QBE, plutôt qu'un inlining MIR générique.
- Garde-fous : conserver ordre d'évaluation, index en éléments, arithmétique 64 bits, alignement, comportement des pointeurs et résultat unité ; différentiels interpréteur/MIR/QBE/WASM.
- Validation : tests d'émission, IL/assembleur avant/après, campagne AB/BA sur même SHA/hôte, sortie identique, échantillons bruts et IC apparié. Énergie/allocation/copies restent null si non attribuables.
- Risques : divergence de sémantique mémoire ou de backend. Aucune promotion avant CI exacte et mesure appariée.
