# Production-readiness report — Phase 3

Date: 2026-12-16 · Project: Cloud Shell Desktop 1.0.0
Environment used for testing: Ubuntu 24.04.5 LTS (noble), amd64, Cloud Shell
container, user `mahdiware` (UID 1000), passwordless sudo available, live
Selkies + XFCE session on port 6077 (X display `:0`).

This report deliberately separates **package installation success** from
**actual graphical application launch success**. An `apt-get install` returning
0 is not treated as proof that Chrome or OpenCode works.

## 1. Repository URL verification

Authoritative repository: `https://github.com/Mahdiware/cloudshell-desktop`
(slug `Mahdiware/cloudshell-desktop`).

| Location | Value after fix |
|---|---|
| `lib/core.sh` | `CSD_REPOSITORY_SLUG=Mahdiware/cloudshell-desktop`, `CSD_REPOSITORY_URL=https://github.com/Mahdiware/cloudshell-desktop`, `CSD_REPOSITORY` defaults to the slug |
| `install.sh` | Piped command uses `raw.githubusercontent.com/Mahdiware/cloudshell-desktop/main/install.sh`; archive URL uses `github.com/Mahdiware/cloudshell-desktop/archive/...`; defaults normalized from a full URL or slug |
| `lib/commands.sh` (`version`) | prints the full HTTPS URL |
| `lib/downloads.sh` | `csd_release_api_path` returns `/repos/Mahdiware/cloudshell-desktop/releases/...` |
| README, CHANGELOG, CONTRIBUTING, SECURITY, docs/* | updated |
| `cloudshell-desktop.sh` shim, Makefile, CI workflows, issue templates | consistent; shim now exists |

Verification command (regression test `test-github.sh`):

```bash
grep -RIn --exclude-dir=.git -E 'OWNER/REPOSITORY|github.com/OWNER|raw.githubusercontent.com/OWNER|cd REPOSITORY' .
# (no output)

bash bin/cloudshell-desktop version
# Repository: https://github.com/Mahdiware/cloudshell-desktop
```

Generic external examples (`OWNER/REPO` in `docs/CUSTOM-PACKAGES.md` and
`--repo OWNER/REPO` in CLI help) were intentionally left unchanged: they are
placeholders for *third-party* repositories, not for this project.

## 2. Root causes of the Chrome / OpenCode failures

1. **Blind `--no-sandbox` and stale wrappers.** The shared wrapper template
   hard-coded `--no-sandbox` for both applications. It was applied at install
   time only, so wrappers left by earlier runs stayed stale. I verified with
   `unshare --user --map-root-user true` that this host *does* support user
   namespaces, and Chrome (`--dump-dom`) and OpenCode both ran correctly with
   the sandbox **enabled**. The unconditional flag was therefore both
   unnecessary and a needless weakening of isolation.
2. **No session environment in CLI launches.** Wrappers only did
   `exec <binary> ...`. Launched from the management CLI (outside the desktop
   session) they had no `DISPLAY`, `XAUTHORITY` or `DBUS_SESSION_BUS_ADDRESS`:
   the live X server requires
   `XAUTHORITY=/tmp/selkies-session-*/Xauthority` and its own D-Bus socket.
   Generated wrappers now discover these values from the active session.
3. **Incomplete desktop-entry rewriting.** Only the first `Exec=` in the
   `[Desktop Entry]` group was rewritten; Chrome's "New Incognito Window"
   action and OpenCode's second entry still called the real binary directly
   (bypassing any wrapper). All groups are now rewritten and arguments are
   preserved.
4. **No application state/lifecycle commands.** `app_*_check` only ran
   `command -v`, so a broken installation was reported as installed and there
   was no CLI path to reinstall/repair/launch an app. Added `apps status /
   install / reinstall / repair / launch / logs` with a real health model.
5. **DEB temp directory leak.** `$(app_deb_tmp_file ...)` ran the directory
   creation inside a command-substitution subshell, so the cleanup registration
   was lost and the directory leaked in production. Fixed by initializing the
   staging directory with a direct call and tracking all created directories.

## 3. Exact reproduction / fix commands

```bash
# Reproduce the environment mismatch
tr '\0' '\n' </proc/$(pgrep -f xfce4-session | head -1)/environ | grep -E 'DISPLAY|XAUTHORITY|DBUS_SESSION_BUS_ADDRESS'
# DISPLAY=:0
# XAUTHORITY=/tmp/selkies-session-uFZbYx/Xauthority
# DBUS_SESSION_BUS_ADDRESS=unix:path=/tmp/selkies-session-uFZbYx/bus

# Reproduce the sandbox finding
unshare --user --map-root-user true && echo 'sandbox usable -> no --no-sandbox needed'
google-chrome-stable --headless=new --no-first-run --disable-gpu --dump-dom about:blank
# <html><head></head><body></body></html>

# Reproduce the DEB leak (before fix)
bash -c '...; deb="$(app_deb_tmp_file chrome.deb)"; exit 0'
find /tmp -maxdepth 2 -type d -name 'cloudshell-desktop-debs.*'   # leftover before fix

# Fix and verify
bash bin/cloudshell-desktop apps repair chrome
bash bin/cloudshell-desktop apps repair opencode
bash bin/cloudshell-desktop apps reinstall chrome
bash bin/cloudshell-desktop apps reinstall opencode
```

## 4. Chrome — installation and graphical launch

- Real DEB download URL
  `https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb`
  returned HTTP 200, 151,215,876 bytes, `application/x-debian-package`.
- Validation: non-empty download, `dpkg-deb --info`, architecture `amd64`
  matches the host, checksum policy `auto` warns (Google publishes no SHA-256
  for this direct DEB).
- Installation: `csd_sudo apt-get install -y <deb>` via passwordless sudo:
  `google-chrome-stable is already the newest version (159.0.8154.107-1)`.
- **Graphical launch (actually executed):** `apps launch chrome
  file:///tmp/csd-verify.html`, PID 36722 owned by `mahdiware`.
  X11 `_NET_CLIENT_LIST` query returned
  `0x5400003  CSD Verification Page - Google Chrome`. Earlier `about:blank`
  launch produced `about:blank - Google Chrome`. Both windows disappeared
  after `kill <browser pid>` (clean shutdown verified).
- Launcher: `~/.local/bin/chrome` regenerated as
  `exec /usr/bin/google-chrome-stable  --disable-dev-shm-usage "$@"` — no
  `--no-sandbox` because the sandbox is usable here.
- Reinstallation: real `apps reinstall chrome` succeeded, no stale/duplicate
  desktop entries; state reported `healthy`.

## 5. OpenCode — installation and graphical launch

- Real DEB URL
  `https://opencode.ai/update/api/latest/desktop/opencode/opencode-desktop-linux-amd64.deb`
  returned after a 302 redirect, HTTP 200, 261,722,760 bytes.
- Architecture and `dpkg-deb` validation passed; APT reported
  `opencode is already the newest version (2.5.1)`.
- **Graphical launch (actually executed):** `apps launch opencode`, PID 36918
  owned by `mahdiware`. X11 query returned
  `0x7600004  Cloudshell-desktop stabilization and app repair · OpenCode`.
  Startup errors are captured in
  `~/.local/state/cloudshell-desktop/apps/opencode.log` (only non-fatal OOM-score
  warnings on this host). `kill <pid>` removed the window and child processes.
- Launcher resolves the real Electron binary from the desktop entry
  (`/opt/OpenCode/ai.opencode`) and now has no `--no-sandbox`.
- Reinstallation: real `apps reinstall opencode` succeeded; state `healthy`.

## 6. DEB temporary-storage cleanup

```bash
# During real Chrome and OpenCode reinstalls:
ls -d /tmp/cloudshell-desktop-debs.* 2>/dev/null   # empty after completion
```

Verified by `tests/test-debs.sh`: unique `mktemp -d` directory, mode `0700`,
files created inside it during install, removal on explicit cleanup, on process
exit, on simulated failed install (exit 7) and on SIGINT; unrelated `/tmp`
directories and the shared `TMPDIR` are never removed. `pkg_clean()` is not
abused as a substitute for project temp cleanup.

## 7. Privilege escalation

`priv_init()` detects: root → `direct`; sudo with `sudo -n true` → `sudo-n`;
noninteractive without passwordless sudo → `none` with exit code 5 and a clear
error; interactive with sudo → `sudo`. Only APT/DEB operations call
`csd_sudo()`; downloads, wrappers, config, logs and launchers stay user-owned.
The desktop/session itself runs as `mahdiware` (verified by process owner).
`tests/test-privilege.sh` covers these modes with stubbed `sudo`/`apt-get`.

Real reinstalls used passwordless sudo for `apt-get install` while all other
steps ran as the normal user.

## 8. Reinstallation / recovery behaviour

- `apps reinstall ID` removes stale launchers/desktop entries first, repairs a
  half-configured dpkg state via `dpkg --configure -a` when safe, then installs
  and configures; user configuration is not deleted.
- `apps repair ID` rewrites generated launchers only when the executable is
  sound, otherwise attempts safe dpkg repair and prints explicit recovery
  instructions if that is unsafe.
- `apps status ID` distinguishes healthy, broken, not installed, failed and
  in-progress (a stale `.inprogress` marker from an interrupted install is
  reported as in-progress instead of being mistaken for success).
- Duplicate-process protection: a second `apps launch chrome` while Chrome is
  running prints "already running; not starting a duplicate" instead of
  spawning another instance.

## 9. Desktop / backend compatibility

All four combinations were started and stopped locally with isolated config
and state directories; no stale processes or leftover listeners were observed.

| Combination | Result |
|---|---|
| XFCE + Selkies | Live session on port 6077; Chrome and OpenCode windows verified; HTTP/websocket and auth path exercised (combo also tested earlier) |
| Openbox + Selkies | Session started, `/usr/bin/openbox --startup ...` running, basic auth returned HTTP 401, stopped cleanly, port 6078 closed |
| XFCE + VNC | Xvfb `:3`, x11vnc on 5915, noVNC via websockify on 6095 → HTTP 200; clean stop, no stale Xvfb/x11vnc/websockify |
| Openbox + VNC | Xvfb `:4`, x11vnc on 5916, web port 6096 → HTTP 200; clean stop |
| App launch inside VNC/XFCE | Chrome launched on `DISPLAY=:3` as `mahdiware` and stayed alive; window-list query unavailable on that display (window manager did not publish `_NET_CLIENT_LIST`), so this case is verified by process/log, not by window title |

Port-conflict protection and "never kill an unrelated process" behaviour are
covered by `tests/test-process.sh` and `tests/test-failure-injection.sh`.

## 10. Tests actually executed

```bash
make check
# bash -n: clean
# ShellCheck: clean  (shellcheck 0.9.0)
# Bash syntax: clean
# [test-applications.sh] passed: 40, failed: 0
# [test-cli.sh]         passed: 20, failed: 0
# [test-config.sh]      passed: 27, failed: 0
# [test-debs.sh]        passed: 15, failed: 0   (SKIP: dpkg-deb --build unavailable)
# [test-downloads.sh]   passed: 18, failed: 0
# [test-failure-injection.sh] passed: 23, failed: 0
# [test-github.sh]      passed: 20, failed: 0
# [test-management.sh]  passed: 42, failed: 0
# [test-packages.sh]    passed: 14, failed: 0
# [test-platform.sh]    passed: 19, failed: 0
# [test-privilege.sh]   passed: 15, failed: 0   (SKIP: root path, not root)
# [test-process.sh]     passed: 14, failed: 0
# [test-validation.sh]  passed: 35, failed: 0
# All test files passed.

./tests/run-tests.sh      # same suite, exit 0
```

Total: **302 assertions, 0 failures**. Two environment-dependent checks print
explicit SKIP notices instead of false passes: building a synthetic DEB with
`dpkg-deb --build` (this container's dpkg-deb lacks that operation) and the
root-only privilege path (tests run as UID 1000). The VNC readiness assertion
now runs for real because `x11vnc`, `websockify` and `novnc` were installed for
this validation.

## 11. Security findings

- The previous unconditional `--no-sandbox` was an unnecessary isolation
  downgrade on hosts with working user namespaces; fixed and documented.
- Wrappers previously leaking the session D-Bus/X authorization context were
  replaced with a least-privilege discovery block (caller-provided values win).
- Unverified direct DEBs are loudly warned and logged under `CHECKSUM_POLICY=auto`;
  use `require` to reject them. Chrome and OpenCode currently have no published
  SHA-256 on their direct download endpoints.
- GitHub API failures now produce actionable messages instead of raw curl or
  Python tracebacks and accept `GITHUB_TOKEN` for higher rate limits.
- Temporary DEBs never persist outside their dedicated `/tmp` staging directory.

## 12. Known limitations / remaining defects

- No live Codespaces, vanilla-Ubuntu (non-Cloud-Shell), Debian or mobile-browser
  run; detection for those is unit-tested only.
- No real WebRTC media decode benchmark; Selkies HTTP/WebSocket and window
  rendering were checked, not throughput/latency under load.
- Google Chrome and OpenCode direct DEBs are not checksum-published; with
  `CHECKSUM_POLICY=auto` they are accepted after HTTPS + DEB validation with a
  warning. Set `CHECKSUM_POLICY=require` only if you supply checksums through
  the custom-package manager.
- On containers where user namespaces are blocked, `APP_SANDBOX=auto` still
  has to add `--no-sandbox`; that is a documented, explicitly logged tradeoff.
- VNC graphical window title verification was not possible on the temporary
  X display (no EWMH client list); process and web access were verified.
- CI workflow files remain templates; no GitHub Actions run is claimed here.
- No commit, push, tag or release was performed; the working tree is local only.

## 13. Final readiness assessment

The priority-one defects are fixed and verified by execution rather than by
inference: Chrome and OpenCode both install from their real DEBs, launch real
windows as the normal desktop user, open content, and shut down cleanly;
reinstallation regenerates correct launchers without duplicates; DEBs are
staged in a dedicated `/tmp` directory and removed; privileged work is limited
to APT via the existing sudo abstraction; all four desktop/backend combinations
start and stop cleanly; and `make check` is clean with 302 passing assertions.
The remaining items above are limitations and honest unknowns, not known
reproducible critical/high-severity defects.
