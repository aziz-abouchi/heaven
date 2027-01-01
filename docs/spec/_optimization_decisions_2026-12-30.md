# Décisions d'optimisation GREEN & FAST — 2026-12-30

## Statut

Document de coordination et de décision. Les propositions ci-dessous ne décrivent pas des transformations déjà livrées. Référence de mesure : [rapport benchmark](../benchmarks/green-fast-2026-12-30.md). Livre : [interlude de mesure et d'optimisation](../book/src-v2/interlude-green-fast-2026-12-30.md).

## Base de mesure

HEAD main observé : `1c71cbabf8dbfb48036f7d341674a9f8cf6a3d97`. Artefact smoke `18248456555`, run `52765271364`, 3 warmups exclus et 3 répétitions effectives, 4 000 bootstrap resamples. Le rapport source déclare `environment.dirty=true`. Il est diagnostic, non baseline propre. CI run 5282 a ensuite conclu success. Le statut CI ne change pas la réserve de propreté de l'artefact.

Médianes Heaven : somme 4,781 ms, mémoire 10,113 ms, Fibonacci 9,040 ms. Ratios Heaven/C : 1,23×, 1,24×, 1,89×. Ratios Heaven/Zig : 1,79×, 1,44×, 1,89×. Les deux premiers workloads opposent des stratégies de contrôle différentes ; Fibonacci est le plus proche d'une comparaison alignée.

## Décisions

### OPT-001 — Audit de la TCO backend existante

- Statut : **mécanismes existants ; couverture des fixtures à vérifier**.
- Observation : `src/backend/mir_qbe.zig` détecte les self-tail-calls et émet une boucle QBE ; `src/backend/mir_wat.zig` émet `return_call` pour les tail-calls éligibles.
- La fusion des SCC mutuellement récursives est déjà implémentée dans `src/core/mir.zig` via `findTailSCCs`/`fuseTailSCCs`, puis utilisée pour la TCO QBE. Elle ne doit pas être décrite comme une simple détection backend.
- Décision : ne pas ajouter une seconde TCO. Vérifier les dumps MIR/QBE/WASM des workloads, l'ordre d'évaluation, les registres de paramètres, les effets/handlers et les continuations.
- Mesure : comparer boucle et récursion Heaven strictement équivalentes au même SHA ; profiler Fibonacci séparément car il n'est pas terminal.
- Correctif de code : uniquement si un cas manquant ou une divergence est démontré.

### OPT-002 — SCC sparse itératif

- Statut : **implémenté dans la branche de resynchronisation #1119 ; validation CI exacte et mesures A/B encore requises**.
- Remplacement : listes d'adjacence avant/arrière et Kosaraju itératif ; la matrice booléenne dense et la fermeture transitive O(V³) sont supprimées de ce chemin.
- Complexité annoncée par le code : O(B + V log V + E) en temps attendu et O(V + E) en espace, avec B blocs MIR inspectés. La construction du graphe inspecte chaque bloc une fois ; le coût du HashMap est attendu, pas une borne déterministe worst-case.
- Tests ajoutés : oracle Floyd-Warshall indépendant, graphes générés, cycles disjoints, doublons, cibles absentes, déterminisme et chaîne acyclique de 1 024 sommets.
- Risque résiduel : confirmer que l'extraction des arêtes conserve exactement la règle historique de hasTailCallTo, notamment les terminaisons via bloc phi-pur ; les tests différentiels et l'oracle doivent rester actifs.
- Mesure : aucun gain de temps de compilation ou de mémoire n'est encore revendiqué. Mesurer séparément construction du graphe et calcul SCC, sur graphes creux/denses et tailles croissantes ; comparer à l'ancien chemin sur le même hôte et au même SHA de référence.
- Promotion : ne pas supprimer l'oracle indépendant avant une période de validation ; ne pas assimiler la meilleure complexité asymptotique à un gain mesuré.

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


### OPT-007 — Garde-fou de provenance avant/après campagne

- Statut : **patch proposé dans `fix/benchmark-clean-tree-provenance`, CI à exécuter**.
- Observation : le runner ne capturait que `git status --porcelain` au début, sous forme d'un booléen ; il ne conservait ni les chemins modifiés ni l'état post-build/post-exécution.
- Changement proposé : capturer `git status --porcelain=v2 --untracked-files=all` avant et après les mesures, conserver les lignes brutes, représenter l'indisponibilité de Git par `null`, et agréger `dirty` en état tri-valué. Ajouter `--require-clean-tree` au workflow statistique.
- Effet attendu : empêcher qu'une campagne sale ou dont la provenance est inconnue soit promue comme baseline ; conserver les chemins qui expliquent le diagnostic.
- Risque : des fichiers générés non ignorés peuvent rendre le workflow rouge. Le workflow doit restaurer explicitement les fichiers de statut générés avant le contrôle final, sans effacer des modifications sources.
- Validation requise : tests unitaires du statut tri-valué, test du refus avant campagne, test du refus après mutation, CI exacte et run propre produisant `dirty=false`.
- Aucun gain de performance d'exécution n'est attendu : il s'agit d'une amélioration de l'intégrité expérimentale.


### OPT-008 — Première campagne statistique clean-tree #43

- Statut : mesure propre terminée sur le HEAD PR c51856d9563f8eb16199e54caa069cbf64e5aea2 ; validation CI exacte encore distincte.
- Protocole : 101 échantillons, 3 warmups, ordre randomisé, 4 000 bootstrap resamples, IC 95 % ; dirty=false avant et après.
- Observations : Heaven/C = 1,411× somme, 1,362× mémoire, 1,868× Fibonacci ; détails et intervalles dans le rapport de benchmarks.
- Décision : TCO self-tail-call, variante mémoire strictement équivalente, profilage Fibonacci. SCC est un chantier de compilation séparé.
- Limites : les deux premières charges ne sont pas alignées sur la stratégie ; énergie, allocations et octets copiés non mesurés. Pas de causalité ni de gain attribué.
- Promotion : ne pas appeler cet artefact « baseline main » ; il décrit le commit PR et son arbre exact.


### OPT-009 — Audit de la TCO existante et attribution du benchmark

- Statut : **audit du code effectué ; tests exacts des fixtures et campagne comparative à exécuter**.
- Observation : les backends `src/backend/mir_qbe.zig` et `src/backend/mir_wat.zig` contiennent déjà des prépasses TCO pour les appels terminaux éligibles. `src/core/mir.zig` contient séparément `findTailSCCs` et `fuseTailSCCs` pour la fusion de SCC mutuellement récursives. `docs/BACKENDS.md` documente ces mécanismes et leurs limites.
- Correction : OPT-001 ne doit plus être interprété comme une fonctionnalité absente. L'issue #929 est à réorienter vers l'audit de couverture, la vérification des MIR émis et la mesure de variantes sémantiquement alignées.
- Hypothèse à tester : une part de l'écart de `sum_squares` et `memory_touch` peut provenir d'autres coûts du pipeline MIR/QBE ou de différences de charge, mais aucune cause n'est établie.
- Validation requise : dumps MIR, confirmation du backedge/chemin TCO, parité interpréteur/MIR/QBE/WASM, mesure boucle/récursion dans Heaven au même SHA.
- Séparation : #928 reste pertinent, car la découverte SCC est encore dense O(V²) mémoire et O(V³) temps. Cette complexité affecte la compilation, pas directement le temps d'exécution des fixtures.

### OPT-010 — Priorité de correction du Typer

- Statut : **risque de correction ouvert, #889 et #907**.
- Observation : les règles placeholder et l'unification permissive ne démontrent pas les contraintes HM ; le cache `inferred` est indexé uniquement par ID de nœud alors que `type_env` et `subst` changent pendant l'inférence.
- Décision : ne pas optimiser le cache avant d'avoir défini la sémantique des environnements, scopes, substitutions et généralisations. En priorité, faire échouer explicitement les cas non pris en charge et propager toutes les erreurs d'allocation/unification.
- Validation : tests négatifs, scopes/ombrage, réutilisation d'ID de nœud, occurs-check, OOM injecté et cohérence AST/Core/MIR.
- Aucun gain de performance n'est revendiqué.


### OPT-011 — Campagne #44 annulée avant mesure

- Statut : **annulée, aucune donnée de performance**.
- Run `52781587801`, HEAD `78f02332bb09fc30493969d6ac1f4f218aaf0472`.
- Le bootstrap a compilé QBE, compilé Heaven et exécuté plusieurs tests, puis l'opération a été annulée pendant `docgen`. Le step de mesure est resté skipped.
- Artefact `18254166125` ne contient que les métadonnées hôte, pas de données de mesure.
- Le run CI `52781587840` a réussi `static-contracts` et `vfs-manifest`, mais `build-and-test` a été annulé.
- Cause racine de l'annulation : **inconnue**. Ne pas conclure à un timeout ou à une régression sans logs supplémentaires.
- Décision : ne promouvoir aucun chiffre #44 ; conserver #43 comme dernière campagne statistique complète ; investiguer la politique d'annulation/concurrence et relancer sur un HEAD stable.


### OPT-012 — Exécution fiable des campagnes statistiques longues

- Statut : **correctif workflow proposé, CI à valider**.
- Observation : le workflow de campagne déclarait `workflow_dispatch` et un seuil clean-tree dans le runner, mais son invocation ne transmettait pas `--require-clean-tree`. Le contrat documenté n'était donc pas effectivement activé par ce workflow.
- Observation : `concurrency.cancel-in-progress: true` autorisait l'annulation d'une campagne longue lorsqu'une nouvelle exécution du même groupe était déclenchée.
- Correction : transmettre explicitement `--require-clean-tree` et désactiver l'annulation d'une exécution déjà en cours. Les campagnes en attente peuvent encore être remplacées selon les règles GitHub Actions ; éviter les déclenchements concurrents inutiles.
- Validation requise : run complet, artefact JSON/CSV, `dirty=false` avant/après, HEAD exact et CI verte. Un run annulé n'est jamais un résultat de mesure.
- Aucun gain de performance applicative n'est revendiqué.


### OPT-018 — Audit campagne GREEN & FAST #96

- Statut : **campagne complète auditée ; aucun gain causal démontré**.
- Artefact 18260838708, SHA-256 archive `37765d4c6b3fee73e326d0177c83bc0171b01800f9b51ccfd0f4d4810c3ed504`, run 52800261984.
- Commit/tree mesurés : `80da898509a809244da9b93338e04a2d2c2d461d` / `10a91b52a6d7ea1bcd6229de2ad68d5b82018bbd`. Tree clean avant/après ; 101 mesures effectives ; sorties conformes.
- Heaven/C : somme 1,794× ; mémoire 1,153× ; Fibonacci 1,669×.
- QBE 1.3, binaire identifié ; hashes des captures SSA, assembleur, binaire, désassemblage et toolchain validés.
- Observation : memory_touch n'appelle plus les helpers peek/poke dans le SSA capturé. Hypothèse : suppression de l'indirection peut aider ; la mesure #96 seule n'isole pas cette variable.
- Limites : #96 Azure contre #86 AWS, stratégies d'algorithme différentes sur somme et mémoire, énergie/allocations/copies non mesurées.
- Gate : A/B apparié AB/BA sur même hôte, mêmes entrées et mêmes binaires hors lowering, au moins 101 paires et bootstrap des deltas ; voir #946. Profilage Fibonacci séparé ; variantes alignées suivies dans #926.


### OPT-020 — Contrat d'exécution de la TCO WASM

- Statut : **test de régression ajouté ; validation CI exacte en attente**.
- Le backend WAT avait un test d'émission général, mais aucun test isolé ne démontrait qu'un self-tail-call était effectivement abaissé en `return_call` et exécuté avec une profondeur importante.
- Une fixture MIR dédiée construit `f42(n) = if n == 0 then 42 else f42(n - 1)`, appelle `f42(100000)`, vérifie qu'un unique `return_call $f42` est émis et qu'un unique appel ordinaire reste au point d'entrée.
- Le test exécute ensuite le WAT avec Wasmtime et vérifie le résultat exact. Si Wasmtime est absent, le test suit la convention existante `SkipZigTest` et est marqué comme ignoré ; ses assertions d'émission ont toutefois été exécutées avant l'appel à Wasmtime.
- Ce test couvre le self-tail-call WASM. Il ne prouve pas encore la parité complète des SCC mutuellement récursives, les cas d'effets/handlers, ni l'équivalence de toutes les formes de CFG.
- Aucun gain de performance n'est revendiqué : le but est de verrouiller la sémantique et l'utilisation réelle de `return_call`.


### OPT-021 — Suppression des locals WASM TCO inutilisés

- Statut : **optimisation implémentée dans la PR #979 ; CI exacte en attente**.
- L'émetteur WAT déclarait huit locals i64 supplémentaires par fonction au motif de temporaires TCO.
- L'abaissement actuel de la TCO émet directement les arguments via les locals de registres existants et ne lit ni n'écrit ces huit locals.
- Les déclarations mortes ont été supprimées. Le test de self-tail-call vérifie désormais le nombre exact de locals de registres attendus à partir des compteurs MIR, en plus de vérifier `return_call` et l'exécution Wasmtime.
- Effet attendu limité : WAT généré plus petit et moins de locals à traiter lors de la validation/compilation WASM. Aucun gain d'exécution n'est revendiqué.

## Addendum — état de OPT-002 au 2027-01-01

Le remplacement de la fermeture dense par une découverte SCC sparse et itérative est proposé dans la PR de resynchronisation [#1119](https://github.com/aziz-abouchi/heaven/pull/1119), HEAD documentaire contrôlé `9c0660c190e8d862a32f0afa12fdab8ecea5c9fb` (l'implémentation SCC est inchangée depuis `3525514495f47bfcc7b24f471ad80462c69cbed5`) :

- construction d'adjacences avant/arrière à partir des appels terminaux éligibles ;
- Kosaraju itératif, sans récursion native ;
- ordre déterministe des symboles, des membres et des composantes ;
- propagation des erreurs d'allocation ;
- oracle de test Floyd-Warshall indépendant sur graphes générés, cas de cycles disjoints et chaîne acyclique de 1 024 sommets.

**Statut épistémique : implémenté dans une PR draft ; CI exacte encore en cours au contrôle du 2027-01-01 ; non fusionné, non prouvé.** La complexité annoncée est O(B + V log V + E) en temps et O(V + E) en espace, où B désigne le nombre de blocs MIR inspectés. Aucun gain mesuré de temps de compilation ou de mémoire n'est encore revendiqué. La comparaison de performance doit mesurer séparément la construction du graphe, le calcul SCC, les allocations et la mémoire maximale sur des graphes creux et denses.
