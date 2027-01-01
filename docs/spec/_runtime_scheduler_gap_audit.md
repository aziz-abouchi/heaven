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


## 7. Reconfirmation sur les sources de `main` (2027-01-01)

Les fichiers ont été relus sur `main` après l'audit initial. Les constats suivants sont confirmés :

- `src/runtime/green.zig` conserve le chemin `spawn` synchrone décrit plus haut : `eval_fn` est appelé dans `spawn`, puis le résultat est enregistré avec `thread = null`. Les tâches/hook restent des tableaux parcourus linéairement.
- `src/runtime/scheduler/scheduler.zig` expose désormais des primitives plus riches : `beginWait`, `beginTimedWait`, `wakeWait`, `cancelWait`, `abortWait`, `expireTimedWaits`, leases de continuations et génération anti-rejeu. Ces primitives améliorent le contrat logique, mais ne constituent pas une boucle d'événements OS ni un scheduler concurrent.
- Les commentaires de `restoreAndRequeueContinuation`, `beginWait` et `expireTimedWaits` exigent une coordination sérialisée par le runtime. Le fichier ne fournit pas lui-même de verrou, d'atomicité multi-thread ou de mécanisme de capture.
- `next` parcourt toujours le tableau des tâches ; `expireTimedWaits` parcourt les tâches pour trouver les échéances. Leur coût est donc linéaire en nombre de tâches pour ces opérations. Aucun benchmark ne permet encore de dire si cela constitue un goulot réel.
- `WaitKey` contient un index stable, un TaskId, un source_id et une génération. Le commentaire précise que cette clé n'est pas un secret ni une capability cryptographique. Elle doit rester un jeton de coordination interne, pas une frontière d'autorisation.
- `src/platform/tls.zig` confirme toujours `SSL_connect` synchrone et le polling WANT_READ/WANT_WRITE avec sommeil de 1 ms dans `read`.

### Conséquences actualisées

1. Ne pas ajouter de primitives lock-free ni de work stealing avant de définir le propriétaire de la sérialisation, les transitions atomiques et la gestion des événements tardifs.
2. Le prochain incrément runtime doit relier le scheduler logique à un adaptateur d'événements concret, sans confondre `WaitKey` avec une capability de sécurité.
3. Évaluer les scans linéaires sur une baseline mesurée avant de choisir une structure de file, un timer wheel ou un index d'échéances.
4. Sortir les opérations TLS bloquantes des workers CPU ou fournir une API non bloquante réellement pilotée par événements.
5. Le constat est statique : aucune propriété de concurrence, de préemption effective, de latence ou de débit n'est prouvée par cette relecture.

**Statut** : sources reconfirmées sur `main` au moment de la lecture ; audit statique uniquement. Les call sites complets, la sérialisation runtime et les mesures restent à établir.


## 8. Frontière UDP/DNS et entropie (relecture de `main`, 2027-01-01)

La relecture de `lib/random.hvn`, `lib/syscall/linux_x86_64.hvn`, `stdlib/net/dns.hvn` et `stdlib/net/udp.hvn` révèle des limites de sécurité à traiter avant tout usage de DNS comme ancrage de confiance :

- `rand_os_linux` alloue 8 octets, appelle `getrandom` via `raw_syscall 318`, ignore le nombre d'octets/erreur retourné, puis lit systématiquement les 8 octets. L'état du buffer n'est donc pas établi en cas d'échec ou de retour partiel. Ce helper ne doit pas être utilisé pour une décision de sécurité.
- `dns_build_query` encode l'identifiant DNS constant 4660.
- `udp_recvfrom` expose seulement le résultat reçu dans son wrapper Heaven ; aucune adresse source n'est exposée par cette signature.
- La documentation des capabilities indique que les sockets UDP exposent encore des descripteurs OS bruts, sans table de handles Engine ni provenance par socket. Le timeout et la réception restent globaux.
- Le chemin `dns_resolve_a_com` ne lie pas contractuellement l'adresse validée à une future connexion.

La perte de provenance est confirmée au niveau natif : `src/platform/net_sockets.zig:recvfromUdp` appelle `std.posix.recvfrom(fd, buf, 0, null, null)`, avec les pointeurs d'adresse et de port source à `null`. `src/core/engine_expr.zig:@net_recvfrom` ne conserve ensuite que les octets reçus et retourne une chaîne ; `stdlib/net/udp.hvn` ne publie que `udp_recvfrom cap fd`. La source du datagramme est donc effectivement abandonnée par l'adaptateur natif, et pas seulement masquée par le wrapper Heaven. Le correctif devra préserver le pair source dans le résultat et ajouter un test de rejet d'une réponse provenant d'un pair différent. Cela établit une limitation d'interface, pas à lui seul une exploitation démontrée. Le chantier est suivi par les issues #1096 et #1100.

## 9. Mesures de performance et de frugalité : séparation des passes

La relecture de `bench/compare/run.py` et `bench/compare/README.md` confirme que :

- la campagne chronométrée standard n'active pas `HEAVEN_ALLOC_STATS` et ne parse pas sa sortie stderr ;
- les métriques d'allocations restent donc `not_collected`, et les copies sémantiques `not_instrumented` ;
- le compteur allocateur est process-level, limité à l'allocateur principal du CLI ; il ne remplace ni RSS ni les réservations OS, et n'attribue pas les allocations aux phases ;
- le diagnostic allocateur doit rester une passe distincte des mesures temps/énergie pour éviter que les atomiques et la sortie stderr contaminent les temps.

Pour les comparaisons SCC/QBE, les rapports doivent relier les deux passes via les mêmes hashes de source, workload, binaire, flags et environnement. Toute donnée absente conserve son état et sa raison ; elle n'est jamais convertie en zéro.


## 10. Échec DNS V1 : inventaire précis du run CI (2027-01-01)

Le journal du run `53066105940` sur le HEAD `350f08eaf25c2fa4f0d1d0575cffcfa1974d694c` donne 26 assertions passées et 13 échouées dans `tests/test_dns_v1.hvn` (39 assertions au total). Les échecs ne se réduisent pas à une faute d'offset de fixture :

- `dns_question_end` et `dns_question_end_safe` ne renvoient pas l'offset attendu 23 pour la question `a.com` ;
- `dns_first_a_ip` ne renvoie pas l'adresse attendue pour la réponse nominale ;
- les tests de rejet du RDLENGTH A non égal à quatre, des pointeurs de compression forward/non canoniques, d'un owner vers un suffixe différent et d'un owner non compressé acceptent des messages que la suite attend comme invalides ;
- les deux tests de frontière QNAME (255 octets valides et 257 octets invalides) ne donnent pas les résultats attendus ;
- le test `dns_mutated_qtype bytes` modifie l'octet 20 de `1` à `28`. Comme l'octet 19 vaut `0`, le QTYPE big-endian devient bien `28` ; cette mutation est cohérente et le parseur doit rejeter la question non-A.

Le test QTYPE ne présente pas d'incohérence d'offset : l'octet 19 vaut zéro et la mutation de l'octet 20 à 28 devrait donner QTYPE 28. Or l'assertion qui relit les octets mutés échoue elle-même. Les tests négatifs utilisant `dns_mutate_byte` sont donc inconclusifs tant que le helper `poke_byte` → `string_of_bytes` → `peek_u16_be` n'est pas validé ; ils ne prouvent pas que le parseur accepte ces messages. En revanche, `dns_question_end`, `dns_question_end_safe` et le chemin nominal `dns_first_a_ip` échouent directement. L'issue #1100 suit cette séparation. Ces résultats proviennent d'un log CI, pas d'une reproduction locale. Aucun changement de parseur n'est validé par cette observation.

## 11. Priorités de mesure : SCC MIR et scheduler (2027-01-01)

### 11.1 SCC sparse de la PR #1087

La relecture du patch de `src/core/mir.zig` montre que le chemin dense Floyd-Warshall a été remplacé par deux listes d'adjacence et Kosaraju itératif. Le graphe est construit en inspectant les blocs MIR, avec une table symbole→indice ; le résultat est trié pour rester déterministe. L'oracle dense reste dans les tests, pas dans le chemin de production.

Le contrat annoncé par le patch est O(B + V log V + E) en temps attendu et O(V + E) en espace, avec B blocs MIR inspectés. La partie hash-map relève d'une complexité attendue, pas d'une borne worst-case déterministe. Les listes d'adjacence peuvent contenir des arêtes dupliquées : c'est correct pour Kosaraju, mais cela augmente le coût proportionnellement aux doublons.

**Critères avant promotion** :
- CI complète verte sur le HEAD exact et comparaison différentielle de la partition SCC ;
- campagne A/B dense-oracle versus sparse sur graphes creux/denses, tailles croissantes, cycles disjoints et doublons ;
- séparer construction d'arêtes, deux passes DFS, allocations, octets demandés et pic vivant ;
- conserver le coût de HashMap et des listes par sommet dans l'analyse ;
- ne revendiquer aucun gain avant médianes, dispersion et p95 reproductibles.

L'implémentation est présente dans une PR ouverte, pas fusionnée. L'oracle et les tests ajoutés sont des validations en cours, pas une preuve formelle.

### 11.2 Scheduler : scan global connu

`Scheduler.next()` parcourt `tasks.items` en entier pour choisir une tâche prête. `expireTimedWaits()` parcourt également le tableau des tâches pour expirer les attentes. Cela donne un coût O(N) par sélection et par expiration, N étant le nombre de tâches stockées. Le coût réel dépend de la distribution des états et n'a pas été mesuré.

L'issue #769 suit déjà le remplacement éventuel par des ready queues et un index ActorId→TaskId. Il ne faut pas réimplémenter cette piste en parallèle sans consolider l'issue. La première étape est un benchmark contrôlé à 1k/10k/100k tâches, en variant les proportions ready/blocked/terminal, et en mesurant sélection, wakeup, expirations, allocations, RSS et latences p50/p95/p99. Le modèle de transitions et les invariants de WaitKey doivent être validés avant toute structure de file.

**Décision** : pas de work stealing, lock-free queue ou timer wheel avant mesure d'un goulot et définition des invariants de concurrence.
