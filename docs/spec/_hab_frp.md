# Hab FRP — couche temporelle fonctionnelle

**Date :** 2026-12-27  
**Statut :** proposition de sémantique et trajectoire pour la couche temporelle de Hab. Cette couche FRP n'est pas implémentée. Le MVU et les streams existants de Hab ne constituent pas à eux seuls une implémentation FRP.

## 1. Réponse et décision

Hab n'offre pas encore une API FRP complète au sens sémantique strict. Le dépôt contient :
- un noyau MVU pur pour Hab (`hab/component.hvn`) ;
- un arbre de rendu pur ;
- un adaptateur navigateur Web Components ;
- un stream fonctionnel paresseux distinct ;
- une architecture cible de streams asynchrones, effets, annulation et propagation réactive.

Ces éléments sont utiles mais ne définissent pas encore de valeurs temporelles (`Behavior`), d'événements discrets (`Event`), de propagation transactionnelle sans glitches, ni de sémantique temporelle testable.

**Décision proposée :** faire de Hab un framework web doté d'une couche FRP fonctionnelle, déterministe et event-driven, sans boucle globale de polling. Cette couche temporelle repose sur le substrat réactif commun de Heaven (Cells, Derived, Transactions, Propagators) et sur les types sémantiques `Event`/`Behavior`. Elle ne remplace ni les primitives du langage Heaven ni le substrat réactif général. Hab fournit les intégrations UI et DOM ; River fournit l'ordonnancement, les timers, les IO, l'annulation et les frontières asynchrones.

Le profil initial est un FRP discret/événementiel avec comportements échantillonnés par horloges explicites. Le temps continu mathématique pourra être exploré comme profil de recherche, mais ne doit pas être simulé par polling ou imposé au runtime général.

## 2 bis. Dépendance au substrat réactif Heaven

La couche FRP de Hab est une bibliothèque temporelle construite au-dessus du substrat réactif commun de Heaven : Cells pour l'état versionné, Derived pour les calculs purs incrémentaux, Transactions pour la publication cohérente, Propagators pour les relations et Event/Behavior pour le temps logique. FRP n'est donc pas le moteur universel de toutes les réactivités.

La première implémentation Hab dans PR #205 fournit un prototype JavaScript de cellules, dérivations, transactions, scopes et bindings DOM. Son ordonnanceur draine les propagateurs directionnels multi-sauts jusqu'à quiescence avant les Derived et les effets ; il évite la réentrance des computations et borne les boucles de rétroaction. Ce substrat est un moteur de dataflow réactif général, pas encore une implémentation native de Event/Behavior, un solveur de contraintes multidirectionnel ou une preuve formelle d'absence de glitches. Le FRP est la couche temporelle typée construite au-dessus de ce graphe, avec horloges, occurrences et échantillonnage. Les opérateurs FRP doivent réutiliser les invariants du substrat plutôt que créer un deuxième graphe concurrent.

## 2. Modèle conceptuel

Deux abstractions centrales :

- `Event<A>` : suite discrète d'occurrences typées de `A`, ordonnée dans une horloge et une transaction.
- `Behavior<A>` : valeur typée observable à un instant logique, avec évolution déterminée par les événements et les horloges qui la pilotent.

Notation sémantique indicative, non syntaxe normative :

```heaven
Event A
Behavior A

map : (A -> B) -> Event A -> Event B
filter : (A -> Bool) -> Event A -> Event A
fold : (S -> A -> S) -> S -> Event A -> Behavior S
sample : Behavior A -> Event B -> Event A
snapshot : Behavior A -> Event B -> Event (A, B)
```

`sample` émet uniquement la valeur du Behavior au point logique de chaque occurrence de l'Event déclencheur. `snapshot` émet le couple formé de cette valeur et de la charge utile de l'occurrence. Les deux lisent le même instant logique cohérent ; aucun ne lit opportunément un état mutable intermédiaire.

Les noms et signatures sont conceptuels. Ils ne prétendent pas être déjà acceptés par le parser ou le type-checker.

## 3. Sémantique temporelle

Chaque occurrence appartient à :
- une horloge identifiée et typée ;
- un instant logique ou numéro de tick ;
- une transaction de propagation ;
- un ordre déterministe au sein de cette transaction.

Les horloges ne sont pas confondues avec les threads, timers OS ou fréquences matérielles. Un adaptateur peut associer une horloge logique à un timer, une frame navigateur, un flux réseau ou une horloge simulée.

Le noyau ne crée pas de thread par signal et ne réveille pas un processus pour une valeur inchangée. Les dépendances sont enregistrées explicitement et les nœuds invalidés sont recalculés à la demande, dans un ordre topologique déterministe.

## 4. Invariants indispensables

1. **Pureté :** les transformations `map`, `filter`, `fold` et les dérivations de Behavior sont pures. Les IO ne s'exécutent pas pendant une recomputation.
2. **Glitch freedom :** un observateur ne voit jamais une combinaison intermédiaire incohérente de dépendances d'une même transaction.
3. **Déterminisme :** même graphe, mêmes événements ordonnés et mêmes entrées d'horloge donnent les mêmes valeurs observables.
4. **Pas de polling global :** invalidation et propagation déclenchées par événements et dépendances.
5. **Partage explicite :** identité, abonnement, propriété et duplication des valeurs suivent QTT.
6. **Annulation structurée :** la fermeture d'un scope désabonne ses dépendances et libère timers, buffers et ressources.
7. **Ressources bornées :** files d'événements et buffers asynchrones déclarent leurs limites et politiques de débordement.
8. **Cycles contrôlés :** les boucles de rétroaction exigent une primitive explicite de feedback/delay avec règle d'initialisation et de causalité ; pas de cycle arbitraire.
9. **Erreurs explicites :** erreurs d'effets et d'adaptateurs sont distinctes des valeurs métier et ne sont pas silencieusement converties en valeurs par défaut.
10. **Pas d'effet caché :** un Behavior pur ne déclenche pas Fetch, DOM, réseau, stockage ou horloge OS par simple lecture.

## 5. Relation aux autres modèles

| Modèle | Responsabilité | Relation au FRP |
|---|---|---|
| Fonctions pures | calcul et transformations | base des opérateurs |
| Event / Behavior | temps logique et propagation | couche temporelle FRP de Hab, avec sémantique typée portée par Heaven |
| Streams | production incrémentale, pull/push et backpressure | transport de séquences ; un Stream n'est pas automatiquement un Event |
| Effects | IO explicite et handlers | frontière pour sources et sinks externes |
| River | scheduling, timers, cancellation, ownership, IO | moteur d'exécution des adaptateurs |
| Hab MVU | Model/Update/View/messages | architecture applicative ; peut être exprimée au-dessus de Event/Behavior |
| Web Components | DOM et cycle de vie navigateur | adaptateur de rendu et de sources d'événements |

Il faut éviter de fusionner ces abstractions en un type universel `Stream`. Leurs contrats de temps, de demande, de propriété et d'erreur sont différents.

## 6. QTT et propriété

La sémantique de propriété doit distinguer :
- valeurs immuables partageables (`ω`) ;
- ressources ou abonnements uniques (`1`) ;
- valeurs consommables/non conservées (`0` selon les règles QTT).

Un abonnement actif est une ressource possédée par un scope. Sa destruction doit être déterministe. Une fermeture de scope invalide les callbacks et empêche toute livraison après destruction, sauf contrat explicite de drainage.

Les valeurs transportées par événement ne sont pas clonées implicitement. Le type et la multiplicité déterminent si elles sont empruntées, transférées ou partagées.

## 7. Intégration Hab

Hab garde son modèle MVU comme API d'application simple :
- les événements DOM deviennent des sources `Event<Message>` ;
- `fold/update` fait évoluer le modèle ;
- `Behavior<ViewTree>` dérive la vue ;
- le renderer applique les changements au DOM ;
- les effets sont interprétés dans des scopes explicites ;
- le disconnect d'un Custom Element ferme le scope du composant.

Cette intégration doit éviter une double source de vérité : le Model Heaven demeure propriétaire de l'état métier ; le DOM reflète le Behavior rendu.

Le renderer ne doit pas être réécrit avant d'avoir défini les transactions, la stabilité des identités DOM et les règles de cycle de vie.

## 8. Intégration River

River ne définit pas la sémantique FRP. Il fournit :
- ordonnanceur fair et wakeups event-driven ;
- timers et horloges hôtes ;
- scopes et annulation ;
- transport des événements entre tâches ;
- backpressure et limites de mémoire ;
- continuation possédée pour les effets asynchrones.

La continuation doit être reprise avec les garanties d'ownership décrites dans le contrat River. Une suspension de budget ou un redémarrage d'évaluation ne constitue pas une reprise FRP.

## 9. Opérateurs et périmètre MVP

MVP pur et déterministe :
- Event : map, filter, merge, once, never, tag, attach/snapshot ;
- Behavior : constant, map, apply, sample ;
- intégration : fold/hold pour dériver un Behavior depuis un Event ;
- clocks simulées pour tests déterministes ;
- transaction explicite, propagation glitch-free ;
- scopes d'abonnement avec destruction vérifiable.

Après MVP :
- switch/dynamic switching ;
- debounce/throttle avec horloges explicites ;
- combineLatest ;
- feedback/delay avec garde de causalité ;
- sources asynchrones et sinks avec backpressure ;
- ponts DOM, Fetch, WebSocket, timers et streams ;
- scheduler multi-tâches.

Ne pas commencer par les opérateurs asynchrones : ils dépendent du contrat de base des horloges, transactions et abonnements.

## 10. Stratégie de vérification

Tests sémantiques requis :
- ordre stable d'événements simultanés ;
- absence de glitches sur deux dépendances modifiées dans une transaction ;
- propagation paresseuse et absence de recomputation inutile ;
- comportement constant et sample aux frontières de tick ;
- merge avec ordre et horloges distinctes ;
- cycles refusés sans feedback explicite ;
- annulation et absence de livraison après destruction ;
- absence de fuite d'abonnement après reconnect/disconnect ;
- limites de buffer et politiques de backpressure ;
- comparaison entre interpréteur, MIR et backends ;
- tests property-based avec horloge virtuelle.

Chaque garantie doit être étiquetée : spécifiée, implémentée, testée, validée différentiellement ou formellement prouvée.

## 11. Roadmap

- **FRP-0 — sémantique :** types Event/Behavior, horloges, transactions et ordre déterministe.
- **FRP-1 — noyau pur :** graphe de dépendances, invalidation, propagation sans glitches, horloge virtuelle.
- **FRP-2 — QTT :** ownership des abonnements, scopes, destruction et partage.
- **FRP-3 — Hab :** adapter MVU vers Event/Behavior, cycle de vie Web Components.
- **FRP-4 — River :** timers, wakeups, cancellation, sources asynchrones et backpressure.
- **FRP-5 — vérification/performance :** différentiel, fuzz, mesures CPU/mémoire/latence et preuve des invariants ciblés.

## 12. Sources internes à lire conjointement

- `hab/component.hvn` : noyau MVU pur.
- `hab/app.hvn` : composition d'applications et dispatch.
- `hab/web/router.hvn` : routeur fonctionnel minimal.
- `docs/spec/_resource_aware_streams.md` : distinction streams, async, ownership et propagation réactive.
- `docs/spec/_effects.md` : état réel de perform/handle et absence de reprise exacte.
- `docs/spec/_hab_web_components.md` : frontière DOM et cycle de vie.
- `docs/spec/_continuations.md` : contrats de continuation River.

## Conclusion

Hab n'offre pas encore une couche FRP complète. La cible recommandée est une API temporelle discrète, fonctionnelle, déterministe, transactionnelle et event-driven, construite sur le substrat réactif de Heaven. Heaven conserve la sémantique typée et les primitives générales ; Hab les spécialise pour les applications et les interfaces Web ; River exécute les effets et les sources asynchrones. Les streams, effets, River et Web Components restent reliés par des adaptateurs typés sans perdre leurs sémantiques distinctes.
