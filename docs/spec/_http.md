# Legacy HTTP server — retired

**Historical specification**

**Module historique** : `core/http.hvn`
**Statut** : retiré le 2026-12-30 — ne pas utiliser comme serveur.

Le serveur historique ouvrait un listener TCP par `raw_syscall6`, écoutait
sur toutes les interfaces et construisait un chemin de fichier à partir de
l'URL avant `io_open`. Il ne garantissait ni confinement à la racine publique,
ni parsing HTTP correct, ni limites de framing. Il a donc été désactivé.

Le module `core/http.hvn` ne conserve que quelques helpers de compatibilité et fixtures mémoire
nécessaires aux tests historiques. Il n'expose plus de boucle réseau, d'accept, de lecture
de requête, d'ouverture de fichier ou d'envoi de réponse. Toute réintroduction
de ces effets dans ce module est interdite.

## Serveur canonique

Utiliser le serveur natif adossé aux capabilities :

```sh
zig build
./zig-out/bin/heaven --http-serve 8080
```

Source : `core/http_server.hvn`, avec `stdlib/net/http.hvn`,
`stdlib/net/tcp.hvn` et les handles TCP opaques gérés par Engine.

Ce serveur est lui-même en cours de durcissement. La lecture TCP actuelle
est limitée à un seul bloc de 4096 octets ; le framing Content-Length,
les lectures incrémentales, les délais de requête et l'authentification
des sessions Studio ne sont pas encore considérés comme terminés.

Le parseur de ligne de requête rejette désormais les lignes sans CR,
sans séparateur méthode/cible, sans séparateur cible/version ou sans cible.
Le serveur transforme le sentinelle invalide en réponse `400 Bad Request`
avant le routage et tout accès au filesystem. Cette validation ne constitue
pas un parseur HTTP complet : les en-têtes, le framing du corps, les méthodes
supportées et les limites de taille restent à traiter.
Voir #654, #692, #855 et #874.

## Helpers historiques conservés

| Fonction | Usage restant |
|---|---|
| `http_404` | fixture de réponse 404 |
| `http_build_response` | fixture de sérialisation |
| `http_normalize_path` | normalisation pure de suffixe `/` |
| `http_mk_sa_8080` | allocation d'une fixture binaire historique |

Ces helpers ne donnent aucun accès réseau ni filesystem. `http_mk_sa_8080`
alloue un tampon mémoire de fixture ; les autres fonctions conservées sont
purement locales.

## Tests

`tests/test_http.hvn` couvre les helpers de compatibilité conservés.
`tests/web/test_legacy_http_retired.mjs` vérifie que le module ne réintroduit
pas les syscalls, primitives IO ou fonctions d'écoute du serveur historique.
