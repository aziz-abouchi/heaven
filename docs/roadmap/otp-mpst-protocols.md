# Heaven OTP et MPST

## Objectif
Faire des protocoles typés le contrat de communication des processus, superviseurs et services distribués.

## MPST
- Global/local/session types, projection et vérification de cohérence.
- Protocoles asynchrones, choix/branchements, récursion, délégation et compatibilité de versions.
- Progression, absence de communication invalide et préservation de session, selon hypothèses explicites.
- Monitoring runtime pour frontières dynamiques et pairs non vérifiés.

## OTP
- Processus légers, GenServer/StateMachine, supervision, registry, applications et distribution.
- Stratégies de restart, budgets, backoff, isolation et journal de récupération.
- API locale optimisable sans imposer RPC ; transport distant distinct.

## Étapes
1. Consolider le protocole de négociation/version (#547).
2. Définir le mapping MPST ↔ mailbox/continuations (#666, #726).
3. Spécifier processus, liens, moniteurs et superviseurs.
4. Implémenter une tranche locale avec crash/restart déterministes.
5. Étendre à distribution authentifiée, versionnée et testée en réseau adversarial (#709, #716).
6. Vérifier progression et sécurité sur modèles bornés, puis preuves kernel lorsque disponibles.

## Règle
Ne pas appeler « preuve de deadlock freedom » un test de stress ou un monitoring dynamique.
