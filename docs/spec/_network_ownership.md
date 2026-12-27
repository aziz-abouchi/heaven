# Réseau — propriété des messages et cycle de vie

État : implémentation en cours, 17 décembre 2026.

## Contrat de propriété

Les files réseau appliquent un contrat explicite :

1. `push` duplique le payload avant de le conserver. En cas d'échec,
   l'appelant conserve son buffer et la file ne prend rien en charge.
2. `pop` transfère le payload au consommateur. Celui-ci devient
   responsable de sa libération.
3. Une éviction (file pleine) libère le payload et le nœud évincés.
4. `deinit`, `discardAll` et les chemins d'arrêt libèrent les messages
   encore détenus par la file.
5. Les opérations sur la longueur et les mutations concurrentes sont
   protégées par le verrou de la file.

Les files de commandes suivent le même principe : les producteurs
copient les données publiées ; le consommateur récupère les éléments
avec `takeAll`, ou l'arrêt les détruit avec `discardAll`.

## Cycle de vie

L'arrêt doit respecter cet ordre :

- empêcher l'arrivée de nouveaux messages ;
- arrêter ou réveiller les producteurs et consommateurs ;
- joindre les threads concernés ;
- vider les files restantes ;
- libérer les payloads, nœuds et ressources associées.

Une file ne doit pas être détruite pendant qu'un producteur peut encore
y publier un message.

## Pont WebRTC

Le pont expose un callback de réception et décode l'enveloppe binaire :

| Plage | Contenu |
|---|---|
| `0..16` | identifiant du pair |
| `16` | type de message |
| `17..25` | timestamp little-endian |
| `25..` | payload |

Les types reconnus sont 1 à 6. Les enveloppes trop courtes et les types
inconnus sont rejetés. Le payload est copié avant sa mise en file et
libéré si la publication échoue.

## Frontière d'implémentation

L'interface de callback et le décodage ne prouvent pas à eux seuls
qu'un transport WebRTC natif fonctionne. Le build utilise le stub par
défaut. Sous Linux, l'option explicite `-Dwebrtc-native=true` sélectionne
l'adaptateur C++ lié à libdatachannel. Les chemins WASM/JS qui décodent
déjà l'enveloppe ne doivent pas effectuer un second décodage.

## Cycle de vie du backend WebRTC natif

Cette section décrit le contrat de l'adaptateur C++ libdatachannel.
Ce backend est sélectionné sous Linux avec `-Dwebrtc-native=true`.
Sans cette option, le build conserve le stub. L'activation du backend
réel est donc opt-in et ne dépend pas de l'option `-Dnetwork`.

### Propriété des ressources

Chaque pair est représenté par un `PeerContext`, qui porte ses handles
PeerConnection et DataChannel. Le registre des pairs `g_peers` détient
des références partagées (`shared_ptr`). Les registres de routage des
handles PeerConnection et DataChannel utilisent des références faibles
(`weak_ptr`). Les callbacks récupèrent temporairement une référence
partagée afin que le contexte reste vivant pendant leur exécution.

Le pointeur utilisateur installé dans libdatachannel est un sentinelle
statique. Il sert à vérifier que le callback C peut encore être routé ;
ce n'est ni un pointeur vers `PeerContext`, ni un mécanisme de propriété.

### Fermeture d'un pair

`heaven_rtc_peer_close` :

1. désactive le contexte afin de refuser les nouvelles opérations ;
2. attend les opérations qui détiennent le verrou des handles ;
3. détache les handles et retire les entrées des registres Heaven sous
   les verrous internes ;
4. ferme et détruit les ressources libdatachannel hors des verrous
   Heaven.

La fermeture individuelle ne garantit pas que les callbacks déjà
engagés ont terminé au retour de la fonction. Un callback qui avait
déjà récupéré le contexte peut encore être en cours d'exécution.
Les consommateurs doivent donc accepter cette concurrence et ne pas
supposer que `peer_close` constitue une barrière de synchronisation
des callbacks.

### Arrêt global

`heaven_rtc_deinit` bloque les nouvelles opérations et les nouveaux
callbacks, attend la fin des opérations et callbacks déjà protégés,
retire les pairs restants, puis appelle `rtcCleanup`.

Il ne faut pas appeler `heaven_rtc_deinit` depuis un callback : celui-ci
attendrait sa propre fin dans le mécanisme de garde global.

Dans libdatachannel, `rtcCleanup` vide les registres C API et attend
la fin du nettoyage interne, notamment la fermeture du pool de threads
et des services de transport. Cette attente est bornée à dix secondes.
Toutefois, l'implémentation vendor intercepte les exceptions et les
timeouts sans les remonter à l'adaptateur Heaven. Le retour de
`heaven_rtc_deinit` ne permet donc pas de certifier que toutes les
ressources internes ont été libérées ni que la réinitialisation
ultérieure réussira.

### Course à l'arrivée d'un DataChannel

Le callback C d'arrivée d'un DataChannel peut créer son entrée dans
le registre libdatachannel avant de constater que le pointeur utilisateur
du PeerConnection n'est plus disponible. Dans cette course, le canal
peut rester enregistré côté vendor sans être connu des registres Heaven.

De même, si la garde globale refuse un callback d'arrivée pendant
l'arrêt, l'adaptateur ne détruit pas le canal individuellement :
le nettoyage global de libdatachannel est chargé de vider ce registre.
Cette stratégie évite de détruire une ressource en concurrence avec
le nettoyage global.

### Disponibilité du DataChannel

L'adaptateur natif suit désormais l'état d'ouverture du DataChannel dans
un indicateur atomique propre au pair. Les callbacks open/closed mettent
cet état à jour ; la fermeture du pair le remet à false avant de détacher
les handles. `heaven_rtc_send` refuse donc un envoi tant que le canal
n'a pas signalé son ouverture, au lieu de confondre l'existence d'un
handle avec la disponibilité du transport.

Cette garde est une protection locale de cycle de vie, pas une preuve de
livraison distante. Le retour positif de `rtcSendMessage` indique
l'acceptation par libdatachannel, pas l'acquittement applicatif du pair.
Le test de bout en bout entre deux processus indépendants reste requis.

## Vérifications

Le build natif avec `zig build -Dwebrtc-native=true` et le build
par défaut `zig build` ont été validés le 18 décembre 2026. Le binaire
natif a démarré et chargé ses dépendances ; le build par défaut conserve
le stub. La suite `zig build test --summary all` a réussi avec 652 tests
réussis et 1 ignoré. Les tests MIR soundness et engine ont également
réussi. Les tests différentiels ont donné QBE 83/83, MIR 83/83 et
WASM 81/81, avec deux cas WASM explicitement non supportés.
Aucun échange réel entre deux pairs WebRTC (signalisation SDP/ICE et
DataChannel) n'a encore été validé.
