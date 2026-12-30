

---

## Additions proposed on 2026-12-30 (PR #927)

### `stdlib/collections/list.hvn` — generic list algorithms

Pure Heaven functions over the canonical `List a` ADT from `core/std/list.hvn` (`nil` / `cons`); bracket tuple syntax is not a list value. No host calls or capabilities.

- `list_length`, `list_reverse`, `list_append`
- `list_map`, `list_filter`
- `list_foldl`, `list_foldr`
- `list_take`, `list_drop`
- `list_any`, `list_all`, `list_find`, `list_zip`

Contract tests: `tests/test_stdlib_list.hvn`. The tests must be run by the repository test harness before this module is marked stable. Each operation traverses at most the relevant input prefix and is O(n) in that prefix. Recursive implementations may consume stack proportional to the traversed list unless the compiler/runtime guarantees tail-call elimination; callers handling untrusted or very large lists must apply input/resource limits. `list_append`, `list_map`, `list_filter`, `list_reverse`, `list_take`, and `list_zip` allocate result list cells, while `list_drop` returns the untouched suffix. `list_length` returns an integer count rather than the CoreList Peano `zero`/`succ` value.

### `stdlib/path.hvn` — lexical path operations

Pure byte-string operations using `/` as separator; no filesystem access, symlink resolution, cwd lookup, or platform-specific normalization.

- `path_is_empty`, `path_is_absolute`
- `path_basename`, `path_dirname`, `path_extension`
- `path_join` (absolute right operand replaces left)

Contract tests: `tests/test_stdlib_path.hvn`. These helpers are deliberately lexical and must not be used as a filesystem security boundary; filesystem access remains capability-checked through `stdlib/fs.hvn`.
