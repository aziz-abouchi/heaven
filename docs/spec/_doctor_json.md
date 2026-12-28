# Heaven-native doctor JSON report

**Status:** prototype contract exercised in CI; this is a repository-input inventory, not a full environment or security audit.

The JSON reporter emits one object with a checks array. Each check has exactly:

- name: stable human-readable check label;
- status: ok or error;
- path: repository-relative input path.

The current report contains 12 required repository inputs and fails closed in CI if the JSON record is missing/duplicated, the schema shape differs, a name is duplicated, or any required input is not present.

The text and JSON doctor views intentionally share the same 12 checks. The JSON reporter uses explicit zero-argument function calls such as jsonN 0 because Heaven definitions are clauses, not mutable local variables.

The doctor does not currently verify Zig/QBE/Git versions, OS dependencies, file digests, executable permissions, test outcomes, network posture or runtime security. A successful report means only that the listed repository inputs are readable and non-empty. It is not a proof of buildability, correctness, trust-base soundness or production readiness.
