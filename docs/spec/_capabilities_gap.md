# Capabilities : état réel et dette restante (C5)

**État vérifié** : 2026-12-26

## Implémentation présente

- `cap_acquire(scope)` parse un `kind[:resource]`, crée un identifiant
  dans `Engine.capabilities` et met en cache le couple kind/ressource.
  Une acquisition identique dans le même Engine renvoie le même ID.
- `checkCap(engine, id, kind, resource)` rejette les ID inconnus, les
  types incompatibles et les ressources hors du préfixe autorisé.
- Les magics UDP `@net_socket_udp`, `@net_sendto`, `@net_recvfrom` et `@net_set_timeout` appellent `checkCap` avant l'effet, mais lui passent une ressource vide : le kind est contrôlé, pas la destination IP/port. Cette couverture ne s'étend pas aux magics TCP/TLS.
- `@fs_read` consomme mais ignore le handle et ne vérifie pas le chemin (issue #100).
- `@egraph_snapshot` consomme mais ignore le handle ; il renvoie encore un JSON codé en dur.
- Les magics TCP/TLS listées dans l'issue #123 consomment parfois le handle sans `checkCap`, ou n'acceptent aucun handle.

## Limites de sécurité restantes

Ce mécanisme est une vérification de handles typés, pas encore une
frontière d'autorisation/sandbox :

1. **Acquisition self-service** : tout programme Heaven peut appeler
   `cap_acquire` pour tout scope reconnu ; aucune politique de grants
   externe n'autorise ou ne refuse l'acquisition.
2. **Scope universel** : `cap_acquire "any"` crée un handle accepté par
   tous les types dans `checkCap`. Il ne doit pas être exposé à du code
   non fiable.
3. **Pas de linéarité** : les handles ne sont pas consommés après usage.
4. **Pas de révocation/expiration** : les entrées vivent avec l'Engine.
5. **Couverture incomplète** : `@fs_read` ignore son handle (issue #100) ; `@net_socket`, `@net_connect`, `@net_listen`, `@net_accept`, `@net_read`, `@net_write`, `@net_close`, `@net_http_respond` et les quatre magics TLS ne vérifient pas les capabilities (issue #123). `@egraph_snapshot` ignore également son handle. Seules certaines opérations UDP appellent actuellement `checkCap`, avec ressource vide (pas de scope destination) ; l'audit doit rester exhaustif.
6. **Ressources par préfixe** : le contrôle autorise volontairement un
   préfixe de ressource (ex. IP couvrant IP:port) ; les frontières
   d'autorité doivent être documentées par API.

## Conséquence

Un handle erroné ou d'un autre type est rejeté sur les chemins vérifiés,
mais un programme peut s'auto-acquérir les droits connus. Ne pas présenter
ce mécanisme comme un sandbox hostile ni comme une sécurité de processus.
La vérification explicite reste utile pour typer les effets et préparer
une politique d'autorisation réelle.

## Suite nécessaire

- Politique d'acquisition fournie par l'hôte/runtime, distincte du code
  Heaven qui demande le handle.
- Refuser le scope `any` hors tests privilégiés.
- Linéarité QTT ou révocation explicite.
- Couvrir toutes les magics TCP, UDP, TLS, fichiers et snapshots (issues #100 et #123).
- Tests négatifs par kind, ressource, révocation et expiration.

Voir D31 et C5 dans `DECISIONS.md`.
