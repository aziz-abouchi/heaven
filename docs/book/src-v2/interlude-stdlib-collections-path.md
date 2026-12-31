# Interlude — Première référence de la bibliothèque standard

> **Périmètre de cette livraison :** collections et chemins lexicaux.
> Cette page documente les modules ajoutés avec la PR #927. Leur statut
> reste expérimental jusqu'à validation CI et intégration ; consulter
> le dépôt pour le statut courant.

La bibliothèque standard n'est pas une collection de fonctions magiques :
ses modules doivent rester du code Heaven lorsque l'opération est pure,
et ne demander une capability que lorsqu'ils franchissent une frontière
du système. Cette première tranche illustre les deux idées.

## 1. Collections — `stdlib/collections/list.hvn`

Le module fournit des algorithmes génériques sur le type algébrique canonique `List a` de `core/std/list.hvn` (`nil` / `cons`), et non sur les tuples.

| Fonction | Rôle | Coût attendu |
|---|---|---|
| `list_length xs` | Nombre d'éléments | O(n), pas de nouvelle liste |
| `list_reverse xs` | Inverse l'ordre | O(n), cellules de résultat |
| `list_append xs ys` | Concatène deux listes | O(n) sur `xs`, partage le suffixe `ys` |
| `list_map f xs` | Transforme chaque élément | O(n), cellules de résultat |
| `list_filter p xs` | Garde les éléments acceptés | O(n), cellules pour les éléments retenus |
| `list_foldl f z xs` | Réduction de gauche à droite | O(n), accumulateur |
| `list_foldr f z xs` | Réduction de droite à gauche | O(n), profondeur récursive potentielle |
| `list_take n xs` | Préfixe de longueur au plus n | O(min(n, longueur)), cellules de résultat |
| `list_drop n xs` | Suffixe après n éléments | O(min(n, longueur)), partage du suffixe |
| `list_any p xs` | Existence d'un élément accepté | Court-circuit possible |
| `list_all p xs` | Tous les éléments sont acceptés | Court-circuit possible |
| `list_find p xs` | Premier élément accepté, ou `None` | Court-circuit possible |
| `list_zip xs ys` | Paires jusqu'à la liste la plus courte | O(min(n, m)), cellules de résultat |

Exemples :

```heaven
import "core/std/list.hvn" as List
import "stdlib/collections/list.hvn" as Collections

xs = List.cons 1 (List.cons 2 (List.cons 3 List.nil))
Collections.list_map (lambda x (+ x 1)) xs
-- List.cons 2 (List.cons 3 (List.cons 4 List.nil))

Collections.list_take 2 xs
-- List.cons 1 (List.cons 2 List.nil)

Collections.list_zip xs xs
-- List.cons (pair 1 1) (List.cons (pair 2 2) (List.cons (pair 3 3) List.nil))
```

Les fonctions sont pures : elles ne font aucun appel système et ne
requièrent aucune capability. Les opérations qui construisent une liste
allouent des cellules ; `list_drop` renvoie un suffixe existant et
`list_append` peut partager son second argument. `list_length` renvoie un
entier machine (pas le compteur Peano `zero`/`succ` du module CoreList). Les implémentations
sont récursives : sauf garantie explicite du compilateur, ne suppose pas
une élimination de récursion terminale. Pour des listes non fiables ou
très grandes, borne la taille d'entrée et le budget de calcul.

## 2. Chemins — `stdlib/path.hvn`

Ce module fournit des opérations **lexicales** sur des chaînes avec le
séparateur `/` :

- `path_is_empty p`, `path_is_absolute p`
- `path_basename p`, `path_dirname p`, `path_extension p`
- `path_join left right`

Exemples :

```heaven
import "stdlib/path.hvn" as P

P.path_basename "src/compiler/main.hvn"
-- "main.hvn"

P.path_dirname "src/compiler/main.hvn"
-- "src/compiler"

P.path_extension "archive.tar.gz"
-- ".gz"

P.path_join "src/compiler" "main.hvn"
-- "src/compiler/main.hvn"
```

La convention est volontairement limitée : séparateur POSIX `/`,
pas d'accès au système de fichiers, pas de résolution de liens
symboliques, pas de consultation du répertoire courant et pas de
normalisation de `.`, `..` ou des séparateurs répétés au milieu du
chemin. Un opérande droit absolu remplace le gauche. Le résultat de
`path_join` est une concaténation lexicale, pas une preuve que le
chemin est sûr ou qu'il désigne un fichier existant.

**Contrat des cas limites :** `path_basename "/"` et `path_basename "////"` retournent `"/"` ; `path_dirname ""` retourne `"."` ; `path_dirname "///file"` retourne `"/"`. `path_join "src/core" ""` retourne `"src/core"` et `path_join "" ""` retourne `""`. Les séparateurs finaux sont parcourus par indices, sans créer une sous-chaîne à chaque slash ; `basename`/`dirname` font au plus une allocation de sous-chaîne. Les scans récursifs peuvent toutefois consommer une pile O(n) sur une entrée de longueur n : borne les chemins non fiables. Les choix sémantiques sont désormais explicités et testés ; le benchmark de chemins longs et le suivi de la profondeur de pile restent dans [#936](https://github.com/aziz-abouchi/heaven/issues/936).

### Optimisation de `path_extension`

La fonction calcule maintenant directement l'index du dernier point dans le basename, sans matérialiser le basename comme chaîne temporaire. L'ancienne séquence créait d'abord le basename, puis l'extension ; la nouvelle ne matérialise que l'extension finale.

![Comparaison des matérialisations de sous-chaînes dans path_extension](images/53-path-extension-allocation.svg)

Le gain attendu est structurel : un appel à `string_substring` intermédiaire est supprimé. Ce n'est pas encore un gain de temps mesuré. Les scans restent récursifs, donc la profondeur de pile peut croître avec la longueur du chemin. Les benchmarks sur chemins longs et les mesures d'allocations restent nécessaires.

**Frontière de sécurité :** ne jamais utiliser ces helpers pour décider
qu'un accès fichier est autorisé. L'autorisation doit être effectuée
par l'API filesystem avec la capability appropriée ; normalisation,
symlinks et confinement doivent être traités à cette frontière.

## 3. Contrats et statut

Les tests de contrat correspondants sont :

- `tests/test_stdlib_list.hvn`
- `tests/test_stdlib_path.hvn`

Les cas limites couvrent notamment listes vides, bornes de `take/drop`,
longueurs différentes pour `zip`, chemins racine, séparateurs finaux,
dotfiles, extension composée et opérandes vides de `join`.

Cette page est une référence initiale, pas encore le catalogue complet
de la stdlib. Le suivi de couverture langage/API et des exemples CI est
centralisé dans [#935](https://github.com/aziz-abouchi/heaven/issues/935).
