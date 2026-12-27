# River — leases de continuation et préemption V1

**Statut :** machine d'états du scheduler et liaison à un handle opaque implémentées ; capture/restauration de la continuation d'exécution non intégrée.

## Contrat

Une tâche ne peut passer de `running` à `preempted` que si le runtime lui fournit un identifiant non nul de continuation déjà capturée. Le scheduler émet alors un jeton contenant :

- l'identité stable de la tâche ;
- l'identifiant opaque de la continuation ;
- une génération monotone propre à la tâche.

Le scheduler n'alloue pas, ne sérialise pas et ne copie pas la continuation. Il conserve uniquement son identité. Cela garde la capture hors du hot path générique et laisse la propriété de l'objet au moteur d'évaluation.

Le retour à `ready` se fait par `requeueRestoredContinuation`, après restauration effective par le runtime. Le jeton est à usage unique ; une génération ancienne, un mauvais identifiant ou une autre tâche sont rejetés.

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
- Pas encore de capture réelle du contexte machine, de sauvegarde des registres, de pile native, de transfert de propriété ou d'intégration au moteur d'évaluation.
- Pas encore de préemption asynchrone matérielle ni de garantie temps réel.

La prochaine tranche doit relier le handle à l'objet `Continuation` de `src/core/continuation.zig`, définir son propriétaire et son cycle de vie, puis prouver les invariants de restauration avant d'autoriser la reprise.
