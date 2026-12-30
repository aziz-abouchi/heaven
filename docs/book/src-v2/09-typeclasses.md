# Chapitre 9 — Classes et algèbres : contrats, dispatch et lois

> **État réel au 2026-12-30.** Heaven possède une syntaxe `class` /
> `instance` et un dispatch explicite à l'exécution dans
> `stdlib/fantasy_land.hvn`. Cela ne doit pas être confondu avec des
> contraintes de types génériques résolues statiquement par le compilateur.
> Les lois mathématiques restent des propriétés à tester : elles ne sont
> pas prouvées automatiquement par la déclaration d'une instance.

Une algèbre associe des valeurs, des opérations et des lois. Un monoïde,
par exemple, possède une opération associative et un élément neutre.
Cette structure mathématique est utile pour écrire des algorithmes
réutilisables, mais une interface qui porte le nom `Monoid` ne garantit
pas que ses implémentations respectent les lois.

## 1. Le vocabulaire

Fantasy Land fournit une hiérarchie de référence : Setoid, Ord,
Semigroup, Monoid, Functor, Apply, Applicative, Chain, Monad,
Foldable et d'autres abstractions.

![Hiérarchie conceptuelle Fantasy Land](images/19-algebras-chain.svg)

Cette illustration présente une **hiérarchie conceptuelle**. Elle ne
signifie pas que toutes les classes ou toutes les instances de Fantasy
Land sont implémentées dans Heaven.

## 2. Ce qui existe dans la stdlib

Le module `stdlib/fantasy_land.hvn` déclare des classes et des instances
avec un dispatch explicite par nom de type et opération. La tranche
actuellement visible dans ce fichier est :

| Classe | Instances déclarées dans le module |
|---|---|
| `Setoid` | `List`, `Maybe` |
| `Ord` | `Int` |
| `Semigroup` | `List` |
| `Monoid` | `List` |
| `Functor` | `List`, `Maybe` |
| `Apply` | `List` |
| `Applicative` | `List`, `Maybe` |
| `Chain` | `List`, `Maybe` |
| `Monad` | `List`, `Maybe` |
| `Foldable` | `List` |

`Traversable` est explicitement laissé en TODO dans le module. Attention :
`stdlib/option.hvn` définit actuellement `data Maybe = None | Some Int` ;
le payload est donc fixé à `Int`, pas paramétré en `Maybe a`. Les instances
`Functor` / `Applicative` / `Chain` / `Monad` déclarées pour `Maybe` ne
constituent pas une instance HKT polymorphe générale. Leur contrat et leurs
tests restent à stabiliser dans [#942](https://github.com/aziz-abouchi/heaven/issues/942).
Cette table décrit les déclarations du fichier, pas une résolution
automatique de contraintes dans tout le langage.

Le mécanisme de dispatch est explicite : le module appelle
`@dispatch_instance` avec le nom de la classe, le type et l'opération.
Cela permet de factoriser des fonctions, mais le programme doit fournir
le type attendu et la recherche d'instance se fait à l'exécution.

Extrait représentatif du module :

```heaven
class Functor f
instance Functor List
instance Functor Maybe

fmap_List f nil = nil
fmap_List f (cons x xs) = (cons (f x) (fmap_List f xs))

map T f xs = (@dispatch_instance "Functor" T "fmap" f xs)
```

Le nom `Functor` décrit ici un contrat de programmation. Il ne prouve
pas que les lois de foncteur sont satisfaites et ne fournit pas, à lui
seul, un système complet de contraintes `Functor f => ...`.

## 3. Les lois : tests, pas preuves

Les lois algébriques sont des propriétés universelles. Une poignée
d'exemples peut détecter des erreurs, mais ne démontre pas une loi pour
toutes les valeurs.

Heaven fournit un outil de tests fondés sur des propriétés dans
`core/std/quickcheck.hvn`. Il propose notamment :
- un générateur pseudo-aléatoire déterministe destiné aux tests ;
- un seed explicite pour reproduire une campagne ;
- un rapport du premier contre-exemple ;
- un shrinking borné à l'aide d'un réducteur fourni par l'utilisateur.

Les tests correspondants se trouvent dans `tests/test_quickcheck.hvn`.
Le générateur Lehmer de ce module n'est pas cryptographique et ne doit
jamais servir à produire des secrets ou des clés.

`tests/test_laws.hvn` contient des exemples fixes de propriétés sur les
fonctions de base. Il ne constitue pas un vérificateur générique de toutes
les lois de toutes les instances déclarées dans Fantasy Land. Un résultat
QuickCheck est une évidence empirique sur les échantillons générés, pas
une preuve formelle.

## 4. Limites actuelles

- Les déclarations `class` et `instance` existent dans le module
  Fantasy Land et utilisent un dispatch explicite à l'exécution.
- La résolution générique de contraintes au moment du typage n'est pas
  fournie par cette API.
- Les instances disponibles sont limitées à celles listées dans le
  module ; ne pas supposer que `Int`, `String`, `Result` ou tout
  autre type possède chaque algèbre.
- Toutes les abstractions de Fantasy Land ne sont pas implémentées ;
  `Traversable` est notamment marqué TODO.
- Les lois ne sont ni inférées ni certifiées par le compilateur.
- Les tests de propriétés dépendent des générateurs, du seed, du nombre
  d'itérations et des shrinkers fournis.

Pour les contrats mathématiques visés et leur historique, consulter
`docs/spec/_algebras.md`. Pour l'API réellement écrite en Heaven,
consulter `stdlib/fantasy_land.hvn`.

## 5. Exercices

1. Étendez `Functor List` avec un test de propriété de préservation
   de l'identité.
2. Choisissez un seed explicite et reproduisez un contre-exemple avec
   `check_report`.
3. Déclarez une instance incorrecte dans une branche de test et
   montrez qu'une propriété peut la réfuter.
4. Expliquez pourquoi cent mille tests réussis ne constituent pas une
   preuve universelle d'associativité.

## À retenir

- Une classe et une instance déclarées ne garantissent pas leurs lois.
- Le module Fantasy Land implémente un sous-ensemble précis avec dispatch
  explicite à l'exécution.
- QuickCheck aide à trouver des contre-exemples ; il ne remplace pas un
  vérificateur de preuve.
- La hiérarchie complète de Fantasy Land reste une référence conceptuelle,
  pas une liste de capacités toutes livrées.
