# Differential backend compilation budgets

The differential suite bounds compiler subprocesses as well as generated-program
execution. Both use TERM followed by a forced KILL after a two-second grace period,
so a child that ignores TERM cannot hold the job indefinitely. QBE and WASM compilation use `DIFF_COMPILE_TIMEOUT`, expressed in
seconds, with a default of 30 seconds. CI can override this value when a measured
workload justifies a different budget; it must be a positive base-10 integer.

A timeout is a test failure, never a skip. The guard distinguishes:
- timeout (including forced termination after the grace period);
- non-zero compiler exit;
- successful compiler exit without the required artifact;
- invalid timeout configuration or missing timeout utility.

Partial artifacts are removed on every failure path. The QBE executable's own
5-second runtime timeout is also checked independently of stdout comparison, so
a timed-out process cannot pass merely because it printed the expected prefix. QBE output must be a non-empty executable;
WASM output must be a non-empty regular file. The focused guard test exercises success,
compiler failure, missing/empty output, timeout with partial-output cleanup, invalid configuration, and a runtime child that ignores TERM using a
controlled fake compiler/process. The full differential suite remains responsible for
semantic parity and must be run separately.

The 30-second default is a safety bound, not a measured performance target.
Do not reduce it without comparing complete CI duration and preserving the
slowest valid fixture with margin. No FAST/GREEN improvement is claimed until
paired CI measurements exist.
