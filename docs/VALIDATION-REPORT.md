# Phase 2 validation report

Date: 2026-12-16. Environment: Google Cloud Shell (`cs-*-default`, Ubuntu
24.04.5 LTS, amd64, kernel 6.18.65, PID 1 = `bash`, 2 CPU cores, 7943 MB RAM,
1.8 GB available disk, passwordless `sudo`, `CLOUD_SHELL=true`, `WEB_HOST` set).
No repository was pushed and no release was published.

This report separates what was actually run from what was only reasoned about.

## 1. Audit findings and fixes

| Finding | Evidence | Fix |
|---|---|---|
| Selkies bitrate range was `100-8000` while validation/README allow up to `1000000` | Installed Selkies 2.3.0 help: `--video-bitrate` range `100-1000000` | Pass `SELKIES_VIDEO_BITRATE=<kbps>,100-1000000` |
| `RESOLUTION` had no effect on Selkies | Session Xvfb used its own `8192x4096`; no manual resolution env present | Added `SELKIES_FIXED_RESOLUTION`; when true pass manual width/height (default off for mobile-friendly negotiation) |
| VNC auth always failed | Log: `cannot read a valid line from passwdfile`; `-passwdfile` expects plaintext, code supplied an obfuscated `-storepasswd` file | Use `-rfbauth` |
| VNC password longer than the RFB 8-byte limit | Generated 24 chars, printed value could not be the accepted one | Generate exactly 8 alphanumeric chars |
| `x11vnc -bind` unsupported in 0.9.16 | Log: `unrecognized option(s): -bind` | Use `-listen` / `-6 -listen6 ::1` |
| VNC desktop attached to another session manager | `(xfce4-session): Another session manager is already running` | Generated session script starts a private `dbus-launch` bus and unsets host bus/runtime vars |
| `config reset` did not reset | `PORT=6088` remained after reset | Rebuild from defaults only, with timestamped backup |
| Global `--version` hijacked `package add --version` | `package add --version 2.2.0` printed CLI version | Global help/version only before the command |
| `detect_gpu()` returned 1 without a GPU | `bash -x` trace aborted under `set -e` | Explicit `return 0` |
| `desktop select` / `remote select` left old session running | Code only changed config | Selectors now stop any active session first |
| Openbox autostart needed PyXDG | `ERROR: openbox-xdg-autostart requires PyXDG` | Added `python3-xdg` to provider packages |
| `remote test` did not exist; docs claimed 137 assertions | README/docs | Implemented all requested management commands; 212 assertions now |

## 2. Static checks

```
make check
  ShellCheck -x .................... clean (0 warnings)
  bash -n .......................... clean
  test-cli.sh ...................... 20 passed, 0 failed
  test-config.sh .................... 17 passed, 0 failed
  test-downloads.sh ................. 18 passed, 0 failed
  test-failure-injection.sh ......... 23 passed, 0 failed
  test-management.sh ............... 42 passed, 0 failed
  test-packages.sh .................. 14 passed, 0 failed
  test-platform.sh .................. 19 passed, 0 failed
  test-process.sh ................... 14 passed, 0 failed
  test-validation.sh ................ 35 passed, 0 failed
  Total ............................ 212 assertions
```

Failure-injection coverage: invalid manifests (unknown/duplicate/SOURCE),
wrong/invalid SHA-256, interrupted download via stubbed `curl`, stale and
invalid PID files, port conflict owned by an unrelated PID via stubbed `ss`,
CRLF/minimal legacy config migration, unsafe installer prefixes (`/`, `$HOME`),
and installer rollback with a stubbed `tar` failing while user config stays
unchanged. All fixtures lived in a temporary home; no real config was touched.

## 3. Real integration tests — Google Cloud Shell

All commands below were actually executed against the installed project with
isolated `XDG_CONFIG_HOME`/`XDG_STATE_HOME`/`XDG_DATA_HOME` and a temporary
`CSD_CONFIG_FILE`. Ports 6088 (Selkies), 6089 (noVNC) and 5902 (RFB) were used
so the pre-existing Cloud Shell session on port 6077 was never disturbed.

### 3.1 Selkies + XFCE

- `remote install selkies` path audited: live GitHub API
  `GET /repos/selkies-project/selkies/releases/latest` returned tag `2.3.0`
  with real `.deb` assets `selkies-2.3.0-amd64.deb` and
  `selkies-2.3.0-arm64.deb` (both with published digests).
- `start`: exit 0; `selkies session --session=xfce --port=6088 ...` launched;
  basic auth generated a 24-hex password in a `0600` file and passed it via
  `--basic-auth-password-file` (confirmed in the process command line).
- HTTP: unauthenticated `GET /` -> `401`; authenticated `GET /` -> `200`,
  1402-byte embedded web client served.
- WebSocket: raw upgrade on `/api/websockets` -> `101 Switching Protocols`,
  followed by live `MODE websockets` and `DISPLAY_CONFIG_UPDATE` frames.
- XFCE: `xfce4-session` observed as a child of the session (PID tree).
- Settings enforced (read from `/proc/<server-pid>/environ`):
  `SELKIES_FRAMERATE=18,8-60`, `SELKIES_VIDEO_BITRATE=7500,100-1000000`,
  `SELKIES_MANUAL_RESOLUTION=true`, `SELKIES_MANUAL_WIDTH=1024`,
  `SELKIES_MANUAL_HEIGHT=576`, `SELKIES_USE_CPU=false`.
  `selkies manual-size` with those values printed `1024x576`.
- `status`, graceful `stop`, and `restart` were exercised. After stop/restart
  no stale process from the old PGID remained; port 6088 was released on stop.

### 3.2 Selkies + Openbox

Same steps with `DESKTOP=openbox`: start rc 0, HTTP 401, status running,
`openbox --startup ... OPENBOX` observed in the session tree, stop rc 0, no
stale process. `--session=openbox` is accepted by the installed Selkies 2.3.0.

### 3.3 VNC + XFCE

- `remote install vnc` really installed `x11vnc`, `websockify`, `novnc`
  (plus dependencies) through `csd_sudo apt-get` and verified the binaries.
- `desktop install openbox` really installed Openbox and `python3-xdg`.
- `start`: exit 0; generated `vnc-session.sh` created Xvfb `:1` at
  `1024x576x16`, `xfce4-session`, `x11vnc -rfbport 5902 -listen 127.0.0.1
  -rfbauth ...`, and `websockify --web=/usr/share/novnc 6089
  127.0.0.1:5902`.
- noVNC HTTP `GET /` on port 6089 -> `200`.
- Authentication: a hand-written RFB 3.8 client negotiated security types
  `[1, 2]`, sent the printed 8-character password via the DES challenge
  response, and received security result `0` (success).
- `status` rc 0; `stop` rc 0; no stale `x11vnc`/`websockify`/`vnc-session.sh`
  process and no listener on 5902 or 6089 afterwards.

### 3.4 VNC + Openbox

Same as 3.3 with `DESKTOP=openbox`: start rc 0, noVNC HTTP 200, status rc 0,
stop rc 0, no stale process.

### 3.5 Matrix summary

| Combination | Start | HTTP | Auth | Stop | Stale processes |
|---|---|---|---|---|---|
| XFCE + Selkies | 0 | 401 (200 with auth) | basic | 0 | none |
| Openbox + Selkies | 0 | 401 (200 with auth) | basic | 0 | none |
| XFCE + VNC | 0 | 200 (noVNC) | RFB result 0 | 0 | none |
| Openbox + VNC | 0 | 200 (noVNC) | RFB result 0 | 0 | none |

Desktop and remote providers stayed independent: changing only `DESKTOP`
switched the session binary without changing the backend, and vice versa.

### 3.6 Additional safety and management checks

- Port conflict: starting Selkies on the occupied port 6077 returned exit 8
  with PID details and the unrelated Cloud Shell session (PID 10517) remained
  alive — the tool did not kill it.
- Backend switch: with a Selkies session running, `remote select vnc` stopped
  it; only the unrelated port-6077 session remained.
- Restart: old PGID gone, new PGID listening on 6088.
- `password rotate selkies|vnc` printed new passwords and warned that a
  restart is required.
- `security audit` produced PASS/WARN findings and exited 0.
- `config validate` accepted a valid file and exited 3 for `PORT=bad`.
- `config reset` restored `PORT=6077`, `FPS=30`, `BITRATE=4000`.
- `backup` produced a `0600` archive containing `config/` and `state/`;
  `restore --force --yes` restored `PORT=6155` and kept a `.pre-restore` copy.
- Direct-URL DEB install: `package add --url ... --sha256 <hex>` then
  `package install sltest` downloaded, verified SHA-256, validated the DEB,
  installed it with APT, recorded it, and `dpkg-query` confirmed
  `sl 5.02-1 install ok installed`. The test package was removed afterwards.
- Installer: isolated local install created the source tree and symlink and
  preserved a custom config. `--update` replaced the tree while preserving
  `PORT=6199`. Uninstall removed only its own symlink, left an unrelated
  symlink untouched, and preserved config/state by default.
- `package update selkiestest` (pinned 2.2.0) queried the GitHub API and
  reported "up to date (2.2.0 / selkies-2.2.0-ubuntu24.04-amd64.deb)".

## 4. Observed performance (not a synthetic benchmark)

Command: `cloudshell-desktop perf 4` with a live XFCE + Selkies low-bandwidth
session on 2 vCPUs. Output:

```
FPS: 12; Bitrate: 1200 Kbps (range 100-1000000); Resolution: 1024x576
Encoding: software; Preset: low-bandwidth

t=0s  processes=15  cpu=142.1%  mem=4.2%  rss=406076KB
t=1s  processes=16  cpu=137.9%  mem=4.8%  rss=455988KB
t=2s  processes=20  cpu=137.4%  mem=5.6%  rss=527260KB
t=3s  processes=20  cpu=111.3%  mem=5.6%  rss=527996KB
```

These are `ps` samples of the session leader **and its descendants**, summed
across the process tree. CPU is percent of one core (-values above 100% use
more than one core). No throughput, frame-rate or latency benchmark was run,
so no FPS/bitrate "achieved" figure is claimed. The configured values are
enforced by Selkies' own range settings, not measured end-to-end.

## 5. Platform coverage

| Platform | Status |
|---|---|
| Google Cloud Shell (Ubuntu 24.04 base) | Integration-tested (all sections above) |
| GitHub Codespaces | Not tested in this environment; URL/port-forwarding detection unit-tested with overrides |
| Standard Ubuntu (non-Cloud-Shell) | Not tested; this host has Cloud Shell markers |
| Debian | Not tested; `platform_check` Debian-like branch unit-tested with `CSD_OS_RELEASE` override |
| systemd absent | Confirmed: PID 1 is `bash`; all sessions ran as user-space process groups |
| Privilege detection | Confirmed: `sudo -n` mode used for APT; no root assumption |
| Architecture detection | Confirmed: `amd64` from `dpkg --print-architecture` |
| Resource detection | Confirmed via `doctor`: 2 cores, 7943 MB, 1.8 GB disk |
| Mobile browsers | Not tested; no browser automation was available |

## 6. Remaining limitations

- No Codespaces, Debian or vanilla-Ubuntu live run; no mobile browser run.
- No real WebRTC media-path test (WebSocket signaling was verified; actual
  video/audio decoding in a browser was not).
- The `low-bandwidth` software preset used ~1.1-1.4 cores on this 2-core host;
  budget accordingly. Hardware encoding was not exercised because no GPU was
  detected (`P_GPU_INFO=none`).
- `bitrate`/`fps` are initial values with enforced ranges; Selkies may adapt
  within those ranges per its congestion control.
- CI workflow files remain templates and have not run on GitHub.
- This historical report predates Phase 3. Repository URLs have since been set
  to `Mahdiware/cloudshell-desktop`; see `docs/PRODUCTION-READINESS-REPORT.md`.

## 7. Recommended next steps before GitHub publication

1. Confirm `Mahdiware/cloudshell-desktop` is used everywhere (now done).
2. Run `make check` in a clean CI runner on Ubuntu and (if available) Debian.
3. Exercise Codespaces port forwarding and an actual mobile browser session.
4. Add a longer soak test with WebRTC clients and record throughput/latency.
5. Review `SECURITY.md` disclosure address and tag a release; do not publish
   release assets until checksums are generated.
