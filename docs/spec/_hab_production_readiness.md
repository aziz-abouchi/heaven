# Hab — audit de livrabilité et trajectoire production

**Date :** 2026-12-27  
**Statut :** audit documentaire fondé sur les sources du dépôt consultées à cette date. Ce document ne constitue ni une certification de sécurité ni une validation d'exécution en navigateur.

## Verdict exécutif

Hab possède déjà plusieurs briques réelles : noyau MVU pur, représentation d'arbre, renderer HTML historique, routeur minimal, intégration WASM navigateur, adaptateur Custom Elements/Shadow DOM, propriétés réactives typées et tests de contrat JavaScript. Cela suffit pour des démonstrateurs et des applications expérimentales contrôlées. Le nouveau prototype de cellules et bindings réactifs améliore le modèle d'exécution, mais ne change pas le verdict de livrabilité.

**Hab n'est pas encore qualifiable de suite web prête pour la production.** Les sources consultées ne démontrent pas un parcours complet et reproductible de développement, test navigateur, build, déploiement, sécurisation et exploitation d'une application. L'écart n'est pas un manque de Virtual DOM : il concerne les contrats applicatifs, le runtime, les tests de bout en bout et l'exploitation.

## Inventaire factuel

| Domaine | État observé | Limite déterminante |
|---|---|---|
| Modèle applicatif | MVU pur dans `hab/component.hvn` : init/update/view, messages, arbre pur | Le raccordement au runtime acteur et au cycle de vie navigateur n'est pas démontré de bout en bout |
| Composition | `hab/app.hvn`, composants et supervision/acteurs | Pas de preuve d'une application complète assemblée, routée et déployée |
| Routage | `hab/web/router.hvn` et tests hit/miss | Correspondance exacte de chemins, pas de paramètres, layouts imbriqués, guards, historique, chargement différé ni navigation testée |
| Rendu | Arbre pur et renderer HTML documenté | Le renderer historique par concaténation ne doit pas être utilisé pour injecter du HTML non fiable ; renderer DOM sûr et complet à établir |
| Web Components | `HabElement`, Custom Elements, Shadow DOM, propriétés/attributs typés, événements, cycle de vie | Remplacement intégral du ShadowRoot à chaque update ; pas de stratégie d'hydratation/SSR |
| Réactivité | PR #205 ajoute un prototype Hab de cellules versionnées, Derived, transactions, propagateurs directionnels, scopes et bindings DOM ciblés via Web Components | CI du HEAD courant encore en cours ; pas de KnowledgeCell multidirectionnelle, provenance/rétractation, enforcement QTT, scheduler River ni tests navigateur réels |
| Runtime WASM | Chargement `/heaven.wasm`, validation de plages mémoire et exports | Le chemin `hab_runtime.js` écrit des expressions puis appelle `heavenEvalRaw` dans le moteur WASM : c'est un pont vers l'évaluateur, pas encore l'exécution d'une application compilée depuis MIR. Le proxy d'import actuel fournit des valeurs de repli génériques ; ABI d'hôtes, capacités et erreurs doivent être explicites |
| Tests | Tests Heaven du routeur/rendu et test JS de contrat avec DOM simulé | Un DOM simulé ne remplace pas Chromium/Firefox/WebKit ; pas de preuve E2E |
| Serveur / API | Des briques HTTP existent dans le dépôt | Pas de contrat Hab complet démontré pour endpoints, sessions, auth, CSRF, limites, streaming et erreurs |
| Accessibilité | Non démontrée par les tests consultés | Clavier, focus, ARIA, lecteurs d'écran et audits automatisés manquants |
| Livraison | Ressources publiques servies par Vessel et artefact WASM | Pipeline reproductible d'application, manifestes, cache, CSP, observabilité et rollback à formaliser |

**Distinction importante :** le runtime navigateur historique Hab est actuellement un client de l'évaluateur Heaven embarqué en WASM. Le futur parcours de production devra compiler les modules d'application vers un artefact autonome (WASM, JavaScript ou autre cible), avec manifeste et ABI déclarée ; il ne doit pas confondre l'évaluation de chaînes à l'exécution avec la compilation de l'application.

## Décisions d'architecture

1. **Web Components natifs restent la frontière de composants.** Custom Elements, Shadow DOM, slots et Custom Events sont la représentation navigateur ; Heaven conserve Model, Update, View, messages, effets et types.
2. **Pas de Virtual DOM obligatoire.** Le renderer doit d'abord produire des opérations DOM sûres et ciblées. Un diff d'arbre ne sera ajouté qu'après mesures sur des applications représentatives.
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
- Introduire un renderer DOM sûr avec allowlists d'éléments/attributs, politique URL, propriétés booléennes, styles et événements.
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

## Fiabilité de la propagation réactive

Le runtime conserve désormais dans sa file un propagateur dont l'exécution échoue pendant un flush. L'échec est propagé à l'appelant, sans être présenté comme une livraison réussie ; le propagateur reste en attente et peut être retenté lors d'un flush ultérieur. Sa suppression explicite ou la destruction d'une cellule d'entrée reste nécessaire pour le détacher définitivement.

Cette règle ne transforme pas les effets externes en opérations exactement-une-fois : un callback peut avoir produit un effet partiel avant de lever une erreur. Les propagateurs doivent donc privilégier les transformations pures et les écritures transactionnelles ; tout effet externe exige une clé d'idempotence ou un protocole de reprise propre à son domaine. Le test « failed propagations remain pending and recover on a later flush » couvre la conservation de la file et la reprise après une erreur transitoire.

**Validation :** correction et test ajoutés au dépôt ; leur exécution CI sur le HEAD doit encore confirmer le comportement.
