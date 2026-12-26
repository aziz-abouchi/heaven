# Invariants de durée de vie de l'EGraph

**Statut :** contrat d'implémentation pour les buffers EGraph ; couverture en cours.

## Propriété des buffers

Un `EGraph` possède deux niveaux de stockage dynamique :

- `classes.items` contient les structures `EClass` ;
- chaque `EClass.nodes.items` est un buffer indépendant de `Id`.

Deux mutations peuvent invalider des emprunts :

1. `addExpr` peut ajouter une classe et réallouer `classes.items`. Tout pointeur `*EClass` devient alors invalide.
2. `merge(a, b)` choisit un représentant et ajoute les nœuds de l'ancienne classe dans le buffer `nodes` du représentant. Si ce buffer est celui qu'une boucle parcourt, `nodes.items` peut être réalloué pendant l'itération.

La stabilité du buffer interne ne découle pas de la stabilité de la structure `EClass`, et inversement.

## Règle normative d'itération

Toute boucle qui peut appeler `addExpr`, `merge`, `rebuild` ou une opération qui les déclenche doit :

1. canonicaliser l'identifiant de classe ;
2. copier les IDs de nœuds avec `snapshotClassNodes` avant la première mutation ;
3. parcourir uniquement cette copie ;
4. ne conserver aucun pointeur `*EClass` au-delà d'une mutation ;
5. reacquérir la classe via son identifiant après chaque mutation.

`EGraph.snapshotClassNodes(class)` retourne une copie possédée par l'appelant. L'appelant doit la libérer avec l'allocateur de l'EGraph. Cette copie représente l'ensemble des nœuds au début de la passe ; les nœuds ajoutés pendant la passe seront examinés lors d'une itération ultérieure.

Les chemins de saturation qui fusionnent puis interrompent immédiatement le scan doivent conserver cette discipline de rescan : aucune vue empruntée ne traverse une fusion.

## Chemins couverts

- `src/core/commands/cas.zig::simplifyWithEGraph` : snapshot avant le parcours des nœuds d'une classe.
- `src/core/transform.zig` : snapshot avant le parcours des nœuds pendant la saturation de réécriture.
- `src/inference/eqsat/egraph.zig` : test qui réduit la capacité du représentant à un slot, force sa croissance pendant `merge` et vérifie que le snapshot reste valide.

## Ce que ce contrat ne garantit pas

- La saturation EGraph n'est pas automatiquement une preuve acceptée par le noyau Peano.
- Les snapshots ne prouvent pas la correction sémantique des règles de réécriture.
- L'audit des autres chemins (`extract`, `exportToJson`, `rebuild`, visualisation et réécrivains alternatifs) reste à poursuivre.
- Les IDs restent valides seulement tant que le Store propriétaire conserve ses nœuds ; ce contrat EGraph ne remplace pas l'audit Store de l'issue #38.

Voir aussi l'issue [#121](https://github.com/aziz-abouchi/heaven/issues/121) et le contrat Store [#38](https://github.com/aziz-abouchi/heaven/issues/38).
