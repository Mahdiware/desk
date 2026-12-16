# Security Policy

Repository: **https://github.com/Mahdiware/cloudshell-desktop**

Maintainer: **Mohamed Abdifatah Jama (Mahdiware)**

## Supported versions

| Version | Supported |
|---|---|
| 1.0.x | Yes |

## Reporting a vulnerability

Please open a **private** security advisory in the repository (GitHub
"Report a vulnerability") rather than a public issue. Include:

- affected version and commit,
- steps to reproduce and impact,
- relevant `doctor` output (redact hostnames, URLs with tokens and passwords),
- suggested mitigation if you have one.

You should receive an acknowledgement within a reasonable time once the
project is published. Do not include real credentials in reports.

## Security model

- The tool runs as the invoking user and requests elevation only for APT.
- It never executes remote scripts. Custom packages are local DEBs verified
  before `apt-get install`.
- Configuration and manifests are parsed as data, never sourced.
- Generated launch wrappers use the OS sandbox by default and add
  `--no-sandbox` only when the environment blocks it (`APP_SANDBOX=auto`);
  see [docs/SECURITY.md](docs/SECURITY.md).
- Remote services require authentication by default. Disabling it is explicit
  and warned about.

## Out of scope

- Hardening of the underlying cloud container.
- Credentials issued by Cloud Shell/Codespaces or third-party services.
- Vulnerabilities in installed upstream packages (report those upstream).
