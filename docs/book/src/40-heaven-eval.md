# heaven_eval — évaluateur métacirculaire

> **État au 2026-10-30.** `lib/heaven_eval.hvn` évalue un AST `Expr`
> produit par `lib/heaven_parse.hvn`. 96 lignes, 17 primitives, 5
> constructeurs de données. V0.4.

## Pipeline

![Pipeline heaven_eval](images/40-heaven-eval.svg)

    source .hvn
      -> HP.lex         (lib/heaven_parse.hvn)
      -> HP.parse_file  (AST Expr)
      -> HE.eval_file   (Env -> Value)

## Architecture

`Value` (12 constructeurs) :

| Tag | Contenu | Rôle |
|---|---|---|
| `VInt` / `VStr` | littéral | Int, Str |
| `VCon` | nom | constructeur partiel (`nil`, `cons`) |
| `VClosure` / `VRecClosure` | param, body, env | lambda (non-)récursive |
| `VPrim` / `VPrim1` / `VPrim1V` | op, (arg1) | primitive currifiée |
| `VListNil` / `VListCons` | (head, tail) | listes |
| `VIf1` / `VIf2` | expr | if en 2 étapes (curryfication) |
| `VErr` | msg | erreur runtime |

`Env` = liste d'association persistante (`EnvNil`, `EnvCons nom value
env`). Les closures capturent l'env, donc pas de mutation.

## Primitives (17)

| Catégorie | Primitives |
|---|---|
| Arithmétique | `+`, `-`, `*` |
| Comparaison | `=`, `<`, `==`, `!=`, `>`, `<=`, `>=` |
| Listes | `cons`, `head`, `tail` |
| Pairs | `pair`, `fst`, `snd` (alias listes) |
| Strings | `string_concat` |
| Contrôle | `if` |

**Littéraux réservés** : `nil` → `VListNil`, `true` → `VInt 1`,
`false` → `VInt 0`.

## Limitations (parser HP)

## État du parseur hôte

Les pièges G.37–G.39 sont des constats historiques de novembre 2026.
L'archive du 2 novembre documente des corrections, mais les trois cas
ne disposent pas actuellement de tests de régression actifs identifiés.

| Cas historique | État documentaire |
|---|---|
| G.37 — `parse_file` sur le seul token `nil` | Correction à revalider |
| G.38 — `let`/`lambda` via `HP.parse_file` | Correction à revalider |
| G.39 — `λ`/`fn` dans une chaîne `.hvn` | Correction hôte documentée, non revalidée ici |

Le script `tests/selfhost_parser.sh` vérifie plusieurs formes du parseur
interprété, compilé QBE et WASM ; il ne remplace pas ces trois tests ciblés.

## Exemple

```hvn
import "lib/heaven_parse.hvn" as HP
import "lib/heaven_eval.hvn" as HE
HE.eval_file (HP.parse_file (HP.lex "(+ 1 2)")) HE.EnvNil
-- → (VInt 3)
```

## Roadmap

| Étape | Statut |
|---|---|
| listes, pairs, booléens | OK (v0.2) |
| `string_concat` | OK (v0.3) |
| `λ`/`fn` via AST | OK (v0.4) |
| `let` désucré | À vérifier sur le parcours complet |
| Régressions G.37/G.38/G.39 | Tests ciblés à ajouter |
| TCO, `@magic`, imports | TODO |

## Voir aussi

- [Self-hosting](39-selfhosting.md) — backend QBE/WASM
- [Annexe G](G-pieges.md) — G.37, G.38, G.39
- [Spec métacircularité](../../spec/_metacircularite_chantier.md)
