# Security policy

Heaven is experimental software under active development. It is not a security
sandbox and must not be used as the sole isolation boundary for untrusted code,
secrets, or production workloads.

## Reporting a vulnerability

Please do not publish exploit details, weaponized inputs, credentials, or
private data in a public issue or pull request.

1. If GitHub's **Security → Report a vulnerability** option is enabled for this
   repository, use it to create a private report.
2. If private reporting is unavailable, open a minimal public issue titled
   **Private security contact requested**. Do not include exploit details.
   The maintainers can then arrange a private channel.

A useful report includes the affected commit or release, component and
configuration, impact, a minimal reproduction, and any relevant logs with
secrets and personal data removed. Please distinguish a demonstrated exploit
from a theoretical concern.

## Scope and response

The security scope includes the parser and deserializers, Core and MIR
validation, compiler backends, runtime and FFI boundaries, MCP tools, network
features, build workflows, and third-party dependencies.

Reports are triaged by impact and reproducibility. There is no guaranteed
response or remediation deadline while the project remains experimental.
A fix should include a regression test, a documented security impact, and
validation on the exact commit intended for release.

## Current limitations

- The compiler is not a sandbox for native code.
- Proof-carrying compilation is a design direction, not a general implemented
  guarantee.
- QTT, capabilities, resource budgets, and isolation are incomplete.
- A successful test or differential comparison is evidence for the tested
  cases, not a proof of absence of vulnerabilities.
