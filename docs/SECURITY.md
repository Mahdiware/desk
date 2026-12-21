# Security implementation notes

This document explains the security decisions in the code. For how to report
a vulnerability, see [SECURITY.md](../SECURITY.md) at the repository root.

## Privilege model

- All application logic runs as the invoking user.
- Elevation is requested only for APT operations through `desk_sudo()`, which
  uses one of: direct execution (already root), `sudo -n`, or interactive
  `sudo`. Noninteractive runs never prompt and fail with exit code `5`.
- Generated launch wrappers, themes and session files are written under the
  user's XDG directories, never to system paths.

## Configuration and manifests as data

`config/*.conf`, the user config file and package manifests are parsed with
`IFS='=' read` loops. They are never sourced. Keys and values are validated
before use, so a value containing `$(...)`, backticks or shell redirections is
just a rejected string. Config files are created with mode `0600`; state
directories with mode `0700`.

## Downloads

- HTTPS is enforced by default with curl `--proto =https --proto-redir =https`.
- GitHub releases are resolved through the API; draft/prereleases are refused
  for `latest`.
- Asset selection never guesses when several assets match — the user must set
  an exact `ASSET`.
- SHA-256 verification uses a manifest value, a GitHub asset `digest`, or a
  release `SHA256SUMS`. When none exists, `auto` policy emits a loud warning
  and records it in the log; `require` policy fails. Unverified downloads are
  never silently accepted.
- DEB files are validated with `dpkg-deb` and their `Architecture` field is
  checked against the supported list before installation.

## Remote access

- Selkies basic auth is on by default with a generated password in a `0600`
  file, passed via `--basic-auth-password-file` (not on the command line).
- Selkies binds to all interfaces only when `SELKIES_PUBLIC=true`; when false
  it keeps the default loopback binding.
- VNC binds to `127.0.0.1` by default and requires a password. Binding to
  `0.0.0.0` warns; unauthenticated VNC on `0.0.0.0` is refused.
- In VNC + noVNC mode, websockify binds the web port on all interfaces so cloud
  preview proxies can reach it. The noVNC page has no additional login; the VNC
  password is the only authentication. Do not expose that port beyond the
  preview proxy.
- `ORIGIN`/`SELKIES_ALLOWED_ORIGINS` restrict cross-site WebSocket use.
- Explicit opt-outs (`SELKIES_AUTH=none`, `VNC_AUTH=none`) are permitted but
  produce prominent warnings. A cloud preview proxy is not a substitute for
  authentication.
- Passwords are printed once to the terminal at `start` and never written to
  log files. VNC passwords are 8 characters because the RFB protocol cannot
  use more; Selkies passwords are 24 hex characters.
- `password rotate TARGET` regenerates a password file and warns that a
  running session must be restarted (with `--restart` this is done for you).
- `desk security audit` reports file modes, auth/exposure
  settings, origin policy, download policy, wrapper flags and uninstaller
  guards; it exits non-zero only on a confirmed failure.
- `desktop select` and `remote select` stop an active session before changing
  the selection, preventing an old listener from surviving a switch.

## Process handling

- The port guard inspects listeners with `ss` and reports owning PIDs. It
  never kills a process it did not start.
- Sessions are launched in dedicated process groups; the recorded PGID is
  trusted only while group members still match the expected process pattern.
  This guards against PID/PGID reuse after a crash.
- Shutdown sends TERM first. KILL is used only after a grace period and a
  second identity check.

## Browser wrappers

Generated Chrome and OpenCode wrappers restore the active desktop session's
`DISPLAY`, `XAUTHORITY` and `DBUS_SESSION_BUS_ADDRESS` when an app is launched
from the CLI, so the same wrapper works from the desktop menu, the command line
and `desk apps launch`.

`APP_SANDBOX=auto` (the default) probes unprivileged user namespaces with a
non-destructive `unshare --user --map-root-user` test:

- when the sandbox is available, **no** `--no-sandbox` flag is added (verified
  locally for both Chrome and OpenCode);
- when it is blocked, `--no-sandbox` is added only to that generated wrapper,
  with a warning and an explanatory comment in the file;
- `APP_SANDBOX=never` always keeps the sandbox (may fail in restricted
  containers), `APP_SANDBOX=always` forces the workaround.

Security implications of `--no-sandbox`: it disables the Chromium/Electron
process sandbox, so a renderer compromise is no longer confined by that
boundary. It must never be applied system-wide. Here it is scoped to the two
generated launchers, is logged, and can be removed by setting
`APP_SANDBOX=never` and regenerating launchers with `apps repair ID`. Chrome's
low-risk `--disable-dev-shm-usage` flag is kept because containers often have a
very small `/dev/shm`. Desktop-entry overrides live in
`~/.local/share/applications` only; no system-wide sandbox setting is changed.

DEBs are downloaded into a unique mode-0700 `/tmp/desk-debs.*`
directory, validated, installed through APT, and removed on success, failure
or interruption. No downloaded DEB is kept in the project or home directory.

## Hooks

`POST_INSTALL` hooks are local files under the config package directory, are
disabled by default (`ALLOW_POST_INSTALL_HOOKS=false`), and run as the current
user with `bash`. Remote scripts are never fetched or executed, and no hook
runs with root privileges.

## Logging

Logs contain commands, download URLs and validation results. They do not
contain generated passwords or tokens. Be careful when sharing logs from
environments whose URLs embed project or session identifiers; redact as needed.
