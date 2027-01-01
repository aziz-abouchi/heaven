# Assistant de développement piloté par les types et les preuves

**Statut :** planificateur et validateur de contexte implémentés ; génération de code, exécution des vérificateurs et modification des sources non implémentées.

## Rôle

`src/knowledge/dev_assistant.zig` prépare des requêtes bornées à destination des moteurs relationnels enregistrés. Il ne transforme pas directement un résultat de recherche en modification du programme et ne confère aucun statut de preuve.

## Tâches prises en charge par le planificateur

- Complétion de hole ; inférence de type ; diagnostic d'erreur de type ; découverte d'instance.
- Dérivation d'usage d'API ; synthèse de motif ; génération de propriété ; planification de refactorisation.
- Recherche d'obligation de preuve ; explication de contrainte.

Le planificateur ne sélectionne que les moteurs miniKanren et Prolog actuellement enregistrés, via la capacité `relational_logic`. Il ne fabrique pas d'adaptateur Lean, Rocq, SMT ou LLM inexistant. La requête est supposée déjà élaborée et bornée ; `plan` est une primitive bas niveau, tandis que `prepare` et `prepareHole` sont les entrées à privilégier.

## Contexte typé

Le `DevelopmentContext` emprunte un Core Store et transporte : identité de snapshot, référence exacte du hole, type attendu, variables locales et quantités QTT, effets autorisés, capacités et obligations. `prepareHole` dérive l'identifiant depuis le nœud Core réel. `validateContext` contrôle les références, doublons et plafonds avant dispatch. Le Store et ses buffers doivent rester vivants et immuables pendant l'exécution.

Ces contrôles sont structurels : ils ne constituent ni un typecheck, ni une vérification d'effets, ni une preuve de l'obligation.

## Acceptation

Chaque tâche choisit une politique : `proposal_only`, `require_typecheck`, `require_tests` ou `require_kernel_proof`. Les reçus sont liés à la fois au snapshot source et au digest du candidat. Un reçu ancien ou relatif à un autre candidat ne satisfait pas le plan courant. La preuve exige un reçu de kernel en plus du typecheck.

`proposal_only` autorise uniquement la présentation d'une proposition. `may_edit_source` reste faux. Les validations de tests et de preuve doivent provenir de gates indépendants ; le planificateur ne les exécute pas et ne les authentifie pas cryptographiquement.

## Limites et suites

1. Construire une représentation de requête structurée au lieu de demander au caller un texte déjà élaboré.
2. Lier le contexte à un snapshot Core immuable et à des digests canoniques authentifiés.
3. Ajouter un vérificateur de type complet, incluant le noyau dépendant et QTT, sans confondre l'état actuel du typechecker partiel avec une garantie.
4. Exécuter les gates avec budgets, provenance des binaires, timeouts, isolation et reçus signés.
5. Construire les adaptateurs de recherche/synthèse manquants et la génération de candidats.
6. Relier les candidats au moteur transactionnel d'auto-correction, puis à l'applicateur atomique et au rollback.

Le planificateur est donc une couche de préparation/contrôle, pas encore un assistant qui complète réellement les trous ou réécrit du code.
