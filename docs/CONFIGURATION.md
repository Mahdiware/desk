# Configuration reference

## Format and trust model

`~/.config/cloudshell-desktop/cloudshell-desktop.conf` is a strict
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
| `REMOTE` | `selkies` | Default backend (`selkies`, `vnc`) |
| `PORT` | `6077` | Preview / Selkies / noVNC HTTP port |
| `FPS` | `30` | Initial stream frame rate, 8–60 |
| `BITRATE` | `4000` | Initial video bitrate in Kbps, 100–1000000 |
| `RESOLUTION` | `1280x720` | Desktop resolution |
| `COLOR_DEPTH` | `24` | VNC screen depth: 8, 15, 16, 24, 32 |
| `ENCODING` | `auto` | `auto`/`hw` probe hardware (never assumed, Selkies falls back); `software` forces CPU encoding |
| `TIMEZONE` | `Africa/Mogadishu` | TZ passed to the session |
| `ORIGIN` | empty | Extra allowed browser Origin for Selkies |
| `SELKIES_AUTH` | `basic` | `basic` or `none` |
| `SELKIES_PUBLIC` | `true` | Bind on all interfaces (needed by Web Preview) |
| `SELKIES_FIXED_RESOLUTION` | `false` | Lock Selkies stream to `RESOLUTION` (manual width/height); false lets the client negotiate (mobile-friendly) |
| `VNC_DISPLAY` | `:1` | X display number |
| `VNC_PORT` | `5901` | Raw VNC port; must differ from `PORT` |
| `VNC_BIND` | `127.0.0.1` | VNC listen address |
| `VNC_AUTH` | `password` | `password` or `none` |
| `VNC_WEB` | `true` | Serve noVNC via websockify on `PORT` |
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
environment on Selkies 2.3.0). `RESOLUTION` always sets the VNC Xvfb screen;
for Selkies it is applied only when `SELKIES_FIXED_RESOLUTION=true`. Use
`cloudshell-desktop perf 5` to print the configured values together with
CPU/memory sampled from a live session.

## Commands

```bash
cloudshell-desktop config show
cloudshell-desktop config set PORT=6080
cloudshell-desktop config set 'DESKTOP=openbox'
cloudshell-desktop config edit          # uses $EDITOR, validates before saving
cloudshell-desktop config reset         # keeps a timestamped .bak
cloudshell-desktop --config /path/to/file config show
```

Flags can override values for one invocation:

```bash
cloudshell-desktop install --preset low-bandwidth --fps 20 --no-chrome
```

`--no-chrome` and `--no-opencode` remove items from `APPLICATIONS` for that
run; `--with-app NAME` adds one. `--no-start` configures without starting.

## Using an alternative config file

`--config FILE` must appear anywhere on the command line. The file follows the
same strict format. Tests use this mechanism with isolated temp directories.
