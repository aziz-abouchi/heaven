# HoTT / HIT rank-2 -- roadmap (état vérifié 2027-01-01)

## Decisions actees
- Q1(a) : Path facade rank-1 (refl/sym/trans/ap) + HIT, sans univalence.
- Q2(A) : Hierarchie cumulative Type_0 : Type_1 : Type_2 : ... (Agda-like).

## Etat du codebase

| Composant | Etat |
|---|---|
| lib/hott/path.hvn | LIVRE -- facade rank-1 (witness int, start, end) |
| src/core/types.zig DependentChecker | FAIL-CLOSED, non implémenté : les opérations dépendantes retournent `DependentTypingUnavailable` |
| src/core/types.zig TypeEnv.infer | FAIL-CLOSED, non implémenté : retourne `DependentTypingUnavailable` |
| src/core/types.zig:145 LinearChecker | Existe (QTT), non branche |
| src/core/elab.zig elabDataDecl | tree-sitter ; les paramètres de type sont extraits et liés, mais leur typage dépendant n'est pas établi |
| src/core/expr.zig NativeParser | if + let (fix 1672ce8) -- lambda GAP |
| refl/sym/trans runtime | lib/hott/path.hvn (nouveau) |

## État et chantiers restants

1. (FAIT) path.hvn facade -- 14 tests
2. (PARTIEL) grammar : `path_constructor` ; l'élaboration et la vérification des bornes `from/to` restent à établir
3. Implémenter le DependentChecker réel : règles Π/Σ, vecteurs et quantités, avec tests négatifs
4. Typechecker HIT : verifier loop : base = base
5. Eliminateur + computation rules (ap_loop, transport_loop)
6. Rank-2 : hiérarchie `Type_n` cumulative, après stabilisation des règles de formation et de cumulativité

## Gap parser lambda (à revalider sur le HEAD courant)
Le diagnostic historique signalait l'absence de prise en charge des lambdas par `parsePrimary`. Vérifier le parseur et ses tests sur le HEAD courant avant de conserver ce point comme dette active.
