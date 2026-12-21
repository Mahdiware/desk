#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

test_load_defaults() {
    cfg_load
    assert_eq "6077" "$(cfg_get PORT)"
    assert_eq "xfce" "$(cfg_get DESKTOP)"
    assert_eq "selkies" "$(cfg_get REMOTE)"
    assert_eq "30" "$(cfg_get FPS)"
}

test_user_override() {
    mkdir -p "${DESK_CONFIG_FILE%/*}"
    printf 'PORT=6123\nFPS=20\n' >"$DESK_CONFIG_FILE"
    cfg_load
    assert_eq "6123" "$(cfg_get PORT)"
    assert_eq "20" "$(cfg_get FPS)"
    assert_eq "4000" "$(cfg_get BITRATE)"
}

test_reject_shell_injection() {
    local sentinel="$TEST_TMP/pwned"
    mkdir -p "${DESK_CONFIG_FILE%/*}"
    printf "PORT=\$(touch %s)\n" "$sentinel" >"$DESK_CONFIG_FILE"
    assert_false cfg_load
    assert_eq "absent" "$([[ -e "$sentinel" ]] && printf present || printf absent)"
}

test_reject_unknown_and_duplicate() {
    mkdir -p "${DESK_CONFIG_FILE%/*}"
    printf 'UNKNOWN=value\n' >"$DESK_CONFIG_FILE"
    assert_false cfg_load
    printf 'PORT=6077\nPORT=6080\n' >"$DESK_CONFIG_FILE"
    assert_false cfg_load
}

test_set_and_save_permissions() {
    rm -f "$DESK_CONFIG_FILE"
    cfg_load
    cfg_set PORT 6200
    cfg_save
    assert_eq "6200" "$(awk -F= '$1=="PORT"{print $2}' "$DESK_CONFIG_FILE")"
    assert_file_mode "$DESK_CONFIG_FILE" 600
    assert_false cfg_set PORT 80
}

test_preset_overlay() {
    rm -f "$DESK_CONFIG_FILE"
    cfg_load
    preset_apply low-bandwidth
    assert_eq "12" "$(cfg_get FPS)"
    assert_eq "1200" "$(cfg_get BITRATE)"
    preset_apply high-quality
    assert_eq "45" "$(cfg_get FPS)"
}

test_csv_nameref_collision() {
    # Regression: csv_to_array used a local array also named `items`, which
    # shadowed a caller's array with that name through the nameref.
    local -a items=()
    csv_to_array "a, b,c" items
    assert_eq "3" "${#items[@]}"
    assert_eq "a" "${items[0]}"
    assert_eq "b" "${items[1]}"
    assert_eq "c" "${items[2]}"
    assert_eq "a,b,c" "$(csv_remove "a,b,c" x)"
    assert_eq "a,c" "$(csv_remove "a,b,c" b)"
    items=()
    assert_true csv_to_array "" items
    assert_eq "0" "${#items[@]}"
    desktops_init
    assert_true desktop_validate_selection "xfce,openbox"
    assert_false desktop_validate_selection ""
}

test_config_set_without_arguments_is_usage_error() {
    local rc=0 out
    out="$(cfg_cli_set 2>&1)" || rc=$?
    assert_eq "2" "$rc"
    assert_contains "$out" "requires KEY=VALUE"
}

run_tests "$0"
