# Chapitre 6b — Effets réseau

Heaven est a evaluation paresseuse.

## Regle d'Or
Utilisez des expressions sequentielles :

```heaven
let cap=(cap_acquire "net:listen:8080") in
let sock=(@net_listen cap 8080) in
(print "OO")
let client=(@net_accept cap sock) in
(@net_close cap client)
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
rejetés. Le payload est copié avant publication dans la file.

**Limite importante :** le callback et le décodeur ne signifient pas que
le transport WebRTC natif est opérationnel. Le backend natif sélectionné
reste un stub ; l'intégration effective de libdatachannel reste à faire.
Voir [`docs/spec/_network_ownership.md`](../../spec/_network_ownership.md).
