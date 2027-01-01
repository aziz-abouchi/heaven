# Capabilities : état réel et dette restante (C5)

**État vérifié** : 2026-12-28

## Implémentation présente

| Primitive / famille | Contrôle runtime vérifié | Ressource et limites restantes |
|---|---|---|
| TCP `@net_socket`, `@net_connect`, `@net_listen` | Kinds dédiés, handles OS opaques détenus par Engine | IP:port pour client ; port d'écoute pour listener |
| TCP `@net_accept`, `@net_read`, `@net_write`, `@net_close` | Kind vérifié avant effet ; handles inconnus, mauvais rôle ou attachés à TLS rejetés | Ressource héritée du socket TCP dans la table Engine |
| TLS `@tls_connect/read/write/close` | Kind distinct par opération ; handle TLS détenu par Engine | Hostname lié au handle TCP ; NUL dans le hostname rejeté ; validation certificat/hostname par le backend |
| UDP `@net_socket_udp`, `@net_sendto`, `@net_recvfrom`, `@net_set_timeout` | Kinds distincts pour socket/send/receive/timeout ; `@net_set_timeout` exige `net:set_timeout` | `sendto` contrôle IP:port ; timeout et réception restent globaux, et les sockets UDP exposent des descripteurs OS bruts sans table de handles Engine ni provenance par socket |
| Filesystem `@fs_read` | Handle `fs_read`, kind et scope contrôlés ; NUL et segments `..` rejetés | Canonicalisation réelle, symlinks et TOCTOU non résolus |
| E-Graph `@egraph_snapshot` | Handle `egraph_snapshot` vérifié | Échoue fermé avec `NotSupported` tant que le snapshot réel n'est pas implémenté |
| HTTP agrégé `@net_http_respond` | Échoue fermé avec `NotSupported` | Ne contourne pas les capabilities TCP |

- `cap_acquire(scope)` crée ou réutilise un identifiant dans `Engine.capabilities` ; l'acquisition reste self-service.
- `checkCap(engine, id, kind, resource)` rejette les ID inconnus, les kinds incompatibles et les ressources hors scope.
- Le kind universel `any` n'est pas accepté. Les scopes sont exacts par défaut ; le suffixe explicite `*` demande un préfixe. Le matching réseau tient compte du séparateur IP:port.
- `@net_set_timeout` utilise désormais la capability dédiée `net:set_timeout` (PR #392) ; il rejette les descripteurs/secondes négatifs ainsi que les conversions secondes→nanosecondes qui déborderaient `u64` et reste indisponible sur les cibles freestanding. La capability n'est pas encore liée à un handle UDP opaque : la portée du timeout reste globale et le descripteur brut n'est pas authentifié par Engine.

## Limites de sécurité restantes

Ce mécanisme est une vérification dynamique de handles, pas encore une
frontière d'autorisation/sandbox :

1. **Acquisition self-service** : tout programme Heaven peut encore appeler
   `cap_acquire` pour tout scope reconnu ; aucune politique de grants
   fournie par l'hôte ne décide encore qui peut obtenir ces droits.
2. **Pas de linéarité** : les handles ne sont pas consommés après usage.
3. **Pas de révocation/expiration** : les entrées vivent avec l'Engine.
4. **Couverture à auditer** : chaque primitive d'effet doit être reliée à
   une capability, notamment les opérations UDP, les syscalls bruts et les chemins d'accès indirects ; TCP/TLS ont déjà des contrôles dédiés sur les opérations répertoriées ci-dessus.
5. **Portée de l'autorité** : les handles TCP sont désormais opaques,
   Engine-owned et associés à une ressource (IP:port pour un client,
   port d'écoute pour un serveur). Les opérations accept/read/write/close
   vérifient leur capability contre cette ressource. L'acquisition reste
   self-service. `@tls_connect/read/write/close` exigent désormais leurs
   kinds dédiés ; le scope de chaque opération peut cibler le hostname
   associé au handle TLS. Un scope vide reste global pour compatibilité.
   Le backend vérifie également la chaîne de certificats via les CA système
   et le hostname du certificat ; les échecs de vérification ferment la connexion.
6. **Filesystem** : les segments `..` et les octets NUL sont refusés,
   mais canonicalisation, symlinks et courses TOCTOU restent à traiter.
7. **Ressources par préfixe** : chaque API doit définir explicitement si
   son scope est exact, hiérarchique ou wildcard.

## Conséquence

La suppression du kind universel ferme une voie d'élévation triviale entre
kinds. Elle ne ferme pas l'acquisition autonome des droits : un programme
peut toujours demander séparément les kinds connus. Ne pas présenter le
mécanisme actuel comme un sandbox hostile ni comme une sécurité de processus.
La frontière de confiance doit être imposée par l'hôte et, pour du code
non fiable, par l'OS ou un runtime réellement isolé.

## Suite nécessaire

- Politique de grants fournie par l'hôte, distincte du code Heaven qui
  demande un handle ; les programmes importés commencent avec zéro droit.
- Capacités transférables par dérivation restrictive, avec révocation et
  durée de vie explicites.
- Étendre l'ownership opaque aux handles UDP, fichiers et ressources
  natives ; auditer la provenance de `recvfrom` et les chemins d'accès indirects.
- Auditer toutes les magics, FFI, syscalls et opérations indirectes.
- Tests négatifs par kind, ressource, dérivation, révocation et expiration.

Voir D31 et C5 dans `DECISIONS.md`.


## Relecture des chemins UDP et de l'acquisition — 2027-01-01

Lecture directe de `src/core/engine_expr.zig` sur la branche de travail :

- `@net_socket_udp` vérifie une capability de kind `net_socket_udp`, crée le socket natif et retourne directement son descripteur entier. Contrairement aux sockets TCP, il ne l'enregistre pas dans une table de ressources détenue par Engine.
- `@net_sendto` vérifie une capability `net_sendto` sur la destination IP:port, mais consomme le descripteur entier fourni par le programme sans vérifier qu'il provient d'un socket créé par cet Engine.
- `@net_recvfrom` vérifie une capability `net_recvfrom` à portée globale et accepte également un descripteur entier fourni par le programme. Il n'attache pas l'autorisation à une ressource/socket.
- `@net_set_timeout` vérifie une capability dédiée à portée globale et applique le timeout au descripteur brut fourni ; il n'établit pas de propriété par Engine.
- Le chemin `cap_acquire` interprète une chaîne de scope, résout un kind connu, puis crée/réutilise lui-même un identifiant dans les tables de l'Engine. Il n'y a pas de décision de grant fournie par l'hôte dans ce chemin.

Ces constats confirment les risques déjà listés : un entier de descripteur n'est pas un handle opaque, une capability globale de réception/timeout ne prouve pas l'autorité sur un socket donné, et l'acquisition self-service n'est pas une politique de sécurité. Le fait qu'un programme ne puisse pas fabriquer un ID de capability valide ne suffit pas lorsque le programme peut appeler lui-même `cap_acquire`.

### Ordre de correction recommandé

1. Introduire une table UDP Engine-owned avec handle opaque non réutilisé avant invalidation, kind/état, socket OS, ressource et propriétaire.
2. À la création, fermer immédiatement le socket si l'enregistrement du handle échoue ; ne jamais publier un handle partiellement initialisé.
3. Lier send/receive/timeout/close au handle et à la capability hôte appropriée ; définir précisément la ressource de réception (bind endpoint, peer autorisé ou politique explicitement globale).
4. Ajouter fermeture idempotente, invalidation anti-stale-handle, limites de sockets et nettoyage lors de `Engine.deinit`.
5. Séparer `cap_request` côté programme et `cap_grant` côté hôte. Par défaut, code importé/non fiable : zéro grant. Aucun fallback self-service.
6. Tests adversariaux : fd négatif, fd d'un autre processus/Engine, fd fermé/réutilisé, mauvais kind, scope hors ressource, timeout négatif/débordant, double close, table pleine et échec d'allocation.

**Aucun correctif de sécurité UDP n'est revendiqué ici.** Cette mise à jour est un audit de source ; les tests du dépôt ne sont pas déclarés exécutés.


### Complément de traçage UDP (2027-01-01)

Relecture des branches natives dans `src/core/engine_expr.zig` :

- `@net_sendto` construit bien une ressource `IP:port` et appelle `checkCap(..., .net_sendto, resource)`. Le contrôle de destination existe donc ; le défaut n'est pas l'absence de cette vérification. En revanche, le descripteur passé au syscall reste un entier libre, non résolu via une table de sockets UDP de cet Engine.
- `@net_recvfrom` vérifie une capability `.net_recvfrom` sur la ressource vide `""`, puis transmet le descripteur entier à `recvfromUdp`. La permission n'est pas liée à une socket Engine-owned, ni à une ressource locale explicite.
- `@net_set_timeout` suit le même modèle de capability globale sur ressource vide et accepte un descripteur entier sans vérifier sa propriété.
- `@net_socket_udp` vérifie `.net_socket_udp` sur ressource vide, ouvre la socket et renvoie directement le fd. Contrairement à `@net_connect`, le chemin UDP ne passe pas par `registerTcpSocket` (et ne doit pas être forcé dans une table TCP : il faut une table typée UDP).
- `@net_close` est actuellement implémenté par la voie TCP : il résout `tcpSocketRecord`, vérifie `.net_close` sur la ressource du socket puis ferme le handle. Il ne constitue pas un cycle de fermeture UDP.

La frontière de confiance est double : (1) un fd arbitraire peut désigner une ressource OS qui n'appartient pas à cet Engine ; (2) le système de capabilities actuel est un registre interne consulté par `checkCap`, mais l'acquisition exposée au langage ne prouve pas à elle seule une décision de grant de l'hôte. Il faut donc corriger séparément l'identité/propriété du socket et l'autorité qui crée les grants. La vérification destination de `sendto` doit être conservée dans la migration.

Tests adversariaux requis : fd d'un autre Engine, fd OS arbitraire, handle fermé, handle stale après fermeture, capability sendto sur mauvaise destination, recv/timeout/close avec capability étrangère, échec d'allocation après création OS (fermeture obligatoire), exhaustion de handles et cleanup `deinit`. Les tests doivent prouver le refus avant tout syscall.


### Vérification du cleanup Engine (2027-01-01)

Une inspection complémentaire de `Engine.deinit` et de `closeTcpSocket` dans `src/core/engine_expr.zig` précise le périmètre du constat :

- `closeTcpSocket` retire le handle TCP de la table, ferme son fd OS et libère la ressource associée.
- `Engine.deinit` parcourt la table TCP, ferme chaque fd et libère chaque ressource avant de détruire la table.
- La structure `Engine` possède une table `tcp_sockets` et un compteur `next_tcp_handle`, mais aucune table UDP correspondante dans la zone des champs de ressources réseau inspectée.
- Le chemin `@net_socket_udp` ne publie donc pas un handle que le cleanup Engine pourrait fermer. La fermeture UDP n'est pas simplement oubliée dans une branche de `deinit` : le modèle d'ownership UDP n'existe pas encore.

Cette distinction importe pour le correctif : copier mécaniquement `tcp_sockets` serait insuffisant. Il faut définir une structure UDP typée, décider si le handle encode un slot+génération ou un identifiant monotone non réutilisé, et définir le comportement de fermeture en présence d'opérations concurrentes. L'identifiant monotone évite la réutilisation tant que le compteur ne déborde pas ; il faut alors refuser l'épuisement avant toute création OS, comme le fait déjà le chemin TCP pour ses handles.

**Portée de l'inspection :** elle confirme l'absence de table UDP dans les champs, les opérations et le cleanup consultés. Elle ne constitue pas un audit complet de toutes les ressources natives du runtime. Aucun correctif de code ni test d'exécution n'est revendiqué.


### Complément — contrats d'erreur et d'ownership observés dans les magics UDP (2027-01-01)

Lecture des corps exacts de `@net_socket_udp`, `@net_sendto`, `@net_recvfrom`, `@net_set_timeout`, `@net_close` et de `Engine.deinit` dans `src/core/engine_expr.zig` :

- `@net_socket_udp` retourne le résultat de `platform.net.socketUdp()` comme entier sans tester `fd < 0`. Un échec de création peut donc être présenté au programme comme une valeur entière ordinaire au lieu d'un diagnostic d'ouverture. Aucun enregistrement Engine-owned n'est fait.
- `@net_sendto` valide le type entier du fd et la plage du port, vérifie bien la capability sur `IP:port`, puis appelle `sendtoUdp(fd, ...)`. Il ne valide ni l'appartenance du fd à l'Engine, ni que ce fd est un socket UDP encore ouvert.
- `@net_recvfrom` valide seulement que le fd est un littéral entier ; aucune borne de signe ni résolution de handle n'est faite avant `recvfromUdp`. Le contrôle de capability porte sur la ressource vide.
- `@net_set_timeout` rejette les fd négatifs, mais accepte zéro et ne vérifie pas l'appartenance à l'Engine. Il n'appelle le setter que lorsque le timeout converti est strictement positif ; le sens de zéro (désactivation, no-op ou autre) doit être documenté et testé plutôt que supposé.
- `@net_close` ne traite que les handles présents dans `tcp_sockets` via `tcpSocketRecord` et `closeTcpSocket`. Un fd UDP brut n'a pas de chemin de fermeture associé dans cette API.
- `Engine.deinit` ferme les entrées de `tcp_sockets`, après avoir libéré les connexions TLS, mais aucune table UDP n'existe à parcourir. Le cycle de vie UDP n'est donc pas borné par la durée de vie de l'Engine.

Les cas de test de sécurité doivent vérifier le refus avant syscall, pas seulement l'erreur finale : socket UDP dont l'ouverture échoue ; fd négatif, zéro, arbitraire et déjà fermé ; fd appartenant à un autre Engine ; handle fermé puis réutilisation OS du même numéro ; mauvais kind/scope de capability ; timeout zéro, négatif et débordant ; OOM entre ouverture OS et publication du handle ; exhaustion de l'espace de handles ; destruction Engine avec sockets ouvertes. Les tests doivent aussi vérifier qu'aucune fermeture ne cible un fd qui n'a jamais été possédé par l'Engine.

**Correction de conception requise :** créer un handle UDP opaque distinct du fd OS ; enregistrer la socket et sa ressource avant de publier le handle ; fermer le fd sur tout échec d'enregistrement ; résoudre chaque opération par ce handle ; lier les grants à une ressource définie ; fermer/invalider à `@net_close` et à `Engine.deinit`. Préserver le contrôle `sendto` existant sur la destination. Ne pas traiter la valeur numérique du handle comme une autorisation : le grant doit provenir du contexte hôte.

**État :** audit statique plus précis, aucune modification runtime, aucun test exécuté ou revendiqué. La priorité est de concevoir les contrats d'erreur et d'autorité avant l'implémentation afin d'éviter de transformer un fd brut en simple handle opaque tout en conservant la même faille d'autorisation.


## Vérification des branches UDP sur le code (2027-01-01)

Lecture directe de `src/core/engine_expr.zig` (branche `chore/dismantle-vessel-phase3-2026-12-31`, blocs `@net_socket_udp` à `@net_set_timeout`) :

- `@net_socket_udp` vérifie le grant `.net_socket_udp`, appelle `platform.net.socketUdp()`, puis retourne immédiatement le résultat comme littéral entier. Aucun test de résultat négatif, aucune inscription dans une table Engine et aucun cleanup ne sont effectués dans ce bloc.
- `@net_sendto` résout le fd fourni par l'appelant, contrôle le port et construit la ressource `IP:port` avant `checkCap(..., .net_sendto, resource)`. Ce contrôle de destination est réel et doit être conservé. En revanche, ce chemin ne résout pas le fd dans une table possédée par Engine et ne rejette pas explicitement un fd négatif avant l'appel à `sendtoUdp`.
- `@net_recvfrom` vérifie une capability `.net_recvfrom` de ressource vide, accepte ensuite un fd entier fourni par l'appelant et le passe à `recvfromUdp`. Il ne vérifie ni l'ownership ni le signe du fd dans ce bloc. Une erreur de réception est convertie en `unit`, ce qui masque aussi la distinction entre erreur et absence de données au niveau de cette API.
- `@net_set_timeout` vérifie une capability `.net_set_timeout` de ressource vide et rejette les fd négatifs, mais ne résout pas le fd dans l'Engine. Il ne fait l'appel système que si la durée convertie est strictement positive ; la valeur zéro est donc actuellement un no-op, pas une désactivation démontrée du timeout.
- Les champs Engine inspectés contiennent `tcp_sockets` et `tls_connections`, mais pas de table UDP. `Engine.deinit` ferme les entrées TCP ; aucun équivalent UDP n'est présent dans ce parcours.

La frontière de confiance est donc plus précise que « UDP n'a pas de close » : le résultat de création est directement exposé comme entier, puis trois opérations consomment des entiers fournis par le langage. La capability contrôle certaines opérations et la destination d'envoi, mais ne prouve pas que le descripteur est une socket créée et détenue par cet Engine. Les tests doivent couvrir les retours négatifs de création, fd arbitraires et fermés, fd d'un autre Engine, réutilisation OS, erreur/troncature de réception et sémantique du timeout nul.

**Aucune correction runtime ni aucun test d'exécution n'est inclus dans cette mise à jour documentaire.** Les constats ci-dessus sont des observations statiques des branches nommées ; vérifier également les wrappers de plateforme et leurs conventions de retour avant de fixer le type d'erreur public.


## Durcissement partiel des erreurs UDP (2027-01-01)

Le commit `a76ec77` apporte trois gardes défensives dans `src/core/engine_expr.zig`. Une vérification ultérieure a détecté que `NetworkError` n'était pas déclaré dans `EvalError`; le commit `07636ae` ajoute explicitement cette variante avant de considérer le correctif comme cohérent au niveau du contrat d'erreurs :

1. `@net_socket_udp` convertit désormais le retour négatif de `platform.net.socketUdp()` en `error.NetworkError` au lieu de publier `-1` comme littéral.
2. `@net_sendto` rejette un fd négatif avant l'appel à `sendtoUdp`.
3. `@net_recvfrom` rejette un fd négatif avant l'appel à `recvfromUdp`.

La convention du wrapper est vérifiée dans `src/platform/net_sockets.zig` sur cette branche : `socketUdp() i64` retourne `-1` lorsque `std.posix.socket` échoue. Cette correction ferme donc précisément le chemin où l'échec de création était exposé comme entier utilisable.

**Limite explicite :** ce changement ne résout pas l'ownership. Un fd positif arbitraire, fermé ou appartenant à un autre Engine peut encore atteindre les wrappers. Aucun handle opaque, table UDP, fermeture Engine-owned ou grant lié à une ressource n'a été ajouté. Aucun test/build n'a été exécuté pour ces changements. Le contrat d'erreurs est maintenant déclaré, mais la compilation reste à vérifier. Ne pas considérer ce durcissement partiel comme une correction complète de la frontière UDP.


## Timeout de réception UDP : propagation d'erreur et remise à zéro (2027-01-01)

Le correctif suivant complète le durcissement des wrappers de timeout :

- `platform.net.setRecvTimeout` retourne maintenant `!void` au lieu d'ignorer silencieusement l'échec de `setsockopt(SO_RCVTIMEO)`.
- Les plateformes Windows, WASI et freestanding sans implémentation signalent explicitement `error.NotSupported`.
- `@net_set_timeout` propage l'échec sous la forme `error.NetworkError`.
- L'appel est effectué aussi pour une durée nulle : sur POSIX, un timeval nul désactive le timeout. L'ancien garde `ns > 0` empêchait de réinitialiser un timeout précédemment configuré.

La conversion secondes-vers-nanosecondes reste contrôlée par `timeoutSecondsToNs`. La configuration est maintenant observable, mais les wrappers UDP acceptent encore des FD OS bruts : l'ownership Engine, les handles opaques, le contrôle d'un FD fermé/arbitraire et les grants liés à la socket restent des lacunes ouvertes. Aucun test/build/benchmark n'a été exécuté pour ces changements ; la sémantique POSIX et la compilation de toutes les cibles restent à valider.


### Couverture de la conversion de timeout

Le test `network timeout conversion rejects negative and overflowing seconds` couvre maintenant la frontière arithmétique exacte : la plus grande durée en secondes représentable en nanosecondes (`u64)) est acceptée, et la seconde immédiatement supérieure est rejetée. Les cas zéro, une seconde, valeur négative et `i64.max` restent également couverts. Il s'agit d'une extension du test source, pas d'une preuve d'exécution : le test n'a pas été lancé sur cette branche.


### Nettoyage des sockets après échec d'allocation du handle (2027-01-01)

Les chemins `@net_socket` (TCP) et `@net_socket_udp` ferment maintenant le descripteur OS si la matérialisation de la valeur entière Heaven échoue après création du socket. Pour TCP, le socket déjà enregistré est retiré via `closeTcpSocket`; pour UDP, le descripteur brut est fermé directement. Cela couvre le chemin d'échec d'allocation mémoire à cette frontière et évite de conserver un socket orphelin jusqu'à la destruction de l'Engine.

**Limite inchangée :** UDP expose toujours un descripteur OS brut, n'est pas enregistré dans une table de handles possédés par Engine, et n'est pas fermé par `@net_close` ni par `Engine.deinit`. Ce correctif n'est pas présenté comme une résolution de l'ownership UDP. Les tests/builds ne sont pas déclarés exécutés.


### Propagation des erreurs de réception UDP (2027-01-01)

Le commit `a68a8d3` corrige un contrat d'erreur trompeur dans `@net_recvfrom` : le wrapper POSIX `recvfromUdp` retourne `-1` lorsqu'un appel système échoue ; le moteur convertissait auparavant ce cas en `unit`, indistinguable d'une réception vide pour l'appelant. Le moteur retourne désormais `error.NetworkError` lorsque le résultat est négatif. Un datagramme valide de longueur zéro reste représenté par une chaîne vide.

Cette correction améliore l'observabilité des erreurs mais ne résout pas l'ownership UDP : le fd brut reste accepté, les permissions de réception restent globales, et aucune table UDP Engine-owned n'est encore présente. La sémantique des wrappers non-POSIX et les chemins de test restent à vérifier. Aucun build ni test n'est revendiqué pour ce commit.


### Propagation des erreurs d'envoi UDP (2027-01-01)

Le commit `e2dfb81` applique le même contrat à `@net_sendto` : le wrapper `sendtoUdp` retourne `-1` si la conversion de l'adresse IPv4 ou l'appel système échoue ; le moteur retourne maintenant `error.NetworkError` au lieu d'exposer `-1` comme une longueur envoyée. Les erreurs ne sont donc plus confondues avec un résultat numérique ordinaire. Le contrôle de capability sur la destination `IP:port` est conservé.

La correction n'authentifie toujours pas le fd fourni : l'ownership UDP Engine, les grants hôte et les tests multi-plateformes restent ouverts. Aucun build, test ou benchmark n'est revendiqué.


### Test de contrat des résultats UDP (2027-01-01)

Le commit `76002e3` factorise la conversion du résultat des wrappers UDP dans `udpResultOrError` et ajoute un test unitaire pur : `-1` doit produire `NetworkError`, tandis que `0` et une longueur positive restent des résultats valides. Cela protège explicitement la distinction entre échec système et datagramme vide sans dépendre d'un réseau réel. Le test est ajouté mais n'a pas été exécuté dans cet environnement.


### Audit ciblé du cycle de vie UDP — état observé au HEAD `8f24efb` (2027-01-01)

Inspection de `src/core/engine_expr.zig` :

- `@net_socket_udp` retourne encore le descripteur OS brut. Il n'existe pas de table `udp_sockets` Engine-owned ni de fonction de résolution de handle UDP.
- `@net_sendto`, `@net_recvfrom` et `@net_set_timeout` acceptent un entier FD fourni par le programme ; ils ne vérifient donc pas que le FD appartient à cet Engine, qu'il désigne un socket UDP vivant, ou qu'il n'a pas été fermé/réutilisé.
- Les capabilities de réception et de timeout sont contrôlées avec la ressource vide `""`, pas avec une identité de socket. `sendto` conserve, lui, le contrôle de destination `IP:port`.
- `@net_close` résout exclusivement les handles TCP. `Engine.deinit` ferme les connexions TLS puis les sockets TCP, mais aucune ressource UDP n'est enregistrée pour être nettoyée.
- Le `errdefer` de création UDP ferme le FD si la matérialisation de la valeur échoue ; il ne corrige aucun des défauts d'ownership ci-dessus.

Conséquence : la capability seule ne rend pas les opérations UDP sûres contre un FD forgé, étranger ou périmé. Ne pas exposer cette API comme sandboxée/isolée. La correction doit migrer ensemble la création, les trois opérations, la fermeture, le nettoyage `deinit`, les scopes de capability et les tests. La migration doit partager un espace de handles non ambigu avec TCP (ou utiliser un encodage typé prouvé sans collision), vérifier l'épuisement avant l'appel système et fermer le FD si l'enregistrement échoue.

Tests obligatoires avant de déclarer le correctif terminé : FD brut arbitraire refusé ; handle inconnu/périmé refusé ; handle d'un autre Engine refusé ; handle TCP refusé par les opérations UDP ; fermeture invalide le handle ; `deinit` ferme tous les sockets ; échec d'allocation/enregistrement ferme le FD ; grants recv/timeout insuffisants refusés ; destination sendto hors grant refusée. Aucun de ces tests n'est revendiqué comme exécuté ici.

Cette section est un audit de code, pas une preuve d'exécution. Aucun build, test, fuzz ou benchmark n'a été exécuté pour cet état.
