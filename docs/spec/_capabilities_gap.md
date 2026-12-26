# Capabilities : état réel et dette restante (C5)

**État vérifié** : 2026-12-26, après intégration de la PR #131.

## Implémentation présente

- `cap_acquire(scope)` parse un kind et une ressource, crée un identifiant dans `Engine.capabilities` et met en cache le couple kind/ressource. Une acquisition identique dans le même Engine renvoie le même ID.
- `checkCap(engine, id, kind, resource)` rejette les ID inconnus et les types incompatibles. Les scopes sont exacts par défaut ; un wildcard final `*` autorise un préfixe explicite. Pour les destinations réseau, un scope IP peut couvrir le suffixe `:port`.
- `@fs_read` valide le handle, le kind et la ressource demandée. Il refuse les octets NUL et les segments de chemin `..`. Il ne réalise pas encore une canonicalisation sûre des liens symboliques ni une protection TOCTOU.
- `@net_socket` exige une capability de socket TCP ; les alias `net:socket` et `net:socket_tcp` sont reconnus.
- `@net_connect` valide la capability et le couple IP/port ; `@net_listen` valide la capability et le port, en préservant le port 0 pour l'écoute éphémère.
- Les magics UDP `@net_socket_udp`, `@net_sendto` et `@net_recvfrom` valident les handles ; `@net_sendto` vérifie la destination IP/port.
- `@egraph_snapshot` valide le handle, puis échoue avec `NotSupported` tant qu'un snapshot réel n'est pas raccordé. Il ne renvoie pas de JSON fabriqué.
- Les handles des opérations `@net_accept/read/write/close` ne sont pas encore tous liés à une identité de socket validée. Les opérations TLS et la couverture de l'ensemble des effets réseau restent à auditer.

## Limites de sécurité restantes

Ce mécanisme est une vérification de handles typés, pas encore une frontière d'autorisation ou une sandbox hostile :

1. **Acquisition self-service** : tout programme Heaven peut appeler `cap_acquire` pour tout scope reconnu ; aucune politique de grants externe n'autorise ou ne refuse l'acquisition.
2. **Scope universel** : `cap_acquire "any"` reste reconnu. Il ne doit pas être exposé à du code non fiable.
3. **Pas de linéarité** : les handles ne sont pas consommés après usage.
4. **Pas de révocation/expiration** : les entrées vivent avec l'Engine.
5. **Couverture incomplète** : les opérations accept/read/write/close ne vérifient pas encore toutes l'identité des sockets ; TLS reste à intégrer ; les liens symboliques et les courses TOCTOU ne sont pas résolus.
6. **Chemins et ressources** : le rejet de `..` et NUL ne remplace pas la canonicalisation du chemin réellement ouvert ni la vérification qu'il reste dans le scope après résolution des liens symboliques.
7. **Pas de sandbox processus** : un code non fiable doit rester isolé par l'hôte, avec grants et restrictions OS adaptés.

## Conséquence

Les chemins explicitement vérifiés rejettent un handle absent, inconnu ou d'un autre type, et contrôlent les ressources déclarées. Cela améliore le typage et l'application des effets, mais `cap_acquire` reste self-service et la couverture n'est pas exhaustive. Ne pas présenter le mécanisme comme un sandbox hostile ni comme une sécurité de processus.

## Suite nécessaire

- Politique d'acquisition fournie par l'hôte/runtime, distincte du code Heaven qui demande le handle.
- Restreindre le scope `any` aux contextes privilégiés/tests.
- Linéarité QTT ou révocation explicite.
- Lier chaque opération socket à un handle de socket validé, et compléter l'audit TLS.
- Canonicalisation des chemins avec résistance aux liens symboliques et TOCTOU.
- Tests négatifs par kind, ressource, traversée, révocation et expiration.

Voir D31 et C5 dans `DECISIONS.md`, ainsi que les issues #100 et #123.
