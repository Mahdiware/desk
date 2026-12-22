# Desk

Desk turns a Debian/Ubuntu-compatible cloud container into a browser-accessible
Linux desktop. It installs a desktop environment and a remote-access backend,
then runs the session as an ordinary user-space process — no systemd, no daemon
and no GPU required.

Desk is a single command, `desk`, with no background service of its own. Its
configuration is a strict `KEY=VALUE` file that is parsed rather than sourced,
and all generated state stays in the invoking user's XDG directories.

Version 1.0.0 · Author: Mohamed Abdifatah Jama (Mahdiware) · License: MIT
· Repository: <https://github.com/Mahdiware/desk>

## What it solves

Cloud Shell, Codespaces and similar containers give you a shell and a web
preview mechanism, but no persistent graphical desktop. Desk fills that gap:
it provisions XFCE or Openbox, starts a remote backend, installs a small set of
applications, and keeps the session under control across environment restarts.
Every operation runs as the invoking user; elevation is requested only for APT.

## Features

- Desktop environments: XFCE and Openbox, installable individually or together.
- Remote backends: Selkies (WebRTC), raw VNC, and VNC with a noVNC browser
  frontend. Each has its own validated configuration and process lifecycle.
  VNC modes synchronize the text clipboard in both directions.
- User-space session management with process groups, stale-PID checks and
  graceful shutdown. A port owned by an unrelated process is reported, never
  killed.
- Strict configuration parsing, resource presets and validated CLI overrides.
- Chrome and OpenCode Desktop launch wrappers that restore the active session's
  display and D-Bus environment.
- Optional Greybird dark theme and a custom DEB package manager for GitHub
  Releases or direct URLs, with architecture, checksum and APT checks.
- Commands for lifecycle, diagnostics, backups, security audit and application
  repair. See `desk help` for the full list.

## Supported environments

| Environment | Notes |
|---|---|
| Google Cloud Shell | Debian/Ubuntu-compatible; Web Preview exposes the configured port; no systemd assumed |
| GitHub Codespaces | Ubuntu containers; port forwarding via `GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN` |
| Other Debian/Ubuntu containers | Require `dpkg`/APT and either root or usable `sudo` |

Requirements: Bash 4.4+, Python 3, `curl`, `tar`, `sha256sum`, `coreutils`,
`ss`, and an `amd64` or `arm64` host. Other distributions are not supported
because installation goes through APT. Browser-side WebRTC playback has not
been benchmarked; Selkies streaming works on the browsers available in the
supported environments, with client-negotiated resolution by default.

## Installation

From a checkout:

```bash
git clone https://github.com/Mahdiware/desk.git
cd desk
./install.sh
```

From GitHub:

```bash
curl -fsSL https://raw.githubusercontent.com/Mahdiware/desk/main/install.sh | bash
```

The installer copies the project to `~/.local/share/desk`, creates
`~/.local/bin/desk` and preserves `~/.config/desk`. Add `~/.local/bin` to
`PATH` if it is not already there. Use `./install.sh --update` or
`desk update` to replace an installation. Override the source with
`DESK_REPOSITORY`, `DESK_REF` or `DESK_ARCHIVE_URL` when installing from a
fork. Full details are in [docs/INSTALLATION.md](docs/INSTALLATION.md).

Users upgrading from the previous project name are covered in
[docs/MIGRATION.md](docs/MIGRATION.md): existing configuration, package
manifests and state are imported automatically on first run.

## Quick start

```bash
# XFCE with Selkies, then start the session
desk install --desktop xfce --remote selkies --port 6077

# Raw VNC only: --port is the RFB port, no web listener is started
desk install --desktop xfce --remote vnc --port 6077

# VNC plus noVNC: separate RFB and web ports
desk install --desktop xfce --remote novnc \
    --vnc-port 5901 --web-port 6077 --resolution 1920x1080

desk start
desk status
```

Open **Web Preview → Preview on port 6077** in Cloud Shell, or forward port
6077 in Codespaces. After the environment restarts, `desk start` restores the
saved ports and resolution. To change the virtual screen size later, run
`desk resolution 1920x1080`; a live VNC session is restarted to apply it.

## Usage

```
desk install                       install from the current configuration
desk update | uninstall            manage this installation
desk start | stop | restart        control the session
desk status | logs | doctor        inspect the session and environment
desk resolution [WxH]              show or set the virtual screen size
desk version | help
desk desktop list | install | select | test
desk remote list | install | select | configure | validate | test | url
desk apps list | status | install | reinstall | repair | launch | logs
desk package add | install | update | list | show | remove
desk config show | set | edit | reset | validate
desk backup [-o FILE] | restore FILE
desk security audit | session info | perf [SECONDS]
desk password rotate [selkies|vnc|novnc]
```

`--port` selects the primary port of the chosen backend: the RFB port for
`vnc`, the web port for `selkies` and `novnc`. `--vnc-port` and `--web-port`
are explicit and take precedence. `--no-chrome`, `--no-opencode`,
`--with-app`, `--preset`, `--resolution` and `--no-start` are also accepted;
run `desk help` for the complete option list. Global options include
`--config FILE`, `--verbose`, `--quiet`, `--yes` and `--no-color`.

Exit codes: `0` success, `1` error, `2` usage, `3` configuration, `4` platform,
`5` privilege, `6` download, `7` package, `8` service, `130` interrupt.

## Configuration

The user configuration lives at `~/.config/desk/desk.conf`. It is parsed as
data, never executed as shell code, and is written with mode `0600`. Defaults
are in `config/defaults.conf` and resource presets in `config/presets.conf`.
Values are resolved in this order: CLI flag, user configuration, preset,
built-in default.

```bash
desk config show
desk config set PORT=6080
desk config set PRESET=low-bandwidth
desk config edit
desk config reset
desk --config /path/to/desk.conf config show
```

`RESOLUTION` sets the Xvfb screen used by VNC and noVNC. Selkies keeps
client-negotiated resolution unless `SELKIES_FIXED_RESOLUTION=true`, which
passes the configured width and height to the session. Every key, its default
and its validation rules are documented in
[docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## Remote access

Selkies requires a generated password by default; it is created once in the
state directory with mode `0600` and passed to the session through a file, not
on the command line. VNC uses an eight-character password, the RFB limit, and
binds to `127.0.0.1` unless `VNC_BIND` is changed. Unauthenticated VNC on all
interfaces is refused. Selecting `--remote vnc` sets `VNC_WEB=false`, and
`--remote novnc` sets it to `true`, so switching modes cannot leave an old
listener behind.

Port conflicts are reported with the owning PIDs. Desk does not terminate a
process it did not start. VNC clipboard synchronization is on by default
(`VNC_CLIPBOARD=true`) and exchanges the `CLIPBOARD` selection in both
directions; viewer-side clipboard options still have to be enabled. Details,
including vertical scrolling in VNC modes, are in
[docs/REMOTE-ACCESS.md](docs/REMOTE-ACCESS.md).

## Applications and packages

Chrome and OpenCode Desktop are installed and configured only when selected,
and `--no-chrome` / `--no-opencode` / `--no-start` control that behaviour.
Applications can be repaired or reinstalled without touching the desktop
session. Additional packages are defined with `desk package add`, from a
GitHub Release or a direct DEB URL, and are verified before APT installs them.
See [docs/CUSTOM-PACKAGES.md](docs/CUSTOM-PACKAGES.md).

## Troubleshooting

```bash
desk doctor        # platform, binaries, sessions, ports and log locations
desk logs          # setup log and both session logs
```

If a port is busy, choose another with `--port`, `--vnc-port` or `--web-port`,
or stop the owning process yourself. For Selkies, the password is printed once
when the session starts and stored under `~/.local/state/desk`. Configuration
can be inspected with `desk config show` and restored with `desk config reset`,
which keeps a timestamped backup. More cases are covered in
[docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## Uninstallation

```bash
desk uninstall              # removes the source tree and link, keeps user data
desk uninstall --purge-config
```

The first form preserves configuration, package manifests, state and generated
browser wrappers. `--purge-config` removes the Desk configuration and state
directories and their pre-rename equivalents. It never removes unrelated APT
packages. See [docs/INSTALLATION.md](docs/INSTALLATION.md).

## Project layout

```
bin/desk                  entry point: resolve root, load libraries, dispatch CLI
lib/                      configuration, platform, process, network and commands
lib/compat-env.sh         legacy CSD_* environment aliases
lib/migration.sh          one-time import of pre-rename config and state
modules/desktops/         xfce.sh, openbox.sh
modules/remote/           selkies.sh, vnc.sh, novnc.sh
modules/applications/     chrome.sh, opencode.sh
modules/themes/           greybird-dark.sh
modules/packages/         custom-debs.sh
config/                   defaults, presets and component catalog
templates/                generated wrappers and client settings
tests/                    isolated, non-destructive test suite
docs/                     task-focused documentation
```

Providers are discovered from `modules/**/*.sh`; adding one does not require
changes to the CLI. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Development and tests

`make check` runs ShellCheck when installed, validates Bash syntax and runs
the isolated test suite. CI workflows under `.github/workflows/` mirror those
checks; their status is whatever the published repository reports. See
[docs/TESTING.md](docs/TESTING.md) and [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT © 2026 Mohamed Abdifatah Jama (Mahdiware). See [LICENSE](LICENSE).
