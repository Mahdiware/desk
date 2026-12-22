# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow
semantic versioning.

## [Unreleased]

### Changed

- Renamed the project to Desk. The CLI is `desk`, the single entry point is
  `bin/desk` (no file extension), and the documented name is Desk throughout.
- Project paths now use `desk`: `~/.config/desk/desk.conf`,
  `~/.local/state/desk`, `~/.local/share/desk` and `~/.local/bin/desk`.
- The built-in upstream repository is `Mahdiware/desk`. Forks can override it
  with `DESK_REPOSITORY` or `DESK_ARCHIVE_URL`.
- Internal constants and functions now use the `DESK_` / `desk_` prefix.

### Added

- One-time import of configuration, package manifests and state from an
  earlier installation. Existing files in the new locations are never
  overwritten, and the previous directories are left as a backup.
- `lib/compat-env.sh` maps the previous `CSD_*` environment variables to their
  `DESK_*` names. Path overrides keep working; repository identity must be set
  with the new names.
- Installer updates an existing PATH link from the previous command to
  `bin/desk`; the uninstaller removes both links and can purge both sets of
  user directories with `--purge-config`.
- `desk resolution WxH`, distinct `vnc` and `novnc` backends, and
  `docs/MIGRATION.md`.
- Reliable bidirectional VNC clipboard exchange (`VNC_CLIPBOARD`, default
  `true`): x11vnc runs `CLIPBOARD`-only with `X11VNC_AVOID_WINDOWS=never`, and
  `lib/vnc-clipboard.py` announces the current `CLIPBOARD` via `CUT_BUFFER0`
  when a viewer connects, so reconnects receive the latest value instead of a
  stale one.
- `desk doctor` and `desk status` report clipboard capabilities, X11 display
  access, conflicting clipboard owners, x11vnc selection-window readiness and
  the announcer process.

### Fixed

- VNC clipboard no longer stays stale: x11vnc's delayed selection window, its
  15-second initial suppression and the `PRIMARY`/`CLIPBOARD` conflation are
  avoided, and `PRIMARY` changes no longer overwrite the VNC clipboard.
- The clipboard announcer no longer writes a value to `CUT_BUFFER0` if
  `CLIPBOARD` changed owner while it was reading (a copy racing with the
  connect announcement). It retries with the fresh value, and it now
  distinguishes an empty selection from an owner that never answered.
  `tests/clipboard-toctou.py` is the regression test.

### Removed

- The root-level `cloudshell-desktop.sh` shim. `bin/desk` is now the only entry
  point. No `ubuntu-desktop-docker.sh` launcher existed in this repository.
- Generated phase and validation reports whose claims could not be reproduced
  from the repository alone.

## [1.0.0] - 2026-12-16

### Added

- Modular architecture: `bin/`, `lib/`, `modules/`, `config/`, `templates/`,
  `tests/` and `docs/`.
- XFCE and Openbox desktop providers behind one registry interface.
- Selkies and VNC remote backends with independent lifecycle logic.
- Chrome and OpenCode Desktop providers with launch wrappers and desktop-entry
  rewriting, plus an optional Greybird dark theme.
- Custom DEB package manager: GitHub Releases (latest or pinned), direct URLs,
  manifests, architecture checks, SHA-256 verification and APT installation.
- Platform detection, `doctor`, and user-space process-group session handling
  with stale-PID and PID-reuse guards. Port conflicts are reported without
  killing unrelated processes.
- Strict `KEY=VALUE` configuration parsing, presets and validated CLI
  overrides, with `install.sh`, `uninstall.sh`, a Makefile and CI workflow
  templates.

### Changed

- Replaced the original single-file `cloudshell-desktop.sh` with a modular
  entry point and a thin compatibility shim.
- Enabled Selkies basic authentication by default with a generated private
  password file.

### Fixed

- `config reset` rebuilds from defaults rather than re-reading the user file.
- VNC authentication uses `-rfbauth` and an eight-character password, matching
  the RFB limit; session startup uses a private D-Bus session.
- FPS and bitrate ranges passed to Selkies match the documented values.
- Global `--version` and `--help` no longer intercept `package add --version`.
- Desktop and remote selection stop an active session before switching.
- Generated launch wrappers restore the active session's display and D-Bus
  environment; desktop actions no longer bypass them.
- DEBs are staged in a dedicated mode-0700 temporary directory that is cleaned
  up on success, failure and interruption.

### Notes

- CI workflows are templates; the repository does not claim a CI result.
