# Hab — audit de livrabilité et trajectoire production

**Date :** 2026-12-27  
**Statut :** audit documentaire fondé sur les sources du dépôt consultées à cette date. Ce document ne constitue ni une certification de sécurité ni une validation d'exécution en navigateur.

**Addendum de revalidation — 2026-12-30 :** le code actuel comprend un renderer DOM récursif borné dans `hab/runtime/hab_runtime.js` (`SAFE_TAGS`, Custom Elements enregistrés, budgets `MAX_TREE_DEPTH` / `MAX_TREE_NODES`, remplacement de la racine). Les tests `tests/hab_runtime_error_detection.js` vérifient ces garde-fous et la parité des copies servies par Vessel. Le runtime réactif `hab/runtime/reactive.js` est présent sur `main` (travail intégré via #269, puis Behavior/Event via #286). Ces éléments corrigent le constat initial « renderer DOM sûr à établir » : un prototype borné existe, mais il ne constitue toujours pas une chaîne de compilation d'applications depuis MIR ni un renderer incrémental prêt pour la production.

## Verdict exécutif

Hab possède déjà plusieurs briques réelles : noyau MVU pur, représentation d'arbre, renderer HTML historique, routeur minimal, intégration WASM navigateur, adaptateur Custom Elements/Shadow DOM, propriétés réactives typées et tests de contrat JavaScript. Cela suffit pour des démonstrateurs et des applications expérimentales contrôlées. Le nouveau prototype de cellules et bindings réactifs améliore le modèle d'exécution, mais ne change pas le verdict de livrabilité.

**Hab n'est pas encore qualifiable de suite web prête pour la production.** Les sources consultées ne démontrent pas un parcours complet et reproductible de développement, test navigateur, build, déploiement, sécurisation et exploitation d'une application. L'écart n'est pas un manque de Virtual DOM : il concerne les contrats applicatifs, le runtime, les tests de bout en bout et l'exploitation.

## Inventaire factuel

| Domaine | État observé | Limite déterminante |
|---|---|---|
| Modèle applicatif | MVU pur dans `hab/component.hvn` : init/update/view, messages, arbre pur | Le raccordement au runtime acteur et au cycle de vie navigateur n'est pas démontré de bout en bout |
| Composition | `hab/app.hvn`, composants et supervision/acteurs | Pas de preuve d'une application complète assemblée, routée et déployée |
| Routage | `hab/web/router.hvn` et tests hit/miss | Correspondance exacte de chemins, pas de paramètres, layouts imbriqués, guards, historique, chargement différé ni navigation testée |
| Rendu | Renderer HTML pur historique + renderer DOM récursif borné dans `hab_runtime.js` | Le renderer HTML par concaténation n'échappe pas le contenu non fiable. Le renderer DOM applique une allowlist de tags, accepte les Custom Elements enregistrés et borne profondeur/nombre de nœuds, mais remplace toute la racine et ne reçoit que le modèle compteur du prototype WASM. |
| Web Components | `HabElement`, Custom Elements, Shadow DOM, propriétés/attributs typés, événements, cycle de vie | Remplacement intégral du ShadowRoot à chaque update ; pas de stratégie d'hydratation/SSR |
| Réactivité | `hab/runtime/reactive.js` est présent sur `main` (travaux intégrés via #269 ; Behavior/Event via #286) : cellules versionnées, Derived, transactions, propagateurs directionnels, scopes et bindings DOM ciblés | Pas de KnowledgeCell multidirectionnelle, provenance/rétractation, enforcement QTT, scheduler River ni tests navigateur réels ; contrats Node/DOM simulé seulement |
| Runtime WASM | Chargement `/heaven.wasm`, vérification des exports et plages mémoire ; évaluation d'un prélude compteur et rendu récursif borné d'un `Tree` | Le chemin `hab_runtime.js` appelle `heavenEvalRaw` dans le moteur WASM : pont vers l'évaluateur, pas exécution d'une application compilée depuis MIR. Le proxy d'import fournit des valeurs de repli génériques ; ABI d'hôtes, capacités et erreurs doivent être explicites |
| Tests | Tests Heaven routeur/rendu ; tests Node du runtime réactif ; contrats JS Web Components, manifeste, parité des copies et erreurs avec DOM simulé | Le DOM simulé ne remplace pas Chromium/Firefox/WebKit ; pas de preuve E2E navigateur du renderer Hab |
| Serveur / API | Des briques HTTP existent dans le dépôt | Pas de contrat Hab complet démontré pour endpoints, sessions, auth, CSRF, limites, streaming et erreurs |
| Accessibilité | Non démontrée par les tests consultés | Clavier, focus, ARIA, lecteurs d'écran et audits automatisés manquants |
| Livraison | Ressources publiques servies par Vessel et artefact WASM | Pipeline reproductible d'application, manifestes, cache, CSP, observabilité et rollback à formaliser |

**Distinction importante :** le runtime navigateur historique Hab est actuellement un client de l'évaluateur Heaven embarqué en WASM. Le futur parcours de production devra compiler les modules d'application vers un artefact autonome (WASM, JavaScript ou autre cible), avec manifeste et ABI déclarée ; il ne doit pas confondre l'évaluation de chaînes à l'exécution avec la compilation de l'application.

## Décisions d'architecture

1. **Web Components natifs restent la frontière de composants.** Custom Elements, Shadow DOM, slots et Custom Events sont la représentation navigateur ; Heaven conserve Model, Update, View, messages, effets et types.
2. **Pas de Virtual DOM obligatoire.** Le renderer actuel construit des nœuds DOM depuis un `Tree` borné et remplace la racine ; les opérations DOM ciblées sont une évolution possible, pas une capacité déjà livrée. Un diff d'arbre ne sera ajouté qu'après mesures sur des applications représentatives.
3. **Séparer les runtimes.** Le moteur WASM exécute la logique Heaven. L'adaptateur navigateur possède DOM, événements, navigation et APIs web. Aucune API DOM implicite dans le cœur WASM.
4. **Capacités explicites.** Réseau, stockage, navigation, workers et accès serveur passent par des interfaces typées et des capabilities accordées par l'hôte. Une capability déclarée ne contourne jamais les permissions du navigateur ou du serveur.
5. **Interopérabilité standard-first.** Fetch, Streams, URL, AbortSignal, Web Components, Service Worker et WASI restent des interfaces hôtes ; Hab ne réimplémente pas leurs mécanismes lorsqu'ils suffisent.
6. **Progressive enhancement.** Une application doit définir son comportement sans JS/WASM lorsque cela est possible, et annoncer explicitement les fonctions qui exigent le runtime.

## Sixième rail : Productisation et exploitation web

Ce rail transverse transforme les briques de Hab en suite web livrable. Il ne doit pas retarder les fondations du langage.

### P0 — Contrat de build et d'application

- Définir un manifeste d'application versionné : routes, composants, assets, points d'entrée, capacités requises, cibles et budgets.
- Fournir une commande unique de build reproductible : validation, compilation Heaven, émission WASM, génération assets et manifeste.
- Séparer mode développement, build production et preview ; aucun serveur de développement implicite en production.
- Définir les sorties statiques et serveur, avec empreintes de contenu et provenance des artefacts.

### P1 — Runtime navigateur robuste

- Remplacer le proxy WASM générique par un registre d'imports versionné, typé, borné et auditable.
- Définir erreurs, cancellation, AbortSignal, backpressure, streams et limites mémoire.
- Garantir destruction/reconnexion des composants et libération des abonnements, observers et ressources.
- Compléter le renderer DOM borné existant : lier les arbres issus d'applications compilées/manifestes, définir une politique exhaustive attributs/URL/styles/événements et conserver les limites fail-closed.
- Préserver les nœuds stables lors des mises à jour ; mesurer avant de choisir une stratégie de diff.

### P2 — Navigation et données

- Faire évoluer le routeur vers URL standard : paramètres, query, hash, historique, navigation, fallback 404/500 et liens natifs.
- Ajouter guards et chargements asynchrones annulables sans masquer les effets.
- Définir formulaires typés : validation synchrone/asynchrone, erreurs accessibles, soumission, état pending et prévention des doubles soumissions.
- Définir client HTTP typé, sérialisation, erreurs, retries explicitement configurés et budgets.

### P3 — Sécurité et identité

- Contrats de CSP, Trusted Types, politique de ressources et en-têtes de sécurité.
- Authentification et sessions côté serveur, cookies Secure/HttpOnly/SameSite, CSRF et CORS explicites.
- Validation serveur systématique ; la validation navigateur n'est jamais une frontière de confiance.
- Limites de taille, débit, durée, concurrence et mémoire ; protection contre traversal, SSRF et injection.
- Modèle de secrets : aucun secret serveur dans les bundles navigateur ou les variables WASM accessibles au client.

### P4 — SSR, streaming et hydratation

- Définir d'abord un contrat de rendu serveur déterministe et un format de transfert d'état versionné.
- Hydrater les Custom Elements sans recréer inutilement les sous-arbres et sans double exécution des effets.
- Gérer mismatch, reprise, streaming HTML et annulation.
- SSR reste optionnel : une application statique/client ne doit pas dépendre d'un serveur SSR.

### P5 — Qualité, accessibilité et exploitation

- Tests unitaires et propriétés pour MVU, router, renderer et contrats de composants.
- Tests navigateur réels Chromium, Firefox et WebKit, parcours E2E et tests de sécurité.
- Tests de charge et budgets : TTFB, LCP, INP, CLS, taille JS/WASM, mémoire, CPU et latence API.
- Accessibilité WCAG : clavier, focus, ARIA, lecteurs d'écran et tests automatisés + manuels.
- Observabilité structurée : logs, traces, métriques, corrélation client/serveur, redaction des données sensibles.
- Déploiement atomique, cache immutable, invalidation, health checks, rollback et SBOM/provenance.

## Critères d'acceptation d'une première version production

Une version Hab ne pourra être déclarée « production-ready » qu'après réussite de tous les points suivants :

- [ ] Une application exemple complète est créée, buildée et exécutée depuis un checkout propre avec une commande documentée.
- [ ] Le build est reproductible et produit un manifeste, des artefacts hashés et un SBOM.
- [ ] Les tests E2E passent sur Chromium, Firefox et WebKit.
- [ ] Le routeur couvre navigation, paramètres, query, 404/500, back/forward et annulation.
- [ ] Le renderer résiste aux entrées hostiles selon une suite de tests XSS/URL/attributs.
- [ ] Les formulaires ont validation client et serveur, erreurs accessibles et protection CSRF si session cookie.
- [ ] CSP et en-têtes de sécurité sont vérifiés en déploiement.
- [ ] Les parcours clavier et lecteurs d'écran sont validés.
- [ ] Les budgets performance/mémoire sont mesurés et publiés.
- [ ] Logs, métriques, health checks et rollback sont exercés.
- [ ] SSR/hydratation sont soit validés, soit explicitement hors périmètre du profil de livraison retenu.

## Ordre de réalisation recommandé

1. Stabiliser le renderer DOM sûr et les contrats d'imports WASM.
2. Définir manifeste/build reproductible et exemple end-to-end.
3. Compléter router et formulaires, puis tests navigateur.
4. Ajouter sécurité serveur, observabilité et déploiement.
5. Traiter SSR/hydratation comme profil optionnel, après déterminisme du rendu.

## Limites de cet audit

L'audit repose sur les fichiers et tests identifiés dans le dépôt à la date indiquée. Il ne prétend pas avoir exécuté les tests localement ni vérifié un déploiement. Les mentions « existant » décrivent la présence de code ou de tests, pas une garantie de conformité, de sécurité ou de performance.
