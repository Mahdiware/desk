#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Tests for native VNC clipboard synchronization in Desk.
#
# Unit tests cover configuration, generated session scripts, capability/conflict
# detection and doctor output. The live integration test starts Desk's real
# Xvfb + x11vnc + clipboard announcer session and drives it with a simulated RFB
# client (tests/rfb_clipboard_client.py). It verifies actual ClientCutText /
# ServerCutText exchange, not merely local xclip/xsel behavior. It is explicitly
# NOT a TigerVNC Viewer test; see docs/TESTING.md.

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

free_port() {
    python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'
}

_clipboard_test_cleanup() {
    # Bash runs EXIT traps in command-substitution subshells too; only the
    # top-level test shell owns the VNC session and Xvfb lifecycle.
    [[ "${BASHPID:-}" == "$$" ]] || return 0
    if [[ -n "${CLIP_TEST_STATE:-}" ]]; then
        vnc_common_stop >/dev/null 2>&1 || true
        if [[ -s "$VNC_CLIPBOARD_PID_FILE" ]]; then
            kill "$(cat "$VNC_CLIPBOARD_PID_FILE")" 2>/dev/null || true
        fi
    fi
    if [[ -n "${TEST_TOCTOU_XVFB_PID:-}" ]]; then
        kill "$TEST_TOCTOU_XVFB_PID" 2>/dev/null || true
    fi
    return 0
}
desk_register_cleanup _clipboard_test_cleanup

test_clipboard_config_defaults_and_validation() {
    cfg_load
    assert_eq "true" "$(cfg_get VNC_CLIPBOARD)" "clipboard enabled by default"
    assert_true validate_config_value VNC_CLIPBOARD true
    assert_true validate_config_value VNC_CLIPBOARD false
    assert_false validate_config_value VNC_CLIPBOARD yes
    assert_false validate_config_value VNC_CLIPBOARD 1
    assert_true cfg_set VNC_CLIPBOARD false
    assert_eq "false" "$(cfg_get VNC_CLIPBOARD)"
    assert_true cfg_set VNC_CLIPBOARD true
}

test_session_script_clipboard_integration_enabled() {
    local script="$VNC_SESSION_SCRIPT" text
    cfg_load
    private_dir "$DESK_STATE_DIR"
    cfg_set VNC_CLIPBOARD true
    vnc_write_session_script :3 1280x720 24 5910 127.0.0.1 6090 false \
        xfce4-session password true
    text="$(cat "$script")"
    assert_eq "700" "$(stat -c '%a' "$script")"
    assert_contains "$text" "X11VNC_AVOID_WINDOWS=never x11vnc"
    assert_contains "$text" "-noprimary -nosetprimary"
    assert_contains "$text" "vnc-clipboard.py"
    assert_contains "$text" "\${clip_pid:-}"
    assert_contains "$text" "umask 077"
    assert_contains "$text" "vnc-clipboard.pid"
    # The helper's output goes to its own log, never into the x11vnc log it
    # watches (that would feed its own events back to itself).
    assert_contains "$text" "vnc-clipboard.log"
}

test_session_script_clipboard_integration_disabled() {
    local script="$VNC_SESSION_SCRIPT" text
    cfg_load
    private_dir "$DESK_STATE_DIR"
    vnc_write_session_script :3 1280x720 24 5910 127.0.0.1 6090 false \
        xfce4-session password false
    text="$(cat "$script")"
    assert_contains "$text" "-rfbport 5910"
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *"X11VNC_AVOID_WINDOWS"* ]]
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *"-noprimary"* ]]
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *"vnc-clipboard.py"* ]]
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *"clip_pid"* ]]
}

test_clipboard_capabilities_and_conflict_detection() {
    cfg_load
    if command -v x11vnc >/dev/null 2>&1 && python3 -c 'import Xlib' >/dev/null 2>&1; then
        assert_true vnc_common_clipboard_supported
    fi
    rm -f "$VNC_PGID_FILE" "$VNC_CLIPBOARD_PID_FILE"
    assert_false vnc_common_clipboard_ready

    local bindir="$TEST_TMP/clip-conflict-bin" saved="$PATH"
    mkdir -p "$bindir"
    printf '#!/usr/bin/env bash\nsleep 30\n' >"$bindir/xfce4-clipman"
    chmod 0755 "$bindir/xfce4-clipman"
    "$bindir/xfce4-clipman" &
    local fake_pid=$!
    PATH="$bindir:$PATH"
    local conflicts
    conflicts="$(vnc_common_clipboard_conflicts)"
    PATH="$saved"
    kill "$fake_pid" 2>/dev/null || true
    wait "$fake_pid" 2>/dev/null || true
    assert_contains "$conflicts" "clipboard manager: xfce4-clipman"
}

test_clipboard_version_gate() {
    # An x11vnc without the required selection options must be refused
    # instead of silently degrading clipboard behavior.
    local bindir="$TEST_TMP/x11vnc-version-bin" saved="$PATH"
    mkdir -p "$bindir"
    cat >"$bindir/x11vnc" <<'SH'
#!/usr/bin/env bash
[[ "${1:-}" == "-help" ]] && { echo "legacy x11vnc without clipboard options"; exit 0; }
exit 0
SH
    chmod 0755 "$bindir/x11vnc"
    PATH="$bindir:$PATH"
    assert_false vnc_common_clipboard_supported
    cat >"$bindir/x11vnc" <<'SH'
#!/usr/bin/env bash
[[ "${1:-}" == "-help" ]] && { echo "-noprimary -nosetprimary X11VNC_AVOID_WINDOWS"; exit 0; }
exit 0
SH
    if python3 -c 'import Xlib' >/dev/null 2>&1; then
        assert_true vnc_common_clipboard_supported
    fi
    PATH="$saved"
}

test_toctou_stale_announcement_is_prevented() {
    local tool missing=0
    for tool in Xvfb python3; do
        command -v "$tool" >/dev/null 2>&1 || missing=1
    done
    python3 -c 'import Xlib' >/dev/null 2>&1 || missing=1
    if (( missing )); then
        printf '  SKIP: TOCTOU test needs Xvfb and python3-xlib\n'
        return 0
    fi
    if [[ -S /tmp/.X11-unix/X96 ]]; then
        printf '  SKIP: X display :96 is already in use\n'
        return 0
    fi
    Xvfb :96 -screen 0 800x600x24 -nolisten tcp >"$TEST_TMP/toctou-xvfb.log" 2>&1 &
    TEST_TOCTOU_XVFB_PID=$!
    local i=0
    while [[ ! -S /tmp/.X11-unix/X96 ]] && (( i < 40 )); do
        sleep 0.25; i=$(( i + 1 ))
    done
    if [[ ! -S /tmp/.X11-unix/X96 ]]; then
        printf '  SKIP: Xvfb did not start display :96\n'
        return 0
    fi
    local out rc=0
    out="$(python3 "$DESK_ROOT/tests/clipboard-toctou.py" :96)" || rc=$?
    printf '%s\n' "$out"
    assert_eq "0" "$rc" "no stale CUT_BUFFER0 write while CLIPBOARD changes"
    assert_contains "$out" "stale value never written: True"
    kill "$TEST_TOCTOU_XVFB_PID" 2>/dev/null || true
    wait "$TEST_TOCTOU_XVFB_PID" 2>/dev/null || true
    TEST_TOCTOU_XVFB_PID=""
}

test_doctor_reports_clipboard_diagnostics() {
    cfg_load
    cfg_set REMOTE vnc
    local out
    out="$(cmd_doctor)"
    assert_contains "$out" "VNC clipboard"
    assert_contains "$out" "x11vnc version:"
    assert_contains "$out" "Capabilities:"
    assert_contains "$out" "X11 mechanisms:"
    assert_contains "$out" "X display:"
    assert_contains "$out" "Conflicts:"
    assert_contains "$out" "Integration:"
}

test_live_rfb_clipboard_integration() {
    local tool missing=0
    for tool in Xvfb x11vnc xclip openssl python3 ss; do
        command -v "$tool" >/dev/null 2>&1 || missing=1
    done
    python3 -c 'import Xlib' >/dev/null 2>&1 || missing=1
    python3 -c '
import subprocess
out = subprocess.run(["x11vnc", "-help"], stdout=subprocess.PIPE,
                     stderr=subprocess.STDOUT).stdout
assert b"-noprimary" in out and b"-nosetprimary" in out
' >/dev/null 2>&1 || missing=1
    if (( missing )); then
        printf '  SKIP: live RFB clipboard test needs Xvfb, x11vnc 0.9.x, xclip, openssl and python3-xlib\n'
        return 0
    fi

    local desktop
    if desktop_xfce_check >/dev/null 2>&1; then
        desktop=xfce
    elif desktop_openbox_check >/dev/null 2>&1; then
        desktop=openbox
    else
        printf '  SKIP: live RFB clipboard test needs an installed desktop session\n'
        return 0
    fi
    local display=":98" port
    port="$(free_port)"
    if [[ -S "/tmp/.X11-unix/X98" ]]; then
        printf '  SKIP: X display %s is already in use\n' "$display"
        return 0
    fi

    desktops_init
    remotes_init
    cfg_load
    private_dir "$DESK_STATE_DIR"
    : >"$DESK_LOG_FILE"
    # Detached session processes must not inherit the harness's capture pipes,
    # otherwise Xvfb/x11vnc/the helper could keep them open after the test.
    local fdpath n
    # shellcheck disable=SC2231  # the glob is the point; each entry is one fd
    for fdpath in /proc/$$/fd/*; do
        n="${fdpath##*/}"
        [[ "$n" =~ ^[0-9]+$ ]] || continue
        (( n > 2 && n != 255 )) || continue
        eval "exec $n>&-" 2>/dev/null || true
    done
    cfg_set DESKTOP "$desktop"
    cfg_set REMOTE vnc
    cfg_set VNC_DISPLAY "$display"
    cfg_set VNC_PORT "$port"
    cfg_set VNC_AUTH password
    cfg_set VNC_CLIPBOARD true
    cfg_set SCROLL_INTERVAL_MS 0
    export CLIP_TEST_STATE=1

    local out rc=0
    out="$(vnc_common_start false "Desk clipboard integration test")" || rc=$?
    if (( rc )); then
        printf '%s\n' "$out" >&2
        service_tail_log "$VNC_LOG_FILE" 40 >&2
        CLIP_TEST_STATE=""
        return 1
    fi
    assert_contains "$out" "Clipboard:      Enabled"
    assert_true vnc_common_clipboard_ready
    assert_file_mode "$VNC_CLIPBOARD_PID_FILE" "600"
    assert_eq "" "$(vnc_common_clipboard_conflicts)" "no conflicting clipboard managers"
    assert_contains "$(cmd_doctor)" "Announcer:         running"
    assert_contains "$(cmd_doctor)" "x11vnc selwin:     ready"
    assert_contains "$(cmd_doctor)" "Conflicts:         none"

    local password integration="$DESK_ROOT/tests/vnc-clipboard-integration.py"
    password="$(cat "$VNC_PLAIN_PASSWORD_FILE")"
    out="$(python3 "$integration" "$display" "$port" "$password" main)" || rc=$?
    printf '%s\n' "$out"
    if (( rc )); then
        printf 'clipboard helper log:\n' >&2
        cat "$VNC_CLIPBOARD_LOG_FILE" >&2 || true
        service_tail_log "$VNC_LOG_FILE" 40 >&2
    fi
    assert_eq "0" "$rc" "simulated RFB client main phase"
    assert_eq "" "$(grep 'FAIL:' <<<"$out" || true)" "no failed integration checks"
    assert_contains "$out" "PASS: remote_to_local_on_connect"
    assert_contains "$out" "PASS: local_to_remote"
    assert_contains "$out" "PASS: primary_not_overwritten"
    assert_contains "$out" "PASS: multiple_updates_latest"
    assert_contains "$out" "PASS: stale_primary_ignored"
    assert_contains "$out" "PASS: empty_clipboard_no_stale"
    assert_contains "$out" "PASS: empty_client_cut_text_safe"
    assert_contains "$out" "PASS: reconnect_announces_current"
    assert_contains "$out" "PASS: local_to_remote_after_reconnect"

    # Stop: the whole session group (x11vnc, helper, Xvfb) and its PID files
    # must be gone. Checking the group is precise; matching process names
    # could hit unrelated shells whose command line mentions the helper.
    local pgid
    pgid="$(cat "$VNC_PGID_FILE")"
    assert_true vnc_common_stop
    assert_false test -e "$VNC_CLIPBOARD_PID_FILE"
    assert_false pgroup_alive "$pgid"
    assert_eq "" "$(vnc_common_clipboard_conflicts | grep duplicate || true)" \
        "no duplicate x11vnc after stop"

    # Restart: fresh session must not restore stale values from the old one.
    rc=0
    vnc_common_start false "Desk clipboard restart test" >/dev/null || rc=$?
    assert_eq "0" "$rc" "session restart succeeds"
    assert_true vnc_common_clipboard_ready
    out="$(python3 "$integration" "$display" "$port" "$password" restart)" || rc=$?
    printf '%s\n' "$out"
    if (( rc )); then
        printf 'clipboard helper log (restart):\n' >&2
        cat "$VNC_CLIPBOARD_LOG_FILE" >&2 || true
        service_tail_log "$VNC_LOG_FILE" 40 >&2
    fi
    assert_eq "0" "$rc" "simulated RFB client restart phase"
    assert_contains "$out" "PASS: restart_no_stale_restore"
    assert_contains "$out" "PASS: restart_local_to_remote"
    assert_contains "$out" "PASS: restart_remote_to_local"

    pgid="$(cat "$VNC_PGID_FILE")"
    assert_true vnc_common_stop
    assert_false test -e "$VNC_CLIPBOARD_PID_FILE"
    assert_false pgroup_alive "$pgid"
    CLIP_TEST_STATE=""
}

run_tests "$0"
