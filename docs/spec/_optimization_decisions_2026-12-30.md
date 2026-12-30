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

- Statut : **proposé, issue ouverte #928**.
- Remplacement envisagé : graphe d'adjacence O(V+E), Kosaraju itératif O(V+E).
- Priorité conditionnelle : le code documente un usage visé inférieur à 100 fonctions ; mesurer d'abord V/E réels, temps de compilation et allocations. Ne pas complexifier le chemin courant si le gain est négligeable.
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


### OPT-019 — Reprise du lowering QBE indexed-i64 sur main courant
- Automatisation de la mesure : le filtre `pull_request.paths` de `benchmark-campaign.yml` inclut désormais `src/backend/mir_qbe.zig`, `src/core/mir/compile.zig` et `src/core/mir/types.zig`. Les changements de backend/MIR déclenchent ainsi une campagne au lieu de dépendre d'un lancement manuel. La campagne #97 (run `52807013516`, artefact `18264752915`) est terminée : commit mesuré `ed086453cb3e437eb6099070f6832c54ed184e27`, tree `c09e7cade48bbf5dd15ff0d6979140122574d6c9`, clean avant/après, 101 échantillons, 3 warmups, seed 97, 4 000 bootstrap, sorties conformes. Médianes Heaven/C : somme 3,6930/2,7000 ms (1,368×), mémoire 6,9151/5,8572 ms (1,181×), Fibonacci 6,8471/3,6789 ms (1,861×). Le rapport brut et les limites sont publiés dans `docs/benchmarks/green-fast-2026-12-30-campaign-97.md`. La campagne #98 est en cours sur le HEAD actualisé.


- Statut : **prototype repris dans PR #961 ; campagne #97 terminée, #98 en cours ; aucun gain causal démontré**.
- Contexte : l'ancienne branche #950 avait divergé de main (63 commits en avance, 4 en retard au moment de la reprise), ce qui rendait une fusion directe inappropriée.
- Changement isolé : reprise des 61 lignes du lowering et de son test unitaire dans une branche créée depuis d3c72bf9f21a1d76a166731d07517bb65b8811a6.
- Sémantique préservée dans le lowering : index en éléments (index * 8), addition à la base, lecture/écriture 64 bits ; poke rend toujours l'unité représentée par 0 ; les autres externs gardent le chemin générique.
- Risques : overflow de l'arithmétique d'adresse, alignement, validité/bornes du pointeur et cohérence avec les autres backends restent des propriétés préexistantes, non garanties par cette optimisation.
- Validation requise : tests unitaires et différentiels AST/MIR/QBE/WASM, CI exacte, inspection du codegen, campagne appariée #946 sur même hôte et mêmes entrées. L'élimination d'un callsite n'est pas une preuve de réduction du temps.
- Mesures : la dernière campagne complète reste #96. Ne pas mélanger ses médianes avec les futures mesures A/B ; publier les deltas appariés et IC bootstrap séparément.


### OPT-020 — Campagne #100 et intégrité des preuves de performance

- Statut : **campagne complète auditée ; CI exacte verte ; aucun gain causal démontré**.
- Run 52808408346, artefact 18265263152, archive SHA-256 `054d655376043596c76a2fd26b1a2b45b54fdcc0588238136b41e94de537af63`.
- Commit/tree mesurés : `5c89accce11951fffbb8a9d210d74c4758cbc943` / `634fe0ed5c701235e5dc2ef8bdb261c9961ad292`. Tree clean avant/après ; 101 échantillons, 3 warmups, seed 100, 4 000 bootstrap.
- Médianes Heaven : somme 4,8446 ms ; mémoire 8,2336 ms ; Fibonacci 9,0715 ms. Ratios Heaven/C : 1,263× ; 1,174× ; 1,884×.
- CI #100 (run 52808408360) : static-contracts, vfs-manifest et build-and-test réussis. Le job complet inclut différentiel, fuzz smoke, tests fonctionnels, Studio et doctests.
- Hôte AMD EPYC 7763, 4 CPU visibles : comparaison directe aux campagnes #96/#97 non appariée et non causale.
- Découverte de traçabilité : l'artefact #100 audité contient JSON/CSV et métadonnées hôte, mais aucune capture SSA/assembleur/désassemblage. Le workflow courant ne contient pas d'étape de capture codegen malgré les descriptions antérieures. Ouvrir un chantier dédié pour restaurer la capture et vérifier les sommes de contrôle.
- Énergie, allocations, octets alloués et octets copiés : non mesurés.
- Gate QBE : A/B apparié #946 obligatoire ; pas de promotion sur la seule suppression d'un callsite.
- Rapport : `docs/benchmarks/green-fast-2026-12-30-campaign-100.md`.


### OPT-021 — Captures QBE/objdump obligatoires et test de contrat

- Statut : **captures validées par la campagne #108 ; gate de provenance renforcé dans PR #961**.
- Campagne #108 : run `52813737294`, artefact `18265859651`, archive SHA-256 `b02342d01b820c3ffe5ff53467df01e4952070090730e3838fb7985fd9fecb3e`.
- Commit synthétique mesuré : `318e84ff777c04c263a10f8655cdba836ae35dc3`, fusion de la tête PR `e2eb6f00b7c6d4cf16f10f9673c62f7a4014d26c` dans `2fa6e884a7b0eb00467d9cd03a00219ed97289ca` ; tree `81bd2d22d5c9350432ee38113b7a5c9733e5a551`. Arbre propre avant/après, snapshots Git vides.
- 101 exécutions effectives par implémentation, 3 warmups exclus, seed 108, 4 000 bootstrap, 95 %, sorties toutes conformes.
- Les 9 entrées de `SHA256SUMS` ont été recalculées et vérifiées. L'artefact contient SSA, assembleur QBE, binaire et désassemblage pour les deux fixtures.
- Observation structurelle : `memory_touch.ssa` contient `mul`, `add`, `loadl` et `storel`, sans callsite `__peek_int64` ni `__poke_int64`. Cela confirme la forme du code généré, pas un gain causal.
- Correction de provenance : le champ historique `qbe_submodule` était mal nommé. `vendor/qbe-1.3` n'est pas un sous-module Git dans ce checkout ; `git -C` remontait au commit du dépôt Heaven. Le workflow émet maintenant `repository_commit`, `repository_tree_sha` et `qbe_binary_sha256` séparément.
- Test statique `tests/test_benchmark_codegen_contract.py` branché dans `ci.yml` ; le run #108 a validé le contrat précédent. Le nouveau contrôle de nommage doit passer dans la CI exacte du HEAD suivant.
- Le run #100 reste historiquement sans captures ; la correction n'est pas rétroactive.
- Aucun gain d'exécution n'est revendiqué. L'A/B apparié #946 reste nécessaire.
