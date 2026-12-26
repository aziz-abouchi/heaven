# Capabilities : état réel et dette restante (C5)

**État vérifié** : 2026-12-26

## Implémentation présente

- `cap_acquire(scope)` parse un `kind[:resource]`, crée un identifiant
  dans `Engine.capabilities` et met en cache le couple kind/ressource.
  Une acquisition identique dans le même Engine renvoie le même ID.
- `checkCap(engine, id, kind, resource)` rejette les ID inconnus, les
  types incompatibles et les ressources hors du scope autorisé.
- `@net_socket`, `@net_socket_udp`, `@net_connect` et `@net_listen`
  vérifient leur kind avant la création ou la connexion.
- Les opérations UDP `sendto`, `recvfrom` et `set_timeout` vérifient
  leurs kinds ; `sendto` contrôle également la destination IP:port.
- `@fs_read` vérifie le handle, le kind et le scope ; les segments `..`
  et les octets NUL sont refusés.
- `@egraph_snapshot` vérifie son handle, puis retourne `NotSupported`
  tant qu'aucun snapshot réel n'est raccordé au moteur.

## Limites de sécurité restantes

Ce mécanisme est une vérification dynamique de handles, pas encore une
frontière d'autorisation/sandbox :

1. **Acquisition self-service** : tout programme Heaven peut appeler
   `cap_acquire` pour tout scope reconnu ; aucune politique de grants
   fournie par l'hôte ne décide encore qui peut obtenir ces droits.
2. **Association ressource/objet incomplète** : les opérations TCP
   vérifient maintenant leur kind avant l'appel système, mais un handle
   de kind correct peut encore être présenté avec un fd arbitraire.
   L'association fd/capability d'origine reste à implémenter.
3. **Pas de linéarité** : les handles ne sont pas consommés après usage.
4. **Pas de révocation/expiration** : les entrées vivent avec l'Engine.
5. **Association ressource/objet incomplète** : vérifier un kind et une
   destination ne prouve pas encore que le fd utilisé a été créé sous
   cette capability. Les sockets doivent être associés à leur autorité.
   `@net_http_respond` est désactivé jusqu'à sa réécriture sur les magics
   TCP composables.
6. **TLS et syscalls bruts** : l'héritage des droits vers TLS et le contrôle
   de `raw_syscall` / `raw_syscall6` restent à traiter.
7. **Filesystem** : la résolution des symlinks, la canonicalisation réelle
   et la protection contre les courses TOCTOU ne sont pas garanties.
8. **UDP receive** : la source distante n'est pas encore restreinte par
   une politique de ressource complète.

## Conséquence

Un handle inconnu ou d'un autre type est rejeté sur les chemins qui
appellent `checkCap`, mais un programme peut encore s'auto-acquérir les
droits connus. Ne pas présenter le mécanisme actuel comme un sandbox
hostile ni comme une sécurité de processus. La frontière de confiance
doit être imposée par l'hôte et, pour du code non fiable, par l'OS ou un
runtime réellement isolé.

## Suite nécessaire

- Politique de grants fournie par l'hôte, distincte du code Heaven qui
  demande un handle ; les programmes importés commencent avec zéro droit.
- Lier les handles de ressources (fd, TLS, fichiers) à leur capability
  d'origine et vérifier cette association à chaque opération.
- Couvrir toutes les magics, FFI, syscalls et opérations indirectes.
- Dérivation restrictive, linéarité, révocation et expiration.
- Tests négatifs par kind, ressource, dérivation, révocation et expiration.

Voir D31 et C5 dans `DECISIONS.md`.
