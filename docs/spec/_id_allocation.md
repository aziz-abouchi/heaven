# Allocation des identifiants monotones

**Statut :** contrat appliqué aux holes Core, aux nœuds Matrix et aux tâches Green couverts par cette tranche. Ce document ne décrit pas un allocateur global partagé par tous les sous-systèmes.

## Invariants

1. Chaque espace d'identifiants est local à son composant. Une valeur de même représentation dans deux espaces n'implique pas une identité commune.
2. Un identifiant publié n'est jamais recyclé.
3. La valeur maximale du type est attribuée une fois si elle est représentable par le domaine.
4. L'épuisement est un état explicite. Aucun incrément ne doit déborder ni ramener le compteur à zéro.
5. La progression du compteur est postérieure à la publication réussie de l'objet identifié.
6. Si une allocation ou une publication échoue, l'identifiant candidat reste disponible et les ressources temporaires sont libérées.
7. Une opération qui peut échouer ne doit pas remplacer une entrée déjà publiée.

## Sentinelles et domaines

Les espaces n'ont pas tous la même convention :

- HoleState commence à zéro ; zéro est donc un identifiant valide. L'épuisement est mémorisé séparément dans le champ ids_exhausted.
- GreenScheduler commence à un ; zéro est réservé. L'épuisement est également mémorisé séparément afin que maxInt(u32) reste utilisable.
- Matrix commence à zéro ; zéro est valide. L'épuisement est séparé du compteur et la sérialisation delta doit inclure le dernier identifiant sans calculer maxInt(u32) + 1.
- Matrix.clear() peut réinitialiser les identifiants uniquement parce qu'il vide simultanément les nœuds, les index et les messages qui référencent les anciens identifiants.

Il serait incorrect d'imposer une sentinelle commune sans examiner le domaine sémantique de chaque type.

## Publication

Le schéma attendu est :

1. vérifier que l'espace n'est pas épuisé ;
2. sélectionner un candidat sans consommer le compteur ;
3. préparer les ressources et réserver la capacité nécessaire ;
4. publier l'entrée ;
5. seulement après publication, avancer le compteur ou marquer l'épuisement.

Les ressources préparées mais non publiées doivent être libérées sur chaque chemin d'erreur.

## Concurrence et confiance

Les implémentations concernées restent mono-thread. Le contrôle d'épuisement ne fournit ni atomicité inter-thread ni unicité entre instances. Avant un scheduler multi-worker, il faudra définir l'ownership du domaine d'identifiants ou introduire une primitive atomique dont la sémantique et le coût sont mesurés.

Les tests de frontière vérifient les comportements observables ; ils ne constituent pas une preuve formelle du noyau ni de l'ensemble du runtime.
