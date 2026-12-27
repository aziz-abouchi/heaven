# Propagateurs et cellules : état et trajectoire

**Statut :** bibliothèque Heaven V0/V1.2 existante et premier domaine d'information partielle ajouté ; moteur réactif incrémental natif non implémenté dans Heaven.

## État existant

lib/heaven_propagator.hvn et tests/test_propagator.hvn fournissent une abstraction fonctionnelle : cellules représentées par des paires (id, valeur), merge générique et variantes max/min/bool/union, fonctions de propagation directionnelle, chaînes de propagation, watch par fold et tests des lois de commutativité, associativité et idempotence.

lib/heaven_knowledge.hvn ajoute un domaine fini paramétrique : Unknown est le bottom, Known a porte une information, Conflict représente une contradiction. knowledge_join est un join sur ce domaine et knowledge_le expose l'ordre induit. Le test tests/test_knowledge_propagator.hvn couvre des exemples algébriques.

Cette extension est un prototype de domaine, pas encore une abstraction générique de domaines utilisateur. Les lois sont testées sur des exemples finis, pas prouvées pour toutes les valeurs ni toutes les implémentations de join.

La bibliothèque de base reste pure et explicite : l'appelant applique les propagateurs. Elle ne contient pas encore de cellules mutables à identité stable, de graphe d'abonnements, d'invalidation automatique, de transactions atomiques, d'ordonnanceur, de scopes ou de gestion du cycle de vie.

src/core/react.zig est un moteur distinct de déclenchement de règles sur des faits de la matrice sémantique. Il ne constitue pas un runtime réactif d'interface.

## Distinction sémantique

Une join-semilattice convient à la propagation monotone d'information partielle. Elle ne modélise pas directement une valeur d'interface mutable de type « dernière valeur ». Ces usages ont des types distincts :
- Cell<A> pour un état versionné soumis à transactions ;
- KnowledgeCell<D> pour une information partielle ordonnée par connaissance, avec join et contradiction.

Un propagateur directionnel (A -> B) ne définit pas un propagateur de contraintes multidirectionnel. Ce dernier spécifie domaines, raffinements, monotonie, convergence, provenance et rétractation.

## Suite

Voir _reactive_cells_propagators.md pour le contrat global, _hab_reactive_engine.md pour le prototype navigateur, _reactive_compiler_lowering.md pour le compilateur et _river_reactive_scheduling.md pour River. Les anciennes affirmations « aucun code » et « TODO, prototype à venir » sont historiques et ne décrivent plus la bibliothèque actuelle.
