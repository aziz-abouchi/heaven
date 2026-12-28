# Hab Web Components — contrat du framework navigateur

**Statut :** décision d'architecture et premier adaptateur expérimental. Ce document ne signifie pas que les applications Hab existantes ont déjà été migrées.

## Décision

Hab adopte les standards Web Components comme frontière native de composants dans le navigateur : Custom Elements, Shadow DOM, slots et Custom Events. Le modèle applicatif, les types, les transitions, les effets et la logique métier restent exprimés en Heaven.

Les Web Components ne remplacent donc ni `hab/component.hvn` ni le modèle MVU. Ils sont la représentation navigateur d'un composant Hab, pas la définition de sa sémantique.

## Répartition des responsabilités

| Couche | Responsabilité |
|---|---|
| Heaven / Hab | Model, Update, View, messages, effets, types et composition |
| Hab renderer | Validation de l'arbre, création DOM, propriétés, attributs et événements |
| Web Components adapter | Cycle de vie, Custom Elements, Shadow DOM, slots et événements DOM |
| Navigateur | DOM, CSS, Fetch, Streams, stockage et APIs natives |

Le runtime initial se trouve dans `hab/runtime/web_components.js`. Il expose `window.habComponents` : `HabElement`, `define`, `create`, `get` et `names`. Les sous-classes retournent un `Node` depuis `render()` ; elles ne retournent jamais de chaîne HTML.

## Contrats

1. **Custom Elements** : noms minuscules avec tiret, enregistrement unique, classes dérivées de `HabElement`.
2. **Shadow DOM** : mode fermé ou ouvert sera une décision par composant ; le premier adaptateur utilise `open` pour faciliter l'inspection Hab. L'isolation n'est pas une frontière de sécurité.
3. **Composition** : les enfants sont des nœuds DOM ; les slots natifs assurent la projection de contenu.
4. **Réactivité** : `requestUpdate()` regroupe les invalidations dans une microtask. Le modèle Heaven reste la source de vérité ; l'adaptateur ne crée pas une seconde source d'état.
5. **Propriétés et attributs** : les propriétés portent les valeurs structurées. Les attributs observés sont des entrées sérialisables et doivent être validés/convertis par le composant.
6. **Événements** : `emit(type, detail)` produit des Custom Events bubbling et composed. Les noms et payloads sont des contrats versionnés ; les événements ne confèrent aucune capability.
7. **Cycle de vie** : les abonnements, observers, timers et flux doivent être libérés dans `onDisconnect()`. Une reconnexion doit pouvoir réinstaller proprement les ressources.
8. **Sécurité DOM** : pas de `innerHTML`, `outerHTML` ou `srcdoc` comme API de composition. Texte par `createTextNode` / `textContent` ; attributs selon allowlists et politiques URL/style dédiées. Les bindings URL de `href`, `src`, `action`, `formaction`, `poster`, `cite` et des attributs URL historiques (`data`, `codebase`, `manifest`, `profile`, `longdesc`, `usemap`, `background`) refusent les schémas actifs (`javascript:`, `data:` et autres schémas non autorisés) ; les liens acceptent HTTP(S), `mailto:` et `tel:`, les autres sinks URL HTTP(S) seulement. Les attributs multi-URL `srcset`, `archive` et `ping` sont refusés tant qu'un parseur dédié ne peut pas valider chaque entrée. Les URLs relatives sont résolues contre `document.baseURI`. Cette politique initiale est volontairement restrictive ; les URLs blob/data devront passer par un type sûr explicite.
9. **SSR et hydratation** : non fournis par cette première tranche. Ils devront réutiliser les mêmes contrats de propriétés et de rendu.
10. **Interopérabilité** : un Custom Element tiers peut être intégré par wrapper, sans exposer de capability serveur et sans prétendre qu'il est typé Heaven.

## Pourquoi pas un Virtual DOM imposé ?

Le navigateur fournit déjà un modèle d'éléments, de sous-arbres et de cycle de vie. Hab commence donc avec des mises à jour DOM ciblées et une invalidation groupée. Un diff d'arbre, un renderer incrémental ou un scheduler de rendu ne seront ajoutés que si les mesures démontrent un bénéfice sur des écrans représentatifs.

## Trajectoire

- **H1a, adaptateur natif** : première base `HabElement`, registre, propriétés, événements et cycle de vie ; test Node avec DOM simulé ajouté.
- **H1b, renderer Heaven** : parcours récursif du sous-ensemble arbre/feuille vers DOM natif, limites de profondeur/nœuds, allowlist HTML et admission des Custom Elements Hab enregistrés. Restent les attributs, propriétés, URLs, styles, événements déclaratifs, accessibilité et tests navigateur automatisés.
- **H1c, composants standards** : `hab-button`, `hab-panel`, `hab-tabs`, `hab-tree`, `hab-code-editor` et composants de métriques.
- **H2, intégration Workbench** : remplacer progressivement les iframes et scripts spécifiques par des composants composables.
- **H3, SSR/hydratation et accessibilité** : rendu serveur, reprise côté navigateur, clavier, focus, ARIA et tests multi-navigateurs.

Chaque étape doit être mesurée, testée et documentée. Le runtime WASM actuel reste un moteur d'exécution de logique Heaven ; il ne devient pas un runtime DOM implicite.


## Observabilité de l'interopérabilité et de la BCE

Hab doit pouvoir présenter les rapports de compilation inter-backends sans devenir l'autorité qui les certifie. La vue cible comprend :

- matrice capacités × backends avec mode de fourniture et fidélité séparés ;
- graphe des providers et primitives requises ;
- explication du choix du planner et des alternatives rejetées ;
- écarts de round-trip, éléments opaques importés et provenance ;
- coûts estimés et mesurés, avec disponibilité et précision des métriques ;
- état des tests, validations différentielles et preuves indépendantes.

Les données doivent provenir des manifests et événements versionnés de Heaven/River. Une valeur inconnue n'est pas affichée comme zéro ; une capacité déclarée ne doit pas être présentée comme testée ou prouvée. Le rendu Hab reste un consommateur de rapports, pas un deuxième registre de providers.
