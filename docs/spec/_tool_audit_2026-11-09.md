# Audit des 16 outils MCP exposés (2026-11-09)

**Contexte** : audit post-fusion registre v2 (`5875e83`).
Motivation : `heaven_prove` et `heaven_integrate` étaient documentés
comme défaillants. L'audit couvre les 14 autres.

**Méthode** : `heaven mcp` + `tools/call` sur chaque outil avec un
argument minimal, via stdio JSON-RPC. Un `head -1` pour capturer la
première ligne de réponse (ou le panic).

**Verdict global** : sur 16 outils déclarés au registre, **6 sont
fiables et exposés**, 3 produisent un résultat faux, 1 crash, 1
suspect, 5 invisibles via `heaven mcp`, 1 non testé.

## Table complète

| Outil | Réponse observée | Verdict |
|---|---|---|
| `heaven_eval` | `4` | **stable** |
| `heaven_derive` | `(* 2 x)` | **stable** |
| `heaven_simplify` | `x` | **stable** |
| `heaven_prove` | `proved` réservé au noyau ; `accepted` décrit le succès opérationnel ; `certified` suit le statut noyau ; `certificate:null` tant qu'aucun certificat n'est exporté | **contrat corrigé dans PR #33** : les chemins simplify et semantic ne sont pas des preuves noyau |
| `mlcpd_parse` | `{"nodes":0,"language":"unknown"}` | **stable** (mais `language:unknown` sur `{}` à investiguer) |
| `heaven_theorems` | `"═══ Axioms ═══ / ═══ Theorems ═══"` | **stable** (correctif `08c864f` : `formatAll` au lieu du littéral) |
| `heaven_integrate` | `x^2 → (* x^2 x) + C` | **faux** (cf. `_integrate_bug.md`) |
| `heaven_solve` | `x+1=0 → "tout x (identite)"` | **faux** (non documenté avant cet audit) |
| `heaven_expand` | debug `simplifyMath: …` sur stdout, pas de JSON-RPC | **cassé** (fuite de debug + protocole rompu) |
| `egraph_query` | `thread … panic: Invalid free` | **crash** (tue le serveur MCP) |
| `mlcpd_equiv` | non testé | **?** |
| `echo` | `error: unknown tool 'echo'` | **invisible** via `heaven mcp` |
| `fs_read` | `error: unknown tool 'fs_read'` | **invisible** |
| `count_chars` | `error: unknown tool 'count_chars'` | **invisible** |
| `time_now` | `error: unknown tool 'time_now'` | **invisible** |
| `time_ms` | (assumé idem `time_now`) | **invisible** |

## Mise à jour 2026-11-10 (soir) — B2 + B3

Depuis l'audit initial, deux sous-chantiers du registre autoritaire
sont livrés :

- **B2** (`8113a49`) : `tools/list` lit `TR.registry_to_json 0` au lieu
  de l'array hardcodé. 16 tools listés (avant : 9).
- **B3** (`8686629`) : `tools/call` dispatch les 5 tools Heaven
  (`echo`, `fs_read`, `count_chars`, `time_now`, `time_ms`) via
  `TT.run_tool`. 16 tools callables (avant : 9 + 5 "unknown tool").

**Table corrigée** :

| Catégorie | Avant | Après |
|---|---|---|
| Stables et exposés | 6 | **11** (6 + 5 Heaven) |
| Expérimentaux | 2 | 2 (`heaven_integrate`, `heaven_solve`) |
| Suspects | 1 | 0 (`heaven_theorems` fixé `08c864f`) |
| Désactivés | 2 | 2 (`egraph_query`, `heaven_expand`) |
| Invisibles via `heaven mcp` | 5 | **0** |
| Non testé | 1 | 0 (`mlcpd_equiv` a été testé en B2/B3 via les tests
  registry) |

Funnel : **16 déclarés → 16 exposés → 11 fiables** (au lieu de
16 → 9 → 6).

Les 5 tools Heaven sont désormais listés ET callables. Leur stabilité
a été vérifiée en B3 : echo, count_chars, time_now, fs_read (OK +
KO propre) — time_ms par symétrie.

Limitations restantes :
- `inputSchema` simplifié (`{"type":"object"}` sans
  properties/required) — cf. B2.
- `heaven_integrate`, `heaven_solve` restent marqués EXPÉRIMENTAL.
  `heaven_theorems` est fixé (`08c864f`).
- `egraph_query`, `heaven_expand` restent désactivés.

## Session 46 (post-audit) — synthèse

Cinq correctifs et fixes sont intervenus après l'audit initial.

| Commit | Contenu |
|---|---|
| `8113a49` | B2 : `tools/list` lit `registry_to_json`, 16 tools (avant : 9) |
| `8686629` | B3 : `tools/call` dispatch les 5 Heaven via `TT.run_tool` |
| `321a65c` | B4 : `scripts/mcp_diff_check.py` (8 cas, intégré CI) |
| `66b8b25` | `parseSExpr` gère les quotes échappés (`\"`). Découvert par B4 (`echo "hello world"`). Cf. `_sexpr_escape_bug.md`. |
| `08c864f` | `heaven_theorems` : `formatAll` au lieu de `describeKB` (rewrite rules) et `eval("theorems")` (littéral). |
| `054bb5b` | Grammaire `data X a = …` acceptée (partiel). `lib/` 269 → 266. Cf. `_unbound_walker_gaps.md`. |

**État MCP final** : 16/16 tools listables et callables. **12 stables** (avant : 6).

## Découvertes majeures

### 1. `egraph_query` panic

    thread 4958 panic: Invalid free

Tuer un serveur MCP sur un tool call est **inacceptable**. Cause
probable : `heaven.eval` (ou la conversion en JSON) libère une
chaîne partagée. À tracer avec `gpa` + stack traces (binaire strippé :
`Unable to open debug info`).

### 2. `heaven_expand` rompt le protocole JSON-RPC

Sortie observée : `simplifyMath: left_is_zero=false, right_is_zero=false, …`

Deux hypothèses :
- debug print non retiré (`@import("std").debug.print` ou équivalent)
  qui écrit sur stdout au lieu de stderr, cassant le protocole.
- `heaven.eval` sur `(x+1)^2` retourne une chaîne non gérée.

À isoler : `echo '(x+1)^2' | ./zig-out/bin/heaven mcp` (test direct)
vs `heaven run` sur `(x+1)^2`.

### 3. 5 tools Heaven invisibles via `heaven mcp`

`heaven mcp` utilise **uniquement** `src/runtime/mcp_server.zig`. Les
5 tools déclarés dans `lib/mcp/handlers.hvn` + `lib/mcp/tools.hvn` ne
sont **pas** dans `mcp_server.zig` → `unknown tool`.

Conséquence : le registre v2 déclare 16 tools, mais `heaven mcp` n'en
expose que 11 (les 11 natifs Zig). Les 5 Heaven sont dans un serveur
qui n'est pas lancé par cette commande.

Trois options (à décider) :
1. Brancher les 5 Heaven dans `mcp_server.zig` (via `heaven.eval` de
   code Heaven appelant `lib/mcp/tools.hvn`).
2. Lancer `lib/mcp/server.hvn` via une nouvelle commande `heaven mcp2`
   (deux serveurs distincts).
3. Retirer les 5 du registre (ils ne sont accessibles par aucune
   commande).

## Actions immédiates

1. **Retirer `egraph_query` et `heaven_expand` de `mcp_tools`** dans
   `mcp_server.zig` — un serveur ne doit pas exposer un tool qui
   panic ou rompt le protocole.
2. **Marquer `heaven_solve` et `heaven_integrate` comme expérimental**
   (déjà fait pour integrate, à faire pour solve).
3. **Décider** des 5 tools invisibles.

## Actions différées

- Fix `egraph_query` : tracer la libération de chaîne (session dédiée).
- Fix `heaven_expand` : retirer le debug + vérifier la sortie.
- Fix `heaven_solve` : algèbre d'équations (session dédiée).
- Fix `heaven_theorems` : **résolu** `08c864f` (`formatAll`).
  un eval littéral ou un vrai listing.
- Investiguer `mlcpd_parse language:unknown` sur `{}`.

## Non testé dans cet audit

- `mlcpd_equiv` : nécessite deux JSON MLCPD valides. À tester dans un
  audit complémentaire.
- Comportement sous charge / concurrence : hors périmètre.

## Voir aussi

- `_integrate_bug.md`
- `_heaven_prove_kernel_bug.md`
- `_check_validator_bug.md` (tree-sitter faux positifs)
- `lib/tool_registry.hvn` (registre v2)

## Session 48 — état MCP après fixes

- B2 8113a49 : tools/list lit registry_to_json (16 tools)
- B3 8686629 : tools/call dispatch 5 Heaven via TT.run_tool
- B4 321a65c : mcp_diff_check.py (8 cas, CI)
- B5 a38bfc6 : inputSchema détaillé par tool (régression B2)
- QTT fn 4ccf1bf : décision `linear` nu
- A1 f73972f : QBE strict env + preflight CI
- B1a 2d2c505 : wrapper parse (S-expr purs)
- B1b b2de0ec : cadré 3-5 sessions, critère AST

État final : 16/16 tools listables+callables, 12 stables.


## Mise à jour 2026-12-24 — registre de cycle de vie (PR #)

Le registre expose désormais quatre dimensions distinctes, sans les
confondre :

| Dimension | Source | Sens |
|---|---|---|
| Déclaré | registry_builtin | Le nom et le schéma existent dans le registre. |
| Exposé | lifecycle_for + sérialisation | stable et experimental apparaissent dans tools/list ; disabled est filtré. |
| Appelable | dispatchable_for | Admission explicite du registre, vérifiée avant tout dispatch Zig. |
| Validé | validated_for | Un smoke test bloquant dédié exerce le schéma et le dispatch ; ce booléen ne prouve pas l'exactitude sémantique générale. |

Le champ namespacé _meta["io.heaven/tool-lifecycle"] transporte
lifecycle, dispatchable et validated. Les états experimental
restent appelables, mais leur caractère provisoire est visible par le
client. heaven_expand et egraph_query restent déclarés pour
traçabilité, mais ne sont ni listés ni appelables.

Le serveur renvoie isError: true pour les outils inconnus/désactivés,
les arguments requis manquants et les erreurs d'exécution reconnues.
Un appel refusé ne doit pas arrêter la boucle JSON-RPC.

**Portée de cette étape :** les 14 outils exposés sont exercés par le
scénario MCP de cycle de vie pour leur schéma d'entrée et leur chemin de
dispatch. Ce smoke test ne constitue pas un discriminateur de correction
spécifique par outil. L'issue #7 demeure ouverte pour l'audit des résultats
sémantiques, sous-schémas JSON imbriqués et chemins de succès/échec.


### Caveat de sécurité FS (issue #100) `fs_read` peut réussir son
contrat MCP d'interface, mais le magic `@fs_read` ignore actuellement le
handle passé en premier argument et ne vérifie pas le scope de ressource.
Le statut `validated` ne doit donc jamais être lu comme une validation
d'autorisation ou de sandbox. L'outil reste réservé à un serveur local/de
confiance jusqu'à correction de la primitive et politique de grants hôte.

## Matrice de cycle de vie portée par le registre

| État | Outils |
|---|---|
| stable | echo, time_now, time_ms, fs_read, count_chars, heaven_eval, heaven_derive, heaven_simplify, heaven_theorems |
| experimental | heaven_integrate, heaven_solve, heaven_prove, mlcpd_parse, mlcpd_equiv |
| disabled | heaven_expand, egraph_query |

Deux outils exposés portent validated=true : mlcpd_equiv et heaven_prove disposent d'un smoke test MCP bloquant dédié pour leur schéma et leur dispatch. echo reste non validé après un résultat vide sur le transport JSON-RPC (issue #116). Le scénario de cycle de vie exerce séparément les schémas
et chemins de dispatch des 14 outils. Les autres outils et les deux outils
disabled restent false faute de smoke test dédié. heaven_prove bénéficie
en plus de tests/proofs/mcp_soundness.sh. validated ne signifie pas
correction sémantique ni preuve formelle générale.

## Mise à jour 2026-12-25 — validation d'entrée depuis le registre

Le serveur ne maintient plus de table `McpTool/mcp_tools` parallèle.
Avant le dispatch, il lit `kind_for(name)` dans le registre pour choisir
la famille Heaven ou Zig, puis récupère `inputSchema` et valide l'objet
d'arguments, les champs `required` et les types primitifs déclarés.
La validation échoue de manière fermée si le schéma est absent ou mal formé.

Le test de cycle de vie exerce les 14 outils exposés : il compare les
champs requis du schéma aux contrats des handlers, exécute un appel
valide par outil, vérifie les champs absents et les types incorrects,
puis vérifie plusieurs erreurs d'exécution sans interrompre JSON-RPC.
Cette étape ne valide pas les résultats sémantiques des outils
expérimentaux et ne suffit pas à fermer l'issue #7.
