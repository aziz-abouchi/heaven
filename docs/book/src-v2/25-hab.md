# Chapitre 25 — Hab : le Web natif en Heaven

> **Piège d'entrée.** Hab n'est pas React. Ce n'est pas non plus du MVC,
> ni du Svelte, ni du HTMX. C'est **MVU avec optiques** — et la
> différence n'est pas cosmétique : elle détermine tout ce qui suit.
> Si vous lisez ce chapitre avec les réflexes React, vous allez écrire
> du code qui compile et fait *presque* la bonne chose.

## 1. Pourquoi un framework Web natif

Un langage sans Web est un langage de niche. Heaven dispose d'un
serveur HTTP natif (ch. 24) et de modules réseau (TCP, UDP, bitstrings).
Dans le serveur HTTP, le routage et la construction des réponses sont
écrits en Heaven, tandis que les opérations socket et fichiers passent
par des capacités hôtes : ce n'est donc pas une pile I/O entièrement
implémentée en Heaven. Le framework Hab vise à relier le côté serveur,
les applications et le runtime navigateur ; l'intégration complète de
ces couches reste un chantier.

Hab est le **framework Web général de Heaven**, pas seulement une
bibliothèque MVU ni l'IDE Studio. Son périmètre architectural couvre
l'organisation des applications Web, le modèle et le rendu d'interface,
le routage, l'intégration au serveur et au runtime navigateur, ainsi que
les outils de développement qui s'y connectent. MVU et les optiques
constituent son modèle de composition ; ils ne résument pas à eux seuls
le framework.

Il faut toutefois séparer ce périmètre de la livraison actuelle :
les modules `lib/hab/` et leurs tests couvrent aujourd'hui surtout
l'application MVU, le rendu HTML et le routage. Le serveur natif et les
pages Studio sont des intégrations distinctes, encore partielles ; les
services workspace, build, test, run, proof, diagnostics et gestion des
processus/ressources ne doivent pas être présentés comme une plateforme
Hab complète tant que leurs contrats, implémentations et tests de bout
en bout ne sont pas raccordés. Studio est une application construite
sur Hab, pas la définition ni la limite de Hab.

Les modules Heaven actuels se trouvent dans `hab/` (et non `lib/hab/`). Les
neuf tests Heaven de `tests/hab/` couvrent surtout les fonctions pures
d'application, de rendu et de routage.

| Module | Rôle réellement présent | Limite |
|---|---|---|
| `hab/component.hvn` | Composant MVU pur, accès init/update/view et arbre `Tree` | Ne pilote pas le DOM |
| `hab/app.hvn` | Composition de composants enfants et ticks séquentiels | Pas de cycle de vie navigateur complet |
| `hab/component_actor.hvn` | Optiques et `dispatch_from` pur | L'intégration mailbox/actor est explicitement différée à cause de dettes runtime |
| `hab/supervisor.hvn` | Liste pure d'enfants MVU et dispatch | Ce n'est pas un superviseur OTP branché au scheduler |
| `hab/render/html.hvn` | Catamorphisme qui sérialise `Tree` en chaîne HTML | N'échappe pas le texte et ne valide pas les tags |
| `hab/web/router.hvn` | Lookup du premier chemin exact et dispatch pur | Pas de paramètres, préfixes, regex ou historique de navigation |

Le navigateur possède aussi un prototype JavaScript distinct :

- `hab/runtime/reactive.js` : cellules, valeurs dérivées, effets,
  transactions, propagateurs, scopes et budgets de propagation ;
- `hab/runtime/web_components.js` : adaptateur Custom Elements /
  Shadow DOM, propriétés typées et événements ;
- `hab/runtime/hab_runtime.js` : pont vers le moteur WASM embarqué,
  qui installe un prélude et évalue un exemple compteur restreint.

Ces prototypes ne constituent pas encore une chaîne de compilation
d'application Heaven vers un artefact navigateur autonome. Le runtime
réactif JavaScript n'est pas encore relié à un pipeline de bindings
générés par le compilateur Heaven ni au scheduler River.

**Tests et limites.** `tests/hab/` contient neuf tests Heaven ciblés.
Le runtime réactif a son propre test Node dans `hab/tests/reactive.test.js`,
et les contrats Web Components, manifeste et détection d'erreurs sont
testés séparément dans `tests/hab_*.js`. Le contrat Web Components
utilise un DOM simulé : il ne remplace pas un E2E réel Chromium/Firefox/WebKit.

Hab est le **framework Web général de Heaven**, pas seulement une
bibliothèque MVU ni l'IDE Studio. Son périmètre architectural couvre
l'organisation des applications Web, le modèle et le rendu d'interface,
le routage, l'intégration au serveur et au runtime navigateur. Studio est
une application construite sur Hab, pas la définition ni la limite de Hab.

Il faut distinguer ce périmètre de la livraison actuelle : le serveur
natif et les pages Studio sont des intégrations distinctes, encore
partielles. Les services workspace, build, test, run, proof, diagnostics
et gestion des processus/ressources ne doivent pas être présentés comme
une plateforme Hab complète tant que leurs contrats, implémentations et
tests de bout en bout ne sont pas raccordés.

Dans `/hab/ide`, les tests Playwright vérifient le routage natif sans
iframe, l'édition du scratch buffer, le raccourci Tab, le viewport mobile,
l'accès à la page Docs et l'absence d'erreur JavaScript non capturée
(`tests/web/studio_browser_smoke.mjs`). Les contrôles HTTP vérifient
les routes Hab, le 404, le type CSS et les réponses GET/POST
(`tests/web/studio_http_smoke.sh`). Ce sont des tests de Studio et du
serveur, pas une preuve d'intégration complète du runtime Hab.

Ce n'est toutefois pas encore un IDE connecté : `Open`, `Save`,
`Build`, `Test`, `Run` et `Proof` restent désactivés ; le workspace
natif, l'accès aux fichiers, les jobs du compilateur, les diagnostics LSP
et le service de preuve ne sont pas raccordés. `/hab/repl` et
`/hab/dashboard` embarquent encore des frames distinctes.

> **Capot d'entrée.** Ce chapitre décrit Hab **tel qu'il est testé**,
> pas tel qu'il est rêvé. Le noyau MVU pur, le renderer HTML historique,
> le runtime réactif JavaScript et le pont WASM sont quatre éléments
> distincts ; ne pas les présenter comme un seul pipeline déjà intégré.

## 2. Piège : MVU ≠ React ≠ MVC

Voici les trois architectures que les gens confondent :

| Architecture | Modèle | Mise à jour | Rendu |
|---|---|---|---|
| **MVC** (Rails, Django) | mutable | controlleur modifie | template re-rendu |
| **React** | immutable (useState) | setState → re-render | virtual DOM diff |
| **MVU (noyau Hab)** | immutable | `update : Msg -> Model -> Model` | arbre `Tree` pur, puis sérialisation HTML historique ou adaptateur navigateur séparé |

La différence critique est la **frontière entre modèle et hôte** :

- **MVC** re-rend le template à chaque requête. Pas d'état entre deux
  requêtes (sauf en session).
- **React** utilise des composants et un virtual DOM pour calculer des
  mises à jour du DOM.
- **MVU (noyau Hab)** applique une fonction pure `update` au modèle et
  produit un arbre `Tree`. `hab/render/html.hvn` peut sérialiser cet
  arbre en chaîne HTML ; l'adaptateur navigateur Web Components est un
  autre chemin, fondé sur des nœuds DOM.

Le noyau MVU ne contient ni hooks React ni DOM. L'adaptateur
`web_components.js` gère les éléments personnalisés et le Shadow DOM ;
il remplace actuellement le contenu du ShadowRoot lors d'un rendu, sans
stratégie générale de diff ou d'hydratation. Ne confonds pas ces deux
couches avec un renderer DOM incrémental déjà livré.

## 3. Le counter — modèle minimal

Le plus petit composant Hab, celui que `tests/hab/app_2children.hvn`
exerce, c'est un compteur. Trois choses : un modèle, un message, une
fonction `update`.

```heaven
import "hab/apps/counter.hvn" as C
import "hab/component.hvn" as H

-- Le composant est une fonction : l'appel produit une valeur fraîche.
(H.component_init (C.counter unit)) unit
-- 0

H.apply_one (C.counter unit) 0 "inc"
-- 1

H.tree_tag ((H.component_view (C.counter unit)) 1)
-- "button"
```

Le composant de démonstration expose trois fonctions : `counter_init`,
`counter_update` et `counter_view`. La vue retourne un arbre `Tree`
(`node` / `leaf`), pas un élément DOM. `apply_one` applique une mise
à jour pure ; le runtime navigateur n'est pas automatiquement invoqué
par cet appel.

`dispatch_from` — le threading pur

Dans `27-hab.md` v1, une fonction revient sans cesse :
`dispatch_from`. C'est le cœur du MVU avec optiques.

```heaven
dispatch_from lens msg model =
  let child_state = lens.get model in
  let new_child   = child_update msg child_state in
  lens.set new_child model
```

Trois étapes, toutes pures :
1. **Lire** l'état de l'enfant via une optique `lens.get`.
2. **Appliquer** la mise à jour (`child_update msg`).
3. **Écrire** le nouvel état via `lens.set`.

Pas de mutation, pas de référence partagée, pas de `useState`. Le
parent sait **exactement** ce qui change chez l'enfant, et l'enfant
ne sait **rien** du parent. C'est ce que `31-hab-mvu.md` appelle
« l'idée Hab » : la séparation Modèle / Vue est une **optique**, pas
une frontière d'exécution.

## 4. Capot : render par catamorphisme (pas de virtual DOM)

Le module `hab/render/html.hvn` implémente un catamorphisme simple sur
`Tree` : les feuilles fournissent leur texte et les nœuds concatènent
leurs enfants entre des balises.

```heaven
html_render (leaf "hello")
-- "hello"

html_render (node "div" (cons (leaf "hello") nil))
-- "<div>hello</div>"
```

Ce renderer est une **sérialisation de chaîne**, pas un renderer DOM
sécurisé. Il n'échappe pas automatiquement `<`, `>` ou `&`, et ne
valide pas les noms de tags. Ne lui passe pas de texte ou de tags
contrôlés par un utilisateur non fiable. Un rendu sûr doit échapper
les données et appliquer une politique de tags/attributs.

L'adaptateur `hab/runtime/web_components.js` suit une autre voie :
il exige que `render()` retourne un `Node`, vérifie les types des
propriétés et les schémas URL autorisés, puis remplace les enfants du
ShadowRoot. Ce n'est pas un diff d'arbre, ni une intégration générale
de `html_render` dans le navigateur.

## 5. Router : Lens + foncteur + HKT

Le fichier `hab/web/router.hvn` contient des helpers purs et un helper
de supervision. Il ne constitue pas encore un routeur HTTP complet.

### Optique de paire

`router_get`, `router_set` et `router_over` lisent ou remplacent la
seconde composante d'une paire `(Path, Child)`. C'est un encodage
« lens-like » simple, pas une abstraction Lens générique certifiée.

### Lookup exact

`route_lookup routes path default` parcourt la liste et retourne le
premier enfant dont la clé est exactement égale à `path`, sinon
`default`. Les tests couvrent hit, second élément, miss, liste vide
et une loi simple sur les accesseurs.

Il n'y a pas de correspondance par préfixe, paramètres de route,
expressions régulières, guards, historique, layouts imbriqués ni
navigation navigateur dans ce module.

### Supervision distincte du routage

`router_mk strat h inits` délègue à `sup_spawn_v2` de
`core/std/otp/supervisor.hvn`. Le paramètre `strat` est une stratégie
de supervision des processus, pas une stratégie de matching d'URL.
`router_dispatch` réutilise `dispatch_from` pour une mise à jour pure.

Le commentaire du module parle de HKT, mais ce code ne démontre pas à
lui seul un HKT complet : il transmet un handler générique au helper de
supervision. Les garanties de polymorphisme restent celles du système
de types réellement implémenté et testé, pas celles d'une signature
`∀h` écrite dans un document.

## 6. Ce qui tourne vraiment (vs ce qui est cible)

Comme pour le chapitre 24, la frontière est explicite. Voici l'état
tiré des fichiers et tests présents :

| Élément | État | Preuve / limite |
|---|---|---|
| Composants MVU et arbre `Tree` | implémentés en Heaven pur | `hab/component.hvn`, `hab/apps/counter.hvn`, `hab/tests/test_component.hvn` |
| Composition et dispatch enfants | partiels, purs | `hab/app.hvn`, `hab/supervisor.hvn`, `tests/hab/app_*.hvn` ; pas d'actor mailbox Hab fiable |
| Renderer HTML | prototype pur | `hab/render/html.hvn`, tests `render_*.hvn` ; concaténation non sûre pour contenu non fiable |
| Lookup route | prototype pur exact | `hab/web/router.hvn`, tests `router_*.hvn` ; pas de routeur Web complet |
| Runtime réactif JS | prototype | `hab/runtime/reactive.js`, tests Node `hab/tests/reactive.test.js` ; pas encore intégré au codegen Heaven/River |
| Web Components / Shadow DOM | adaptateur prototype | `hab/runtime/web_components.js`, contrats JS sur DOM simulé ; remplacement du ShadowRoot |
| Pont navigateur WASM | prototype exécutable restreint | `hab/runtime/hab_runtime.js` ; installe un prélude et monte un compteur, pas une application compilée depuis MIR |
| Studio / serveur Web | intégrations partielles testées séparément | tests Playwright/HTTP ciblés ; workspace et services IDE non raccordés |

Les neuf tests de `tests/hab/` couvrent la logique Heaven ciblée.
Les tests JavaScript supplémentaires vérifient des contrats ciblés, mais
un DOM simulé ne prouve pas le comportement dans un navigateur réel.
Une spécification ou une route HTTP présente ne suffit pas à démontrer
une intégration de bout en bout.

## 7. État du runtime navigateur au 25 décembre 2026

Le runtime navigateur comprend plusieurs prototypes distincts dans
`hab/runtime/`, avec des ressources servies depuis
`src/vessel/public/hab/runtime/`. Le pont WASM charge `heaven.wasm`,
installe un prélude Hab et monte un composant compteur restreint. Le
runtime réactif JS (`reactive.js`) et l'adaptateur Web Components
(`web_components.js`) fournissent des prototypes séparés, testés par
Node et des contrats DOM simulés.

Le pont vérifie les exports WASM attendus et les plages mémoire avant
lecture/écriture. Il refuse les noms d'applications invalides, les tags
hors liste autorisée et les résultats qui ne sont pas des entiers sûrs.
Le prelude échoue explicitement si une définition ne peut pas être installée.

**Limites :** le pont WASM ne constitue pas un renderer générique de
l'arbre Hab et n'exécute pas une application compilée depuis MIR. Le
runtime Web Components sait gérer des propriétés typées, des événements
et des schémas URL autorisés, mais remplace le contenu du ShadowRoot à
chaque rendu. Les contrats actuels utilisent un DOM simulé, pas une suite
E2E navigateur complète. Le pont WASM et son proxy d'import générique ne
sont pas un sandbox ni une frontière de capabilities de production. Les
cellules réactives JS ne sont pas encore reliées à du code Heaven généré
ni à River.

Voir `docs/spec/_hab_workbench.md` pour les jalons H0-H6 et leurs
critères d'acceptation. Le runtime doit être décrit selon ce qui est
effectivement testé, sans confondre prototype exécutable et intégration
complète du Workbench.

## Exercices

### Ex. 1 — Counter minimal (guidé)

Reproduisez le counter de §3 : modèle entier, messages `Inc`/`Dec`,
`update` pure, `view` qui affiche le nombre. Testez mentalement :
`update Inc 0 = 1`, `update Dec 0 = -1`, `update Inc (update Inc 0) = 2`.

**Question** : que se passe-t-il si vous remplacez `update m s = s + 1`
par `update m s = s + 1; s + 1` (double incrément) ? Notez le résultat.

### Ex. 2 — `dispatch_from` avec deux enfants (libre)

Reprenez `app_2children.hvn`. Deux enfants, chacun avec son optique
`Lens(ParentState, Child)`. Écrivez `dispatch_from` pour chacun, et
vérifiez qu'un message sur l'enfant A ne touche pas l'enfant B.

**Question** : pourquoi `dispatch_from` est-elle *pure* ? Que se
passerait-il si elle mutait `model` en place plutôt que de rendre
un nouveau modèle ?

### Ex. 3 — Render : catamorphisme vs template (libre)

Écrivez `render` pour un modèle à 3 niveaux : `div` > `span` > `text`.
Comparez avec un template HTML classique (`"<div><span>…</span></div>"`).

**Question** : que se passe-t-il si le texte contient des caractères
spéciaux (`<`, `>`, `&`) ? Le catamorphisme les échappe-t-il
automatiquement, ou faut-il une étape d'échappement séparée ? (Indice :
regardez `render_basic.hvn`.)

### Ex. 4 — Router avec stratégie (casse)

Utilisez `route_lookup` avec deux entrées pour `"/foo"` et `"/bar"`.
Testez le chemin exact, un chemin absent et `"/foo/child"`.

**Question** : `"/foo/child"` correspond-il à `"/foo"` ? Que retourne
la fonction si deux entrées ont exactement la même clé ? Lisez le corps
de `route_lookup` et distinguez le premier match exact d'une stratégie
de supervision passée à `router_mk`.

---

## Ce qu'il faut retenir

1. **Hab = MVU + optiques** — ni React, ni MVC. La différence est le
   rendu par **catamorphisme**, pas par diff.
2. **`update` est pure** — prend un message et un modèle, rend un
   nouveau modèle. Pas de mutation, pas d'état caché.
3. **`dispatch_from` est une optique** — le parent sait ce qui change
   chez l'enfant via `Lens(Parent, Child)`.
4. **Le renderer HTML historique = fold sur Tree** — sérialisation
   simple, sans échappement automatique. Le navigateur utilise un
   adaptateur Web Components distinct ; pas de diff général livré.
5. **Les couches sont distinctes** : MVU/Tree en Heaven, renderer HTML
   historique, runtime réactif JS, Web Components, pont WASM et Studio.
   Les tests ciblés ne démontrent pas une application Hab complète.

Le chapitre 25 (annexe ? ou ouverture vers la suite) reprend du
service — le livre va maintenant vers les outils, l'écosystème, et
les promesses à long terme (selfhost, HoTT, essaim).


## 8. Parcours pratique : utiliser la suite Web

Cette section décrit le prototype tel qu'il peut être exploré aujourd'hui.
Elle ne transforme pas les objectifs Studio en fonctionnalités disponibles :
les routes historiques, les pages WASM et le futur service natif ne sont pas
interchangeables.

### 8.1 Démarrer et ouvrir les pages

Depuis la racine du dépôt, après compilation :

```sh
zig build
./zig-out/bin/heaven --http-serve 8080
```

Ouvrir ensuite les routes locales :

| Route | Usage | Limite à garder en tête |
|---|---|---|
| `/hab` | Entrée de la suite | Page d'accueil, pas un control plane complet |
| `/hab/ide` | Prototype d'éditeur | Ne garantit pas un workspace natif avec sauvegarde, LSP et build intégrés |
| `/hab/repl` | REPL navigateur | Le moteur WASM et ses imports déterminent les capacités disponibles |
| `/hab/dashboard` | Télémétrie navigateur/runtime | Ne pas confondre compteurs WASM et métriques OS attribuées |
| `/hab/docs` | Documentation | Selon le serveur, certains contenus peuvent rester statiques |

Ces chemins sont ceux de l'interface historique actuellement documentée.
Leur présence ne prouve pas que toutes les routes utilisent le routeur Hab
ni que le service natif a remplacé VESSEL. Vérifier le point d'entrée HTTP
et les tests d'intégration avant de conclure qu'une page est raccordée.

### 8.2 Choisir le bon moteur

- **Browser-WASM** : expérimenter localement avec le module chargé par la page.
  Les capacités sont limitées aux imports effectivement fournis par l'hôte.
- **Native-local** : exécuter via le runtime natif pour accéder aux fichiers,
  processus, sockets et autres capacités autorisées par l'hôte.
- **Remote-node** : cible distribuée ; elle exige identité, authentification,
  autorisations, quotas et vérification des résultats. Une connexion réseau
  seule ne rend pas un nœud digne de confiance.

Une interface Studio complète devra afficher explicitement le mode
d'exécution, le nœud concerné, la session et les capacités accordées.
Elle ne doit jamais présenter un résultat WASM comme un processus natif.

### 8.3 Lire les résultats sans se tromper

Le runner navigateur historique (`test.html` / `test_heaven.js`) charge
une suite et classe les sorties. Il constitue un outil exploratoire, pas
un substitut aux tests natifs, aux tests de soundness ni à un E2E navigateur
sur le service natif. En particulier, un import WASM absent ne doit jamais
être remplacé silencieusement par une fonction générique de repli : le
contrat d'import doit être explicite et toute capacité manquante doit
faire échouer l'initialisation.

De même :

- « non disponible » n'est pas zéro ;
- un log n'est pas un événement de debugger ;
- un compteur du Store n'est pas le RSS du processus ;
- un ActorId n'est pas un PID OS ;
- un pair connecté n'est pas un pair authentifié ;
- une équivalence E-Graph n'est pas automatiquement une preuve vérifiée.

### 8.4 Ce que Studio doit rendre possible

Le parcours cible est un seul workflow corrélé :

`workspace → edit → diagnostics → build → test → run → inspect → profile`

Chaque étape doit référencer le même workspace et la même révision source,
puis produire un identifiant de job, un état terminal explicite, des logs
bornés et des artefacts traçables. Les sessions longues doivent être
annulables et nettoyées après déconnexion.

Les panneaux REPL, debugger, processus, ressources et sortie ne doivent pas
échanger des variables globales ou des messages non versionnés. Ils doivent
consommer un contrat de session et d'événements versionné, avec séquences,
corrélation et reprise après perte d'événements. Les commandes de contrôle
sont autorisées côté serveur à chaque appel ; masquer un bouton dans le
navigateur n'est pas un contrôle d'accès.

### 8.5 Matrice de maturité

| Domaine | Prototype/fondation | Critère avant de le déclarer exploitable |
|---|---|---|
| Hab MVU/render/router | Logique testée | Runtime DOM et intégration navigateur automatisés |
| IDE et workspace | Pages et panneaux historiques | Ouvrir/éditer/sauver un workspace natif avec LSP |
| REPL | Prototype WASM et shell natif distincts | Même contrat d'évaluation, diagnostics structurés et sessions corrélées |
| Tests Web | Runner navigateur | Imports ABI explicites, verdict fail-closed et E2E navigateur reproductible |
| Debugger | Panneau de logs | Session réelle, pause/reprise/pas-à-pas, frames et variables |
| Processus/ressources | Compteurs et télémétrie partiels | API native autorisée, attribution exacte et métriques typées |
| Profiler/benchmarks | Outils et mesures séparés | Jobs reproductibles, provenance et comparaison de workloads compatibles |
| LSP/MCP | Serveurs internes | Sessions Studio réelles, lifecycle, limites et permissions testés |
| Raisonnement | Moteurs natifs distincts | API bornée, provenance, annulation et vérification indépendantes |
| P2P/cluster | Fondations expérimentales | Identité, membership, capacités, quotas et validation des résultats |

Les jalons de réalisation sont suivis dans les issues de la suite Web,
notamment la migration vers le service natif, le workflow IDE, les contrats
HDE, les tests E2E et l'exposition sécurisée des capacités. Cette table doit
être mise à jour à partir des tests et du code, pas à partir de la seule
présence d'une page ou d'une spécification.
