# Chapitre 26 — Outils : Heaven parle à lui-même

> **Périmètre et fraîcheur.** Ce chapitre décrit des composants partiels,
> pas un environnement d'outillage entièrement self-hosté. Les tableaux
> datés de novembre et décembre 2026 sont des instantanés ; la matrice MCP
> du 24 décembre doit être revalidée contre le registre et les tests du HEAD
> avant d'être présentée comme un état courant. Voir #923 et #925.

> **Piège d'entrée.** Vous vous attendez à ce qu'un langage en développement ait
> des outils écrits dans son langage hôte (Zig, pour Heaven). C'est vrai pour le
> compilateur. C'est **partiellement vrai** pour les outils — le LSP est en
> Heaven pur (`lib/lsp/`), et le MCP a deux implémentations : `lib/mcp/` en
> Heaven pur et `src/runtime/mcp_server.zig` en Zig. La commande `heaven mcp`
> lance la seconde. Ce chapitre explique pourquoi, comment, et où est la
> frontière.

## 1. L'auto-hébergement partiel

Heaven a deux couches :

| Couche | Langage | Rôle |
|---|---|---|
| Compilateur | Zig | parse, type-check, eval, compile |
| Outils | **Heaven (partiel)** | LSP en Heaven pur ; MCP a deux implémentations |

Le compilateur est en Zig parce qu'il faut un bootstrap — on ne peut pas écrire
le premier parseur en Heaven sans parser du Heaven. Les outils, eux, s'appuient
sur le compilateur (déjà là) et n'ont besoin que d'I/O et de JSON-RPC. Le LSP
suit cette logique : `lib/lsp/` est un ensemble de `.hvn` ordinaires. Le MCP
suit une logique **mixte** : `lib/mcp/` (5 outils) en Heaven pur, et
`src/runtime/mcp_server.zig` (11 outils) en Zig. La commande `heaven mcp` lance
le serveur Zig.

**Conséquence pratique** : un bug dans `lib/lsp/` se corrige en éditant un
`.hvn` et en testant (`heaven test tests/test_lsp.hvn`) ; un bug dans
`mcp_server.zig` requiert une recompilation Zig.

## 2. LSP en Heaven pur (`lib/lsp/`)

LSP (Language Server Protocol) est du JSON-RPC sur stdio, avec un framing
`Content-Length: N\r\n\r\n<body>`. Heaven implémente les deux côtés :

| Fichier | Lignes | Rôle |
|---|---|---|
| `frame.hvn` | 45 | encode/décode `Content-Length` |
| `stdio.hvn` | 12 | lecture/écriture sur stdin/stdout |
| `handlers.hvn` | 25 | dispatch des méthodes (`initialize`, `hover`, etc.) |
| `server.hvn` | 57 | boucle principale |

Le test `tests/test_lsp.hvn` couvre le cœur du framing (`frame`,
`parse_len`, `parse_body`). Ce test unitaire ne démontre pas à lui seul
la conformité complète du protocole ni l'intégration avec un éditeur.

```heaven
import "lib/lsp/frame.hvn" as F

(F.parse_len (F.frame "HELLO"))       -- => 5
(F.parse_body (F.frame "HELLO"))      -- => "HELLO"
```

`F.frame` construit la string complète, `parse_len` extrait N, `parse_body`
extrait le corps. C'est le minimum pour parler LSP.

## 3. MCP en Heaven pur (`lib/mcp/`)

MCP (Model Context Protocol) est le protocole qui permet à un LLM de découvrir
et d'appeler des outils. C'est du JSON-RPC, comme LSP, mais avec une API de
découverte (`tools/list`, `tools/call`).

Des composants MCP existent en Heaven (`lib/mcp/`), mais le serveur lancé
par défaut via `heaven mcp` est une implémentation Zig. La présence d'un
module `.hvn` ne démontre ni son usage par le serveur par défaut ni la
parité complète des deux implémentations.

| Fichier | Lignes | Rôle |
|---|---|---|
| `tools.hvn` | 72 | définition des tools (`run`, `test`, `parse`, …) |
| `server_tools.hvn` | 31 | dispatch tool → handler |
| `handlers.hvn` | 42 | handlers individuels |
| `server.hvn` | 62 | boucle JSON-RPC |
| `server_loop.hvn` | 6 | boucle externe |

Les tests `tests/test_mcp.hvn` et `tests/test_mcp_tools.hvn` couvrent des
parties du protocole et des handlers. Ils ne constituent pas une validation
end-to-end du serveur MCP par défaut.

## 3bis. Instantané historique du MCP (audit 2026-11-09)

> Cette table décrit l'état observé en novembre 2026. Elle est conservée pour l'historique ; la section 3ter ci-dessous est la référence actuelle pour le cycle de vie, l'exposition et l'admission des outils.

> **Note d'audit (mise à jour 2026-11-10).** Le serveur MCP par
> défaut — celui que lance la commande `heaven mcp` — utilise
> `src/runtime/mcp_server.zig`. Depuis les commits `8113a49` (B2)
> et `8686629` (B3), ce serveur lit le registre
> `lib/tool_registry.hvn` : **16 outils listés, 16 callables**.
> Les 5 outils Heaven de `lib/mcp/` (`echo`, `fs_read`,
> `count_chars`, `time_now`, `time_ms`) sont intégrés au serveur
> via `TT.run_tool`. La table ci-dessous reflète l'état réel.

![Instantané historique du registre MCP de novembre 2026](images/26-tool-status.svg)

| Catégorie | Nombre | Outils |
|---|---|---|
| **Stable** (résultat correct) | 12 | `heaven_eval`, `heaven_derive`, `heaven_simplify`, `heaven_prove` (kernel + sémantique), `mlcpd_parse`, `mlcpd_equiv`, `echo`, `time_now`, `time_ms`, `fs_read`, `count_chars`, `heaven_theorems` |
| **Expérimental** (résultat faux) | 2 | `heaven_integrate`, `heaven_solve` |
| **Désactivé** (`3f878fc`) | 2 | `egraph_query` (panic), `heaven_expand` (rupture JSON-RPC) |
| **Invisible** via `heaven mcp` | **0** | — (les 5 Heaven intégrés par `8113a49` / `8686629`) |

Voir `docs/spec/_tool_audit_2026-11-09.md` pour la méthodologie et
les traces. Les chantiers de correction (walker `check` v2,
`heaven_integrate`, kernel `heaven_prove`) sont documentés dans
`_check_v2_plan.md`, `_integrate_bug.md`,
`_heaven_prove_kernel_bug.md`.

## 4. Piège : outils ≠ compilateur

Vous pourriez croire qu'un LSP en Heaven signifie que **le compilateur** est en
Heaven. Non. Le LSP appelle le compilateur (`heaven parse`, `heaven check`) via
des subprocess, exactement comme un LSP Zig appellerait un compilateur Zig.

```
[LLM] --JSON-RPC--> [lib/mcp/server.hvn] --subprocess--> [bin/heaven Zig]
```

La frontière est là : **Heaven orchestre**, **Zig exécute**. Le jour où le
compilateur sera self-hosté, la flèche du milieu disparaîtra — mais ce n'est pas
aujourd'hui.

## 5. Les autres outils

En plus du LSP et du MCP, Heaven expose :

| Outil | Commande | État |
|---|---|---|
| Formatter | `heaven fmt <file>` | partiel (style infixe en migration) |
| Docgen | `heaven doc <file>` | stable, utilisé pour ce livre |
| Shell completions | `heaven --completions` | stable |
| Benchmarks | `heaven bench-{interp,qbe,wasm}` | stable |
| Transpiler | `heaven transpile --to c\|heaven\|latex` | expérimental |

Le `fmt` est partiel parce que le style infixe est en cours de migration
(ch. 4). `docgen` est en revanche mature : il génère le README et les
statistiques de ce livre — c'est lui qui a produit les chiffres du ch. 0.

## 6. Ce qui tourne vraiment (vs ce qui est cible)

Comme dans les chapitres 23 et 24, la frontière est explicite :

| Outil | Testé | Test |
|---|---|---|
| LSP frame | ✅ | `tests/test_lsp.hvn` (6 assertions) |
| LSP dispatch | ⚠️ | manuel, pas de test automatisé |
| MCP protocol | ✅ | `tests/test_mcp.hvn` |
| MCP tools | ✅ | `tests/test_mcp_tools.hvn` |
| LSP complet (avec éditeur) | ❌ | pas testé end-to-end |
| MCP avec un LLM réel | ❌ | cible, pas d'intégration |

**Lecture** : les **briques** LSP et MCP sont testées (framing, dispatch,
tools). L'**intégration** avec un éditeur ou un LLM n'est pas dans la CI —
c'est un test manuel, pas un test automatique. Ne confondez pas « les tests
passent » et « ça marche avec VS Code ».

## Exercices

### Ex. 1 — Frame LSP (guidé)

Implémentez `frame` et `parse_len` en partant de zéro. Format :

    Content-Length: 5\r\n\r\nHELLO

**Attendu** : `(frame "HELLO")` rend la string complète, `(parse_len str)` rend `5`,
`(parse_body str)` rend `"HELLO"`.

**Question** : que se passe-t-il si le body contient `\r\n` ?

### Ex. 2 — `parse_len` edge cases (libre)

Testez `parse_len` sur :
- un body de 0 caractère
- un body de 1000 caractères
- un header malformé (`Content-Length: abc`)

**Question** : que fait votre implémentation ? `parseInt` panique-t-il ? Retourne 0 ?

### Ex. 3 — MCP tool simple (libre)

Ajoutez un tool MCP `echo` qui prend une string et la retourne :
1. Déclarer dans `lib/mcp/tools.hvn`
2. Handler dans `lib/mcp/handlers.hvn`
3. Tester avec `tests/test_mcp_tools.hvn`

**Question** : comment vérifier que le tool est accessible sans LLM ?

### Ex. 4 — Le piège du selfhost (casse)

`heaven check` appelle `parse` + `typer` (Zig). Mais `lib/mcp/server.hvn` est en
Heaven. Que se passe-t-il si `heaven check` détecte une erreur (exit 1), que
`lib/mcp` reçoit le résultat via subprocess, et qu'un LLM appelle `tools/call`
pour `check` ?

**Question** : `exit 1` est-il un **succès** ou un **échec** pour MCP ?
(Indice : regardez `server_tools.hvn`, gestion de `exit_code`.)

---

## Capot final

Des composants d'outillage sont écrits en Heaven, notamment des modules LSP
et MCP. Cela ne signifie pas que l'outillage est globalement self-hosté :
le point d'entrée du compilateur et plusieurs commandes restent en Zig, et
le serveur MCP lancé par défaut est encore une implémentation Zig. Les lignes
de code d'un module ne démontrent ni son intégration de bout en bout ni sa
parité avec l'outil hôte. L'inventaire et le transfert progressif sont suivis
dans [l'epic self-hosting #923](https://github.com/aziz-abouchi/heaven/issues/923)
et [la PR d'inventaire #925](https://github.com/aziz-abouchi/heaven/pull/925).

## Ce qu'il faut retenir

1. **Le compilateur principal reste en Zig** ; certains modules LSP/MCP
   sont écrits en Heaven, mais l'outillage complet n'est pas self-hosté.
2. **LSP** : le framing et quelques handlers Heaven sont testés ; la conformité
   complète et l'intégration éditeur demandent des tests end-to-end.
3. **MCP** : le serveur par défaut est Zig ; les modules Heaven ne prouvent pas
   encore la parité complète avec ce serveur.
4. **Outils ≠ selfhost** : un outil écrit en Heaven qui appelle le compilateur
   Zig ne rend pas le compilateur self-hosté.
5. Les matrices datées sont des snapshots historiques tant qu'elles n'ont pas
   été revalidées sur le HEAD courant.


## 3ter. Cycle de vie du registre (mise à jour 2026-12-24)

La liste d'outils ne doit pas être interprétée comme une liste de capacités
toutes équivalentes. Heaven sépare désormais quatre questions :

1. **Déclaré** : l'outil existe dans le registre autoritaire.
2. **Exposé** : il apparaît dans la réponse MCP tools/list.
3. **Appelable** : le registre autorise explicitement le dispatch.
4. **Validé** : un test MCP bloquant existe pour une partie définie de son
   comportement. Cela ne constitue pas une preuve formelle de correction.

![Cycle de vie du registre MCP](images/26-tool-lifecycle.svg)

Les états sont :

| État | Déclaré | Exposé | Appelable |
|---|---:|---:|---:|
| stable | oui | oui | oui |
| experimental | oui | oui | oui |
| disabled | oui | non | non |

Le serveur Zig consulte le prédicat d'admission du registre avant tout
dispatch. Un nom inconnu ou désactivé reçoit un résultat MCP avec
isError=true. Les erreurs d'arguments requis et les échecs d'exécution
reconnus sont également signalés comme erreurs, sans arrêter la boucle
JSON-RPC.

Le statut détaillé est transporté dans _meta["io.heaven/tool-lifecycle"].
Il contient lifecycle, dispatchable et validated. Ce sont des métadonnées
Heaven namespacées, distinctes des annotations MCP standard, qui restent
réservées aux hints de comportement définis par le protocole.

**Limite actuelle :** le statut validated est conservateur et ne signifie
pas que tous les schémas ont été comparés aux parseurs réels ni que tous
les outils ont une couverture exhaustive succès/échec. Ce travail reste
une étape séparée de la fiabilisation MCP.


### Matrice observée au 2026-12-24 (snapshot à revalider)

| État | Outils |
|---|---|
| stable | echo, time_now, time_ms, fs_read, count_chars, heaven_eval, heaven_derive, heaven_simplify, heaven_theorems |
| experimental | heaven_integrate, heaven_solve, heaven_prove, mlcpd_parse, mlcpd_equiv |
| disabled | heaven_expand, egraph_query |

Dans ce snapshot, seul heaven_prove est marqué validated=true, car son
discriminateur MCP est exécuté par la CI. Pour les autres outils,
validated=false signifie « preuve de test MCP bloquante insuffisante »,
et non « résultat faux ». Ces statuts ne sont pas une observation du HEAD
2026-12-30 tant que le registre et la CI n'ont pas été relus.
