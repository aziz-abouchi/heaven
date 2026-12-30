# Mesurer et optimiser Heaven : état du 30 décembre 2026

Cet interlude relie la méthode GREEN & FAST aux décisions prises à partir des mesures du 30 décembre 2026. Il complète [Mesurer Heaven : Green & Fast sans classement artificiel](interlude-benchmarks-green-fast.md), sans remplacer le protocole général.

## Ce que les mesures disent

La campagne smoke mainline compare trois charges : somme de carrés, accès mémoire et Fibonacci récursif. Heaven obtient respectivement 4,781 ms, 10,113 ms et 9,040 ms en médiane. Les résultats détaillés, intervalles bootstrap, CPU, RSS, provenance et réserves sont publiés dans [la revue GREEN & FAST du 30 décembre](../../benchmarks/green-fast-2026-12-30.md).

La campagne ne comporte que trois exécutions effectives par implémentation. Son intervalle bootstrap à 95 % ne doit pas être lu comme une estimation robuste de la variabilité générale. Le rapport indique aussi `environment.dirty=true`. Il s'agit d'une photographie diagnostique, pas d'une baseline propre.

## Trois observations, trois hypothèses

1. **Somme des carrés.** Heaven utilise la récursion terminale et plusieurs références une boucle. La piste prioritaire est de vérifier le lowering de la récursion terminale, pas de conclure immédiatement à un coût du langage.
2. **Accès mémoire.** Heaven utilise des parcours récursifs alors que plusieurs références sont itératives. Il faut comparer les deux formes dans Heaven et isoler les coûts d'indexation, de contrôle, de copie et de localité.
3. **Fibonacci.** La récurrence naïve non terminale est la plus comparable. L'écart de 1,89× face à C et Zig justifie un profilage du code QBE/native avant toute réécriture.

## Décisions d'optimisation

### Appels terminaux directs

Un appel direct à la fonction courante, en position terminale et de signature identique, peut être abaissé en backedge MIR. Les arguments doivent être évalués avant toute réaffectation des paramètres. Les appels traversant une frontière d'effet, de handler ou de continuation restent exclus tant que la préservation n'est pas démontrée.

Ce chantier est suivi dans [#929](https://github.com/aziz-abouchi/heaven/issues/929). La transformation n'est pas déclarée implémentée par le présent document.

### Découverte SCC

Le calcul dense de fermeture transitive est une cible algorithmique. Une construction de graphe creux suivie d'un Kosaraju itératif vise O(V+E) temps et mémoire. Le résultat doit être comparé à l'ancienne implémentation avant son retrait. Voir [#928](https://github.com/aziz-abouchi/heaven/issues/928).

### Profilage du backend

Pour Fibonacci, inspecter les instructions, appels, branches, spills et prologues/épilogues. Les compteurs indisponibles doivent rester absents. Une optimisation n'est acceptée qu'avec un avant/après apparié et des tests différentiels.

## Règle de lecture

Une mesure établit une observation dans un environnement précis. Elle n'établit pas à elle seule une cause. Une transformation testée n'est pas automatiquement prouvée. Un certificat local ne garantit pas la correction globale du compilateur.

La réserve `dirty=true` est suivie dans [#938](https://github.com/aziz-abouchi/heaven/issues/938). Une campagne de référence doit être liée à un arbre propre et vérifiable.

Le cycle attendu est :

1. mesurer et conserver les données brutes ;
2. formuler plusieurs hypothèses ;
3. choisir une transformation limitée ;
4. valider les invariants et la sémantique ;
5. comparer avant/après sur des campagnes appariées ;
6. mettre à jour le statut, la documentation et les exemples.

![Boucle d'optimisation vérifiable](images/green-fast-optimization-cycle.svg)

## Statut des autres axes

Les axes River/continuations, QTT/mémoire, Hab/HKT/HIT, Studio/HDE, self-hosting et recherche HoTT/Cubical/CAS/e-graphs continuent en parallèle. Ils doivent partager la même discipline : contrats explicites, provenance, limites de confiance, validation indépendante et métriques reproductibles. Les propositions architecturales ne sont pas présentées comme fonctionnalités livrées.


## Mise à jour du point de contrôle du dépôt

Le HEAD main observé pour cette révision documentaire est ab5431759d504acd408d2c6ce7aa430b89fa5236, qui intègre la tranche de tests HTTP et navigateur Studio (#943). Le déploiement du livre et du WASM REPL associé a réussi ; la CI complète était encore en cours au dernier contrôle.

La campagne propre #43, exécutée sur c51856d9563f8eb16199e54caa069cbf64e5aea2, demeure une référence historique de branche, pas une baseline main actuelle. La campagne #52 de la PR #944 n'avait pas encore quitté le bootstrap natif au dernier contrôle. Le smoke mainline à trois répétitions avec dirty=true reste uniquement diagnostique.

La prochaine décision d'optimisation doit donc partir d'une campagne propre sur un HEAD main actuel, puis isoler un seul changement à la fois. Aucun gain n'est revendiqué dans cette mise à jour documentaire.


## Campagne #52 : arbre d'intégration propre, pas baseline main

La campagne #52 a terminé 101 mesures effectives par implémentation sur le commit de fusion 2f1957d36ca3bed96d414c90e7a3bb2857843bec, qui intègre la branche PR #944 dans main ab5431759d504acd408d2c6ce7aa430b89fa5236. L'arbre était propre avant et après. Heaven obtient 3,4854 ms sur la somme, 6,7181 ms sur la mémoire et 7,7543 ms sur Fibonacci. Les détails, intervalles bootstrap et ratios sont dans le rapport GREEN & FAST.

Fibonacci reste le plus grand écart face à C/Zig. Il faut profiler le code généré, pas présumer que le lowering TCO est en cause : la charge est récursive non terminale. Pour la mémoire, comparer deux variantes Heaven à stratégie contrôlée avant d'attribuer le coût à l'allocateur ou aux accès. Les différences #43/#52 ne sont pas des gains ou régressions mesurés, car commits et hôtes diffèrent.

Cette campagne n'établit pas une baseline main seule et ne démontre aucun gain de patch. Elle fournit un résultat propre sur un arbre d'intégration précis.


## Une piste plus précise pour le workload mémoire

L'inspection du code révèle une hypothèse testable : les accès `peek_int64` et `poke_int64` sont abaissés en appels externes MIR, puis en appels à des helpers QBE qui effectuent le calcul d'adresse et le load/store. Comme le workload réalise un million d'écritures et un million de lectures, le nombre d'appels helpers potentiels est élevé. Cela ne démontre pas encore que les appels restent présents dans le code machine ni qu'ils expliquent le temps observé.

Le chantier [#946](https://github.com/aziz-abouchi/heaven/issues/946) impose donc de capturer l'IL QBE et l'assembleur avant toute transformation. Une émission inline ciblée sera comparée à la version actuelle, avec tests différentiels et mesures appariées. La piste ne doit pas être confondue avec la TCO : les boucles de remplissage/lecture sont récursives terminales, tandis que le candidat concerne les appels aux intrinsics mémoire.
