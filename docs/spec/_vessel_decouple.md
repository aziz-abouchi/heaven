# Découplage du sous-système VESSEL historique

> **Avertissement de statut (2026-12-31).** Le présent inventaire daté du 2026-10-02 est historique ; ses estimations de temps, son périmètre de routes et ses conclusions de suppression ne sont pas des critères actuels. Ne pas confondre **Hab**, le framework web général de Heaven, **Studio**, une application construite sur Hab, et **VESSEL**, le sous-système Zig historique.

## État actuel vérifié — main `ea09b72e`

Le scanner Z0 (#1054/#1062/#1067) recense cinq fichiers sous `src/vessel/` : quatre atteignables dans le graphe statique, trois racines de build. `build.zig` sélectionne explicitement :

- `src/vessel/wasi_main.zig` comme racine d'exécutable pour WASI ;
- `src/vessel/wasm_entry.zig` comme racine pour wasm32/freestanding ;
- `src/vessel/telemetry_store.zig` comme racine de module.

`src/vessel/bridge.zig` est également atteignable ; `src/vessel/wasm.zig` n'est pas atteint par le graphe actuel, ce qui ne suffit pas à autoriser sa suppression. VESSEL n'est donc pas retiré et n'est pas seulement un vestige documentaire.

**Règle de migration :** remplacer d'abord les entrypoints et services VESSEL par des composants Heaven-native/Hab avec parité fonctionnelle, ABI, cycle de vie, capacités, isolation, validations d'entrées et E2E natif/WASM/WASI. Le contrôle postMessage ne peut être retiré qu'après remplacement et tests de sécurité équivalents. Le chantier reste suivi dans #1019 ; Zig independence est suivie dans #992.

## Portée historique — inventaire du 2026-10-02

Les sections qui suivent décrivent le snapshot d'origine. Les nombres et estimations sont à revalider avant toute décision d'architecture ou de suppression.

## Inventaire historique des routes (2026-10-02)

`src/vessel/bridge.zig` (474 lignes) expose 16 routes GET.

### Routes statiques (14 routes, aucune dependance Astra)

Elles servent des fichiers via `@embedFile` ou en clair :

- `GET /` ou inconnu -> `index.html`
- `GET /repl`, `/dashboard`, `/ide`, `/docs`, `/test` -> HTML
- `GET /common.css`, `/wasm-core.js`, `/test_heaven.js` -> assets
- `GET /editor-frame.html`, `/repl-frame.html`,
  `/debugger-frame.html`, `/process-frame.html` -> frames iframe
- `GET /heaven.wasm` -> binaire WASM du compilateur
- `GET /test_suite.hvn` -> suite de tests

**Ces routes n'ont aucun lien avec Astra.** Elles peuvent rester
telles quelles.

### Route dynamique : /telemetry (1 route, depend de matrix)

`serveTelemetry` (lignes 42-200 de `bridge.zig`) produit du JSON
pour le dashboard. Il lit :

- `matrix.getStats()` -> `node_count`, `symbol_count`
- `matrix.nodes.iterator()` -> parcourt et filtre les Edge,
  Rule, Fact, Bob (acteurs), swarm tasks

Les concepts Astra utilises :
- `Edge` : arete typée entre nœuds
- `Rule` : regle de reecriture
- `Fact` : fait (kb)
- `Bob` (acteur) avec `state` et `handler`


### Route LSP : didSave (1 route, depend de matrix)

`handleLsp` sur `textDocument/didSave` appelle :

    main_mod.syncMatrixWithFile(matrix, fab, allocator, path)

C'est l'unique point d'ingestion continue : quand VSCode/Codium
sauve un fichier `.hvn`, Vessel le lit et le fait ingerer dans la
matrix (via UniversalIngestor). Affiche ensuite `MATRIX UPDATED:
N nodes, M symbols`.

Ce chemin est **important** : c'est ce qui rend le dashboard
"vivant" pendant l'edition.

## Ce qu'il faudrait pour découpler

### Pour /telemetry

Créer un `Telemetry` générateur qui lit `expr.Store` au lieu de
`matrix`. Trois champs :

1. `node_count` : `store.nodes.items.len`
2. `symbol_count` : `store.interner.list.items.len`
3. `nodes` : itération sur `store.nodes` exposant `tag`, `payload`,
   `aux` par nœud

L'information est disponible mais moins riche : la matrix exposait
des **concepts typés** (Edge, Rule, Fact, Bob). Le Store expose des
**nœuds bruts** (6 primitives). Il faudra dériver les concepts par
filtrage de tags :
- `Edge` -> `apply(sym("edge"), ...)` ou similaire
- `Rule` -> `relation(...)`
- `Fact` -> présence dans le KB kanren
- `Bob` -> `spawn` / acteurs dans `engine.actors`

**Estimation historique (2026-10-02), non revalidée** : 1-2h.

### Pour handleLsp didSave

Remplacer `syncMatrixWithFile(matrix, fab, ...)` par un appel à
`heaven.eval(source)`, qui peuple `store`, `engine.fns`, etc. Le
dashboard lit alors le Store au lieu de la matrix.

**Effort** : 1h.

## Estimation révisée

| Endpoint | Effort |
|---|---|
| /telemetry (basculer sur Store) | 1-2h |
| handleLsp didSave (basculer sur heaven.eval) | 1h |
| Supprimer l'import matrix_lib/autofab_lib du bridge | 15 min |
| Tester Vessel fonctionne toujours (dashboard, LSP) | 30 min |

**Total historique : 3-4 heures (2026-10-02), estimation obsolète et non revalidée.** Ne pas l'utiliser comme plan ou engagement.

## Ce qui disparaît après

Une fois `/telemetry` et `handleLsp` recablés :

- Le bridge Vessel n'importe plus `matrix_lib` ni `autofab_lib`.
- `universal.zig` (UniversalIngestor) n'est plus appelé que par
  `main.zig` pour le bootstrap.
- `matrix.zig`, `matrix_bridge.zig`, `autofab.zig` deviennent
  **réellement morts** (hors tests) et peuvent être déplacés vers
  `src/legacy/`.

## Ce qui ne change pas

- Les 14 routes statiques : inchangées.
- L'IDE, le REPL web, le visualisateur eGraph : fonctionnent pareil.
- Le test `test_suite.hvn` : inchangé.

## Ordre d'implémentation

1. Créer `src/vessel/telemetry_store.zig` : génère le JSON depuis
   `expr.Store` (testable isolément).
2. Basculer `serveTelemetry` sur ce module.
3. Créer un helper `heavenIngestSource(path, source)` qui appelle
   `heaven.eval` et renvoie les stats.
4. Basculer `handleLsp` sur ce helper.
5. Supprimer les imports matrix/autofab du bridge.
6. Tester : dashboard affiche des données, LSP didSave met à jour.
7. Move Astra vers `src/legacy/` (D1 enfin complete).
