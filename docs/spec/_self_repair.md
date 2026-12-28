# Auto-correction, optimisation et amélioration transactionnelles de Heaven

**Statut :** première politique exécutable de transaction et d'autorisation de réparation. Ce document ne revendique pas encore une boucle autonome qui modifie réellement le dépôt ou le runtime.

## Exigence

Heaven doit disposer d'un mécanisme général d'amélioration : observer un système, détecter un écart ou une opportunité, établir un diagnostic traçable, construire un candidat de changement, le vérifier indépendamment, puis l'accepter ou l'annuler. La correction d'un défaut et l'optimisation d'un comportement sont deux objectifs du même processus de transformation, pas deux sous-systèmes séparés. Cette capacité couvre trois origines de code avec un même protocole : (1) Heaven lui-même, (2) le code produit ou généré par Heaven, (3) le code soumis/importé depuis des projets tiers. Elle couvre le compilateur, le noyau de types et de preuves, les backends, le runtime, les bibliothèques, les outils et les spécifications.

L'objectif du changement est porté explicitement par `Proposal.objective` : `correctness_fix`, `performance_optimization`, `resource_optimization` ou `semantics_preserving_refactor`. L'origine du code est portée explicitement par `Proposal.scope` : `heaven_self`, `generated_code` ou `submitted_code`. La politique peut autoriser ou interdire l’application d’un correctif selon cette origine. Cette restriction concerne la mutation, pas l’inspection : du code soumis dont la modification automatique est interdite reste analysable, typable, testable et diagnostiquable. Les trois origines utilisent les mêmes exigences de preuve et de vérification ; aucune origine ne confère un privilège de confiance implicite.

Une proposition de correction n'est pas une correction validée. Un test réussi n'est pas une preuve formelle. Une sortie d'un moteur de recherche ou d'un LLM est une hypothèse tant qu'elle n'a pas passé les gates indépendants.

## Transaction actuelle

`src/knowledge/self_repair.zig` fournit une première machine d'état fail-closed :

`prepared -> verified -> authorized`

Branches terminales :
- `rejected` : une vérification échoue ou la révision source a changé ;
- `aborted` : abandon explicite avant commit.

Une proposition est liée à :
- son origine de code (`heaven_self`, `generated_code` ou `submitted_code`) ;
- un digest de l'état source ;
- un digest du candidat ;
- une révision source monotone ;
- une taille maximale du patch ;
- un budget maximal de travail de vérification.

Chaque reçu de vérification doit porter les deux digests exacts et l'identité du vérificateur. Les reçus d'une même transaction doivent provenir de vérificateurs distincts. Un reçu négatif rejette définitivement la transaction. Un reçu d'un autre candidat est rejeté. Une transaction vérifiée n'est autorisée à être commitée que si la révision courante est encore celle de la proposition.

Les gates obligatoires sont typage, tests unitaires, validation différentielle et audit de sécurité. Les objectifs de performance et de ressources exigent en plus un reçu indépendant de mesure (`performance`) : une optimisation n'est acceptée que si sa valeur mesurée améliore strictement la baseline selon la direction déclarée (`lower_is_better` ou `higher_is_better`). Un reçu sans mesure est rejeté ; une régression mesurée rejette la transaction. L'appelant ne peut pas les désactiver. La preuve kernel est activée en plus lorsque la politique exige une preuve formelle.

Les gates disponibles sont :
- typage ;
- tests unitaires ;
- validation différentielle ;
- audit de sécurité ;
- preuve par le kernel ;
- mesure de performance et de ressources, obligatoire pour les objectifs d'optimisation.

La preuve kernel est optionnelle selon la politique : tous les correctifs ne disposent pas d'un théorème formalisé. En revanche, aucun résultat ne doit être étiqueté `proved` sans reçu de kernel et certificat vérifié par la base de confiance.

## Limites importantes

L'état `authorized` ne signifie pas que les fichiers ont déjà été modifiés : il représente uniquement une autorisation à usage unique pour un applicateur transactionnel distinct.

Le module actuel n'écrit aucun fichier, ne modifie aucun processus et n'exécute pas les vérificateurs. Il émet une autorisation de commit liée à un snapshot, destinée à un futur applicateur transactionnel. L'application atomique, le journal durable, le rollback des fichiers, le redémarrage contrôlé, la comparaison avant/après et la reprise après crash restent à construire.

Les digests sont fournis par l'appelant : leur calcul canonique et leur authentification doivent être reliés au ContentStore/HCF et à une racine de confiance. La diversité des identifiants de vérificateurs est un garde-fou structurel, pas une preuve cryptographique de leur indépendance. Les vérificateurs doivent être enregistrés dans un registre de confiance, avec version, binaire/contenu identifié, permissions et provenance.

## Un seul moteur d'amélioration

Le moteur traite toute modification comme un candidat de transformation avec une origine, un objectif, une baseline, des préconditions, des invariants et des preuves de validation. Les objectifs se distinguent par leurs obligations :

- **Correction** : satisfaire la spécification et supprimer un défaut reproductible. La sémantique peut changer uniquement dans le sens prescrit par la spécification.
- **Optimisation de performance** : préserver le comportement observable et démontrer un gain mesuré sur un corpus représentatif.
- **Optimisation des ressources** : préserver le comportement observable et démontrer une baisse mesurée de CPU, mémoire, allocations, énergie, latence, E/S ou réseau, selon la métrique ciblée.
- **Refactorisation** : préserver la sémantique observable ; améliorer structure, maintenabilité ou simplicité sans régression.

Le premier contrat exécutable transporte les valeurs baseline/candidat et le sens d'amélioration, liés aux digests source/candidat et à l'identité du vérificateur. Il ne prouve pas encore la reproductibilité statistique : le format d'évidence devra ajouter le digest du corpus, les paramètres, l'environnement, les répétitions, la dispersion et la provenance du harness. Les optimisations doivent comparer baseline et candidat dans des conditions reproductibles : même corpus, mêmes paramètres, environnement caractérisé, répétitions et dispersion publiées. Un gain inférieur au bruit de mesure ne justifie pas une promotion. Les budgets Green & Fast sont des contraintes, pas des prétextes à dégrader la correction, la sécurité ou la preuve. Une optimisation locale ne doit pas déplacer silencieusement le coût vers une autre ressource ou un autre nœud.

## Architecture cible

1. **Observe** : télémétrie, assertions, erreurs, invariants, fuzzing, différentiel, traces de preuve, régressions.
2. **Localize** : réduire le défaut à un diagnostic et une région source/Core/MIR/backend, avec provenance.
3. **Hypothesize** : miniKanren, Prolog, solveurs et modèle de connaissances proposent des causes et des candidats. Ces résultats restent non fiables.
4. **Synthesize** : produire un patch structuré, typé, minimal et reproductible ; conserver source, diff, justification et digest.
5. **Verify** : compiler, typer, exécuter tests, fuzz/diff, analyser sécurité et ressources ; kernel indépendant si preuve revendiquée.
6. **Commit** : appliquer atomiquement si le snapshot n'a pas changé et si la politique est satisfaite.
7. **Observe again** : tests post-commit, surveillance des régressions, possibilité de rollback.
8. **Learn** : conserver le diagnostic, le patch, les résultats et les causes confirmées dans l'ontologie, sans modifier silencieusement la sémantique du langage.

## Niveaux d'autonomie

- **Niveau 0, observer** : diagnostic sans proposition.
- **Niveau 1, proposer** : candidat et diff, aucune modification.
- **Niveau 2, réparer en bac à sable** : application sur copie isolée et vérification.
- **Niveau 3, auto-correction contrôlée** : commit transactionnel dans un périmètre explicitement autorisé.
- **Niveau 4, adaptation supervisée** : corrections multi-composants, approbation humaine pour les frontières de confiance.
- **Niveau 5, auto-évolution vérifiée** : évolution de composants autorisée par preuves indépendantes et protocole de bootstrap/reproductibilité.

Les composants de confiance (kernel, vérificateur de certificats, règles de signature, politique d'admission) ne peuvent pas s'auto-certifier. Leur évolution exige une chaîne de vérification indépendante, idéalement diverse et reproductible.

## Chantiers suivants

- Calcul canonique des digests source/candidat et snapshots immuables.
- Baselines de performance et de ressources, corpus reproductibles, métriques, dispersion et seuils anti-régression. Le reçu actuel ne couvre que la comparaison stricte de deux valeurs ; les preuves statistiques et l'attestation de l'environnement restent à ajouter.
- Analyse des compromis multi-objectif (temps, mémoire, énergie, latence, débit, allocations, réseau) sans masquer les régressions secondaires.
- Identité de sujet et provenance complète : dépôt/projet, commit d’entrée, générateur et version, dépendances, licence/politique, chaîne de transformations et artefacts.
- Politique distincte d’inspection, de proposition, d’application locale, de publication et de déploiement.
- Vérification des obligations de licence, secrets, vulnérabilités, dépendances et conformité avant publication du code tiers.
- Registre de vérificateurs avec versions, capacités, provenance, isolation et révocation.
- Format structuré de patch Core/HIR/MIR/source, préconditions et postconditions.
- Applicateur transactionnel avec journal durable, fsync, backup/CAS et rollback après crash.
- Sandbox à capacités minimales, quotas CPU/mémoire/temps/IO/réseau et limites de processus.
- Réduction automatique des contre-exemples et minimisation des patches.
- Génération de tests de régression à partir de chaque défaut corrigé.
- Validation différentielle multi-backends et vérification de préservation sémantique.
- Gate de kernel et statut de preuve non falsifiable par les moteurs de recherche.
- Boucle d'auto-réparation Heaven-native ; les implémentations Zig restent transitoires.
- Observabilité et politique d'auto-réparation sur nœud, processus, tâche et réseau.
- Historique causal dans l'ontologie : défaut, hypothèse, correction, vérifications, régression et confiance.

## Critères d'acceptation

- Un patch obsolète ne peut jamais être appliqué.
- Les trois origines de code passent par le même protocole de vérification.
- Une interdiction d’écriture n’interdit jamais l’analyse ou le diagnostic.
- La provenance du code généré et du code importé est conservée à travers les transformations.
- Un reçu relatif à un autre candidat ne peut jamais autoriser le commit.
- Un échec de vérification est terminal pour la transaction.
- Les limites de patch et de calcul sont vérifiées avant acceptation.
- Toute correction est reproductible, traçable et réversible.
- Une proposition, un résultat testé, une validation différentielle, une mesure de performance et une preuve formelle restent des statuts distincts.
- Une optimisation doit préserver le comportement observable et justifier un gain mesuré au-delà du bruit expérimental.
- Une correction doit satisfaire la spécification ; elle ne doit pas être rejetée au seul motif qu'elle diffère du comportement défectueux antérieur.
- Aucun composant ne peut modifier la base de confiance et se déclarer lui-même digne de confiance.


## Identité des métriques d'optimisation

Un reçu de performance doit identifier la métrique mesurée, pas seulement transporter deux entiers. Le contrat distingue les métriques de performance (temps mural, temps CPU, latence p99, débit) des métriques de ressources (mémoire maximale, octets alloués, nombre d'allocations, énergie, octets réseau et E/S). Une transaction de performance ne peut pas être autorisée par une mesure mémoire isolée ; une transaction de ressources ne peut pas l'être par une mesure de temps isolée.

Cette vérification de famille de métriques empêche une preuve portant sur une grandeur d'être réutilisée pour un autre objectif. Elle ne constitue pas encore une optimisation multiobjectif complète : chaque transaction porte actuellement une mesure scalaire. La suite doit introduire des vecteurs de métriques, des contraintes dures et une frontière de Pareto, avec des règles explicites pour les régressions secondaires. Les mesures devront aussi être liées au corpus, à l'environnement, au harness et à la dispersion statistique.


### Validation défensive des mesures

Le consommateur d'un reçu ne fait pas confiance au booléen `passed` fourni par le producteur. À l'admission, il recalcule lui-même la relation stricte entre baseline et candidat et rejette toute mesure qui ne démontre pas une amélioration. Surtout, le sens d'amélioration est dérivé de la sémantique de la métrique, et non choisi librement par le producteur du reçu : le débit est maximisé ; les temps, latences, allocations, consommations mémoire/énergie, volumes réseau et E/S sont minimisés. Une tentative de présenter une hausse de mémoire comme un gain est donc rejetée, même si le reçu affirme `higher_is_better` et `passed = true`. La comparaison de Pareto applique la même convention canonique. Le nombre de dimensions du vecteur est dérivé de l'énumération des métriques afin d'éviter une taille fixe dupliquée qui deviendrait incohérente lors d'une extension. Ces contrôles protègent aussi contre un reçu construit directement (sans passer par le constructeur de mesure). Ils ne remplacent pas l'attestation du harness, la reproductibilité, ni la validation de la provenance de l'environnement.


## Comparaison multiobjectif des candidats

Le module expose une comparaison de vecteurs de métriques pour préparer un portefeuille de candidats. Une comparaison exige exactement le même ensemble de dimensions renseignées : les vecteurs incomplets ou non comparables sont déclarés `incomparable`, jamais complétés par des zéros. Les métriques de coût sont minimisées ; le débit est maximisé. Un candidat domine un autre s'il n'est moins bon sur aucune dimension commune et strictement meilleur sur au moins une. Les compromis restent incomparables et peuvent appartenir à la frontière de Pareto. Les vecteurs équivalents ont les mêmes valeurs sur toutes les dimensions renseignées.

Cette primitive ne constitue pas encore un portefeuille persistant : la collecte des mesures, la sélection du corpus, les seuils de contraintes, les statistiques et l'algorithme de maintien de la frontière restent à intégrer au pipeline d'amélioration.


## Contraintes dures sur les optimisations

La frontière de Pareto ne suffit pas à elle seule : un candidat peut être non dominé tout en dépassant une limite opérationnelle impérative. `MetricVectorBounds` ajoute donc des garde-fous indépendants et sans allocation. Les coûts (temps, latence, mémoire, allocations, énergie, réseau et E/S) acceptent une borne supérieure ; le débit accepte une borne inférieure. Une dimension exigée mais absente du vecteur fait échouer la validation. Les bornes sont inclusives. Cette primitive permet d'exprimer des SLO et budgets Green & Fast sans transformer un compromis multiobjectif en acceptation automatique. Elle n'est pas encore reliée à une boucle de benchmark ou à un portefeuille persistant de candidats.


## Explicabilité obligatoire des changements

Toute correction, optimisation ou refactorisation doit être accompagnée d'une explication structurée et liée cryptographiquement au candidat. Une transaction sans explication complète est rejetée avant toute vérification.

Le contrat `Explanation` distingue explicitement dix rubriques :

1. problème observé ou objectif ;
2. faits observés ;
3. inférences tirées de ces faits ;
4. hypothèses restant à confirmer ;
5. garanties formelles réellement établies, ou déclaration explicite qu'aucune n'est revendiquée ;
6. justification de la transformation retenue ;
7. alternatives considérées et raisons de leur rejet ;
8. effets attendus ;
9. risques et effets secondaires possibles ;
10. plan de validation.

Les textes sont bornés et possédés par la transaction : ils sont copiés dans la proposition, et non conservés comme des slices mutables appartenant à l'appelant. Un digest SHA-256 déterministe couvre les dix rubriques, le digest du dossier d'évidence et jusqu'à seize liens d'évidence typés. Chaque lien associe un type (fait observé, support d'inférence ou d'hypothèse, certificat formel, résultat de test/différentiel/benchmark, source, analyse d'alternative ou de risque), le digest de l'affirmation concernée et le digest de l'artefact qui l'étaye. Les liens sont bornés, ordonnés et obligatoires ; un lien incomplet ou un artefact sans digest est refusé. Le digest de décision est capturé à la préparation, contrôlé à l'enregistrement de chaque reçu, à la vérification et juste avant l'autorisation de commit. Toute modification, même accompagnée d'un nouveau digest, rejette définitivement la transaction. Le digest capturé est inclus dans l'autorisation de commit ; l'applicateur doit donc refuser un patch si l'explication ne correspond plus à celle qui a été autorisée.

Ce scellement garantit l'intégrité de l'explication par rapport à la proposition, pas la véracité de son contenu. Le digest d'évidence et chaque référence d'artefact doivent être résolus vers un dossier immuable contenant les traces, reproductions, benchmarks, rapports et certificats. Le schéma actuel lie les références, mais le résolveur de ces artefacts et la vérification de leur contenu restent à implémenter. Une hypothèse bien formulée reste une hypothèse ; une explication ne remplace ni les tests, ni le différentiel, ni une preuve kernel.

Le moteur devra également produire l'explication dans une forme lisible par l'humain et une représentation structurée exploitable par Heaven : liens vers les nœuds source/Core/MIR, symboles concernés, provenance, dépendances, métriques avant/après, obligations et résultats de validation. Les faits, inférences, hypothèses, décisions de politique et garanties formelles ne doivent jamais être fusionnés dans un champ narratif indifférencié.
