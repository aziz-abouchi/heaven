# Capabilities : état réel et dette restante (C5)

**État vérifié** : 2026-12-26

## Implémentation présente

- `cap_acquire(scope)` parse un `kind[:resource]`, crée un identifiant
  dans `Engine.capabilities` et met en cache le couple kind/ressource.
  Une acquisition identique dans le même Engine renvoie le même ID.
- `checkCap(engine, id, kind, resource)` rejette les ID inconnus, les
  types incompatibles et les ressources hors du scope autorisé.
- Les kinds sont désormais strictement typés : le kind universel `any`
  n'est plus accepté par `parseCapKind` et ne peut plus être créé via
  `cap_acquire`. Un handle ne peut autoriser qu'un seul kind.
- Les chemins `@net_socket`, `@net_socket_udp`, `@net_connect`,
  `@net_listen`, les opérations UDP vérifiées, les opérations TLS
  connect/read/write/close, `@fs_read` et `@egraph_snapshot` appellent
  `checkCap` avant l'effet. Le snapshot
  E-Graph valide son handle puis retourne `NotSupported` tant que le
  snapshot réel n'est pas raccordé.
- Les scopes de ressource exacts sont privilégiés ; le wildcard explicite
  `*` autorise un préfixe. Le cas historique IP:port reste limité au
  séparateur `:`.

## Limites de sécurité restantes

Ce mécanisme est une vérification dynamique de handles, pas encore une
frontière d'autorisation/sandbox :

1. **Acquisition self-service** : tout programme Heaven peut encore appeler
   `cap_acquire` pour tout scope reconnu ; aucune politique de grants
   fournie par l'hôte ne décide encore qui peut obtenir ces droits.
2. **Pas de linéarité** : les handles ne sont pas consommés après usage.
3. **Pas de révocation/expiration** : les entrées vivent avec l'Engine.
4. **Couverture à auditer** : chaque primitive d'effet doit être reliée à
   une capability, notamment les variantes TCP accept/read/write/close,
   TLS, les syscalls bruts et les chemins d'accès indirects.
5. **Liaison ressource/objet incomplète** : vérifier un kind et une
   destination ne prouve pas encore que le fd utilisé a été créé sous
   cette capability. Les handles de socket doivent être associés à leur
   autorité d'origine.
6. **Filesystem** : les segments `..` et les octets NUL sont refusés,
   mais canonicalisation, symlinks et courses TOCTOU restent à traiter.
7. **Ressources par préfixe** : chaque API doit définir explicitement si
   son scope est exact, hiérarchique ou wildcard.

### Opérations TCP

Les opérations `@net_accept`, `@net_read`, `@net_write` et
`@net_close` vérifient leur kind avant l'appel système. La primitive
agrégée `@net_http_respond` échoue fermé avec `NotSupported`, car elle
ne permettait pas de contrôler séparément ces opérations.

Cette vérification ne lie toutefois pas encore le fd à la capability qui
a autorisé sa création. Un handle valide de kind correct peut donc encore
être présenté avec un fd arbitraire. Le binding fd/capability, l'héritage
TLS, les scopes réseau et les syscalls bruts restent à traiter.

### Opérations TLS

`@tls_connect` reçoit maintenant une capability `tls:connect` dont le scope
peut être limité au nom d'hôte. `@tls_read`, `@tls_write` et `@tls_close`
reçoivent chacun une capability de kind distinct (`tls:read`,
`tls:write`, `tls:close`). Les contrôles sont exécutés avant l'accès au
handle TLS ou à OpenSSL. Les scopes read/write/close sont encore globaux ;
le handle TLS n'est pas encore lié à l'autorité du socket TCP sous-jacent.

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
- Associer les handles de ressources (fd, TLS, fichiers) à leur capability
  d'origine et vérifier cette association à chaque opération.
- Auditer toutes les magics, FFI, syscalls et opérations indirectes.
- Tests négatifs par kind, ressource, dérivation, révocation et expiration.

Voir D31 et C5 dans `DECISIONS.md`.
