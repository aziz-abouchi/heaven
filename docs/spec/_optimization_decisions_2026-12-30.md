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


## OPT-015 — validation de provenance QBE et campagne #86

**Problème.** Le prototype D12 devait confirmer que la capture de codegen est reproductible, que le binaire QBE est identifié et que les checksums couvrent tous les fichiers, sans transformer une campagne descriptive en preuve de gain.

**Observations.** Campagne #86, run 52794381662, artefact 18259781704, SHA-256 archive `e5b049e97e2e2625196aaf654ad7c68f379f254d3349a449c092eb65a66d6cfc`. 101 mesures effectives, 3 warmups exclus, dirty=false avant/après, snapshots porcelain v2 vides. `sha256sum -c codegen/SHA256SUMS` passe pour les huit captures et `toolchain.txt`. QBE 1.3, binaire SHA-256 `157625e36262bbc5f185e8bab131a034f2779460e298e170b8a99c1fdc58f971`. L'IL memory_touch ne contient aucun callsite `__peek_int64`/`__poke_int64`.

**Résultat mesuré.** Heaven : 3,5408 ms somme, 5,8158 ms mémoire, 7,8023 ms Fibonacci. Ratios Heaven/C : 1,434×, 1,040×, 2,216×. IC bootstrap 95 % : 3,5352–3,5466 ; 5,6221–6,6708 ; 7,7984–7,8078 ms.

**Interprétation.** La provenance et l'effet structurel sur l'IL sont confirmés. Le gain de performance n'est pas établi : #86 n'est pas une comparaison appariée baseline/candidate, et #62/#86 ont des hôtes et arbres différents. La dispersion de memory_touch est large.

**Décision.** Garder D12 expérimental. Exiger une expérience A/B appariée dans le même job/hôte, AB/BA randomisé, mêmes fixtures, sorties et toolchain, au moins 101 paires, deltas appariés et IC bootstrap. Conserver énergie, allocations et copies à `null`. Ne pas fusionner #950 sur la seule absence des appels helpers.

**Risques et alternatives.** Une amélioration d'IL peut être neutralisée par QBE ou par le coût du calcul d'adresse ; une différence de charge machine peut masquer un petit effet. Alternative : garder les helpers génériques. La spécialisation ciblée reste limitée aux deux symboles/arités reconnus et n'ajoute aucune vérification de borne ni garantie de sûreté pointeur.

**Validation.** Audit indépendant de l'archive, SHA-256 global, checksums individuels, lecture des SSA et toolchain. La CI complète sur le HEAD actualisé reste en attente ; l'expérience A/B reste à exécuter. Rapport : `docs/benchmarks/green-fast-2026-12-30-campaign-86-qbe-provenance.md`.


## OPT-016 — audit de cohérence du Typer legacy

**Statut :** défauts structurels confirmés par inspection statique ; correctif non engagé.

**Constats.**
- `src/core/types.zig` expose `Type = expr.Id` et `TypeSubst = StringHashMapUnmanaged(Type)`.
- `src/compiler/typer.zig` traite cependant les types comme une somme avec variantes `.var_t`, `.int_t`, etc., et appelle `subst.bind`. La compatibilité de ces expressions avec l'API déclarée n'est pas établie.
- `infer` met en cache par seul `Id`, sans clé d'environnement ni version de substitution.
- `apply` infère les arguments puis renvoie une variable fraîche sans contrainte de flèche ; `lambda`, `let`, `letrec` renvoient des variables fraîches ; les symboles non liés deviennent des variables fraîches.
- Plusieurs écritures de maps ignorent les erreurs d'allocation.

**Hypothèses.** Certaines méthodes peuvent être non instanciées et ne pas être compilées par les tests actuels. Le cache peut réutiliser un résultat hors du contexte lexical dans lequel il a été calculé. Ces hypothèses doivent être testées par appels explicites et scénarios de partage de nœuds.

**Décision.** Ne pas appliquer un patch local `catch {} -> false`. Tracer les appels via `src/commands/check.zig` et le LSP ; choisir une représentation HM unique, ou réutiliser le checker Core existant. En mode non pris en charge, refuser de certifier le programme au lieu de renvoyer un type frais.

**Validation exigée.** Appel fonctionnel, domaines/codomaines, lambda, let/letrec, symbole non lié, shadowing, même Node ID sous deux environnements, occurs-check, OOM injecté et cohérence check/LSP. Aucun gain ni soundness n'est revendiqué. Voir #889, #840 et #907.



### OPT-017 — Ré-audit indépendant de l'artefact #86 et illustration des médianes

**Statut :** artefact #86 téléchargé et vérifié localement ; chiffres et provenance confirmés.

**Provenance observée.**
- Run `52794381662`, artefact `18259781704`.
- SHA-256 archive : `e5b049e97e2e2625196aaf654ad7c68f379f254d3349a449c092eb65a66d6cfc`.
- JSON : commit `ec9382245ca1af27653fc4904d48c1760ca84e35`, tree `58807139b2e6e0946fdacc943708a9540d6a9444`.
- `dirty=false` avant/après ; snapshots v2 vides ; `post-build-git-status.txt` de 0 octet.
- Le fichier `build-generated-files.txt` documente `README.md` et `docs/STATUS.md` modifiés temporairement, puis restaurés avant le snapshot final.
- Les huit fichiers de codegen et `toolchain.txt` valident le manifeste SHA-256.
- QBE 1.3 ; hash du binaire `157625e36262bbc5f185e8bab131a034f2779460e298e170b8a99c1fdc58f971`.

**Chiffres JSON confirmés.** Les médianes Java/Node.js sont 28,1462/41,2913 ms pour sum_squares et 34,5127/49,6124 ms pour memory_touch. Les valeurs précédemment reprises dans un résumé conversationnel (29,0858/41,8925 et 35,2161/50,7783) ne correspondent pas à cet artefact et ne doivent pas être réutilisées. Les médianes Heaven/C/Zig restent respectivement 3,5408/2,4698/1,4033 ms, 5,8158/5,5943/4,5759 ms et 7,8023/3,5210/3,5349 ms.

**Interprétation.** Les résultats sont descriptifs, non appariés. Aucun gain du lowering inline n'est démontré. Les ratios et intervalles de confiance restent ceux du rapport #86 ; énergie, allocations et octets copiés sont non mesurés.

**Illustration.** `docs/book/src/images/47-green-fast-campaign-86.svg` synthétise Heaven/C/Zig. Elle est explicitement légendée comme comparaison descriptive et rappelle les différences de stratégie.

**Action.** Maintenir l'expérience A/B appariée #946 comme gate de promotion de D12. Pas de nouvelle optimisation de code justifiée par #86 seul.