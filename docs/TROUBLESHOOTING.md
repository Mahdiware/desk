# Troubleshooting

Start with:

```bash
cloudshell-desktop doctor        # platform, binaries, sessions, ports, logs
cloudshell-desktop logs          # setup log + both session logs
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
shown. The full output is in `~/.local/state/cloudshell-desktop/setup.log`.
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
cloudshell-desktop start --port 6080
cloudshell-desktop config set PORT=6080
```

**"stale PID file"** — the recorded process group no longer matches the
expected process. The file is removed automatically; run `start` again.

**Selkies exits immediately** — inspect the session log. Common causes are a
missing Xvfb, no available loopback port, or a rejected authentication option.

**Browser shows a login prompt but the password is unknown** — the generated
password is printed once by `start` and stored at
`~/.local/state/cloudshell-desktop/selkies-password` (mode `0600`). It is never
written to logs. Regenerate by deleting that file and restarting.

**VNC connects but shows an empty/grey screen** — confirm the desktop session
binary exists (`doctor`) and that `VNC_DISPLAY` is unused. A stale X lock file
at `/tmp/.X1-lock` can block display `:1`; remove it only if no Xvfb owns it.

**noVNC page cannot connect** — `VNC_WEB=true` requires `websockify` and
`/usr/share/novnc`. Check `doctor` and the VNC log.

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
cloudshell-desktop config reset     # creates a timestamped .bak
cloudshell-desktop config show
```

Resetting config does not delete package manifests or state logs.
