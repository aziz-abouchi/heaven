<!-- SESSION 2026-10-30 (soir) : 9 tags selfhost poussés -->

> **Statut documentaire (2026-12-31) :** ce fichier est un carnet de progression et un plan historique, pas la source de vérité de l'état courant. Les tableaux « Existant », les décisions D-SH et les estimations datés d'octobre doivent être revalidés avant usage. La clarification récente en tête de fichier prévaut : le CLI minimal/QBE ne constitue pas le compilateur complet, et aucune indépendance Zig ni bootstrap Stage 0→1→2 n'est démontré. Pour les critères normatifs, voir [_zig_independence_roadmap.md](./_zig_independence_roadmap.md) et [_claims_vs_reality.md](./_claims_vs_reality.md).

> **Clarification au 2026-12-31 :** ce plan conserve des jalons et résultats
> historiques. Le binaire CLI minimal produit via QBE n'est pas le compilateur
> Heaven. Le compilateur principal, le build et les tests dépendent toujours
> de Zig 0.15.2 ; la CI installe Zig. Aucun bootstrap Stage 0 → Stage 1 →
> Stage 2 reproductible ni CI sans Zig n'est validé. Voir
> [la roadmap d'indépendance Zig](./_zig_independence_roadmap.md) et
> [le registre affirmations/réalité](./_claims_vs_reality.md) pour l'état courant.

> **Mise à jour 2026-10-30 (soir).** Le selfhost natif **fonctionne**
> : `bin/heaven.hvn` → ELF x86_64 (QBE), affiche du texte via glibc
> puts, lit `@argv` (ABI SysV), dispatch CLI via `@strcmp`. 9 tags
> poussés (`qbe-main-fix` → `selfhost-dispatch-v0`). Voir
> `docs/book/src/39-selfhosting.md` et l'annexe G (G.25 → G.34).
> Prochains chantiers : G.33 (argv fn user), G.34 (strcmp fn user),
> multi-clauses merge, mir_wat (WASM selfhost), heaven_eval.hvn.

---

# Self-hosting Heaven : roadmap

**Date** : 2026-10-15
**Statut** : audit A0 termine. Plan d'action trace.

## Objectif

Auto-heberger Heaven : que Heaven serve Heaven (site, API,
REPL web, base vectorielle, IA) sur un VPS public.

## Etat actuel (audit A0)

### Existant

| Composant | Fichier | Etat |
|---|---|---|
| Serveur HTTP statique | core/http.hvn (90 l.) | ✅ |
| Serveur HTTP complet | core/http_server.hvn (45 l.) | ✅ |
| Primitives reseau | stdlib/net.hvn, magics @net_* | ✅ |
| Syscalls bas niveau | core/io_stream.hvn | ✅ |
| FFI C (TCC) | build.zig + vendor/tcc | ✅ |
| Matrices | src/core/matrix.zig (665 l.) | ✅ |
| Bitstrings P1/P2 (alignes) | RFC-0002 | ✅ |

### Manquant

| Composant | Impact |
|---|---|
| TCP client (@net_connect) | Bloque tous les clients |
| DNS resolve | Bloque tout ce qui sort du localhost |
| TLS (OpenSSL FFI) | Bloque tout deploiement public |
| Bitstrings P3 (non aligne) | Bloque Diameter, AMQP, Cassandra |
| Persistance (Bitcask-like) | Bloque etat serveur |
| Multi-shot continuations (A-3b) | Bloque serveur concurrent |

## Decisions architecturales

### D-SH1 — TLS : OpenSSL via FFI

**Options** :
- A) OpenSSL FFI (libssl.so) — mature, standard, FFI simple
- B) TLS en Heaven pur — 6-12 mois
- C) Pas de TLS V0 — non-deployable en prod

**Decision** : A. Le build inclut deja TCC ; ajouter libssl est
meme ordre de complexite. Ecrire TLS est hors scope.

### D-SH2 — Persistance : Bitcask-like en Heaven

**Options** :
- A) Bitcask (append-only log + index RAM) — ~500 lignes
- B) SQLite via FFI — puissant mais moins Heaven-natif
- C) Cassandra auto-heberge — operationnellement lourd

**Decision** : A pour V0. Cassandra en V1+ si besoin.

### D-SH3 — IA embarquee : ONNX FFI + vector DB native

**Options** :
- A) ONNX Runtime FFI — mature, tous les modeles
- B) llama.cpp FFI — LLM specifiquement
- C) Heaven pur (MLP < 10M params)
- D) safetensors + ops Heaven

**Decision** : A (ONNX FFI) pour l'inference generale.
Base vectorielle (HNSW) en Heaven pur — utile meme sans IA.

## Plan en 9 etapes

### Bloc Reseau (fondations)

| Etape | Livrable | Effort | Bloque par |
|---|---|---|---|
| **N1** | TCP client (@net_connect) | 1 session | rien |
| **N2** | DNS resolve | 1 session | N1 |
| **N3** | Sockets non-bloquants | 1 session | N1 |
| **N4** | Bitstrings P3 (non aligne) | 1-2 sessions | rien |

### Bloc TLS + HTTP

| Etape | Livrable | Effort | Bloque par |
|---|---|---|---|
| **T1** | OpenSSL FFI (TLS_connect/read/write) | 2-3 sessions | N1, N2 |
| **T2** | HTTP client (GET/POST) | 1 session | T1 |
| **T3** | HTTP server v2 (routing, POST, WebSocket) | 2 sessions | N3 |

### Bloc Concurrence

| Etape | Livrable | Effort | Bloque par |
|---|---|---|---|
| **C1** | A-3b (multi-shot continuations) | 2-3 sessions | rien |
| **C2** | Scheduler preemptif complet | 1 session | C1 |

### Bloc Donnees

| Etape | Livrable | Effort | Bloque par |
|---|---|---|---|
| **P1** | Bitcask-like en Heaven | 1-2 sessions | N4 |
| **P2** | Vector DB (HNSW) | 2-3 sessions | P1 |
| **P3** | ONNX FFI + inférence | 2-3 sessions | T1 |

### Bloc Protocoles

| Etape | Livrable | Effort | Bloque par |
|---|---|---|---|
| **M1** | Memcached client | 1 session | N1, N4 |
| **M2** | Diameter (base + AVP) | 2-3 sessions | N1, N4, T1 |
| **M3** | AMQP 0-9-1 (RabbitMQ) | 2-3 sessions | N1, N4, T1 |
| **M4** | Cassandra native protocol | 3-4 sessions | N1, N4, T1 |

### Bloc Bootstrap

| Etape | Livrable | Effort | Bloque par |
|---|---|---|---|
| **B1** | heaven_eval.hvn complet | 3-5 sessions | tout |

## Ordre recommande

1. **N1** (TCP client) — 1 session, debloque tout
2. **N2** (DNS) — 1 session
3. **T1** (TLS FFI) — 2-3 sessions
4. **T2** (HTTP client) — 1 session
5. **M1** (Memcached, plus simple) — 1 session
6. **N4** (bitstrings P3) — 1-2 sessions
7. **P1** (Bitcask) — 1-2 sessions
8. **M2-M4** (Diameter, AMQP, Cassandra) — 8-10 sessions
9. **P2-P3** (Vector DB + IA) — 4-6 sessions
10. **B1** (bootstrap) — 3-5 sessions

**Total estime** : 25-35 sessions.

## Non-objectifs V0

- TLS en Heaven pur (OpenSSL suffit)
- Cassandra auto-heberge (Bitcask d'abord)
- IA en Heaven pur (ONNX d'abord)
- Support Windows/macOS serveur (Linux seulement V0)

## Annexes : exemples en infixe

### N1 -- TCP client

    -- stdlib/net.hvn (infixe)
    net_connect host port =
      @net_connect (string_ptr host) port

    -- usage
    fd = net_connect "example.com" 80
    req = "GET / HTTP/1.0\r\nHost: example.com\r\n\r\n"
    io_write fd (string_ptr req) (string_length req)
    resp = io_read fd buf 65536

### T2 -- HTTP client

    -- stdlib/http_client.hvn (infixe)
    http_get url =
      let host, path = parse_url url in
      let fd = tls_connect host 443 in
      let req = build_request "GET" path host in
      let _ = tls_write fd req in
      let resp = tls_read fd 65536 in
      parse_response resp

### M1 -- Memcached client

    -- stdlib/memcached.hvn (infixe)
    mc_get conn key =
      let _ = send conn ("get " + key + "\r\n") in
      recv_value conn

    mc_set conn key value =
      let _ = send conn ("set " + key + " 0 0 " + (length value) + "\r\n") in
      let _ = send conn (value + "\r\n") in
      recv_status conn

## Style

Tout le code de ce roadmap (et des futures implementations) est en
**notation infixe** quand l'operateur est binaire. Voir
`_style_infix.md`.

## D-SH4 — Pas de Zig std pour la metacircularite (2026-10-15)

**Regle** : `raw_syscall*` au lieu de `std.posix.*` pour tout code
portable en Heaven. Zig std reserve au host (alloc, debug, FFI C).

**Impact** :
- N1 : refactor `std.posix.socket/connect/read/write` -> `raw_syscall6`
- N2 : DNS pur Heaven (UDP + parse), pas `std.net.getAddressList`
- N4 (bitstrings P3) : prerequis pour N2
- T1 (TLS) : OpenSSL FFI accepte (C, pas Zig std)

Voir `DECISIONS.md` (D-SH4).

### N4bis -- clarification (2026-10-15)

**Fausse dette** : les 4 copies du desugar bitstring ne sont PAS
4 fois la meme chose.

| Fichier | Rôle |
|---|---|
| heaven_expr.zig:621 | **Destructuration** (P1/P3) |
| commands/defs.zig:159 | **Destructuration** (P1/P3) |
| parse.zig:51 | **Construction** (P2) |
| expr_parser.zig:46 | **Construction** (P2) |

Seule la **destructuration** a besoin de `/little` et
`rest:bits`. Les 2 copies de construction sont OK telles quelles.

**Feature différée** : construction avec `/little`
(`<<0x12:16/little>>` → `0x3412`). Non-spécifiée, non testée,
non-bloquante. À traiter si un protocole l'exige.

**Dette restante** : les 2 copies de destructuration sont
identiques (heaven_expr + commands/defs). À centraliser en
helper partagé. Effort : 30 min. Priorité : basse.

### N2 -- DNS partiel (2026-10-16)

**Livre** :
- stdlib/dns.hvn : dns_build_header (12 bytes), dns_qname_a_com
  (7 bytes), dns_qtype_class (4 bytes), dns_build_query (23
  bytes), dns_resolve_a_com.
- Magic @net_set_timeout (SO_RCVTIMEO).
- Tests : query 23 bytes OK, DNS response timeout.

**Bloque par l'environnement** : sandbox Guix bloque UDP entrant.
Verification : Python sendto OK, recvfrom TIMEOUT sur 8.8.8.8:53
et 1.1.1.1:53. Notre code est correct (meme comportement que
Python).

**Tests futurs** : sur un VPS sans sandbox, dns_resolve_a_com
devrait recevoir la reponse. Parser la reponse est l'etape V1.

**V1** :
1. Generaliser a un nom variable (dns_encode_name).
2. Parser la reponse avec bitstrings P3 (extraire l'IP A).
3. Tests sur VPS.

**Pourquoi c'est OK** : le code est correct, la sandbox seule
bloque. N2 debloque quand on teste sur VPS.

## Notes Session 48 (2026-11-10)

### A1 — QBE/TCC CI (fermé `a2a929a`+)

- `HEAVEN_STRICT_QBE=1` active l'échec dur si QBE absent.
- `ci-preflight.sh` vérifie QBE avant build.
- Test clone frais confirmé : `build.sh` construit QBE (~5 min).

### A2 — matrice réelle des 4 `.skip` (Session 48, corrigé — **OBSOLÈTE 2026-12-01**)

**Correction historique** (Session 48, 2026-11-10) : la note précédente
(warn `0xDEADBEEF` masqué) était erronée. `test_mir_qbe.zig:171`
(`.name = 0xDEADBEEF`) est un **test intentionnel** (`"qbe — rejet :
call_user hors fn_defs"`). Le warning est exigé par le test. À durcir
sous `HEAVEN_STRICT_QBE=1` en B3, **pas en A2**.

**Matrice Session 48 (PÉRIMÉE)** :

| Cas | Interp | QBE | Verdict |
|---|---|---|---|
| `(pair 1 2)` | retourne `(pair 1 2)` | `855229088` (offset) | Cassé des deux côtés |
| `(string_concat "hello" "world")` | `"helloworld"` ✓ | `error.UnsupportedOp` | Interp OK, QBE unsupported |
| `(let f (lambda x (+ x 1)) (f 41))` | `(f := (lambda ...))` (bind non évalué) | `error.UnsupportedOp` | Interp cassé (let-chain) + QBE unsupported |
| `data Color = Red \| Green ; Green` | `Green` ✓ | `1` (+ warn sym=336 cosmétique) | ✓ enum OK des deux côtés |

**Estimation Session 48 (PÉRIMÉE)** :

| Sous-bloc | Effort réel |
|---|---|
| A2a Closures | **2-3 sessions** — interp `let-chain` cassé + QBE unsupported |
| A2b Ctors (pair + enum) | **1-2 sessions** — pair cassé des deux côtés |
| A2c String QBE | **0,5-1 session** — `string_concat` à implémenter |
| **Total A2** | **3-6 sessions** |

---

## Session 2026-12-01 — A2 mesuré : A2b et A2c terminés

**Faits mesurés** (voir `_claims_vs_reality.md`) :

- **A2b (constructeurs)** : **TERMINÉ** — tous les tests ADT (pair, enum,
  data) passent en interp, QBE ET WASM.
- **A2c (string)** : **TERMINÉ** — tous les tests string passent en interp
  ET QBE.
- **A2a (closures)** : **PARTIELLEMENT FAIT** — lambdas inline en infix
  canonique fonctionnels (mesuré 2026-12-01), reste à définir le périmètre
  exact (closures multi-niveaux, fonctions nommées).

**Reste A2** :

| Sous-bloc | Statut | Prochaine étape |
|---|---|---|
| A2a Closures | **PARTIEL** — lambdas inline OK | Définir périmètre (multi-niveaux, fonctions nommées) |
| A2b Ctors | **TERMINÉ** | — |
| A2c String | **TERMINÉ** | — |

**Estimation révisée** : A2a restant = 1-2 sessions (closures multi-niveaux,
fonctions nommées), pas 2-3 sessions.

## B1b — correction du diagnostic (2026-11-10, session 48 bis)

**Statut** : B1a fermé (`2d2c505`). B1b **cadré, non commencé**.

### Ce que B1a a livré

Wrapper `parse` : lex + parse_one + EOF check. Fonctionne sur les
S-expr purs. `(P.parse "(+ 1 2)")` → `(POk AST TNil)`.

### Erreur du plan B1b.1 (`parse_file` seul)

**Formulation erronée** dans la version initiale du plan :
« B1b.1 = parse_file, 30 min, fait passer 01/02/06 ».

Faux. Les 3 fichiers (01-arith, 02-fib, 06-mutual) ne sont **pas**
des suites d'expressions préfixes. Ils utilisent la syntaxe de
surface `fn sum_squares(n, acc) = ...` — arguments parenthésés
séparés par virgules, keyword `fn`, `=`. Un `parse_file` en boucle
naïve produirait `POk` avec un AST absurde (`fn`, `sum_squares`,
`(n, acc)`, `=` traités comme des expressions séparées), **sans
erreur**. Faux positif, pas jalon.

### Critère de sortie B1b (corrigé)

**Ne pas accepter `POk` comme preuve.** Le critère doit être
**égalité d'AST avec le parseur de référence Zig**.

Prérequis : un format de dump S-expr canonique stable. `heaven
parse` affiche un AST, mais il n'expose pas (à ce jour) de
sérialisation S-expr comparable. **Chantier préalable** : ajouter
`heaven parse --dump-sexpr` ou équivalent, côté Zig, pour servir
de référence.

### Ce que B1b représente réellement

Le parseur actuel (`lib/heaven_parse.hvn`) est un **parseur S-expr**,
pas un parseur de la syntaxe Heaven. `lib/heaven_parse.hvn` lui-même
contient 6 `data` et des multi-clauses — il **ne peut pas se parser
lui-même**. C'est un jalon révélateur : « le parseur Heaven analyse
son propre code » est la vraie cible.

Sous-ensembles manquants :

| Feature | Fichiers `lib/` concernés | Effort |
|---|---|---|
| `parse_file` (boucle multi-expr) | 0 (aucun lib n'est S-expr pur) | 30 min |
| `data X = A \| B` | 14/32 | 0,5-1 session |
| `import "path" as M` | 13/32 | 0,5 session |
| Multi-clauses (`f x = 1` / `f y = 2`) | 29/32 | 1 session |
| `fn name(a, b) = body` (surface) | 3 tests diff (01/02/06) | 1 session |
| **Total B1b réaliste** | | **3-5 sessions** |

**Correction d'estimation** : le plan `ROADMAP.md` disait
« B1 = 1-2 sessions ». C'est **bas**. `_selfhosting_roadmap.md`
disait « 3-5 sessions » — **correct**.

### Deux voies stratégiques à trancher

**Voie P (parseur de surface d'abord)** — plan actuel Phase B :
B1 (parseur complet) → B2 (eval) → B3 (MIR/QBE Heaven) → B4 (fixpoint).

- Avantage : fidèle à la feuille de route initiale.
- Coût : 3-5 sessions **avant** d'écrire la moindre ligne de
  génération de code en Heaven. Aucune preuve de capacité avant
  B3.

**Voie C (fin de chaîne d'abord)** — alternative :
1. Le parseur **Zig** continue de produire Core (6 primitives).
2. Écrire en Heaven le **MIR + émission QBE**, lisant le Core
   depuis un dump S-expr stable (à produire côté Zig).
3. Écrire ensuite l'**évaluateur** Heaven sur le même Core.
4. Écrire le **parseur de surface** en dernier.

- Avantage : la **preuve de capacité** (génération de code
  identique) est obtenue plus tôt. Un compilateur Heaven qui
  génère du QBE byte-identique au compilateur Zig est un
  jalon démontrable **avant** d'avoir un parseur de surface
  complet.
- Coût : ordre non-standard, mais `_selfhosting_roadmap.md`
  documentait déjà cette possibilité.

**La voie C exige le dump S-expr canonique** (même prérequis que
le critère de sortie B1b). **Ce dump est à construire en priorité**
avant B1b ou C — ~1h côté Zig.

### Décision

À trancher au démarrage de la session 49 :

- **P** : B1b complet (3-5 sessions). Suit le plan `181be95`.
- **C** : dump S-expr + B3 (MIR/QBE Heaven) d'abord. Preuve de
  capacité plus tôt, parseur de surface en dernier.

Le dump S-expr canonique est **commun aux deux voies**. À faire
en premier, quelle que soit la décision.

### Correction de cohérence `ROADMAP.md`

`181be95` a réordonné les priorités en mettant Phase A+B en tête,
mais `_selfhosting_roadmap.md` garde B1 à « 3-5 sessions » et
classe le bloc Bootstrap en dernier (#10/10). Les deux documents
doivent être alignés à la session 49 :

- `ROADMAP.md` doit refléter B1b = 3-5 sessions (pas 1-2).
- Le bloc « Bootstrap » (B4 fixpoint) doit être positionné
  cohéremment (fin de Phase B, pas #10).


---

## Notes Session 49 (2026-11-11) — B0 contrat, B3 preuves, vision

### B0 — contrat, pas commande

B0 n'est pas une commande de debug. C'est le contrat expérimental
entre les deux implémentations (Zig de référence et Heaven).

Trois exigences :

1. **Déterminisme** — même programme, même représentation,
   indépendamment des IDs de hash-consing.
2. **Complétude sémantique** — ne pas supprimer silencieusement
   les informations dont B1 et B3 auront besoin : liaisons,
   types, ordre d'application, fermetures lexicales, constructeurs,
   infos de codegen.
3. **Comparabilité** — pouvoir comparer deux représentations
   structurellement, sans dépendre de détails accidentels de
   sérialisation.

Séparation :

| Notion | Rôle |
|---|---|
| S-expr canonique | protocole stable, minimal, entre les 2 impl |
| Dump diagnostic | outil de debug, enrichi (spans, IDs), non normatif |

Découpage :

- **B0.1** — S-expr canonique : `heaven parse --dump-sexpr`.
  Déterministe, comparable. ~45 min.
- **B0.2** — Audit de complétude sémantique : checklist
  (bindings, types, ordre, closures, constructors, codegen).
  ~30 min. **Bloquant pour B3.**
- **B0.3** — Dump diagnostic (spans, IDs) : outil de debug,
  non normatif. ~30 min.

Critère de fermeture B0 : B0.1 + B0.2 + B0.3 verts sur les 7
`tests/diff/*.hvn`, 3 `lib/` (scheduler, mcp/tools,
heaven_parse), et `lib/heaven_parse.hvn` lui-même.

**B0 est la première tâche de Session 49.** Aucun B1b.2 en
parallèle, aucun B3 avant B0.2 vert.

### B3 — trois preuves, pas une

B3 n'est pas un seul jalon. Trois preuves progressives :

| Preuve | Résultat attendu | Ce que ça ne valide pas |
|---|---|---|
| B3.1 | Heaven lit et reconstruit correctement le Core Zig | rien de plus |
| B3.2 | Heaven produit un MIR équivalent (structurellement) | la génération de code |
| B3.3 | Heaven produit un QBE équivalent au backend Zig | self-hosting complet |

**B3.3 ne signifie pas self-hosting complet.** Le frontend reste
Zig. C'est la preuve de capacité de compilation, pas l'autonomie.

Critère d'équivalence : équivalence fonctionnelle sur la suite
différentielle, **pas byte-for-byte** au premier run. Tant que
les noms temporaires, l'ordre des blocs et les conventions de
génération ne sont pas stabilisés, exiger byte-for-byte bloque
inutilement. Byte-for-byte devient un critère de B4 (fixpoint),
pas de B3.3.

### Vision — capacités de preuve pour le compilateur

À terme, Heaven pourrait utiliser ses capacités de preuve
(QTT, EGraph, transformations avec préservation sémantique) pour
vérifier certaines optimisations du compilateur.

**C'est une direction architecturale, pas une dépendance.**
Ne pas l'introduire comme critère de sortie de B3. Ne pas la
transformer en nouvelle tâche de la roadmap avant B4.

### Ordre Session 49 (corrigé 2026-11-12)

**Correction** (après diagnostic Session 49) : `heaven parse`
n'affiche **pas** un AST — il n'affiche que les erreurs
tree-sitter. L'erreur précédente (Session 49 initial) est
révisée. Voir section « B0.1 — nature réelle » ci-dessous.

### B0.1 — nature réelle (mesuré 2026-11-12)

**Le Core d'un fichier n'est pas un arbre.** C'est une suite
d'instructions typées, produite par `test_runner.splitStatements`,
où chaque instruction est aiguillée par `Heaven.eval` sur un
**préfixe de chaîne** (`type`, `import`, `fn `, `data`, `let`,
`test "`, `theorem`, `class`, `instance`, ...).

Conséquences :

- Les instructions « expression » passent par
  `Heaven.parseExpression(input) → Id` (`heaven_expr.zig:2842`).
  C'est la **seule** voie qui produit un `Id` directement
  formatable.
- Les **déclarations** (équations, `fn`, `data`, `import`)
  **modifient l'état du moteur** et renvoient un message
  (« clause enregistrée »). Elles ne produisent pas un `Id`
  racine au sens strict.
- Il n'existe **aucun équivalent de `Bridge.roots`** côté
  parseur natif.
- `splitStatements` (`test_runner.zig:37`) est un découpage
  textuel naïf (indentation + accolades), pas un parseur.

**B0.1 n'est donc pas un « formatter racines → S-expr ».** C'est
un **dispatcher statements → forme typée** :

1. `splitStatements` → liste de statements.
2. Pour chaque statement, dispatch par préfixe :
   - expression pure → `parseExpression` → formatage du Store
   - `test "..." : expr` → formatage de `expr`
   - `fn name(args) = body` → formatage de `(fn name (args)
     body)` au moment où le moteur enregistre la clause
   - `data X = A | B` → formatage de `(data X A B)`
   - `import "path" as M` → formatage de `(import "path" M)`
   - **genre non géré** → erreur explicite `unsupported
     statement kind`, **jamais d'omission silencieuse**
     (exigence 2 du contrat B0)
3. Les formes `fn ` (branche `heaven_expr.zig:~1242`) et le
   point d'enregistrement des clauses (`heaven_expr.zig:~2629`)
   sont à lire avant d'écrire le formateur — c'est la prochaine
   étape de diagnostic.

**Estimation B0.1 révisée** : **1 à 2 sessions** (pas 0,5-1).
Trois sous-blocs :
- B0.1a — dispatcher + formatage expressions pures (0,5 session)
- B0.1b — `fn ` + clauses + `data` (0,5 session)
- B0.1c — `import` + `test "` + erreur explicite (0,5 session)

**Tests** : 7 `tests/diff/*.hvn` + 3 `lib/` (scheduler, mcp/tools,
heaven_parse). Comparaison contre le formateur lui-même en
round-trip (stabilité sur 3 runs) — **pas** contre tree-sitter
(divergent, cf. `_check_validator_bug.md`).

### Ordre Session 49 (révisé)

1. **49.1** — Arbitrage P/C documenté (C retenue, critères
   B3.1-B3.3, note vision). 15 min. ✓
2. **49.2** — Diagnostic `fn ` branch + clause registration. 15 min.
3. **49.3** — B0.1a (dispatcher + expressions pures). 0,5 session.
4. **49.4** — B0.1b (`fn ` + clauses + `data`). 0,5 session.
5. **49.5** — B0.1c (`import` + `test "` + erreur). 0,5 session.
6. **Stop** — Pas de B1b.2, pas de B3 tant que B0.1 + B0.2 ne
   sont pas verts.

### B0.1 — post-state viable (mesuré 2026-11-12 soir)

Le diagnostic `registerClause` (`heaven_expr.zig:667`) confirme
le post-state comme seule voie fiable.

**`fn` et `f x = body` convergent vers `registerClause`.**
`evalFnDef` (`commands/defs.zig:298`) transforme `fn name(a, b) = body`
en `name a b`, wrap en `(name a b)`, puis route vers le même
`registerClause` que `evalEquation`.

**Structure post-state :**
- `self.engine.fns : StringHashMapUnmanaged(FunctionDef)`
- `FunctionDef = { clauses: [32]FunctionClause, num_clauses: u8 }`
- `registerClause(name, patterns: []const Id, body: Id)` — les `Id`
  sont déjà canoniques.

**B0.1 = walker `fns` (pas dispatcher par branche) :**
1. `splitStatements` → liste ordonnée.
2. Pour chaque statement : `Heaven.eval(stmt)` (enregistre clause,
   data, ou évalue expression).
3. Diff `fns.count()` avant/après → si delta, formatter les
   nouvelles clauses.
4. Pareil pour `data` (map à localiser, cf. `evalDataDecl`).
5. Formatter l'`Id` retourné pour les expressions pures
   (`test "…"`, S-expr).
6. Sortie : `(stmt N …)` dans l'ordre.

**Deux manques à lever avant écriture (Session 50, 15 min) :**
1. `FunctionClause` — champs exacts (`patterns`, `body`, `guard` ?)
2. `evalDataDecl` — où les `data` sont stockés (map ? array ?)

Sans ces 2 lectures, écrire B0.1a risquerait l'erreur `POk e`
partiel de `2d8c505`. Ordre : diagnostic → formatteur → test.

**Effort B0.1 confirmé 1-2 sessions.**

### B0.1 — toStringInfix n'est PAS canonique (mesuré 2026-11-12)

**Correction** : `toStringInfix` (`expr.zig:553`) est déterministe
et sans IDs/spans, mais produit un format **mixte** :

- `(let f (lambda …) (f 41))` → `(f := (lambda x (+ x 1)))` — `:=` infixe
- `(\x. x)` → `(lambda x x)` — S-expr
- `(cons 1 (cons 2 nil))` → S-expr
- `(+ 1 2)` → `3` (évalué, atom)

**Pas réutilisable pour B0.1.** B3 doit parser le dump ;
`:=` n'est pas un opérateur du parseur natif (il a un traitement
spécial dans `evalFnDef`, pas dans `parseExpression`).

**Conséquence** : B0.1 requiert un `formatIdSexpr` dédié.

| Sous-bloc | Contenu | Effort |
|---|---|---|
| B0.1a.0 | `formatIdSexpr` (6 Tags : lit, sym, apply, bind, lambda, conditional) | 45 min |
| B0.1a.1 | Dispatcher statements + CLI `--dump-sexpr` | 45 min |
| B0.1a.2 | Tests 4 tests/diff + diff vs toStringInfix | 30 min |
| **B0.1a total** | | **1,5-2h** |

B0.1b (`fn`, `data`, `import`) : +0,5-1 session.
B0.1c (`test "`, erreur explicite) : +0,5 session.
**Total B0.1** : 2-3 sessions.

**5ᵉ révision d'estimation en 2 sessions (48 et 49).** La règle empirique :
tout sous-bloc qui doit *découvrir* une structure implicite est
sous-estimé d'un facteur 2. B0.1 en fait partie.

Correction (2026-11-13) - B0.1a.0 deja livre sous le nom sexpr_dump
La section B0.1 ci-dessus (L600-624) a ete ecrite avant la creation de
`src/core/sexpr_dump.zig` et n'a jamais ete mise a jour. Verification
factuelle (2026-11-13) :

  B0.1a.0 | formatIdSexpr (6 Tags) | 45 min   ->  DEJA LIVRE

Preuves :
  - src/core/sexpr_dump.zig (314 lignes) implemente pub fn formatId()
  - Couvre les 6 tags spec : lit, sym, apply, bind, lambda, conditional
    (conditional est couvert via apply(sym("if"), [c,t,e]), documente L19)
  - Bonus : relation et letrec
  - UnsupportedTag retourne sur les tags non geres (pas d'omission
    silencieuse, exigence 2 du contrat B0 respectee)
  - Tests inline dans sexpr_dump.zig (10 tests, L179-314)
  - Roundtrip test dans sexpr_roundtrip_test.zig (1 test, formatId ->
    parseSExpr -> formatId idempotent)
  - Inscrits dans build.zig :
      test_sexpr_dump       L1386-1387, dependOn L1907
      test_sexpr_roundtrip  L1895-1896, dependOn L1918
  - Tourne dans `zig build test` (435/436 sur HEAD 2ca75f7)

Conclusion : la prochaine etape selfhost n'est PAS B0.1a.0 (deja fait),
c'est B0.1a.1 : dispatcher statements + CLI --dump-sexpr.

Cette correction n'invalide pas les estimations L616-624 (1,5-2h pour
B0.1a total) - elle constate qu'un sous-bloc sur trois est deja livre.
Charge reelle restante pour B0.1a : B0.1a.1 + B0.1a.2, soit 45+30 min
nominal, potentiellement moins car formatId est reutilisable pour les
tests.



---

## État B0 — 2026-12-24 (snapshot courant)

La commande `heaven dump-sexpr <file>` est rétablie dans `src/commands/dump_sexpr.zig` sur la branche de restauration.

Périmètre du patch :
- lecture de statements avec le splitter existant ;
- parsing des expressions de surface et des S-expressions explicites ;
- formatage exclusivement par `sexpr_dump.formatId` ;
- préparation intégrale de la sortie avant écriture sur stdout ;
- rejet explicite des déclarations et des nœuds Core non pris en charge, avec fichier et numéro de statement ;
- `--diag` refusé explicitement jusqu'à ce qu'un format diagnostic séparé soit implémenté.

Le script `tests/dump_sexpr_cli.sh` couvre littéral, application, lambda, bind, wildcard, échappement de chaîne, syntaxe invalide, déclaration non supportée, absence de sortie partielle et refus de `--diag`. La CI doit encore confirmer ce lot.

**Ce snapshot ne ferme pas B0 à lui seul.** B0.2 (complétude sémantique) et B0.3 (diagnostic) restent distincts. Le dump actuel est un contrat d'interchange pour le sous-ensemble d'expressions Core représentables, pas un sérialiseur complet de modules Heaven.


---

## Décision de priorité — 2026-12-25, état révisé au 2026-12-30

La décision du 25 décembre suspendait l'extension M0 parce que les signatures du Store n'étaient pas consommées par le chemin historique de précompilation. **Ce constat est désormais historique et ne décrit plus exactement HEAD** : le raccordement M0 partiel a depuis été implémenté dans `src/core/mir/compile.zig`.

Sur HEAD observé le 30 décembre :
- `declaredSignatureBinding` relie une déclaration à une signature du Store par index stable, en contrôlant arité et noms (ou correspondance positionnelle après désucrage) ;
- les chemins `precompileUserFns`, `compileReachableUserFn` et les lambdas nommées appellent `attachTypedSignatureParameters` ;
- cette projection attache les métadonnées logiques/QTT disponibles aux registres paramètres correspondants.

**Limite importante : ce raccordement ne constitue pas une MIR typée complète.** Les registres de résultat, phi, appels, valeurs intermédiaires et transformations ne sont pas encore couverts de bout en bout ; les équations simples ne disposent pas toutes de signatures source ; les fonctions synthétiques doivent conserver une provenance explicite. Le validateur SSA V1 ne valide pas les types ni QTT.

La priorité reste la voie C de B3 : faire compiler par Heaven le Core produit par le frontend Zig, puis comparer MIR et QBE avec les références Zig. Le dump S-expression actuel reste incomplet pour les déclarations : B0.2 (contrat de complétude), B0.1b (déclarations sérialisables), reconstruction Heaven, MIR puis QBE sont les étapes ordonnées.

La suite M0 doit donc être **pilotée par un consommateur concret du selfhost**, pas par l'ajout isolé de métadonnées. Référence détaillée : `docs/spec/_mir_typed_m0_audit.md`, section « Premier raccordement M0 ».

### Verrou immédiat : protocole d'interchange incomplet

L'implémentation actuelle de heaven dump-sexpr (src/commands/dump_sexpr.zig) formate des expressions Core représentables, mais rejette explicitement les déclarations (fn, data, import, test, etc.). Le formateur (src/core/sexpr_dump.zig) rejette aussi les tags Core qu'il ne sait pas représenter. Ce n'est donc pas encore le protocole de module nécessaire à B3.1.

Ordre obligatoire :

1. **B0.2 — audit de complétude** : inventorier les informations réellement requises pour reconstruire les déclarations, clauses et constructeurs : ordre des clauses, arités, motifs, gardes, corps, types disponibles, liaisons/imports et informations nécessaires à l'ABI/codegen.
2. **B0.1b — dump des déclarations** : étendre le protocole uniquement aux formes dont la représentation est définie et testée. Toute forme non représentable reste rejetée explicitement.
3. **B3.1 — reconstruction Heaven** : lire le dump et reconstruire une représentation Core/Engine équivalente à celle du frontend Zig.
4. **B3.2 — MIR** : produire un MIR sémantiquement équivalent, puis comparer les exécutions.
5. **B3.3 — QBE** : produire un QBE fonctionnellement équivalent au backend Zig.

Critère de progression : chaque étape doit ajouter un fichier ou un programme réel que le compilateur Heaven peut reconstruire/compiler, avec un test différentiel contre la référence Zig. Une amélioration isolée du modèle de types ou du MIR sans consommateur sur ce chemin n'est pas prioritaire.

Le typage MIR (dont les signatures logiques) sera repris lorsqu'un cas concret du chemin B3 exige de distinguer des valeurs — par exemple la comparaison générique de chaînes du défaut T16 — et que le type nécessaire peut être transporté depuis le frontend jusqu'au MIR utilisé par les backends. Le stockage de métadonnées non consommées ne constitue pas un jalon selfhost.


---

## État de convergence — 2026-12-25

Cette section prévaut sur les estimations historiques précédentes lorsqu'elles divergent.

### Bootstrap : ordre opérationnel

1. **B0 expression dump** : sous-ensemble d'expressions validé ; B0.3 diagnostic reste différé.
2. **B0.1b module interchange** : prochaine tranche. Le format doit représenter le post-state des fonctions/clauses et le registre des types/constructeurs. Voir `_b0_validation.md`, audit du 2026-12-25.
3. **B3.1 reconstruction** : un lecteur Heaven reconstruit ces deux vues à partir du format versionné, avec validation des invariants et rejet explicite.
4. **B3.2 MIR** : compiler le même corpus depuis la représentation reconstruite et comparer le MIR au frontend Zig.
5. **B3.3 QBE/WASM** : comparer le comportement et les artefacts fonctionnels aux backends de référence.
6. **B4 fixed point** : Stage 0 Zig → Stage 1 Heaven → Stage 2 Heaven, reproductibilité sur le périmètre déclaré.
7. **Z4 Zig-absent** : seulement après un artefact Stage 2 utilisable, construire et tester dans un environnement sans Zig.

Le parseur complet Heaven reste un jalon distinct : il n'est pas nécessaire de le faire précéder à tout prix par B3 si le chemin d'interchange Core Zig → Heaven fournit plus tôt une preuve end-to-end. En revanche, aucun résultat de parseur auto-hébergé ne doit être présenté comme un compilateur auto-hébergé.

### Contrats de sortie

- Chaque étape possède des fixtures positives et négatives versionnées.
- Les différences de diagnostics sont comparées en plus des valeurs exécutées.
- Les noms, l'ordre des clauses et l'ordre des constructeurs sont déterministes.
- Les données non représentables sont rejetées ; pas de fallback vers un symbole ou une valeur par défaut silencieuse.
- Stage 1/Stage 2 ne sont comparés byte-for-byte que lorsque l'artefact est déterministe ; sinon, comparer une forme normalisée et les comportements.
- Zig independence signifie absence de Zig dans le chemin supporté déclaré, pas absence de QBE, linker, SDK ou libc.

### Précondition d'exécution concurrente

Le bootstrap et le runtime préemptif progressent en parallèle, mais le compilateur auto-hébergé ne doit pas introduire un scheduler différent. Les safepoints MIR, les continuations et les contrats de ressources doivent être définis au niveau sémantique commun, puis implémentés par les backends. La migration du runtime ne doit pas bloquer B0/B3 ; la distribution d'acteurs avec état reste postérieure à la stabilité de la reprise locale.


### B0.1b — état d'implémentation au 2026-12-25

Le writer de module versionné est maintenant présent dans `src/core/module_dump.zig` et son test est branché à `zig build test`. Il sérialise types, paramètres, constructeurs, métadonnées runtime et clauses ordonnées en réutilisant le dumper Core d'expressions. La lecture/reconstruction et le round-trip restent ouverts ; le CLI `dump-sexpr` ne prétend pas encore dumper les déclarations.


---

## Décision de frontière — Zig bootstrap, Heaven cible (2026-12-26)

La roadmap historique doit désormais être lue avec [`_zig_bootstrap_boundary.md`](./_zig_bootstrap_boundary.md).

**Règle normative :** Zig est un langage de bootstrap transitoire, pas la définition permanente de la sémantique du compilateur ou du runtime. Toute nouvelle brique Zig qui porte une politique Heaven doit avoir un contrat indépendant du langage hôte, une cible Heaven-native identifiée et des tests de conformité/différentiels.

Le portage ne signifie pas réécrire en Heaven les opérations strictement dépendantes de la machine. Les syscalls, horloges, threads, mémoire OS, sockets et ABI peuvent rester derrière des adaptateurs hôtes minimaux. Les règles du langage, l'élaboration, le Core, le MIR, QTT, les continuations, les politiques du scheduler, les acteurs, la supervision et les protocoles doivent converger vers des implémentations Heaven.

**Statut actuel :** décision d'architecture seulement. Les prototypes Zig existants, notamment R1, ne sont pas déclarés Heaven-native. Les critères de portage, d'auto-hébergement et de réduction du bootstrap sont distincts.
