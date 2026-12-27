# Propagateurs et cellules : état et trajectoire

**Statut :** bibliothèque Heaven V0/V1.2 existante ; moteur réactif incrémental non implémenté dans Heaven.

## État existant

lib/heaven_propagator.hvn et tests/test_propagator.hvn fournissent une abstraction fonctionnelle : cellules représentées par des paires (id, valeur), merge générique et variantes max/min/bool/union, fonctions de propagation directionnelle, chaînes de propagation, watch par fold et tests des lois de commutativité, associativité et idempotence.

Cette couche est pure et explicite : l'appelant applique les propagateurs. Elle ne contient pas de cellules mutables à identité stable, de graphe d'abonnements, d'invalidation automatique, de transactions atomiques, d'ordonnanceur, de scopes ou de gestion du cycle de vie.

src/core/react.zig est un moteur distinct de déclenchement de règles sur des faits de la matrice sémantique. Il ne constitue pas un runtime réactif d'interface.

## Distinction sémantique

Une join-semilattice convient à la propagation monotone d'information partielle. Elle ne modélise pas directement une valeur d'interface mutable de type « dernière valeur ». Ces usages ont des types distincts :
- Cell<A> pour un état versionné soumis à transactions ;
- KnowledgeCell<D> pour une information partielle ordonnée par connaissance, avec join et contradiction.

Un propagateur directionnel (A -> B) ne définit pas un propagateur de contraintes multidirectionnel. Ce dernier spécifie domaines, raffinements, monotonie, convergence, provenance et rétractation.

## Suite

Voir _reactive_cells_propagators.md pour le contrat global, _hab_reactive_engine.md pour le prototype navigateur, _reactive_compiler_lowering.md pour le compilateur et _river_reactive_scheduling.md pour River. Les anciennes affirmations « aucun code » et « TODO, prototype à venir » sont historiques et ne décrivent plus la bibliothèque actuelle.
