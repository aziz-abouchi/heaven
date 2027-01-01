# River : continuations, scheduler préemptif et flux

## Objectif
Construire le modèle d'exécution River sans assimiler concurrence, préemption et parallélisme multi-cœur.

## Invariants préalables
- Continuation réellement reprenable, one-shot ou multi-shot selon un type explicite.
- Ownership QTT transféré sans alias mutable non autorisé.
- Cancellation, deadlines, erreurs et cleanup définis à chaque suspension.
- Mailbox et scheduler ont des contrats de linéarisation et d'ordre documentés.
- Worker pool multi-thread seulement après sûreté du transfert inter-workers.

## Étapes
1. Spécifier l'état d'une continuation suspendue/reprise/annulée.
2. Stabiliser mailbox, admission et ordre des messages (#726).
3. Relier timers, deadlines et receive reprenable (#666).
4. Construire scheduler préemptif coopératif/borné avec budgets CPU/mémoire/temps.
5. Introduire worker pool après gates de continuation et ownership (#467).
6. Ajouter backpressure, streams, cancellation et tests de charge (#719).

## Mesures
Latence p50/p95/p99, throughput, queue depth, temps suspendu/actif, migrations, CPU, RSS, allocations et énergie package si scope valide. Aucun claim de parallélisme tant que plusieurs workers OS exécutent réellement en simultané.
