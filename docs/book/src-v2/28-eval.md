# Chapitre 28 — `heaven_eval` : un interpréteur métacirculaire

> **État réel au 2026-12-30.** `lib/heaven_eval.hvn` est un interpréteur
> pédagogique écrit en Heaven. Il utilise le lexer/parser de
> `lib/heaven_parse.hvn` et évalue un sous-ensemble d'expressions.
> Il ne remplace ni le frontend principal ni le compilateur, qui restent
> implémentés et orchestrés côté Zig.

## 1. Deux composants Heaven, un sous-ensemble

Le parser Heaven expose des tokens et un AST sous forme d'ADT :

- littéraux entiers et chaînes ;
- symboles ;
- applications ;
- liaisons et lambdas ;
- formes top-level pour imports, tests et déclarations de données.

L'évaluateur importe ce parser et traite les formes d'expression
`ELitI`, `ELitS`, `ESym`, `EApply`, `ELambda` et `EBind`.
Ses valeurs incluent notamment entiers, chaînes, constructeurs, closures,
closures récursives, primitives, listes et erreurs.

Cela constitue un exemple de programmation métacirculaire : le langage
représente une partie de ses expressions et exécute un interpréteur écrit
dans le même langage. Cela ne démontre pas que le frontend de
`heaven run` utilise ce parser ou cet évaluateur.

## 2. Le modèle d'environnement

L'environnement est une liste d'associations persistante :

```heaven
data Env = EnvNil | EnvCons Str Value Env
```

Une closure conserve l'environnement où elle a été créée. Une
`VRecClosure` conserve aussi le nom de la fonction et le réintroduit
dans l'environnement lors de l'appel, ce qui permet la récursion.

Ce modèle est volontairement simple et pédagogique. Il ne doit pas être
interprété comme une spécification du modèle de mémoire du runtime MIR.

## 3. Opérations et primitives présentes

Le registre `prim_ops` de `lib/heaven_eval.hvn` contient actuellement :

| Famille | Opérations |
|---|---|
| Arithmétique | `+`, `-`, `*`, `/`, `%` |
| Comparaison | `=`, `<`, `==`, `!=`, `>`, `<=`, `>=` |
| Listes | `cons`, `head`, `tail` |
| Paires | `pair`, `fst`, `snd` |
| Chaînes | `string_concat` |

Les paires sont représentées comme des listes de deux éléments dans cet
interpréteur. Les opérations qui attendent des entiers ou des chaînes
retournent des valeurs d'erreur lorsque les arguments ne correspondent
pas à leur domaine. Cette liste décrit le registre de primitives du
fichier, pas la couverture de tests de toutes les combinaisons d'arguments.

Les tests ciblés sont dans `tests/test_heaven_eval_prims.hvn`. Ils
vérifient notamment des cas de comparaison et quelques opérations
arithmétiques ; ils ne constituent pas une validation exhaustive de
l'interpréteur.

## 4. Limites observables

- Les imports top-level sont refusés par l'évaluateur avec une valeur
  d'erreur ; le résolveur d'import principal n'est pas réutilisé.
- Le parser Heaven est un prototype distinct du frontend principal.
  Ses propres commentaires documentent des limites lexicales et de
  grammaire ; ne suppose pas qu'il accepte toute syntaxe Heaven.
- L'évaluateur ne compile pas de MIR, QBE ou WASM et ne produit aucun
  exécutable.
- Les erreurs de l'évaluateur sont des valeurs `VErr`, pas une garantie
  d'équivalence avec les diagnostics du compilateur principal.

## 5. Les chemins d'exécution du compilateur principal

Il faut distinguer cet interpréteur métacirculaire des commandes du
compilateur principal :

| Commande | Chemin actuel | Rôle |
|---|---|---|
| `heaven run` | AST → interpréteur AST | chemin de référence historique |
| `heaven run-mir` | AST → lowering MIR → interpréteur MIR | exécution MIR |
| `heaven compile-qbe` | AST → lowering MIR → QBE | compilation native |
| `heaven compile-wasm` | AST → lowering MIR → WASM | compilation WebAssembly |

![Pipeline MIR et consommateurs distincts](images/28c-mir-pipeline.svg)

Les trois derniers chemins consomment le MIR produit par le lowering
partagé. Le chemin AST reste séparé et sert d'oracle différentiel pour
les constructions prises en charge. Les tests différentiels établissent
un accord sur leur corpus ; ils ne prouvent pas l'équivalence universelle
de tous les programmes Heaven.

La cible d'architecture est de converger vers un chemin MIR canonique,
mais la migration de `run` et la suppression du chemin AST ne doivent
être annoncées qu'après parité, couverture et validation explicites.

## 6. Pourquoi cet interpréteur reste utile

Même limité, `heaven_eval.hvn` est utile pour apprendre à :

1. représenter un AST avec des types algébriques ;
2. écrire un environnement persistant ;
3. représenter les closures et la récursion ;
4. séparer l'évaluation des expressions de la compilation native ;
5. écrire des tests ciblés pour un interpréteur.

Il constitue une brique de recherche et d'enseignement, pas une preuve
de self-hosting.

## Exercices

1. Ajoutez un test négatif pour `head` appliqué à une valeur qui n'est
   pas une liste.
2. Choisissez une opération dans `prim_ops` et documentez ses erreurs
   d'arguments.
3. Comparez le résultat de `heaven run` et `heaven run-mir` sur une
   fixture commune, puis expliquez ce que cette comparaison ne prouve pas.
4. Expliquez pourquoi `run` et `run-mir` ne sont pas encore un même
   chemin d'exécution.

## À retenir

- `heaven_eval.hvn` est un interpréteur pédagogique, pas le compilateur.
- Il utilise un parser Heaven séparé et ne remplace pas le frontend Zig.
- Ses primitives et tests couvrent un sous-ensemble limité.
- Le MIR est partagé par son interpréteur et les backends QBE/WASM ;
  l'interpréteur AST reste un chemin de référence distinct.
- Le self-hosting exige le bootstrap du compilateur lui-même, suivi dans #923.
