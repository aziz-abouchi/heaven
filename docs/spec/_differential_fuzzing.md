# Fuzzing différentiel du compilateur (AST / MIR / QBE / WASM)

**Date** : 2026-12-22
**Statut** : **première version livrée** (`tests/fuzz/`), mesurée sur ce dépôt. Les
extensions de la section 6 sont des propositions.
**But** : trouver automatiquement les programmes pour lesquels deux moteurs
d'exécution de Heaven donnent des résultats différents, au lieu d'attendre qu'un
test écrit à la main tombe dessus (c'est ainsi qu'une régression de `selfhost_parser`
est passée en CI le 18 décembre).

## 1. Propriété testée

Pour un programme fermé, déterministe et terminant `P`, tous les moteurs qui
l'acceptent rendent la même valeur :

    AST(P) = MIR(P) = QBE(P) = WASM(P)

L'interpréteur AST sert de référence **par convention**, pas par preuve : la
section 4 montre un cas où c'est lui qui a tort. Un moteur qui refuse le
programme n'est pas en défaut (voir `REJECT`).

## 2. Composants

| Fichier | Rôle |
|---|---|
| `tests/fuzz/gen_prog.py` | Générateur de programmes entiers fermés, déterministe par graine. Il produit un arbre, rendu en texte par une seule fonction : les parenthèses sont équilibrées par construction. |
| `tests/fuzz/difffuzz.py` | Exécute chaque programme sur `run`, `run-mir`, `compile-qbe` (et WASM avec `FUZZ_WASM=1`), classe le résultat, réduit les écarts par suppression de sous-arbres, range le programme minimal dans un dossier. |

Usage, depuis la racine du dépôt (les chemins `core/std` sont relatifs) :

    zig build -Dnetwork=false -Doptimize=ReleaseFast -p /tmp/hv
    HEAVEN_BIN=/tmp/hv/bin/heaven python3 tests/fuzz/difffuzz.py 300 1 5 /tmp/difffuzz

Arguments : nombre de programmes, première graine, profondeur, dossier de sortie.
Code de retour 1 si un écart (`DIVERGE`, `AST_SYM`, `CRASH`, `GEN_BAD`) est trouvé.
Variables : `HEAVEN_BIN`, `FUZZ_WORKERS`, `FUZZ_WASM=1`, `FUZZ_ROOT=1`,
`FUZZ_SHRINK_MAX` (nombre d'écarts réduits par classe, défaut 3).

**Utiliser le binaire `ReleaseFast`.** En Debug, un programme prend plusieurs
secondes sur `compile-qbe` et la réduction devient impraticable.

## 3. Classes de résultat

| Classe | Définition | Nature |
|---|---|---|
| `OK` | les moteurs qui produisent une valeur s'accordent | — |
| `DIVERGE` | deux moteurs rendent deux entiers différents | bug |
| `AST_SYM` | l'AST ne rend pas un entier (expression non évaluée) alors que MIR et QBE s'accordent | bug de l'AST |
| `CRASH` | signal, panic ou délai dépassé d'un moteur | bug |
| `REJECT` | MIR ou QBE refuse le programme | couverture, pas un bug |
| `GEN_BAD` | aucun moteur ne rend d'entier | défaut du générateur |

`REJECT` est la mesure de ce que la politique d'égalité stricte (`==` refusé
entre valeurs de type inconnu, commit `77524b4`) coûte en pratique.

## 4. Premières mesures (2026-12-22, binaire `ReleaseFast`, QBE 1.2 ici)

300 graines, profondeur 5, expression placée dans le corps d'une fonction :

| Résultat | Nombre |
|---|---|
| `OK` | 254 |
| `REJECT` | 46 |
| `DIVERGE`, `CRASH`, `AST_SYM`, `GEN_BAD` | 0 |

Aucune divergence de valeur entre AST, MIR et QBE. Les 46 rejets ont **une seule
cause** : la politique d'égalité stricte, sur une comparaison `=` dont aucun
opérande n'est un scalaire connu (par exemple `(= (if ...) (tv TC))`, où `tv` est
une fonction utilisateur). Le MIR ne connaît pas son type de retour. C'est
exactement ce que la spécification du MIR typé vise.

Deux autres séries, même résultat (0 écart) :

| Série | Programmes | OK | REJECT |
|---|---|---|---|
| profondeur 6, graines 1000-1299 | 300 | 243 | 57 |
| profondeur 4, graines 2000-2119, avec WASM (via un substitut Python de `wasmtime`, donc à confirmer avec le vrai) | 120 | 111 | 9 |

### F1 — l'AST n'évalue pas certaines expressions à la racine

Mode `FUZZ_ROOT=1` (expression au niveau du fichier, 300 graines) :
**64 programmes sur 300 (21 %) tombent en `AST_SYM`**. Cas minimal :

    (+ (string_length "a") (let v 2 3))

L'AST rend le texte de l'expression, MIR et QBE rendent 4. Constats vérifiés :

- l'ordre n'a pas d'importance : `(+ (let v 2 3) (string_length "a"))` donne le même écart ;
- il suffit qu'un `(let ...)` et un appel `string_length` ou `int_to_string` soient frères dans la même application ;
- `(+ 1 (let v 2 3))` et `(+ (string_length "a") 3)` fonctionnent ;
- **placé dans le corps d'une fonction** (`f x = (+ (string_length "a") (let v 2 x))`, puis `(f 3)`), le même calcul est correct ;
- l'écart se retrouve avec `=`, `<` et `*`.

**Cause (trouvée ensuite).** `Heaven.eval` envoie toute expression racine qui contient
`let ` ou `lambda` (n'importe où, malgré le nom `containsKeywordAtRoot`) vers
`bridge.importExpr`. Ce `bridge` est un `MatrixBridge` : un ancien mini-parseur infixe, pensé
pour les matrices, qui lit `"a"` comme un symbole. L'évaluateur ne trouvait alors pas
`"a"` (`sym '"a"' NON trouvé dans env`) et `interpForAssert(id) catch id` rendait
l'expression telle quelle, sans erreur. Dans une fonction, le corps passe par le vrai
parseur, d'où l'absence d'écart.

**Correction.** Cette route essaie d'abord `parseExpression` (le vrai parseur) et ne garde
l'ancien qu'en repli. Test : `tests/diff/86-root-let-string.hvn` (valeur 4, sur les quatre
moteurs). Reste ouvert : `catch id` transforme encore tout échec d'évaluation en
« expression non évaluée » silencieuse (convention : pas de repli silencieux).

Le générateur met l'expression dans une fonction par défaut, pour que F1 ne masque pas
les autres écarts ; `FUZZ_ROOT=1` permet de la mesurer.

### F2 — le MIR rend une valeur sans signification sur un programme mal typé

`(+ (int_to_string 1) (let v 2 3))` donne `140142888853` en MIR : l'addition d'une
chaîne et d'un entier est acceptée sans erreur et additionne une adresse. Le
générateur ne produit pas de tels programmes, ce cas est volontaire. C'est un
symptôme du MIR non typé, pas un écart du fuzzer.

### F3 — collision d'identité de constructeurs entre `data` (corrigée par un refus)

Constat du 2026-12-28 sur `test_mpst.hvn` (`diff-mir` : 2 DIVERGE, MIR 0 contre AST 1). Programme minimal :

    data A = A0 | A1 x y
    data B = B0 x y | B1 x y
    f (A1 a b) = 10
    f (B1 a b) = 20
    (+ (f (B1 1 2)) (f (A1 1 2)))

L'AST rend 30, le MIR rend 20 : il identifie un constructeur à champs par sa position
dans son `data` (`ctor_tag`), donc `A1` et `B1` (tag 1) se confondent et la clause du premier
capte les valeurs du second. Un constructeur sans champ (immédiat) et un constructeur à champs
(pointeur) de même position ne se confondent pas : le test `>= 4096` précède le test de tag.

Correction : `multiClauseEligible` refuse la fonction si une colonne de motifs, à un niveau
quelconque, contient deux constructeurs de noms différents, de même famille (à champs ou sans
champ) et de même tag. Le refus est visible (`UndefinedFunction`), pas silencieux.

Coût mesuré : `stdlib/mpst.hvn` mélange `ST` et `STPolarized` dans `check`, `dual`, `labels` et
`project_side` (`STSend` et `STOffer`, tag 1). Ces fonctions ne sont plus compilées en MIR :
`diff-mir` passe de 546 AGREE / 2 DIVERGE à 519 AGREE / 0 DIVERGE. Ces tests « s'accordaient »
auparavant parce que leurs entrées évitaient la collision.

Détection par le fuzzer : `FUZZ_CROSSDATA=1` ajoute un second type `U` et une fonction `tw`
dont les clauses mélangent `TA` et `UA`. Sur 150 graines, profondeur 4 : avant correction
26 DIVERGE ; après, 0 DIVERGE (85 REJECT). Sans ce mode, les programmes générés ne changent pas.

Sortie durable (non faite) : un identifiant de constructeur unique par programme, dans le cadre
du MIR typé (`_mir_typed_values.md`).

## 5. Ce qu'un écart devient

1. `difffuzz.py` range le programme réduit dans `<dossier>/<CLASSE>-<graine>.hvn`.
2. Le corriger dans le moteur fautif.
3. Copier le programme réduit dans `tests/diff/NN-<nom>.hvn` avec son
   `.expected` : `tests/diff/run.sh` le rejouera à chaque CI.

## 6. Limites et suite proposée

- Le générateur ne couvre que des entiers, quelques chaînes, un type algébrique
  fixe (`T`) et des récursions bornées. Pas de fermetures, de listes, de gardes,
  de filtrage imbriqué ni d'effets : les ajouter une famille à la fois, en
  vérifiant à chaque fois que `GEN_BAD` reste à 0.
- La réduction supprime des sous-arbres ; elle ne réduit pas les littéraux
  numériques ni la structure du prélude.
- Un seul processus `compile-qbe` à la fois : il écrit dans `./.zig-qbe-tmp`.
  Trois moteurs sur deux cœurs, environ 3 programmes par seconde.
- **Intégration CI** (proposition) : 50 graines fixes dans `check_all.sh`
  (une trentaine de secondes en `ReleaseFast`), et une exécution plus longue,
  graines tirées au hasard et journalisées, en tâche planifiée.
- Écrire le générateur en Heaven avec `core/std/fuzzer.hvn` et
  `core/std/quickcheck.hvn` : à faire quand le MIR couvrira assez de constructions
  pour que le générateur lui-même soit compilable par QBE. Aujourd'hui, Python
  garantit une sortie syntaxiquement valide sans dépendre de ce que l'on teste.
