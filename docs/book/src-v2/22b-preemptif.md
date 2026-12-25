# Chapitre 22b — Préemption et fair scheduling

> **Version 2 (2026-11-04)** — refonte style LYAH/LYSE.
> Version publiée : `13-concurrency.md` (v1, section préemption).
> Le mode coopératif est au chapitre 22a.
> Référentiel de style : `05-recursion.md` (v2, pilote).

## Pourquoi la préemption ?

Le chapitre 22a s'est terminé sur un problème : une tâche qui n'appelle
**jamais** `yield` gèle toutes les autres. Le contrat coopératif
demande au programmeur d'être sage — mais tout le monde ne l'est pas.

    greedy _ = (let _ = (print "greedy") in (greedy 0))

Lance `greedy` puis n'importe quelle autre tâche : la seconde ne
démarre jamais. Le scheduler attend un `yield` qui ne viendra pas.

**La préemption** est la réponse. L'idée : ne pas faire confiance au
programmeur, et **interrompre** les tâches régulièrement, qu'elles le
veuillent ou non. Le scheduler reprend la main à intervalles fixes
(typiquement 10-100 ms) et passe à la tâche suivante.

C'est ce que fait un OS moderne. C'est ce que fait BEAM (Erlang). Et
c'est ce que Heaven essaie de faire — avec une nuance importante
qu'on va voir plus bas.

## La préemption (2026-10)

Le scheduler coopératif décrit ci-dessus ne peut pas interrompre une
tâche qui ne rend jamais la main. Depuis octobre 2026, Heaven dispose
d'une **préemption best-effort** :

![Préemption : arm → safepoint → SuspendRequested → relance](images/13-preemption-timeline.svg)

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

> **Sous le capot** — Comment le timer interrompt une tâche.
>
> Deux mécanismes travaillent ensemble (`_concurrency.md` C3) :
>
> **1. Timer (SIGALRM côté OS, ou `setitimer`)** — toutes les N ms, le
> noyau envoie un signal au processus Heaven. Le handler (en C-style
> dans `core/engine_expr.zig`) positionne un flag atomique :
>
>     preempt_flag.store(true, .seq_cst)
>
> **2. Safepoints** — la boucle d'évaluation vérifie `preempt_flag`
> toutes les M réductions (typiquement 10 000). Si le flag est levé,
> elle **sort** de la boucle, retourne `error.Preempted`, le scheduler
> marque la tâche et passe à la suivante.
>
>     while (reductions < budget) {
>         if (preempt_flag.load(.acquire)) return error.Preempted;
>         reductions += 1;
>         ...eval step...
>     }
>
> **Ce que ça implique** :
> - **Latence bornée** : entre 2 safepoints, ~10 000 réductions. Si une
>   réduction est rapide (10 ns), on est à ~100 µs. C'est la **borne
>   supérieure** de latence avant préemption.
> - **Pas de capture d'état** : à la sortie de la boucle, on sait
>   *qu'on a été interrompu*, pas *où exactement*. D'où le redémarrage
>   par `state` (piège ci-dessus).
> - **Coût** : chaque itération fait un load atomique. Négligeable
>   (<1% sur des réductions normales), mais visible sur des boucles
>   très denses. Les tests de perf (`test_preemptive_split.hvn`) le
>   mesurent.
>
> **Pourquoi pas de capture exacte** : la boucle d'évaluation utilise
> la pile C en direct (récursion native). Capturer l'état exact
> demanderait soit de CPS-transformer tout l'interpréteur, soit des
> continuations délimitées natives — le chantier `captureCont` (3a-3b).
> En attendant, le redémarrage est une approximation **safe** : elle
> garantit qu'aucune tâche ne gèle le système, au prix de la pureté.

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

## Exercices

1. **Interruption et annulation.** Reprends l'exemple du chapitre 22a :
   `greedy` sans `yield`. Lance-le avec `@arm_preempt` et
   `schedule`. Observe que le safepoint peut interrompre l'évaluation,
   mais qu'en l'absence de continuation reprenable la tâche est annulée,
   pas relancée. Distingue cette interruption d'un ordonnancement préemptif
   qui garantirait la reprise et le progrès des autres tâches.

2. **Redémarrage visible.** Écris une tâche `(let x = (heavy_compute) in
   (let _ = (yield) in (print x)))`. Lance-la seule, puis avec un timer
   qui préempte tous les 50 ms. Que remarques-tu dans le nombre
   d'exécutions de `heavy_compute` ? *Piège* : la version préemptée
   peut calculer plusieurs fois si elle est interrompue avant le
   `yield`.

3. **Safepoints et latence.** Lis `_concurrency.md` C3. Le budget par
   défaut est 10 000 réductions. Combien de temps (ordre de grandeur)
   entre deux safepoints pour une boucle serrée ? Et pour une
   réduction lente (I/O) ? *Indice* : le safepoint est entre deux
   réductions, pas après un yield explicite.

4. **Coût mesuré.** Lance `test_preemptive_split.hvn`. Compare le temps
   d'exécution d'une boucle `for i in 1..100000` en coopératif (sans
   vérif de flag) et en préemptif (avec vérif). Le surcoût est-il
   <5 % ? >50 % ? Le compromis vaut-il la peine ?

Les solutions ne sont **pas** dans le livre — c'est en cherchant
qu'on apprend.
