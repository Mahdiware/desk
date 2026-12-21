#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Tests for VNC vs VNC+noVNC mode separation, explicit port semantics and
# OpenCode installation verification. No packages are installed here.

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

CLI="$DESK_ROOT/bin/desk"

free_port() {
    python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'
}

test_backend_registry_includes_both_modes() {
    remotes_init 2>/dev/null || true
    assert_true remote_is_supported vnc
    assert_true remote_is_supported novnc
    assert_contains "$(remote_list)" "vnc"
    assert_contains "$(remote_list)" "novnc"
}

test_cli_port_primary_semantics() {
    local conf="$TEST_TMP/ports.conf" out
    # --port is the raw VNC port in VNC-only mode; no web is enabled.
    out="$("$CLI" --config "$conf" --remote vnc --port 6077 config show)"
    assert_contains "$out" "VNC_PORT=6077"
    assert_contains "$out" "VNC_WEB=false"
    # --port is the web port in noVNC mode; the VNC port stays explicit.
    out="$("$CLI" --config "$conf" --remote novnc --port 6077 config show)"
    assert_contains "$out" "PORT=6077"
    assert_contains "$out" "VNC_PORT=5901"
    assert_contains "$out" "VNC_WEB=true"
    # Explicit flags win and are unambiguous.
    out="$("$CLI" --config "$conf" --remote novnc --vnc-port 5901 --web-port 6080 config show)"
    assert_contains "$out" "VNC_PORT=5901"
    assert_contains "$out" "PORT=6080"
    out="$("$CLI" --config "$conf" --remote vnc --port 6077 --vnc-port 5901 config show)"
    assert_contains "$out" "VNC_PORT=5901"
}

test_mode_validation_distinct_ports() {
    cfg_load
    cfg_set VNC_PORT 6077
    cfg_set PORT 6077
    assert_true remote_vnc_validate_config
    assert_false remote_novnc_validate_config
    cfg_set PORT 6078
    assert_true remote_novnc_validate_config
    # Bypass the config setter to exercise backend validation of a bad port.
    # shellcheck disable=SC2034  # read indirectly through cfg_get in the backend
    DESK_CFG[VNC_PORT]=80
    assert_false remote_vnc_validate_config
}

test_session_script_only_includes_web_in_novnc_mode() {
    local script="$VNC_SESSION_SCRIPT" text
    vnc_write_session_script :3 1280x720 24 5910 127.0.0.1 6090 false \
        xfce4-session password
    text="$(cat "$script")"
    assert_eq "700" "$(stat -c '%a' "$script")"
    assert_contains "$text" "Xvfb :3 -screen 0 1280x720x24"
    assert_contains "$text" "-rfbport 5910"
    assert_contains "$text" "-rfbauth"
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *websockify* ]]

    vnc_write_session_script :4 1920x1080 24 5901 127.0.0.1 6077 true \
        openbox-session none
    text="$(cat "$script")"
    assert_contains "$text" "websockify --web=/usr/share/novnc 6077 127.0.0.1:5901"
}

test_status_requires_verified_listener() {
    cfg_load
    cfg_set VNC_PORT "$(free_port)"
    cfg_set PORT "$(free_port)"
    rm -f "$VNC_PGID_FILE"
    local rc=0 out
    out="$(remote_vnc_status 2>/dev/null)" || rc=$?
    assert_eq "1" "$rc"
    assert_contains "$out" "Stopped"
    rc=0
    out="$(remote_novnc_status 2>/dev/null)" || rc=$?
    assert_eq "1" "$rc"
    assert_contains "$out" "Stopped"
    # shellcheck disable=SC2035
    assert_false [[ "$out" == *"Web status:     Running"* ]]
}

test_resolution_command_persists_and_validates() {
    local conf="$TEST_TMP/resolution.conf" out rc=0
    out="$("$CLI" --config "$conf" resolution 1920x1080)"
    assert_contains "$out" "resolution set to 1920x1080"
    assert_contains "$("$CLI" --config "$conf" resolution)" "Configured resolution: 1920x1080"
    assert_contains "$(cat "$conf")" "RESOLUTION=1920x1080"
    "$CLI" --config "$conf" resolution 100x100 >/dev/null 2>&1 || rc=$?
    assert_eq "3" "$rc"
    for res in 1280x720 1366x768 1600x900 1920x1080; do
        assert_true validate_resolution "$res"
    done
}

test_scroll_interval_validation_and_script() {
    cfg_load
    assert_eq "0" "$(cfg_get SCROLL_INTERVAL_MS)" "wheel helper is off by default"
    assert_true validate_config_value SCROLL_INTERVAL_MS 100
    assert_true validate_config_value SCROLL_INTERVAL_MS 0
    assert_true validate_config_value SCROLL_INTERVAL_MS 250
    assert_false validate_config_value SCROLL_INTERVAL_MS 251
    assert_false validate_config_value SCROLL_INTERVAL_MS abc

    local script="$VNC_SESSION_SCRIPT" text
    cfg_set SCROLL_INTERVAL_MS 12
    vnc_write_session_script :3 1280x720 24 5910 127.0.0.1 6090 false \
        xfce4-session password
    text="$(cat "$script")"
    assert_contains "$text" "wheel-normalizer.py"
    assert_contains "$text" " 12 &"
    assert_contains "$text" "\${wheel_pid:-}"

    cfg_set SCROLL_INTERVAL_MS 0
    vnc_write_session_script :3 1280x720 24 5910 127.0.0.1 6090 false \
        xfce4-session password
    text="$(cat "$script")"
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *wheel-normalizer.py* ]]
    cfg_set SCROLL_INTERVAL_MS 0
}

test_opencode_verification_is_real_and_idempotent() {
    cfg_load
    # Check the actual system state; no mocked success response is used.
    if opencode_verify_installed >/dev/null 2>&1; then
        assert_true app_opencode_check
        assert_true app_verify_installed opencode
        # An already verified desktop install must not be downloaded again.
        assert_true app_opencode_install
    else
        assert_false app_opencode_check
    fi
}

test_opencode_failure_injection() {
    local bindir="$TEST_TMP/opencode-failbin" saved="$PATH"
    mkdir -p "$bindir"
    # A dpkg-query that reports no installed package must make verification
    # fail even though the desktop files still exist on this host.
    printf '#!/usr/bin/env bash\nexit 0\n' >"$bindir/dpkg-query"
    chmod 0755 "$bindir/dpkg-query"
    PATH="$bindir:$PATH"
    assert_false opencode_verify_installed
    PATH="$saved"
}

run_tests "$0"
