# Chapitre 29 — Mémoire : contrôle syntaxique QTT

> **Piège d'entrée.** Vous avez lu le ch. 3 (« QTT spec/runtime »), et vous vous
> attendez à ce que le ch. 29 vous montre comment Heaven libère la mémoire.
> **La vérification des multiplicités est faite** (au parse) et **l'érasure
> runtime est faite** (`erased` n'est pas évalué, voir le test `erased_runtime`).
> Ce qui manque : le drop-reuse. Ce chapitre explique QTT, ce qui est enforced,
> et ce qui reste à faire.

## 1. Le problème : qui libère ?

Un langage fonctionnel pur alloue. `map f xs` produit une nouvelle liste.
`filter p xs` une autre. Sans précaution, il y a deux options :

| Option | Coût | Prévisibilité |
|---|---|---|
| **GC** (Haskell, OCaml, JS) | variable (pauses) | faible |
| **Refcount** (Swift, ObjC) | constant mais cher | élevée |

QTT (*Quantitative Type Theory*, Atkey 2018) propose une **troisième voie** :
la signature du type **dit** qui possède quoi. Si `f : A → B` est linéaire, le
runtime sait qu'il doit libérer `A` après l'appel, et qu'aucune copie n'est
nécessaire. Pas de GC, pas de refcount, pas de fuite — **en théorie**.

> **État réel (2026-11-09).** La vérification des multiplicités est faite
> **au parse** dans `expr_parser.zig` (`countSymUses` : `uses==1` pour
> `linear`, `uses==0` pour `erased`). Un `let linear x = 42 in (x + x)` est
> rejeté (`error.LinearViolation`). L'érasure runtime est **partielle** : la
> forme interne en S-expression `(let erased …)` ignore le bind (valeur parsée, jamais
> évaluée). **Ne sont pas couverts** : le REPL `let erased …` (évalue encore
> la valeur), les multiplicités sur `fn`/paramètres, et le type-check
> complet de la valeur effacée.

## 2. Les trois multiplicités en Heaven

Syntaxe actuelle (testée via `heaven run`) :

```heaven
let erased proof = (big_computation 0) in 42   -- proof jamais lu
let linear x = 42 in x + 1                     -- x utilisé une fois
let many x = 42 in x + x                       -- x utilisé deux fois
```

Les trois formes sont reconnues ; `linear` et `erased` sont soumis
aux contrôles syntaxiques décrits ci-dessus. `many` reste libre :

```
heaven> let linear x = 42 in x + 1
"43"
heaven> let erased proof = 99 in 42
"42"
heaven> let many x = 42 in x + x
"84"
```

**Attention** : `let linear x = 42 in x + x` (deux usages, violation de
linéarité) **échoue** avec `error.LinearViolation` (fix 2026-11-06, session 12).
La vérification est faite au **parse**. 7 cas conformes (linear/erased/many ×
0/1/2 usages).

## 3. Erasure : la promesse à coût zéro

Le régime `erased` est le plus ambitieux : un terme marqué `erased` **n'existe
pas au runtime**. Il est utilisé uniquement pour la vérification (par exemple,
une preuve de taille sur un `Vec`), et le compilateur doit l'éliminer.

```heaven
let erased proof = (proof_of_length n xs) in
  head (Vec n+1 xs')
```

`proof` est une preuve, pas une donnée. Après vérification, elle disparaît.
`head` ne coûte rien de plus que le `head` non prouvé.

**Ce que ça donne en pratique** : zéro octet alloué, zéro cycle CPU. C'est le
vrai intérêt de QTT — faire payer les preuves une fois, à la compilation, et
plus jamais à l'exécution.

**Ce que ça donne en Heaven (2026-11-05)** : rien. `erased` est reconnu comme
mot-clé, mais le terme est évalué **normalement**. Si `(proof_of_length n xs)`
alloue, l'allocation a lieu. Pas de passe d'érasure.

## 4. Ownership linéaire : pas de refcount, pas de GC

Un terme `linear` a **exactement un propriétaire** à tout instant. Si on le
passe à une fonction, on ne peut plus l'utiliser. Si on le copie, on doit le
consommer. C'est le même modèle que Rust, mais **dans le type**, pas dans le
binder.

**La promesse** : le compilateur peut insérer un `free` après le dernier usage
sans ambiguïté. Pas de fuite, pas de double-free.

**La réalité Heaven** : aucun `free` inséré. Le GC fait le travail (quand il
fonctionne — voir ch. 12, bigint, et les fuites connues). `linear` est un
**commentaire**, pas une contrainte.

## 5. Drop-reuse : réutiliser sans copier

Le cas le plus concret de QTT : `(++)` sur deux listes linéaires. Si `xs` est
linéaire, `(++) xs ys` peut **réutiliser les cellules de `xs`** au lieu de les
copier.

```heaven
(++) linear xs ys =
  match xs with
  | Nil -> ys
  | Cons x rest -> Cons x ((++) rest ys)
```

Si `xs` est linéaire, chaque `Cons` est consommé une fois, `rest` aussi. Le
runtime peut libérer les cellules de `xs` au fur et à mesure — sans copie.

**La réalité Heaven** : `(++)` copie. Pas de passe de drop-reuse. Le code
fonctionne (les tests passent), mais le coût mémoire est linéaire en la taille
de `xs`, pas constant.

## 6. État réel (2026-12-03)

| Fonctionnalité | État |
|---|---|
| `let linear` | Comptage syntaxique : exactement un usage |
| `let erased` | Comptage syntaxique : aucun usage |
| `let many` | Aucune contrainte de multiplicité |
| Multiplicités sur les paramètres de fonctions | Décision de conception, non implémentée |
| QTT complète intégrée au système de types | Non implémentée |
| Érasure runtime | Partielle, dépend du chemin d'évaluation |
| Drop-reuse mémoire | Non implémenté |

`countSymUses` réalise le contrôle local des bindings dans les chemins
de parsing concernés. `LinearChecker` existe dans `types.zig`, mais
cela ne signifie pas qu'une élaboration QTT complète est branchée.
L'érasure de `let erased` dépend également du chemin emprunté :
elle n'est pas garantie dans le REPL.

**Conclusion :** Heaven possède un contrôle syntaxique partiel des
multiplicités, pas encore un système QTT complet ni un gestionnaire
mémoire fondé sur ces multiplicités.

## 7. Piège : QTT ≠ langage linéaire

On pourrait croire que QTT = Rust. Faux. Rust a un borrow checker à
**l'exécution du compilateur**, avec des lifetimes explicites. QTT a des
**multiplicités dans le type**, et laisse au runtime le soin de décider quand
libérer. Ce sont deux modèles différents :

| Modèle | Vérifie | Libère | Quand |
|---|---|---|---|
| **Rust** | borrow checker (compilateur) | `Drop` (runtime) | à la fin de portée |
| **QTT** | multiplicités (compilateur, si branché) | `free` inséré (codegen) | au dernier usage |
| **Heaven actuel** | comptage syntaxique local | aucune libération QTT | non déterminé par les multiplicités |

**Analogie** : Rust est un comptable qui vérifie chaque ligne. QTT est un
notaire qui signe un contrat de propriété. Heaven aujourd'hui est un notaire
qui **signe sans lire** — la forme est correcte, la garantie non.

## 8. Capot : ce qu'il faudrait pour du vrai QTT

Les étapes restantes sont notamment :

| Étape | État |
|---|---|
| Contrôle syntaxique des bindings | Partiel : `linear` et `erased` |
| Multiplicités dans le système de types | À intégrer |
| Multiplicités sur les paramètres | Conception documentée, non implémentée |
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

## QTT sur les paramètres de fonction — décision (2026-11-10)

Le QTT sur les **bindings** est couvert ci-dessus (`let linear x`,
`let erased proof`, `let many xs`). QTT sur les **paramètres** est
une décision récente (4ccf1bf), non encore implémentée.

Syntaxe retenue : mot-clé nu, réservé contextuellement.

    fn f (linear x) = x + 1
    fn g (erased proof) = 42
    fn h (many xs) = map g xs

Cohérent avec `let linear x`. Les mots-clés sont réservés uniquement
en position de pattern `fn`. Un ctor `linear(x)` reste possible hors
de ce contexte.

Statut : décision prise, implémentation Session 48+.
Limitations : `_qtt_bindings_bugs.md` (3 bugs pipeline let).
Décision complète : `docs/spec/_qtt_fn_design.md`.
