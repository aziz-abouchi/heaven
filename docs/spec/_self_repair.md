# Auto-correction et réparation transactionnelle de Heaven

**Statut :** première politique exécutable de transaction et d'autorisation de réparation. Ce document ne revendique pas encore une boucle autonome qui modifie réellement le dépôt ou le runtime.

## Exigence

Heaven doit pouvoir observer son propre fonctionnement, détecter un défaut, produire un diagnostic traçable, construire un candidat de correction, le vérifier indépendamment, puis l'accepter ou l'annuler. Cette capacité doit couvrir à terme le compilateur, le noyau de types et de preuves, les backends, le runtime, les bibliothèques, les outils et les spécifications.

Une proposition de correction n'est pas une correction validée. Un test réussi n'est pas une preuve formelle. Une sortie d'un moteur de recherche ou d'un LLM est une hypothèse tant qu'elle n'a pas passé les gates indépendants.

## Transaction actuelle

`src/knowledge/self_repair.zig` fournit une première machine d'état fail-closed :

`prepared -> verified -> authorized`

Branches terminales :
- `rejected` : une vérification échoue ou la révision source a changé ;
- `aborted` : abandon explicite avant commit.

Une proposition est liée à :
- un digest de l'état source ;
- un digest du candidat ;
- une révision source monotone ;
- une taille maximale du patch ;
- un budget maximal de travail de vérification.

Chaque reçu de vérification doit porter les deux digests exacts et l'identité du vérificateur. Les reçus d'une même transaction doivent provenir de vérificateurs distincts. Un reçu négatif rejette définitivement la transaction. Un reçu d'un autre candidat est rejeté. Une transaction vérifiée n'est autorisée à être commitée que si la révision courante est encore celle de la proposition.

Les gates obligatoires sont typage, tests unitaires, validation différentielle et audit de sécurité. L'appelant ne peut pas les désactiver. La preuve kernel est activée en plus lorsque la politique exige une preuve formelle.

Les gates disponibles sont :
- typage ;
- tests unitaires ;
- validation différentielle ;
- audit de sécurité ;
- preuve par le kernel.

La preuve kernel est optionnelle selon la politique : tous les correctifs ne disposent pas d'un théorème formalisé. En revanche, aucun résultat ne doit être étiqueté `proved` sans reçu de kernel et certificat vérifié par la base de confiance.

## Limites importantes

L'état `authorized` ne signifie pas que les fichiers ont déjà été modifiés : il représente uniquement une autorisation à usage unique pour un applicateur transactionnel distinct.

Le module actuel n'écrit aucun fichier, ne modifie aucun processus et n'exécute pas les vérificateurs. Il émet une autorisation de commit liée à un snapshot, destinée à un futur applicateur transactionnel. L'application atomique, le journal durable, le rollback des fichiers, le redémarrage contrôlé, la comparaison avant/après et la reprise après crash restent à construire.

Les digests sont fournis par l'appelant : leur calcul canonique et leur authentification doivent être reliés au ContentStore/HCF et à une racine de confiance. La diversité des identifiants de vérificateurs est un garde-fou structurel, pas une preuve cryptographique de leur indépendance. Les vérificateurs doivent être enregistrés dans un registre de confiance, avec version, binaire/contenu identifié, permissions et provenance.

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
- Un reçu relatif à un autre candidat ne peut jamais autoriser le commit.
- Un échec de vérification est terminal pour la transaction.
- Les limites de patch et de calcul sont vérifiées avant acceptation.
- Toute correction est reproductible, traçable et réversible.
- Une proposition, un résultat testé, une validation différentielle et une preuve formelle restent des statuts distincts.
- Aucun composant ne peut modifier la base de confiance et se déclarer lui-même digne de confiance.
