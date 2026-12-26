# Hab Workbench — architecture et trajectoire d'intégration

**Date** : 2026-12-25  
**Statut** : décision d'architecture et plan incrémental. Les briques listées ci-dessous existent à des degrés différents ; ce document ne les déclare pas intégrées.

## 1. Positionnement

Hab est le framework Web natif de Heaven. Il doit devenir l'environnement de travail intégré du langage, et non une collection de pages indépendantes ou un simple habillage HTML.

Le Workbench Hab rassemble quatre surfaces cohérentes :

1. **IDE** : édition, navigation, diagnostics, compilation, tests, preuves et débogage.
2. **E-Graph Studio** : exploration des classes d'équivalence, nœuds, unions, règles, saturation et extraction.
3. **Runtime Observatory** : processus/acteurs, tâches, files, nœuds distribués, messages et ressources.
4. **REPL & Projects** : évaluation interactive, modules, fichiers, sessions et historique.

Une application peut composer plusieurs surfaces. Le dashboard général est une vue de synthèse, pas un deuxième système de monitoring.

## 2. Décision de plateforme navigateur

Hab utilise les Web Components comme frontière native d'intégration navigateur : Custom Elements, Shadow DOM, slots et Custom Events. Le modèle MVU et les composants métier restent définis en Heaven. L'adaptateur expérimental est `hab/runtime/web_components.js`, décrit dans `docs/spec/_hab_web_components.md`. Le renderer récursif construit maintenant des nœuds DOM sans `innerHTML`, et accepte les Custom Elements Hab enregistrés. Les iframes du Workbench ne sont pas encore remplacées.

## 3. État observé dans le dépôt au 2026-12-25

### Hab et IDE

- `hab/component.hvn` fournit le noyau de composants et les transitions MVU.
- `hab/app.hvn` compose les composants enfants et leurs ticks.
- `hab/apps/ide_trees.hvn` construit les pages IDE, REPL, Dashboard et Docs.
- Ces pages délèguent encore l'éditeur et le dashboard à des iframes HTML.
- `hab/runtime/hab_runtime.js` embarque un prelude, initialise le WASM et parcourt récursivement l'arbre Hab dans un sous-ensemble borné. Les feuilles deviennent des nœuds texte ; les tags natifs passent par une allowlist ; les tags `hab-*` doivent être enregistrés dans `window.habComponents`. Les limites de profondeur et de nombre de nœuds sont explicites. Le clic du bouton compteur reste une action de démonstration ; les attributs, propriétés et événements déclaratifs typés ne sont pas encore raccordés. Le fichier servi reste synchronisé avec `src/vessel/public/hab/runtime/hab_runtime.js`.
- `src/vessel/public/editor-frame.html` fournit l'éditeur actuel, mais son implémentation est encore principalement DOM/JavaScript.
- `src/vessel/public/debugger-frame.html` reste un visualiseur de logs borné ; les commandes Step/Continue sont désactivées tant qu'aucun protocole d'exécution pas-à-pas n'est connecté. La pile d'appels et les variables ne sont pas simulées.

### Runtime navigateur et renderer

- Le runtime WASM vérifie désormais la présence des exports requis et contrôle les plages mémoire avant toute lecture/écriture depuis JavaScript. Le prelude échoue explicitement si une définition manque, les résultats entiers sont validés strictement et les noms d'applications/tags HTML sont bornés.
- Ces contrôles bornent les accès du pont navigateur ; ils ne constituent ni un sandbox complet du code Heaven, ni un renderer Hab générique.
- Le renderer récursif est maintenant présent pour les nœuds/feuilles du sous-ensemble : les textes sont créés par `createTextNode`, le DOM est remplacé par `replaceChildren`, sans parser HTML. Les tests Node contrôlent les invariants du runtime et des Web Components ; le smoke navigateur reste manuel. Les attributs/propriétés/événements déclaratifs et une politique URL/style complète restent à faire.
- `hab/render/html.hvn` contient déjà un catamorphisme récursif sur `Tree`, mais il produit une chaîne HTML par concaténation directe des tags et payloads : aucun échappement des textes ni validation des attributs n'est appliqué. Le runtime navigateur ne l'appelle pas ; il ne faut donc pas confondre ce module existant avec un renderer DOM intégré ou sûr. Ne pas brancher sa sortie sur `innerHTML` avant d'avoir défini et testé un encodage contextuel strict. H1 doit réutiliser le parcours d'arbre, mais construire les éléments et nœuds texte via les API DOM sûres.

### E-Graph

- `src/inference/eqsat/egraph_viz.zig` exporte un graphe en JSON pour un visualiseur D3.
- `core/http_server.hvn` expose déjà un endpoint `/api/egraph` via `@egraph_snapshot`.
- La documentation et le livre référencent une application E-Graph dédiée.
- Il reste à relier le flux de données réel, l'export, le transport et une vue Hab cohérente ; l'existence de l'exporteur ne prouve pas que le parcours complet est intégré.

### Processus et nœuds

- `src/vessel/public/process-frame.html` écoute des BroadcastChannels navigateur et affiche des compteurs WASM et des événements de preuve.
- Le panneau processus initialise les compteurs à indisponible (`—`), valide les compteurs reçus avant affichage et ne présente pas le nombre de pairs comme nul : le flux actuel ne publie pas cette mesure.
- Les événements de preuve du panneau processus sont désormais construits avec les API DOM et `textContent` : les données de `BroadcastChannel` restent non fiables et ne sont jamais interprétées comme du HTML.
- Le dashboard affiche une valeur indisponible (`—`) tant qu'aucune mesure valide n'a été reçue. Son flux reste `BroadcastChannel` uniquement : il n'interroge pas encore `/telemetry`, et l'absence de message n'est pas assimilée à zéro.
- Ces compteurs ne constituent pas une télémétrie système complète, ni un inventaire autoritaire des acteurs/nœuds.
- Le profiler processus dans `src/core/profiler.zig` fournit déjà quelques mesures, avec indisponibilité explicite pour les mesures absentes.
- Le `HostSnapshot` Linux annoncé reste à implémenter. Les métriques hôte, processus, acteur, tâche et nœud doivent garder des périmètres distincts.

## 4. Architecture de données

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

## 5. Contrat de transport

- Les snapshots complets servent à l'initialisation et à la resynchronisation.
- Les événements incrémentaux servent aux mises à jour à faible latence.
- Chaque flux a une séquence monotone et une révision ; un client détectant un trou demande un snapshot complet.
- Le serveur impose une fréquence maximale et une politique de backpressure. L'interface ne doit pas provoquer une collecte CPU/énergie plus coûteuse que le travail observé.
- Les événements sont typés par domaine. Pas de canal global où des objets non versionnés sont fusionnés à l'aveugle.
- Les API HTTP JSON existantes peuvent servir de premier transport de snapshots. Le streaming (SSE ou WebSocket) sera choisi après vérification des capacités réelles du serveur Heaven ; ne pas présumer qu'il est déjà disponible.
- La reconnexion, l'expiration des sessions et l'autorisation des opérations mutantes sont explicites.

## 6. Règles d'architecture Hab

- Le modèle Hab est la source de vérité de l'écran.
- `update : Model × Msg → Model` reste pur.
- Les effets (HTTP, flux, horloge, commandes IDE) sont déclenchés par une frontière d'effets explicite, puis convertis en messages.
- Les composants de visualisation sont réutilisables et composables : `MetricCard`, `TimeSeries`, `ProcessTable`, `NodeMap`, `ActorInspector`, `EGraphCanvas`, `CompilerPipeline`, `DiagnosticList`.
- Le renderer doit traiter récursivement l'arbre Hab, échapper les textes, valider les attributs et distinguer texte, attribut, propriété et événement. Les chaînes HTML brutes ne deviennent pas le mécanisme normal de composition.
- Les mises à jour ciblées pourront être ajoutées après un renderer correct. Ne pas introduire un Virtual DOM par réflexe ; conserver MVU et mesurer le coût du re-render.
- Le navigateur ne reçoit jamais une capability système brute. Les capacités sont détenues et vérifiées côté serveur/runtime.

## 7. Trajectoire par lots vérifiables

### H0 — Cartographie et vérité d'état
- Inventorier routes, pages, composants, assets, API et tests.
- Corriger les écarts entre docs, routes réellement servies et capacités du renderer.
- Critère : chaque entrée du Workbench est étiquetée `implemented`, `partial` ou `planned`, avec un test ou un pointeur de code.

### H1 — Renderer Hab générique
- Rendre récursivement les nœuds et feuilles.
- Échapper les textes et valider les tags/attributs.
- Tests : arbre profond, liste vide/non vide, texte contenant `<>&`, attributs, nœuds inconnus.
- Critère : IDE/REPL/Dashboard peuvent utiliser le renderer Hab sans écrire du HTML brut pour leur structure.

### H2 — API snapshots stable
- Définir les schémas versionnés pour E-Graph, runtime, host et compiler.
- Brancher d'abord les snapshots HTTP déjà réalisables.
- Tests de sérialisation, version inconnue, champ absent, séquence et reprise.
- Critère : aucune vue ne dépend d'un layout Zig interne ou d'un BroadcastChannel ad hoc.

### H3 — E-Graph Studio
- Relier `@egraph_snapshot` et `egraph_viz.zig` à un modèle de graphe versionné.
- Visualiser classes, nœuds, unions, règles et évolution de saturation.
- Sélection d'une classe → inspection des expressions et provenance.
- Critère : le graphe affiché correspond à une révision réelle, avec gestion des snapshots obsolètes.

### H4 — Runtime Observatory
- Ajouter le `HostSnapshot` Linux, puis les snapshots processus et acteurs.
- Distinguer host/process/actor/task/node dans le modèle.
- Visualiser les nœuds, processus, mailboxes, tâches, ressources et événements de supervision.
- Critère : chaque nombre affiche unité, portée, source et disponibilité ; aucun compteur simulé n'est affiché comme mesure réelle.

### H5 — IDE intégré
- Remplacer progressivement les iframes et ponts ad hoc par une application Hab composable.
- Relier fichiers/projets, LSP, diagnostics, tests, exécution, preuves et debugger via API versionnées.
- Critère : un cycle edit → check → run/test → diagnostics est piloté par Hab et testé de bout en bout.

### H6 — Distribution et contrôle
- Flux d'événements avec backpressure, reconnexion et snapshots de reprise.
- Inspection multi-nœuds et budgets de ressources.
- Critère : les mesures et commandes distantes restent authentifiées, autorisées, corrélées et observables.

## 8. Priorisation et discipline

Le Workbench doit renforcer le langage et son runtime. Priorité aux intégrations qui fournissent un consommateur réel à une API Heaven, améliorent le self-hosting, rendent les optimisations vérifiables ou exposent les comportements du runtime.

Ne pas :
- créer une deuxième implémentation de monitoring dans le navigateur ;
- confondre compteurs WASM, compteurs runtime et métriques de l'hôte ;
- construire une API abstraite sans écran ou outil consommateur ;
- annoncer une fonctionnalité à partir d'une maquette, d'une page statique ou d'un stub ;
- ajouter une couche de transport avant d'avoir choisi et testé un premier consommateur.

Chaque lot modifie code + tests + documentation quand il change le comportement. Les commits doivent être petits et cohérents ; une CI non verte ou non exécutée reste explicitement signalée.
