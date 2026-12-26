# QTT — gestion de la mémoire

![Trois régimes QTT](images/26-qtt-regimes.svg)

## 1. Le problème : qui libère ?

Un langage fonctionnel pur alloue. `map f xs` produit une
nouvelle liste. `filter p xs` une autre. Sans précaution, on a
un GC — efficace mais imprévisible — ou un refcount — prévisible
mais coûteux.

QTT (*Quantitative Type Theory*, Atkey 2018) propose une voie pour
exprimer la multiplicité d'utilisation des variables dans les types.
Combinée à une analyse de régions et d'ownership, elle peut aider le
compilateur à déterminer quoi effacer et quand réutiliser le stockage.
Une quantité QTT seule ne prouve pas la propriété d'une allocation.

> **État réel (2026-12-25).** Les bindings `let linear` et `let erased`
> disposent d'un contrôle syntaxique local dans les chemins concernés.
> `many` est une forme historique de binding sans contrainte. Les
> paramètres de fonction portent des annotations de quantité et de type
> conservées dans le HIR puis dans `expr.Store.FunctionSignature`.
> Le TypeChecker exploite les signatures complètement typées pour
> reconstruire un Π et rejeter les arguments de type incompatible.
> Les quantités sont conservées mais leur usage n'est pas encore vérifié :
> ce jalon n'est pas une QTT complète.

Trois régimes suffisent :

| annotation | intention | garantie actuelle |
|---|---|---|
| `linear` / `1` | usage unique | métadonnée ; contrôle local selon le chemin |
| `erased` / `0` | usage nul | contrôle local selon le chemin ; érasure runtime non uniforme |
| `ω` | usage non restreint | quantité syntaxique, sans vérification QTT complète |

## 2. Les trois multiplicités en Heaven

Syntaxe actuelle (contrôle syntaxique au parse) :

    let linear x = 42 in x + 1
    -- x utilisé une fois, propriétaire unique

    let erased proof = (big_computation 0) in 42
    -- proof jamais lu, effacé au runtime

    let many x = 42 in x + x
    -- x utilisé deux fois, comportement standard

Les formes `let linear` et `let erased` sont reconnues dans les chemins
concernés et font l'objet d'un comptage syntaxique local. `many` est
une ancienne notation de binding ; les quantités de paramètres de
fonction utilisent désormais `0`, `1`, `ω`, `linear` et `erased` :

    heaven> let linear x = 42 in x + 1
    "43"
    heaven> let erased proof = 99 in 42
    "42"
    heaven> let many x = 42 in x + x
    "84"

**Attention** : `let linear x = 42 in x + x` (deux usages, violation
de linéarité) passe **aussi** sans erreur — c'est précisément ce que
« pas enforced » signifie. Voir section « Ce qui manque ».

**Ce que ces annotations ne garantissent pas encore :**

- `linear` ne déclenche pas automatiquement une libération au dernier usage.
- `erased` ne garantit pas une suppression uniforme de la valeur dans
  tous les chemins d'évaluation.
- Les quantités ne pilotent pas encore le MIR, QBE ou WASM comme un
  système QTT intégré ; les signatures ne sont pas encore propagées au MIR.

### Application : `map` sans GC

Une fonction `linear` sur une liste linéaire :

    map_lin : (a -> b) -> 1 (List a) -> 1 (List b)

Chaque cellule d'entrée est consommée exactement une fois,
chaque cellule de sortie est créée une fois. Le compilateur peut
**réutiliser la mémoire** des cellules d'entrée pour les cellules
de sortie — c'est *drop-reuse* / FBIP (Perceus, 2021).

Propriété théorique : avec une analyse d'ownership complète et
une passe drop-reuse validée, cette transformation pourrait
réutiliser les cellules et éviter certaines allocations.

Heaven ne garantit actuellement ni cette réutilisation, ni une
consommation mémoire constante pour `map_lin`.

## 3. Erasure — objectif à coût zéro

Dans une QTT complète, un terme de quantité zéro est vérifié
dans le contexte des types puis éliminé du programme exécuté.

    let erased proof = (theorem_commutativity 0) in
      compute_without_proof 0

Dans Heaven, le chemin de `src/core/expr_parser.zig` parse la
valeur puis retourne le corps sans créer le binding : la valeur
n'est donc pas évaluée dans ce chemin. Le test
`tests/qtt/erased_runtime.hvn` vérifie ce saut d'évaluation.

Cela ne démontre pas une érasure uniforme dans tous les chemins,
ni une suppression générale des preuves dans le code généré.
La proof irrelevance de `src/kernel/conversion.zig` est une
propriété de conversion du noyau, pas une passe d'érasure runtime.

### Application : `Vec` dépendant de taille

Un `Vec<n, a>` est une liste de longueur `n` connue à la
compilation. `append : Vec<m, a> -> Vec<n, a> -> Vec<m+n, a>`.
La preuve de `m+n` est erased. Le runtime n'a qu'à concaténer.

    append : (m : Nat) -> (n : Nat) -> 1 (Vec m a) -> 1 (Vec n a) -> 1 (Vec m+n a)

`m` et `n` sont erased (ils vivent dans les types). Les deux
`Vec` sont linear (chaque cellule consommée une fois).

## 4. Ownership linéaire — objectif, pas gestion mémoire livrée

Dans le modèle théorique, une valeur linéaire doit être utilisée
exactement une fois. Un système de types complet pourrait vérifier
cette propriété et permettre ensuite au compilateur d'insérer les
libérations appropriées.

    let linear fd = (io_open "f") in
      let data = (io_read fd 1024) in
        (io_close fd)

Dans Heaven, le contrôle local compte les occurrences syntaxiques
du nom dans le corps. Il ne prouve pas que `fd` est correctement
fermé, que chaque opération respecte une propriété d'ownership,
ou qu'une libération est insérée. Aucun `free` QTT n'est généré
automatiquement.

### Ce qui manque aujourd'hui

Les bindings `let linear` et `let erased` disposent d'un contrôle
syntaxique local dans le chemin concerné de
`src/core/expr_parser.zig` : `countSymUses` compte les usages et
le parseur retourne `error.LinearViolation` si le nombre attendu
n'est pas respecté. `many` n'impose aucune contrainte.

Ce contrôle local n'est pas un vérificateur QTT global : il ne
vérifie ni les signatures de fonctions, ni les usages à travers
les appels, ni la propriété mémoire, ni l'insertion de libérations.

Ce qui reste :

- Propager les quantités des paramètres dans le Core.
- Vérifier les signatures et les corps dans le système de types.
- Définir les règles de consommation à travers les appels.
- Insérer les libérations au dernier usage lorsque c'est sûr.
- Implémenter et valider le drop-reuse / FBIP.

## 5. Drop-reuse — optimisation future

Considérons une transformation de liste qui, dans un langage
doté d'une analyse d'ownership et de multiplicités, pourrait
réutiliser une cellule après avoir prouvé que son ancienne valeur
n'est plus nécessaire :

    step : 1 (List a) -> 1 (List a)
    step (cons x xs) = (cons (f x) (step xs))
    step nil = nil

Le principe théorique est de remplacer une séquence de libération
puis allocation par une réécriture sûre de la cellule existante.
C'est l'idée de drop-reuse / FBIP étudiée notamment par Perceus.

Heaven ne possède pas actuellement la passe qui établit ces
conditions et réalise cette réutilisation. On ne peut donc pas
affirmer que `step` utilise une mémoire constante ou évite les
allocations.

### Application théorique : concat

    append_lin : 1 (List a) -> 1 (List a) -> 1 (List a)
    append_lin nil ys = ys
    append_lin (cons x xs) ys = (cons x (append_lin xs ys))

Cette signature illustre les multiplicités souhaitées. Sans
propagation au Core, vérification des clauses et passe de
drop-reuse, Heaven ne garantit ni réutilisation des cellules ni
allocation en O(1).

## 6. État réel des fonctionnalités

| Fonctionnalité | État | Preuve / limite |
|---|---|---|
| `let linear` | ⚠️ partiel | comptage syntaxique local dans `expr_parser.zig` |
| `let erased` | ⚠️ partiel | valeur parsée puis sautée dans le chemin testé |
| `let many` | ⚠️ historique | aucune contrainte de multiplicité |
| `LinearViolation` | ⚠️ partiel | erreur déclenchée par le contrôle local |
| Quantités des paramètres | ⚠️ syntaxe/HIR | métadonnées conservées, non propagées au Core |
| Vérification QTT complète | ❌ | — |
| Injection `drop` | ❌ | — |
| Drop-reuse / FBIP | ❌ | — |
| Proof irrelevance | ⚠️ distinct | conversion du noyau, pas une preuve d'érasure runtime |

`tests/qtt/erased_runtime.hvn` vérifie le saut d'évaluation dans
le chemin testé. `tests/qtt/let_quantities_viol.hvn` regroupe des
cas de violation attendus et figure dans la liste des échecs connus.
Ces tests ne démontrent pas une vérification uniforme dans tous
les chemins d'exécution.

### Ce que la syntaxe permet déjà

    -- Exemple illustratif : binding linéaire
    countdown n =
      let linear i = n in
        let rec loop i =
          if i == 0 then 0 else loop (i - 1)
        in loop i

    -- Exemple illustratif : binding erased
    safe_div x y =
      let erased nonzero = (check_nonzero y 0) in
        x / y

    -- Exemple illustratif : ancien binding many
    twice x =
      let many v = x in
        v + v

Ces exemples illustrent la syntaxe des bindings. Ils ne démontrent
pas une vérification QTT complète ni une optimisation mémoire.
Le comportement effectif dépend du chemin d'analyse utilisé.

## 7. À retenir

- QTT décrit une discipline de quantification des usages ; elle
  peut servir de fondement à une gestion mémoire sans GC.
- `linear` exprime un usage exactement une fois. Dans Heaven,
  seul un contrôle syntaxique local est actuellement disponible.
- `erased` exprime un usage nul. Un chemin du parseur saute
  l'évaluation de la valeur, sans garantir une éradication uniforme.
- `many` reste une ancienne forme de binding sans contrainte ;
  `ω` est la quantité non restreinte dans les paramètres.
- Drop-reuse et FBIP sont des objectifs d'optimisation, pas des
  garanties actuelles de Heaven.

Le chapitre 02 présente les fondements théoriques (Girard,
Atkey, Perceus). Ce chapitre distingue ces fondements des
mécanismes effectivement présents dans Heaven. La propagation
au Core, la vérification des fonctions et l'exploitation par
les backends restent à réaliser.

## Dans Heaven aujourd'hui (2026-12-08)

Il faut distinguer trois niveaux :

1. **Bindings `let`** : `linear` et `erased` ont un contrôle syntaxique
   local dans certains chemins du parseur. Ce contrôle n'est pas une
   vérification QTT globale.
2. **Paramètres de fonction** : le parseur Tree-sitter accepte les
   quantités `0`, `1`, `ω`, `linear` et `erased`. Le lowerer les conserve
   dans `ast.FunctionParam`, avec les annotations de type éventuelles.
3. **Sémantique** : ces métadonnées ne sont pas encore propagées au Core,
   vérifiées par le type-checker, ni exploitées de façon uniforme par les
   backends.

`LinearChecker` (`src/core/types.zig`) est un mécanisme distinct,
accessible par la commande shell `cmdQTT`. Son existence ne prouve pas
que le contrôle QTT est intégré au pipeline de compilation des fonctions.

La façade `lib/qtt/linear.hvn` et ses tests restent des prototypes de
tracking. Ils ne constituent pas une preuve d'érasure runtime ou de
drop-reuse automatique.

**À faire :** propagation des quantités dans le Core, vérification des
usages dans le contexte des fonctions, politique explicite pour les
annotations partielles, puis intégration MIR et backends.


## Mise à jour — signatures Core et régions (2026-12-25)

La tranche M0a est maintenant fusionnée. `CoreLowerer` conserve les
signatures prises en charge dans `Store.FunctionSignature` :
paramètres ordonnés, quantité éventuelle, type éventuel et type de
retour. Pour une signature complètement typée, le TypeChecker reconstruit
un type Π et vérifie le type des arguments. Un appel de fonction avec
un argument incompatible est rejeté.

Ce résultat est plus fort que la simple conservation AST/HIR, mais
plus faible qu'une vérification QTT complète :

- les quantités sont conservées, mais l'analyse des usages 0/1/ω n'est
  pas encore intégrée ;
- les signatures ne sont pas encore propagées au MIR ;
- l'érasure uniforme et le drop-reuse restent non garantis ;
- les chemins de fallback qui ne savent pas conserver les annotations
  les rejettent explicitement.

Le DataStack borné de l'interpréteur MIR est désormais fusionné
(région de 16 MiB par défaut, alignement, adresses stables et marks).
Les régions QBE et WASM sont désormais fusionnées après CI verte (PR #45 et #46). Elles restent des régions monotones à durée de vie processus/instance, non un modèle de propriété multi-scopes.

Voir `docs/spec/_qtt_fn_design.md`, `docs/spec/_memory_regions.md`
et le chapitre 29 du livre v2.
