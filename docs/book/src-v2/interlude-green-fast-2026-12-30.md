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


## Mise à jour diagnostique postérieure

Un artefact supplémentaire du run PR #939 (`52771778001`, commit `8aeb325cd16dba3df3f7a1bfc63985669539d632`) donne 3,518 ms pour la somme, 6,667 ms pour l'accès mémoire et 7,757 ms pour Fibonacci côté Heaven. Les ratios Heaven/C sont 1,47×, 1,17× et 2,21×. Le run indique `dirty=true` et n'a que trois observations effectives : ces nombres sont diagnostiques, distincts de la revue mainline, et ne prouvent aucun gain de la PR. Le rapport détaillé a été enrichi dans [la revue du 30 décembre](../../benchmarks/green-fast-2026-12-30.md).

Un nouveau garde-fou de campagne est proposé : état Git brut avant/après, conservation des chemins modifiés et refus de publier une baseline si l'état est sale ou inconnu. Le patch est soumis au CI ; il n'est pas encore validé.


## Résultat de campagne #43 : premier arbre propre

La campagne statistique #43 est terminée sur le HEAD PR c51856d9563f8eb16199e54caa069cbf64e5aea2 avec 101 échantillons effectifs par implémentation, 3 warmups et dirty=false avant/après. Heaven mesure 3,6565 ms sur somme, 7,9495 ms sur mémoire et 6,8414 ms sur Fibonacci. Les comparaisons C/Zig et les intervalles sont consignés dans le rapport de benchmarks. Les deux premières charges restent différentes en stratégie ; le résultat propre n'établit pas de causalité.

Les priorités sont l'audit des chemins TCO déjà implémentés, une variante mémoire réellement comparable et le profilage du code généré pour Fibonacci. La découverte SCC concerne le coût de compilation, à mesurer séparément. La campagne est un résultat du HEAD PR, pas une baseline main tant que les commits et le contexte d'intégration ne sont pas alignés.


## Rectification technique : TCO déjà implémentée

L'audit du code montre que les prépasses TCO existent déjà dans les backends : QBE détecte les self-tail-calls et émet une boucle ; WASM émet `return_call` pour les tail-calls éligibles. Pour la récursion mutuelle QBE, la fusion SCC est effectuée dans `src/core/mir.zig`, avant l'émission backend. Le chantier n'est donc pas d'ajouter une première TCO, mais de vérifier les cas effectivement couverts, de confirmer que les benchmarks l'utilisent, puis de profiler le code MIR/QBE/WASM émis. La recommandation précédente d'implémenter la TCO est remplacée par cet audit.

En revanche, la découverte SCC conserve une matrice dense et une fermeture de Floyd-Warshall. #928 propose une version sparse, mais le gain doit être mesuré selon V/E et le coût de scan des corps MIR ; le code indique actuellement une taille visée inférieure à 100 fonctions. Il s'agit d'une optimisation de compilation, pas d'une explication des temps d'exécution.

Le Typer est un chantier de correction prioritaire : #889 décrit les règles d'inférence incomplètes et #907 le risque de cache périmé lorsque l'environnement ou les substitutions changent. Ces garanties ne doivent pas être confondues avec les validations différentielles du backend.


## Campagne #44 : arrêt avant les mesures

La campagne #44 a été annulée pendant le bootstrap/documentation avant le lancement du runner statistique. Son artefact ne contient que des métadonnées d'hôte. Il n'existe donc aucun nouveau temps médian, intervalle de confiance ou ratio à publier. La cause de l'annulation reste inconnue ; la prochaine campagne doit être suivie jusqu'à son artefact de mesures complet.


## Fiabilité de la campagne

L'audit du workflow a révélé que le runner possédait l'option `--require-clean-tree`, mais que le workflow ne la transmettait pas. Il a également révélé une politique de concurrence qui pouvait annuler une campagne en cours. Le workflow PR est modifié pour activer le garde-fou et ne plus annuler une campagne active à la suite d'un nouveau déclenchement. PR #944 a depuis été fusionnée dans main. Sa CI exacte a réussi (run 52783548835) et la campagne #52 a terminé avec 101 échantillons effectifs et des snapshots Git vides avant/après. La CI post-fusion de main est suivie séparément.


## Intrinsics mémoire i64 : abaissement QBE ciblé

Le MIR représente les opérations indexées `peek_int64(p, i)` et `poke_int64(p, i, v)` comme appels externes. Le prototype [PR #950](https://github.com/aziz-abouchi/heaven/pull/950) spécialise uniquement les symboles connus à arité exacte :

- lecture : calcul de `i * 8`, addition à la base, puis `loadl` ;
- écriture : même calcul, puis `storel` et résultat unité `0`.

Les arguments sont déjà évalués dans les registres MIR avant l'instruction externe. Les autres appels externes conservent leur chemin générique. Cette transformation n'ajoute ni contrôle de borne ni validation de pointeur.

Le prototype est expérimental : test d'émission, CI, différentiels interpréteur/MIR/QBE/WASM, inspection du code natif et campagne appariée restent nécessaires. La suppression d'un appel helper dans l'IL ne garantit pas un gain mesuré.


### Identité de l'arbre mesuré

Le commit d'intégration #52 et le HEAD main après fusion squash de #944 ont des identifiants de commit différents, mais le même tree SHA : a10de8cebc99a3bfaaa9a645190f1c9acd2f11ca. La campagne mesure donc exactement le contenu source de main actuel. Elle n'est toutefois pas appariée à #43 et ne prouve aucun gain du prototype QBE.


## Campagne #62 : premier contrôle du prototype inline

La campagne #62 a terminé avec 101 mesures effectives par implémentation et des sorties correctes. Heaven mesure 6,7952 ms sur memory_touch, contre 6,7181 ms dans #52. Les hôtes sont distincts ; ce delta ne permet donc pas d'attribuer un gain ou une régression au patch. L'IL et l'assembleur confirment néanmoins que les boucles chaudes n'appellent plus les helpers __peek_int64/__poke_int64 : les accès sont émis directement. Le rapport complet est [ici](../../benchmarks/green-fast-2026-12-30-campaign-62-qbe-prototype.md).

La capture Fibonacci montre deux appels récursifs et plusieurs instructions de matérialisation booléenne dans les tests de base. C'est une nouvelle hypothèse d'optimisation de branchement, distincte du chantier mémoire. Elle reste à tester et mesurer.


## F6 : une piste de branchement, pas une découverte nouvelle

La matérialisation booléenne puis son retest était déjà consignée dans F6. La campagne #62 confirme le motif dans les boucles memory_touch, en plus de Fibonacci. La piste raisonnable est un branchement direct uniquement lorsque l'analyse SSA prouve que le résultat n'a aucun autre usage. L'illustration et les conditions de validation figurent dans [le chapitre QBE](../src/34-backend-qbe.md). Aucun patch ni gain n'est encore revendiqué.


## Campagne #86 : provenance QBE vérifiée, performance non attribuée

La campagne #86 a terminé avec 101 mesures effectives par implémentation, trois warmups exclus et des snapshots Git vides avant/après. L'archive (SHA-256 `e5b049e97e2e2625196aaf654ad7c68f379f254d3349a449c092eb65a66d6cfc`) contient les captures IL, assembleur, binaire et désassemblage. Les huit checksums, ainsi que celui de toolchain.txt, passent. QBE 1.3 et le hash du binaire sont consignés dans l'artefact.

Heaven mesure 3,5408 ms sur somme, 5,8158 ms sur mémoire et 7,8023 ms sur Fibonacci. Les ratios Heaven/C sont 1,434×, 1,040× et 2,216×. Les IC bootstrap 95 % sont 3,5352–3,5466, 5,6221–6,6708 et 7,7984–7,8078 ms. La charge mémoire a une dispersion notable. Le détail est publié dans [le rapport #86](../../benchmarks/green-fast-2026-12-30-campaign-86-qbe-provenance.md).

L'IL memory_touch ne contient plus d'appels aux helpers `__peek_int64` et `__poke_int64`. C'est un constat de génération, pas une preuve de gain. #86 et #62 sont des campagnes sur des hôtes et arbres distincts : leurs deltas ne sont pas causaux. La prochaine étape est une expérience A/B appariée dans le même job, avec ordre AB/BA, mêmes entrées, sorties et toolchain, au moins 101 paires. Fibonacci reste un chantier séparé de profilage des appels et branches ; F6 ne doit être appliqué que si l'usage SSA est exclusivement conditionnel.


![Médianes de la campagne GREEN & FAST #86](../src/images/47-green-fast-campaign-86.svg)
