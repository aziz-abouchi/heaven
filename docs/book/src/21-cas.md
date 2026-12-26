# Chapitre 21 — CAS et E-Graph

> *« L'égalité, c'est la plus puissante des simplifications. »*
> — Gary Larson

Heaven n'évalue pas seulement : il **simplifie**. Une expression
comme `x + 0` devient `x`. `1 * y` devient `y`. Et si on
pousse plus loin, on peut **démontrer** que `(a + b) + c == a + (b + c)`
— c'est l'associativité, une règle que le moteur applique.

C'est le rôle du **CAS** (Computer Algebra System) et de
l'**E-Graph** (Equality Graph). Deux moteurs travaillent ensemble :

- Le **simplifier** (`simplify_engine.zig`) applique des règles
  connues en un seul passage.
- Le **re-writer** (`egraph_rewriter.zig`) explore plusieurs formes
  équivalentes dans un budget borné, puis cherche une forme de coût
  inférieur. L'exploration n'est pas garantie exhaustive.

## 1. Le E-Graph

Un **E-Graph** (equality graph) est une structure qui stocke
*plusieurs formes équivalentes d'une même expression*, et qui les
**unifie** quand on découvre qu'elles sont égales.

Prenons `x + 0`. Au départ, on a deux formes :

    Forme A : x + 0
    Forme B : x

On **sait** que `x + 0 == x` (identité à droite pour l'addition).
Alors on **fusionne** les deux formes dans une seule **classe
d'équivalence**. Maintenant, toute règle qui s'applique à `x + 0`
s'applique aussi à `x`.

Au fur et à mesure, l'E-Graph **sature** : il ajoute les conséquences
rencontrées pendant les passes autorisées par son budget. Une saturation
bornée ne garantit pas que toutes les équivalences possibles ont été trouvées.

![E-Graph : fusion](images/21-egraph-saturation.svg)

## 2. La saturation

Le principe de **saturation** (ou *equality saturation*) vient de
la théorie de la réécriture. Au lieu de choisir une règle et de
l'appliquer une fois, on :

1. **Applique les règles configurées** aux formes présentes dans la passe.
2. **Fusionne** les résultats dans l'E-Graph.
3. **Répète** jusqu'à stabilisation ou épuisement du budget d'itérations/temps.

À la fin, l'E-Graph contient les formes découvertes dans le budget
accordé. On **extrait** alors la moins coûteuse parmi celles-ci, selon
un critère (nombre de nœuds, coût, préférence).

C'est une approche popularisée en 2021 par Max Willsey et al. dans
*egg: Fast and Extensible Equality Saturation*. Heaven s'en inspire.

## 3. Les règles

Les règles sont dans `core/algebra_rules.hvn`. Quelques exemples :

    x + 0 = x            -- identité
    x * 1 = x            -- identité
    x + x = 2 * x        -- factorisation
    (a + b) + c = a + (b + c)  -- associativité

Chaque règle est une **équation**, et le moteur peut explorer les deux
sens lorsque le réécrivain le permet. L'E-Graph explore plusieurs
alternatives sans choisir immédiatement une direction unique.

## 4. Exemples

Au REPL :

    heaven> :simplify x + 0
    x

    heaven> :simplify 1 * (2 * 3)
    6

    heaven> :derive x * x
    x + x

Le simplifier est **économe** : il applique les règles en un seul
passage. L'E-Graph explore davantage d'alternatives, sous budget, et
coûte plus cher. Heaven utilise les deux : le simplifier pour les cas
courants, l'E-Graph pour la recherche d'équivalences.

## 5. Lien avec les preuves

L'E-Graph est un **outil de recherche d'équivalences**, pas un noyau
de preuve formelle. Si deux expressions sont dans la même classe,
le moteur a trouvé un chemin d'équivalence au moyen des règles
configurées. Ce résultat n'est pas automatiquement un terme de preuve
accepté par le noyau Peano. `prove by simplify` utilise l'E-Graph
pour chercher un chemin de réécriture ; la certification exige une
preuve distincte acceptée par le noyau.


## 6. Durée de vie des buffers pendant la saturation

Les classes et leurs listes de nœuds sont des buffers dynamiques. `addExpr` peut déplacer le tableau externe `classes.items` ; `merge` peut agrandir le buffer `nodes.items` du représentant. Une boucle qui parcourt directement `eclass.nodes.items` tout en appelant ces opérations risque donc d'utiliser une slice invalidée.

![Snapshot des nœuds d'une e-classe avant mutation](images/21-egraph-snapshot.svg)

Les chemins de saturation copient maintenant les IDs avec `snapshotClassNodes` avant la première mutation. Ils parcourent cette copie possédée et libèrent celle-ci à la fin de la passe. Les nœuds ajoutés pendant la passe seront traités lors d'une itération ultérieure. Le test réduit la capacité du représentant à un slot, force sa croissance pendant `merge` et vérifie que le snapshot reste stable.

Ce contrat protège la mémoire ; il ne prouve ni la correction des règles ni l'exhaustivité de la saturation. Voir `docs/spec/_egraph_invariants.md` et l'issue [#121](https://github.com/aziz-abouchi/heaven/issues/121).

## Ce qu'on a appris

- Un **E-Graph** stocke plusieurs formes équivalentes et les
  fusionne.
- La **saturation** explore les conséquences trouvées dans un budget donné.
- On peut **extraire** la forme la plus simple.
- Un E-Graph recherche des équivalences ; il ne produit pas automatiquement
  un terme certifié par le noyau Peano.
- Heaven combine **simplifier** (rapide) et **E-Graph** (exhaustif).
