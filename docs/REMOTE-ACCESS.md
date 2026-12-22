# Remote access backends

`lib/remote.sh` discovers backends in `modules/remote/`. Each backend owns its
installation, configuration validation and process lifecycle. Selkies and VNC
do **not** share startup assumptions.

## Commands

```bash
desk remote list
desk remote install selkies
desk remote select vnc
desk remote configure
desk remote validate
desk remote test selkies   # non-destructive checks
desk start | stop | restart | status
desk session info
desk perf 5
desk password rotate [selkies|vnc|novnc]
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
  generated once into `~/.local/state/desk/selkies-password`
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

Logs: `~/.local/state/desk/selkies.log`.

### Cloud Shell Web Preview

Open **Web Preview → Preview on port `<PORT>`**. The CLI also prints a direct
URL when `WEB_HOST` is present.

### Codespaces

Forward the configured port. `GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN` is used
to build the printed URL when available.

## VNC and VNC + noVNC

These are two explicit modes backed by one session implementation in
`lib/vnc-common.sh`:

| Mode | Command | What starts |
|---|---|---|
| VNC only | `--remote vnc --port 6077` | Xvfb + desktop + `x11vnc` on **6077**; no web listener |
| VNC + noVNC | `--remote novnc --vnc-port 5901 --web-port 6077` | the same VNC server on **5901** plus websockify/noVNC on **6077** |

`--port` is the primary port of the selected backend: the raw VNC port for
`vnc`, the web port for `novnc` and `selkies`. `--vnc-port` and `--web-port`
are explicit and win over `--port`. Selecting a mode also fixes `VNC_WEB`
(`false` for `vnc`, `true` for `novnc`), so a stale setting cannot start an
unexpected listener. In noVNC mode the two ports must differ.

`VNC_BIND` controls the raw RFB listener only. websockify listens on the web
port on all interfaces so that Cloud Shell Web Preview and Codespaces port
forwarding can reach it; the noVNC page itself has no separate login, so the
VNC password is the only access control. Keep the web port unexposed at the
network edge unless that is intended.

`modules/remote/vnc.sh` installs `xvfb`, `x11vnc`, `xauth`.
`modules/remote/novnc.sh` installs those plus `websockify` and `novnc`.

Startup generates a small session script in state dir that:

1. starts `Xvfb <VNC_DISPLAY> -screen 0 <RESOLUTION>x<COLOR_DEPTH> -nolisten tcp`;
2. launches the selected desktop session binary on that display;
3. starts `x11vnc` on `VNC_PORT`, bound to `VNC_BIND`, with `-rfbauth`;
4. in noVNC mode only, runs
   `websockify --web=/usr/share/novnc <PORT> 127.0.0.1:<VNC_PORT>`.

The script starts a private session bus with `dbus-launch` so the desktop does
not attach to another running session manager.

Both listeners are verified with `ss` and their owning process group before
startup reports success. `status` re-checks them on every call and refuses to
report "Running" for a port that is not actually held by the session.

### Clipboard synchronization

Text clipboard exchange works in both directions over the RFB protocol
(`ClientCutText` / `ServerCutText`): copy on the laptop and paste in XFCE, or
copy in XFCE and paste on the laptop. `VNC_CLIPBOARD` (default `true`) controls
this; `false` restores the legacy x11vnc selection behavior.

**Why it used to be unreliable.** With x11vnc 0.9.x all four causes were
server-side:

1. x11vnc delays creating `selwin`, the X11 window it uses to own selections,
   for 8-45 seconds after a viewer connects (`guess_dm_gone`). Until it exists,
   `ClientCutText` from the viewer is stored in memory but x11vnc never takes
   X11 ownership, so the desktop keeps pasting its previous clipboard.
2. It suppresses the first `ServerCutText` for 15 seconds after each connect
   (`sel_waittime`), then sends `CUT_BUFFER0` (often empty) rather than the
   current `CLIPBOARD`.
3. By default it watches *and sets* both `PRIMARY` and `CLIPBOARD`. A text
   selection in XFCE, or a stale `PRIMARY` owner, can therefore overwrite the
   clipboard the viewer knows about.
4. On reconnect it only forwards a selection when it *changes*, so a viewer
   that reconnects keeps whatever it had before.

**What Desk does now.** The x11vnc session is started with
`X11VNC_AVOID_WINDOWS=never` (no display manager can kill it, so `selwin` is
created immediately) and `-noprimary -nosetprimary` (`CLIPBOARD` only). A small
helper, `lib/vnc-clipboard.py`, watches the x11vnc log with inotify and, each
time a viewer finishes its handshake (`client_set_net`), reads the current
`CLIPBOARD` selection and writes it to the root window's `CUT_BUFFER0`.
x11vnc forwards that change as `ServerCutText` immediately, so the viewer gets
the latest value on connect and reconnect. The helper makes no network
listener, never takes `CLIPBOARD` ownership, and does not touch `PRIMARY`. It
runs inside the VNC session process group (pid in
`~/.local/state/desk/vnc-clipboard.pid`, log in `vnc-clipboard.log`) and is
stopped with the session.

Before writing `CUT_BUFFER0`, the helper re-checks the `CLIPBOARD` owner: if a
new copy landed while it was reading (for example the viewer's own
`ClientCutText`), the value it read may already be stale, so it retries with the
fresh value instead of clobbering the newer clipboard.

**Limits.** These come from x11vnc and X11, not from Desk:

- x11vnc truncates cut text at `PROP_MAX` (256 KiB), so larger selections are
  only partially transferred;
- X11 string selections are NUL-terminated in x11vnc's exchange, so binary data
  containing NUL bytes is truncated at the first NUL;
- an empty remote `CLIPBOARD` is not pushed to the viewer (the viewer keeps its
  own clipboard), and after a failed or empty read x11vnc's own 15-second
  initial send may still forward the previous `CUT_BUFFER0` value.

**Viewer-side requirements.** Clipboard transfer must be enabled in the
viewer. TigerVNC Viewer exposes separate "send clipboard to server" and
"accept clipboard from server" options in its input/clipboard settings; both
must be on. RealVNC Viewer has equivalent clipboard options in its preferences
(Expert settings). For noVNC, the browser grants clipboard access only in a
secure context (HTTPS or localhost) and the noVNC clipboard panel must be used
once to grant permission; some browsers require a user gesture or window
focus, so browser clipboard support is inherently less reliable than a native
viewer. Desk cannot bypass browser permissions.

**What has been verified.** Bidirectional exchange, multiple consecutive
updates, empty clipboard, `PRIMARY` isolation, reconnect and desktop restart
are covered by `tests/test-vnc-clipboard.sh` against real Xvfb + x11vnc using a
simulated RFB client (`tests/rfb_clipboard_client.py`) that speaks the same
legacy cut-text messages as a viewer. This has *not* been exercised with
TigerVNC Viewer in this repository; the viewer settings above come from its
documentation.

`desk doctor` reports the x11vnc version and capabilities, the available X11
clipboard mechanisms, whether the display is accessible, conflicting clipboard
owners, whether `selwin` exists and whether the announcer is running, with an
action for each failure. `desk status` reports clipboard readiness for a live
session.

### Vertical scrolling

**Root cause.** x11vnc does not duplicate wheel events. A minimal RFB client
that sends three button-4 PointerEvents to x11vnc produces exactly three
ButtonPress events on the X display, and x11vnc's source injects one XTEST
button event per client button event. The excessive speed comes from viewers
such as RealVNC Viewer turning one physical wheel gesture into a *burst* of
several Button4/Button5 events; each event scrolls several lines in browsers,
terminals and file managers. No X11 or XFCE setting multiplies the scroll on
this stack, and pointer acceleration is unrelated.

**Preferred fix (source, client-side).** Configure the viewer so it emits one
event per gesture. `templates/client/vncviewer.conf.in` contains the exact
parameters and where to install them:

- macOS: `ScrollWheelAccel=FALSE` (ignore the OS scroll-speed setting);
- Windows: raise `ScrollWheelThreshold` above its default `120`;
- optional, only if the burst remains: a small `PointerEventInterval`.

Apply these on the machine running RealVNC Viewer (Linux/macOS:
`~/.vnc/config.d/vncviewer`; Windows: `HKCU\Software\RealVNC\vncviewer` or
Preferences > Expert), then restart the viewer. These settings are documented
from RealVNC's parameter reference; they could not be exercised here because
RealVNC Viewer is not installed in this environment.

**Server-side helper (experimental, off by default).** `SCROLL_INTERVAL_MS`
(default `0`) starts `lib/wheel-normalizer.py` in the VNC session script. It is
**not recommended**: every grab-based implementation tested on the real
viewer → x11vnc → X11 path swallowed wheel events. A controlled RFB diagnostic
showed three wheel clicks reaching an X11 application as 3 events with the
helper disabled, but only 2 with it enabled at 12 ms and 60 ms, for both
Button4 and Button5. That is a scrolling regression, so the default is `0`
(raw forwarding). If you still opt in, verify it with your own viewer first;
the helper releases its grabs on exit and X releases them on client
disconnect. No pointer acceleration setting is ever changed.

The password is generated once as exactly 8 alphanumeric characters (the RFB
protocol truncates passwords to 8 bytes), stored obfuscated via
`x11vnc -storepasswd` and in a separate plaintext file with mode `0600` for
the user to read. Only the generated value is printed once at `start`, never
to a log. `password rotate vnc` regenerates both files.

`VNC_BIND` defaults to `127.0.0.1` — loopback is sufficient for both Cloud
Shell and Codespaces port forwarding. Binding to `0.0.0.0` is allowed with a
warning, but unauthenticated VNC on `0.0.0.0` is refused.

`desk resolution 1920x1080` validates the geometry, persists it
and restarts a live VNC session so Xvfb is recreated with the new screen size.
`status`, `resolution` and `doctor` report the geometry actually observed on
the running display (via xrandr or the Xvfb command line).

Logs: `~/.local/state/desk/vnc.log` (both modes share the one
VNC session).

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

All backends call `port_available_for_session()`. In noVNC mode both the VNC
and web ports are checked. If a port is owned by an unrelated process, startup
fails with the PIDs and `ss` output. The tool never kills that process. Choose
another port (`--vnc-port`, `--web-port`, or `--port`) or stop the owner
yourself. Restart (`stop` then `start`) reuses the saved ports; no flag is
needed after an environment restart.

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
