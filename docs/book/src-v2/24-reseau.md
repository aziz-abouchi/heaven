# Chapitre 24 — HTTP et réseau : trois couches

> **Piège d'entrée.** HTTP n'est pas un protocole magique. C'est une
> string, trois espaces, un retour chariot — et derrière, un socket.
> Heaven traite ces trois couches séparément, et **ce chapitre montre
> ce qui est testé, ce qui marche, et ce qui est encore une cible**.
> La tentation, quand on lit les spécifications (`docs/spec/_http.md`,
> `docs/spec/_network_transport.md`, `docs/spec/_network_ownership.md`), c'est de croire que tout tourne. Ce n'est
> pas le cas. Voici la frontière exacte.

## 1. Trois couches, une seule est magique

Un serveur HTTP en Heaven, ça tient en trois couches empilées :

| Couche | Rôle | État |
|---|---|---|
| **Parser** | réponses client, ligne de requête et path helpers | tests ciblés sur chaînes |
| **Construire** | requête GET et réponse HTTP → string | helpers testés, couverture partielle |
| **Servir** | socket + routage Hab + fichiers | prototype séquentiel, framing incomplet |

La première et la deuxième sont **pures** — elles prennent une string,
rendent une string (ou un entier). Pas de socket, pas d'effet, pas
d'`import` de module système. C'est pour ça qu'elles sont faciles à
tester, et c'est ce que ce chapitre couvre en priorité.

La troisième est un **effet** — un syscall `connect`, un `read`, un
`write`. Elle est plus fragile, plus lente, plus dépendante de
l'environnement. Vous verrez.

## 2. Parser HTTP (testé, pur)

Trois familles de helpers, trois responsabilités : client HTTP dans
`stdlib/net/`, parsing de formulaire dans `stdlib/`, et quelques helpers
de compatibilité dans `core/http.hvn`.

### `http_parse_status` — la ligne de statut

```heaven
import "stdlib/net/http_client.hvn" as HC

(HC.http_parse_status "HTTP/1.1 200 OK")     # => 200
(HC.http_parse_status "HTTP/1.1 404 Not Found") # => 404
(HC.http_parse_status "HTTP/1.1 500 Internal")  # => 500
```

Extrait littéral de `tests/test_http_client.hvn` (7 tests). Rien de
plus : pas de headers, pas de body, juste le code. **C'est déjà ça**,
parce qu'un parser de status correct est la fondation de tout client
HTTP.

### `http_parse_body` — le corps de la réponse

```heaven
(HC.http_parse_body "HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello")
# => "hello"
(HC.http_parse_body "HTTP/1.1 200 OK\r\n\r\n")
# => ""
(HC.http_parse_body "A: 1\r\nB: 2\r\n\r\nX")
# => "X"
```

Le parser trouve le premier `\r\n\r\n` (double CRLF = fin des headers)
et rend tout ce qui suit. **Pas de gestion de Content-Length, pas de
chunked encoding, pas de gzip** — juste la découpe. C'est suffisant
pour un serveur statique qui renvoie du texte.

### `http_build_get` — construire une requête

```heaven
(HC.http_build_get "example.com" "/")
# => "GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n"
```

L'inverse : on part d'un host et d'un path, on construit une requête
qu'un socket pourrait envoyer. La sortie est **déterministe** — c'est
ce qui permet de la tester sans réseau (`tests/test_http_client.hvn`,
test `build_get`).

### `extract_path` et `http_normalize_path` — fixtures de compatibilité

```heaven
extract_path "GET /hab/ide HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
# => "/hab/ide"
(http_normalize_path "/")      # => "/index.html"
(http_normalize_path "/foo/")   # => "/foo/index.html"
(http_normalize_path "/foo.html") # => "/foo.html"
```

`extract_path` est défini dans `tests/test_http.hvn` pour les fixtures ;
ce n'est pas une API serveur exportée. `http_normalize_path` est un
helper de compatibilité conservé dans `core/http.hvn` : il ajoute
`index.html` à un chemin non vide qui se termine par `/`. Il ne réalise
ni canonicalisation générale, ni résolution de `.` / `..`, ni contrôle
de confinement filesystem. Il ne constitue donc pas une barrière de
sécurité pour ouvrir un fichier.

Les tests de `tests/test_http.hvn` vérifient ces helpers mémoire et
quelques fixtures de réponse. Ils ne testent pas un serveur réseau ;
le serveur courant est décrit à la section 4.

### `body_parse` et `body_get` — POST form-encoded

```heaven
import "stdlib/http_body.hvn" as HB

(HB.body_get (HB.body_parse "a=1") "a")             # => "1"
(HB.body_get (HB.body_parse "a=1&b=2") "b")         # => "2"
(HB.body_get (HB.body_parse "name=hello&age=42") "age") # => "42"
(HB.body_get (HB.body_parse "") "a")                # => ""
```

`tests/test_http_body.hvn` (9 tests) couvre le format `application/x-
www-form-urlencoded` : pas de URL-decode, pas de multipart, mais le
cas le plus courant (formulaire simple) fonctionne. Les valeurs sont
rendues **telles quelles** — `ip=8.8.8.8` donne `"8.8.8.8"`, pas une
IP décodée.

**Bilan de la couche 1** : les suites client, formulaire et helpers
compatibilité couvrent des fixtures de chaînes. Elles ne constituent
pas un parseur HTTP complet : les headers ne sont pas analysés
individuellement, le body parser ne vérifie pas Content-Length, le
chunked encoding et le multipart ne sont pas pris en charge.

## 3. Piège : parser ≠ servir

Un parser correct **ne garantit pas** un serveur correct. Voici la
frontière, en une phrase : un parser transforme une string en
structure ; un serveur transforme un socket en string, applique le
parser, puis transforme la réponse en string et l’écrit sur le socket.

Ce qui peut casser entre les deux :

- **Le socket ne rend pas une string complète.** `read` peut rendre
  100 octets, puis 0, puis 100 de plus. Un parser qui attend un
  `\r\n\r\n` doit gérer les lectures partielles — et la plupart des
  parsers du monde réel ne le font pas.
- **Le socket peut bloquer.** Un `read` sans timeout bloque le thread
  entier. `handle_rec` (ch. 16-17) ne change rien à ça — c’est un
  problème d’OS, pas de langage.
- **Le client peut se déconnecter.** Un `write` sur un socket fermé
  rend une erreur, pas une exception. Il faut la gérer.

C’est pour ça que les fonctions du §2 sont testées **sans** socket :
elles prennent une string complète en entrée. Le vrai serveur (chapitre
6 v1, `core/http.hvn`) fait le pont avec les syscalls, et c’est là que
les bugs apparaissent.

> **Capot pratique.** Quand un serveur Heaven renvoie une réponse
> malformée, 9 fois sur 10 le bug est dans le pont socket ↔ string,
> pas dans `http_parse_status` ni `http_parse_body`. Vérifiez d’abord
> que le socket a rendu *toute* la requête avant de parser.

## 4. Servir : le prototype natif `--http-serve`

Le point d'entrée actuel est le binaire principal :

```sh
zig build
./zig-out/bin/heaven --http-serve 8080
```

Le serveur Heaven est défini dans `core/http_server.hvn`. Il assemble
les helpers HTTP, le routage Hab et le service de fichiers statiques.
Les routes Hab documentées dans cette version comprennent `/hab`,
`/hab/ide`, `/hab/repl`, `/hab/dashboard` et `/hab/docs`.

Le code de routage et de réponse est écrit en Heaven, mais les opérations
de socket et de fichiers passent par des primitives hôtes protégées par
capabilities (`net_listen`, `net_accept`, `net_read`, `net_write`,
`net_close`, `fs_read_public`). Cela ne signifie ni que l'I/O système
est implémentée en Heaven, ni que le serveur constitue une preuve de
self-hosting du compilateur.

**Limites importantes :** le serveur traite les clients séquentiellement
et effectue une lecture par client. La spécification actuelle décrit une
lecture limitée à un bloc de 4096 octets ; le framing Content-Length,
les lectures incrémentales, les timeouts de requête et l'authentification
des sessions Studio ne sont pas terminés. Ce prototype ne doit pas être
exposé comme un serveur HTTP de production. Depuis le 2026-12-30, la CI
exécute aussi des smoke tests curl et Playwright sur les routes Hab, le
scratch editor natif, le viewport mobile, le 404, les réponses GET/POST
et les erreurs JavaScript. Ces tests valident le shell et ses réponses,
pas le framing HTTP complet ni les services workspace/build/proof.

L'ancien serveur de `core/http.hvn`, qui utilisait des syscalls bruts
et des chemins dérivés directement des URL, a été retiré. Ce module ne
conserve que des helpers et fixtures de compatibilité. La spécification
de retrait et les limites du serveur courant sont décrites dans
[`docs/spec/_http.md`](../../spec/_http.md).

## 5. La couche basse : TCP, UDP, bitstrings

Sous HTTP, il y a des octets. Heaven les expose via deux magics et une
syntaxe :

### TCP client

```heaven
net_connect cap ip port = @net_connect cap ip port
handle = net_connect cap "1.1.1.1" 80
# handle > 0  → succès (handle Engine opaque)
# handle == -1 → échec
```

`net_connect` rend un handle TCP opaque, jamais un file descriptor OS.
Le handle est propre à l'Engine, conserve la ressource IP:port et est
résolu par les opérations `accept/read/write/close` avant tout I/O.
L'implémentation native passe encore par la couche plateforme ; le
contrat Heaven n'expose pas le descripteur système.

### UDP

```heaven
net_socket_udp cap = @net_socket_udp cap
net_sendto cap fd ip port data = @net_sendto fd ip port data
```

UDP est **sans connexion**. Pas de handshake, pas de garantie d’ordre.
C’est le protocole de DNS (port 53), NTP, QUIC. Pour un langage qui
veut parler au monde, UDP est aussi important que TCP — et souvent
plus simple à implémenter (pas d’état de connexion).

### Bitstrings non alignés

Le vrai déblocage de la couche basse, c’est la capacité à parser des
en-têtes binaires **non alignés sur un octet**. Un en-tête DNS fait
12 octets avec des champs 4+4+8+16+16 :

```heaven
<<id:16, flags:16, qdcount:16, ancount:16, nscount:16, arcount:16>> = header
```

Un en-tête IPv4 est encore plus tordu — 4 bits de version, 4 bits
d’IHL, 8 bits de TOS, 16 bits de longueur totale :

```heaven
<<version:4, ihl:4, tos:8, total_len:16, ...rest:bits>> = ip_packet
```

Le parser génère des shifts et des masques pour chaque segment. C’est
ce qui permet de lire un paquet réseau en **pur Heaven**, sans appeler
de bibliothèque C. Le chapitre 5 (récursion) a déjà montré le principe
sur des cas simples ; ici, c’est la version industrielle.

> **Capot pratique.** Les bitstrings non alignés sont **testés** (voir
> `tests/test_bitstring*.hvn` — l’inventaire exact change trop vite
> pour être cité dans un livre ; regardez le repo). Ce qui **n’est
> pas testé** : un vrai paquet DNS reçu sur le réseau. La construction
> de la query est bloquée par l’absence d’escape `\x` dans les strings
> (voir `docs/spec/_string_escape_gap.md`) — workaround : `poke_byte`.
> Le chapitre suivant (25-hab) revient sur cette discipline.

## 6. Ce qui n'est pas prêt (et qu'il faut savoir)

Ce chapitre ne serait pas honnête sans une liste de ce qui **ne marche
pas encore**. Les limites HTTP du serveur courant sont précisées dans
`docs/spec/_http.md` ; les autres limites ci-dessous proviennent des
spécifications réseau et des tests associés :

| Chose | État | Impact |
|---|---|---|
| **DNS pur Heaven** | bloqué par absence d'escape `\x` | workaround `poke_byte`, pas utilisable en prod |
| **HTTPS** | sandbox bloque les tests live | `lookup_label_with http_fn` testé en *mocked* uniquement |
| **WebSocket** | absent du stdlib | rien à tester, rien à documenter |
| **HTTP chunked** | non géré par le parser | un serveur qui renvoie du chunked casse |
| **POST multipart** | absent | seuls les formulaires URL-encoded marchent |
| **TLS** | dépend d'OpenSSL via FFI C | pas « zéro dépendance Zig » sur ce point |

**Règle de lecture du livre** : tout ce qui est dans le tableau ci-dessus
est *cible*, pas *état*. Si un chapitre vous dit « Heaven sait faire X »
et que X est dans ce tableau, vérifiez le code — pas la doc.

> **Capot final.** La discipline D-SH4 (« zéro dépendance Zig ») est
> **une direction**, pas un acquis. Le serveur HTTP natif la respecte ;
> TLS ne la respecte pas (OpenSSL). La cohérence du projet tient à ce
> qu'on le dit clairement, pas à ce qu'on le cache.

## Exercices

### Ex. 1 — Parser un status (guidé)

Écrivez `extract_code` qui prend une ligne de statut HTTP complète et
rend le code numérique.

```heaven
extract_code "HTTP/1.1 200 OK" == 200
extract_code "HTTP/1.1 404 Not Found" == 404
```

**Indice** : `string_index_of` + `string_substring`, comme dans
`tests/test_http.hvn`. Vous pouvez aussi utiliser
`stdlib/net/http_client.hvn` — mais l'idée est de le refaire à la main
pour comprendre. Testez les trois cas du livre (`200`, `404`, `500`).

### Ex. 2 — Body POST (libre)

Implémentez `body_get` sans `stdlib/http_body.hvn`. Prenez une string
`"a=1&b=2"`, rendez la valeur pour une clé donnée.

```heaven
body_get "a=1&b=2" "a" == "1"
body_get "a=1&b=2" "z" == ""
body_get "name=hello&age=42" "age" == "42"
```

**Question** : que se passe-t-il si la clé apparaît deux fois ? Que
se passe-t-il si la valeur contient `&` ? (Vous verrez pourquoi la
vraie stdlib ne gère ni l'un ni l'autre — c'est le piège du chapitre.)

### Ex. 3 — Normaliser un chemin (libre)

Implémentez `normalize_path` : `/` → `/index.html`, `/foo/` →
`/foo/index.html`, `/foo.html` → `/foo.html`. Testez avec
`tests/test_http.hvn` (5 cas visibles). **Question** : que fait votre
implémentation pour `/foo//` (deux slashes) ? Pour `//` ?

### Ex. 4 — Explorer le serveur Hab natif (casse)

Construisez le binaire puis lancez le prototype avec
`./zig-out/bin/heaven --http-serve 8080`. Explorez `/hab`, `/hab/ide`
et `/hab/repl`. Le routage actuel est dans `core/http_server.hvn` ;
`stdlib/http_server.hvn` n'existe pas et ne doit pas être utilisé.

**Attendu** :
- `curl http://localhost:8080/` rend le contenu de `index.html`
- `curl http://localhost:8080/inexistant` rend `404 Not Found`

**Question** : que se passe-t-il si le fichier `index.html` est plus
gros que la string buffer que vous avez prévue pour `io_read` ?
(Indice : c'est exactement ce que le §3 appelle « le pont socket ↔
string ».)

---

## Ce qu'il faut retenir

1. **HTTP = trois couches** — parser (pur), construire (pur), servir
   (effet). Ne les confondez pas.
2. **Les helpers de parsing sont testés sur des chaînes** ; le pont avec
   le socket et le framing HTTP restent incomplets.
3. **Le routage serveur est écrit en Heaven**, mais l'I/O passe par des
   primitives hôtes à capabilities ; ce prototype n'est pas un serveur
   HTTP de production.
4. **Ce qui n'est pas prêt** est listé §6. C'est aussi important que
   ce qui l'est.
5. **La couche basse (TCP, UDP, bitstrings)** fonctionne, mais la
   construction de requêtes DNS est bloquée par l'absence d'escape
   `\x`. Workaround `poke_byte`, pas utilisable en prod.

Le chapitre suivant (25-hab) ferme la Partie III avec les acteurs OTP
et les modules distribués. Même règle : ce qui tourne, ce qui est
cible, et où est la frontière.
## 6. Propriété des messages et arrêt des files

Le réseau ne transporte pas seulement des octets : il transporte aussi
une responsabilité de mémoire. Sans contrat explicite, une file peut
fuir ses buffers, libérer deux fois un payload ou laisser un consommateur
lire une zone déjà détruite.

Le contrat retenu est simple :

- `push` copie le payload ; la file possède sa copie si la publication
  réussit ;
- `pop` transfère la propriété au consommateur ;
- une éviction libère l'élément retiré ;
- `discardAll` et `deinit` libèrent ce qui reste dans la file.

![Propriété et cycle de vie des messages](images/network-ownership.svg)

L'arrêt suit le même raisonnement : fermer les publications, arrêter et
joindre les threads, puis vider les files et libérer les ressources.
La synchronisation de la longueur et des mutations protège les accès
concurrents, mais ne remplace pas cet ordre de destruction.

### Pont WebRTC : signalisation présente, P2P non validé

Le callback de réception décode une enveloppe binaire : 16 octets
d'identifiant de pair, un octet de type, huit octets de timestamp
little-endian, puis le payload. Les types acceptés vont de 1 à 6.
Une enveloppe trop courte ou un type inconnu est rejeté. Le payload est
copié avant son insertion dans la file.

La signalisation TCP modulaire existe maintenant : framing, sessions,
registre des pairs et routage des messages peer-list, offer, answer,
candidats ICE et peer-left disposent de tests locaux. Le serveur écoute
sur loopback par défaut et borne le nombre de workers. Ce transport de
signalisation n'apporte toutefois ni TLS ni authentification cryptographique
des pairs à lui seul ; ne l'exposez pas comme un service public sécurisé.

Il faut distinguer cette signalisation du transport WebRTC lui-même.
Le backend C++ libdatachannel et l'ABI native `heaven_rtc_*` sont présents,
mais le runtime appelle encore l'API historique : `rtc_send` reste un
shim inerte et le bridge ne raccorde pas `NativeWebRTC` au cycle de vie
applicatif. Les callbacks modernes SDP/ICE/DataChannel ne sont donc pas
encore reliés à la signalisation TCP et à la file applicative. L'échange
réel entre deux processus Heaven n'est pas validé. La prochaine tranche
doit relier ces couches, puis tester offre/réponse, ICE, ouverture du
DataChannel, messages bidirectionnels, fermeture et reconnexion. Sans
`-Dwebrtc-native=true`, le build conserve le stub. Les chemins WASM/JS
qui décodent déjà l'enveloppe ne doivent pas la décoder une seconde fois.

La spécification détaillée du contrat mémoire et de ses limites est
dans [`docs/spec/_network_ownership.md`](../../spec/_network_ownership.md).
