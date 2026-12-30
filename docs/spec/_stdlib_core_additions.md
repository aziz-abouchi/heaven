

---

## Additions proposed on 2026-12-30 (PR #926)

### `stdlib/collections/list.hvn` — generic list algorithms

Pure Heaven functions over the native list constructors; no host calls or capabilities.

- `list_length`, `list_reverse`, `list_append`
- `list_map`, `list_filter`
- `list_foldl`, `list_foldr`
- `list_take`, `list_drop`
- `list_any`, `list_all`, `list_find`, `list_zip`

Contract tests: `tests/test_stdlib_list.hvn`. The tests must be run by the repository test harness before this module is marked stable. Complexity is linear in the traversed list; `list_append` and `list_reverse` allocate result list cells, while `list_drop` returns the untouched suffix.

### `stdlib/path.hvn` — lexical path operations

Pure byte-string operations using `/` as separator; no filesystem access, symlink resolution, cwd lookup, or platform-specific normalization.

- `path_is_empty`, `path_is_absolute`
- `path_basename`, `path_dirname`, `path_extension`
- `path_join` (absolute right operand replaces left)

Contract tests: `tests/test_stdlib_path.hvn`. These helpers are deliberately lexical and must not be used as a filesystem security boundary; filesystem access remains capability-checked through `stdlib/fs.hvn`.
