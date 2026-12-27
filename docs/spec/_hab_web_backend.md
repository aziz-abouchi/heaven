# Hab Web Target: Hab framework et backend de Heaven

**Date :** 2026-12-27  
**Statut :** décision d'architecture proposée, contrat cible spécifié ; backend non implémenté et non enregistré dans le sélecteur de production.

## 1. Décision

Hab a deux rôles complémentaires :

1. **Hab framework web** : bibliothèque/framework applicatif qui fournit composants, composition, DOM, Web Components, routage, formulaires, navigation, intégration navigateur et moteur réactif.
2. **Hab Web Target** : backend de compilation de Heaven qui projette les programmes Heaven vers les environnements web.

Le backend Hab ne remplace pas le framework Hab. Il est une cible qui peut compiler Hab lui-même, les applications qui l'utilisent et des programmes Heaven qui ciblent le Web sans dépendre de l'ensemble du framework.

Le terme *Hab* désigne donc l'écosystème web ; le nom de cible canonique dans le compilateur sera `hab_web` afin d'éviter l'ambiguïté avec le framework. `javascript` reste une cible générique de langage/runtime et ne doit pas être renommée implicitement en Hab.

## 2. Position dans la famille des backends

| Cible | Contrat principal | Usage |
|---|---|---|
| `qbe` | code natif via QBE | exécution native / bootstrap |
| `wasi_component` | WIT + Canonical ABI + WASI | composants portables côté système/serveur |
| `beam` | modules et conventions BEAM/OTP | processus, supervision, distribution |
| `jvm` | bytecode et interop JVM | écosystème Java |
| `javascript` | projection JS générique | interop JS et environnements JS |
| `hab_web` | application web Heaven avec runtime et manifeste Hab | navigateur, PWA, composants web |
| `llvm` | IR/objet natif | cibles natives optimisées |

`hab_web` devra mutualiser l'émetteur JavaScript générique lorsqu'il existera, mais ajoute dans tous les cas un contrat de produit : résolution des modules, graphe d'assets, chargement du runtime Hab, génération de bindings, métadonnées de composants, ressources statiques, source maps/provenance, et éventuellement manifeste de déploiement. **État du dépôt au 2026-12-27 : aucun émetteur JavaScript générique depuis MIR typée n'est démontré.** La mutualisation est donc une contrainte d'architecture future, pas une dépendance disponible. L'ordre d'implémentation est : (1) définir et tester la projection typed MIR -> JS ESM générique ; (2) isoler son émetteur ; (3) construire `hab_web` autour de cet émetteur et du packaging web. Il ne faut ni inventer un backend existant ni dupliquer prématurément un générateur.

## 3. Architecture en couches

    Heaven source
      -> Core / typed MIR
      -> Web capability & effect analysis
      -> Hab Web lowering
      -> JavaScript modules + assets + component metadata
      -> Hab runtime + browser platform
      -> Browser

Le backend consomme une représentation typée et validée. Il ne doit pas parser une seconde fois la syntaxe source ni déduire les effets depuis le code généré.

Séparation des responsabilités :

- **Heaven frontend** : types, QTT, effets, ownership, contrats et provenance.
- **Web lowering** : représentation des fonctions, closures, records, variants, événements, continuations et cellules.
- **JS emitter** : émission JS optimisée, réutilisable par d'autres cibles.
- **Hab runtime** : scheduler réactif local, scopes, adaptateurs DOM, Web Components et intégration des capacités du navigateur.
- **Hab framework** : composants, routing, forms, data loading, navigation, SSR/hydratation éventuels et outils.
- **Browser host** : APIs natives, permissions, CSP, stockage, réseau, workers et cycle de vie de page.

## 4. Contrat de compilation

Le backend `hab_web` doit pouvoir produire des profils distincts :

- `module` : modules JS + manifeste de dépendances ;
- `application` : point d'entrée, graphe de modules et assets ;
- `component` : Custom Element + métadonnées typées ;
- `library` : package réutilisable sans bootstrap applicatif ;
- `worker` : entrée dédiée Web Worker ou Service Worker, selon capacités disponibles.

Chaque artefact doit déclarer sa cible d'exécution, ses imports/exports, ses capacités requises, ses effets, ses ressources, ses versions ABI/runtime et sa provenance. La sortie ne doit pas inclure implicitement un serveur, un accès réseau ou une permission du navigateur.

### Artefacts minimaux

- modules JavaScript ESM ;
- manifeste JSON déterministe ;
- CSS et ressources référencées, sans injection HTML arbitraire ;
- métadonnées Heaven de types, effets, ownership et source maps ;
- bindings de composants lorsque le programme expose un composant Hab ;
- rapport de capacités et avertissements de fidélité.

Le bundling/minification doit rester optionnel et séparable de l'émission sémantique. Les builds de développement préservent les noms et la provenance ; les builds de production peuvent minifier sans perdre les cartes de correspondance.

## 5. Modèle réactif

Le backend ne doit pas assimiler toute réactivité à des appels opaques à setState.

Il abaisse les abstractions réactives typées vers un graphe explicite :

- cellules mutables contrôlées et cellules logiques monotones ne sont pas confondues ;
- propagateurs monotones et calculs dérivés ont des contrats distincts ;
- les transactions délimitent les epochs et garantissent l'observation cohérente ;
- les effets DOM sont des sinks et ne s'exécutent qu'après stabilisation du graphe ;
- les scopes QTT gouvernent la durée de vie des abonnements et listeners ;
- les dépendances dynamiques sont réconciliées à chaque exécution ;
- l'égalité d'un nœud dérivé peut supprimer les invalidations aval ;
- les cycles non monotones doivent être détectés/refusés ou résolus par une politique explicite.

Le runtime Hab peut implémenter l'exécution fine-grain des cellules et propagateurs ; le backend compile les primitives et contrats Heaven vers ce runtime. Le code généré ne doit pas recréer une seconde source de vérité.

## 6. Web Components

Hab conserve les Web Components comme frontière d'intégration native : Custom Elements, Shadow DOM, slots et Custom Events.

Le backend `hab_web` doit pouvoir générer les métadonnées nécessaires aux propriétés, attributs observés, événements, slots, types et lifecycle. L'adaptateur Web Components reste facultatif : une application peut cibler directement le DOM ou les APIs web.

Le cycle de vie doit être relié aux scopes : création/connexion installe les ressources ; déconnexion les annule et les libère ; reconnexion réinstalle proprement. Une mutation scalaire doit pouvoir mettre à jour un sink DOM sans remplacer tout le ShadowRoot.

## 7. Correspondance avec les APIs du navigateur

Les APIs du navigateur sont des capacités hôtes, pas des primitives magiques du langage.

| Domaine | Contrat Heaven | Projection web |
|---|---|---|
| DOM | capability dom + effets | DOM APIs typées |
| Fetch | capability network.fetch | Fetch API, soumise à CORS/CSP et permissions |
| Storage | storage.local/session | APIs disponibles et politique de quota |
| Timers | horloge/timer explicite | timers navigateur, throttling documenté |
| Workers | spawn/communication bornés | Worker/MessageChannel |
| Streams | flux typés/backpressure | Web Streams API si équivalente |
| Crypto | capability crypto | Web Crypto API |
| Files | handles et autorisations | File System Access ou input file selon support |

Le backend doit distinguer :
1. capacité sémantique Heaven ;
2. disponibilité technique de l'API sur la cible ;
3. autorisation réellement accordée par l'utilisateur/l'hôte ;
4. fidélité de la projection.

Une API absente ou non autorisée produit un diagnostic explicite ou un résultat typé d'indisponibilité, jamais un fallback silencieux qui élargit les privilèges.

## 8. SSR, hydratation et rendu serveur

SSR n'est pas requis pour le premier jalon. Il doit être un profil distinct, pas une hypothèse du backend navigateur.

Une future cible ou un profil SSR de `hab_web` devra préciser :
- environnement serveur et capacités accessibles ;
- sérialisation des données et limites de confiance ;
- déterminisme entre rendu serveur et client ;
- identité des nœuds/hydratation ;
- séparation des effets serveur et navigateur ;
- protection contre XSS et injection ;
- stratégie de streaming et annulation.

L'hydratation ne doit pas exécuter deux fois les effets métier ni dupliquer les abonnements.

## 9. Interopérabilité et round-trip

Le contrat est bidirectionnel :

- Heaven -> `hab_web` : émission d'artefacts web avec manifeste de provenance ;
- JS/TS -> Heaven : import des signatures déclarées, types externes, effets inconnus et capacités ;
- Hab components -> Heaven : import des contrats de Custom Elements tiers ;
- Heaven components -> Hab : export de métadonnées de composants.

Chaque conversion indique `Exact`, `Normalized`, `Partial` ou `Lossy`. Les types JS non déclarés restent `Foreign/Unknown`, jamais promus automatiquement en types Heaven sûrs. Les fonctions externes sans contrat d'effets sont considérées comme ayant des effets inconnus.

Les source maps ne suffisent pas à garantir un round-trip sémantique : il faut conserver types, effets, ownership, noms, origine et informations non représentables dans un manifeste latéral versionné.

## 10. Sécurité

- Pas d'évaluation dynamique implicite (`eval`, `Function`) dans le runtime généré.
- Pas de `innerHTML`/`outerHTML` pour construire l'UI.
- Échappement contextuel et APIs DOM sûres.
- CSP compatible, sans exiger `unsafe-eval`.
- Imports externes explicitement déclarés et versionnés.
- Capacités minimales, aucune permission implicite.
- URLs, navigation, stockage, workers et réseau validés au niveau de leur contrat.
- Provenance des assets et dépendances conservée dans le manifeste.
- Les composants tiers sont des frontières non fiables par défaut.

## 11. Jalons et critères d'acceptation

### HWT-0 : contrat et manifeste
- schéma JSON Schema 2020-12 versionné : [hab-web-manifest-v1.schema.json](./schemas/hab-web-manifest-v1.schema.json) ;
- exemple illustratif : [hab-web-manifest-v1.json](./examples/hab-web-manifest-v1.json) ;
- profils `module`, `application`, `component`, `library` et `worker` ;
- inventaire explicite des capacités, effets, imports externes, versions d'ABI et fidélités ;
- manifeste déterministe, sans horodatage ni chemin absolu implicite ;
- aucun code généré requis.

Le schéma contrôle la forme et les types. Un validateur sémantique complémentaire doit également vérifier : unicité des chemins d'artefacts ; présence de `entry` dans `modules` ; résolution des imports locaux ; existence des modules référencés par les composants et source maps ; cohérence entre capacités et effets ; absence de chemins absolus, de traversée `..` et d'imports externes dépourvus d'intégrité. JSON Schema seul ne prouve ni l'existence des fichiers ni l'intégrité de leur contenu. Les empreintes SHA-256 sont recalculées sur les octets livrés. Le smoke test de contrat `tests/hab_web_manifest_contract.js` vérifie le fixture, les chemins, les imports, les références de composants et les empreintes déclarées ; il ne remplace pas un validateur JSON Schema complet ni la vérification cryptographique des artefacts.

### HWT-1 : émission JavaScript
- typed MIR -> ESM ;
- petits programmes déterministes ;
- tests différentiels interpreter/MIR/JS ;
- aucune perte silencieuse sur les types ou effets supportés.

### HWT-2 : runtime et Web Components
- import du runtime Hab ;
- génération d'un Custom Element typé ;
- propriétés, événements et lifecycle ;
- mises à jour réactives fines sans remplacement global du ShadowRoot.

### HWT-3 : application web
- graphe d'assets, CSS, routes et formulaires ;
- build reproductible ;
- tests navigateur Chromium, Firefox et WebKit ;
- CSP et tests de sécurité.

### HWT-4 : workers, streams et capacités
- Workers, Web Streams, annulation, backpressure ;
- budgets et observabilité ;
- matrice de compatibilité navigateur.

### HWT-5 : SSR/hydratation optionnels
- uniquement après preuve de déterminisme et de sécurité.

Aucun jalon n'est considéré atteint sur la seule base de fichiers générés : il faut exécution réelle dans les navigateurs cibles et tests des frontières d'effets/capacités.

## 12. État réel et limites

À la date de cette décision :
- le dépôt possède un émetteur WASM/WAT expérimental et un backend QBE ;
- un runtime Hab/JavaScript et un adaptateur Web Components existent à des niveaux expérimentaux ;
- un moteur réactif Hab en bootstrap est en cours de développement sur une branche dédiée ;
- aucun backend `hab_web` complet, sélectionné par le compilateur et validé par exécution navigateur, n'est démontré ;
- aucun SSR/hydratation de production n'est démontré.

La présente spécification est une décision de conception, pas une déclaration de fonctionnalité livrée.

## 13. Décisions de conception à conserver

1. Hab framework et Hab Web Target partagent les mêmes contrats mais restent des couches distinctes.
2. `hab_web` est une cible de premier ordre, pas un alias de `javascript`.
3. L'émission JS est mutualisée ; le packaging web et les contrats Hab sont spécifiques.
4. Le navigateur conserve l'autorité sur les APIs et permissions.
5. Le backend ne requiert pas le framework Hab pour compiler un programme web simple.
6. Hab framework peut être compilé par `hab_web`.
7. Le modèle cellules/propagateurs Heaven est partagé avec Hab par ABI/runtime typés, sans fusionner les sémantiques des cellules monotones et des signaux mutables.
