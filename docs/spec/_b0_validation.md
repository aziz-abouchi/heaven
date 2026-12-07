# Validation B0 : Contrat Self-Hosting

**Date** : 2026-12-07  
**Statut** : B0.1a validé, B0.1b en cours

## B0.1a — S-expr canonique (expressions pures)
✅ **Validé**  
- `src/core/sexpr_dump.zig` couvre les 6 tags de base : `lit`, `sym`, `apply`, `bind`, `lambda`, `conditional`.
- CLI `heaven dump-sexpr` opérationnelle (commit `b7af57e`).
- Round-trip stable sur 3 exécutions consécutives.
- 7 fichiers `tests/diff/*.hvn` passent sans erreur `UnsupportedTag`.

## B0.1b — Déclarations avec patterns complexes
🚧 **En cours / Gap identifié**  
Le formateur actuel échoue sur les clauses de fonction utilisant :
- Wildcards : `q _ = @char_string 34`
- Constructeurs : `task_id (MkTask i _) = i`
- Équations top-level : `tok_eq _ _ = false`

**Cause** : `sexpr_dump.zig` formate des `Id` (nœuds du store), mais les patterns complexes dans les clauses de fonction (`FunctionClause`) sont représentés avec des structures (ex: `.bind` avec `aux != 0` ou `span.len != 1`) que le formateur rejette actuellement par sécurité (exigence 2 du contrat B0 : pas d'omission silencieuse).

**Prochaine action** : Étendre `sexpr_dump.zig` pour formater les `FunctionClause` et les `DataDecl` enregistrés dans le moteur, ou implémenter un walker sur `self.engine.fns` comme spécifié dans la roadmap (Session 50).

## B0.1c — `test "..."` et erreurs explicites
⏳ **À valider** après B0.1b.

## B0.2 — Audit de complétude sémantique
⏳ **Bloquant pour B3**. Nécessite B0.1 vert.

## B0.3 — Dump diagnostic (spans, IDs)
⏳ **À faire**. Outil de debug non normatif.
