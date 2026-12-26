# Chapitre 13 — Concurrence coopérative

> *« La concurrence, c'est composer des processus indépendants.
> Le parallélisme, c'est exécuter plusieurs choses en même temps. »*
> — Rob Pike, *Concurrency is not Parallelism* (2012)

Heaven fournit un **scheduler coopératif** dans le noyau. Plusieurs
tâches partagent le thread principal, chacune cédant la main à des
points explicites (`yield`). Ce chapitre montre comment cela
fonctionne, et ce que ça change philosophiquement.

## 1. Concurrence ≠ parallélisme

![Coopératif vs préemptif](images/13-coop-vs-preempt.svg)

Il faut distinguer deux choses que le langage courant confond :

- Le **parallélisme** — plusieurs choses s'exécutent **en même
  temps**, sur plusieurs cœurs ou processeurs.
- La **concurrence** — plusieurs tâches progressent **en
  interaction**, sans forcément tourner simultanément.

Une seule personne peut gérer plusieurs tâches en alternance (répondre
au téléphone, écrire un email, ranger son bureau). C'est de la
concurrence — pas du parallélisme. Le programmeur Rob Pike (né en
1956), co-créateur de Go, a popularisé cette distinction dans une
conférence restée célèbre (2012).

Heaven V0 fait de la **concurrence coopérative** : plusieurs tâches
progressent dans un **seul thread**, chacune cédant la main
explicitement.

Deux modèles existent :

- **Coopératif** — la tâche décide quand céder la main (`yield`).
- **Préemptif avec reprise** — le système interrompt une tâche, conserve
  son état d'exécution et la reprend plus tard.
- **Interruption aux safepoints** — Heaven sait déclencher une
  interruption best-effort, mais ne sait pas encore reprendre la tâche
  interrompue sans une continuation exécutable.

Le modèle coopératif est plus simple à implémenter et à raisonner.
En évaluation directe sans budget, une tâche qui ne rend jamais la
main peut monopoliser le thread. Dans `schedule budget`, le budget
fini interrompt puis annule une tâche qui ne cède pas la main ; il ne
permet pas de la reprendre.

## 2. Le scheduler

![Trois tâches, un seul thread](images/13-scheduler.svg)

Un **scheduler** (ordonnanceur) est le composant qui décide quelle
tâche s'exécute à chaque instant. Le modèle de Heaven est minimal.

Une **tâche** est une fonction `state -> résultat` qui peut céder la
main :

    body s = ...      -- si fini, retourne le resultat
                      -- sinon, cede avec (yield new_state)

Le scheduler alterne entre les tâches de même rang à chaque `yield`.
Quand une tâche retourne, elle devient `.finished`. Si son budget
expire sans suspension reprenable, elle devient `.cancelled`. Quand
il ne reste plus de tâche `.ready`, le scheduler retourne.

Trois primitives suffisent :

- **`add_task body init_state`** — crée une tâche, retourne un
  `task_id` (entier).
- **`schedule budget`** — lance le scheduler. Chaque tâche prête est
  évaluée avec ce budget. Un `yield` explicite sauvegarde son nouvel
  état et la remet en queue ; un budget épuisé sans continuation
  reprenable annule la tâche.
- **`yield new_state`** — dans le corps d'une tâche, cède la main
  avec un nouvel état.
- **`task_state id`** — lit l'état courant d'une tâche.

Quatre magics, une seule idée : *coopérer explicitement*.

## 3. Un exemple simple

Comptons jusqu'à 5, en cédant la main à chaque étape :

    heaven> body s = (if (eq s 5) s (yield (s + 1)))
    ✓ clause enregistrée pour 'body'

    heaven> main u =
              let t = (add_task body 0) in
      let _ = (schedule 1000) in
      (task_state t)
    ✓ clause enregistrée pour 'main'

    heaven> main unit
    5

Déroulons :

- `add_task body 0` crée une tâche avec l'état initial `0`.
- `schedule 1000` lance le scheduler avec un budget de 1000
  réductions.
- La tâche `body` s'exécute. À chaque étape, elle vérifie `(eq s 5)`.
  Si non, elle `yield` avec `s + 1`.
- Quand `s = 5`, la tâche retourne `5`.
- `task_state t` lit l'état final.

Le scheduler a alterné entre cette tâche (et d'autres éventuelles),
en reprenant à chaque fois depuis l'état cédé. C'est un **calcul coopératif par étapes** : le corps est rappelé
avec l'état explicite transmis par `yield`. Ce mécanisme ne capture
pas la pile ni les variables locales arbitraires.

L'idée est ancienne. Le mathématicien et logicien Stephen Kleene
(1909-1994), dans ses travaux sur les fonctions récursives
(1936), avait déjà formalisé la notion de **calcul par étapes**.
Un calcul n'est pas un bloc — c'est une **suite d'états**, chacun
dérivé du précédent. Le scheduler de Heaven suit cette intuition.

## 4. Deux tâches entrelacées

![Le yield comme cession](images/13-yield.svg)

Voici deux tâches qui cèdent explicitement la main. Le scheduler
effectue un scan circulaire des tâches prêtes : après une sélection,
le prochain scan commence après cette tâche. Avec la politique par
défaut et des priorités égales, les tâches progressent en alternance.

    heaven> b1 s = (if (eq s 3) 99 (yield (s + 1)))
    ✓ clause enregistrée pour 'b1'

    heaven> b2 s = (if (eq s 5) 99 (yield (s + 1)))
    ✓ clause enregistrée pour 'b2'

    heaven> main u =
              let t1 = (add_task b1 0) in
      let t2 = (add_task b2 0) in
      let _ = (schedule 1000) in
      (+ (task_state t1) (task_state t2))
    ✓ clause enregistrée pour 'main'

    heaven> main unit
    198

Résultat : `99 + 99 = 198`. Chaque `yield` réinscrit la tâche
avec son nouvel état. La sélection circulaire évite qu'une tâche
de même priorité monopolise la première position. Une priorité
strictement supérieure reste prioritaire : la rotation garantit
l'équité entre tâches de même rang, pas entre toutes les priorités.

Le scheduler ne connaît rien du **sens** des tâches. Il applique
une règle de sélection et laisse chaque tâche exprimer sa progression
par son état et ses `yield`.

## 5. Suspension coopérative et budget

Le scheduler courant distingue deux événements :

- **`yield` explicite** : le moteur produit un `pending_capture`
  de type `yield_task`. Le scheduler sauvegarde le nouvel état dans
  `current_state` et remet la tâche en `.ready`. L'exécution reprend
  au prochain appel du handler à partir de cet état.
- **Budget épuisé sans continuation reprenable** : `evalWithBudget`
  retourne une suspension sans `yield_task`. Le scheduler annule la
  tâche (`.cancelled`) au lieu de rejouer `body_fn`.

L'état `.preempted` est réservé à une future continuation réellement
reprenable. Il n'est pas réinséré automatiquement dans la file.
La reprise exacte nécessite une machine d'évaluation qui conserve le
point de reprise, les valeurs déjà évaluées, l'environnement et la
propriété des ressources. Voir
`docs/spec/_preemptive_continuations_qtt.md` et
`docs/spec/_r1_eval_machine.md`.

## 6. Ce qui reste fragile en V0

Le scheduler coopératif est livré, mais minimal. Ce qui marche :

- `add_task`, `schedule`, `yield`, `task_state`.
- Tâches qui terminent sans `yield`.
- Tâches qui cèdent explicitement plusieurs fois leur état.
- Rotation circulaire des tâches de même rang de priorité.

Ce qui ne marche pas encore :

- **Reprise exacte après interruption** : non implémentée. Un budget
  épuisé sans continuation reprenable annule la tâche.
- **Préemption avec progrès garanti** : non implémentée. L'interruption
  aux safepoints ne suffit pas à reprendre la tâche.
- **Politiques avancées** : les garanties temporelles et énergétiques
  restent à construire.
- **Intégration complète avec les acteurs** : `spawn`/`tell`/`recv`
  et les tâches du scheduler ne forment pas encore un système unifié.

La coopération reste explicite : une tâche qui doit progresser par
étapes doit utiliser `yield`. La rotation des tâches de même priorité
améliore l'équité de sélection, mais ne prouve ni la terminaison d'un
programme ni une borne de latence.

## Ce qu'on a appris

- **Concurrence** ≠ **parallélisme** (Rob Pike, 2012). La première
  est une composition logique, la seconde une exécution simultanée.
- Heaven V0 utilise un scheduler **coopératif** : les tâches cèdent
  la main explicitement (`yield`).
- Quatre magics suffisent : `add_task`, `schedule`, `yield`,
  `task_state`.
- Un `yield` explicite sauvegarde un nouvel état et réinscrit la tâche ;
  un budget épuisé sans continuation reprenable annule la tâche.
- Le **calcul par étapes** (Kleene, 1936) est un état, pas un bloc.
- L'**ordre spontané** (Hayek) émerge de règles locales.
- La **continuité psychologique** (Parfit, 1984) éclaire la reprise
  d'une tâche.
- Les **systèmes autopoïétiques** (Luhmann, 1984) se reproduisent
  par leurs propres opérations.
- En V0 : pas de reprise exacte, pas de priorité, pas de
  préemption avec reprise. Chantiers documentés.
- `.preempted` est réservé à une future continuation reprenable ;
  le scheduler courant ne redémarre pas les tâches préemptées par budget.

Wittgenstein aurait vu dans la tâche coopérative une illustration
de son « jeu de langage » : chaque tâche joue son jeu, en respectant
la règle commune du `yield`. L'émergence d'un calcul collectif n'est
pas planifiée — elle **suit les règles**.

Au chapitre suivant, on aborde un sujet plus méta : les **schémas
de récursion**. On a déjà vu la récursion au chapitre 4. Maintenant,
on va la **formaliser** — la transformer en une famille de
fonctions génériques (`cata`, `ana`, `hylo`, `para`) qui capturent
toutes les formes de récursion en quelques lignes.

*Vérifiable : les exemples `add_task`, `schedule`, `yield`,
`task_state` fonctionnent tels quels dans le REPL.
`tests/test_scheduler.hvn` (3/3) confirme.*

## Interruption aux safepoints (2026-10)

Le scheduler coopératif décrit ci-dessus ne peut pas interrompre une
tâche qui ne rend jamais la main. Depuis octobre 2026, Heaven dispose
d'une **préemption best-effort** :

![Interruption aux safepoints et décision du scheduler](images/13-preemption-timeline.svg)

- `(@arm_preempt 0)` active la préemption. À chaque safepoint
  (`fuel % 1000 == 0`), le moteur vérifie un flag (`SIGALRM` en natif,
  ou l'horloge après 10 ms en WASI) et lève `error.SuspendRequested`.
- `(@disarm_preempt 0)` désactive la préemption (symétrique,
  réversible).
- Le timer/fuel peut interrompre l'évaluation à un safepoint en levant
  `error.SuspendRequested`. Cette interruption ne capture pas à elle seule
  une continuation exécutable.
- Dans `schedule`, seul un `pending_capture` de type `yield_task`
  permet de sauvegarder le nouvel état et de remettre la tâche en
  `.ready`. C'est le `yield` explicite, donc une suspension coopérative.
- Si le budget expire sans continuation reprenable, la tâche passe à
  `.cancelled`. Elle n'est ni relancée depuis `current_state`, ni
  remise automatiquement dans la file.
- `.preempted` est réservé à une future continuation réellement
  reprenable. Le scheduler courant ne l'utilise pas pour simuler une reprise.

La validation native/WASI porte sur l'interruption aux safepoints, pas
sur une préemption reprenable, le progrès concurrent garanti ou la
reprise exacte. Pour la cible et ses critères, voir
`docs/spec/_preemptive_continuations_qtt.md`.

### Modes de préemption (2026-10-27)

Depuis `E4/3.3-pre`, `@arm_preempt` accepte un mode explicite :

    (@arm_preempt)              -- 0 arg = "both" (compat historique)
    (@arm_preempt "both")       -- timer + fuel (defaut)
    (@arm_preempt "fuel")       -- quota fuel seul (portable partout)
    (@arm_preempt "timer")      -- setitimer/SIGALRM (Linux seulement)

**`.fuel`** : aucune horloge, aucun signal. À chaque safepoint
(`fuel % 1000 == 0`), le moteur décrémente le budget de la tâche
courante ; si zéro, `SuspendRequested`. C'est **la seule voie
portable** pour WASI, wasm-freestanding, iOS, Android.

**`.timer`** : `setitimer`/`SIGALRM` à 10 ms en natif Linux, no-op
sur wasm (garde comptime). Déclenche une interruption best-effort aux safepoints sur les plateformes
compatibles ; sans continuation reprenable, le scheduler annule la tâche.

**Régression connue** : `(@arm_preempt 0)` (ancienne forme) retourne
désormais `error.TypeError`, car l'argument doit être une string.
Compat 0 → `.both` à rétablir en dette 3.4b-bis.

### Comptabilisation des budgets CPU (2026-12-26)

Le scheduler distingue désormais le budget configuré de la consommation observée. `cpu_budget_ns` fixe l'allocation totale d'une tâche ; `cpu_consumed_ns` cumule les durées CPU mesurées que le runtime lui attribue. `Scheduler.chargeCpu` renvoie `unbudgeted`, `within_budget` ou `exhausted` et refuse les débordements arithmétiques sans altérer le compteur.

Cette primitive ne lit pas encore l'horloge CPU du système, ne préempte pas une tâche et ne transforme pas un dépassement en continuation. Elle sépare volontairement trois opérations : **mesurer**, **attribuer**, puis **appliquer une politique**. La reprise exacte reste conditionnée à la machine de continuations R1.

### Boucle native `@loop_until` (2026-10-28)

Le TCO de Heaven (self-tail-call detection dans `engine_expr.zig`)
traverse `if/then/else` mais **ni `let` ni `seq`**. Conséquence :
`server_loop` ne peut pas être une récursion terminale. Tests :

    loop_if_then_else 500   → OK     (if pur est TCO'd)
    loop_let_500            → SIGSEGV (`let _ = A in B` casse le TCO)
    loop_if_seq_500         → SIGSEGV (`seq` casse le TCO)

Pour les boucles serveur, on utilise `@loop_until(cond_thunk, body_thunk)`,
un magic qui implémente une **vraie boucle Zig** (while), zéro
stack growth. Premier client : `core/http_server.hvn` (500 requêtes
HTTP sans crash).

    server_loop cap listen_fd =
      (@loop_until (lambda _ (@exiting)) (lambda _ (handle_client cap listen_fd)))

Le **vrai fix** (Phase 7) = étendre la détection TCO pour traverser
`let` et `seq`. `@loop_until` est un contournement **documenté**,
pas un workaround caché. Voir aussi `core/std/loadtest.hvn` limité à
50 iters et `core/std/fuzzer.hvn` qui utilise `Q.check` au lieu d'une
récursion manuelle — même dette.


## Prototype R1 — frames explicites et reprise locale (2026-12-26)

Le dépôt contient maintenant un prototype interne de machine d'évaluation à frames explicites, testé séparément de `Engine.eval`. Il ne faut pas le confondre avec le scheduler coopératif ni avec une continuation générale déjà intégrée.

Le sous-ensemble testé comprend les opérations binaires et comparaisons, les branches conditionnelles, les séquences `seq/block`, les bindings Core et le `let` S-expression, ainsi que la construction du tuple builtin.

Pour un binding avec corps, la machine évalue d'abord la valeur dans l'environnement parent, clone la table de bindings, installe le nom dans le clone puis exécute le corps. La frame conserve les deux environnements ; à la sortie, le parent est restauré et le clone est libéré. Le shadowing imbriqué ne modifie donc pas l'environnement appelant. Un binding sans corps retourne seulement sa valeur.

La frame `tuple` possède les identifiants source et les valeurs calculées dans une allocation contiguë. Elle évalue les éléments de gauche à droite et conserve l'index lors d'une suspension : les éléments déjà évalués ne sont pas rejoués.

![Prototype R1 : pile de frames et environnements lexicaux possédés](images/13-r1-step-machine.svg)

**Portée réelle :** tests unitaires de progression, de suspension/reprise locale, de shadowing et de non-rejeu. Les appels utilisateur, constructeurs ADT, closures générales, `letrec`, effets et intégration dans le chemin normal `Engine.eval` restent hors périmètre. Ce prototype ne prouve pas encore la reprise d'un programme Heaven complet.

### Continuation R1 possédée : premier prototype

La machine R1 peut maintenant transférer son état vers un handle one-shot sans cloner sa pile de frames. Le transfert conserve les valeurs déjà calculées, les compteurs et les environnements détenus. La reprise consomme le handle ; une seconde reprise est rejetée. Abandonner le handle libère les buffers de frames et les allocations des frames suspendues.

Ce prototype reste local au moteur R1 : le Store demeure emprunté, et le scheduler, les effets et la distribution ne consomment pas encore ce handle. Il ne constitue donc pas encore une préemption runtime générale.
