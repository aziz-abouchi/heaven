# Security Policy

## Reporting a vulnerability

Please do **not** report suspected vulnerabilities in public issues, discussions, pull requests, or commit messages.

Use GitHub's private vulnerability reporting for this repository:

1. Open the repository's **Security** tab.
2. Select **Report a vulnerability**.
3. Include the affected commit or release, component, impact, prerequisites, and a minimal reproduction.
4. Avoid including real credentials, personal data, or third-party secrets.

If the private reporting action is unavailable, contact the repository maintainer privately through GitHub before sharing technical details. Do not publish an exploit or proof-of-concept while a report is being triaged.

## What to include

- affected version(s) and commit SHA;
- component and execution mode (interpreter, MIR, QBE, WASM, MCP, FFI);
- attacker-controlled input and required privileges;
- observed impact and reproducibility;
- any known workaround.

## Handling

Reports should be acknowledged, triaged, assigned a severity, and tracked to a fix and regression test. Public disclosure should be coordinated after a fix or effective mitigation is available. The project does not promise a fixed response time until maintainers publish an explicit SLA.

Do not submit benign crashes, ordinary bugs, or feature requests as security reports unless they create a security boundary violation.
