# Capabilities

## Décisions de design

### Reference capabilities : **pas de Pony**

Pas d'`iso`/`val`/`ref`/`box`/`tag` en tant que types dédiés.
La discipline d'usage est portée par **QTT** :

| Pony | Équivalent Heaven |
|---|---|
| `iso` | `linear x` (exactement 1 usage) |
| `val` | défaut (implicite `many`, valeurs pures) |
| `ref` | `many` + effets contrôlés via `perform` |
| `box` | lecture seule, dérivée du contexte |
| `tag` | identité, via `sym` + cap dédiée |

Raisons : QTT est strictement plus général, cohérent avec les
6 primitives, non-effacé au niveau WASM (contrairement à Pony).

### Authority capabilities : **à implémenter**

Inspiré de Goblins (Scheme distribué), réduit à l'essentiel :

- `FsCap`    — accès fichiers.
- `NetCap`   — accès réseau.
- `SpawnCap` — création d'acteurs.
- `ClockCap` — accès horloge / temps.

Ce ne sont **pas** des redondances de WASI / Cap'n Proto, mais
les **types statiques** qui garantissent l'usage correct de ces
mécanismes runtime.

| Aspect | WASI / Cap'n Proto | Heaven caps |
|---|---|---|
| Quand | Runtime | Compile-time |
| Erreur si absent | À l'appel | Rejet du programme |
| Révocation | Non standard | `linear` cap = épuisée après usage |
| Traversée d'acteurs | Ad hoc | QTT + MPST |

## Design pressenti

1. **Capability = valeur linéaire QTT** :

linear fs : FsCap
Impossible de la copier, possible de la transférer.

2. **Enforcement sur les perform** :

perform "ReadFile" path
Le TypeChecker exige une `FsCap` en contexte. Sinon erreur.

3. **Backends** :
- **WASI** : `FsCap` = fd pré-ouvert, `NetCap` = socket pré-ouvert.
- **Cap'n Proto** : `SpawnCap` sérialisable, transmis par message.
- **Natif** : caps injectées au démarrage du REPL.

4. **Intégration MPST** : les caps sont des **labels** de session.
Un acteur Alice avec `NetCap` peut être contraint à ne parler
qu'aux acteurs déclarés dans le protocole global.

## Statut

- 🚧 Roadmap `#capabilities`.
- Trigger : quand Heaven fera du **vrai I/O** (files, réseau) en
WASM — pas avant.
- Effort estimé : 1–2 sessions.

## Historique

- Inspiration initiale (astra-core, 2026-02) : Pony + Goblins.
- Révision (heaven, 2026-09) : Pony supprimé, Goblins gardé.


## État réel du prototype runtime — 2026-12-26

Le dépôt possède maintenant un registre dynamique V0 de capabilities dans
le moteur Zig. Il ne faut pas le confondre avec le modèle statique QTT
décrit plus haut.

- Kinds disponibles : TCP socket/connect/listen/accept/read/write/close,
  UDP socket/sendto/recvfrom/set_timeout, fs_read et egraph_snapshot. Le kind universel
  `any` a été retiré : chaque handle est strictement limité à un kind.
- `cap_acquire` crée ou réutilise un handle runtime. L'acquisition reste
  self-service : elle ne constitue donc pas une frontière de confiance
  contre du code Heaven arbitraire.
- Les scopes de ressource sont exacts par défaut. Un suffixe `*` demande
  explicitement une correspondance par préfixe. Pour les adresses réseau,
  un scope IP peut aussi couvrir le suffixe `:port`.
- `@net_close_udp` ferme explicitement un descripteur UDP brut sous le kind dédié `net:close_udp`. Les descripteurs UDP ne sont pas encore suivis dans la table de handles Engine.
- `@fs_read` vérifie maintenant le handle, le kind et le scope ; les
  segments `..` et les octets NUL sont refusés. La résolution des symlinks,
  la canonicalisation réelle et la protection contre les courses TOCTOU
  ne sont pas encore garanties.
- Les magics TCP `@net_socket`, `@net_connect`, `@net_listen`,
  `@net_accept`, `@net_read`, `@net_write` et `@net_close`
  vérifient chacune leur kind avant l'opération. L'ancienne primitive
  agrégée `@net_http_respond` échoue fermé avec `NotSupported`, car elle
  contournait ces contrôles. UDP vérifie les kinds socket/send/receive/timeout et
  `@net_sendto` contrôle aussi la destination IP:port. Les sockets UDP
  exposent encore des descripteurs OS bruts ; leur ownership opaque reste à faire. `@egraph_snapshot`
  vérifie le handle puis échoue fermé avec `NotSupported` tant que le
  vrai snapshot n'est pas raccordé.
- Les descripteurs TCP OS ne sont plus exposés à Heaven : `@net_socket`,
  `@net_connect` et `@net_listen` retournent des handles opaques Engine.
  `@net_accept` crée un handle client distinct ; read/write/close résolvent
  le handle dans la table Engine et refusent les handles inconnus, fermés,
  de mauvais rôle ou déjà attachés à TLS. La table conserve la ressource
  d'origine (IP:port ou port d'écoute) et les capabilities accept/read/write/
  close sont vérifiées contre cette ressource. TLS verrouille le handle TCP
  pendant la session ; `@tls_close` le libère, puis `@net_close` doit le
  fermer avec la capability réseau correspondante. `@tls_connect/read/write/close` exigent maintenant leurs kinds TLS dédiés ;
  chaque opération TLS peut être limitée au hostname associé à la connexion
  (`tls:read:<host>`, `tls:write:<host>`, `tls:close:<host>`). Un scope vide
  reste volontairement global pour compatibilité. La provenance UDP et l'ownership opaque des sockets restent à traiter.
- `@egraph_snapshot` vérifie le handle, mais retourne `NotSupported`
  tant qu'aucun snapshot réel n'est raccordé au moteur.

Ce V0 est un contrôle dynamique partiel, pas une sandbox complète.
L'objectif architectural reste une capability typée, linéaire et
transférable via QTT, avec des grants hôte explicites et une vérification
statique des effets. Le passage de V0 à ce modèle doit préserver une
frontière de confiance claire.
