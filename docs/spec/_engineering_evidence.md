# Discipline d'ingénierie : mesurer, corriger, optimiser et documenter

> Contrat de travail pour Heaven. Ce document décrit la méthode exigée ; il ne constitue pas une attestation que chaque chantier la respecte déjà.

## 1. Boucle obligatoire

Toute intervention technique suit une boucle explicite :

1. **Observer** : identifier le code, la configuration, les utilisateurs et les invariants concernés.
2. **Établir une baseline** : exécuter les contrôles pertinents avant modification et conserver leurs résultats bruts.
3. **Mesurer** : relever les métriques utiles, leurs unités, leur périmètre, leur provenance et leurs limites.
4. **Diagnostiquer** : séparer faits observés, inférences, hypothèses et causes encore inconnues.
5. **Proposer des candidats** : comparer les alternatives lorsque le choix affecte sémantique, complexité, sécurité ou performances.
6. **Modifier** : réaliser le plus petit changement cohérent, avec préconditions et périmètre de confiance explicites.
7. **Vérifier indépendamment** : tests ciblés, régression, différentiel, propriétés, fuzzing ou preuve kernel selon la nature du changement.
8. **Mesurer à nouveau** : utiliser le même protocole et les mêmes workloads que pour la baseline.
9. **Décider** : accepter, rejeter ou rollback. Une amélioration n'est retenue que si son objectif est atteint sans violation des invariants.
10. **Synchroniser la connaissance** : spécifications, livres, tutoriels, exemples, README, statuts et changelogs évoluent avec le comportement livré.

Une modification sans baseline pertinente doit indiquer pourquoi la mesure n'est pas applicable ou pas encore disponible. Elle ne peut pas revendiquer une amélioration de performance.

## 2. Contrat de mesure

Chaque résultat doit enregistrer le commit source, l'état du dépôt, la configuration, les options, la machine, l'OS, le kernel, le CPU, la mémoire, les toolchains, le workload, le corpus, la graine, les répétitions, le warmup, l'ordre d'exécution, les unités, l'horodatage, la méthode d'acquisition, le périmètre mesuré et les données brutes.

Publier les quantiles pertinents (p50/p95/p99), la dispersion et les échantillons bruts. Une donnée non mesurée est null ou not_measured, jamais zéro. Documenter les limites, le bruit et les facteurs de confusion.

Mesurer séparément :
- compilation cold, warm et incrémentale ;
- chargement et initialisation ;
- premier résultat et latence de démarrage ;
- steady-state, débit et latence ;
- teardown et coût end-to-end.

Suivre, lorsque les outils le permettent, CPU user/system, wall-clock, mémoire peak/RSS, allocations, copies, fragmentation, threads, context switches, files d'attente, énergie, réseau, température et throttling.

Un RSS partagé ne s'additionne pas naïvement. Une mesure RAPL de package ne devient pas une consommation par processus. Une température ne mesure pas une puissance thermique dissipée. Une mesure host ne doit pas être attribuée à un processus sans isolation ou méthode d'attribution défendable.

## 3. Comparaisons équitables

- Les programmes doivent produire le même résultat observable et implémenter la même sémantique.
- Épingler versions, options, dépendances, runtimes et moteurs JIT.
- Séparer compilation, démarrage et steady-state ; ne pas cacher le warmup JVM/JIT.
- Comparer chaque langage avec ses options de production documentées et, si utile, un profil contrôlé commun.
- Randomiser ou contrebalancer l'ordre des essais, répéter et publier les données brutes.
- Distinguer natif, WASI, OCI et VM. Un conteneur partage le noyau hôte et n'est pas une VM.
- Ne pas inférer un classement général depuis quelques microbenchmarks.
- Ne revendiquer aucun speedup sans protocole comparable, incertitude et contrôle des régressions.

La matrice des langages et workloads est suivie dans #465 ; les profils d'exécution et leur provenance dans #480.

## 4. Correction, consolidation et optimisation

Ces opérations partagent le même moteur de changement, mais ont des critères de succès distincts :

| Opération | Critère d'acceptation |
|---|---|
| Correction | Le défaut reproduit est corrigé et les invariants/specs sont respectés. |
| Optimisation | Le résultat observable est préservé et une métrique ciblée s'améliore au-delà du bruit. |
| Consolidation/refactor | Le comportement observable est préservé, la complexité ou le coût de maintenance diminue selon un critère explicite. |
| Durcissement | Les scénarios adversariaux/échecs sont refusés ou gérés conformément au contrat. |

Toute optimisation doit préciser le coût déplacé : compilation vs runtime, mémoire vs CPU, latence vs throughput, énergie vs durée, ou complexité vs robustesse. Une baisse d'une métrique ne suffit pas si elle détériore un autre objectif prioritaire.

## 5. Évidence et niveaux de confiance

Les niveaux ne sont pas interchangeables :

- **proposé** : hypothèse ou patch non validé ;
- **implémenté** : code présent, sans implication de validation ;
- **testé** : tests nommés exécutés et réussis ;
- **validé par différentiel** : chemins indépendants concordants sur le corpus indiqué ;
- **mesuré** : protocole et données disponibles ;
- **kernel_certified** : certificat accepté par le vérificateur pour un type précis ;
- **prouvé** : preuve formelle dans le système de preuve spécifié, avec hypothèses explicites.

Une CI verte ne prouve pas une propriété mathématique. Une comparaison différentielle finie ne prouve pas une équivalence universelle. Une mesure ne prouve pas une cause. Un certificat n'est pas plus fort que la base de confiance du vérificateur. Voir aussi la Base de confiance Heaven dans _trust_base.md.

## 6. Synchronisation code / specs / livres / documentation

Pour chaque changement qui modifie un comportement, une interface, un invariant, une limite ou une performance revendiquée :

1. mettre à jour la spec du sous-système et son statut ;
2. mettre à jour le chapitre du livre qui décrit cette abstraction, ou ajouter un interlude si le sujet est transversal ;
3. mettre à jour les tutoriels et exemples exécutables si les pratiques recommandées changent ;
4. mettre à jour README, changelog, roadmap et pages générées selon leurs sources canoniques ;
5. exécuter les vérificateurs de liens, ancres, snippets, exemples et génération documentaire ;
6. vérifier que les chiffres affichés proviennent d'une exécution fraîche, pas d'une modification manuelle.

La documentation historique doit être datée et signalée comme telle. Les documents générés ne doivent pas être édités directement : modifier leur source canonique et exécuter le générateur. Si l'exécution du générateur n'est pas disponible, laisser cette limite explicite et ne pas simuler son résultat.

## 7. Fiche minimale par changement

Chaque PR doit contenir l'objectif et le défaut observé, les faits, inférences et hypothèses, les alternatives et leur justification, les invariants sémantiques et de ressources, les mesures avant/après ou la raison de non-applicabilité, les tests réellement exécutés, les risques et le rollback, les documents synchronisés et l'état de preuve sans surclassement.

## 8. Politique de régression

Une optimisation qui dégrade un autre axe doit être explicitement arbitrée. Une régression de correction, de sécurité, de reproductibilité ou de sémantique bloque l'acceptation, même si les performances s'améliorent. Les seuils doivent être définis par workload et profil, et non inventés après observation du résultat.

## 9. Automatisation progressive

La discipline doit être codée dans les outils Heaven : manifests de benchmark versionnés, capture automatique des métadonnées et échantillons bruts, comparaison baseline/candidat, détection de régression, validation de fraîcheur documentaire, liens entre commit/tests/mesures/décision/spec/chapitre, exécution bornée et rollback transactionnel.

Les scripts hôtes existants restent transitoires : toute automatisation doit avoir une trajectoire explicite de reprise en Heaven, conformément au plan de self-hosting.

## 10. Limites actuelles

Ce contrat ne signifie pas que tous les profils de ressources sont instrumentés, que les benchmarks couvrent déjà tous les langages, que le self-optimiseur est autonome, ou que le kernel est complet. Les capacités et résultats réels restent ceux du code, des tests et des artefacts datés.
