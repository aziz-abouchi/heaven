# Chapitre 29 — Mémoire : multiplicités et état réel de QTT

> **Piège d'entrée.** Ce chapitre ne décrit pas un système complet
> de gestion mémoire par QTT. Heaven possède des contrôles syntaxiques
> locaux pour certains bindings `let`, et conserve les quantités et
> annotations de type des paramètres dans son AST/HIR. Ces éléments
> ne constituent ni une vérification QTT globale, ni une garantie
> d'ownership, d'érasure uniforme ou de drop-reuse.

## 1. Le problème : qui libère ?

Un langage fonctionnel pur alloue. `map f xs` produit une nouvelle liste.
`filter p xs` une autre. Sans précaution, plusieurs stratégies sont
possibles :

| Option | Coût | Prévisibilité |
|---|---|---|
| **GC** | variable, avec pauses possibles | dépend du runtime |
| **Refcount** | coût de comptage | dépend du partage |

QTT (*Quantitative Type Theory*) permet d'exprimer dans les types
combien de fois une valeur peut être utilisée. Associée à une analyse
d'ownership et à une transformation mémoire, cette information peut
permettre de raisonner sur les libérations et les réutilisations.

Cette propriété est théorique : une annotation de multiplicité ne
suffit pas, à elle seule, à libérer ou réutiliser une allocation.

> **État réel (2026-12-25).** Dans le chemin concerné de
> `src/core/expr_parser.zig`, `countSymUses` contrôle localement
> `linear` (`uses == 1`) et `erased` (`uses == 0`). `many` n'impose
> aucune contrainte. Pour `erased`, la valeur est parsée puis le corps
> est retourné sans évaluer cette valeur dans ce chemin.
>
> La grammaire des paramètres accepte `0`, `1`, `ω`, `linear` et
> `erased`. Depuis M0a (PR #48), `Store.FunctionSignature` conserve
> les paramètres, leurs quantités/types et le type de retour. Le
> TypeChecker reconstruit un type Π pour les signatures complètement
> annotées et rejette les arguments de type incompatible. Les quantités
> ne sont pas encore enforcees ; les signatures ne sont pas propagées
> au MIR et tous les chemins historiques ne sont pas encore couverts.

## 2. Les multiplicités : bindings et paramètres

Pour les bindings `let`, trois formes historiques sont reconnues :

    let erased proof = (big_computation 0) in 42
    let linear x = 42 in x
    let many x = 42 in x + x

Dans le chemin de contrôle local décrit plus haut :
- `linear` exige exactement une occurrence syntaxique du nom ;
- `erased` exige zéro occurrence et saute l'évaluation de sa valeur ;
- `many` n'impose aucune contrainte.

Pour les paramètres de fonction, la grammaire accepte `0`, `1`,
`ω`, `linear` et `erased`, avec des annotations de type :

    fn quantities(0 a: Int, 1 b: Bool, ω c: Int,
                  linear d: Int, erased e: Type) -> Int = 0

Depuis M0a (PR #48), les signatures des fonctions prises en charge sont
propagées au Core Store. Le TypeChecker reconstruit un type Π pour les
signatures complètement annotées et vérifie la compatibilité des arguments.
Les quantités sont conservées mais leur nombre d'utilisations n'est pas encore
vérifié ; les signatures ne sont pas encore propagées au MIR.

Un résultat obtenu avec `heaven run` sur un binding `let` démontre le
comportement de ce chemin d'exécution, pas l'application globale des
multiplicités aux paramètres de fonction.

La déclaration HIR conserve chaque paramètre sous la forme
`FunctionParam` (nom, quantité optionnelle, type optionnel) ainsi que
l'annotation du type de retour. `many` reste une forme de binding
historique : elle n'est pas acceptée par la grammaire des quantités
de paramètres.

## 3. Erasure : objectif et comportement actuel

Dans une QTT complète, une expression de quantité zéro est
vérifiée dans le contexte des types, puis éliminée du programme
exécuté. Une preuve peut ainsi ne produire aucun travail runtime.

Dans Heaven, le chemin concerné de `src/core/expr_parser.zig`
parse la valeur d'un binding `erased`, vérifie localement que son
nom n'est pas utilisé, puis retourne le corps sans évaluer cette
valeur. `tests/qtt/erased_runtime.hvn` teste ce comportement.

Cette observation est limitée à ce chemin. Elle ne prouve pas
une élimination uniforme dans le REPL, le Core ou les backends.
Les signatures prises en charge sont propagées au Core et les types
d'arguments sont vérifiés lorsqu'elles sont complètement annotées.
Les quantités ne sont toutefois pas enforcees et le MIR ne les transporte
pas encore.

## 4. Ownership linéaire : ce qui reste à construire

Dans un système de types linéaire complet, une valeur doit être
consommée conformément à sa multiplicité. Cette discipline peut
servir à déterminer quand une ressource peut être libérée.

Dans Heaven, le binding `let linear` bénéficie d'un contrôle
syntaxique local : le parseur compte les occurrences du nom et
rejette les cas où leur nombre diffère de un dans le chemin concerné.

Ce contrôle ne prouve pas qu'une ressource est correctement
transférée, fermée ou libérée. Il ne couvre pas les usages à
travers les appels et ne déclenche pas l'insertion automatique
d'un `free`. Les types d'arguments des signatures complètement annotées sont vérifiés
dans le Core ; l'usage des quantités ne l'est pas encore.

## 5. Drop-reuse : réutilisation mémoire théorique

Dans un système QTT complet, une fonction de concaténation
pourrait réutiliser les cellules d'une liste linéaire au lieu
de reconstruire toute la structure.

    append_lin xs ys =
      match xs with
      | Nil -> ys
      | Cons x rest -> Cons x (append_lin rest ys)

Si l'analyse d'ownership prouve que les anciennes cellules
ne sont plus nécessaires, une passe drop-reuse pourrait
réutiliser leur mémoire.

**État de Heaven :** aucune passe drop-reuse n'est actuellement
validée. Les signatures et quantités sont conservées dans le Core Store,
mais l'usage des quantités n'est pas encore vérifié et le compilateur ne
garantit donc pas cette réutilisation.
Cet exemple décrit un objectif d'optimisation, pas une propriété
du code généré.

## 6. État réel (2026-12-25)

| Fonctionnalité | État |
|---|---|
| `let linear` | Contrôle syntaxique local : exactement un usage |
| `let erased` | Contrôle syntaxique local : aucun usage ; valeur sautée dans le chemin concerné |
| `let many` | Forme historique sans contrainte |
| Quantités des paramètres | Conservées dans AST/HIR et Core Store pour les signatures prises en charge |
| Propagation des signatures au Core | Implémentée pour les déclarations prises en charge (M0a, PR #48) |
| Vérification des types d'arguments | Implémentée pour les signatures complètement typées |
| Vérification d'usage des quantités 0/1/ω | Non implémentée |
| Propagation des signatures au MIR | Non implémentée (M0b) |
| Érasure uniforme dans tous les chemins | Non garantie |
| Drop-reuse mémoire | Non implémenté |

`countSymUses` réalise le contrôle local des bindings dans les
chemins de parsing concernés. `LinearChecker` existe dans
`src/core/types.zig`, mais il ne constitue pas une preuve que la
vérification QTT est intégrée à l'élaboration des fonctions.

Le test `tests/qtt/erased_runtime.hvn` vérifie le saut d'évaluation
dans le chemin testé. Il ne démontre pas une érasure uniforme
dans le REPL, le Core et les backends.

**Conclusion :** Heaven possède des contrôles syntaxiques locaux
et une syntaxe de quantités sur les paramètres. Il ne possède
pas encore un système QTT complet ni un gestionnaire mémoire
fondé sur ces multiplicités.

## 7. Piège : QTT ≠ langage linéaire

QTT et Rust expriment des disciplines différentes. Rust vérifie
les emprunts et les durées de vie à la compilation. QTT exprime
des quantités d'utilisation dans les types ; un compilateur peut
ensuite exploiter ces informations pour déterminer les usages,
l'effacement et les possibilités de réutilisation mémoire.

| Modèle | Vérification | Gestion mémoire |
|---|---|---|
| **Rust** | Borrow checker et lifetimes | `Drop` et règles d'ownership |
| **QTT complet** | Multiplicités dans le système de types | Érasure et optimisations générées par le compilateur |
| **Heaven actuel** | Comptage syntaxique local pour certains bindings | Aucune libération QTT ni drop-reuse garantie |

Le contrôle local de Heaven ne constitue ni un borrow checker,
ni une vérification QTT complète. Il ne prouve pas qu'une ressource
est libérée au dernier usage.

## 8. Capot : ce qu'il faudrait pour du vrai QTT

Les étapes restantes sont notamment :

| Étape | État |
|---|---|
| Contrôle syntaxique des bindings | Partiel : `linear` et `erased` ; `many` sans contrainte |
| Multiplicités dans le système de types | Partielle : signatures Π et vérification des types d'arguments pour les signatures complètement annotées |
| Multiplicités sur les paramètres | Quantités conservées dans le Core Store ; enforcement des usages absent |
| Érasure cohérente dans tous les chemins | Incomplète |
| Drop-reuse et exploitation mémoire | Non implémentés |

Il n'est donc pas pertinent d'annoncer un pourcentage d'avancement
ou un nombre de sessions restant sans mesure technique vérifiable.

> **Bilan :** les contrôles syntaxiques locaux existent. La QTT
> complète, l'érasure uniforme et l'exploitation mémoire restent
> des objectifs.

## 9. Régions physiques et modèle de durée de vie (2026-12-25)

Heaven ne vise ni GC traçant ni heap généraliste d'objets pour les valeurs du langage. Les allocations du compilateur bootstrap et le backing storage des régions utilisent encore des allocateurs hôtes ; ce n'est pas une garantie d'absence de toute réservation mémoire dynamique.

Trois implémentations bump sont maintenant intégrées :

| Cible | Mécanisme | Durée de vie / limite |
|---|---|---|
| Interpréteur MIR | `DataStack` borné, réservation par pages, `mark/rewind/reset` | par exécution, 16 MiB par défaut |
| QBE natif | région BSS 16 MiB, alignement 16 octets, `raw_free` no-op | durée de vie du processus, non thread-safe |
| WASM | mémoire linéaire, `$__bump`, `$region_top`, alignement 8, `memory.grow` | durée de vie de l'instance, pas de reset par acteur/tâche |

Les trois cibles partagent l'algorithme bump et doivent partager les invariants, mais pas nécessairement la même implémentation physique. La région QBE statique, la mémoire linéaire WASM et le DataStack MIR répondent à des contraintes différentes. Le contrat commun est décrit dans `docs/spec/_memory_regions.md`.

**Ce qui reste à démontrer :** analyse d'échappement, réutilisation sûre des checkpoints, propriété par tâche/acteur, transferts de régions, capture par continuations et enforcement QTT. Les allocateurs actuels ne constituent pas encore une preuve d'ownership ou de durée de vie.

## Exercices

1. Vérifier `countSymUses` dans `expr_parser.zig`.
2. Comparer le comportement de `let erased` dans `heaven run` et dans le REPL.
3. Examiner `LinearChecker` dans `src/core/types.zig` et identifier ses appelants.
4. Distinguer contrôle syntaxique, vérification de types et érasure runtime.

## QTT sur les paramètres de fonction — état (2026-12-25)

La décision syntaxique du 10 novembre a depuis été partiellement
implémentée. Après M0a (PR #48), les signatures prises en charge
sont propagées du HIR au Core Store, où le TypeChecker exploite les
signatures complètement typées.

Exemple de syntaxe reconnue par la grammaire Tree-sitter :

    fn quantities(0 a: Int, 1 b: Bool, ω c: Int,
                  linear d: Int, erased e: Type) -> Int = 0

Les quantités actuellement reconnues sont `0`, `1`, `ω`, `linear` et
`erased`. `many` ne fait pas partie de cette règle de grammaire.

Dans le HIR, chaque paramètre est représenté par `FunctionParam` :
nom, quantité optionnelle et type optionnel. Le type de retour est
également conservé sur les déclarations de fonction.

**Limite essentielle :** la propagation au Core ne signifie pas que
les quantités sont enforcees. Les signatures complètement annotées
permettent de vérifier les types d'arguments, mais les usages 0/1/ω
ne sont pas encore comptabilisés et le MIR ne transporte pas encore
les signatures.

| Étape | État |
|---|---|
| Syntaxe des quantités sur les paramètres | Implémentée dans Tree-sitter |
| Conservation quantité/type dans le HIR | Implémentée |
| Conservation de l'annotation de retour dans le HIR | Implémentée |
| Propagation des signatures HIR → Core Store | Implémentée (M0a, PR #48) |
| Vérification des types d'arguments | Partielle : signatures complètement annotées |
| Enforcement des quantités 0/1/ω | À faire (M0b) |
| Érasure des paramètres et exploitation MIR/backends | À faire |

La décision initiale est conservée comme historique dans
`docs/spec/_qtt_fn_design.md`, mais ses exemples et son statut ont été
révisés pour refléter l'implémentation actuelle.


## 9. Régions physiques et modèle de durée de vie (2026-12-25)

Heaven ne vise ni GC traçant ni heap généraliste d'objets pour les valeurs du langage. Les allocations du compilateur bootstrap et le backing storage des régions utilisent encore des allocateurs hôtes ; ce n'est pas une garantie d'absence de toute réservation mémoire dynamique.

Trois implémentations bump sont maintenant intégrées :

| Cible | Mécanisme | Durée de vie / limite |
|---|---|---|
| Interpréteur MIR | `DataStack` borné, réservation par pages, `mark/rewind/reset` | par exécution, 16 MiB par défaut |
| QBE natif | région BSS 16 MiB, alignement 16 octets, `raw_free` no-op | durée de vie du processus, non thread-safe |
| WASM | mémoire linéaire, `$__bump`, `$region_top`, alignement 8, `memory.grow` | durée de vie de l'instance, pas de reset par acteur/tâche |

Les trois cibles partagent l'algorithme bump et doivent partager les invariants, mais pas nécessairement la même implémentation physique. La région QBE statique, la mémoire linéaire WASM et le DataStack MIR répondent à des contraintes différentes. Le contrat commun est décrit dans `docs/spec/_memory_regions.md`.

**Ce qui reste à démontrer :** analyse d'échappement, réutilisation sûre des checkpoints, propriété par tâche/acteur, transferts de régions, capture par continuations et enforcement QTT. Les allocateurs actuels ne constituent pas encore une preuve d'ownership ou de durée de vie.

