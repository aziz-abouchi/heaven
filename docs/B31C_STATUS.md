# B3.1-c Status: QBE Function Emission in Heaven

> **Archive de travail historique — ne pas utiliser comme statut courant.** Les résultats 13/16 et les limitations parser ci-dessous appartiennent à une campagne B3.1-c ancienne. Ils ne sont pas revalidés sur le `main` 2026-12-30. Consulter `docs/STATUS.md`, les tests actuels et la CI du HEAD visé avant toute décision. Ce fichier est conservé pour la traçabilité du jalon.


## Validated Components ✅

1. **Data Types**: `Reg`, `Instr`, `InstrList`, `Block`, `MirFn`
2. **Pattern Matching**: Exhaustive matching on ADTs
3. **Recursion**: List processing via `INil | ICons`
4. **Character Generation**: `@char_string 123` → `{`, `@char_string 125` → `}`, `@char_string 10` → `\n`
5. **String Concatenation**: `string_concat` binary operation
6. **Fixed-Arity Helpers**: `c2`, `c3`, `c4` enforce proper grouping

## Known Parser Limitations ⚠️

1. **Deep Nesting**: Chains of `string_concat` beyond 3-4 levels trigger `InvalidSyntax`
2. **Literal Characters**: `{`, `}` in string literals cause parser crashes
3. **Let-in Scoping**: `let ... in` fails in certain contexts (function bodies, nested test blocks)

## Workaround Strategy

Use fixed-arity helper functions (`c2`, `c3`, `c4`) to enforce binary grouping and avoid deep nesting. Generate special characters via `@char_string` instead of literals.

## Test Results

- **Passing**: 13/16 tests (81%)
- **Failing**: 3/16 tests (parser limitations on complex compositions)

## Next Steps

- B3.1-d: Function calls (build on validated components)
- Parser improvements: Address structural limitations in future session
- Alternative: Explore HoTT/π-calcul horizons for theoretical work
