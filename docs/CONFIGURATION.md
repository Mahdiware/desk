# Configuration reference

## Format and trust model

`~/.config/desk/desk.conf` is a strict
`KEY=VALUE` file:

- blank lines and lines starting with `#` are ignored;
- keys must be uppercase names (`[A-Z][A-Z0-9_]*`);
- unknown or duplicate keys are rejected;
- values are validated per key before use.

The file is **parsed, never sourced**. A value such as
`PORT=$(rm -rf /)` is treated as a string and rejected by the port validator.
The file is written with mode `0600`.

Defaults live in `config/defaults.conf`. Presets live in
`config/presets.conf`. The effective value is:

```
CLI flag  >  user config file  >  preset  >  built-in default
```

## Keys

| Key | Default | Meaning |
|---|---|---|
| `DESKTOP` | `xfce` | Default provider (`xfce`, `openbox`) |
| `REMOTE` | `selkies` | Default backend (`selkies`, `vnc`, `novnc`) |
| `PORT` | `6077` | Preview / Selkies / noVNC HTTP port; unused in VNC-only mode |
| `FPS` | `30` | Initial stream frame rate, 8–60 |
| `BITRATE` | `4000` | Initial video bitrate in Kbps, 100–1000000 |
| `RESOLUTION` | `1280x720` | Xvfb screen size for VNC/noVNC (width 640–7680, height 360–4320) |
| `COLOR_DEPTH` | `24` | VNC screen depth: 8, 15, 16, 24, 32 |
| `ENCODING` | `auto` | `auto`/`hw` probe hardware (never assumed, Selkies falls back); `software` forces CPU encoding |
| `TIMEZONE` | `Africa/Mogadishu` | TZ passed to the session |
| `ORIGIN` | empty | Extra allowed browser Origin for Selkies |
| `SELKIES_AUTH` | `basic` | `basic` or `none` |
| `SELKIES_PUBLIC` | `true` | Bind on all interfaces (needed by Web Preview) |
| `SELKIES_FIXED_RESOLUTION` | `false` | Lock Selkies stream to `RESOLUTION` (manual width/height); false lets the client negotiate (mobile-friendly) |
| `VNC_DISPLAY` | `:1` | X display number |
| `VNC_PORT` | `5901` | Raw RFB port. `--remote vnc --port N` sets this key to `N` |
| `VNC_BIND` | `127.0.0.1` | VNC listen address |
| `VNC_AUTH` | `password` | `password` or `none` |
| `VNC_WEB` | `false` | Serve noVNC via websockify on `PORT`; forced `true` by `--remote novnc` and `false` by `--remote vnc` |
| `VNC_CLIPBOARD` | `true` | Bidirectional text clipboard over VNC (`CLIPBOARD` only, native RFB cut text, connect announcement). `false` restores legacy x11vnc selection handling |
| `SCROLL_INTERVAL_MS` | `0` | Experimental wheel-burst coalescing window (0-250 ms); `0` (default) disables it |
| `APPLICATIONS` | `chrome,opencode` | Applications installed/configured |
| `THEME` | `greybird-dark` | Theme provider; empty disables theming |
| `PRESET` | `balanced` | Resource preset |
| `CHECKSUM_POLICY` | `auto` | `auto` warns, `require` fails without checksum |
| `APP_SANDBOX` | `auto` | `auto` uses the OS sandbox when user namespaces work and adds `--no-sandbox` only when blocked; `always`/`never` are explicit overrides |
| `ALLOW_POST_INSTALL_HOOKS` | `false` | Allow local package hooks (user privileges) |
| `EXTRA_PACKAGES` | empty | Extra APT packages for any desktop |
| `OPENBOX_PANEL` | `true` | Launch tint2 from Openbox autostart |
| `OPENBOX_EXTRA_PACKAGES` | `tint2,pcmanfm` | Additional Openbox packages |

## Presets

| Preset | FPS | Bitrate | Resolution | Depth | Encoding |
|---|---|---|---|---|---|
| `low-bandwidth` | 12 | 1200 | 1024x576 | 16 | software |
| `balanced` | 30 | 4000 | 1280x720 | 24 | auto |
| `high-quality` | 45 | 6000 | 1920x1080 | 24 | auto |

These are conservative starting points, not measured performance claims.
Actual results depend on the container CPU and network path.

`FPS` and `BITRATE` are passed to Selkies as initial values with enforced
ranges `8-60` and `100-1000000` Kbps respectively (verified from the session
environment on Selkies 2.3.0). `RESOLUTION` always sets the VNC Xvfb screen; the geometry of the running
screen is re-read from Xvfb/xrandr and shown by `status`, `resolution` and
`doctor`. `desk resolution 1920x1080` validates the value,
persists it, and restarts a live VNC session so the change takes effect.
For Selkies it is applied only when `SELKIES_FIXED_RESOLUTION=true`. Use
`desk perf 5` to print the configured values together with
CPU/memory sampled from a live session.

### Port semantics (unambiguous)

| Command | VNC listener | Web listener |
|---|---|---|
| `--remote vnc --port 6077` | `6077` | none (`VNC_WEB=false`) |
| `--remote vnc --vnc-port 5901` | `5901` | none |
| `--remote novnc --port 6077` | `VNC_PORT` (default `5901`) | `6077` |
| `--remote novnc --vnc-port 5901 --web-port 6077` | `5901` | `6077` |
| `--remote selkies --port 6077` | n/a | `6077` |

`--vnc-port` and `--web-port` always set `VNC_PORT` and `PORT` respectively;
`--port` sets the primary port of the selected backend. Explicit flags win if
both are supplied. In noVNC mode the two ports must differ; the tool refuses
to guess or silently reuse one port for both services.

### Vertical scroll speed

Viewers such as RealVNC Viewer translate one physical wheel gesture into a
burst of Button4/Button5 events that x11vnc injects 1:1, so applications
scroll too far. The correct fix is viewer-side; see
[REMOTE-ACCESS.md](REMOTE-ACCESS.md#vertical-scrolling) and
`templates/client/vncviewer.conf.in` for the exact settings.

`SCROLL_INTERVAL_MS` (or `--scroll-interval`) is an **experimental, opt-in**
server-side helper. It defaults to `0` and is deliberately off: measured
through x11vnc, enabling it swallowed one of three wheel events in both
directions, which breaks scrolling. Only enable it after validating it with
your own viewer; `0` always restores raw, unmodified wheel forwarding. Wheel
events with a modifier (Ctrl/Shift/Alt) pass through, and no pointer
acceleration setting is changed.

## Commands

```bash
desk config show
desk config set PORT=6080
desk config set 'DESKTOP=openbox'
desk config edit          # uses $EDITOR, validates before saving
desk config reset         # keeps a timestamped .bak
desk --config /path/to/file config show
desk resolution 1920x1080  # change live VNC screen geometry
```

Flags can override values for one invocation:

```bash
desk install --preset low-bandwidth --fps 20 --no-chrome
```

`--no-chrome` and `--no-opencode` remove items from `APPLICATIONS` for that
run; `--with-app NAME` adds one. `--no-start` configures without starting.

## Using an alternative config file

`--config FILE` must appear anywhere on the command line. The file follows the
same strict format. Tests use this mechanism with isolated temp directories.
