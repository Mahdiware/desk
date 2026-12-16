# Cloud Shell Desktop

**A modular, user-space Linux desktop installation and management toolkit for Google Cloud Shell, GitHub Codespaces, and similar containers.**

Version 1.0.0 · Author: **Mohamed Abdifatah Jama (Mahdiware)** · License: **MIT**

> Repository: **https://github.com/Mahdiware/cloudshell-desktop**. This is the
> authoritative upstream used by `install.sh`, release discovery and all
> self-update instructions. Forks can override `CSD_REPOSITORY` /
> `CSD_REPOSITORY_URL`.

---

## Introduction

Cloud Shell Desktop turns a Debian/Ubuntu-compatible cloud container into a
usable browser-accessible Linux desktop. It installs a desktop environment, a
remote-access backend, useful applications, a dark theme, and launch wrappers,
then manages the desktop session as an ordinary **user-space process** — no
systemd or GPU required.

The project began as a single script. It is now a small framework: providers
(desktops, remote backends, applications, themes) are separate modules with
explicit interfaces, configuration is validated data rather than executed
shell code, and the CLI has consistent commands and exit codes.

## Features

- Two desktop providers: **XFCE** and **Openbox**; select one or both.
- Two independent remote backends: **Selkies** (WebRTC/WebSocket streaming)
  and **VNC** (Xvfb + x11vnc, optional noVNC browser access).
- Google Chrome and OpenCode Desktop installers with safe launch wrappers.
- Greybird dark GTK/Xfce theme, applied idempotently.
- Configurable port, FPS, bitrate, resolution, encoding, origin and resource
  presets (`low-bandwidth`, `balanced`, `high-quality`).
- Custom DEB package manager for GitHub Releases and direct URLs, with
  architecture validation, SHA-256 verification and APT dependency resolution.
- Platform detection (distribution, architecture, container, Cloud Shell,
  Codespaces, systemd, GPU, CPU and memory) with honest capability reporting.
- Reliable process-group session lifecycle: stale PID detection, PGID reuse
  checks, graceful shutdown and forced termination only after re-validation.
- **Never kills an unrelated process that occupies a port.**
- `start`, `stop`, `restart`, `status`, `logs`, `doctor`, `version`, `help`.
- Management: `backup`, `restore`, `security audit`, `session info`, `perf`,
  `config validate`, `password rotate`, `desktop test`, `remote test`,
  `package update`.
- ShellCheck-clean Bash, 212 automated assertions, failure-injection tests,
  and CI workflow templates.

## Supported environments

| Environment | Notes |
|---|---|
| Google Cloud Shell | Debian/Ubuntu-compatible, ephemeral, passwordless sudo, `WEB_HOST` enables Web Preview, no systemd, no GPU assumed |
| GitHub Codespaces | Ubuntu containers, port forwarding via `GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN`, no systemd assumed |
| Other Debian/Ubuntu containers | Works when dpkg/apt and passwordless sudo (or root) are available |

Bash 4.4+ and Python 3 are required. Architecture support: `amd64` and `arm64`.

## Architecture overview

```
bin/cloudshell-desktop          entrypoint: resolve root, load libs, dispatch CLI
lib/                            shared libraries (config, platform, downloads,
                                packages, network, process, services, registries)
modules/desktops/               provider modules: xfce.sh, openbox.sh
modules/remote/                 backend modules: selkies.sh, vnc.sh
modules/applications/           chrome.sh, opencode.sh
modules/themes/                 greybird-dark.sh
modules/packages/               custom-debs.sh (package command implementation)
config/                         defaults, presets and component catalog
templates/                      generated wrappers and desktop autostart files
tests/                          isolated, non-destructive test suite
docs/                           task-focused documentation
```

Providers are discovered from `modules/**/*.sh`; adding a provider does not
require editing the CLI. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for the
exact function contracts.

## Installation

### From a local checkout

```bash
git clone https://github.com/Mahdiware/cloudshell-desktop.git
cd cloudshell-desktop
./install.sh
```

`install.sh` copies the project to
`~/.local/share/cloudshell-desktop`, links
`~/.local/bin/cloudshell-desktop`, and preserves
`~/.config/cloudshell-desktop`. Use `./install.sh --update` to replace an
existing installation.

### From GitHub (after configuring the repository)

```bash
curl -fsSL https://raw.githubusercontent.com/Mahdiware/cloudshell-desktop/main/install.sh | bash
```

This uses the repository default automatically. Set `CSD_REPOSITORY` (or
`CSD_ARCHIVE_URL`) only when installing from a fork or mirror. Full details:
[docs/INSTALLATION.md](docs/INSTALLATION.md).

### Quick start

```bash
# Google Cloud Shell / Codespaces: full XFCE + Selkies, then start
cloudshell-desktop install --desktop xfce --remote selkies --port 6077

# Low-memory container: Openbox + VNC with balanced preset
cloudshell-desktop install --desktop openbox --remote vnc --preset low-bandwidth

# After an environment restart
cloudshell-desktop start
cloudshell-desktop status
```

In Cloud Shell, open **Web Preview → Preview on port 6077**. In Codespaces,
forward port 6077. The printed URL uses `WEB_HOST` or
`GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN` when available.

## Usage

```
cloudshell-desktop install                    # install everything from config
cloudshell-desktop update | uninstall
cloudshell-desktop start | stop | restart | status | logs | doctor
cloudshell-desktop version | help

cloudshell-desktop desktop list | install xfce | select openbox | test xfce
cloudshell-desktop remote list | install vnc | select selkies | test vnc
cloudshell-desktop apps list | status | install ID | reinstall ID | repair ID
cloudshell-desktop apps launch ID | logs ID
cloudshell-desktop package add | install | update ID | list | show | remove
cloudshell-desktop config show | set KEY=VALUE | edit | reset | validate
cloudshell-desktop backup [-o ARCHIVE] | restore ARCHIVE
cloudshell-desktop security audit | session info | perf [SECONDS]
cloudshell-desktop password rotate [selkies|vnc]
```

Install/start options include `--desktop`, `--remote`, `--port`, `--fps`,
`--bitrate`, `--resolution`, `--preset`, `--with-app`, `--no-chrome`,
`--no-opencode`, `--no-theme`, `--no-start`. Global options: `--config FILE`,
`--verbose`, `--quiet`, `--yes`, `--no-color`.

Exit codes: `0` success, `1` error, `2` usage, `3` config, `4` platform,
`5` privilege, `6` download, `7` package, `8` service, `130` interrupted.

## Configuration

Configuration is a strict `KEY=VALUE` file at
`~/.config/cloudshell-desktop/cloudshell-desktop.conf`. It is **parsed, never
sourced**, so shell metacharacters in values cannot execute. Defaults live in
`config/defaults.conf`; presets in `config/presets.conf`.

```bash
cloudshell-desktop config show
cloudshell-desktop config set PORT=6080
cloudshell-desktop config set PRESET=low-bandwidth
cloudshell-desktop config edit
cloudshell-desktop config reset
```

Explicit CLI flags override the config for that run; user config overrides
presets. `SELKIES_FIXED_RESOLUTION=true` makes Selkies honor `RESOLUTION` via
its manual width/height settings; the default keeps client-negotiated
resolution for mobile browsers. See [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## Custom DEB packages

Packages are defined without touching core source:

```bash
# GitHub Releases (latest stable asset chosen by architecture)
cloudshell-desktop package add --name mytool --repo owner/repo \
    --description 'My tool' --arch amd64,arm64

# Pinned release and exact asset
cloudshell-desktop package add --name mytool --repo owner/repo \
    --version v1.2.0 --asset mytool_1.2.0_amd64.deb --sha256 <64-hex>

# Direct URL
cloudshell-desktop package add --name example \
    --url https://example.com/example_amd64.deb --sha256 <64-hex>

cloudshell-desktop package install mytool
cloudshell-desktop package list
cloudshell-desktop package remove mytool
```

Each package checks architecture compatibility, verifies a SHA-256 checksum
when available (and fails under `CHECKSUM_POLICY=require`), validates the DEB
archive, installs with APT so dependencies resolve, and records the result.
See [docs/CUSTOM-PACKAGES.md](docs/CUSTOM-PACKAGES.md).

## Security notes

- Basic authentication is **enabled by default** for Selkies (generated
  password, stored mode `0600`) and a password is required for VNC by default.
  Selkies binds publicly only when `SELKIES_PUBLIC=true` (needed for web
  preview); VNC binds to `127.0.0.1` by default.
- Disabling authentication (`SELKIES_AUTH=none`, `VNC_AUTH=none`) is an explicit
  opt-in and is warned about; unauthenticated VNC on `0.0.0.0` is refused.
- A port conflict is reported with owning PIDs; unrelated processes are never
  killed.
- Generated Chrome/OpenCode wrappers use the normal OS sandbox by default
  (`APP_SANDBOX=auto`). `--no-sandbox` is added **only** when unprivileged user
  namespaces are actually unavailable, or when explicitly requested with
  `APP_SANDBOX=always`. It weakens process isolation; see
  [docs/SECURITY.md](docs/SECURITY.md). The system sandbox is never disabled
  globally.
- Wrappers restore `DISPLAY`, `XAUTHORITY` and `DBUS_SESSION_BUS_ADDRESS` from
  the active session when launched from the CLI, so applications work from the
  menu and the command line.
- Post-install hooks are local files only, are opt-in via
  `ALLOW_POST_INSTALL_HOOKS=true`, and run as the current user (never root).
  No remote script is ever executed.

See [docs/SECURITY.md](docs/SECURITY.md) and [SECURITY.md](SECURITY.md).

## Troubleshooting

- `cloudshell-desktop doctor` prints detection, binaries, sessions, ports and
  log locations.
- `cloudshell-desktop logs` shows the setup log and both session logs.
- If a port is busy, choose another with `--port` or stop the owning process
  yourself; the tool will not do it for you.
- Selkies in this container uses basic auth; read the password printed once at
  `start` (it is never written to logs).

More: [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## Validation status

Capabilities are reported at the level they were actually verified:

| Area | Status |
|---|---|
| Static analysis and unit tests (302 assertions) | Tested locally with `make check` (ShellCheck 0.9.0, `bash -n`, 13 test files) |
| Failure injection, mocked downloads, invalid manifests/checksums, stale PIDs, port conflicts, config migration, installer rollback | Integration-tested in an isolated temp home |
| Selkies + XFCE and Selkies + Openbox: install of backend, auth, start, HTTP, WebSocket upgrade, browser client, resolution/fps/bitrate settings, graceful stop, restart | Integration-tested on Google Cloud Shell |
| VNC + XFCE and VNC + Openbox: package install, Xvfb/desktop startup, RFB auth handshake, noVNC HTTP, graceful stop | Integration-tested on Google Cloud Shell |
| Installer local checkout, `--update` config preservation, uninstall link safety | Integration-tested in isolated prefixes |
| GitHub release asset discovery and direct-URL DEB install with SHA-256 | Tested against live GitHub API and Ubuntu archive; API error paths (404/403/network/invalid JSON) unit-tested |
| Chrome and OpenCode: real DEB reinstall, launcher regeneration, graphical launch in XFCE + Selkies, page load and clean shutdown | Tested locally; see `docs/PRODUCTION-READINESS-REPORT.md` |
| All four desktop/backend combinations (start, auth, HTTP, stop, no stale processes) | Tested locally on Ubuntu 24.04 / Cloud Shell container |
| GitHub Codespaces, standard Ubuntu (non-Cloud-Shell), Debian | Not yet tested live; detection logic unit-tested with overrides |
| Real mobile browsers, WebRTC media path, long-running stability/throughput benchmarks | Not yet tested |

See [docs/VALIDATION-REPORT.md](docs/VALIDATION-REPORT.md) for the commands,
observed output and remaining limitations. Nothing in this repository has been
published or pushed to GitHub.

## Project structure

See the tree above and [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). Every module
has one responsibility; there are no placeholder modules.

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and
[docs/TESTING.md](docs/TESTING.md). Run `make check test` before opening a PR.

## License

MIT © 2026 Mohamed Abdifatah Jama (Mahdiware). See [LICENSE](LICENSE).
