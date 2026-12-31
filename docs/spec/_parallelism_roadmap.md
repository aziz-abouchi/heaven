# Parallélisme Heaven — état réel et trajectoire

**Audit : 2026-12-30.** Ce document distingue les capacités présentes des objectifs. Il remplace l'ancienne description erronée d'un scheduler préemptif et l'idée qu'un pool multi-worker pourrait être activé immédiatement.

## 1. Trois axes indépendants

| Axe | Définition | État vérifié |
|---|---|---|
| Concurrence logique | Plusieurs tâches/acteurs progressent par entrelacement | Fondations présentes ; cycle d'exécution/reprise incomplet |
| Parallélisme local | Plusieurs tâches s'exécutent simultanément sur plusieurs workers OS | Non livré : scheduler mono-coordinateur, aucun pool multi-worker activé |
| Distribution | Plusieurs nœuds exécutent et coordonnent des tâches | Transport/signaling partiels ; pas de scheduler distribué ni migration d'acteurs |

Le parallélisme de compilation/CI et le parallélisme de données sont deux axes supplémentaires ; ils ne prouvent ni le parallélisme du runtime, ni la distribution.

## 2. État de départ vérifié

- `src/runtime/scheduler/scheduler.zig` sélectionne des tâches prêtes, mais `next()` scanne le tableau complet ; `wakeActor()` scanne aussi les tâches. Voir #769.
- Les tâches possèdent des états `ready/running/blocked/preempted/finished/cancelled`, mais l'état `preempted` n'est pas alimenté par une continuation d'évaluateur complète.
- `src/core/continuation.zig` fournit des structures de capture symboliques ; la reprise d'un évaluateur réel, l'ownership one-shot et le transfert sûr ne sont pas démontrés.
- L'épuisement du budget CPU ne capture pas automatiquement une continuation : il ne faut jamais replanifier un calcul depuis son entrée en prétendant l'avoir repris.
- `src/runtime/actor/mailbox.zig` utilise une ArrayList non thread-safe. La PR #959 propose une première linéarisation actor/lifecycle, mais elle n'est pas une autorisation MPSC/MPMC ni un feu vert multi-worker.
- Le chemin signaling conserve un modèle worker/thread par connexion ; le reactor I/O multiplexé est suivi par #724.
- Aucun benchmark 1k/10k/100k processus ne justifie actuellement une revendication de capacité OTP à grande échelle.

## 3. Gates d'implémentation

### P0 — sûreté du modèle logique
- Unifier le propriétaire canonique des processus : Engine Process, Actor/Registry et Scheduler Task ne doivent pas devenir trois runtimes concurrents.
- Fixer les contrats PID/TaskId/ContinuationId/WorkerId, lifecycle, mailbox, message ownership et shutdown.
- Linéariser send/receive/close/stop, admission bornée et transfert de payload (#726, #772).
- Connecter wakeup mailbox → scheduler sans lost wakeup, double enqueue ni réveil d'une génération périmée.

### P1 — ordonnanceur scalable et équitable
- Remplacer le scan global par ready queues adaptées aux politiques réellement supportées ; index ActorId → handle générationnel (#769).
- Définir séparément FIFO, priorité stricte, priorité équitable avec aging/budget, et EDF. Ne pas promettre fairness inter-priorités sans garantie explicite (#770).
- Préserver un mode déterministe de référence et tester toutes les transitions.

### P2 — I/O asynchrone
- Ajouter un reactor/poller natif à registrations opaques générationnelles, timers et cancellation (#724).
- Déplacer signaling/socket/timer hors des workers de calcul.
- Gérer partial read/write, EOF, WouldBlock, backpressure, deadlines et quotas sans polling 1 ms ni thread par connexion.

### P3 — continuations réellement reprenables
- Capturer un état MIR/Core complet : PC, frames, locals, valeurs déjà évaluées, handlers/effects, ressources et cleanup.
- Première sémantique one-shot : capture transfère l'ownership, resume consomme, cancel/drop libère exactement une fois.
- Safepoints explicites ; aucun preemption arbitraire au milieu d'un code natif sans stack maps et protocole de reprise.
- QTT doit empêcher la duplication de ressources linéaires lors de capture, clone, migration et reprise.

### P4 — pool multi-worker local
- Pool fixe borné, pas un thread par acteur ; queues locales et work stealing seulement après mesures.
- Un acteur/processus n'a jamais deux exécuteurs simultanés.
- Aucun Store mutable partagé sans partitionnement ou synchronisation démontrée.
- Tests de stress send/wake/cancel/shutdown, races, OOM, fairness et exactitude des comptes.
- Comparer 1/2/4/8/16 workers et mesurer RSS, allocations, threads, débit, p50/p95/p99, copies et énergie.

### P5 — supervision et OTP
- Links/monitors, EXIT reasons, trap-exit, supervision trees, restart intensity, budgets hiérarchiques et structured concurrency.
- Le redémarrage ne doit pas masquer les fuites d'ownership ou rejouer des effets non idempotents.
- MPST progression et protocoles typés s'ajoutent à un runtime de processus déjà sûr ; ils ne le remplacent pas.

### P6 — distribution et résilience
- Identité cryptographique de nœud, trust roots, enrollment/membership, révocation et capabilities par opération (#706, #713).
- Transport versionné, quotas, anti-replay/downgrade, backpressure et provenance.
- Exchange de jobs/proofs vérifiables, puis placement, migration, partition/rejoin, supervision inter-nœuds et hot upgrade.
- Le peer distant n'est jamais une autorité de preuve : vérifier localement les certificats et politiques.

## 4. Critères de sortie

Aucun jalon n'est activé par simple présence d'une API ou d'un prototype. Chaque gate exige :
- invariants écrits et failure modes fail-closed ;
- tests positifs, négatifs, déterministes, stress et allocation-failure ;
- preuve ou justification documentée de l'ownership et des transitions ;
- benchmarks reproductibles avec charge et matériel décrits ;
- CI verte sur le commit exact.

## 5. Règle de vocabulaire

- Concurrence logique ≠ préemption.
- Préemption ≠ parallélisme multicœur.
- Plusieurs workers ≠ distribution.
- TCP/WebRTC signaling ≠ identité/authentification de nœud.
- MPST runtime checks ≠ progression distribuée garantie.
- Tests de stress ≠ preuve formelle.
- Un objectif de 100k acteurs ≠ capacité mesurée.

La cible est un runtime à processus légers, mailboxes bornées, continuations reprenables, scheduler équitable, workers bornés et distribution Zero Trust. Cette cible reste un programme d'implémentation, pas l'état actuel de Heaven.
