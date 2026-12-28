# CI: reuse validated test evidence

## Observed cost

The successful CI run for `main` at `2ed4c43` took approximately 13 minutes
for the main build-and-test job. Its timestamped log showed:

- `build.sh`: about 5m55s;
- `docgen.py --check`: about 2m07s;
- a separate build step: about 1m48s;
- Zig unit tests: about 1m44s;
- multi-file Heaven tests: about 1m28s.

The repository build script ran unit tests and docgen, while the workflow later
ran the unit, regression and multi-file suites again and invoked docgen in
check mode. The duplication was therefore real, not an assumption based only
on the workflow YAML.

## Changes

- Add opt-in `HEAVEN_SKIP_BUILD_TESTS=1` and `HEAVEN_SKIP_DOCGEN=1` switches
  to `build.sh`. Local builds retain their existing test and documentation
  behavior; CI uses the switches because it runs and records those checks
  explicitly later.
- Capture the existing CI test command outputs in a fresh directory under
  `$RUNNER_TEMP`.
- Create a success marker only after each test command returns zero.
- Write the current Git commit identity and a final `complete` marker only
  after all three evidence-producing suites have succeeded.
- Add `docgen --test-results-dir` to parse these existing logs rather than
  compiling and executing the same suites again.
- Reject missing markers, missing logs, incomplete evidence or evidence from
  another commit.

## Safety argument

This is evidence reuse, not test skipping. The exact test commands remain
blocking CI steps. Shell `pipefail` ensures that `tee` cannot hide a failed
test process. The per-suite success markers are written after successful
completion, and the final marker is written only after the regression and
multi-file suites also pass.

The commit check prevents logs from another checkout being reused. The
standalone docgen mode remains available for local use and still executes its
own suites.

## Expected effect

The workflow no longer runs the unit, regression and multi-file suites from
inside `build.sh` and then repeats them for the explicit CI checks. The
docgen check consumes the logs from those explicit checks rather than running
the suites a second time.

This should remove redundant work, but the actual time saving must be measured
on the final CI run. No numerical speedup is claimed before that measurement.

## Limitations

- This does not yet introduce a full dependency DAG or parallel test sharding.
- It does not reuse Zig build artifacts across incompatible configurations.
- Test output formats remain part of the docgen evidence contract and are
  guarded by parser tests.
- This is empirical CI evidence, not a formal proof of test completeness.
