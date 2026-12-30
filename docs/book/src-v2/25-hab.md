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

Les modules Heaven actuels se trouvent dans `lib/hab/` et leurs tests
dans `tests/hab/`. Les nombres de fichiers et de tests sont des détails
de dépôt, pas un contrat de l'API :

| Module | Rôle | Tests |
|---|---|---|
| `app` | cycle MVU, composition d'enfants | 3 (`app_2children`, `app_3children`, `app_tick_list`) |
| `render` | HTML par catamorphisme | 3 (`render_basic`, `render_quickcheck`, `render_smocker`) |
| `router` | dispatch par route, optiques | 3 (`router_basic`, `router_quickcheck`, `router_smocker`) |

**Ce qui est testé** : les modules MVU, rendu HTML et routage ont des
tests ciblés. Le runtime navigateur possède un prototype WASM exécutable
restreint, mais pas de suite DOM automatisée complète. Le serveur HTTP
(ch. 24) sert des fichiers statiques et plusieurs routes `/hab` ; cela
ne signifie pas que le runtime Hab dynamique (model/update/render dans
le navigateur) est déjà une intégration complète. En particulier, `/hab/ide` est maintenant une page Studio native et
responsive : trois panneaux (workspace, éditeur, diagnostics/runtime), un
éditeur local, insertion de deux espaces avec Tab et compteur de caractères.
Les tests Playwright vérifient le routage natif sans iframe, l'édition du
scratch buffer, le raccourci Tab, le viewport mobile, l'accès à la page Docs
et l'absence d'erreur JavaScript non capturée (`tests/web/studio_browser_smoke.mjs`).
Les contrôles HTTP vérifient les routes Hab, le 404, le type CSS et les
réponses GET/POST (`tests/web/studio_http_smoke.sh`).

Ce n'est toutefois pas encore un IDE connecté : `Open`, `Save`, `Build`,
`Test`, `Run` et `Proof` restent désactivés ; le workspace natif, l'accès
aux fichiers, les jobs du compilateur, les diagnostics LSP et le service
de preuve ne sont pas raccordés. `/hab/repl` et `/hab/dashboard`
embarquent encore des frames distinctes.

> **Capot d'entrée.** Ce chapitre décrit Hab **tel qu'il est testé**,
> pas tel qu'il est rêvé. Quand un bout est cible (runtime navigateur,
> supervision OTP-like, HKT complet), c'est écrit.

## 2. Piège : MVU ≠ React ≠ MVC

Voici les trois architectures que les gens confondent :

| Architecture | Modèle | Mise à jour | Rendu |
|---|---|---|---|
| **MVC** (Rails, Django) | mutable | controlleur modifie | template re-rendu |
| **React** | immutable (useState) | setState → re-render | virtual DOM diff |
| **MVU (Hab)** | immutable | `update : Msg -> Model -> Model` | catamorphisme |

La différence critique est la **colonne 3** :

- **MVC** re-rend le template à chaque requête. Pas d'état entre deux
  requêtes (sauf en session).
- **React** diff un virtual DOM pour minimiser les écritures réelles.
  Le state est local au composant (`useState`), propagé par hooks.
- **MVU (Hab)** applique un **catamorphisme** sur l'AST du modèle pour
  produire du HTML. Pas de virtual DOM, pas de diff — juste un fold.

Vous voyez la conséquence ? **MVU ne fait pas de diff**. Le modèle est
la source de vérité, et à chaque `update`, on **re-fold** tout. C'est
lent en théorie, suffisant en pratique, et **beaucoup plus simple** à
raisonner : pas d'état caché, pas de hooks, pas de cycle de vie.

## 3. Le counter — modèle minimal

Le plus petit composant Hab, celui que `tests/hab/app_2children.hvn`
exerce, c'est un compteur. Trois choses : un modèle, un message, une
fonction `update`.

```heaven
-- modèle : un entier
model = 0

-- message : incrémenter ou décrémenter
msg_inc = Inc
msg_dec = Dec

-- update : Msg -> Model -> Model
update m s =
  match m with
  | Inc -> s + 1
  | Dec -> s - 1

-- vue : Model -> Html
view s = html_div [ text (show s) ]
```

`update` est **pure** : elle prend un message et un modèle, rend un
nouveau modèle. Pas d’effet, pas d’état caché, pas de `setState`.
C’est le point que React rend difficile à voir : `setState` **mute**
l’état interne du composant ; `update` en MVU **construit** un
nouveau modèle.

### `dispatch_from` — le threading pur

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

Voici le point où Hab s'éloigne le plus de React. `36-hab-render.md`
tient en 35 l. et pose une idée simple : **rendre = un fold sur l'AST**.

Concrètement, le modèle est un arbre. `render` est une fonction qui :

1. parcourt l'arbre,
2. à chaque nœud, applique une transformation,
3. concatène les résultats en HTML.

C'est exactement une **catamorphisme** — un fold qui consomme un
arbre récursif. `render_basic.hvn`, `render_quickcheck.hvn` et
`render_smocker.hvn` testent trois aspects :

| Test | Ce qu'il vérifie |
|---|---|
| `render_basic` | cas triviaux : `text`, `div` vide, `div` avec un enfant |
| `render_quickcheck` | propriétés aléatoires : profondeur, largeur, ordre |
| `render_smocker` | effets simulés (mock I/O) — voir `_runtime_gaps.md` |

**Conséquence** : à chaque `update`, on **re-fold tout**. Pas de diff,
pas de reconciliation, pas de "shouldComponentUpdate". Le HTML produit
est **le même** à modèle égal — c'est testé par `render_quickcheck`
(propriété : `render s = render (update (noop) s)`).

Vous vous demandez : « mais c'est lent, non ? » Oui, en théorie. En
pratique, pour les composants que Hab cible (formulaires, listes,
dashboards), le coût de re-fold est négligeable devant le coût de
transmission HTTP. **MVU échange de la performance brute contre de la
simplicité de raisonnement** — c'est un choix, pas un défaut.

## 5. Router : Lens + foncteur + HKT

`37-hab-router.md` (49 l.) est le morceau théorique. Trois concepts
s'empilent :

### Lens(RouteState, Child)

Un router a un état global (`RouteState`) et un état par route
(`Child`). L'optique `Lens(RouteState, Child)` donne :

- `get` : `RouteState → Child`
- `set` : `Child → RouteState → RouteState`

C'est exactement ce que §3 (`dispatch_from`) utilise. Rien de nouveau,
juste une composition.

### Foncteur `Path → A`

Une route est une fonction `Path → A`. `Path` est la clé (string), `A`
est le composant. C'est un foncteur au sens strict : on peut mapper
sur `A` sans toucher à `Path`.

```heaven
router_mk : (Path -> A) -> Router A
router_map : (A -> B) -> Router A -> Router B
```

### HKT : `router_mk strat = ∀h`

`router_mk` prend une stratégie `strat` (match exact, préfixe, regex)
et rend un router **polymorphe en son handler**. C'est du HKT (Higher-
Kinded Type) — le `∀h` que `32-hab-app.md` appelle « Imports
unprefixed » est un artefact du parser, pas du typage. Ce qui compte,
c'est que `router_mk` **ne sait pas** ce qu'il va rendre, et c'est
voulu.

**Tests** : `router_basic` (3 cas), `router_quickcheck` (propriétés
sur le dispatch), `router_smocker` (mock du handler). Comme render :
mêmes 3 angles (basique, propriété, mock).

> **Capot.** HKT est **partiel** en Heaven. Le `∀h` de `router_mk`
> est testé, mais pas garanti pour tous les cas de figure. Si vous
> avez besoin d'un HKT complet, vous êtes en avance sur le langage —
> voyez `docs/spec/_hkt.md` si elle existe, sinon remontez à
> `_runtime_gaps.md`.

## 6. Ce qui tourne vraiment (vs ce qui est cible)

Comme pour le chapitre 24, la frontière est explicite. Voici l'état
tiré de `27-hab.md` §6 (« Contraintes connues ») et des 9 tests :

| Chose | État | Preuve |
|---|---|---|
| Composition d'enfants (`app_2children`, `app_3children`) | ✅ | tests |
| `dispatch_from` par optique | ✅ | `app_tick_list` |
| Render HTML par catamorphisme | ✅ | `render_basic` |
| Propriétés render (`render ∘ noop = render`) | ✅ | `render_quickcheck` |
| Router par `Lens(RouteState, Child)` | ✅ | `router_basic` |
| Propriétés router (dispatch pur) | ✅ | `router_quickcheck` |
| Mocks I/O (render, router) | ✅ | `render_smocker`, `router_smocker` |
| **Runtime navigateur WASM** | ⚠️ prototype exécutable restreint | §7 ci-dessous ; pont et prélude testés manuellement, pas de suite DOM automatisée |
| **Supervision OTP-like** | ⚠️ vision | `31-hab-mvu.md` §« Vision — supervision » |
| **HKT complet** | ⚠️ partiel | voir §5 capot |

**Règle de lecture** : les 9 tests couvrent la **logique** MVU
(update, render, dispatch), pas l'intégration navigateur. Un prototype
WASM exécutable existe désormais, mais il ne parcourt pas encore
l'arbre Hab : il monte un cas compteur très restreint. Le pont JavaScript
n'a pas encore de suite DOM automatisée. Pour diagnostiquer un composant
qui ne s'affiche pas, distinguez donc les tests MVU, le pont WASM/JS
et le rendu DOM réel.

## 7. État du runtime navigateur au 25 décembre 2026

Le runtime navigateur n'est plus seulement une cible décrite : un prototype
WASM exécutable existe dans `hab/runtime/`, avec une copie servie depuis
`src/vessel/public/hab/runtime/`. Les deux fichiers doivent rester
identiques. Le prototype charge `heaven.wasm`, installe un prelude Hab
et monte le composant compteur.

Le pont vérifie les exports WASM attendus et les plages mémoire avant
lecture/écriture. Il refuse les noms d'applications invalides, les tags
hors liste autorisée et les résultats qui ne sont pas des entiers sûrs.
Le prelude échoue explicitement si une définition ne peut pas être installée.

**Limites :** ce prototype ne constitue pas un renderer générique de
l'arbre Hab. Il n'effectue pas encore le parcours récursif des enfants,
la gestion générale des attributs/événements, le diff ciblé, ni les tests
DOM automatisés. Les contrôles du pont ne sont pas un sandbox complet
du code Heaven. Les pages IDE/REPL/Dashboard restent partiellement
déléguées à des iframes et des ponts JavaScript.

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

Écrivez `router_mk` avec deux stratégies : match exact (`"/foo"`) et
préfixe (`"/foo/*"`). Testez `"/foo"` et `"/foo/bar"`.

**Question** : que se passe-t-il si deux routes matchent ? Le premier
gagne, le dernier gagne, ou erreur ? (Indice : `router_quickcheck`
teste cette propriété — vérifiez ce qu'il attend.)

---

## Ce qu'il faut retenir

1. **Hab = MVU + optiques** — ni React, ni MVC. La différence est le
   rendu par **catamorphisme**, pas par diff.
2. **`update` est pure** — prend un message et un modèle, rend un
   nouveau modèle. Pas de mutation, pas d'état caché.
3. **`dispatch_from` est une optique** — le parent sait ce qui change
   chez l'enfant via `Lens(Parent, Child)`.
4. **Render = fold sur l'arbre** — pas de virtual DOM. Re-fold à
   chaque update. Lent en théorie, suffisant en pratique, simple à
   raisonner.
5. **Ce qui est testé = la logique MVU** (9 tests). Ce qui n'est pas
   testé = le pont JS navigateur. Ne confondez pas les deux quand
   vous debuggez.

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
