# Development guide

## Layout and dependency order

`bin/desk` resolves the project root through symlinks, then
sources libraries in this order:

```
core (loads compat-env) → logging → common → validation → config → platform →
downloads → packages → network → process → services → desktops → themes →
applications → vnc-common → remote → diagnostics → commands → migration →
management → cli
```

`modules/packages/custom-debs.sh` is loaded by the entrypoint because it
implements CLI subcommands rather than a provider interface. `compat-env.sh`
is sourced by `core.sh` before any defaults are set so legacy `CSD_*`
environment variables can be mapped to their `DESK_*` names.

Load order matters: later libraries may call earlier ones, never the reverse.
`diagnostics` and `commands` may call all registries. Keep new dependencies
pointing "downwards" in this list to avoid circular imports.

Each library has a `DESK_*_LOADED` guard so sourcing twice is harmless.

## Global state conventions

- `DESK_*` constants and paths: `lib/core.sh`.
- `P_*`: detected platform facts (`lib/platform.sh`).
- `DESK_CFG` associative array and `DESK_KNOWN_KEYS`: configuration.
- `EX_*`: exit codes (`lib/core.sh`).
- Provider lists: `DESK_DESKTOP_IDS`, `DESK_REMOTE_IDS`, `DESK_APP_IDS`,
  `DESK_THEME_IDS`.

Avoid scattering new globals through modules. If a value is needed by more
than one module, put it in config or platform detection.

## Provider contracts

### Desktop

`modules/desktops/<id>.sh` must define `_description`, `_packages OUT`,
`_session`, `_configure`; `_check` is optional. See
[DESKTOPS.md](DESKTOPS.md).

### Remote backend

`modules/remote/<id>.sh` must define `_description`, `_check`, `_install`,
`_configure`, `_validate_config`, `_start`, `_stop`, `_status`, `_url`.
An optional `_test` function provides backend-specific checks for
`remote test`. See [REMOTE-ACCESS.md](REMOTE-ACCESS.md).

### Application

`modules/applications/<id>.sh` must define `_description`, `_check`,
`_install`, `_configure`.

### Theme

`modules/themes/<id>.sh` must define `_description` and `_apply`. Provider IDs
may contain hyphens; function names use underscores.

## Utilities you should reuse

| Need | Use |
|---|---|
| log / warn / error / debug | `lib/logging.sh` |
| progress during install | `run_step LABEL CMD...` |
| numeric / URL / hash validation | `lib/validation.sh` |
| config read/write | `cfg_get`, `cfg_set`, `cfg_save` |
| OS / arch / container detection | `lib/platform.sh` |
| HTTPS + GitHub API | `http_get`, `github_api_get`, `github_select_asset` |
| checksum | `verify_download` |
| privilege + APT | `desk_sudo`, `pkg_install`, `pkg_install_deb` |
| ports | `port_in_use`, `port_available_for_session`, `wait_port_ready` |
| process groups | `service_launch`, `service_stop`, `service_status` |

Do not reimplement these in a provider.

## Coding standards

- `set -Eeuo pipefail` in every executable script.
- Quote all expansions; use arrays for command arguments.
- Small functions with one responsibility.
- `local` for all function variables; split `local` declarations when a later
  variable is referenced in the same statement (Bash does not apply the
  assignment until the statement finishes).
- ShellCheck-clean; explain intentional suppressions with a comment.
- No empty modules, no duplicate helpers, no fake success messages.
- Comments explain non-obvious decisions, not every line.

## Adding a config key

1. Add it to `config/defaults.conf`.
2. Add a validator branch in `lib/validation.sh` — the catalog is derived from
   the defaults file, so no second key list is needed.
3. Use `cfg_get` to read it. Never source the config file.
4. Document it in `docs/CONFIGURATION.md`.
5. Add a test in `tests/test-config.sh`.

## Adding a CLI command

Add a `case` branch in `cli_dispatch()` (`lib/cli.sh`), implement the function
in the appropriate library, and update `usage()`. Return an `EX_*` code.

## Release checklist

- `make check test` passes locally.
- The authoritative repository is `Mahdiware/desk`
  (`https://github.com/Mahdiware/desk`). Do not introduce
  placeholders; override `DESK_REPOSITORY` only for forks during local tests.
- Update `CHANGELOG.md` and version constants.
- Do not claim CI passed until workflows have actually run on the published
  repository.
