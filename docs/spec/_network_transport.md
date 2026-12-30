# Heaven — Architecture des transports réseau

**Statut :** proposition architecturale avec sous-systèmes en cours d'implémentation
**Date de conception :** 2026-12-18
**État du code vérifié :** 2026-12-30
**Portée :** API réseau, transports, signalisation et protocole de messages.

## État d'implémentation — 2026-12-30

- **TCP signaling** : serveur modulaire et client présents, framing et
  protocole JSON versionné, sessions/PeerId/routage, files sortantes
  bornées ; tests locaux de connexion et de routage.
- **Sécurité signaling** : loopback par défaut et plafond de workers,
  mais pas de TLS ni d'authentification cryptographique des pairs.
- **WebRTC natif** : backend libdatachannel et ABI moderne disponibles
  avec `-Dwebrtc-native=true` ; stub par défaut.
- **Intégration runtime** : le runtime utilise encore l'API historique ;
  les callbacks modernes ne sont pas raccordés au serveur de signalisation
  et à la file applicative. Aucun échange P2P complet entre deux processus
  n'est validé.
- **WebSocket / WebTransport / HTTP/3** : restent des pistes ou transports
  non implémentés dans ce jalon.

Le code de signalisation ne doit pas être confondu avec une preuve de
transport pair-à-pair opérationnel.

## 1. Objectifs

Heaven doit disposer d'une abstraction réseau indépendante des
protocoles et des plateformes.

Cette abstraction doit permettre :

- la communication client-serveur ;
- la communication directe entre pairs ;
- les flux fiables et ordonnés ;
- les datagrammes non fiables ;
- le multiplexage de plusieurs flux ;
- le contrôle de congestion et de pression ;
- la découverte et la coordination des nœuds ;
- une implémentation native, navigateur et WASM ;
- une évolution des transports sans modification du cœur du runtime.

Le réseau ne doit pas imposer un protocole particulier aux acteurs,
aux files de messages, au MIR ou aux structures de données distribuées.

## 2. Architecture générale

Trois responsabilités sont séparées.

### 2.1 API réseau Heaven

Le cœur utilise une interface conceptuelle commune :

- `connect(endpoint)`
- `close(connection)`
- `send(destination, message, options)`
- `receive()`
- `openStream(destination, options)`
- `sendDatagram(destination, message)`
- `capabilities()`

Les noms définitifs et les signatures Zig restent à définir lors
de la conception de l'API.

### 2.2 Couche transport

Chaque transport expose ses capacités :

| Capacité | Signification |
|---|---|
| reliable | livraison fiable |
| ordered | conservation de l'ordre |
| datagram | messages non fiables |
| bidirectional | flux bidirectionnels |
| unidirectional | flux unidirectionnels |
| multiplexed | plusieurs flux indépendants |
| peer_to_peer | communication directe entre pairs |
| encrypted | chiffrement du transport |

La sélection du transport dépend des capacités requises, de la
plateforme, de la disponibilité et de la politique réseau.

Aucun appelant ne doit supposer qu'une capacité est disponible
sans la vérifier.

### 2.3 Protocole applicatif

Les messages Heaven possèdent une représentation indépendante
du transport.

Le transport ne doit pas redéfinir la sémantique des messages,
des identifiants de pairs ou des types de messages.

## 3. Transports ciblés

### 3.1 WebTransport / QUIC

Transport privilégié pour les communications client-serveur
lorsqu'il est disponible.

Capacités recherchées :

- flux fiables bidirectionnels ;
- flux fiables unidirectionnels ;
- datagrammes non fiables ;
- multiplexage ;
- isolation des flux ;
- chiffrement via TLS ;
- contrôle de congestion fourni par QUIC.

Cas d'usage :

- synchronisation d'e-graphs ;
- transferts de données ;
- échanges de preuves ;
- télémétrie ;
- communications entre acteurs ;
- réplication et coordination.

Contraintes :

- nécessite HTTP/3 et TLS ;
- nécessite un serveur compatible ;
- disponibilité variable selon les environnements ;
- limites de taille et de congestion des datagrammes à respecter.

WebTransport est client-serveur. Il ne remplace pas le transport
pair-à-pair direct.

### 3.2 TCP persistant — transport actuellement implémenté

Le premier transport opérationnel de signalisation Heaven est un
client-serveur TCP persistant.

Il utilise :

- une connexion TCP par session ;
- des trames préfixées par une longueur de 4 octets Big Endian ;
- un contenu JSON UTF-8 ;
- une taille maximale de trame de 1 MiB ;
- un lecteur et un écrivain indépendants ;
- une file sortante bornée et une gestion des écritures partielles.

Ce transport fournit un flux fiable et ordonné. Il ne fournit pas
de datagrammes ni de multiplexage applicatif indépendant.

Le serveur TCP est un transport natif de signalisation, pas un
serveur HTTP ni un serveur WebSocket. Il ne remplace donc pas
l'interface HTTP/IDE de Heaven.

**Limites actuelles :** le listener utilise TCP sans TLS ni
authentification cryptographique. Il ne doit pas être considéré
comme sûr pour une exposition sur un réseau non fiable.

### 3.3 WebSocket

Transport de compatibilité et de repli à réaliser.

Cas d'usage :

- signalisation depuis les navigateurs ;
- environnements sans WebTransport ;
- outils et services existants.

WebSocket fournit un canal fiable et ordonné. Il ne fournit pas
nativement de datagrammes ni de flux multiplexés indépendants.
Il n'est pas encore implémenté par le serveur de signalisation
TCP décrit dans ce document.

### 3.4 WebRTC DataChannel

Transport pair-à-pair.

Cas d'usage :

- communication directe entre nœuds ;
- échanges distribués ;
- synchronisation entre pairs ;
- coopération entre acteurs.

Les DataChannels peuvent fournir des canaux fiables et ordonnés,
ou des canaux configurés pour des livraisons non fiables.

Le backend natif Linux utilise libdatachannel. Il est sélectionné
explicitement avec `-Dwebrtc-native=true` ; le stub reste le backend
par défaut. L'API Heaven expose la création et la fermeture des pairs,
les descriptions SDP, les candidats ICE et l'envoi de messages binaires.
Les identifiants de pairs font 16 octets. Les buffers reçus dans les
callbacks sont empruntés et doivent être copiés si leur durée de vie
doit dépasser celle du callback.

La signalisation WebRTC reste indépendante du transport de données.
L'intégration et le linkage natifs sont validés, mais l'échange réel
entre deux pairs, y compris l'ouverture du DataChannel, reste à tester.

### 3.5 Transport natif

Le backend WebRTC natif Linux est implémenté avec libdatachannel et
activable par option de build. Ce choix d'implémentation ne doit pas
conditionner l'API réseau Heaven : les capacités logiques et le contrat
public restent indépendants de la bibliothèque sous-jacente.

Les backends natifs macOS et Windows ne sont pas établis par ce jalon.
Le navigateur et WASM utilisent leurs intégrations hôtes respectives ;
ils ne sont pas couverts par la validation du backend natif Linux.

## 4. Signalisation et découverte

La signalisation est un service distinct du transport applicatif.
Elle coordonne les pairs mais ne transporte pas leurs données
applicatives après établissement d'un canal direct.

### 4.1 Architecture cible

Les serveurs de rendezvous sont interchangeables et facultatifs
après établissement d'une connexion pair-à-pair.

Le système doit permettre :

- plusieurs points de rendezvous ou bootstrap ;
- l'enregistrement et la découverte des pairs ;
- le routage des offres, réponses SDP et candidats ICE ;
- la détection des départs ;
- le maintien des connexions directes lorsque le rendezvous
  devient indisponible ;
- un relais comme solution de repli lorsque la connexion directe
  est impossible.

Un serveur de rendezvous ne doit pas devenir un point central
obligatoire pour les échanges déjà établis.

### 4.2 Protocole de signalisation TCP v1 — implémenté

Le protocole actuellement opérationnel utilise des connexions
TCP persistantes et un framing indépendant du JSON.

**Framing :**

| Champ | Format |
|---|---|
| Longueur | 4 octets, entier non signé Big Endian |
| Corps | JSON UTF-8 |
| Taille maximale du corps | 1 MiB |
| Trame vide | interdite |

La longueur préfixée désigne le nombre d'octets du corps JSON,
sans inclure les quatre octets du préfixe.

**Enveloppe JSON :**

| Champ | Type | Règle |
|---|---|---|
| `version` | entier | valeur 1 |
| `type` | chaîne | type de message défini ci-dessous |
| `sender_peer_id` | chaîne | 32 caractères hexadécimaux |
| `target_peer_id` | chaîne ou null | destinataire si nécessaire |
| `request_id` | chaîne ou null | identifiant de corrélation facultatif |
| `payload` | chaîne ou null | contenu opaque selon le message |

Le `PeerId` représente 16 octets encodés en hexadécimal.
Les lettres hexadécimales majuscules et minuscules sont acceptées.

**Types v1 :**

| Type JSON | Direction et rôle |
|---|---|
| `register` | client vers serveur : inscription |
| `registered` | serveur vers client : confirmation |
| `peer_list` | serveur vers client : état des pairs connus |
| `offer` | pair vers pair via serveur : offre SDP opaque |
| `answer` | pair vers pair via serveur : réponse SDP opaque |
| `ice_candidate` | pair vers pair via serveur : candidat ICE opaque |
| `peer_left` | serveur vers pairs : notification de départ |
| `heartbeat` | client et serveur : maintien de session |
| `error` | serveur vers client : erreur de protocole |

Pour `offer`, `answer` et `ice_candidate`, un destinataire et
un payload sont obligatoires. Le serveur authentifie la
correspondance entre l'identité enregistrée de la session et
`sender_peer_id`, puis route le message. Il ne décode pas le SDP.

Lorsqu'un pair s'inscrit, il reçoit sa confirmation et une liste
des pairs présents. Les pairs déjà connectés reçoivent une liste
actualisée. Lorsqu'un pair quitte le serveur, les pairs encore
inscrits reçoivent `peer_left` avec son identité dans
`sender_peer_id`, sans destinataire ni payload.

Une reconnexion remplace l'ancienne session associée au même
PeerId. La fermeture d'une ancienne session ne doit pas retirer
l'identité détenue par la nouvelle session.

Le heartbeat permet de vérifier la session et reçoit un accusé
de réception.

### 4.3 Limites de sécurité et d'interopérabilité

Le PeerId est une identité déclarée, pas une preuve
cryptographique. Le contrôle effectué par le serveur empêche
l'usurpation d'un autre PeerId déjà enregistré dans le protocole,
mais ne prouve pas l'identité réelle du client.

La version actuelle ne fournit pas encore :

- TLS ;
- authentification cryptographique des nœuds ;
- protection complète contre les rejeux ;
- limitation de débit par identité ;
- mécanisme de relais des données applicatives.

Le serveur écoute actuellement sur toutes les interfaces IPv4.
Son exposition sur un réseau non fiable nécessite une couche
de sécurité supplémentaire.

### 4.4 Transports de signalisation futurs

WebSocket et WebTransport pourront transporter le même protocole
logique, sous réserve de définir leur adaptation de framing.
Ils ne sont pas fournis par l'implémentation TCP v1.

La signalisation reste indépendante du transport de données
pair-à-pair. Les DataChannels WebRTC constituent le transport
direct visé pour les échanges applicatifs.

## 5. Enveloppe binaire Heaven

### 5.1 Format existant

Le format actuellement utilisé par JavaScript et Zig est :

| Offset | Taille | Champ |
|---:|---:|---|
| 0 | 16 octets | peer_id |
| 16 | 1 octet | message_type |
| 17 | 8 octets | timestamp, little-endian |
| 25 | variable | payload |

La taille minimale est donc de 25 octets.

Les types actuellement reconnus sont :

| Valeur | Type |
|---:|---|
| 1 | handshake |
| 2 | egraph_sync |
| 3 | proof_request |
| 4 | proof_result |
| 5 | work_steal_request |
| 6 | work_steal_response |

Ce format constitue le format historique à préserver pendant
la transition.

### 5.2 Identité du pair

Le `peer_id` contenu dans l'enveloppe ne constitue pas à lui seul
une preuve d'identité.

Le runtime doit vérifier sa cohérence avec l'identité associée
à la connexion authentifiée.

L'identifiant fourni par un callback de transport ne doit jamais
être remplacé par une valeur fictive.

### 5.3 Évolution du protocole

Une évolution versionnée du format devra être conçue avant
l'ajout de nouveaux champs.

Elle devra prévoir :

- une identification non ambiguë de la version ;
- la compatibilité contrôlée avec le format historique ;
- la validation des longueurs ;
- la validation des types ;
- des limites de taille ;
- une politique explicite pour les extensions.

Aucun changement incompatible du format actuel n'est autorisé
sans migration et tests différentiels.

## 6. Fiabilité et sémantique

La fiabilité doit être choisie selon le type de communication.

| Usage | Politique recommandée |
|---|---|
| handshake | fiable, ordonné |
| synchronisation e-graph | fiable |
| requête de preuve | fiable |
| résultat de preuve | fiable |
| work stealing | fiable |
| télémétrie éphémère | datagramme possible |
| présence | datagramme ou message fiable selon le besoin |

Un message non fiable peut être perdu, dupliqué ou reçu dans
un ordre différent.

Les applications qui utilisent des datagrammes doivent donc
supporter explicitement ces propriétés.

Le protocole applicatif ne doit pas supposer que tous les
transports garantissent la livraison.

## 7. Pression, limites et propriété mémoire

Chaque transport doit définir :

- une taille maximale de message ;
- une limite de mémoire en attente ;
- une politique de backpressure ;
- une politique de fermeture ;
- une politique d'annulation ;
- le transfert de propriété des buffers.

Les datagrammes doivent respecter les limites effectives du
transport et éviter la fragmentation IP lorsque possible.

Les buffers reçus appartiennent au runtime après transfert
explicite de propriété.

Les erreurs d'envoi ne doivent jamais laisser croire qu'un
message a été livré.

La fermeture d'une connexion doit libérer les messages en attente
selon les règles de propriété du transport et des files Heaven.

## 8. Sécurité

Les connexions réseau doivent être authentifiées selon le
déploiement et le modèle de confiance.

Principes :

- TLS pour les transports client-serveur ;
- chiffrement et authentification fournis par WebRTC ;
- validation des identités de pairs ;
- validation stricte des messages entrants ;
- limites de taille et de débit ;
- protection contre les rejeux lorsque nécessaire ;
- séparation entre identité déclarée et identité authentifiée.

Le `peer_id` n'est pas un secret et ne constitue pas un mécanisme
d'authentification.

La gestion des clés et l'identité cryptographique feront l'objet
d'une spécification dédiée.

## 9. Sélection du transport

La sélection ne doit pas être codée en dur dans le runtime.

Elle doit prendre en compte :

1. les capacités requises par l'opération ;
2. les capacités du transport ;
3. la plateforme ;
4. la disponibilité effective ;
5. les préférences de déploiement ;
6. les contraintes de sécurité.

Ordre indicatif :

- WebTransport pour le client-serveur ;
- WebSocket si WebTransport est indisponible ;
- WebRTC DataChannel pour le pair-à-pair ;
- relais serveur lorsque la connexion directe est impossible.

Un repli doit préserver la sémantique demandée.
Un transport incapable de fournir la fiabilité requise ne peut
pas être sélectionné silencieusement.

## 10. Plateformes

| Plateforme | WebTransport | WebSocket | WebRTC |
|---|---|---|---|
| Navigateur | API native JS | API native JS | API native JS |
| WASM freestanding | via hôte JS | via hôte JS | via hôte JS |
| Linux natif | backend à sélectionner | backend à sélectionner | libdatachannel intégré, opt-in ; P2P à valider |
| macOS natif | backend à sélectionner | backend à sélectionner | non implémenté par ce jalon |
| Windows natif | backend à sélectionner | backend à sélectionner | non implémenté par ce jalon |
| WASI | selon hôte | selon hôte | selon hôte |

Les capacités réelles doivent être détectées à l'exécution
lorsqu'elles dépendent de l'environnement.

## 11. Tests de conformité

La couche réseau devra disposer de tests indépendants du transport.

Tests requis :

- encode/decode de l'enveloppe ;
- rejet des messages trop courts ;
- rejet des types inconnus ;
- validation de l'identité du pair ;
- limites de taille ;
- transfert de propriété des buffers ;
- pression et saturation des files ;
- fermeture pendant une réception ;
- fermeture pendant un envoi ;
- perte et désordre des datagrammes ;
- négociation des capacités ;
- repli de transport ;
- tests différentiels entre implémentations.

Les mêmes fixtures applicatives doivent être utilisées pour
les transports natifs et navigateur lorsque leurs capacités
le permettent.

## 12. Plan d'intégration

### N0 — Contrat

- définir les capacités ;
- définir les erreurs ;
- définir les règles de propriété mémoire ;
- stabiliser le contrat de l'API.

### N1 — Abstraction

- introduire l'interface transport ;
- isoler les transports actuels ;
- conserver les interfaces publiques existantes pendant
  la migration.

### N2 — Signalisation

- [x] définir un protocole logique versionné ;
- [x] implémenter le framing TCP persistant ;
- [x] implémenter le registre et le routage entre pairs ;
- [x] gérer la découverte et les notifications de départ ;
- [ ] ajouter TLS et une authentification cryptographique ;
- [ ] prendre en charge WebSocket ;
- [ ] préparer WebTransport.

### N3 — WebTransport

- valider un serveur HTTP/3 ;
- valider les flux et datagrammes ;
- intégrer le client navigateur ;
- sélectionner un backend natif.

### N4 — Pair-à-pair

- valider l'association entre peer_id et DataChannel par un test de bout en bout ;
- compléter et valider le cycle SDP et ICE ;
- tester l'ouverture et les échanges DataChannel dans les deux sens ;
- tester les échanges natifs et navigateur.

### N5 — Conformité et optimisation

- tests différentiels ;
- tests de charge ;
- mesures de latence ;
- mesures mémoire ;
- stratégies de repli.

## 13. Décisions encore ouvertes

Les points suivants nécessitent des prototypes avant décision :

- bibliothèque WebTransport native ;
- bibliothèque WebSocket native ;
- serveur HTTP/3 et terminaison TLS ;
- format versionné de l'enveloppe ;
- identité cryptographique des nœuds ;
- stratégie de relais pair-à-pair ;
- limites de taille et de débit ;
- garanties de livraison par catégorie de message.

Aucune dépendance native ne doit être choisie uniquement parce
qu'elle est déjà présente dans le dépôt.

## 14. Principe directeur

Le cœur de Heaven exprime les besoins de communication.
La couche réseau choisit un transport capable de les satisfaire.
Le protocole applicatif conserve la même sémantique sur toutes
les plateformes.

**Un contrat réseau, plusieurs transports, une seule sémantique.**

## Frontière des identifiants de pair RTC

Deux ABI coexistent pendant la migration et ne doivent pas être confondues :

- l'API historique `rtc_init` transporte un `remote_peer_id` sous forme de chaîne C hexadécimale terminée par NUL (32 caractères) ;
- l'API versionnée `heaven_rtc_init` transmet un identifiant binaire fixe de 16 octets dans ses callbacks.

Le pont conserve deux points d'entrée distincts. Le callback historique valide et décode la chaîne hexadécimale sans lire au-delà du terminateur ; le callback natif compare les 16 octets bruts. Les deux vérifient ensuite la cohérence avec l'identifiant inclus dans l'enveloppe applicative. Le callback natif dédié n'implique pas que le runtime l'utilise déjà : l'intégration de `NativeWebRTC` et le test entre deux processus restent à réaliser.
