# Audit initial du scheduler et des frontières bloquantes

**Date** : 2027-01-01  
**Statut** : audit statique ciblé du commit de base `1ae691a5ada8853f8585ce6cb05c90209eaabf37`. Les observations doivent être reconfirmées sur le HEAD courant avant toute correction. Aucun benchmark ni test d'exécution n'est revendiqué.

## 1. Résumé

Le dépôt contient déjà des briques de scheduler et de continuation, mais les noms « Green » ou « preempted » ne suffisent pas à établir l'existence de processus légers préemptifs comparables à BEAM.

L'audit identifie au moins trois couches distinctes :
- `src/runtime/green.zig` : GreenScheduler dont `spawn` évalue immédiatement l'expression via `eval_fn`; le champ `thread` est optionnel et initialisé à null dans ce chemin.
- `src/runtime/scheduler/scheduler.zig` et `task.zig` : scheduler logique avec sélection de tâches, comptabilité CPU, états et identité de continuation capturée.
- `src/platform/*` : adaptateurs de plateforme, FFI et primitives natives, dont certaines peuvent bloquer.

Ces composants ne doivent pas être fusionnés conceptuellement sans vérifier leurs consommateurs et leurs invariants.

## 2. Observations de code

### 2.1 GreenScheduler

Dans `src/runtime/green.zig` :
- `spawn` appelle immédiatement `eval_fn` si elle est définie ;
- le commentaire précise que l'évaluation est séquentielle sur le store principal ;
- les tâches sont ajoutées avec état `done` ou `failed` dans ce chemin ;
- le champ `thread: ?platform.Thread` est initialisé à `null` ;
- `await` joint un thread seulement si un autre chemin l'a renseigné ;
- tâches et hooks restent dans des `ArrayListUnmanaged` et sont parcourus linéairement.

Conséquence : cette structure n'établit pas à elle seule un scheduler de processus légers réellement multiplexés. Il faut retrouver les autres chemins d'exécution, les appelants et les tests avant de décider si GreenScheduler est un prototype, une façade ou un composant actif.

### 2.2 Scheduler logique

Dans `src/runtime/scheduler/scheduler.zig` :
- `next` parcourt le tableau des tâches et sélectionne une tâche prête ;
- priorité et EDF utilisent une rotation des égalités ;
- `chargeCpu` comptabilise un temps CPU fourni par l'appelant ;
- le commentaire précise explicitement que l'épuisement du budget ne change pas l'état de la tâche et ne capture pas de continuation ;
- `registerCapturedContinuation` enregistre une continuation déjà capturée par l'évaluateur ; le scheduler ne capture ni ne sérialise lui-même son état.

Dans `src/runtime/scheduler/task.zig` :
- les états incluent `ready`, `running`, `blocked`, `preempted`, `finished` et `cancelled` ;
- le commentaire de `preempted` exige une continuation réellement reprenable ;
- `continuation_id` est un handle opaque, et non le contenu de continuation.

Conséquence : le modèle distingue correctement comptabilité CPU et préemption réelle. Il reste à démontrer le chemin complet : point sûr compilé → capture d'état → publication atomique → mise en file → reprise exactement une fois.

### 2.3 Frontière TLS bloquante

Dans `src/platform/tls.zig`, l'API haut niveau :
- appelle `SSL_connect` de façon synchrone ;
- dans `read`, boucle sur WANT_READ/WANT_WRITE et effectue `std.Thread.sleep(1_000_000)` entre tentatives ;
- expose donc un chemin qui peut bloquer le thread appelant, avec polling et sommeil.

Conséquence : si ce chemin est appelé depuis un worker du scheduler, il peut immobiliser ce worker. Il faut vérifier tous les call sites avant de le déplacer. Cible : TLS non bloquant intégré à l'event loop lorsque disponible, ou délestage borné vers un pool I/O bloquant, sans busy-wait ni boucle de sommeil sur un worker général.

### 2.4 Adaptateurs plateforme

`src/platform/shutdown.c` contient des branches Windows et Unix/macOS distinctes, ce qui confirme qu'une abstraction POSIX uniforme ne peut pas être présumée.

`src/platform/abi/abi.zig` est une façade de types et modules ABI, mais ce fichier seul ne prouve pas l'existence d'une ABI complète de workers, d'attente I/O ou de cancellation.

## 3. Actions techniques requises

1. Rechercher tous les usages de GreenScheduler, Scheduler, platform.Thread, continuation_id et chargeCpu.
2. Tracer le chemin d'exécution réel d'une tâche de son spawn à sa terminaison.
3. Déterminer si la capture de continuation est générée par MIR, par l'évaluateur ou par une couche runtime.
4. Définir les invariants de publication/reprise, génération, annulation et wakeup sans double exécution.
5. Cartographier les appels bloquants : TLS, DNS, fichiers, sockets, FFI et compilation dynamique.
6. Séparer workers CPU et pool I/O bloquant ; définir des limites et politiques de saturation.
7. Mesurer coût par tâche, allocations, mémoire, réveils, latence, fairness et débit.
8. Ne pas introduire work stealing, lock-free queues ou fibres stackful avant baseline et justification.

## 4. Invariants de correction à prouver ou tester

- Une tâche exécutable appartient à exactement une file ou est en cours d'exécution.
- Une continuation capturée n'est publiée qu'après capture complète et sûre.
- Une continuation ne peut être reprise qu'une fois par génération.
- Un wakeup, timeout et cancel concurrents ont un seul gagnant déterministe.
- Une tâche bloquée ne consomme pas de worker CPU.
- L'épuisement du budget ne rend jamais reprenable une tâche sans continuation valide.
- Aucun pointeur emprunté ne survit à la durée de vie garantie.
- La saturation du pool I/O est bornée et produit une erreur/backpressure explicite.
- L'annulation n'interrompt pas arbitrairement une fonction native non annulable.

## 5. Validation nécessaire

Avant modification :
- tests unitaires des transitions d'état ;
- tests concurrents wakeup/timeout/cancel ;
- tests de stale token et double resume ;
- tests de fairness et starvation ;
- tests de pool saturé et d'appel bloquant ;
- comparaison avec un modèle de référence séquentiel ;
- benchmark baseline reproductible.

Après modification :
- mêmes tests et oracle ;
- fuzz de séquences d'événements ;
- benchmark apparié avant/après ;
- vérification des cibles et docgen.

## 6. Statut

Les observations ci-dessus sont des constats de lecture de sources au commit indiqué, pas des résultats d'exécution. Les propriétés de correction ne sont pas déclarées prouvées. Les performances ne sont pas mesurées. Le prochain audit doit confirmer que les sources n'ont pas changé sur le HEAD courant.
