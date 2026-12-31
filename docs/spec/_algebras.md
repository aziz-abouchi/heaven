# Specification -- Algebres (Fantasy Land pour Heaven)

**Statut au 2026-12-30** : partiellement implémenté. Le module `stdlib/fantasy_land.hvn` contient des déclarations `class` / `instance` et un dispatch explicite à l'exécution. La résolution générique statique des contraintes et la couverture complète de Fantasy Land ne sont pas livrées.
**Référence** : https://github.com/fantasyland/fantasy-land
**Portée actuelle** : voir la matrice des instances réellement présentes dans `stdlib/fantasy_land.hvn` ; les sections ci-dessous conservent aussi des objectifs historiques.

---

## État d'implémentation vérifié — 2026-12-30

La source actuelle est `stdlib/fantasy_land.hvn`. Elle déclare les
classes et instances suivantes avec dispatch explicite à l'exécution :

| Classe | Instances déclarées |
|---|---|
| Setoid | List, Maybe |
| Ord | Int |
| Semigroup | List |
| Monoid | List |
| Functor | List, Maybe |
| Apply | List |
| Applicative | List, Maybe |
| Chain | List, Maybe |
| Monad | List, Maybe |
| Foldable | List |

`Traversable` est TODO dans le module. `stdlib/option.hvn` définit
actuellement `data Maybe = None | Some Int` : le payload est fixé à
`Int`, et les déclarations `Functor` / `Applicative` / `Chain` / `Monad`
pour `Maybe` ne démontrent donc pas une instance HKT polymorphe générale.
Leur contrat exact et leurs tests sont suivis dans [#942](https://github.com/aziz-abouchi/heaven/issues/942).
Cette liste décrit les déclarations du fichier, pas une résolution statique
de contraintes dans tout le langage. Les fonctions de dispatch appellent `@dispatch_instance` avec
le nom de classe, le type et l'opération. Les déclarations d'instances
ne font pas vérifier leurs lois par le compilateur.

`core/std/quickcheck.hvn` fournit des tests de propriétés déterministes
avec seed, rapport de contre-exemple et shrinking borné. Les tests de
`tests/test_quickcheck.hvn` vérifient cet outil. Le fichier
`tests/test_laws.hvn` contient des exemples fixes de propriétés ; il
ne certifie pas toutes les lois de toutes les instances.

**Portée de la suite du document :** les sections ci-dessous conservent
la hiérarchie et les objectifs de conception historiques de Fantasy Land.
Elles ne doivent pas être lues comme une liste de capacités toutes livrées,
ni comme une spécification de résolution statique déjà implémentée.

## 1. Objectif

Heaven V1 doit supporter les structures algebriques communes
(foncteurs, monades, monoides, etc.) avec les memes lois que
Fantasy Land. Cette specification definit :

- La liste des algebres a implementer.
- Leurs lois mathematiques.
- Le mapping vers la syntaxe Heaven.
- L'ordre d'implementation (dependances).

---

## 2. Definition d'une algebre

> *« An algebra is a set of values, a set of operators that it
> is closed under and some laws it must obey. »*

Exemple : un **monoide** est un ensemble de valeurs muni d'une
operation `concat` associative et d'un element neutre `empty`.

La forme ci-dessous est une **syntaxe cible historique** ; elle n'est pas le contrat d'implémentation actuel :

    class Monoid a where
      concat : a -> a -> a
      empty  : a

    instance Monoid (List a) where
      concat = append
      empty  = nil

---

## 3. Hierarchie des algebres

Trois familles independantes.

### 3.1 Comparaison

| Algebre | Operation | Depend de |
|---|---|---|
| **Setoid** | `equals` | -- |
| **Ord** | `lte` | Setoid |

### 3.2 Composition

| Algebre | Operation | Depend de |
|---|---|---|
| **Semigroupoid** | `compose` | -- |
| **Category** | `id` | Semigroupoid |
| **Semigroup** | `concat` | -- |
| **Monoid** | `empty` | Semigroup |
| **Group** | `invert` | Monoid |

### 3.3 Structure fonctionnelle

| Algebre | Operation | Depend de |
|---|---|---|
| **Functor** | `map` | -- |
| **Contravariant** | `contramap` | -- |
| **Apply** | `ap` | Functor |
| **Applicative** | `of` | Apply |
| **Chain** | `chain` | Apply |
| **Monad** | -- | Applicative + Chain |
| **ChainRec** | `chainRec` | Chain |
| **Alt** | `alt` | Functor |
| **Plus** | `zero` | Alt |
| **Alternative** | -- | Applicative + Plus |
| **Extend** | `extend` | Functor |
| **Comonad** | `extract` | Extend |
| **Bifunctor** | `bimap` | Functor |
| **Profunctor** | `promap` | Functor |
| **Foldable** | `reduce` | -- |
| **Traversable** | `traverse` | Functor + Foldable |
| **Filterable** | `filter` | -- |

---

## 4. Lois

Les lois sont **obligatoires** : une instance qui ne les respecte
pas n'est pas valide. Chaque loi devient un test dans
`tests/test_laws.hvn`.

### Setoid

1. **Reflexivite** : `a.equals(a) == true`
2. **Symetrie** : `a.equals(b) == b.equals(a)`
3. **Transitivite** : `a.equals(b) && b.equals(c) -> a.equals(c)`

### Ord (herite de Setoid)

1. **Totalite** : `a.lte(b) || b.lte(a)`
2. **Antisymetrie** : `a.lte(b) && b.lte(a) -> a.equals(b)`
3. **Transitivite** : `a.lte(b) && b.lte(c) -> a.lte(c)`

### Semigroup

1. **Associativite** : `a.concat(b).concat(c) == a.concat(b.concat(c))`

### Monoid (herite de Semigroup)

1. **Identite a droite** : `m.concat(empty) == m`
2. **Identite a gauche** : `empty.concat(m) == m`

### Functor

1. **Identite** : `u.map(id) == u`
2. **Composition** : `u.map(f . g) == u.map(g).map(f)`

### Apply (herite de Functor)

1. **Composition** : `v.ap(u.ap(a.map(compose))) == v.ap(u).ap(a)`

### Applicative (herite de Apply)

1. **Identite** : `v.ap(of(id)) == v`
2. **Homomorphisme** : `of(x).ap(of(f)) == of(f(x))`
3. **Interchange** : `of(y).ap(u) == u.ap(of(f => f(y)))`

### Chain (herite de Apply)

1. **Associativite** : `m.chain(f).chain(g) == m.chain(x => f(x).chain(g))`

### Monad (herite de Applicative + Chain)

1. **Identite a gauche** : `of(a).chain(f) == f(a)`
2. **Identite a droite** : `m.chain(of) == m`

### Extend (herite de Functor)

1. `w.extend(g).extend(f) == w.extend(_w => f(_w.extend(g)))`

### Comonad (herite de Extend)

1. `w.extend(_w => _w.extract()) == w`
2. `w.extend(f).extract() == f(w)`

### Bifunctor (herite de Functor)

1. **Identite** : `p.bimap(id, id) == p`
2. **Composition** : `p.bimap(a => f(g(a)), b => h(i(b))) == p.bimap(g, i).bimap(f, h)`

### Profunctor (herite de Functor)

1. **Identite** : `p.promap(id, id) == p`
2. **Composition** : `p.promap(a => f(g(a)), b => h(i(b))) == p.promap(f, i).promap(g, h)`

---

## 5. Mapping Fantasy Land -> Heaven V1

| Fantasy Land | Heaven V1 | Note |
|---|---|---|
| `fantasy-land/equals` | `equals` | -- |
| `fantasy-land/lte` | `lte` | -- |
| `fantasy-land/compose` | `compose` | -- |
| `fantasy-land/id` | `id` | -- |
| `fantasy-land/concat` | `concat` | -- |
| `fantasy-land/empty` | `mempty` | evite collision avec `empty` |
| `fantasy-land/invert` | `invert` | -- |
| `fantasy-land/map` | `fmap` | evite collision avec List.map |
| `fantasy-land/contramap` | `contramap` | -- |
| `fantasy-land/ap` | `ap` | -- |
| `fantasy-land/of` | `pure` | -- |
| `fantasy-land/chain` | `bind` | reserve du noyau, a discuter |
| `fantasy-land/chainRec` | `chainRec` | -- |
| `fantasy-land/alt` | `alt` | -- |
| `fantasy-land/zero` | `zero` | reserve ? |
| `fantasy-land/extend` | `extend` | -- |
| `fantasy-land/extract` | `extract` | -- |
| `fantasy-land/bimap` | `bimap` | -- |
| `fantasy-land/promap` | `promap` | -- |
| `fantasy-land/reduce` | `fold` | -- |
| `fantasy-land/traverse` | `traverse` | -- |
| `fantasy-land/filter` | `filter` | -- |

Notes :
- `bind` est reserve par le noyau (6 primitives). Renommage possible
  en `chain`.
- `map` existe deja sur List (`core/std/list.hvn`). `fmap` evite
  la collision.
- `zero` est deja un constructeur de `Nat` (Peano).

---

## 6. Historique de la roadmap V1 et travail restant

La liste ci-dessous est conservee comme trace de la conception initiale ;
elle n'est plus un plan d'implementation courant. Plusieurs modules cites
n'ont pas ete crees sous ces chemins. L'etat de reference est la matrice
verifiee en section 0 et le code `stdlib/fantasy_land.hvn`.

La suite doit etre pilotee par des contrats et tests explicites :

1. Corriger le contrat `Maybe` (payload `Int` aujourd'hui) et ses instances ; voir #942.
2. Ajouter des tests positifs et negatifs de dispatch pour chaque instance declaree.
3. Tester les lois des instances effectivement supportees, sans confondre tests echantillonnes et preuve universelle.
4. Ajouter les classes/instances manquantes uniquement avec leur representation, dispatch et contrats verifies.
5. Etudier ensuite une resolution statique des contraintes, distincte du dispatch runtime actuel.

Les chemins historiques `core/std/monoid.hvn`, `core/std/ord.hvn`,
`core/std/functor.hvn` et `core/std/foldable.hvn` ne doivent pas etre
interpretes comme des fichiers existants ni comme des engagements de livraison.

---

## 7. Tests des lois

Un fichier `tests/test_laws.hvn` contient des tests fixes de propriétés
sur les fonctions de base. Il ne couvre pas exhaustivement les instances
Fantasy Land et ne démontre pas leurs lois. Exemples :

    -- Functor List : identite
    test "Functor List identity": (fmap id (list 1 2 3)) == (list 1 2 3)

    -- Monoid List : identite a gauche
    test "Monoid List left-id": (concat mempty (list 1 2 3)) == (list 1 2 3)

    -- Setoid Int : reflexivite
    test "Setoid Int refl": (equals 42 42) == true

Les lois doivent **toutes** passer. Si une instance ne les respecte
pas, elle n'est pas enregistree.

---

## 8. Limites actuelles et étapes restantes

Le module `stdlib/fantasy_land.hvn` utilise des noms de types explicites
et `@dispatch_instance` à l'exécution. Il ne fournit pas encore une
résolution générique de contraintes telle que `Functor f => ...` intégrée
au typechecker, ni une recherche d'instance implicite et statiquement
résolue. La couverture des classes et des instances reste celle de la
matrice ci-dessus ; `Traversable` est TODO.

Les lois ne sont pas prouvées par la déclaration `instance`. QuickCheck
et les tests fixes peuvent découvrir des contre-exemples sur leurs
échantillons, mais ne constituent pas une preuve universelle. Une future
intégration devra séparer clairement le dispatch runtime, les contraintes
statiques, les tests de propriétés et les preuves vérifiées par un noyau.

---

## 9. Historique

| Version | Date | Changement |
|---|---|---|
| Draft | 2026-10-12 | Specification initiale, basee sur Fantasy Land |
