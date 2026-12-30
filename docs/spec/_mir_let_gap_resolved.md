# Gap MIR : `let x = v in body` non abaissé par compile-qbe (2026-11-30)

**Statut** : gap parseur/normalisation, indépendant de P1 (`3eef653`).
**Impact** : `compile-qbe` / `compile-wasm` refusent les fichiers dont la
racine est `let x = v in body` (forme nue ou `main = …`). L'interpréteur
(`heaven run-mir`) les exécute.

## Repro

    printf 'main = let y = 1 in (y + 41)\n' > /tmp/v11b.hvn
    ./zig-out/bin/heaven compile-qbe /tmp/v11b.hvn -o /tmp/v11b.q
    # -> [COMPILE-QBE] Main body id=..., tag=apply
    # -> error: UnsupportedOp
    ./zig-out/bin/heaven run-mir /tmp/v11b.hvn
    # -> 42

Même comportement avec `(let y = 1 in (y+41))` (forme parenthésée).

## Cause exacte

Le parser de `compile-qbe` (`parseLastExpr`, `src/commands/qbe_cmd.zig`)
ne normalise pas le `let` infix : le body racine a `tag=apply` et
l'opérateur est `let`.

Le dispatch `op_name` dans `MIR.compileExpr`
(`src/core/mir/compile.zig`, ~:490-828) traite `+`/`-`/`*`/… et
`lambda(param, corps, valeur)` (3 args, args[0] sym, ~:492-498,
commentaire « lowering du let infix top-level, beta-réduction ») mais
**pas** `let`. Donc `UnsupportedOp` au catch-all ~:828.

Contraste historique : `heaven.eval` (utilisé par l'ancienne route AST `heaven run`) applique
`normalizeLetChain` avant `eval`, donc MIR ne voit jamais `let` brut sur
le chemin interpréteur — il voit `lambda`/`bind`.

## Fix possible (P3, pas P1)

Option 1 (architecturale) : appeler `normalizeLetChain` (ou équivalent)
dans `compileRoot` (`src/commands/mir_lower.zig:60`) **avant**
`compileExpr`. ~3 lignes. Aligne compile-qbe sur heaven.eval.

Option 2 (locale) : ajouter une branche `let` dans le dispatch
`op_name`, dupliquant le lowering `lambda(x, v, body)` existant. À
éviter — duplique une règle.

## Hors scope

- P1 (`3eef653`) : refactor pur de `compileRoot`. Ne touche ni
  `compileExpr` ni le parser. Le gap existe avant P1 et reste après.
- `10-closure.hvn.skip` : gap adjacent (closures, pas let).

## Lien E1

`run-mir` (`2682109`, E1 étape 1) rend ce gap **mesurable** : tout
programme accepté par l'ancien oracle AST `run` et refusé par `compile-qbe` = soit
abaissement MIR manquant, soit normalisation parseur manquante. Ici,
c'est la seconde.

## Référence

- `src/commands/qbe_cmd.zig` : `parseLastExpr`
- `src/core/mir/compile.zig:490-828` : dispatch `op_name`
- `src/commands/mir_lower.zig:60` : point d'insertion `normalizeLetChain`
- Plan : `_leibniz_mir_plan.md` (P3 : absorber les magics)

## Précision : `bare top-level` OK, `main =` KO (2026-12-01)

`_claims_vs_reality.md` L698-700 : `v11.hvn` (bare `let y = 1 in y + 41`
**sans** `main =`) marche en interp **et** QBE (`42 / 42 / ✓`). Le gap
ne touche **que** la forme `main = let …`.

Hypothèse : `parseLastExpr` normalise le bare top-level mais pas la
définition `main = …`. À vérifier en P3.
