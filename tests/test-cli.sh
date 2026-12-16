#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

CLI="$CSD_ROOT/bin/cloudshell-desktop"

test_version_and_help() {
    local out
    out="$("$CLI" version)"
    assert_contains "$out" "1.0.0"
    assert_contains "$out" "Mohamed Abdifatah Jama"
    assert_contains "$("$CLI" help)" "package add"
    assert_contains "$("$CLI" help)" "remote select"
}

test_provider_lists() {
    assert_contains "$("$CLI" desktop list)" "xfce"
    assert_contains "$("$CLI" desktop list)" "openbox"
    assert_contains "$("$CLI" remote list)" "selkies"
    assert_contains "$("$CLI" remote list)" "vnc"
    assert_contains "$("$CLI" apps list)" "chrome"
    assert_contains "$("$CLI" theme list)" "greybird-dark"
    assert_contains "$("$CLI" remote url)" "6077"
}

test_unknown_command_exit_code() {
    local rc=0
    "$CLI" definitely-not-a-command >/dev/null 2>&1 || rc=$?
    assert_eq "2" "$rc"
    rc=0
    "$CLI" --bad-option >/dev/null 2>&1 || rc=$?
    assert_eq "2" "$rc"
}

test_config_commands() {
    "$CLI" config set PORT=6137 >/dev/null
    assert_contains "$("$CLI" config show)" "PORT=6137"
    assert_contains "$("$CLI" --port 6140 config show)" "PORT=6140"
    assert_contains "$("$CLI" --preset low-bandwidth config show)" "FPS=12"
    rm -f "$CSD_CONFIG_FILE"
}

test_package_commands() {
    local sum
    sum="$(printf x | sha256sum | awk '{print $1}')"
    "$CLI" package add --name demo --url https://example.com/demo_amd64.deb --sha256 "$sum" >/dev/null
    assert_contains "$("$CLI" package list)" "demo"
    assert_contains "$("$CLI" package show demo)" "https://example.com/demo_amd64.deb"
    "$CLI" package remove demo >/dev/null
    assert_eq "absent" "$([[ -f "$CSD_PACKAGES_DIR/demo.conf" ]] && printf present || printf absent)"
}

test_shim_forwards() {
    assert_contains "$(bash "$CSD_ROOT/cloudshell-desktop.sh" version)" "Cloud Shell Desktop"
}

run_tests "$0"
