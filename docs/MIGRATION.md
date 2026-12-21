# Migrating to Desk

Desk is the continuation of the project formerly named `cloudshell-desktop`.
The rename changes the command, the entry point, the upstream repository and
the user data paths. This document describes what is automatic and what you
may want to do yourself.

## Name changes

| Before | Now |
|---|---|
| `cloudshell-desktop` command | `desk` |
| `bin/cloudshell-desktop` | `bin/desk` |
| `cloudshell-desktop.sh` root launcher | removed; use `bin/desk` |
| `Cloud Shell Desktop` in documentation | `Desk` |
| `Mahdiware/cloudshell-desktop` | `Mahdiware/desk` |
| `CSD_*` constants and functions | `DESK_*` / `desk_*` |

## Path changes

| Purpose | Old path | New path |
|---|---|---|
| Source tree | `~/.local/share/cloudshell-desktop/` | `~/.local/share/desk/` |
| PATH link | `~/.local/bin/cloudshell-desktop` | `~/.local/bin/desk` |
| Configuration | `~/.config/cloudshell-desktop/cloudshell-desktop.conf` | `~/.config/desk/desk.conf` |
| Package manifests | `~/.config/cloudshell-desktop/packages/` | `~/.config/desk/packages/` |
| State and logs | `~/.local/state/cloudshell-desktop/` | `~/.local/state/desk/` |
| Temporary DEB staging | `/tmp/cloudshell-desktop-debs.*` | `/tmp/desk-debs.*` |

## What happens automatically

- On the first `desk` invocation, configuration files, package manifests and
  state files from the old directories are copied into the new XDG locations.
  Files that already exist in the new location win, so a re-run is harmless.
  The old directories are left in place as a backup.
- `install.sh` creates the `desk` PATH link. If a `cloudshell-desktop` link
  from the previous installation exists and points into the old source tree,
  it is retargeted to `bin/desk` so existing scripts keep working. `desk` is
  the canonical command.
- `desk uninstall --purge-config` removes both the new and the old user data
  directories. Without `--purge-config`, both are preserved.
- Path-related environment variables keep their old aliases. A `DESK_*`
  variable always wins over its `CSD_*` counterpart.
- A PATH block in `~/.bashrc` written by the previous release is replaced with
  the new marker on the next application configuration, so no duplicate block
  is left behind.

## What you should change manually

- Update scripts and shell profiles that call `cloudshell-desktop` to call
  `desk`. Replace exported `CSD_CONFIG_FILE`, `CSD_LOG_FILE`, `CSD_PREFIX` and
  `CSD_BIN_DIR` variables with their `DESK_*` names.
- Repository overrides are **not** inherited from the old names. If you used
  `CSD_REPOSITORY`, `CSD_REPOSITORY_SLUG` or `CSD_REPOSITORY_URL`, set the
  corresponding `DESK_*` variable. Otherwise the built-in `Mahdiware/desk`
  repository is used.
- If a session was running at upgrade time, stop it with the old command
  before installing Desk. State files are copied, not moved, so a live process
  still writing to the old directory is not disturbed.
- Remove the old aliases from your shell once you no longer need them.

## Breaking changes

- The old root launcher is gone. Automation that invokes
  `cloudshell-desktop.sh` must be updated.
- The default configuration and state directories change. Both sets are kept
  after migration, so an old file edited later will not be picked up again;
  edit the copy under `~/.config/desk` instead.
- Any third-party wrapper that hard-codes `~/.local/share/cloudshell-desktop`
  or the old binary name must be updated.
