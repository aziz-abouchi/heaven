# Hab Workbench — architecture et trajectoire d'intégration

**Date** : 2026-12-25  
**Statut** : architecture et état vérifié, avec un premier lot observability partiel. Les interfaces existantes ne sont pas assimilées à une intégration complète.

## 1. Positionnement

Hab est le framework Web natif de Heaven. Il doit devenir l'environnement de travail intégré du langage, et non une collection de pages indépendantes ou un simple habillage HTML.

Le Workbench Hab rassemble quatre surfaces cohérentes :

1. **IDE** : édition, navigation, diagnostics, compilation, tests, preuves et débogage.
2. **E-Graph Studio** : exploration des classes d'équivalence, nœuds, unions, règles, saturation et extraction.
3. **Runtime Observatory** : processus/acteurs, tâches, files, nœuds distribués, messages et ressources.
4. **REPL & Projects** : évaluation interactive, modules, fichiers, sessions et historique.

Une application peut composer plusieurs surfaces. Le dashboard général est une vue de synthèse, pas un deuxième système de monitoring.

## 2. État observé dans le dépôt au 2026-12-25

### Hab et IDE

- `hab/component.hvn` fournit le noyau de composants et les transitions MVU.
- `hab/app.hvn` compose les composants enfants et leurs ticks.
- `hab/apps/ide_trees.hvn` construit les pages IDE, REPL, Dashboard et Docs.
- Ces pages délèguent encore l'éditeur et le dashboard à des iframes HTML.
- `hab/runtime/hab_runtime.js` embarque un prelude, initialise le WASM et parcourt maintenant récursivement les arbres Hab du sous-ensemble supporté. Il crée les éléments via `document.createElement`, insère les feuilles avec des nœuds texte et refuse les tags hors allowlist. Les attributs, propriétés et événements déclaratifs ne sont pas encore modélisés ; le bouton du compteur utilise encore un message `inc` câblé en dur.
- `src/vessel/public/editor-frame.html` fournit l'éditeur actuel, mais son implémentation est encore principalement DOM/JavaScript.

### E-Graph

- `src/inference/eqsat/egraph_viz.zig` exporte un graphe en JSON pour un visualiseur D3.
- `core/http_server.hvn` expose déjà un endpoint `/api/egraph` via `@egraph_snapshot`.
- La documentation et le livre référencent une application E-Graph dédiée.
- Il reste à relier le flux de données réel, l'export, le transport et une vue Hab cohérente ; l'existence de l'exporteur ne prouve pas que le parcours complet est intégré.

### Processus et nœuds

- `@egraph_snapshot` ne renvoie plus de JSON codé en dur : `SimplifyEngine` conserve le dernier snapshot produit par une saturation réelle, activée à la demande par le gate de capture `egraph:snapshot` (jeton stub, pas une autorisation). Le JSON versionné (`schema_version: 1`) ne contient que les nœuds référencés par les classes. Avant la première saturation, l'API renvoie `status: waiting` ; au-delà de 2 MiB, `status: too_large`. La limite de 2 MiB porte sur chaque snapshot conservé après sérialisation ; le buffer temporaire d'export n'est pas encore borné par un writer streaming. Chaque capture ajoute actuellement un littéral au Store append-only ; les anciens snapshots ne sont pas récupérés. Un stockage de snapshot remplaçable/borné reste nécessaire.
- Dans le Workbench intégré, `repl-frame.html` arme `egraph:snapshot` à l'abonnement puis `@egraph_arm` avant chaque commande ; `@egraph_snapshot` est en lecture seule ; le REPL diffuse le dernier snapshot du moteur WASM via `BroadcastChannel('heaven-egraph')`; les octets sont lus par les exports WASM `getEGraphSnapshotPtr/Len`, sans passer par le buffer texte de 8 KiB ; `process-frame.html` le consomme. `/api/egraph` reste le fallback pour le moteur natif. Le snapshot décrit une saturation terminée, pas un flux pas-à-pas. Les événements `heaven-swarm` restent des observations locales au navigateur, pas une télémétrie serveur autoritaire.

**Limite de sécurité :** `cap_acquire` crée désormais un handle propre à
l'Engine et `checkCap` vérifie son type et son préfixe de ressource.
Cependant l'acquisition est libre pour tout programme, le scope `any`
bypasse tous les types, les handles ne sont ni linéaires ni révocables et
certaines APIs (`@net_socket`) ne vérifient pas de handle. Le gate
`egraph:snapshot` vérifie donc un handle explicite, mais ne constitue pas
une frontière de sécurité contre du code Heaven arbitraire.
- `/hab/ide` compose désormais l'IDE complet (`ide.html`) : éditeur, REPL, Debug et Observatory ; le renderer Hab natif reste en consolidation.
- `src/vessel/public/dashboard.html` interroge `/telemetry` et affiche les métriques du `expr.Store` réellement sérialisées (`node_count`, `symbol_count`, `approx_bytes`, `hash_map_load`). Cet endpoint historique est non versionné et dépend du `WebBridge` Vessel ; il ne faut pas le confondre avec l'API du serveur HTTP Heaven pur.

- Cycle de vie HTTP : le lancement applicatif natif démarre le serveur Heaven dans un thread dédié ; `--http-serve PORT` isole le serveur. Les sessions REPL batch/CI peuvent définir `HEAVEN_NO_HTTP=1` : elles n'initialisent pas ce runtime HTTP secondaire, afin que la fermeture de stdin termine le processus au lieu de rester bloquée sur un `accept` en attente. Le lancement interactif normal conserve le serveur HTTP.
- `src/vessel/public/debugger-frame.html` est désormais une console de journaux réels reçus via `postMessage`/`BroadcastChannel`. Les faux boutons de pas-à-pas ont été retirés : pile d'appels, variables, breakpoints et contrôle de l'évaluateur ne sont pas encore connectés.
- Le profiler processus dans `src/core/profiler.zig` fournit quelques mesures natives (temps CPU, pic RSS, énergie du domaine matériel si disponible, température sur zone explicitement choisie). Il n'est pas encore exposé comme API de snapshots au Workbench.
- Le `HostSnapshot` Linux annoncé reste à implémenter. Les métriques hôte, processus, acteur, tâche et nœud doivent garder des périmètres distincts.

### Premier lot Observability — état fonctionnel et limites

Le premier lot corrige la fausse impression de mesure créée par des compteurs initialisés à zéro et par un debugger simulé :

| Surface | Donnée réellement consommée | Niveau |
|---|---|---|
| Runtime Observatory | snapshot du REPL WASM via `BroadcastChannel`; GET `/api/egraph` en fallback natif | partiel, capture one-shot ; rétention 2 MiB par snapshot, stockage append-only |
| Dashboard Vessel | GET `/telemetry` : statistiques du Store Core | partiel, API historique non versionnée |
| Événements de preuve | BroadcastChannel local `heaven-swarm` | observation navigateur, non autoritaire |
| Debug console | logs réellement reçus par `postMessage` ou `heaven-debug` | console de logs, pas debugger interactif |
| Mémoire WASM | taille du buffer accessible depuis le parent, sinon indisponible | partiel |
| Process model WASM | `Engine.formatRuntimeStats` via exports WASM `refreshRuntimeStats/getRuntimeStatsPtr/Len`, nombre d'Engine.Process, capacités des mailboxes/traces/liens, tailles/capacités des buffers Store et octets de chaînes internées | partiel, snapshot à l'abonnement et après commande ; buffers Store exacts, allocations internes HashMap/allocateur exclues ; pas CPU/RSS hôte |
| CPU/RSS hôte, allocations, énergie attribuée au processus | aucune API Workbench stable à ce jour | non exposé |

Les champs absents restent affichés comme indisponibles. Le nombre de messages reçu dans un onglet est explicitement local à cet onglet et ne représente pas le total du runtime.

## 3. Architecture de données

Les vues Hab consomment des modèles Heaven versionnés. Elles ne lisent jamais directement `/proc`, `/sys`, les API natives, les structures internes Zig ou le DOM.

Le flux de données cible est :

```text
OS / hardware ─┐
Heaven runtime ├─> Providers ─> Domain events / snapshots
E-Graph engine ┤                         │
Compiler / LSP ┘                         ▼
                                  Heaven application API
                                           │
                                  Hab Model → Update → View
                                           │
                                      Hab renderer
```

### Enveloppe commune

Chaque observation transportée porte :

- `schema_version` ;
- `timestamp_monotonic_ns` (et timestamp civil uniquement pour l'affichage) ;
- `source` et `scope` ;
- `availability` / précision : `measured`, `estimated`, `unavailable` ;
- valeur et unité explicite ;
- identifiant de corrélation ou de séquence quand l'ordre des événements importe.

Un snapshot hôte ne peut pas être présenté comme une mesure de processus. Une mesure de nœud distant doit inclure l'identité du nœud et l'horodatage source. Les valeurs absentes ne sont jamais remplacées par zéro.

### Domaines et périmètres

| Domaine | Identité minimale | Exemples |
|---|---|---|
| Host | host_id | CPU global, mémoire disponible, interfaces, capteurs, énergie du domaine |
| Process | process_id + host_id | CPU time, RSS, durée de vie |
| Actor | actor_id + node_id | mailbox, état, messages, supervision |
| Task | task_id + parent_id | durée, budget, allocations attribuables |
| Node | node_id + cluster_id | disponibilité, charge, latence, liens |
| E-Graph | graph_id + revision | classes, nœuds, unions, règles, saturation |
| Compiler | build_id + phase_id | parse, elaborate, Core, MIR, QBE, WASM, diagnostics |

## 4. Contrat de transport

- Les snapshots complets servent à l'initialisation et à la resynchronisation.
- Les événements incrémentaux servent aux mises à jour à faible latence.
- Chaque flux a une séquence monotone et une révision ; un client détectant un trou demande un snapshot complet.
- Le serveur impose une fréquence maximale et une politique de backpressure. L'interface ne doit pas provoquer une collecte CPU/énergie plus coûteuse que le travail observé.
- Les événements sont typés par domaine. Pas de canal global où des objets non versionnés sont fusionnés à l'aveugle.
- Les API HTTP JSON existantes peuvent servir de premier transport de snapshots. Le streaming (SSE ou WebSocket) sera choisi après vérification des capacités réelles du serveur Heaven ; ne pas présumer qu'il est déjà disponible.
- La reconnexion, l'expiration des sessions et l'autorisation des opérations mutantes sont explicites.

## 5. Règles d'architecture Hab

- Le modèle Hab est la source de vérité de l'écran.
- `update : Model × Msg → Model` reste pur.
- Les effets (HTTP, flux, horloge, commandes IDE) sont déclenchés par une frontière d'effets explicite, puis convertis en messages.
- Les composants de visualisation sont réutilisables et composables : `MetricCard`, `TimeSeries`, `ProcessTable`, `NodeMap`, `ActorInspector`, `EGraphCanvas`, `CompilerPipeline`, `DiagnosticList`.
- Le renderer doit traiter récursivement l'arbre Hab, échapper les textes, valider les attributs et distinguer texte, attribut, propriété et événement. Les chaînes HTML brutes ne deviennent pas le mécanisme normal de composition.
- Les mises à jour ciblées pourront être ajoutées après un renderer correct. Ne pas introduire un Virtual DOM par réflexe ; conserver MVU et mesurer le coût du re-render.
- Le navigateur ne reçoit jamais une capability système brute. Les capacités sont détenues et vérifiées côté serveur/runtime.

## 6. Trajectoire par lots vérifiables

### H0 — Cartographie et vérité d'état
- Inventorier routes, pages, composants, assets, API et tests.
- Corriger les écarts entre docs, routes réellement servies et capacités du renderer.
- Critère : chaque entrée du Workbench est étiquetée `implemented`, `partial` ou `planned`, avec un test ou un pointeur de code.

### H1 — Renderer Hab générique
- [premier incrément] Parcours récursif des nœuds/feuilles dans `hab_runtime.js`, création DOM sans `innerHTML`, texte inséré via `createTextNode`, tags contrôlés par allowlist.
- [tests Heaven] `tests/hab/render_basic.hvn` couvre maintenant les primitives de parcours des listes d'enfants.
- Restent à faire : tests navigateur automatisés, arbre profond, texte contenant `<>&`, attributs/propriétés validés, événements déclaratifs et nœuds inconnus.
- Critère : IDE/REPL/Dashboard peuvent utiliser le renderer Hab sans écrire du HTML brut pour leur structure.

### H2 — API snapshots stable
- [partiel] Le Runtime Observatory consomme le snapshot WASM via BroadcastChannel et le fallback natif `/api/egraph`. Le schéma E-Graph possède `schema_version: 1`, mais ne partage pas encore l'enveloppe commune des providers.
- [partiel] `/telemetry` expose les statistiques du Store via Vessel, mais reste distinct du serveur HTTP Heaven pur.
- Définir les schémas versionnés pour E-Graph, runtime, host et compiler.
- Brancher ensuite les snapshots HTTP déjà réalisables.
- Tests de sérialisation, version inconnue, champ absent, séquence et reprise.
- Critère : aucune vue ne dépend d'un layout Zig interne ou d'un BroadcastChannel ad hoc.

### H3 — E-Graph Studio
- [première vue interactive] Le REPL WASM arme `@egraph_arm`, `SimplifyEngine` capture le graphe saturé, les exports `getEGraphSnapshotPtr/Len` le rendent accessible sans buffer texte, et `BroadcastChannel` le transmet à l'Observatory.
- Le panneau rend un graphe biparti réel classes ↔ nœuds membres ; filtre par identifiant/tag/symbole, sélection d'une classe, liste des membres et des preuves de fusion dont les extrémités appartiennent à cette classe.
- Le rendu est borné à 60 classes et 120 nœuds membres visibles ; le détail d'une classe liste au plus 100 membres et 40 preuves. Il n'invente aucune arête d'opérande absente du snapshot.
- Restent à faire : relations d'opérandes, noms des règles et provenance formelle, révisions/temps, comparaison temporelle et interaction complète avec l'extracteur.
- Critère : le graphe affiché correspond à une révision réelle, avec gestion des snapshots obsolètes.

### H4 — Runtime Observatory
- [partiel] L'Observatory affiche les cardinalités et une vue de membership classes/nœuds issue du snapshot réel ; les événements de preuve restent locaux au navigateur.
- Ajouter le `HostSnapshot` Linux, puis les snapshots processus et acteurs.
- Distinguer host/process/actor/task/node dans le modèle.
- Visualiser les nœuds, processus, mailboxes, tâches, ressources et événements de supervision.
- Critère : chaque nombre affiche unité, portée, source et disponibilité ; aucun compteur simulé n'est affiché comme mesure réelle.

### H5 — IDE intégré
- [partiel] L'IDE actuel compose des iframes editor/REPL/debug/process. La console de logs est réelle mais le debugger interactif n'est pas connecté.
- Remplacer progressivement les iframes et ponts ad hoc par une application Hab composable.
- Relier fichiers/projets, LSP, diagnostics, tests, exécution, preuves et debugger via API versionnées.
- Critère : un cycle edit → check → run/test → diagnostics est piloté par Hab et testé de bout en bout.

### H6 — Distribution et contrôle
- Flux d'événements avec backpressure, reconnexion et snapshots de reprise.
- Inspection multi-nœuds et budgets de ressources.
- Critère : les mesures et commandes distantes restent authentifiées, autorisées, corrélées et observables.

## 7. Priorisation et discipline

Le Workbench doit renforcer le langage et son runtime. Priorité aux intégrations qui fournissent un consommateur réel à une API Heaven, améliorent le self-hosting, rendent les optimisations vérifiables ou exposent les comportements du runtime.

Ne pas :
- créer une deuxième implémentation de monitoring dans le navigateur ;
- confondre compteurs WASM, compteurs runtime et métriques de l'hôte ;
- construire une API abstraite sans écran ou outil consommateur ;
- annoncer une fonctionnalité à partir d'une maquette, d'une page statique ou d'un stub ;
- ajouter une couche de transport avant d'avoir choisi et testé un premier consommateur.

Chaque lot modifie code + tests + documentation quand il change le comportement. Les commits doivent être petits et cohérents ; une CI non verte ou non exécutée reste explicitement signalée.
