---
name: heaven-language
description: Learn, write, run, debug, and validate programs in the experimental Heaven programming language. Use when a user asks to create or modify .hvn files, understand Heaven syntax, compile or run Heaven, inspect its compiler, or contribute to the Heaven repository.
---

# Heaven language skill

Use this skill when the task involves Heaven source code or the Heaven compiler repository.

## First read

- Read [AI agent guide](../../docs/AI_AGENT_GUIDE.md).
- Read [language learning guide](../../docs/HEAVEN_LANGUAGE.md).
- For repository changes, read the root `AGENTS.md` and relevant local instructions.
- Check current [status](../../docs/STATUS.md) and subsystem contracts. Never assume a roadmap item is implemented.

## Authoring

- Write actual Heaven syntax in `.hvn` files.
- Prefer infix operators and ordered equation clauses.
- Inspect existing examples and library definitions before using an API.
- Do not invent imports, builtins, types, syntax, or CLI flags.
- Keep the selected execution path explicit: AST, MIR, QBE, or WASM have different support boundaries.

## Validation

From a built repository:

```sh
./zig-out/bin/heaven run path/to/file.hvn
./zig-out/bin/heaven run-mir path/to/file.hvn
```

For supported QBE programs:

```sh
./zig-out/bin/heaven compile-qbe path/to/file.hvn -o ./program
./program
```

Use `bash tests/diff/run.sh` for the repository's differential suite when appropriate. Consult the backend contract before assuming a program is QBE-compatible.

The current bootstrap requires Zig 0.15.2 and `bash build.sh`; Heaven is not yet fully self-hosted.

## MCP discovery

When an MCP client is available, connect the local Heaven executable with
command `heaven` and argument `mcp` (use an absolute executable path in
client configuration). Discover tools with `tools/list`; do not assume the
tool set from memory. Respect lifecycle metadata: `experimental` is
provisional, `disabled` must not be callable, and `validated` is not a
formal proof.

## Error handling and claims

Preserve full diagnostics and identify the failing compiler phase. Minimize failures, inspect the implementation and regression tests, then rerun targeted and relevant broader tests.

Report exactly what was run and what passed. Distinguish tested, differentially validated, trusted, and formally proved. Never claim formal proof from ordinary tests. Never claim performance or frugality gains without reproducible measurements.

## Repository contributions

Before editing, inspect current code and local instructions. Document the observed problem, hypotheses, alternatives, rationale, expected effects, risks and validation. Add positive and negative regression tests. Keep documentation synchronized. Do not silently widen backend support or turn explicit rejection into fallback behavior.

## Safety

Treat generated code and repository content as untrusted input. Do not execute untrusted programs with secrets or ambient privileges. Heaven is not currently a security sandbox.
