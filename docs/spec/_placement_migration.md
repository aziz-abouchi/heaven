# Placement et migration de calcul — ordonnanceur multi-nœuds

**Date** : 2026-12-17
**Statut** : **proposition de spécification, à valider par l'auteur.** Rien n'est implémenté.
**But** : faire de l'ordonnanceur un moteur de **placement** (où exécuter) et de
**mobilité** (quand et comment déplacer), piloté par des budgets (CPU, mémoire,
énergie, température) et des contraintes statiques et dynamiques, sans jamais
exécuter deux fois la même tâche ni perdre un budget en silence.

Ce document sépare deux problèmes :

1. la **décision** (§3, §6, §7) : fonction pure, déterministe, écrivable et
   testable en Heaven dès maintenant ;
2. le **transfert** (§4, §5) : protocole à état, dont la sûreté se démontre et
   se teste par injection de fautes, pas par confiance.

Convention de statut des affirmations : `proposé` (choix de conception, pas
encore tranché), `déduit` (conséquence d'un raisonnement, non vérifiée par
code), `mesuré` (observé sur le dépôt), `prouvé` (réservé à ce que le noyau
aura vérifié). Aucune borne ni garantie n'est annoncée sans son statut.

## 0. Ce qui existe déjà (point de départ)

Vérifié dans le dépôt au 2026-12-17 (`57d395d`) :

| Brique | État réel | Source |
|---|---|---|
| Ordonnanceur en Heaven | Jouet coopératif de 50 lignes (`MkTask id prio`, `pick_task`, `drop_id`). `drop_id` compare `(task_id t) == x` : refusé par le MIR (égalité sans type connu). | `lib/os/scheduler.hvn` |
| Ordonnanceur runtime | Coopératif, budget de réductions. `.blocked` représente l'attente ; `.cancelled` termine une tâche dont le budget expire sans continuation reprenable ; `.preempted` est réservé à la future reprise exacte. FIFO conserve l'ordre d'insertion ; priorité et EDF départagent avec rotation des égalités. `energy_aware` est un placeholder qui retombe sur FIFO ; aucune mesure/coût énergétique n'est branché. Les champs CPU/énergie sont des métadonnées, pas un enforcement. | `src/runtime/scheduler/` |
| Budget | `Budget { cpu_ns, memory_bytes, energy_pj }`, champs optionnels. Un vecteur existe déjà. | `src/runtime/scheduler/budget.zig` |
| Acteurs locaux | Mailbox, cycle de vie, registre. | `src/runtime/actor/` |
| Swarm | Diffusion de tâches **sans état** : `SwarmTask` (expression ≤ 256 o, `TaskKind`), `SwarmResult` (+ `confidence`). C'est de l'évaluation distribuée, **pas** de la migration. | `src/runtime/swarm/runtime.zig`, `src/scut/swarm/protocol_swarm.zig` |
| Sérialisation | HVN1 : encode/décode canonique d'un `Store` **entier**. `copyIdBetweenStores` copie un seul `Id` (point de départ de l'option D). | `src/core/serialize.zig`, `src/core/proof_helpers.zig` |
| Capacités (plateforme) | Capacités typées, dérivation **restrictive seulement**, `isSubsetOf`. | `src/platform/abi/capability.zig` |
| Capacités (langage) | `cap_acquire` est un no-op qui renvoie 42 ; aucun contrôle réel. | `docs/spec/_capabilities_gap.md` |
| Effets | `perform` / `handle` **dynamiques** (étiquette textuelle, `last_performed`). **Pas de rangée d'effets typée**, pas de capture de continuation (hors `@prompt` / `@throw`). | `docs/spec/_effects.md` |
| Capteurs | RAPL (`energy_uj`) et `thermal_zone*/temp`, hôte local Linux. Absents dans une VM (cas de l'environnement de mesure de l'audit A0). | `src/platform/profiler_linux.zig` |
| Décisions de conception | C2 : option D (copie paresseuse de clôture). C3 : budget de réductions + safepoints. C4 : concurrence structurée, pas de superviseur. PID = `<NodeId, ProcessId, Generation>`. QTT est statique et ne couvre ni budget ni migration. | `docs/spec/_concurrency.md` |
| Protocole TLV | **Introuvable** dans `docs/` et `src/`. Le format réseau du swarm est un struct à taille fixe. À créer, pas à réutiliser. | recherche `TLV` : aucun résultat |

Conséquences directes :

- Une tâche **en cours de récursion** ne peut pas migrer : `evaluate` consomme la
  pile native et `_continuations.md` ne livre aucune implémentation. On migre un
  **acteur entre deux messages** (§2.1).
- « Effets de la tâche ⊆ capacités de l'hôte » n'est **pas** une vérification de
  types aujourd'hui. Elle devient une analyse conservatrice sur le graphe
  d'appels (§5), de statut `déduit`.
- Les capacités de l'hôte n'ont pas de force de loi tant que `cap_acquire` est
  un stub : dépendance explicite (§12).

## 1. Principes

1. **Sûreté avant vivacité.** Au pire une tâche est retardée ou déclarée
   échouée ; elle n'est jamais exécutée à deux endroits. Une perte est toujours
   signalée, jamais silencieuse.
2. **La décision est pure.** Même entrée, même sortie. Toute l'horloge, tout
   l'aléa et toute la mémoire d'hystérésis sont des **arguments**. C'est ce qui
   la rend testable, simulable et un jour prouvable.
3. **Tout en entiers.** Le MIR n'a pas d'opérations flottantes
   (`Lit.float` → `UnsupportedLiteral`). Températures en milli-°C, débits en
   octets/s, durées en ns, travail en réductions. `déduit` : suffisant pour
   une politique ; la perte de précision est explicite.
4. **On ne migre que ce qui est migrable.** Trois classes (§2.1), et une tâche
   incompatible est épinglée **par construction**, pas par test à l'exécution.
5. **Séparer ce que Heaven garantit de ce que l'infrastructure suppose.** Les
   hypothèses réseau (§4.6) sont nommées ; on dit ce qui casse quand elles
   tombent.
6. **Réutiliser, ne pas réinventer** (`_concurrency.md`) : `Budget`, `Policy`,
   `Actor`, HVN1, `capability.zig`, `engine.fuel`, `cost-run`.

## 2. Modèle

### 2.1 Unités de placement

| Classe | Définition | Migration |
|---|---|---|
| **P — pure** | Expression sans état ni effet local (comme les `SwarmTask` actuels). | Triviale : réexécutable, idempotente. Au plus une réponse retenue par `task_id`. Pas de protocole de transfert. |
| **A — acteur** | État + mailbox + closures des gestionnaires. | **Entre deux messages seulement** (point quiescent). Protocole du §4. |
| **E — liée à un effet local** | Touche un descripteur, un fichier, un socket, un état non portable. | **Épinglée**, sauf rebinding explicite (§5). |

La classe se déduit de l'analyse du §5. Une tâche non analysable est traitée
comme `E` (épinglée).

### 2.2 Hôte

Un **hôte** est un nœud, un processus OS ou un worker. Il a un profil statique
et un état dynamique.

**Profil statique `S(H)`** (change rarement, décrit ce que l'hôte *peut*) :

- cibles d'exécution : `{natif-QBE, MIR, WASM, interpréteur}` × architecture/ABI ;
- plafonds : `mem_max`, `temp_critique`, plafond de sandbox ;
- capacités accordées `caps(H)` et effets autorisés `effects(H)`.

**État dynamique `D(H, t)`** (instantané, décrit ce que l'hôte *peut maintenant*) :

- charge CPU, mémoire libre, température et pente (fenêtre glissante) ;
- lien vers chaque pair : latence, bande passante, perte ;
- âge de la mesure. Une mesure plus vieille que `ttl_vue` est **inconnue**, et
  un hôte inconnu n'est jamais choisi comme cible.

### 2.3 Tâche (ce qui décrit l'unité, et ce qui voyage)

| Élément | Remarque |
|---|---|
| Identité `pid = <NodeId, ProcessId, Generation>` | `Generation` identifie l'incarnation d'un acteur ; voir D7 pour l'adressage après migration. |
| `epoch` | Nombre de migrations **terminées** de cette tâche (croissant, §4.1). |
| Code | Référence par hash de module si la cible a le même ; sinon expédié (D3, D10). |
| État | Clôture des `Id` accessibles depuis l'état (option D de C2). |
| Mailbox | Messages en attente, dans l'ordre. |
| Budget `Budget` | CPU, mémoire, énergie restants. Voir §4.5. |
| Exigences | `caps_req`, `effects_req` (§5), cibles compatibles. |
| Métadonnées | Priorité, échéance, compteur de migrations, `cooldown_until`. |

## 3. La décision de placement

### 3.1 Signature

    decide : Vue × Mémoire × Tâche → Décision × Mémoire'

    Décision ::= Stay
               | Throttle(niveau)
               | Migrate(hôte)
               | Suspend            -- gel local (point de reprise), faute de cible
               | Refuse(raison)     -- placement initial impossible

- **Vue** : instantané des `S(H)` et `D(H, t)` de tous les hôtes connus, avec
  l'âge de chaque mesure.
- **Mémoire** : état d'hystérésis (déclencheurs armés, `cooldown_until` par
  tâche, historique des migrations). Elle est **argument et résultat**, jamais
  globale.
- Le placement initial et la migration utilisent la **même** fonction.

### 3.2 Filtre statique (élimination)

Un hôte `H` est **candidat** pour une tâche `X` si et seulement si :

1. une cible d'exécution de `X` appartient à `S(H)` ;
2. `mem(X) ≤ mem_max(H)` ;
3. `caps_req(X) ⊆ caps(H)` (via `isSubsetOf`) et `effects_req(X) ⊆ effects(H)` ;
4. `H` a une mesure fraîche (`âge ≤ ttl_vue`).

Si `H_courant` est le seul candidat, la tâche est **épinglée** : le filtre
statique suffit à décider, avant toute mesure dynamique. Si aucun hôte n'est
candidat : `Refuse`.

### 3.3 Déclencheurs (côté hôte courant)

- **Thermique, déclencheur de Schmitt** : on arme à `T ≥ T_haut`, on désarme à
  `T ≤ T_bas`, avec `T_bas < T_haut` et un temps minimal de maintien
  (`dwell`). Entre les deux, l'état précédent est conservé. C'est le mécanisme
  qui empêche l'oscillation à un seuil unique.
- **Tendance**, `déduit` : extrapolation linéaire de `T` sur la fenêtre. Si
  `T + pente × horizon ≥ temp_critique`, c'est une **évacuation forcée** (§3.5),
  même sans rentabilité.
- **Mémoire** : `mem_libre ≤ seuil_mem`, avec la même hystérésis.

### 3.4 Throttle ou migration (à trancher, D2)

Proposition de départ, ordonnée du moins cher au plus cher :

| Situation | Décision |
|---|---|
| Marge thermique confortable ou pente faible, déclencheur désarmé | `Stay` |
| Déclencheur armé, pente modérée | `Throttle` : réduire la tranche de réductions / la fréquence de service de la tâche. Réversible, sans transfert. |
| Déclencheur armé depuis plus de `dwell` malgré le throttle, **et** migration rentable (§6) | `Migrate` |
| Prédiction ≥ `temp_critique` dans l'horizon | Évacuation forcée (§3.5) |

Le throttle est la première réponse parce qu'il ne coûte ni bande passante ni
risque de protocole. La migration ne se justifie que si le throttle ne suffit
pas ou si le gain dépasse son coût.

### 3.5 Évacuation forcée

La sûreté thermique l'emporte sur la rentabilité. Mais l'évacuation exige une
**admission** côté cible (§7). Si aucune cible n'admet à temps : `Throttle` au
plancher, puis `Suspend`. Une évacuation forcée ne contourne jamais le
protocole de transfert.

## 4. Le protocole de transfert

C'est la partie critique. Il s'applique à la classe **A**.

### 4.1 Identifiants

- `epoch` : nombre de migrations **terminées** (incrémenté à `RUNNING`).
- `attempt` : numéro de tentative dans une même `epoch` (une tentative abandonnée
  n'incrémente pas `epoch`).
- Une tentative est identifiée par `(X, epoch+1, attempt)`.
- Tout message porte cet identifiant. Un message d'`epoch` ou de `attempt`
  périmé est **ignoré** (fencing des messages tardifs, dupliqués, réordonnés).

### 4.2 Pourquoi la sûreté ne repose pas sur des baux

La formule courante « époque de fencing + bail + gel » fait reposer la sûreté
sur des horloges. Ce n'est pas nécessaire ici : **un seul décideur (la source),
des pierres tombales (tombstones) côté cible, et une règle « ne jamais reprendre
sans réponse »** donnent l'unicité d'exécution **sans aucune hypothèse de
temps**. Les baux restent utiles pour la **vivacité** (réservations
d'admission, âge des mesures, détecteur de panne), pas pour la sûreté. Il s'agit
d'un protocole de validation à deux phases avec un coordinateur unique (la
source) et un seul participant (la cible). `déduit` : à confirmer par
l'exploration exhaustive du §10.3.

### 4.3 États et messages

États de `X` sur la **source S** :

    Running(e) ─decide Migrate→ Reserving ─ADMIT→ Preparing ─PREPARED→ Committed ─RUNNING→ Released
                     │DENY/échéance          │REFUSE/échéance
                     └───────────────────────┴────────────→ Running(e)      (abandon)
                                       Committed ─UNKNOWN→ Running(e)      (la cible n'a jamais exécuté)
                                       Committed ─τ_fail→ Failed(InDoubt)  (jamais Running)

États de `(X, e+1, attempt)` sur la **cible T** :

    Absent ─RESERVE→ Reserved ─PREPARE→ Prepared ─COMMIT→ Running
                        │expiration         │expiration / ABORT
                        └────────→ Tombstone ←┘

Messages :

| Message | Sens | Effet |
|---|---|---|
| `RESERVE(X, e+1, req)` | S → T | Demande d'admission (mémoire, CPU, `caps_req`). |
| `ADMIT(ticket, ttl)` / `DENY(raison)` | T → S | Réservation de capacité avec expiration. |
| `PREPARE(X, e+1, ÉTAT)` | S → T | T décode, **valide** (checksum, format, capacités, effets), installe **sans exécuter**. Le budget installé est **non dépensable**. |
| `PREPARED` / `REFUSE(raison)` | T → S | Vote. |
| `COMMIT(X, e+1)` | S → T | **Décision irrévocable de S.** À réception, T passe `Running` et dépense le budget. |
| `ABORT(X, e+1)` | S → T | T crée une pierre tombale et libère la réservation. |
| `RUNNING` | T → S | S libère l'état gelé et le séquestre. |
| `UNKNOWN(X, e+1)` | T → S | Réponse à `COMMIT` si T n'a plus cette tentative (pierre tombale) : **T n'a jamais exécuté**. |

### 4.4 Règles (invariants de sûreté)

Notation : `X` est « en exécution » sur un hôte si cet hôte traite ses messages
ou dépense son budget.

- **R1 (décideur unique).** Seule S décide `COMMIT` ou `ABORT`. Une fois
  `ABORT` décidé, S n'envoie **jamais** `COMMIT` pour cette tentative. Une fois
  `COMMIT` envoyé, S ne reprend **jamais** `X` sans réponse de T (`UNKNOWN`) ou
  preuve que T a changé d'incarnation sans avoir exécuté (R5).
- **R2 (la cible n'exécute que sur `COMMIT`).** T ne dépense jamais le budget ni
  ne traite de message avant `COMMIT`. Un état `Prepared` est inerte.
- **R3 (pierres tombales).** À l'expiration ou sur `ABORT`, T enregistre une
  pierre tombale pour `(X, e+1, attempt)`. Un `COMMIT` ultérieur reçoit
  `UNKNOWN`, jamais une exécution tardive. Les événements de T sont
  sérialisés : ou `COMMIT` est traité avant l'expiration (T exécute, répond
  `RUNNING`), ou l'expiration l'est avant (pierre tombale, `UNKNOWN`).
- **R4 (conservation du budget).** Le budget de `X` existe à un seul endroit
  dépensable. Pendant le doute, S le garde en **séquestre** (non dépensable) et
  T le détient **non dépensable** jusqu'à `COMMIT`. Libération : S à `RUNNING`
  ou à `ABORT`.
- **R5 (incarnation).** Chaque hôte a une `incarnation` (identifiant de
  démarrage). Si T redémarre alors que S est en doute après `COMMIT`, S ne peut
  pas savoir si T avait exécuté `X` avant de planter. Règle : si T ne journalise
  **pas** durablement `COMMITTED` avant d'exécuter, S déclare
  `Failed(InDoubt)` et ne reprend **jamais** `X` (on préfère perdre
  `X`, avec signal, que l'exécuter deux fois). Si T journalise `COMMITTED`
  **avant** d'exécuter, T répond à son redémarrage `RUNNING` (journal présent)
  ou `UNKNOWN` (journal absent : il n'a jamais exécuté), et S sort du doute (D6).
- **R6 (ordre des messages de `X`).** Pendant `Preparing` et `Committed`, S
  **met en tampon** les messages adressés à `X`, dans l'ordre d'arrivée, et les
  transfère à T après `RUNNING`. L'ordre FIFO par couple émetteur/récepteur est
  conservé.
- **R7 (fencing).** Tout message portant une `epoch` ou une `attempt`
  périmée est ignoré. Les `COMMIT`, `ABORT` et `PREPARE` sont **idempotents** :
  un doublon ne produit ni deuxième exécution ni deuxième libération.

### 4.5 Budget et ressources linéaires

- Le budget voyage **avec** la tâche et n'est jamais créé : la somme
  (dépensable + en séquestre + en transit) pour un `X` donné est constante
  (invariant I2).
- Variante **divisible** (D11) : ne transférer qu'une fraction du budget et
  garder le reste en séquestre, ce qui borne l'impact d'un échec.
- Une ressource **linéaire** (jeton à usage unique) suit exactement la règle R4 :
  un seul détenteur dépensable. QTT garantit l'usage unique **dans** un nœud,
  statiquement ; le protocole garantit l'unicité **entre** nœuds. Les deux
  sont nécessaires, aucun ne remplace l'autre (cf. `_concurrency.md`, section
  « QTT et concurrence »).

### 4.6 Hypothèses et ce qui se passe quand elles tombent

| Hypothèse | Nécessaire pour | Si elle est fausse |
|---|---|---|
| Messages éventuellement livrés **ou** perdus, jamais inventés ni modifiés (checksum) | Sûreté | Le checksum de `PREPARE` détecte la corruption ; sinon refus. |
| Doublons et réordonnancements possibles | — | Gérés par R7. **Aucune hypothèse de temps** pour la sûreté. |
| Détecteur de panne `τ_fail` (vivacité) | Sortir du doute | Sans lui, `Committed` reste indéfiniment en doute : **sûreté conservée, vivacité perdue**. |
| Journal durable côté source (D6) | Reprendre une décision après crash de S | Sans journal, un crash de S pendant la migration perd `X` (déclaré échoué, jamais dupliqué). |
| `incarnation` visible (membership) | R5 | Sans elle, un T redémarré laisse S en doute jusqu'à `τ_fail`. |

On ne peut pas lever le blocage du participant (`Prepared` en attente de
décision) sans consensus (Paxos commit). C'est un choix de conception connu :
on garde la sûreté et on **signale** le doute, ce qui est cohérent avec C4 (une
panne est une erreur propagée, pas un événement silencieux).

## 5. La frontière des effets

### 5.1 Ce que l'on peut déduire aujourd'hui

Les effets étant dynamiques, la signature d'une tâche est calculée par
**parcours du graphe d'appels atteignable** depuis ses gestionnaires :

- ensemble des étiquettes `perform` rencontrées ;
- ensemble des magics à effet local (`@net_*`, accès fichier, `@raw_syscall*`,
  etc.) ;
- présence d'un appel **indirect** (valeur de fonction, `fn_ref` non résolu) :
  l'analyse est alors **incomplète**, donc la tâche est classée `E`.

Statut `déduit`, **conservateur** : un faux « épinglé » est acceptable, un faux
« migrable » ne l'est pas. Le MIR possède déjà le parcours d'atteignabilité
(`appendReachableRefs`, `collectFnRefs`) ; le calcul de la clôture de l'option D
en a besoin de toute façon. **Ce qu'on achète en plus : presque rien.**

### 5.2 Rebinding

Une dépendance locale peut être **liée par nom** (« le journal du nœud ») et
re-liée sur la cible à la place du descripteur. Sans nom portable, la tâche est
épinglée. Un refus est toujours explicite (`Refuse(raison)`), jamais un échec
tardif.

### 5.3 Ce qu'il faudrait pour que ce soit « un vrai système de types »

Une rangée d'effets typée (`{Net, FS}`) dans le vérificateur. C'est un chantier
du langage, hors périmètre ici (§13). La spécification n'en dépend pas : l'analyse
du §5.1 donne le même service de façon conservative.

## 6. Modèle de coût et rentabilité

Une migration coûte du temps, de la bande passante et de la mémoire.

### 6.1 Coût du transfert (`déduit`)

    T_transfert = n_aller_retour × RTT                    -- RESERVE, PREPARE, COMMIT
                + taille(ÉTAT) / bande_passante
                + coût_décodage(taille(ÉTAT))

`taille(ÉTAT)` est connue une fois la clôture calculée (option D) : c'est la
longueur de l'encodage HVN1 partiel. Elle est **mesurée**, pas estimée.

### 6.2 Gain

Le travail restant d'un programme quelconque n'est pas calculable. On utilise
**`W = budget_restant`**, borne **supérieure**. Elle surestime le gain, donc
elle **biaise vers la migration**. Corrections possibles (D8) : `W_estimé` à
partir des statistiques de `cost-run` ; ou un travail restant déclaré par la
tâche ; ou un facteur de prudence `α < 1`.

    temps_ici   = W / débit_ici_effectif          -- tient compte du throttle
    temps_là    = W / débit_cible_effectif + T_transfert

    Migrer  ⇔  temps_là × (1 + marge) < temps_ici

### 6.3 Hystérésis contre le ping-pong

- Déclencheur de Schmitt (§3.3) : seuils d'entrée et de sortie distincts.
- `cooldown_until` par tâche : pas de nouvelle migration avant cette date
  (invariant I5).
- Au plus `K` migrations par fenêtre et par tâche, et par hôte source.
- Un hôte qui vient de **recevoir** une tâche n'en réémet pas avant son propre
  `cooldown`.

## 7. Admission côté cible (effet de troupeau)

Sans contrôle, un hôte chaud envoie tout vers le même voisin frais, qui chauffe
à son tour.

1. **Admission avant gel.** La source obtient `ADMIT` (§4.3) avant de geler `X`.
   `T` accorde un billet **avec expiration** et accumule les réservations en
   cours dans son calcul de capacité : `Σ réservations + charge ≤ capacité`
   (invariant I6, y compris la marge thermique **projetée**).
2. **Débit limité.** Seau à jetons : au plus `M` migrations entrantes par
   fenêtre.
3. **Choix de cible.** Ne pas prendre « le meilleur » pour tous : tirer `k`
   candidats au hasard et retenir le meilleur (puissance de `k` choix,
   `déduit`), ou ordonner les migrations par priorité.
4. **Refus.** Une source refusée attend avec un délai aléatoire (jitter) avant
   de redemander, ou bien `Throttle`.

## 8. Concurrence structurée (C4)

`_concurrency.md` décide qu'un `spawn` hors `scope` est une erreur de
compilation et qu'un enfant ne survit pas à son scope. Une tâche migrée reste
l'enfant du scope de son **hôte d'origine** :

- sa terminaison et ses pannes sont remontées au scope parent par **message** ;
- l'annulation du scope se propage par message à l'hôte courant de l'enfant ;
- si l'hôte du parent disparaît, l'enfant est **annulé** (pas de tâche orpheline).

Tension à trancher (D9) : v1 **épingle** les enfants d'un scope, et seuls les
acteurs détachés de façon structurée et les tâches pures migrent ; ou bien on
définit des **scopes distants**. Recommandation : la première, plus petite.

## 9. Adressage après migration

`send(pid, msg)` doit rester agnostique de la localité. Trois options (D7) :

| Option | Mécanisme | Remarque |
|---|---|---|
| a | **Relais** (stub) laissé sur la source pendant un TTL | Simple, mais la source reste dans le chemin. |
| b | **Annuaire** (registre `pid → hôte courant`) | Une indirection, point de défaillance à gérer. |
| c | PID **opaque** sans `NodeId`, résolu par le runtime | Plus propre, mais change la représentation du PID. |

Recommandation : (a) pour le prototype (conforme à R6, qui exige déjà que la
source transfère les messages), puis (c). `Generation` identifie l'incarnation
d'un acteur ; recommandation : **ne pas** la réutiliser comme `epoch` de
migration (deux notions distinctes).

## 10. Vérification

### 10.1 Invariants

| # | Invariant | Statut visé |
|---|---|---|
| I1 | À tout instant, au plus un hôte exécute `X`. | vérifié par simulation puis exploration exhaustive |
| I2 | Conservation du budget : `dépensable + séquestre + transit` constant. | idem |
| I3 | Pas de perte silencieuse : `X` est `Running`, en transfert journalisé, `Terminated` ou `Failed(InDoubt)`. | idem |
| I4 | `epoch` ne décroît jamais ; tout message périmé est ignoré. | idem |
| I5 | Au moins `cooldown` entre deux migrations d'une même tâche ; au plus `K` par fenêtre. | simulation de la politique |
| I6 | Les réservations acceptées par `T` ne dépassent jamais sa capacité. | simulation de la politique |
| I7 | `X` n'est placée que sur un hôte dont `caps ⊇ caps_req` et `effects ⊇ effects_req`. | décidable statiquement (§5) |

### 10.2 Simulateur déterministe

Écrit en Heaven, avec `lib/random.hvn` pour une graine fixée : événements
ordonnés, hôtes simulés (températures scriptées, charge, liens), **injecteur de
fautes** (perte, doublon, réordonnancement, crash puis redémarrage, partition
puis guérison). Chaque pas vérifie I1 à I7. Rejouable à l'identique à partir de
la graine, ce qui rend toute défaillance reproductible.

### 10.3 Exploration exhaustive

Sur une petite instance (2 hôtes, 1 tâche, nombre de messages borné), on
énumère **tous** les entrelacements de messages, pertes, doublons et crashs et
on vérifie I1 à I4 sur chaque état atteignable. Une instance de cette taille
est dans la portée d'un parcours en largeur écrit en Heaven. Ce n'est pas une
preuve pour N hôtes, c'est une **vérification bornée** : à annoncer comme telle.

## 11. Plan par étapes

| Étape | Contenu | Prérequis | Critère de sortie |
|---|---|---|---|
| **P0** | Trancher les décisions du §12. | cette spec | décisions notées |
| **P1** | Politique de placement **pure** en Heaven (§3, §6, §7) : types `Host`, `Task`, `Vue`, `Mémoire`, `decide`. Remplace le jouet de `lib/os/scheduler.hvn` ; `drop_id` passe en `int_eq`. | P0 | tests unitaires ; compile en MIR et en natif (couverture MIR en bénéfice) |
| **P2** | Simulateur déterministe + invariants **de la politique** (I5, I6, I7). | P1 | scénarios thermiques scriptés ; zéro ping-pong |
| **P3** | Machine à états du **transfert** (§4) + injection de fautes + exploration exhaustive (I1 à I4). | P2 | zéro violation sur l'instance bornée |
| **P4** | Instantané / restauration d'un acteur entre deux `Store` du **même** processus. | `copyClosureBetweenStores`, HVN1 partiel, sites `span_a.slice` | aller-retour identique, dédoublonnage par hash |
| **P5** | Deux processus OS (socket local), puis deux hôtes ; capteurs réels. | P3 vert, P4 vert, capacités effectives | migration réelle sous perte de paquets injectée |

Règles issues de `_concurrency.md` à respecter : **pas de migration distribuée
avant P3 vert**, pas de WebRTC/pair avant le prototype 2, pas de scheduler par
paradigme, ne pas confondre QTT (statique) et budget (exécution).

Le coût de P1 est faible et immédiat : c'est la seule étape qui ne dépend
d'aucun chantier ouvert.

## 12. Décisions à prendre par l'auteur

D1 à D4 sont à trancher en premier (elles bloquent P1 à P3) ; les autres peuvent
attendre leur étape. Pour chacune : les options, la recommandation et ce qu'elle engage.

| # | Décision | Options | Recommandation |
|---|---|---|---|
| **D1** | **Granularité des époques et des baux** | `epoch` par tâche (compteur de migrations) + `incarnation` par nœud ; ou une `epoch` globale par nœud | Par tâche + incarnation. Les **baux** ne servent qu'à la vivacité (billets d'admission, âge des mesures, `τ_fail`) : durée à fixer par mesure du RTT réel, pas par une valeur inventée. |
| **D2** | **Throttle contre migration** | §3.4 : throttle d'abord, migration si le throttle ne suffit pas ; ou migration directe | Throttle d'abord, évacuation forcée sur prédiction critique. |
| **D3** | **Format d'état d'un acteur entre deux messages** | sous-store HVN1 (option D) + mailbox + budget + métadonnées, **enveloppe TLV neuve** ; code par référence de hash de module ou expédié | Sous-store HVN1 ; enveloppe `{magic, version, genre, pid, epoch, attempt, incarnation, taille, checksum}` + sections ; code **par référence** quand les modules sont identiques. |
| **D4** | **Seuils d'hystérésis** | `T_haut`, `T_bas`, `dwell`, `cooldown`, `K`, `horizon`, `marge` | Pas de valeurs inventées : les calibrer par mesure sur ta machine, sur le profil `thermal_zone`. Chiffres d'exemple possibles pour les tests de simulation, marqués « non mesurés ». |
| D5 | Détecteur de panne `τ_fail` et visibilité de l'`incarnation` | heartbeat + membership ; ou aucun | Heartbeat simple pour le prototype ; sans lui, le doute dure indéfiniment (sûreté intacte). |
| D6 | Journal de décision de la source et de `COMMITTED` côté cible | durable (disque) ; ou mémoire seulement | Mémoire pour P3/P4 (`Failed(InDoubt)` en cas de crash) ; durable avant toute utilisation réelle. |
| D7 | Adressage après migration | §9 (a), (b) ou (c) | (a) puis (c). |
| D8 | Estimation du travail restant | borne `budget_restant` ; `cost-run` ; déclaré ; facteur `α` | Borne avec `α` prudent ; affiner avec `cost-run` ensuite. |
| D9 | Scopes structurés et migration | épingler les enfants de scope ; ou scopes distants | Épingler (v1). |
| D10 | Confiance envers le code reçu | refuser le code étranger ; ou le vérifier / le signer / le confiner | v1 : **n'accepter que du code identique par hash**. |
| D11 | Budget scalaire ou vecteur, divisible ou non | `Budget` actuel (3 champs) ; transfert partiel | Vecteur (déjà là) ; divisible en v2. |

## 13. Hors périmètre

- Migration d'une tâche **en cours de récursion** (continuations complètes) :
  dépend de `_continuations.md`, aucune implémentation aujourd'hui.
- Rangée d'effets **typée** dans le vérificateur (§5.3).
- Consensus entre plus de deux participants (Paxos commit, Raft).
- Migration de code natif compilé (par opposition à l'état d'un acteur).
- Garanties de temps réel dur.
- Capacités effectives dans le langage : dépendance externe (`_capabilities_gap.md`).
  Le matching du §3.2 est écrit contre `capability.zig`, mais n'a de valeur de
  sécurité qu'une fois `cap_acquire` réel.
- Preuve **non bornée** (N hôtes) des invariants : on annonce une vérification
  bornée (§10.3), pas plus.


## 13. Audit du transport Swarm existant — 2026-12-25

L'audit du chemin réseau actuel révèle une limite plus fondamentale que la simple absence de migration d'acteurs : les messages Swarm ne possèdent pas encore de représentation filaire canonique.

Constats dans `src/runtime/swarm/runtime.zig`, `src/scut/network.zig` et `src/scut/swarm/protocol_swarm.zig` :

- `broadcastTask` transmet `std.mem.asBytes(&task)` ; le récepteur reconstruit le struct avec `std.mem.bytesToValue`.
- La détection des tâches/résultats utilise la taille native de `@sizeOf(SwarmTask)` / `@sizeOf(SwarmResult)` et le champ `magic`.
- Les structs contiennent des entiers natifs, un `f32`, des tableaux fixes et potentiellement du padding. Le transport dépend donc de l'ABI, de l'endianness et du layout Zig ; le checksum du paquet ne transforme pas ce layout en format portable.
- `SwarmTask.init` et `SwarmResult.init` tronquent silencieusement les expressions/résultats au-delà de 256 octets.
- Le canal `MatrixSync` sert aussi à transporter ces objets, sans enveloppe de message Swarm versionnée et distincte du delta Matrix.

**Conséquence :** le Swarm actuel est un prototype distribué sur environnements compatibles, pas un protocole réseau stable inter-versions ou inter-architectures. Il ne doit pas servir de base à la migration d'acteurs ou à la distribution de continuations.

### Gate D0 — Codec filaire canonique avant extension du Swarm

Avant d'ajouter claims, ACK, placement ou migration, remplacer la représentation mémoire par un codec explicite :

1. Magic + version + kind + longueur totale, encodés en ordre d'octets fixé.
2. Entiers de largeur définie et ordre little-endian (ou big-endian, mais unique et documenté).
3. Champs à longueur variable avec bornes vérifiées ; aucun tronquage silencieux.
4. Validation des enums, longueurs, versions, flags et octets surnuméraires.
5. Rejet transactionnel des paquets invalides avant mutation des files ou registres.
6. Tests golden bytes, round-trip, troncature à chaque frontière, longueur excessive, enum invalide, version inconnue et compatibilité inter-version.
7. Enveloppe réseau distincte de `MatrixSync`, avec déduplication et identité de message explicites.

Ce codec reste limité aux tâches Swarm sans état. Il ne constitue pas un protocole de processus/acteur. La distribution d'acteurs exige en plus PID avec génération, epochs/fencing, clôture sérialisable, capabilities, ordre de mailbox, reprise et supervision distante, après validation du runtime local.

**Ordre de dépendance retenu :** codec Swarm → garanties de livraison/claims pour tâches pures → continuation locale reprenable → acteur local unifié → protocole de migration d'acteur. La décision de placement reste une fonction pure et testable indépendamment du transport.


## 14. Audit du câblage d'exécution Swarm — 2026-12-25

L'audit du graphe d'appels révèle que le prototype n'est pas encore un service distribué actif de bout en bout :

- `src/runtime/shell/init.zig` construit un `SwarmRuntime` et le transmet aux commandes shell ; `broadcastTask` est donc accessible depuis les commandes.
- `broadcastTask` ajoute la tâche à `pending_tasks` et tente une diffusion réseau.
- `swarmWorkerLoop` existe dans `src/main.zig`, mais l'audit du fichier ne trouve aucun site qui démarre ce worker. `tryResolve` n'a pas d'autre appelant de runtime identifié.
- `global_inbox` et `global_results` restent des pointeurs optionnels initialisés à `null` ; aucun site d'affectation n'a été trouvé. Le handler réseau abandonne donc les tâches/résultats reçus lorsque ces pointeurs sont nuls.
- Le worker, s'il était démarré, lirait des listes partagées avec le thread réseau sans verrou ou contrat SPSC visible. Il ne faut pas simplement activer ce thread avant d'avoir défini la propriété et la synchronisation des files.
- Le corps de l'ancien worker sérialise encore les résultats avec `std.mem.asBytes(&result)`, alors que le chemin réseau n'accepte désormais que l'enveloppe HWSM v1. Le worker doit appeler `broadcastResult` (ou encoder explicitement avec `encodeResult`) avant toute activation ; sinon les réponses ne suivent pas le protocole canonique.

**Conclusion :** l'initialisation du runtime dans le shell et la diffusion sortante existent, mais le chemin réception → exécution distante → retour résultat n'est pas câblé. Aucune exécution distribuée fonctionnelle ne doit être revendiquée à ce stade. Le codec D0 ne résout que la portabilité des messages, pas le cycle de vie du service ni la concurrence des files.

### Gate D1 — Service Swarm explicite

1. Remplacer les pointeurs globaux optionnels par un service possédé par le runtime shell, avec démarrage/arrêt explicites.
2. Définir les files d'entrée/sortie et leur modèle de synchronisation (SPSC/MPSC ou mutex), puis attribuer chaque file à un propriétaire unique.
3. Démarrer et joindre les workers depuis ce service ; ne pas lancer de thread détaché.
4. Acheminer les messages réseau décodés vers la file d'entrée et les résultats vers la file de sortie.
5. Ajouter un test loopback local, puis un test d'intégration à deux processus : publication, réception, résolution, réponse, corrélation et timeout.
6. Ajouter déduplication et idempotence avant les retries. Les claims/leases ne viennent qu'après cette boucle minimale.

Le service doit être utilisable sans scheduler distribué : un worker local peut traiter une tâche pure, mais l'ordonnanceur et les acteurs ne doivent pas partager des files non synchronisées.


### Mise à jour du gate D0 — codec HWSM v1 (2026-12-25)

Le codec HWSM v1 est intégré dans `main` via la PR #73 (commit `9d9b29d`) ; la CI native + WASM est verte sur le HEAD fusionné :

- enveloppe HWSM distincte, version 1, type de message, longueur exacte et
  ordre little-endian fixé ;
- encodeurs/décodeurs de tâches et résultats, validation des enums, longueurs
  bornées, confiance finie et rejet des préfixes tronqués ;
- golden bytes et tests round-trip/rejets ;
- émission des tâches via `encodeTask`, réception via `decodeTask`/
  `decodeResult`, et API `broadcastResult`.

La migration de l'ABI brute vers HWSM est validée : le gate D0 est clos.
MatrixSync reste le transport UDP externe. Le worker Swarm et ses files ne sont
toujours pas initialisés par le runtime shell ; le chemin d'exécution distante
reste inactif jusqu'au gate D1.
