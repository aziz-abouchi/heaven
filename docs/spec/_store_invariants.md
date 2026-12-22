# Store — invariant span_a[0] = func

Pour tout .apply, span_a = [func_id, arg0, arg1, ...] où
func_id == node.payload. Toute itération sur les arguments
doit skip [0].

store.apply(func, args) re-préfixe lui-même le func :
passer [arg0, arg1], pas [func, arg0, arg1].

## Sites corrigés (audit 2026-09-28)

| Fichier | Fonction | Bug |
|---|---|---|
| core/proof_core.zig | substituteVar | func itéré + snapshot pool |
| core/commands/cas.zig | simplifyRec | len==2 jamais matché |
| core/proof_helpers.zig | copyIdBetweenStores | func dupliqué |
| core/egraph_rewriter.zig | validTree | func validé 2x |
| core/simplify_engine.zig | nodeCountCost | func compté 2x |
| codegen/expr_latex.zig | emitExpr | head émis 2x |
| core/diff.zig | printTree | func imprimé 2x |
| core/kernel_bridge.zig | test | apply(plus, [plus, ...]) |

## Sites OK (vérifiés)

- proof_core.zig:112 — branche bind/lambda/relation
- egraph_rewriter.zig:393 — branche relation
- format.zig:113 — branche source_file/block
- elab.zig:1251 — branche lambda/bind

## Legacy (non touché)

src/legacy/codegen/forge_latex.zig:204, 213

## Helper proposé

    pub fn applyArgs(store: *const Store, node: Node) []const Id {
        const all = node.span_a.slice(store.pool.items);
        return if (all.len > 0 and all[0] == node.payload) all[1..] else all;
    }

188 sites utilisent span_a.slice. Migration progressive.

## Effet

5 bugs réels corrigés en une session (même classe). Un helper ou
une assertion dans store.apply éviterait la récidive.

## Invariant mémoire — arguments de Store.apply

`Store.apply(func, args)` doit préserver les arguments avant d'appeler
`reserveSpan`. En effet, `args` peut désigner une slice de `pool.items`,
et `reserveSpan` peut réallouer ce buffer.

Règles d'implémentation :

- Jusqu'à 8 arguments : snapshot sur pile.
- En mode debug : snapshot systématique, avec validation des IDs sur
  une copie mutable.
- En ReleaseFast, au-delà de 8 arguments : détection du chevauchement
  entre la slice `args` et la mémoire utilisée de `pool.items`.
- Si les plages se chevauchent : snapshot sur le heap avant réservation.
- Si les plages ne se chevauchent pas : copie directe après réservation.

Les snapshots doivent préserver les données sans modifier la slice
fournie par l'appelant.

Tests associés dans `src/core/expr.zig` :

- arguments provenant directement du pool, avec réallocation forcée ;
- application avec plus de huit arguments, vérifiant le chemin heap.

Cette protection évite une lecture après réallocation et conserve un
chemin rapide pour les grandes slices externes.
