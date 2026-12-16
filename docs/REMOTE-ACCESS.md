# Remote access backends

`lib/remote.sh` discovers backends in `modules/remote/`. Each backend owns its
installation, configuration validation and process lifecycle. Selkies and VNC
do **not** share startup assumptions.

## Commands

```bash
cloudshell-desktop remote list
cloudshell-desktop remote install selkies
cloudshell-desktop remote select vnc
cloudshell-desktop remote configure
cloudshell-desktop remote validate
cloudshell-desktop remote test selkies   # non-destructive checks
cloudshell-desktop start | stop | restart | status
cloudshell-desktop session info
cloudshell-desktop perf 5
cloudshell-desktop password rotate [selkies|vnc]
```

`status` and `stop` act on the backend selected in config. `remote select` and
`desktop select` stop any active session before changing the selection, so a
switch cannot leave a stale listener behind.

## Selkies

`modules/remote/selkies.sh` resolves the latest stable release of
`selkies-project/selkies` through the GitHub API, selects the `.deb` asset for
the detected architecture, verifies its SHA-256 (API digest or the release's
`SHA256SUMS`), validates the archive, and installs it with APT.

Session startup:

- runs `selkies session --session=<desktop> --port=<PORT>`;
- `--public` when `SELKIES_PUBLIC=true` (needed for Web Preview);
- basic authentication is **on** by default: a random 24-byte hex password is
  generated once into `~/.local/state/cloudshell-desktop/selkies-password`
  (mode `0600`) and passed via `--basic-auth-password-file`, so it never
  appears in the process list or logs;
- origin restriction uses `ORIGIN` when set, otherwise the Cloud Shell
  `WEB_HOST` origin;
- FPS and bitrate are passed as `SELKIES_FRAMERATE=<fps>,8-60` and
  `SELKIES_VIDEO_BITRATE=<kbps>,100-1000000` (verified against Selkies 2.3.0);
- `ENCODING=software` forces CPU encoding and selects the H.264 software
  encoder. `auto`/`hw` leave hardware probing to Selkies, which falls back to
  software — hardware acceleration is never assumed;
- `SELKIES_FIXED_RESOLUTION=true` passes manual width/height from `RESOLUTION`.
  By default resolution is client-negotiated, which is better for mobile;
- `low-bandwidth` disables threaded software encoding to keep CPU use down.

Lifecycle: the session runs in its own `setsid` process group; the PGID is
recorded in `selkies.pgid`. Shutdown sends TERM to the group and only sends
KILL after re-checking that the group still contains a Selkies process.

Logs: `~/.local/state/cloudshell-desktop/selkies.log`.

### Cloud Shell Web Preview

Open **Web Preview → Preview on port `<PORT>`**. The CLI also prints a direct
URL when `WEB_HOST` is present.

### Codespaces

Forward the configured port. `GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN` is used
to build the printed URL when available.

## VNC

`modules/remote/vnc.sh` installs `xvfb`, `x11vnc`, `xauth` and, when
`VNC_WEB=true`, `websockify` and `novnc`.

Startup generates a small session script in state dir that:

1. starts `Xvfb <VNC_DISPLAY> -screen 0 <RESOLUTION>x<COLOR_DEPTH> -nolisten tcp`;
2. launches the selected desktop session binary on that display;
3. starts `x11vnc` on `VNC_PORT`, bound to `VNC_BIND`, with a password file;
4. starts `x11vnc` with `-rfbauth` on `VNC_PORT`, bound with `-listen` (or
   `-6 -listen6 ::1`), not the unsupported `-bind` option;
5. optionally runs `websockify --web=/usr/share/novnc <PORT> 127.0.0.1:<VNC_PORT>`.

The script starts a private session bus with `dbus-launch` so the desktop does
not attach to another running session manager.

The password is generated once as exactly 8 alphanumeric characters (the RFB
protocol truncates passwords to 8 bytes), stored obfuscated via
`x11vnc -storepasswd` and in a separate plaintext file with mode `0600` for
the user to read. Only the generated value is printed once at `start`, never
to a log. `password rotate vnc` regenerates both files.

`VNC_BIND` defaults to `127.0.0.1` — loopback is sufficient for both Cloud
Shell and Codespaces port forwarding. Binding to `0.0.0.0` is allowed with a
warning, but unauthenticated VNC on `0.0.0.0` is refused.

Logs: `~/.local/state/cloudshell-desktop/vnc.log`.

## Authentication summary

| Setting | Default | Effect |
|---|---|---|
| `SELKIES_AUTH=basic` | yes | Generated password required |
| `SELKIES_AUTH=none` | no | Explicit, warned opt-in |
| `VNC_AUTH=password` | yes | Generated password required |
| `VNC_AUTH=none` | no | Allowed only on loopback bind |

Do not treat a cloud preview proxy as authentication for an otherwise open
desktop. Keep auth enabled unless you have another access-control layer.

## Port conflicts

Both backends call `port_available_for_session()`. If the port is owned by an
unrelated process, startup fails with the PIDs and `ss` output. The tool never
kills that process. Choose another port (`--port`, `VNC_PORT`) or stop the
owner yourself.

## Adding a backend

Implement these functions in `modules/remote/<id>.sh`:

```
remote_ID_description, remote_ID_check, remote_ID_install,
remote_ID_configure, remote_ID_validate_config,
remote_ID_start, remote_ID_stop, remote_ID_status, remote_ID_url
```

Reusable user-space process primitives live in `lib/process.sh` and
`lib/services.sh`; use them rather than duplicating PID logic. Add a catalog
line and documentation as described in [DEVELOPMENT.md](DEVELOPMENT.md).
