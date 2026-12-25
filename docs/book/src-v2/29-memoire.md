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
> aucune contrainte. Ce contrôle reste local à ce chemin.
>
> La grammaire accepte `0`, `1`, `ω`, `linear` et `erased`.
> Depuis la tranche M0a fusionnée dans le Core, `Store.FunctionSignature`
> conserve les paramètres, leurs quantités/types et le type de retour.
> Le TypeChecker reconstruit un type Π pour les signatures complètement
> annotées et rejette un appel dont l'argument a un type incompatible.
> Les quantités sont conservées, mais leur usage n'est pas encore vérifié.
> Les signatures ne sont pas encore propagées au MIR ni à tous les chemins
> historiques d'évaluation.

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

Depuis `c61cc4b`, ces métadonnées sont conservées dans l'AST/HIR.
Elles ne sont toutefois pas propagées au Core ni vérifiées par
le type-checker.

Un résultat obtenu avec `heaven run` sur un binding `let` démontre
le comportement de ce chemin d'exécution, pas l'application de
multiplicités aux paramètres de fonction.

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
Les quantités des paramètres de fonction sont conservées au Core, mais
ne sont pas encore vérifiées par une analyse d'usage globale.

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
d'un `free`. Les quantités des paramètres ne sont pas encore vérifiées par le type-checker.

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
validée. Les quantités des paramètres sont conservées dans le Core,
mais leur usage n'est pas encore vérifié globalement et aucune preuve
d'ownership ne permet donc de garantir cette réutilisation.
Cet exemple décrit un objectif d'optimisation, pas une propriété
du code généré.

## 6. État réel (2026-12-25)

| Fonctionnalité | État |
|---|---|
| `let linear` | Contrôle syntaxique local : exactement un usage |
| `let erased` | Contrôle syntaxique local : aucun usage ; valeur sautée dans le chemin concerné |
| `let many` | Forme historique sans contrainte |
| Quantités des paramètres | Syntaxe et métadonnées conservées dans AST/HIR et Core Store |
| Propagation des signatures au Core | Implémentée pour les déclarations prises en charge |
| Vérification des types d'arguments | Implémentée pour les signatures complètement typées |
| Vérification d'usage des quantités | Non implémentée |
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
| Multiplicités dans le système de types | À intégrer |
| Multiplicités sur les paramètres | Conservées dans Core Store ; enforcement des usages absent |
| Érasure cohérente dans tous les chemins | Incomplète |
| Drop-reuse et exploitation mémoire | Non implémentés |

Il n'est donc pas pertinent d'annoncer un pourcentage d'avancement
ou un nombre de sessions restant sans mesure technique vérifiable.

> **Bilan :** les contrôles syntaxiques locaux existent. La QTT
> complète, l'érasure uniforme et l'exploitation mémoire restent
> des objectifs.

## Exercices

1. Vérifier `countSymUses` dans `expr_parser.zig`.
2. Comparer le comportement de `let erased` dans `heaven run` et dans le REPL.
3. Examiner `LinearChecker` dans `src/core/types.zig` et identifier ses appelants.
4. Distinguer contrôle syntaxique, vérification de types et érasure runtime.

## QTT sur les paramètres de fonction — état (2026-12-25)

La décision syntaxique du 10 novembre a depuis été partiellement
implémentée. Le commit `c61cc4b` conserve les annotations de quantité
et de type dans le HIR.

Exemple de syntaxe reconnue par la grammaire Tree-sitter :

    fn quantities(0 a: Int, 1 b: Bool, ω c: Int,
                  linear d: Int, erased e: Type) -> Int = 0

Les quantités actuellement reconnues sont `0`, `1`, `ω`, `linear` et
`erased`. `many` ne fait pas partie de cette règle de grammaire.

Dans le HIR, chaque paramètre est représenté par `FunctionParam` :
nom, quantité optionnelle et type optionnel. Le type de retour est
également conservé sur les déclarations de fonction.

**Limite essentielle :** cette conservation syntaxique ne signifie pas
que les annotations sont vérifiées. Le lowerer vers le Core utilise
actuellement les noms des paramètres, mais ne transmet pas encore leurs
types et quantités. Le type-checker ne vérifie donc pas ces contrats et
les backends ne les exploitent pas.

| Étape | État |
|---|---|
| Syntaxe des quantités sur les paramètres | Implémentée dans Tree-sitter |
| Conservation quantité/type dans le HIR | Implémentée |
| Conservation de l'annotation de retour dans le HIR | Implémentée |
| Propagation des signatures HIR → Core Store | Implémentée (PR #48, M0a) |
| Vérification des types d'arguments | Partielle : signatures complètement typées |
| Vérification des usages 0/1/ω | À faire |
| Propagation des signatures au MIR | À faire (M0b) |
| Érasure des paramètres et exploitation backend | À faire |

La décision initiale est conservée comme historique dans
`docs/spec/_qtt_fn_design.md`, mais ses exemples et son statut ont été
révisés pour refléter l'implémentation actuelle.


## Modèle de régions mémoire — état (2026-12-25)

Heaven vise l'absence de GC traçant et de heap généraliste d'objets
pour les valeurs du langage. Cela ne signifie pas que le compilateur
bootstrap n'utilise aucune allocation hôte : les métadonnées Zig et
les réservations de backing storage utilisent encore des allocateurs.

Le DataStack de l'interpréteur MIR est désormais fusionné : région
bornée de 16 MiB par défaut, réservations alignées, adresses stables,
marks/rewind/reset et suivi du pic. Il s'agit d'une région par exécution,
pas encore d'une inférence de régions multi-propriétaires à la Goose.

La région QBE BSS statique de 16 MiB, alignée à 16 octets, est fusionnée
(PR #45, CI verte). Elle reste globale au processus et non thread-safe.
Le bump allocator WASM préexistant est renforcé et fusionné (PR #46, CI verte) ;
il reste une région monotone par instance, sans reset par tâche/acteur. Ces backends ne sont pas
interchangeables et ne partagent pas encore un contrat runtime commun. Le contrat commun, les garanties
et les limites sont décrits dans `docs/spec/_memory_regions.md`.

