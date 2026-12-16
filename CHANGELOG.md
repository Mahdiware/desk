# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow
semantic versioning.

## [Unreleased] - Phase 3 stabilization

### Added

- Authoritative repository URL `https://github.com/Mahdiware/cloudshell-desktop`
  in `lib/core.sh`, `install.sh`, the CLI, README, docs and security policy;
  all `OWNER/REPOSITORY` placeholders removed.
- Application lifecycle commands: `apps status|install|reinstall|repair|launch|logs`
  with explicit healthy / broken / not-installed / in-progress / failed states.
- Dedicated mode-0700 `/tmp/cloudshell-desktop-debs.XXXXXXXX` staging for every
  DEB (Chrome, OpenCode, Selkies, custom packages) with EXIT/INT/TERM cleanup.
- `APP_SANDBOX=auto|always|never` policy: the OS sandbox is used when user
  namespaces work; `--no-sandbox` is only added when genuinely needed.
- Generated wrappers restore the active session's DISPLAY/XAUTHORITY/D-Bus.
- Graceful GitHub API handling for missing releases, rate limits, invalid JSON
  and network failures; release paths use `Mahdiware/cloudshell-desktop`.
- Backward-compatible `cloudshell-desktop.sh` shim; regression tests for DEB
  cleanup, sandbox policy, wrappers, app state, reinstall/repair, privileges
  and GitHub API errors.

### Fixed

- Chrome and OpenCode now launch as the normal desktop user from the menu and
  the CLI; stale/duplicate desktop launchers are pruned on reinstall.
- Chrome desktop actions ("New Incognito Window") no longer bypass the wrapper.
- Test harness referenced a missing `cloudshell-desktop.sh`; root helper could
  leak temp directories; VNC readiness assertion skipped when tools are absent.

### Validation

- `make check` clean: ShellCheck, `bash -n`, 302 assertions across 13 files.
- Real Chrome/OpenCode DEB reinstall plus graphical window and page-load tests;
  all four desktop/backend combinations started and stopped cleanly.

## [Unreleased] - Phase 2 validation

### Added

- Management commands: `backup`, `restore`, `security audit`, `session info`,
  `perf`, `config validate`, `password rotate`, `desktop test`, `remote test`,
  `package update` (release check, optional `--install`).
- `SELKIES_FIXED_RESOLUTION` config key to lock Selkies to `RESOLUTION`;
  client-negotiated resolution remains the mobile-friendly default.
- Capability-aware encoder mapping and enforced FPS/bitrate ranges for
  Selkies; observed-resource reporting via `perf` and `session info`.

### Fixed

- `config reset` now restores defaults (it previously reloaded the user file).
- VNC authentication: `-passwdfile` was given an obfuscated file and always
  failed; `-rfbauth` is now used. Passwords are exactly 8 characters so the
  displayed value matches what the RFB protocol accepts.
- `x11vnc` bind option: `-bind` is unsupported in 0.9.x; use `-listen` /
  `-listen6`. VNC sessions now start a private dbus session instead of
  attaching to an existing session manager.
- Selkies bitrate range was capped at 8000 Kbps despite configuration allowing
  up to 1000000; the full documented range is now passed through.
- Global `--version`/`--help` no longer hijack `package add --version`.
- `detect_gpu()` no longer aborts callers under `set -e` on hosts without a
  GPU.
- `desktop select` / `remote select` stop an active session before switching.
- `csv_to_array()` used a local array named `items` that shadowed a caller's
  array through the nameref, so `install --desktop xfce --remote selkies`
  failed with "no desktop selected"; it also returned non-zero for empty
  lists, aborting installs that select no applications.
- `cloudshell-desktop update` could delete the installation by copying the
  install directory onto itself; the installer now refuses that case.
- Empty `APPLICATIONS` is now valid (`--no-chrome --no-opencode`).
- Openbox provider now installs `python3-xdg` so autostart works.
- Test harness now loads provider modules, matching production startup.

### Validation

- `make check` clean (ShellCheck, bash -n, 212 assertions).
- Real Google Cloud Shell integration: all four desktop/backend combinations,
  Selkies HTTP/WebSocket and VNC RFB handshake, restart, port-conflict safety,
  GitHub release asset discovery, direct DEB install, installer/uninstaller
  isolation. See `docs/VALIDATION-REPORT.md`.

## [1.0.0] - 2026-12-16

### Added

- Initial modular architecture: `bin/`, `lib/`, `modules/`, `config/`,
  `templates/`, `tests/` and `docs/`.
- XFCE and Openbox desktop providers with a shared provider interface.
- Selkies and VNC remote backends with independent lifecycle logic.
- Google Chrome and OpenCode Desktop application providers with launch
  wrappers and desktop-entry rewriting.
- Greybird dark theme provider (GTK2/GTK3 and Xfce xfconf).
- Custom DEB package manager: GitHub Releases (latest/pinned), direct URLs,
  manifests, architecture checks, SHA-256 verification, APT install and an
  install record.
- Platform detection layer (OS, arch, container, Cloud Shell, Codespaces,
  systemd, display, GPU hints, CPU/memory) and `doctor` command.
- User-space process-group session management with stale-PID and PID-reuse
  guards; port conflicts are reported without killing unrelated processes.
- Strict KEY=VALUE configuration parser (never sourced), presets and
  validated CLI overrides.
- `install.sh` (local checkout and configurable GitHub source, updates,
  config preservation) and `uninstall.sh` (config-preserving by default).
- Automated tests (137 assertions), ShellCheck coverage, Makefile and GitHub
  Actions workflow templates.

### Changed

- Replaced the original single-file `cloudshell-desktop.sh` with a thin
  compatibility shim that forwards to `bin/cloudshell-desktop`.
- Selkies basic authentication is now enabled by default with a generated
  private password file instead of serving without a login.

### Notes

- CI workflows are templates; their status has not been claimed by this
  repository before publication.
