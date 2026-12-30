# Docgen: fail-closed extraction of test evidence

## Observed problem

`scripts/docgen.py` extracts test counts by matching command output. Before
this change, an absent or changed summary format produced `?` for some
counters but did not itself fail the documentation check. A command could
return zero while no recognized test summary was found, allowing incomplete
evidence to flow into generated documentation.

The subprocess calls also had no timeout. A stalled compiler or test command
could therefore hold the documentation check indefinitely.

## Changes

- Parse Zig and Heaven test summaries through small deterministic helpers.
- Reject missing summaries, zero denominators and impossible passed/total
  relationships.
- Treat a missing summary as a blocking extraction error, independently of
  the subprocess exit code.
- Bound each docgen subprocess with
  `HEAVEN_DOCGEN_COMMAND_TIMEOUT` (default: 900 seconds).
- Record timeout as exit code 124 and command-launch failure as 127; preserve
  available partial output for diagnostics.
- Add unit tests for valid summaries, malformed/missing summaries, timeout
  configuration and timeout reporting.
- Run those tests in the existing lightweight `static-contracts` job.

## Rationale and alternatives

A successful process exit is not sufficient evidence that the expected tests
actually ran. The extractor must validate both the exit status and the
presence and internal consistency of the expected summary.

A configurable finite timeout is preferable to an unbounded wait. The default
is deliberately generous because the commands compile and execute repository
test suites; CI can override it for a different environment.

This change does not attempt to remove the repeated test execution performed
by docgen. That is a separate CI orchestration concern and must be solved by
reusing trustworthy test evidence, not by skipping tests or fabricating
counts.

## Evidence classification

- **Observed:** docgen previously used regex matches with `?` fallbacks and
  did not add those missing summaries to its failure list.
- **Observed:** subprocess.run had no timeout.
- **Inference:** a successful command with changed output could pass without
  producing valid test counts; a hung command could block indefinitely.
- **Guarantee introduced:** recognized summary data must be present and
  structurally consistent before documentation facts can be emitted.
- **Not guaranteed:** this does not prove that the underlying test suite is
  complete, correct or exhaustive. It validates the evidence format and
  process status only.

## Validation

The new tests are part of CI's static-contracts job. A successful CI run for
the final branch SHA is still required before this change is considered
validated. No performance gain is claimed.
