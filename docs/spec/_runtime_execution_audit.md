# Runtime Heaven — audit d'exécution et architecture de convergence

**Date** : 2026-12-25  
**Base auditée** : `main` à `8bc01cf52b7619f11de16be5d1e67f0ffe98f7b7`  
**Statut** : audit architectural et décision de séquencement. Ce document ne prétend pas que les mécanismes cibles sont implémentés.

Ce document devient le point d'entrée transversal pour réconcilier continuations, effets, tâches, acteurs, supervision, préemption, QTT et distribution. Les spécifications de domaine restent les références détaillées de leur mécanisme, mais aucune ne doit être lue isolément lorsqu'elle contredit les invariants ci-dessous.

## 1. Conclusion exécutive

Heaven possède déjà plusieurs briques réelles :

- `perform` / `handle_rec` avec capture de signal, handlers imbriqués et reprise one-shot par état ;
- prompts délimités et tokens `@prompt` / `@throw` ;
- safepoints de fuel/réductions et interruption par budget ou timer ;
- scheduler de tâches avec états, priorités et échéances ;
- `yield state` qui permet une itération explicite par état ;
- processus `spawn` / `tell` / `recv` / `run` dans l'évaluateur ;
- mailbox, acteur, cycle de vie et registre Zig séparés ;
- OTP en Heaven pur : GenServer et stratégies de supervision, avec des liens/trap-exit dans le prototype ;
- MPST et traces de protocole ;
- mécanismes de capacités.

Mais ces briques ne forment pas encore une seule machine d'exécution. En particulier :

1. les continuations capturées ne sont pas encore la continuation exacte de l'évaluateur ;
2. `handle_rec` reprend par boucle et nouvel état, pas par restauration générale du point d'exécution ;
3. `yield state` reprend un calcul conçu comme machine à états, pas une expression arbitraire ;
4. l'épuisement du budget sans continuation entraîne l'annulation, pas une préemption reprenable ;
5. les deux modèles de processus/mailbox ne sont pas unifiés ;
6. la supervision OTP et la structured concurrency ne sont pas articulées ;
7. QTT n'est pas encore un vérificateur de propriété des ressources utilisable comme garantie runtime ;
8. la distribution de processus avec état n'est pas implémentée.

**Décision :** ne pas développer davantage les couches supérieures (Workbench observatoire distribué, APIs d'acteurs supplémentaires, migration de processus) avant d'avoir une machine locale de suspension/reprise cohérente et testée. Les usages Hab qui reposent sur des capacités déjà réelles peuvent continuer indépendamment.

## 2. Inventaire des mécanismes présents

### 2.1 Effets et continuations

| Élément | Implémentation observée | Garantie réelle |
|---|---|---|
| `perform` hors `handle_rec` | `Engine.last_performed`, dispatch IO éventuel | signal/valeur expérimentale, sans continuation |
| `handle` | évaluation puis lecture du slot `last_performed` | mécanisme historique, ne pas confondre avec un handler algébrique complet |
| `handle_rec` | `RecCtx`, pile de prompts, `PendingCapture`, `SuspendRequested` | capture du signal vers le handler le plus proche ; reprise one-shot via nouvel état |
| `k` de `handle_rec` | magic `__handle_rec_k` | demande au `handle_rec` de reboucler avec un nouvel état |
| `@prompt` / `@throw` | tokens et records délimités | transfert non-local délimité ; capture symbolique conditionnelle |
| `CaptureStack` | frames symboliques (expression, environnement, phase/compteurs) | structure de capture, pas encore une machine de reprise certifiée |

Dans `engine_expr.zig`, `perform` construit un `PendingCapture` et remonte `SuspendRequested`. La continuation `cont` n'est renseignée que lorsque `engine.capturing` est actif. Le handler `handle_rec` traite le signal correspondant au prompt, puis appelle le handler. Lorsque le handler appelle `k`, `__handle_rec_k` pose un nouvel état et provoque une nouvelle itération de la boucle `handle_rec`.

Cela fournit une sémantique utile de boucle à effets, mais ne restaure pas le segment capturé comme le ferait une continuation générale. Les arguments déjà évalués, les effets intermédiaires et le point précis de reprise ne sont pas encore représentés comme un état exécutable universel.

**Vocabulaire normatif :** réserver « continuation capturée » à un objet qui permet effectivement de reprendre au prochain pas sémantique. Pour le comportement actuel de `handle_rec`, parler de « reprise par état » ou « boucle de handler one-shot ».

### 2.2 Safepoints, yield et scheduler

| Élément | Implémentation observée | Garantie réelle |
|---|---|---|
| `evalWithBudget` | fixe `reductions`, convertit `SuspendRequested` en `.suspended` | interruption/abandon contrôlé |
| `evalWithRetry` | augmente le budget et relance depuis le début | calcul pur redémarrable uniquement |
| timer/signal | flag de préemption vérifié aux points d'évaluation | interrompt une évaluation ; ne la rend pas reprenable |
| `add_task` | stocke corps, état initial et métadonnées | enregistrement d'une tâche |
| `yield new_state` | `PendingCapture.yield_task`, le scheduler remplace l'état puis remet la tâche `.ready` | reprise coopérative d'une machine à états explicite |
| `schedule` | sélectionne les tâches `.ready`, exécute leur corps avec budget | ordonnanceur prototype ; ce n'est pas encore une préemption générale |
| budget épuisé | tâche `.cancelled` en l'absence de continuation reprenable | aucune reprise automatique |

Le scheduler de `src/runtime/scheduler/scheduler.zig` sélectionne une tâche prête par priorité ou échéance. Le chemin `schedule` de `engine_expr.zig` exécute le corps avec `evalWithBudget`. Si le corps émet `yield state`, le nouvel état est enregistré et le corps pourra être rappelé. Si le budget expire sans capture `yield_task`, la tâche est annulée. Le code évite explicitement de redémarrer le corps depuis son entrée, ce qui pourrait répéter des effets.

La valeur `.preempted` de `TaskState` est réservée à une continuation réellement reprenable. Elle ne doit pas être utilisée comme synonyme de « budget épuisé ».

**Vocabulaire normatif :**
- « interruption » : l'exécution courante est arrêtée ;
- « abandon » : elle ne sera pas reprise ;
- « yield par état » : le programme fournit explicitement l'état de sa prochaine itération ;
- « suspension » : l'état d'exécution est conservé ;
- « préemption reprenable » : une tâche arbitraire reprend au prochain pas sémantique sans rejouer les effets précédents.

Seul le dernier sens justifie la promesse de préemption générale.

### 2.3 Deux modèles d'acteurs à réunir

Le dépôt contient deux familles distinctes.

**Processus de l'évaluateur** — `Engine.Process` dans `src/core/engine_expr.zig` :
- identifiant local entier ;
- mailbox de `expr.Id` dans le Store courant ;
- handler et état Core ;
- liens, `trap_exit`, `alive` et raison de crash ;
- magics `spawn`, `tell`, `recv`, `run` ;
- `run` draine les messages et évalue le handler avec un budget.

**Acteurs runtime Zig** — `src/runtime/actor/` :
- `Actor` avec `Lifecycle`, `Mailbox` et priorité ;
- mailbox FIFO de payloads octets possédés ;
- `ActorRegistry` indexé par `ActorId` ;
- `makeTask` produit une tâche liée à l'identifiant d'acteur.

Depuis la tranche C1 (25-12-2026), `Mailbox.Limits` borne les files runtime Zig :
- 1 024 messages par défaut ;
- 64 KiB par payload ;
- 1 MiB de payloads cumulés ;
- limites configurables, avec `null` explicite pour désactiver une borne ;
- rejet `Full`, `PayloadTooLarge` ou `ByteLimitExceeded` avant mutation de la file ;
- suivi exact de `queuedBytes()`, y compris après receive/clear ;
- échec contrôlé avant débordement des identifiants de message.

Cette borne limite l'accumulation. `send` reste l'API de commodité qui copie le payload dans l'allocateur de la mailbox ; `sendOwned` accepte un buffer déjà alloué par un allocateur compatible avec celui de la mailbox et en transfère la propriété sans copie après admission réussie. La mailbox, puis le consommateur après `receive`, libèrent le buffer avec l'allocateur de la mailbox. En cas de rejet, le caller conserve le buffer et doit le libérer avec son allocateur d'origine. Si la compatibilité n'est pas garantie, il faut utiliser `send`. Cela évite une copie à cette frontière pour les producteurs qui peuvent transférer un buffer, mais ne supprime pas les allocations éventuelles en amont ni ne constitue encore un stockage en région partagé.

Ces deux modèles ne sont pas interchangeables : l'un transporte des identifiants Core liés à un Store, l'autre des buffers d'octets. Il ne faut ni supprimer l'un sur la seule base de son nom, ni maintenir deux sémantiques d'acteur concurrentes.

**Décision :** faire converger ces deux implémentations derrière un contrat d'acteur unique, avec une séparation explicite entre :
- message local Core (référence valide dans le Store propriétaire) ;
- message transférable (payload sérialisé, sans pointeur ni `Id` local implicite).

Le transport interne peut conserver une représentation optimisée, mais l'API observable doit préserver ordre, propriété, erreurs et limites de mailbox.

### 2.4 OTP, supervision et structured concurrency

Le dépôt possède :
- `core/std/otp/supervisor.hvn` : stratégies `one_for_one`, `one_for_all`, `rest_for_one`, liens et `trap_exit` ;
- des champs de liens et de terminaison dans `Engine.Process` ;
- des prototypes GenServer et des tests associés.

Toutefois, `docs/spec/_concurrency.md` acte aussi la structured concurrency comme politique de faute. Les documents ne définissent pas encore comment les deux modèles se composent.

**Décision d'architecture : deux niveaux complémentaires, pas un choix exclusif.**

- **Tâches structurées** : enfants temporaires appartenant à un scope lexical (requête, opération, composant, traitement). Le scope attend ou annule ses enfants avant de sortir.
- **Acteurs supervisés** : processus persistants, explicitement détachés d'un scope court et rattachés à un arbre de supervision. Leur durée de vie est gouvernée par OTP.
- **Tâches internes d'un acteur** : structurées dans le scope de traitement du message, sauf transfert explicite de propriété.

Un acteur ne doit donc pas être automatiquement annulé à la fin de chaque appelant qui lui a envoyé un message. En revanche, les tâches temporaires lancées pour traiter ce message doivent être rattachées au scope du traitement.

Cette décision préserve l'isolation et le modèle « let it crash » d'Erlang sans autoriser des tâches anonymes orphelines.

### 2.5 QTT et propriété

Le dépôt possède une syntaxe et des vérifications locales de multiplicité, mais la vérification QTT n'est pas complète sur tout le pipeline. Le checker dépendant est encore un stub et les quantités de paramètres ne sont pas toutes propagées au Core.

QTT ne doit donc pas encore être présentée comme une garantie de sûreté mémoire des continuations.

La future intégration devra traiter explicitement :
- transfert des ressources linéaires lors de la capture ;
- consommation unique lors de la reprise ;
- destruction unique lors de l'annulation ou de l'échec ;
- interdiction du double-resume et du double-drop ;
- racines Store/Env conservées pendant toute la durée de vie de la continuation ;
- distinction entre valeurs effacées, uniques et partagées.

Les budgets CPU, mémoire, échéance et énergie sont des métadonnées runtime, non des multiplicités QTT.

### 2.6 Distribution

État constaté :
- Swarm évalue des tâches sans état ; cela n'est pas une migration d'acteur.
- HVN1 sérialise un Store entier ; `copyIdBetweenStores` copie un seul `Id`.
- les PID des prototypes locaux ne portent pas encore de tuple NodeId/ProcessId/Generation ;
- la mailbox Core contient des `expr.Id` dépendants du Store local.

La distribution d'acteurs avec état exige donc au préalable :
1. un identifiant distribué stable et une génération ;
2. une représentation transférable des messages ;
3. la clôture sérialisable du code et des valeurs nécessaires ;
4. un modèle de capabilities déléguées et révocables ;
5. les garanties de reprise, annulation et supervision locale ;
6. un protocole de livraison, doublons, ordre et reconnexion.

Ne pas confondre « envoyer une tâche sans état à un worker » avec « migrer un acteur et son état ».

### 2.8 — Réveil explicite des tâches bloquées (2026-12-26)

`Scheduler.wake(index)` fournit une transition contrôlée `.blocked -> .ready` après l'arrivée de l'événement attendu. Un index invalide ou un état autre que `.blocked` est rejeté sans mutation.

Cette primitive ne réveille pas encore automatiquement une tâche à l'arrivée d'un message dans une mailbox. Elle ne transforme jamais `.preempted` en `.ready` : une tâche préemptée exige d'abord la restauration de sa continuation possédée. Le branchement mailbox/actor reste un lot distinct.
### 2.7 — Comptabilisation CPU par tâche (2026-12-26)

Le scheduler expose désormais un compteur `Task.cpu_consumed_ns` et `Scheduler.chargeCpu(index, elapsed_ns)`. L'appelant fournit une durée CPU mesurée pour la tâche ; le scheduler l'accumule avec détection de débordement et indique `unbudgeted`, `within_budget` ou `exhausted`.

Ce mécanisme est strictement comptable :
- `cpu_budget_ns` est l'allocation CPU totale configurée pour la tâche ;
- atteindre ou dépasser cette allocation produit `exhausted` ;
- le dépassement ne modifie pas `Task.state` et ne capture aucune continuation ;
- les erreurs d'index ou de débordement ne modifient pas le compteur ;
- l'énergie reste une métadonnée sans mesure ni comptabilisation dans ce lot.

Il s'agit d'une primitive de mesure/attribution, pas d'un timer, d'un quota appliqué automatiquement, ni d'une préemption. Le raccordement au provider de temps CPU et au contrat de suspension reste à faire.

Le profiler existant (`src/core/profiler.zig`) calcule `cpu_time_ns` à partir de `getResourceUsage()` du **processus entier** (`RUSAGE_SELF` sur Linux/Darwin), pas d'une tâche ni d'un thread isolé. Cette valeur ne doit donc pas être passée telle quelle à `chargeCpu` pour une tâche particulière lorsque plusieurs tâches ou workers partagent le processus : cela attribuerait plusieurs fois le même CPU. Un provider task-scoped devra utiliser une source réellement attribuable (par exemple une horloge CPU de thread lorsque le worker est dédié), ou annoncer `unavailable` ; la somme des durées murales ou un delta de processus ne constitue pas une mesure CPU par tâche.

### 2.9 — Pont mailbox vers scheduler par identité d'acteur

Scheduler.wakeActor(actor_id) permet au coordinateur runtime de signaler qu'un message vient d'être admis dans la mailbox. La transition blocked vers ready n'est autorisée que si un unique task non terminal est associé à cet acteur ; les tâches finished et cancelled historiques sont ignorées.

Les associations absentes, déjà runnable ou ambiguës sont rejetées sans mutation. Actor.makeTask reflète le cycle de vie et la présence de messages ; Actor.send refuse les acteurs terminés. Le réveil reste explicite côté coordinateur : cette étape ne câble pas encore automatiquement Mailbox.send à Scheduler.wakeActor, ni à Engine.Process.

## 3. Modèle cible unifié

Le modèle d'exécution doit être organisé en couches, avec des contrats explicites :

1. **Computation** — Core/MIR, fonctions, patterns et effets.
2. **Handler d'effets** — opérations typées, scopes, prompts et handlers.
3. **Continuation** — état exécutable de reprise, one-shot en première version.
4. **Task** — unité ordonnançable qui possède une continuation ou attend un événement.
5. **Actor** — identité stable + état isolé + mailbox + task de traitement + capabilities.
6. **Supervisor** — arbre de processus persistants et politique de redémarrage.
7. **Scheduler** — choix des tâches prêtes, budgets et workers.
8. **Node/Transport** — frontière de sérialisation et exécution distante.

Les dépendances sont descendantes : le scheduler n'invente pas la reprise, il consomme une continuation ; l'acteur ne contourne pas le scheduler, il est exécuté par une task ; le superviseur observe le cycle de vie des acteurs ; le transport ne sérialise pas des pointeurs ou des IDs locaux.

### Contrat de continuation minimal

Une continuation de première version doit être :
- délimitée par un prompt explicite ;
- one-shot ;
- reprenable au prochain pas sémantique ;
- propriétaire de ses frames et de ses références ;
- indépendante des adresses de mémoire mobiles ;
- annulable avec nettoyage déterministe ;
- inspectable par tests (identité du prompt, PC/phase, profondeur, ressources).

La capture ne doit pas réévaluer les arguments déjà évalués. Tout état nécessaire au prochain pas doit être enregistré.

### Contrat de suspension

Une opération qui suspend doit produire un résultat explicite, distinct d'une erreur et d'un abandon :

- `Completed(value)`
- `Suspended(continuation, wait_reason)`
- `Failed(error)`
- `Cancelled(reason)`

Le scheduler ne doit remettre en file que `Suspended` dont la continuation est valide. Une tâche bloquée attend une condition de réveil ; une tâche préemptée attend seulement un quantum. Un `yield state` reste une voie spécialisée tant qu'il n'est pas compilé vers le même contrat de continuation.

## 4. Ordre des lots et critères d'acceptation

### R0 — Audit et vocabulaire commun (ce lot)

- Inventorier les chemins réels.
- Identifier les modèles doublons.
- Corriger les affirmations contradictoires dans les specs.
- Garder les termes interruption, abandon, reprise par état, continuation et préemption distincts.

**Acceptation :** aucun document de référence ne décrit le redémarrage d'un corps comme une reprise exacte.

### R1 — Continuation exécutable de l'évaluateur

- Tracer chaque forme Core évaluée et son état de reprise.
- Capturer PC/phase, arguments déjà évalués, environnement, prompt et ressources.
- Remplacer les captures symboliques non reliées à une reprise par un mécanisme propriétaire de l'évaluateur.
- One-shot, abandon et nettoyage.
- Tests imbriqués et effets observables avant/après capture.

**Acceptation :** une opération effectful exécutée avant suspension n'est jamais exécutée une seconde fois après reprise.

### R2 — Sémantique d'effets scopés unifiée

- Définir les handlers profonds/scopés et leur interaction avec les prompts.
- Composer `perform`, `handle_rec`, `bracket`, `local`, `catch` et cancellation.
- Garantir le cleanup lors d'une reprise, d'un abandon, d'une erreur et d'une annulation.
- Préserver les handlers imbriqués.

**Acceptation :** traces déterministes prouvant ordre des effets et nettoyage exactement une fois.

### R3 — Scheduler local sur continuations

- File FIFO déterministe initiale ; priorité/EDF ensuite.
- États ready/running/blocked/preempted/finished/cancelled avec transitions contrôlées.
- Wait keys et réveil sans perte.
- Round-robin, équité, annulation, budgets.
- Aucun redémarrage implicite d'une tâche interrompue.

**Acceptation :** deux tâches CPU-bound progressent chacune, et chaque tâche reprend sans rejouer ses effets.

### R4 — Unification des acteurs

- Relier Actor, ActorRegistry, Mailbox et Engine.Process à un modèle de propriété unique.
- Définir PID local avec génération.
- Mailbox bornée, FIFO, politique de dépassement et réveil de l'acteur.
- `send`, `receive` bloquant avec pattern matching et sélectivité.
- Isoler les messages Core locaux des messages transférables.
- Tests producer/consumer, messages multiples, crash et wakeup.

**Acceptation :** un acteur est une task du scheduler ; un message ne peut être perdu, dupliqué ou réordonné silencieusement.

### R5 — Supervision et scopes

- Formaliser scope de tâche et arbre d'acteurs.
- Préserver GenServer, links, monitors et stratégies OTP avec un cycle de vie fiable.
- Propager les crashes et les EXIT de façon déterministe.
- Distinguer restart d'un acteur et annulation d'une tâche structurée.

**Acceptation :** tests de chaque stratégie OTP et tests de sortie de scope sans tâche orpheline.

### R6 — Préemption aux safepoints et backends

- Introduire un safepoint MIR neutre des backends.
- Interpréter le safepoint en capturant une continuation.
- Émettre la même sémantique dans QBE et WASM.
- Tests différentiels de traces, pas seulement de résultats.
- Documenter les régions non interruptibles (FFI, sections critiques).

**Acceptation :** tâche CPU-bound sans yield explicite suspendue dans une borne documentée, autre tâche progressant, reprise exacte.

### R7 — QTT et propriété de continuation

- Vérifier les multiplicités dans le pipeline réel.
- Définir le transfert de propriété et le partage.
- Associer les ressources aux frames et aux chemins de cleanup.
- Tests négatifs double-resume, double-drop, use-after-transfer, arena reset.

**Acceptation :** chaque ressource linéaire est consommée, transférée ou détruite exactement une fois.

### R8 — Distribution

- NodeId + ProcessId + Generation.
- Encodage canonique des messages et clôtures.
- Copie paresseuse de la clôture Store (Option D) et re-hash-consing.
- Transport, authentification, capabilities, ordre, doublons, reconnexion.
- Supervision distante et observabilité.

**Acceptation :** acteur migré ou distant avec traces sémantiques cohérentes et aucune dépendance à un `Id` ou pointeur du Store source.

## 5. Stratégie de tests transversaux

Créer une suite de traces de référence indépendante du backend. Chaque scénario émet des événements observables numérotés :

- `EffectStarted`, `EffectHandled`, `ContinuationCaptured`, `ContinuationResumed`, `ContinuationDropped`
- `TaskReady`, `TaskRunning`, `TaskBlocked`, `TaskPreempted`, `TaskFinished`
- `MessageSent`, `MessageReceived`, `ActorCrashed`, `ActorRestarted`

Scénarios minimum :
1. effet simple, handler imbriqué ;
2. suspension après un effet non idempotent ;
3. abandon avec bracket/cleanup ;
4. yield par état ;
5. blocage receive puis réveil par send ;
6. préemption de boucle sans yield explicite ;
7. crash enfant et redémarrage one-for-one ;
8. annulation d'un scope contenant plusieurs tâches ;
9. exécution identique interpréteur/QBE/WASM.

Le test compare les traces, le résultat, les ressources vivantes et les compteurs d'exécution. Une égalité du résultat final seule ne détecte pas un effet rejoué.

## 6. Décisions à ne pas rouvrir sans preuve

- Pas de préemption arbitraire au milieu d'une instruction native : safepoints sémantiques seulement.
- Continuations one-shot en première version ; multi-shot plus tard.
- Pas de redémarrage depuis le début pour simuler une reprise.
- Pas de Store global envoyé à chaque migration ; viser la clôture accessible.
- Pas de nouvelle primitive du noyau logique pour les acteurs ou le scheduler.
- Pas de GC tracing introduit pour masquer les problèmes de propriété.
- Pas de deuxième scheduler concurrent pour les acteurs.
- Pas de distribution d'acteurs avec état avant stabilité du runtime local.

## 7. Références de code et documents

- `src/core/engine_expr.zig` — `Engine.Process`, `PendingCapture`, `handle_rec`, `perform`, `yield`, `schedule`, `evalWithBudget`.
- `src/core/continuation.zig` — PromptStack, CaptureStack, Continuation.
- `src/runtime/scheduler/{scheduler,task}.zig` — sélection et métadonnées des tâches.
- `src/runtime/actor/{actor,mailbox,registry}.zig` — acteurs runtime et mailbox octets.
- `core/std/otp/supervisor.hvn` — stratégies OTP.
- `docs/spec/_effects.md` et `_handle_rec_status.md` — état des effets.
- `docs/spec/_continuations.md` — historique des continuations.
- `docs/spec/_preemptive_continuations_qtt.md` — cible de continuation/préemption/QTT.
- `docs/spec/_actors_green_threads_plan.md` — plan historique, partiellement dépassé.
- `docs/spec/_otp.md` — OTP et prototypes.
- `docs/spec/_placement_migration.md` — placement et migration.
- `docs/spec/_runtime_gaps.md` — journal historique de dettes.



### 2.10 — WaitKey générationnelle et transfert Actor sans copie (prototype)

Le scheduler expose désormais `WaitKey(task_slot, task_id, source_id, generation)`.
`beginWait` bloque une tâche et conserve son état précédent ; `wakeWait`
valide slot, identité, source et génération avant un réveil unique ;
`abortWait` restaure l'état si l'armement de source échoue ; `cancelWait`
consomme la même attente et rend l'annulation idempotente. Le slot append-only
permet une résolution O(1), sans scan des tâches. Une clé est une valeur
interne validée, pas un secret ni une capability cryptographique.

Les méthodes restent sérialisées par le coordinateur : aucune sécurité
multi-worker indépendante n'est revendiquée. Le registre d'event sources,
le poller, le raccordement des continuations R1 et le Stream asynchrone
n'existent pas encore. Les chemins historiques `wake`/`wakeActor`
restent compatibles et invalident une attente active.

`Actor.sendOwned` expose le transfert de propriété déjà fourni par
`Mailbox.sendOwned`. Le test compare le pointeur reçu au pointeur d'origine,
ce qui vérifie la conservation de la même allocation à travers enqueue/receive.
Le buffer reste à l'appelant en cas de refus. `Actor.send` conserve sa
sémantique de copie.
