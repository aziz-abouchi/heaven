# Registre autoritaire — plan et état (2026-11-10)

**Statut** : B1-B5 et B7 livrés ; B6 (UTCP) reste à venir.
**Fichier source** : `lib/tool_registry.hvn` (16 tools).
**Voir aussi** : `_tool_audit_2026-11-09.md`, `_if_qualified_bug.md`,
`_module_value_ref_bug.md`.

## Contexte

Avant le 2026-11-10, trois représentations des tools coexistaient :

| Représentation | Nb tools | Utilisée par |
|---|---|---|
| `lib/tool_registry.hvn` | 16 | rien (dead code) |
| `lib/mcp/` (`server.hvn` + `tools.hvn`) | 5 | `lib/mcp/server.hvn` (jamais lancé) |
| `src/runtime/mcp_server.zig` (`mcp_tools[]`) | 9 exposés (11 dispatchés) | `heaven mcp` |

Un seul des trois était actif. Les 5 tools Heaven étaient listés
nulle part, et les 11 natifs étaient hardcodés dans un array.

## Objectif

`lib/tool_registry.hvn` devient la source de vérité unique. Les
deux serveurs (Zig et Heaven) le consomment. Un tool déclaré est
listable et callable.

## Sous-chantiers

### B1 — Sérialisation JSON (livré, `a1dfcd3`)

Ajout à `lib/tool_registry.hvn` :

    tool_to_json (Tool n d p e k) = "{" + qstr "name" + ... "}"
    tool_list_json TLNil = ""
    tool_list_json (TLCons t rest) = ...
    registry_to_json _ = "{" + qstr "tools" + ":[" + ... + "]}"

Tests : `tests/mcp/registry_export.hvn` (12 assertions). Note
importante : pas de `{` ni `}` littéraux dans les assertions
(le splitter de `test_runner.zig` les absorbe).

### B2 — `tools/list` lit le registre (livré, `8113a49`)

`mcp_server.zig` :

- `ensureHeaven()` charge `import "lib/tool_registry.hvn" as TR`
  une fois.
- `formatToolsList` appelle `heaven.eval("(TR.registry_to_json 0)")`
  et cache la string (~700ms premier appel, 0ms ensuite).

Effet historique : `tools/list` retournait alors 16 tools (avant : 9). Depuis B7, les deux outils désactivés sont filtrés ; 14 outils sont exposés.

### B3 — `tools/call` dispatch les 5 Heaven (livré, `8686629`)

`callTool` :

- 5 noms (`echo`, `time_now`, `time_ms`, `fs_read`,
  `count_chars`) → `callHeavenTool` → `TT.run_tool`.
- Body JSON construit en Zig, échappement des `"`, strip des
  quotes externes du résultat.
- `writeJsonValue` : sérialisation JSON minimale indépendante de
  `std.json.stringify` (API instable entre Zig 0.13/0.14/0.15).

Effet historique : les 16 tools étaient dispatchés (avant : 11 natifs + 5
`unknown tool`). Depuis B7, seuls les 14 outils non désactivés passent l'admission.

### B4 — Test différentiel MCP ≡ Heaven (livré, `321a65c`)

`scripts/mcp_diff_check.py` : 8 cas (5 tools Heaven, echo×2,
count_chars×2, time_now, time_ms, fs_read OK+KO). Compare
`heaven mcp` et `heaven run`. Intégré dans `ci-preflight.sh`.

Couvre `invoke_MCP ≡ invoke_Heaven`. UTCP (B6) ajoutera
`invoke_UTCP`.

Note : les 11 tools natifs (kind=1) ne sont pas couverts (pas
d'équivalent Heaven-side direct). B4b si pertinent.

### B5 — `inputSchema` enrichi (livré, `a38bfc6`)

Les schémas détaillés sont revenus dans `lib/tool_registry.hvn` via
`schema_for` (if-chain explicite, compatible avec les limites actuelles
du pattern matching multi-arguments). `tests/mcp/registry_export.hvn`
contient des assertions de non-régression. Cette étape garantit la
présence des champs JSON Schema dans le registre, pas encore leur
conformité exhaustive aux parseurs réels.

### B6 — UTCP v1 (à venir, session dédiée)

Aucune ligne de code. Adaptateur basé sur `lib/tool_registry.hvn`.
Test d'équivalence `invoke_MCP ≡ invoke_UTCP ≡ invoke_Heaven`.

## Décisions architecturales prises

1. **Registre Heaven = source de vérité**. Pas de duplication
   côté Zig.
2. **`kind` (0=heaven, 1=native)** distingue les familles d'implémentation.
   Le transport lit `TR.kind_for(name)` dans le registre pour choisir
   `TT.run_tool` ou la table fermée des handlers Zig ; les noms restent
   utilisés uniquement pour sélectionner le handler concret.
3. **Cache de la sérialisation** dans `McpServer` (mémoire).
4. **Fallback sur échec d'import** : `tools/list` retourne
   `{"tools":[]}` + warning, pas de crash.

## Limitations connues

- `inputSchema` simplifié (cf. B5).
- 2 tools restent désactivés (`egraph_query`, `heaven_expand`).
- 5 tools sont marqués experimental (`heaven_integrate`, `heaven_solve`,
  `heaven_prove`, `mlcpd_parse`, `mlcpd_equiv`).
- `validated` reste indépendant de lifecycle et signifie qu'un smoke test bloquant dédié à l'outil exerce son schéma et son dispatch. Trois outils sur 14 portent actuellement true : `echo`, `mlcpd_equiv` et `heaven_prove`. Le scénario de cycle de vie vérifie séparément les schémas et dispatchs des 14 outils exposés. `false` signifie qu'aucun smoke test dédié n'est enregistré, pas que chaque résultat est incorrect. `heaven_prove` possède en plus un discriminateur de soundness.
- `lib/mcp/server.hvn` n'est toujours pas lancé par une commande
  (`heaven mcp2` à créer ? Ou déprécier ?).


## B7 — Cycle de vie et admission (décembre 2026)

Le registre conserve les 16 déclarations, mais chaque outil possède
désormais une classification dérivée du nom :

- stable : exposé et appelable ; maturité revendiquée par le mainteneur,
  pas garantie formelle ;
- experimental : exposé et appelable, avec avertissement machine-readable ;
- disabled : déclaré uniquement pour audit, filtré de tools/list et
  refusé par tools/call.

Le champ MCP _meta["io.heaven/tool-lifecycle"] contient trois
indicateurs indépendants : lifecycle, dispatchable, validated.
Le dernier indique qu'un smoke test MCP bloquant dédié à l'outil exerce
son schéma et son dispatch. Trois outils sur 14 portent actuellement
validated=true : mlcpd_equiv et heaven_prove ; echo reste false (issue #116). Le scénario de cycle
de vie vérifie séparément les schémas et dispatchs des 14 outils exposés.
validated=false signifie qu'aucun smoke test dédié n'est enregistré, pas
que chaque résultat de l'outil est incorrect. heaven_prove possède en plus
un discriminateur de soundness. Ce marqueur n'est pas une preuve formelle
ni une garantie de correction sémantique générale.

Le serveur Zig appelle TR.dispatchable_for avant le dispatch. Le nom
de tool est validé lexicalement avant d'être incorporé dans l'expression
Heaven, afin d'éviter l'injection dans le mini-interpréteur. Après
l'admission, `callTool` lit `kind_for(name)` dans le registre pour choisir
la famille Heaven ou Zig, puis lit `inputSchema` et vérifie l'objet
d'arguments, les champs requis et les types primitifs définis. Une erreur de schéma est retournée avec `isError: true`
sans arrêter la boucle JSON-RPC.

Tests ajoutés : export du registre (états, filtrage, admission) et
scénario MCP multi-requêtes. Le scénario vérifie les 14 outils exposés,
la forme JSON Schema et la correspondance des champs requis avec les
handlers, les appels valides, les arguments absents/mal typés, plusieurs
échecs d'exécution, les refus et la continuité du serveur.

**Reste ouvert :** validation sémantique complète des schémas (au-delà
des types primitifs actuels), couverture de tous les chemins d'échec et
de succès spécifiques, et audit de correction de chaque implémentation.
Le dispatch concret natif reste une if-chain Zig ; elle doit être
confrontée à une matrice exhaustive des handlers sans recréer une seconde
source de vérité pour la liste annoncée. La famille de dispatch (`kind`)
est, elle, désormais lue depuis le registre. B7 ne clôt donc pas
l'issue #7.


La table statique McpTool/mcp_tools a été supprimée de
src/runtime/mcp_server.zig : les noms, descriptions et schémas annoncés
ne sont plus dupliqués dans le transport Zig. Le dispatch des fonctions
reste une table de branches Zig, ce qui est un sujet distinct à traiter
après l'admission centralisée.
