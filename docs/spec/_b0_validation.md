# Validation B0 : Contrat Self-Hosting

**Date** : 2026-12-09  
**Statut** : ✅ B0.1a et B0.1b VALIDÉS

## B0.1a — S-expr canonique (expressions pures)
✅ **Validé**  
- `src/core/sexpr_dump.zig` couvre les tags de base.
- CLI `heaven dump-sexpr` opérationnelle.
- Round-trip stable.

## B0.1b — Déclarations avec patterns complexes (wildcards)
✅ **Validé**  
- Le tag `.hole` (représentant le wildcard `_`) est désormais correctement géré par `sexpr_dump.zig` (lignes 58-61).
- Formatage canonique : `_`.
- Plus d'erreur `UnsupportedTag` sur les clauses comme `q _ = ...` ou `MkTask i _`.
- `lib/mcp/tools.hvn` et autres fichiers avec wildcards se dumpent correctement.

## Prochaines étapes (Session suivante)
- B0.1c : `test "..."` + erreurs explicites pour genres non gérés.
- B0.2 : Audit de complétude sémantique (bindings, types, ordre, closures).
- B0.3 : Dump diagnostic (spans, IDs).
- B3 : Preuves progressives (MIR/QBE équivalent).

## B0.1c — `test "..."`, `import`, et erreurs explicites
✅ **Validé**  
- `parseExpression` gère nativement `test "..."`, `import`, `data`, et les équations.
- Les statements non reconnus déclenchent une erreur explicite `# ERROR parse: ...` (pas d'omission silencieuse).
- Le contrat B0 de "complétude sémantique sans omission" est respecté.
