# Interlude — Mesurer, corriger et optimiser

Ce chapitre fixe une méthode d'ingénierie, pas un palmarès de performances. Heaven vise Green & Fast, mais ces mots n'ont de contenu technique que s'ils conduisent à des hypothèses mesurables, des expériences reproductibles et des arbitrages documentés.

## 1. Une boucle, pas une succession de patches

Une intervention sérieuse commence par une question falsifiable : quel défaut, quel coût ou quelle propriété doit changer ? On identifie ensuite la surface de code et les invariants concernés, puis on capture une baseline.

La boucle est :

**observer → mesurer → diagnostiquer → proposer → modifier → vérifier → mesurer à nouveau → décider → documenter.**

Le diagnostic doit distinguer :
- les faits directement observés ;
- les inférences compatibles avec ces faits ;
- les hypothèses à tester ;
- les causes encore inconnues.

Un profil CPU peut montrer qu'une fonction domine un workload. Il ne prouve pas à lui seul pourquoi elle est lente. Une allocation fréquente peut être corrélée à une latence, sans en être la cause dominante. L'expérience doit isoler le facteur supposé.

## 2. Définir la mesure avant l'optimisation

Avant de modifier le code, choisir :
- un workload représentatif et un corpus versionné ;
- une métrique primaire et des métriques de garde ;
- un protocole, des répétitions et un warmup ;
- un seuil de gain supérieur au bruit ;
- des critères d'arrêt et de rollback.

Pour un compilateur, séparer au minimum compilation cold, compilation warm, compilation incrémentale, chargement, premier résultat, steady-state et coût total. Pour un runtime, mesurer latence, débit, mémoire, allocations, threads et files d'attente. Pour le réseau, ajouter RTT, octets, pertes et backpressure.

Les valeurs doivent conserver leur provenance : commit, options, machine, versions, corpus, graine, répétitions, unités, horodatage et données brutes. Une valeur non mesurée est absente ou null, pas zéro.

## 3. Mesurer sans raconter d'histoires

Les comparaisons entre langages sont fragiles si les sémantiques, workloads, flags ou phases d'exécution diffèrent. Le JIT et le warmup doivent être visibles. Les ordres d'essai doivent être randomisés ou contrebalancés. Les résultats doivent inclure dispersion et quantiles utiles, pas uniquement le meilleur temps.

La mémoire partagée ne doit pas être additionnée comme si chaque processus possédait son RSS. Une mesure RAPL au niveau package n'est pas automatiquement une mesure par processus. La température du CPU n'est pas une mesure de puissance thermique dissipée. Les limites de mesure font partie du résultat, pas d'une note de bas de page facultative.

Une comparaison de trois petits programmes ne permet pas de classer universellement des langages. Elle ne permet pas non plus de conclure qu'une architecture est supérieure pour tous les profils.

## 4. Correction, consolidation et optimisation

Ces activités partagent le même cycle de changement, mais leurs critères diffèrent.

- **Correction** : le défaut doit être reproduit avant le patch, puis ne plus l'être ; les comportements voisins doivent rester valides.
- **Optimisation** : le résultat observable doit être préservé et la métrique ciblée doit s'améliorer au-delà du bruit.
- **Consolidation** : les abstractions et invariants doivent être plus cohérents, sans déplacement caché de responsabilité.
- **Durcissement** : les échecs, entrées adversariales, épuisements et erreurs de ressources doivent être traités conformément au contrat.

Une optimisation peut réduire le temps CPU et augmenter la mémoire. Une compilation parallèle peut améliorer le wall-clock et augmenter le pic mémoire. Une spécialisation peut accélérer un cas et dégrader la taille du binaire ou le temps de compilation. L'arbitrage doit être explicite.

## 5. Vérifier selon la nature de l'affirmation

Les tests unitaires vérifient des cas précis. Les tests de propriétés explorent un domaine défini. Le fuzzing cherche des contre-exemples. Le différentiel compare des chemins sur un corpus. Les benchmarks mesurent des coûts. Le kernel accepte ou rejette des termes de preuve selon son implémentation.

Aucun de ces outils ne remplace automatiquement les autres. Une CI verte ne démontre pas la soundness du noyau. Une concordance différentielle finie ne prouve pas l'équivalence générale. Un benchmark ne prouve pas la cause d'un gain. Une preuve n'est valable que dans le système formel, avec les axiomes et le vérificateur explicités.

Les statuts proposés, implémentés, testés, validés par différentiel, mesurés, kernel_certified et prouvés doivent rester distincts.

## 6. Le livre et la spec suivent le logiciel

Quand un changement modifie une interface, un invariant, une limite, un comportement ou une performance revendiquée, la spec et le livre doivent être révisés dans le même chantier. Les tutoriels et exemples exécutables suivent lorsque la pratique utilisateur change.

Les documents générés sont mis à jour depuis leurs sources canoniques, puis régénérés et vérifiés. Les nombres de tests ne sont pas édités à la main. Une page historique est datée et identifiée comme telle ; elle ne doit pas être silencieusement présentée comme l'état actuel.

La traçabilité utile relie un commit à sa PR, ses tests, ses mesures, sa décision, la spec et le chapitre correspondant. Une documentation qui ne suit pas le code est un défaut de maintenance, pas une simple dette éditoriale.

## 7. Automatiser progressivement dans Heaven

La cible est de faire porter cette discipline par les outils Heaven eux-mêmes :
- manifests de benchmark et toolchains verrouillés ;
- capture automatique des métadonnées et échantillons ;
- comparaisons baseline/candidat et détection de régression ;
- validation des liens entre code, tests, mesures et documents ;
- budgets d'exécution, annulation et reproductibilité ;
- moteur de correction et d'optimisation transactionnel, avec vérification indépendante et rollback.

Les scripts Zig ou Python peuvent soutenir le bootstrap, mais ils ne doivent pas devenir l'architecture permanente de l'outillage Heaven.

## 8. État réel

Cette méthode est une exigence de travail, non une déclaration que toutes les métriques sont déjà instrumentées ni que l'optimiseur autonome est achevé. Les résultats doivent être annoncés uniquement après exécution du protocole correspondant. Le contrat technique détaillé se trouve dans la spécification « Discipline d'ingénierie : mesurer, corriger, optimiser et documenter ».
