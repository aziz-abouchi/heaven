# Hab Behavior/Event V1

**Statut :** prototype implémenté dans le runtime JavaScript, tests Node ajoutés ; contrat limité à la sémantique transactionnelle décrite ici.

## Modèle

Hab conserve un seul graphe réactif : `Cell`, `Derived`, `Effect` et `Propagator`. Les abstractions FRP `Behavior` et `Event` sont des façades au-dessus de ce graphe, pas un second scheduler ni un second système de dépendances.

- `Behavior` représente une valeur échantillonnable à l'instant courant.
- `Event` représente une séquence de notifications explicites.
- `hold(event, initial)` construit un Behavior dont la dernière notification devient la valeur courante.
- `map(fn)` et `combine(left, right, fn)` construisent des comportements dérivés paresseux, invalidés par les mêmes Cells.
- `changes` publie les valeurs observées après propagation et commit d'une transaction.

## Sémantique transactionnelle

Les écritures d'un Behavior utilisent les transactions Cell existantes. Les observateurs `changes` voient la valeur stabilisée après commit, pas les écritures intermédiaires d'une transaction. Plusieurs écritures sur le même Behavior dans une transaction produisent donc au plus une notification de changement de valeur finale, si cette valeur diffère de la précédente.

Les notifications explicites d'un Event conservent leur ordre d'émission. `hold` les transforme en écritures de Cell ; si plusieurs notifications surviennent dans une transaction englobante, la valeur finale retenue est celle de la dernière notification, tandis que le graphe dérivé ne s'exécute qu'après le commit.

## API

- `behavior(initial, options?)` : crée un Behavior mutable.
- `sample()` / `get()` : lit sa valeur courante.
- `set(value)` / `update(fn)` : modifie un Behavior mutable.
- `map(fn, options?)` : dérive un Behavior en lecture seule.
- `combine(a, b, fn, options?)` : combine deux Behaviors en lecture seule.
- `hold(event, initial, options?)` : transforme un Event en Behavior.
- `changes.subscribe(listener)` : observe les valeurs commitées.
- `dispose()` : libère l'observateur, l'abonnement éventuel et la source.

## Limites explicites

- Aucun temps physique, horloge logique, timestamp ou scheduler d'événements n'est introduit.
- Aucun debounce, throttle, sampling périodique, switching ou intégration temporelle n'est encore fourni.
- Les événements sont synchrones et ordonnés ; ils ne constituent pas une garantie de livraison distribuée.
- La propagation est bornée par le budget existant. Ce prototype n'est pas une preuve formelle de lois FRP.
- Le runtime JavaScript est un adaptateur de bootstrap ; la sémantique doit ensuite être exprimée dans Heaven/River sans dépendance permanente au JavaScript.

## Tests

`hab/tests/reactive.test.js` couvre le sampling, map, combine, hold, publication après commit, écrasement des écritures intermédiaires et disposal. Les tests Node sont empiriques et ne remplacent pas une preuve de préservation.
