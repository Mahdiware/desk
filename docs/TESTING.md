# Testing

The test suite is non-destructive: it installs no packages, starts no network
services and never touches the real user config.

## Run everything

```bash
make test
# or
./tests/run-tests.sh
```

`run-tests.sh` performs:

1. `shellcheck -x` on all scripts (skipped with a notice if ShellCheck is
   unavailable locally);
2. `bash -n` syntax validation on all scripts;
3. execution of each `tests/test-*.sh` file in its own Bash process.

## Test files

| File | Coverage |
|---|---|
| `test-validation.sh` | port, FPS, bitrate, resolution, display, hashes, repos, presets, URLs |
| `test-config.sh` | defaults, overrides, shell-injection rejection, unknown/duplicate keys, permissions, presets |
| `test-platform.sh` | OS variants, architecture, Cloud Shell/Codespaces/container/systemd detection, memory parsing |
| `test-downloads.sh` | GitHub asset selection (by arch, exact name, prerelease), checksum and policy handling |
| `test-packages.sh` | DEB architecture compatibility, privilege modes, install records, manifest validation |
| `test-process.sh` | PID-file validation, PGID helpers, non-destructive port inspection |
| `test-cli.sh` | help/version, desktop/remote/app/theme lists, URL, exit codes, config and package commands, entrypoint path resolution |
| `test-management.sh` | config validate/reset, backup/restore roundtrip, security audit, Selkies env enforcement, generated VNC session script, provider tests, session info |
| `test-failure-injection.sh` | invalid manifests, invalid checksums, interrupted downloads, stale PGIDs, port conflicts with an unrelated owner, config migration, unsafe installer prefixes, installer rollback |
| `test-debs.sh` | dedicated DEB staging directory (unique, mode 0700), cleanup on success/failure/INT, no shared-directory deletion, DEB validation and architecture checks |
| `test-applications.sh` | sandbox policy, wrapper generation and session-env preamble, desktop-entry rewriting, application state machine, duplicate-process protection, install/reinstall/repair flows |
| `test-privilege.sh` | root/direct, sudo-n, interactive sudo and unavailable modes; APT goes through the privilege abstraction; ordinary work never elevates |
| `test-github.sh` | authoritative repository slug/API path, no placeholder references, API success/404/403/network/invalid-JSON handling |
| `test-vnc-modes.sh` | VNC-only and noVNC port semantics, session script generation and resolution handling |
| `test-vnc-clipboard.sh` | clipboard config, generated session script, x11vnc version gate, capability/conflict detection, doctor output, `CUT_BUFFER0` stale-write (TOCTOU) guard via `tests/clipboard-toctou.py`, and a live Xvfb + x11vnc RFB clipboard integration run (skipped when its tools are unavailable) |
| `test-scroll-normalizer.sh` | wheel-burst helper defaults and normalisation behaviour |
| `test-migration.sh` | import of pre-rename config/state, conflict handling and legacy environment aliases |

The assertion count changes as tests are added; `run-tests.sh` prints the
per-file totals at each run.

## Harness

`tests/helpers.sh` creates a temporary `DESK_USER_HOME` with isolated XDG
directories, sources the library stack, and provides:

```
assert_eq EXPECTED ACTUAL [MSG]
assert_ne A B [MSG]
assert_true COMMAND [ARGS...]
assert_false COMMAND [ARGS...]
assert_contains HAY NEEDLE [MSG]
assert_file_mode FILE MODE
run_tests "$0"
```

Every function named `test_*` in a test file is executed with failures tracked
by `run_tests`. Add new files as `tests/test-<area>.sh` so the runner picks
them up.

## Writing a safe test

- Use the isolated `$TEST_TMP` directory for all fixtures.
- Stub external commands (for example `dpkg-deb`, `sudo`) by prepending a
  temporary `bin` directory to `PATH`, never by invoking the real tool.
- To test detection, use the documented overrides: `DESK_OS_RELEASE`,
  `DESK_ARCH_OVERRIDE`, `DESK_MEMINFO`, `DESK_SYSTEMD_OVERRIDE`.
- Never call `install`, `desktop install`, `remote install`, `package install`
  or a session start in a unit test.
- Prefer pure functions for new logic so they can be tested without side
  effects (for example `selkies_env_args` and the generated VNC script).
- Live desktop and backend integration runs are manual; they are never folded
  into the unit suite and never run against the user's config.
- The exception is `test-vnc-clipboard.sh`: it starts a real Xvfb + x11vnc
  session on an isolated display and `DESK_USER_HOME`, drives it with the
  simulated RFB client in `tests/rfb_clipboard_client.py`, and skips cleanly
  when Xvfb, x11vnc, xclip, openssl, python3-xlib or a desktop session are
  missing. It never touches the real user configuration and it does not claim
  TigerVNC Viewer coverage.

## CI

`.github/workflows/tests.yml` runs the suite on Ubuntu and
`.github/workflows/shellcheck.yml` runs ShellCheck. They are templates provided
for the published repository; do not assume they have passed until they have
actually run there.
