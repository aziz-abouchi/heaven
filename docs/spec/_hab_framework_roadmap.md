# Hab — feuille de route du framework web généraliste

**Statut :** feuille de route d'architecture et de livraison. Hab est un framework web généraliste de l'écosystème Heaven. Cette feuille de route ne le réduit ni au Heaven Web IDE ni aux outils de développement. Les niveaux de maturité doivent être établis sur des commits et tests précis.

## 1. Identité et frontière

Hab permet de construire des applications web variées : applications métier, interfaces collaboratives, services web, expériences interactives et, parmi d'autres applications, le Heaven Web IDE et les interfaces du Heaven Development Environment.

- Hab fournit les primitives web générales, leur composition, leur cycle de vie, leur rendu et leurs contrats navigateur.
- Heaven fournit progressivement les abstractions typées et les services du langage/runtime utilisables par Hab.
- River reste un composant distinct de l'écosystème. Ses responsabilités et les interfaces précises avec Hab doivent être établies à partir de ses spécifications et de son implémentation, sans les déduire ici.
- Une application construite avec Hab garde ses fonctions produit dans son propre périmètre. L'éditeur, LSP, terminal, Git, debugger et outils de profilage ne sont pas des responsabilités du cœur Hab.

Critère permanent : démontrer l'utilité du framework avec au moins deux applications d'exemple de domaines différents, dont une sans rapport avec le développement Heaven.

## 2. État de départ vérifié

La baseline du dépôt main consultée pour cette feuille de route comprend :

- un prototype JavaScript bootstrap de cellules versionnées, dépendances dynamiques, valeurs dérivées, effets, transactions, propagateurs directionnels, scopes et scheduling borné (hab/runtime/reactive.js) ;
- un adaptateur Web Components / Shadow DOM avec scopes de connexion et de rendu, bindings texte/propriété/attribut et écouteurs ;
- des tests Node contractuels pour le runtime réactif et des contrôles CI pour certains contrats navigateur ;
- un prototype de bibliothèque Heaven de propagateurs batch, distinct du runtime de cellules ;
- une architecture cible séparant le substrat réactif, les spécialisations Hab et les responsabilités de River.

Limites déjà documentées : le runtime JS n'est pas encore intégré aux bindings générés par Heaven ni à un build navigateur de production ; le DOM simulé ne remplace pas des tests Chromium/Firefox/WebKit ; les cellules/propagateurs ne sont pas encore des primitives complètes du langage Heaven ; les domaines de connaissance, provenance/rétraction, async/backpressure, distribution et garanties QTT ne sont pas implémentés de bout en bout.

La PR #245 porte sur une tranche de resynchronisation du runtime réactif Hab. Elle est distincte de l'IDE ; son état de fusion et sa CI doivent être vérifiés séparément.

## 3. Principes techniques

1. **Web platform first** : Custom Elements, Shadow DOM, DOM natif, événements, formulaires, navigation et APIs navigateur avant d'introduire une abstraction propriétaire.
2. **Pas de Virtual DOM obligatoire** : mise à jour ciblée et scopes explicites ; comparer les coûts avant d'ajouter un renderer concurrent.
3. **Réactivité composable** : modèle explicite d'état local, valeurs dérivées, transactions, événements et effets ; MVU reste disponible pour transitions explicites, replay et messages d'application.
4. **Accessibilité native** : sémantique HTML, clavier, focus, ARIA uniquement lorsque nécessaire, tests automatisés et manuels.
5. **Progressive enhancement** : fonctionnement dégradé et comportement explicite sans JavaScript lorsque le type d'application le permet.
6. **Sécurité par défaut** : valeurs non fiables traitées comme texte/données, pas de HTML construit par concaténation, politique CSP, contrôle des URL, isolation des effets et permissions.
7. **Ressources bornées** : scheduling, propagation, effets, files, mémoire et temps ont des limites observables ; annulation et disposal sont déterministes.
8. **Interopérabilité** : API versionnées, adaptateurs explicites et absence de dépendance obligatoire à l'IDE ou à un outil Heaven.
9. **GREEN & FAST** : mesurer le coût de rendu, mémoire, allocations, copies, CPU, énergie et latence séparément ; aucune amélioration n'est revendiquée sans protocole reproductible.
10. **Confiance** : les tests établissent le comportement couvert, pas une preuve générale de glitch freedom ou de sûreté.

## 4. Jalons F0–F5

### F0 — Contrats de base et architecture publique

- Définir les packages publics : application, composant, état/réactivité, rendu, événements, formulaires, navigation et intégration plateforme.
- Stabiliser le cycle de vie des composants : création, connexion, mise à jour, déconnexion, reconnexion et destruction.
- Définir les scopes et ownership des subscriptions, effets, listeners et tâches.
- Définir la politique d'erreur, les erreurs récupérables, la propagation et les diagnostics.
- Versionner les API et publier des exemples minimaux.

**Sortie :** une application minimale composée de plusieurs composants, testable sans IDE et sans dépendance au code interne du runtime.

### F1 — Runtime réactif fiable

- Stabiliser identité/version des cellules, dépendances dynamiques et invalidation.
- Définir transaction, publication atomique, ordre des propagateurs, valeurs dérivées et effets externes.
- Séparer clairement les erreurs avant commit et après publication.
- Garantir cleanup des dépendances lors des changements dynamiques et disposal des scopes.
- Définir traitement des cycles : fast path acyclique, convergence justifiée ou rejet/budget explicite.
- Introduire cancellation, backpressure et scheduling coopératif sans bloquer le thread UI.
- Maintenir MVU et les intégrer par des adaptateurs typés.

**Sortie :** tests adversariaux de transactions, cycles, effets, exceptions, changements de dépendances, réentrance, disposal et budgets ; modèle sémantique documenté.

### F2 — Composants et plateforme navigateur

- Stabiliser l'adaptateur Custom Elements / Shadow DOM et les bindings sûrs.
- Ajouter formulaires, validation, événements, focus, clavier, navigation et gestion des ressources DOM.
- Définir composition, slots, styles, thèmes et encapsulation CSS sans imposer un système de design.
- Tester Chromium, Firefox et WebKit : reconnexion, hydration éventuelle, focus, événements, formulaires, sécurité et compatibilité.
- Documenter SSR/hydration comme capacité distincte à implémenter, pas comme propriété implicite du rendu client.

**Sortie :** application web multi-page ou shell d'application démontrant composants, navigation, formulaires et accessibilité dans les navigateurs supportés.

### F3 — Applications et intégration Heaven

- Fournir les interfaces de connexion aux services Heaven sans rendre Heaven obligatoire pour toute application Hab.
- Ajouter des adaptateurs pour appels réseau, streaming, stockage et synchronisation avec politiques explicites.
- Démontrer plusieurs applications indépendantes construites avec Hab.
- Construire le Heaven Web IDE et les interfaces HDE comme consommateurs externes du framework.
- Garder les API propres à chaque produit dans leurs packages respectifs.

**Sortie :** applications indépendantes partageant le même framework, sans import de modules IDE dans le cœur Hab.

### F4 — Performance, résilience et exploitation

- Benchmarks de rendu, mise à jour locale, transactions, propagation, événements, navigation et mémoire.
- Profilage des allocations, copies, CPU, énergie et latence avec précision et coût de mesure déclarés.
- Tests de charge, longues sessions, fuite de listeners/scopes, pression mémoire, réseau dégradé et annulation.
- Optimisations mesurées : scheduling, batching, invalidation, pooling seulement si démontré bénéfique.
- Budgets configurables et diagnostics de dépassement sans confondre absence de mesure et zéro.

**Sortie :** baselines reproductibles et budgets par cible ; régressions de performance détectées en CI sur des workloads stables.

### F5 — Runtime Heaven-native et maturité durable

- Remplacer progressivement les éléments bootstrap JavaScript par des implémentations ou bindings Heaven-native lorsque le langage et le runtime le permettent.
- Garder les API publiques stables pendant la migration.
- Comparer sémantiquement les implémentations JS et Heaven sur un corpus commun.
- Documenter les capacités propres à chaque hôte (browser, WASM, native) sans prétendre à une parité inexistante.
- Établir compatibilité, migration, politique de dépréciation, sécurité et support de production.

**Sortie :** chemin de construction et de test reproductible, composants critiques validés, et matrice de capacités par hôte publiée.

## 5. Vérification obligatoire

- Tests unitaires et propriétés pour les primitives réactives.
- Tests différentiels entre runtime bootstrap et implémentations Heaven-native.
- Tests navigateur réels ; DOM simulé utilisé uniquement en complément.
- Tests adversariaux : cycles, réentrance, exceptions, disposal répété, événements malformés, valeurs hostiles, limites de taille et pression de ressources.
- Fuzzing des parseurs/serializers et des frontières de protocole.
- Tests d'accessibilité et navigation clavier.
- Benchmarks GREEN & FAST avec workload, commit, cible, navigateur, options, répétitions, médiane, p95, variance et échantillons bruts.
- Aucune CI verte, maquette ou campagne échantillonnée n'est présentée comme preuve formelle.

## 6. Développement en parallèle

La feuille de route Hab avance en parallèle de Heaven Core, MIR, typage/QTT, backends, River, sécurité, self-hosting, Web IDE et outils HDE. Les dépendances sont gérées par contrats versionnés et tests de compatibilité. Un blocage du renderer ne bloque pas le compilateur ; un blocage du compilateur ne bloque pas les applications Hab qui n'en dépendent pas.

Les PR Hab doivent rester focalisées sur le framework. Les PR Web IDE et HDE doivent consommer ses API publiques et ne pas ajouter de dépendances produit au cœur.

## 7. Statut de livraison

Pour chaque jalon, publier : commit exact, fonctionnalités implémentées, tests exécutés, navigateurs/cibles validés, métriques mesurées, limites connues et migrations restantes. Utiliser les statuts planned, prototype, partial, implemented, tested, demonstrated et formally_proven avec leurs sens stricts.
