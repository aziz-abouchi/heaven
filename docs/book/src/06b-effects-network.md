# Chapitre 6b — Effets réseau

Heaven est a evaluation paresseuse.

## Regle d'Or
Les handles `cap_acquire` sont typés et les magics TCP exigent maintenant
un kind distinct pour listen/accept/read/write/close. L'acquisition reste
self-service et le fd n'est pas encore lié à son autorité d'origine :
ce mécanisme n'est pas une frontière de sécurité. Utilisez des expressions
séquentielles :

```heaven
let cap=(cap_acquire "net:listen:8080") in
let sock=(@net_listen cap 8080) in
(print "OO")
let accept_cap=(cap_acquire "net:accept") in
let close_cap=(cap_acquire "net:close") in
let client=(@net_accept accept_cap sock) in
(@net_close close_cap client)
```
## Cycle de vie des messages réseau (17 décembre 2026)

Une file réseau doit définir qui possède chaque buffer. Le contrat
implémenté est le suivant : `push` copie le payload ; `pop` transfère
la propriété au consommateur ; une éviction ou la destruction de la
file libère les messages qu'elle détient encore. Le consommateur libère
le buffer qu'il a reçu.

Les files de commandes appliquent également une destruction explicite
des éléments restants. À l'arrêt, il faut d'abord empêcher les nouvelles
publications et joindre les threads, puis vider les files. Détruire une
file pendant qu'un producteur peut encore l'utiliser serait une course
de cycle de vie.

![Propriété et cycle de vie des messages](images/network-ownership.svg)

Le pont WebRTC expose maintenant un callback et décode une enveloppe
contenant l'identifiant du pair, le type, un timestamp little-endian
et le payload. Les enveloppes trop courtes et les types inconnus sont
rejetés. Le peer_id embarqué est comparé à l'identifiant de pair fourni par la session locale ; cette cohérence ne constitue pas, à elle seule, une authentification cryptographique du pair. Les trames entrantes et sortantes sont plafonnées à 1 MiB ; la sortie vérifie aussi la cohérence entre le peer_id de l'enveloppe et la destination avant copie depuis la mémoire WASM. La file applique une limite de 16 MiB de payload en plus de sa capacité en nombre de messages. Le buffer sortant de chaque DataChannel est également plafonné à 16 MiB via `bufferedAmount`. Le payload entrant est copié avant publication dans la file.

**Frontière de validation :** le backend natif libdatachannel est
intégré sous Linux et son linkage est validé. Il est optionnel : sans
`-Dwebrtc-native=true`, le build conserve le stub. Cette validation ne
prouve pas encore un échange réel entre deux pairs : la signalisation
SDP/ICE, l'ouverture du DataChannel et les messages de bout en bout
restent à tester. Voir [`docs/spec/_network_ownership.md`](../../spec/_network_ownership.md).
