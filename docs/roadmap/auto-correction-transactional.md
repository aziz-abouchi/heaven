# Auto-correction et optimisation transactionnelles

## Objectif
Un moteur commun pour corriger Heaven, optimiser Heaven, corriger le code généré et analyser/corriger le code soumis.

## Pipeline
Observer → diagnostiquer → générer candidats → pré-vérifier → appliquer en transaction → vérifier indépendamment → accepter ou rollback.

## Origines et autorité
Séparer heaven_self, generated_code et submitted_code. Distinguer droit d'observer, proposer et modifier. Le code tiers peut être inspecté sans autorisation de mutation. Toute modification est limitée par une politique, des budgets et des capabilities.

## Contrat de changement
Chaque candidat conserve : objectif, faits observés, inférences, hypothèses, alternatives, justification, effets attendus, risques, patch, tests, mesures et garanties formelles. Corrections : conformité à une spécification. Optimisations : sémantique préservée et gain mesuré. Refactorisations : comportement observable préservé.

## Transaction
Préconditions et hash de base, journal durable, patch atomique, validation indépendante, commit ou rollback. Les vérificateurs ne sont pas certifiés par le candidat. Limites de temps/CPU/mémoire/réseau et arrêt d'urgence.

## Étapes
1. Inventorier capacités actuelles et issues #407/#408/#411/#412.
2. Définir format de diagnostic et dossier de preuve.
3. Introduire planification de patch sans mutation, puis sandbox et application transactionnelle.
4. Vérifier par tests, différentiel, typage et kernel checker.
5. Mesurer optimisations avant/après avec protocole #638.
6. Ajouter approbation/politiques par origine et rollback automatique.

## Statuts épistémiques
Proposé, appliqué, testé, validé par différentiel, mesuré, vérifié par kernel, prouvé sont distincts.
