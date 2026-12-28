# River — leases de continuation et préemption V1

**Statut :** machine d'états du scheduler et liaison à un handle opaque implémentées ; capture/restauration de la continuation d'exécution non intégrée.

## Contrat

Une tâche ne peut passer de `running` à `preempted` que si le runtime lui fournit un identifiant non nul de continuation déjà capturée. Le scheduler émet alors un jeton contenant :

- l'identité stable de la tâche ;
- l'identifiant opaque de la continuation ;
- une génération monotone propre à la tâche.

Le scheduler n'alloue pas, ne sérialise pas et ne copie pas la continuation. Il conserve uniquement son identité. Cela garde la capture hors du hot path générique et laisse la propriété de l'objet au moteur d'évaluation.

Le retour à `ready` est demandé par `requeueRestoredContinuation` après restauration effective par le runtime. **Limite de confiance actuelle :** le scheduler ne reçoit aucun reçu de restauration et ne peut pas vérifier que l'appelant a réellement restauré l'objet ; la méthode vérifie uniquement le jeton bearer, son identité, sa génération et son état. Un appelant qui possède le jeton peut donc ré-enfiler prématurément la tâche. Le contrat « après restauration » est une précondition imposée au runtime appelant, pas une garantie démontrée par cette API. Le jeton est à usage unique ; une génération ancienne, un mauvais identifiant ou une autre tâche sont rejetés.

## Transitions

| État initial | Opération | État final | Condition |
|---|---|---|---|
| ready | `start` | running | tâche prête |
| running | `registerCapturedContinuation` | preempted | handle non nul, génération disponible |
| preempted | `requeueRestoredContinuation` | ready | continuation restaurée et jeton exact |
| blocked | `wake` | ready | événement attendu arrivé |
| preempted | `wake` | refus | une continuation ne se réveille pas comme un blocage I/O |

L'épuisement du budget CPU reste une mesure, pas une préemption. Le scheduler ne fabrique pas une continuation à partir d'un compteur de temps.

## Garanties et limites

- Pas de pointeur conservé dans le tableau de tâches ; seuls des identifiants sont stockés.
- Génération monotone avec rejet explicite en cas de dépassement.
- Reprise à usage unique et protection contre les jetons périmés.
- **Non garanti par l'API actuelle :** la restauration effective avant ré-enfilage ; un reçu opaque émis par le propriétaire de la continuation ou une opération atomique restore-and-requeue est requis.
- Pas encore de capture réelle du contexte machine, de sauvegarde des registres, de pile native, de transfert de propriété ou d'intégration au moteur d'évaluation.
- Pas encore de préemption asynchrone matérielle ni de garantie temps réel.

La prochaine tranche doit relier le handle à l'objet `Continuation` de `src/core/continuation.zig`, définir son propriétaire et son cycle de vie, remplacer le jeton bearer par un reçu de restauration émis par ce propriétaire (ou une opération atomique), puis vérifier les invariants avant d'autoriser la reprise.


## Restore-before-requeue contract

A continuation lease is not proof that the evaluator's execution state has
actually been restored. The scheduler must not infer restoration from possession
of a token alone.

The scheduler now exposes `restoreAndRequeueContinuation(task, token, context,
restore)`. It validates task identity, continuation identity, generation and
preempted state before invoking the runtime-owned restoration callback. Only
after that callback succeeds does it consume the task-side continuation handle
and transition the task to `ready`.

The callback is required to:
- restore the continuation transactionally, or leave the evaluator state
  unchanged on failure;
- avoid re-entering the scheduler;
- run under the runtime coordinator's serialization discipline.

If restoration fails, the task remains `preempted`, the continuation identity
and generation remain attached, and the task is not selectable. Tests cover
both failure preservation and successful one-shot requeue.

The older `requeueRestoredContinuation` API remains a lower-level assertion
boundary: callers using it are responsible for having completed restoration
before calling. Runtime integrations should prefer `restoreAndRequeueContinuation`.

This still does not capture machine registers, stack segments, native frames,
or OS thread state. It only enforces the scheduler transition around a
runtime-provided restoration operation.
