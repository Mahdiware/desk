#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

test_config_validate_command() {
    cfg_load
    local good="$TEST_TMP/good.conf" bad="$TEST_TMP/bad.conf"
    printf 'PORT=6090\n' >"$good"
    printf 'PORT=not-a-port\n' >"$bad"
    assert_true cmd_config_validate "$good"
    assert_false cmd_config_validate "$bad"
    assert_false cmd_config_validate "$TEST_TMP/does-not-exist.conf"
}

test_config_reset_restores_defaults() {
    cfg_load
    cfg_set PORT 6123
    cfg_save
    assert_contains "$(cfg_get PORT)" "6123"
    cfg_reset >/dev/null
    assert_eq "6077" "$(cfg_get PORT)"
    assert_eq "30" "$(cfg_get FPS)"
    assert_eq "false" "$(cfg_get SELKIES_FIXED_RESOLUTION)"
    local -a backups=("$DESK_CONFIG_FILE".bak.*)
    (( ${#backups[@]} > 0 ))
}

test_selkies_env_args_enforces_settings() {
    cfg_load
    cfg_set FPS 15
    cfg_set BITRATE 9000
    cfg_set RESOLUTION 800x600
    cfg_set ENCODING software
    cfg_set PRESET low-bandwidth
    cfg_set SELKIES_FIXED_RESOLUTION true
    local -a env=()
    selkies_env_args env
    local joined="${env[*]}"
    assert_contains "$joined" "SELKIES_FRAMERATE=15,8-60"
    assert_contains "$joined" "SELKIES_VIDEO_BITRATE=9000,100-1000000"
    assert_contains "$joined" "SELKIES_USE_CPU=true"
    assert_contains "$joined" "SELKIES_ENCODER=h264enc"
    assert_contains "$joined" "SELKIES_CPU_ENCODE_THREADING=false"
    assert_contains "$joined" "SELKIES_MANUAL_WIDTH=800"
    assert_contains "$joined" "SELKIES_MANUAL_HEIGHT=600"

    cfg_set ENCODING auto
    cfg_set SELKIES_FIXED_RESOLUTION false
    env=()
    selkies_env_args env
    joined="${env[*]}"
    assert_contains "$joined" "SELKIES_USE_CPU=false"
    # shellcheck disable=SC2035
    assert_false [[ " ${env[*]} " == *" SELKIES_MANUAL_WIDTH="* ]]
}

test_vnc_session_script_is_correct() {
    cfg_load
    vnc_write_session_script :3 1280x720 24 5910 127.0.0.1 6090 true \
        xfce4-session password
    local script="$VNC_SESSION_SCRIPT" text
    text="$(cat "$script")"
    assert_eq "700" "$(stat -c '%a' "$script")"
    assert_contains "$text" "Xvfb :3 -screen 0 1280x720x24"
    assert_contains "$text" "-rfbport 5910"
    assert_contains "$text" "-listen 127.0.0.1"
    assert_contains "$text" "-rfbauth"
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *"-passwdfile"* ]]
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *"-bind"* ]]
    assert_contains "$text" "dbus-launch"
    assert_contains "$text" "websockify --web=/usr/share/novnc 6090 127.0.0.1:5910"

    vnc_write_session_script :4 1024x576 16 5911 ::1 6091 false \
        openbox-session none
    text="$(cat "$script")"
    assert_contains "$text" "-6 -listen6 ::1"
    # shellcheck disable=SC2035
    assert_false [[ "$text" == *"rfbauth"* ]]
}

test_backup_restore_roundtrip() {
    cfg_load
    cfg_set PORT 6155
    cfg_save
    local archive="$TEST_TMP/backup.tar.gz"
    assert_true cmd_backup --output "$archive"
    [[ -f "$archive" ]]
    assert_eq "600" "$(stat -c '%a' "$archive")"
    assert_contains "$(tar -tzf "$archive")" "config/desk.conf"

    cfg_set PORT 6166
    cfg_save
    assert_contains "$(cfg_get PORT)" "6166"
    assert_true cmd_restore "$archive" --force --yes
    cfg_load  # reload the restored file into memory
    assert_contains "$(cfg_get PORT)" "6155"
    local -a pre=("$DESK_CONFIG_FILE".pre-restore.*)
    (( ${#pre[@]} > 0 ))
}

test_security_audit_runs() {
    cfg_load
    local out
    out="$(cmd_security_audit)"
    assert_contains "$out" "Security audit"
    assert_contains "$out" "Selkies basic authentication enabled"
    assert_contains "$out" "Summary:"
    assert_contains "$out" "[PASS] uninstaller refuses non-desk prefixes"
}

test_provider_test_helpers() {
    cfg_load
    local bindir="$TEST_TMP/fake-desktop-bin" saved_path="$PATH"
    mkdir -p "$bindir"
    printf '#!/usr/bin/env bash\nexit 0\n' >"$bindir/xfce4-session"
    chmod 0755 "$bindir/xfce4-session"
    PATH="$bindir:$PATH"
    assert_true desktop_test_one xfce
    PATH="$saved_path"
    cfg_set PORT 6188
    cfg_set VNC_PORT 6189
    if command -v x11vnc >/dev/null 2>&1 && command -v websockify >/dev/null 2>&1 \
        && [[ -d /usr/share/novnc ]]; then
        assert_true remote_test_one vnc
    else
        printf '  SKIP: VNC readiness needs x11vnc, websockify and /usr/share/novnc\n'
    fi
    assert_false desktop_test_one no-such-desktop
    assert_false remote_test_one no-such-backend
}

test_session_info_helpers() {
    cfg_load
    local line
    line="$(session_info_processes 99999999)"
    assert_eq "0 0.0 0.0 0" "$line"
    assert_true cmd_session_info
}

run_tests "$0"
