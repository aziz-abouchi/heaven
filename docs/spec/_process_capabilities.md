# Capability-scoped host process API

Status: design specification; implementation is not complete.

## Purpose

Provide a narrow host-process primitive for Heaven-native tooling (doctor,
test runners, code generators and build orchestration) without giving ordinary
programs ambient shell access. This API is a platform boundary, not a shell
interpreter and not a general-purpose command launcher.

## Security model

A caller must hold a live `ProcessCap` issued by a trusted host/session.
The capability is opaque, non-forgeable, revocable, and scoped to an explicit
policy. Possession of a process API module or a string containing an executable
path is not authorization.

The host policy must define:

- an exact executable allowlist (canonical executable identity, not a shell
  command string or PATH search);
- permitted working-directory roots and whether a per-invocation cwd override
  is allowed;
- environment variables that may be inherited, set, or removed;
- maximum concurrent children per capability and per host;
- maximum argv count and total encoded argv bytes;
- independent stdout and stderr byte quotas;
- a finite execution deadline and a bounded termination/reap grace period;
- whether process-tree containment is available on the target platform.

Default-deny applies to executables, environment inheritance, cwd changes,
network access inherited from the child, and all optional privileges.

## Invocation contract

The public interface should accept an argv vector, never a shell command.
Argument boundaries must be preserved exactly; no interpolation, expansion,
redirection, globbing, pipelines, or implicit shell invocation is permitted.

An invocation request contains:

- the opaque capability handle;
- an allowlisted executable identity;
- argv (including argv[0] under a documented convention);
- optional cwd selected from capability-approved roots;
- an explicit environment delta validated against the capability;
- timeout and output limits that may only tighten host policy.

The implementation must reject NUL-containing arguments, invalid UTF-8 where
the platform contract requires UTF-8, excessive argument counts/bytes, paths
outside approved roots, unknown environment keys, and requests that exceed
quotas before spawning.

## Lifecycle and resource ownership

The host owns the child handle from successful spawn until it is reaped.
Every path (normal exit, timeout, cancellation, output-limit breach, I/O
failure, and caller abandonment) must converge on exactly-once cleanup.

Cancellation must terminate the child using the strongest supported
platform mechanism, wait only for the configured grace period, escalate when
supported, and always attempt to reap. A timeout is not equivalent to a
successful exit. The API must not leak child handles, pipes, descriptors,
quota reservations, or allocator-owned buffers.

Output capture must drain stdout and stderr concurrently to avoid pipe
deadlocks. Output is bounded independently per stream. On overflow, stop
accepting additional bytes and terminate or otherwise fail the invocation
according to policy; never silently truncate and report success.

## Result and diagnostics

Return a structured result with:

- termination kind: exited, signaled, timed_out, cancelled, output_limit,
  spawn_failed, or io_failed;
- exit status when the process exited;
- signal/status details when available;
- bounded stdout and stderr bytes plus truncation/limit metadata;
- elapsed monotonic duration;
- stable error code and actionable diagnostic for failures.

Do not collapse signal termination, spawn errors, timeout, or I/O errors into
an arbitrary exit code. Diagnostics must identify the rejected policy field
and explain the corrective action without exposing secrets from the
environment or filesystem.

## Platform strategy

Keep policy validation and lifecycle semantics platform-neutral. Platform
adapters implement executable resolution, spawn, pipe draining, termination,
and reaping. Unsupported guarantees must be explicit capabilities of the
adapter; do not silently claim process-tree containment or hard timeouts where
the OS backend cannot provide them.

The initial supported backend should be the native Linux target used by CI.
Other native targets must fail closed until their adapter passes the same
contract tests. WASM/freestanding targets must not expose host process spawning.

## Required tests

### Authorization and input validation

- absent, revoked, forged, and cross-session capabilities are rejected;
- executable not in the exact allowlist is rejected;
- PATH lookup and shell metacharacters never cause command interpretation;
- cwd traversal and symlink escape are rejected according to canonical-root
  policy;
- environment inheritance is empty unless explicitly granted;
- argv count, byte, NUL, and encoding limits are enforced before spawn.

### Lifecycle and resource bounds

- stdout and stderr can fill concurrently without deadlock;
- stdout and stderr limits are independently enforced;
- timeout and cancellation terminate and reap the child;
- output-limit breach terminates and reaps the child;
- spawn and pipe failures release all quota reservations and descriptors;
- concurrent-child limits are race-safe under actor concurrency;
- repeated cancellation/cleanup is idempotent;
- abandoned invocations cannot outlive their owning session policy.

### Platform and regression

- signal termination is distinct from nonzero exit;
- no shell is invoked implicitly;
- no process API is linked into WASM/freestanding builds;
- all supported platform adapters pass the same behavioral suite;
- fuzz argv, environment, cwd, policy decoding, and lifecycle transitions.

## Migration plan

1. Preserve the existing low-level helper only as an internal adapter detail;
   remove direct ambient use from application-facing modules.
2. Introduce opaque capability issuance and policy validation.
3. Add bounded concurrent stdout/stderr draining and structured outcomes.
4. Add timeout, cancellation, escalation, and exactly-once reaping.
5. Wire Heaven-native tooling through the capability API.
6. Port callers one at a time; keep Python/Shell oracles only while parity tests
   prove equivalent behavior. Delete wrappers only after all callers and CI
   have migrated.
7. Add platform backends only after the Linux contract suite is stable.

## Acceptance criteria

The API is not considered complete until every required test passes in CI,
the native Heaven tools use it, unsupported targets fail closed, and the
security review confirms that no untrusted source can select an arbitrary
executable or obtain ambient environment/cwd privileges.
