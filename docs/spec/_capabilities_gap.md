# Capabilities : état réel et dette restante (C5)

**État vérifié** : 2026-12-27

## Implémentation présente

- `cap_acquire(scope)` accepte un kind explicite (par ex. `fs:read`,
  `net:connect`, `tls:read`) et une ressource facultative séparée par un
  `:` supplémentaire (par ex. `net:connect:example.org`). Il crée un
  identifiant dans `Engine.capabilities` et met en cache le couple
  kind/ressource ; une acquisition identique dans le même Engine renvoie
  le même ID.
- `checkCap(engine, id, kind, resource)` rejette les ID inconnus, les
  types incompatibles et les ressources hors du scope autorisé.
- Les kinds sont désormais strictement typés : le kind universel `any`
  n'est plus accepté par `parseCapKind` et ne peut plus être créé via
  `cap_acquire`. Un handle ne peut autoriser qu'un seul kind.
- `@net_set_timeout` exige désormais le kind distinct `net:set_timeout` (il ne réutilise plus `net:recvfrom`) et refuse les descripteurs négatifs, les secondes négatives et les conversions secondes→nanosecondes qui déborderaient `u64` ; le chemin est indisponible sur les cibles freestanding. La capability n'est pas encore liée à un handle UDP opaque : sa portée reste globale et le descripteur brut n'est pas authentifié par Engine.
- Les chemins `@net_socket`, `@net_socket_udp`, `@net_connect`,
  `@net_listen`, `@net_accept`, `@net_read`, `@net_write`,
  `@net_close`, les opérations UDP vérifiées, `@fs_read` et
  `@egraph_snapshot` appellent `checkCap` avant l'effet. La primitive
  agrégée `@net_http_respond`, qui contournait les contrôles TCP, échoue
  désormais fermé avec `NotSupported`. Le snapshot E-Graph valide son
  handle puis retourne `NotSupported` tant que le snapshot réel n'est
  pas raccordé.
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
   une capability, notamment TLS, les syscalls bruts et les chemins d'accès indirects.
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
  natives ; auditer les scopes TLS et leur liaison à l'autorité du handle
  TCP sous-jacent.
- Auditer toutes les magics, FFI, syscalls et opérations indirectes.
- Tests négatifs par kind, ressource, dérivation, révocation et expiration.

Voir D31 et C5 dans `DECISIONS.md`.
