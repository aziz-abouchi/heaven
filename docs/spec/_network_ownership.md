# Réseau — propriété des messages et cycle de vie

État : implémentation en cours, 17 décembre 2026.

## Contrat de propriété

Les files réseau appliquent un contrat explicite :

1. `push` duplique le payload avant de le conserver. En cas d'échec,
   l'appelant conserve son buffer et la file ne prend rien en charge.
2. `pop` transfère le payload au consommateur. Celui-ci devient
   responsable de sa libération.
3. Une éviction (file pleine) libère le payload et le nœud évincés.
4. `deinit`, `discardAll` et les chemins d'arrêt libèrent les messages
   encore détenus par la file.
5. Les opérations sur la longueur et les mutations concurrentes sont
   protégées par le verrou de la file.

Les files de commandes suivent le même principe : les producteurs
copient les données publiées ; le consommateur récupère les éléments
avec `takeAll`, ou l'arrêt les détruit avec `discardAll`.

## Cycle de vie

L'arrêt doit respecter cet ordre :

- empêcher l'arrivée de nouveaux messages ;
- arrêter ou réveiller les producteurs et consommateurs ;
- joindre les threads concernés ;
- vider les files restantes ;
- libérer les payloads, nœuds et ressources associées.

Une file ne doit pas être détruite pendant qu'un producteur peut encore
y publier un message.

## Pont WebRTC

Le pont expose un callback de réception et décode l'enveloppe binaire :

| Plage | Contenu |
|---|---|
| `0..16` | identifiant du pair |
| `16` | type de message |
| `17..25` | timestamp little-endian |
| `25..` | payload |

Les types reconnus sont 1 à 6. Les enveloppes trop courtes et les types
inconnus sont rejetés. Le payload est copié avant sa mise en file et
libéré si la publication échoue.

## Frontière d'implémentation

L'interface de callback et le décodage ne prouvent pas à eux seuls
qu'un transport WebRTC natif fonctionne. Le backend natif actuellement
sélectionné reste un stub ; l'intégration effective de libdatachannel
n'est donc pas revendiquée ici. Les chemins WASM/JS qui décodent déjà
l'enveloppe ne doivent pas effectuer un second décodage.

## Vérifications

Le build natif et la suite `zig build test --summary all` ont été
validés le 17 décembre 2026 : 542 tests réussis, 1 ignoré.
Les tests différentiels multi-backends doivent être relancés après
les dernières modifications avant publication du jalon.
