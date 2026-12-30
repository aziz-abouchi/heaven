# Developer Experience: boucle de changement vérifiable

Statut : proposition d'architecture et de critères d'acceptation. Les capacités décrites ci-dessous ne sont pas déclarées implémentées par ce document.
Issue de coordination : #877.

## Objectif

Réduire le délai entre une intention, une modification, son diagnostic et une validation reproductible, sans masquer les limites ni introduire d'exécution implicite. La boucle de référence est :

`intent → edit → diagnostics → impact → tests/proofs → build/run → benchmark → review → commit`.

## Contrat commun de provenance

Tout résultat durable (diagnostic, test, preuve, build, exécution, benchmark) doit référencer autant que possible :
- commit source et empreinte de l'arbre de travail (dirty/clean, empreinte des changements) ;
- cible, backend, options et versions des outils ;
- identifiants des entrées, fixtures, graines et dépendances ;
- statut d'exécution et références des artefacts, avec empreintes cryptographiques ;
- relation explicite entre résultat et source.

Un cache ne peut être réutilisé que si toutes les entrées pertinentes sont identiques. Une absence de donnée n'est jamais convertie en zéro ou en succès.

## Statuts normalisés

| Statut | Signification |
|---|---|
| `pass` | Contrôle exécuté et réussi |
| `fail` | Contrôle exécuté et échoué |
| `unknown` | Information non disponible ou non déterminée |
| `stale` | Résultat calculé sur une entrée différente ou ancienne |
| `cached` | Résultat réutilisé avec provenance exacte |
| `measured` | Valeur obtenue par mesure et protocole identifié |
| `proved` | Énoncé dérivé dans un système de preuve identifié |

Ces statuts ne sont pas interchangeables. Un test réussi n'est pas une preuve formelle ; un résultat caché n'est pas une nouvelle exécution.

## Capacités développeur

### 1. Command registry et palette
Les commandes sont enregistrées, typées et documentées. Chaque commande déclare arguments, capacités requises, disponibilité, annulation, effets, et compensation/undo si applicable. Palette clavier, recherche floue, raccourcis projet et historique. Aucun shell arbitraire ni contournement de permissions.

### 2. Feedback incrémental
Le LSP annule les analyses obsolètes, regroupe les diagnostics par cause tout en conservant chaque emplacement et expose la fraîcheur. Les diagnostics indiquent règle, contexte, type attendu/obtenu, et limites de l'analyse.

### 3. Impact sémantique
Un rapport relie changements de déclarations aux usages, types, effets, multiplicités, preuves, tests et API affectés. Chaque relation est accompagnée d'une justification observable. L'outil signale les zones non analysées au lieu de prétendre à une couverture exhaustive.

### 4. Recipes et DAG
Les recettes versionnées décrivent des étapes typées (diagnostics, tests ciblés, preuves, build, run, benchmark), leurs dépendances, budgets, parallélisme, annulation et reprise. L'exécution locale et CI partagent le même format et les mêmes règles de provenance.

### 5. Failure capsules
Une capsule minimale contient révision, empreinte dirty, cible, outil, commande structurée, entrées autorisées, seed, diagnostics, logs bornés et hashes. Les secrets sont expurgés avant export. Le replay s'effectue dans un workspace isolé et vérifie les hashes d'entrée.

### 6. Scratch workspaces
Les refactors et propositions sont testés dans un workspace jetable avec chemins, capacités, CPU, mémoire, durée et réseau explicitement bornés. L'application au workspace principal exige aperçu et approbation explicite. Le rollback est documenté.

### 7. Workspace health
Vue actionnable des contrôles échoués, preuves ouvertes, fichiers générés périmés, changements locaux, services indisponibles et pression de ressources. Les alertes sont dédupliquées et renvoient à leur artefact source.

### 8. Réparation assistée
Une correction est un patch proposé, jamais une mutation invisible. Elle doit lier diagnostic, hypothèse, fichiers modifiés, tests/proofs attendus, risques et rollback. La vérification est indépendante du générateur de patch.

## Mesures de l'expérience développeur

Mesurer séparément :
- délai modification → diagnostic (p50/p95) ;
- latence commande → résultat (p50/p95), froid et chaud ;
- durée des phases parser, elaboration, typing, MIR, backend, link ;
- taux de cache hit et raisons d'invalidation ;
- temps de tests/proofs ciblés et total ;
- taux de replay réussi des capsules ;
- précision/rappel de l'impact sur corpus de référence ;
- CPU, RSS, annulations, I/O et énergie seulement si l'instrumentation est valide.

Les mesures doivent préciser machine, versions, nombre d'échantillons, échauffements, ordre, dispersion et artefacts. Aucune affirmation de productivité ne découle d'une simple réduction de clics.

## Séquencement

- P0 : provenance, statuts et registre de commandes.
- P1 : feedback LSP, palette clavier, workspace health.
- P2 : semantic diff/impact et recipes DAG.
- P3 : capsules de panne, scratch workspaces et replay.
- P4 : réparation assistée avec patch approuvé.

## Risques et garde-fous

- Fuite de secrets : redaction et revue avant export.
- Exécution non autorisée : capacités minimales et commandes enregistrées.
- Résultat périmé : empreinte complète et statut `stale`.
- Impact incomplet : limites explicites et corpus d'évaluation.
- Course/cancellation : identité de tâche, annulation propagée et absence de publication de résultats obsolètes.
- Optimisation de cache incorrecte : invalidation conservatrice et possibilité de désactiver le cache.

## Critères d'acceptation

1. Une commande typée affiche précisément ses permissions et son état.
2. Une recette DAG exécute deux étapes indépendantes en parallèle borné, annule et reprend proprement.
3. Une modification produit un rapport d'impact avec preuves et inconnues explicites.
4. Une capsule est rejouée en isolation avec vérification des hashes.
5. Les workspaces scratch ne sortent pas des chemins/capacités autorisés.
6. Tous les résultats sont attachés à la provenance exacte.
7. Toute mutation propose un diff et nécessite une approbation.
8. Tests hermétiques et E2E couvrent données périmées, indisponibilité, annulation, secrets et isolation.

## Statut de maturité

Ce document est une spécification proposée. Il ne prouve pas l'implémentation de ces capacités. Les statuts doivent être actualisés depuis les tests, le code et les artefacts correspondants.
