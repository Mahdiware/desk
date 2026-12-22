# Troubleshooting

Start with:

```bash
desk doctor        # platform, binaries, sessions, ports, logs
desk logs          # setup log + both session logs
```

## Platform and privileges

**"unsupported distribution"** — the project targets Debian/Ubuntu-compatible
systems. Other distributions are not supported because installation uses
dpkg/apt.

**"system package installation needs root or usable sudo"** — run in a shell
where `sudo -n true` succeeds, or as root. Noninteractive runs (`--yes`) refuse
to prompt for a password.

**"no hardware encoder detected"** — informational. Encoders are selected
safely and software fallback is used; nothing claims GPU acceleration.

## Installation failures

**A step fails during `install`** — the step label and the last log lines are
shown. The full output is in `~/.local/state/desk/setup.log`.
Re-run after fixing the cause; steps are idempotent.

**"no SHA-256 published ..."** — expected for Chrome/OpenCode direct DEBs.
Set `CHECKSUM_POLICY=require` if you want such installs to fail instead.

**Selkies asset not found** — the release naming changed. Use the custom
package manager with `--repo selkies-project/selkies --asset <exact>.deb`.

## Session problems

**"port is occupied by a process this tool does not own"** — the tool prints
PIDs and `ss` output. It intentionally does not kill them. Either stop the
owner yourself or use another port:

```bash
desk start --port 6080
desk config set PORT=6080
```

**"stale PID file"** — the recorded process group no longer matches the
expected process. The file is removed automatically; run `start` again.

**Selkies exits immediately** — inspect the session log. Common causes are a
missing Xvfb, no available loopback port, or a rejected authentication option.

**Browser shows a login prompt but the password is unknown** — the generated
password is printed once by `start` and stored at
`~/.local/state/desk/selkies-password` (mode `0600`). It is never
written to logs. Regenerate by deleting that file and restarting.

**VNC connects but shows an empty/grey screen** — confirm the desktop session
binary exists (`doctor`) and that `VNC_DISPLAY` is unused. A stale X lock file
at `/tmp/.X1-lock` can block display `:1`; remove it only if no Xvfb owns it.

**noVNC page cannot connect** — `VNC_WEB=true` requires `websockify` and
`/usr/share/novnc`. Check `doctor` and the VNC log.

## Clipboard

Run `desk doctor` first; its **VNC clipboard** section verifies each layer.

**Pasting in the desktop shows an old value** — x11vnc could not take X11
ownership yet, or another clipboard manager owns `CLIPBOARD`. Check that
`selwin` is ready and no conflict is listed, then `desk restart`. Copying again
inside the desktop usually resolves it because x11vnc re-owns the selection.

**Copying in the desktop does not reach the laptop** — enable clipboard
transfer in the viewer (TigerVNC: send/accept clipboard; RealVNC: clipboard
options). For noVNC, open the clipboard panel to grant the browser permission;
it requires HTTPS or localhost and may need window focus.

**Clipboard swaps in a stale selection** — `PRIMARY` and `CLIPBOARD` are
separate. Desk runs x11vnc with `-noprimary -nosetprimary` when
`VNC_CLIPBOARD=true`, so selecting text cannot overwrite the VNC clipboard.
Ensure `VNC_CLIPBOARD` is `true` (`desk config show`).

**Announcer not running** — `desk doctor` reports the expected PID and log.
Inspect `~/.local/state/desk/vnc-clipboard.log`, then `desk restart`. The helper
requires `python3-xlib`.

**Clipboard was working, then stopped after a reconnect** — reconnect
announcement depends on the running helper. `desk status` shows readiness;
restart fixes a dead helper. Set `VNC_CLIPBOARD=false` only to fall back to the
legacy x11vnc behavior.

## Web Preview / port forwarding

- Cloud Shell: use **Web Preview → Preview on port `<PORT>`**.
- Codespaces: forward `<PORT>` in the Ports panel.
- If direct URLs are not printed, the environment did not expose `WEB_HOST` or
  `GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN`; preview tooling still works.

## Custom packages

See [CUSTOM-PACKAGES.md](CUSTOM-PACKAGES.md) for asset-selection and checksum
errors. `package show <id>` is the fastest way to inspect a manifest.

## Recovering configuration

```bash
desk config reset     # creates a timestamped .bak
desk config show
```

Resetting config does not delete package manifests or state logs.
