# River: leases de continuation et restauration avant ré-enfilage

**Statut :** le scheduler conserve l'identité d'une continuation capturée et valide un jeton à usage unique. La capture réelle du contexte d'exécution et sa restauration par l'évaluateur ne sont pas implémentées par ce module.

## Contrat

Une tâche passe de `running` à `preempted` uniquement après que le runtime a fourni un identifiant non nul de continuation déjà capturée. Le scheduler conserve l'identité opaque, une génération monotone et l'identité stable de la tâche. Il ne capture ni ne sérialise la continuation.

`restoreAndRequeueContinuation` valide le jeton, appelle le callback de restauration fourni par le runtime et ne rend la tâche `ready` qu'après le succès de ce callback. En cas d'échec, la tâche reste `preempted` et garde le même identifiant et la même génération.

Le callback doit être transactionnel et exécuté sous la sérialisation du coordinateur runtime. Il ne doit pas ré-entrer dans le scheduler. L'API plus basse `requeueRestoredContinuation` reste une frontière d'assertion : l'appelant doit avoir effectué la restauration auparavant.

## Transitions

| État initial | Opération | État final |
|---|---|---|
| ready | `start` | running |
| running | `registerCapturedContinuation` | preempted |
| preempted | restauration réussie puis ré-enfilage | ready |
| preempted | restauration en échec | preempted |
| blocked | réveil événementiel valide | ready |

L'épuisement du budget CPU reste une mesure et ne crée jamais une continuation reprenable.

## Limites

- Le handle n'est pas le contexte machine : aucun registre, segment de pile, frame native ou état de thread OS n'est capturé ici.
- Le callback de restauration est fourni par le runtime et n'est pas encore relié à un moteur d'évaluation complet.
- La sérialisation du callback est une précondition du coordinateur, pas une propriété de thread-safety autonome du scheduler.
- Ces tests établissent les transitions couvertes, pas une preuve formelle du runtime préemptif.
