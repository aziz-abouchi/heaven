# GREEN & FAST: integrity of CI benchmark evidence

## Problem observed

The benchmark command in `.github/workflows/ci.yml` was piped through
`tee` without enabling Bash `pipefail`. In the default GitHub Actions Bash
shell, the pipeline status can therefore be the status of `tee`, not the
benchmark process. A failed benchmark could be reported as a successful step.

The JSON report and text summary were written under `$RUNNER_TEMP`, but no
artifact step preserved them after the ephemeral runner ended. The job summary
was human-readable, but the raw samples and provenance could not be retrieved
from the workflow run.

The energy delta collector also accepted samples without verifying that both
readings came from the same named powercap domain and counter range. A
plausible-looking delta could therefore be computed from incompatible samples.

## Changes

- Enable `set -euo pipefail` before the benchmark pipeline so `tee` cannot
  mask a non-zero benchmark exit status.
- Upload the JSON report and text summary as a 30-day GitHub Actions artifact.
  The upload runs under `always()` and tolerates absent files, preserving
  partial diagnostics without converting a benchmark failure into success.
- Reject energy samples with missing/empty or mismatched domain names,
  mismatched counter ranges, negative readings, invalid ranges, or readings
  outside the declared range.
- Permit wraparound only when both samples expose the same valid maximum
  counter range. Without a range, only monotonic readings are accepted.
- Record availability, scope, method and known limitations for wall time,
  process CPU, RSS and package energy.
- Add focused regression tests for invalid provenance and unsupported versus
  invalid energy observations.

## Rationale and alternatives

A missing or inconsistent hardware counter must not be repaired by inference.
Returning `null` and marking the observation `invalid` is preferable to
publishing an untrustworthy number. A genuinely unavailable counter is marked
`unsupported`, which is distinct from a malformed observation.

The artifact is intentionally diagnostic rather than a release artifact.
Thirty-day retention is sufficient for review and regression investigation
without retaining transient benchmark data indefinitely.

## Evidence classification

### Observed facts

- The benchmark step writes its report and summary under `$RUNNER_TEMP`.
- Its command is piped through `tee`.
- The CI workflow previously had no upload step for those report files.
- The collector reads Linux powercap package energy counters when available.

### Inferences addressed

- Without `pipefail`, the pipeline can hide a failed benchmark command.
- Without artifact upload, runner-local raw measurements are lost after the
  workflow job ends.
- Domain/range mismatches can make an energy delta invalid even if arithmetic
  yields a non-negative number.

### Guarantees and limits

- The changes enforce failure propagation and preserve report files when they
  exist. They do not prove benchmark fairness or performance superiority.
- Package energy remains a device-domain measurement and includes unrelated
  system activity. It is not attributed to the benchmark process.
- CPU and RSS remain process-level sampled observations; short-lived peaks and
  the final CPU increment may be missed.
- A successful unit test or CI run is empirical validation, not a formal proof.

## Validation plan

- Run the benchmark metrics unit tests.
- Run the CI workflow and inspect the benchmark step exit status.
- Confirm that the JSON and summary are attached as workflow artifacts.
- Inspect raw samples and metadata before making any performance claim.

No performance improvement is claimed by this integrity change.
