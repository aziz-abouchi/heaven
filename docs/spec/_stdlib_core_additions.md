

---

## Additions proposed on 2026-12-30 (PR #927)

### `stdlib/collections/list.hvn` — generic list algorithms

Pure Heaven functions over the canonical `List a` ADT from `core/std/list.hvn` (`nil` / `cons`); bracket tuple syntax is not a list value. No host calls or capabilities.

- `list_length`, `list_reverse`, `list_append`
- `list_map`, `list_filter`
- `list_foldl`, `list_foldr`
- `list_take`, `list_drop`
- `list_any`, `list_all`, `list_find`, `list_zip`

Contract tests: `tests/test_stdlib_list.hvn`. The tests must be run by the repository test harness before this module is marked stable. Each operation traverses at most the relevant input prefix and is O(n) in that prefix. Recursive implementations may consume stack proportional to the traversed list unless the compiler/runtime guarantees tail-call elimination; callers handling untrusted or very large lists must apply input/resource limits. `list_append`, `list_map`, `list_filter`, `list_reverse`, `list_take`, and `list_zip` allocate result list cells, while `list_drop` returns the untouched suffix. `list_length` returns an integer count rather than the core List Peano `zero`/`succ` value.

### `stdlib/path.hvn` — lexical path operations

Pure byte-string operations using `/` as separator; no filesystem access, symlink resolution, cwd lookup, or platform-specific normalization. `basename("/")` and `basename("////")` return `/`; `dirname("")` returns `.`; `dirname("///file")` returns `/`. Trailing separators are scanned by index and trimmed with at most one result substring. `join(left, "")` returns `left`, `join("", right)` returns `right`, and an absolute right operand replaces left.

- `path_is_empty`, `path_is_absolute`
- `path_basename`, `path_dirname`, `path_extension`
- `path_join` (absolute right operand replaces left)

Contract tests: `tests/test_stdlib_path.hvn`. The trimming and basename/dirname scans are O(n) time with at most one output substring allocation; recursive scans may use O(n) stack in the worst case, so callers must bound untrusted path lengths. `path_join` performs zero, one or two concatenations. These helpers are deliberately lexical and must not be used as a filesystem security boundary; filesystem access remains capability-checked through `stdlib/fs.hvn`.


### Optimisation ciblée — `path_extension` sans basename intermédiaire

La première version de `path_extension` appelait `path_basename`, matérialisait une sous-chaîne, puis créait une seconde sous-chaîne pour l'extension. La version optimisée calcule directement la borne de base et le dernier point dans le chemin source, puis ne matérialise que le résultat final. Elle conserve le contrat lexical existant pour les dotfiles, extensions finales, chemins imbriqués et séparateurs finaux.

- Effet structurel attendu : suppression de la matérialisation intermédiaire du basename.
- Complexité en temps : O(n), avec scans récursifs indexés.
- Allocation/copie exacte : non mesurée ; `string_substring` alloue un buffer et copie les octets, mais le coût de `string_of_bytes` doit être comptabilisé séparément.
- Risque : profondeur de récursion O(n) dans les scans, non résolue par cette modification.
- Validation ajoutée : extension imbriquée avec séparateurs finaux, dotfile imbriqué, point terminal et point présent uniquement dans le répertoire.
- Statut : optimisation structurelle proposée dans PR #927 ; benchmark long-path apparié requis avant toute revendication de gain.
