# Installation, updates and removal

This document covers installing the **tool itself**. Installing a desktop and
remote backend is a separate step performed by `cloudshell-desktop install`
(see [CONFIGURATION.md](CONFIGURATION.md) and the README quick start).

## Requirements

- Bash 4.4+, Python 3, `curl`, `tar`, `sha256sum`, `coreutils`.
- For the desktop install step: a Debian/Ubuntu-compatible system, `dpkg`/APT,
  and either root or usable `sudo`. Cloud Shell and Codespaces normally provide
  passwordless sudo.
- `amd64` or `arm64`.

## Method A — local checkout

```bash
git clone https://github.com/Mahdiware/cloudshell-desktop.git
cd cloudshell-desktop
./install.sh
```

The installer resolves its own directory through symlinks, so it also works
when invoked from another working directory or via a symlink. It verifies that
the source tree is complete before copying.

Options:

```
--prefix DIR      install directory (default: $XDG_DATA_HOME or ~/.local/share/cloudshell-desktop)
--bin-dir DIR     executable link directory (default: ~/.local/bin)
--no-link         do not create the executable link
--update          replace an existing installation
-y, --yes         noninteractive replacement
```

## Method B — piped GitHub install

```bash
curl -fsSL https://raw.githubusercontent.com/Mahdiware/cloudshell-desktop/main/install.sh | bash
```

The installer defaults to `Mahdiware/cloudshell-desktop`, so no configuration
is required. Override `CSD_REPOSITORY` only when installing from a fork, or set
`CSD_ARCHIVE_URL` to a full tarball URL. `CSD_REF` selects a branch or tag
(default `main`). If you know the tarball hash, set `CSD_ARCHIVE_SHA256` to
verify the download before extraction.

For piped installs the installer: detects that there is no local source file,
creates a private temporary directory, downloads and verifies the archive,
then copies it into place.

## What is installed where

| Path | Purpose |
|---|---|
| `~/.local/share/cloudshell-desktop/` | project source |
| `~/.local/bin/cloudshell-desktop` | symlink to `bin/cloudshell-desktop` |
| `~/.config/cloudshell-desktop/` | user config and package manifests (preserved) |
| `~/.local/state/cloudshell-desktop/` | logs, PID files, generated passwords (preserved) |

Nothing is installed into `/usr/local` unless you explicitly choose that
prefix. Add `~/.local/bin` to `PATH` if it is not already there:

```bash
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
```

## Updates

```bash
cd <checkout> && ./install.sh --update
# or, once installed:
cloudshell-desktop update
```

The existing config directory is copied to a temporary backup before the
source tree is replaced and restored afterwards. Package manifests under
`~/.config/cloudshell-desktop/packages/` survive updates. System packages
installed by `cloudshell-desktop install` are not touched by an update.

If the install directory already exists and neither `--update` nor `--yes` is
given, the installer prompts on a terminal and refuses in noninteractive use.

## Removal

```bash
cloudshell-desktop uninstall          # preserves config and state
cloudshell-desktop uninstall --purge-config
```

The uninstaller removes the source directory and the executable link **only
when that link points inside the install directory**. By default it preserves
configuration, state, logs and generated browser wrappers. `--purge-config`
explicitly removes `~/.config/cloudshell-desktop` and
`~/.local/state/cloudshell-desktop`; it never removes unrelated APT packages.

## Verifying an installation

```bash
cloudshell-desktop version
cloudshell-desktop doctor
cloudshell-desktop help
```
