#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

test_imports_legacy_config_and_packages() {
    local base="$TEST_TMP/import-config"
    DESK_LEGACY_CONFIG_DIR="$base/cloudshell-desktop"
    DESK_CONFIG_DIR="$base/desk"
    DESK_PACKAGES_DIR="$DESK_CONFIG_DIR/packages"
    mkdir -p "$DESK_LEGACY_CONFIG_DIR/packages"
    printf 'PORT=6199\n' >"$DESK_LEGACY_CONFIG_DIR/cloudshell-desktop.conf"
    printf 'ID=demo\n' >"$DESK_LEGACY_CONFIG_DIR/packages/demo.conf"

    desk_migrate_legacy_install >/dev/null

    assert_eq "PORT=6199" "$(cat "$DESK_CONFIG_DIR/desk.conf")"
    assert_true test -f "$DESK_PACKAGES_DIR/demo.conf"
    assert_true test -f "$DESK_LEGACY_CONFIG_DIR/cloudshell-desktop.conf"
    assert_file_mode "$DESK_CONFIG_DIR" 700
}

test_imports_legacy_state() {
    local base="$TEST_TMP/import-state"
    DESK_LEGACY_STATE_DIR="$base/cloudshell-desktop"
    DESK_STATE_DIR="$base/desk"
    mkdir -p "$DESK_LEGACY_STATE_DIR"
    printf 'keep-me\n' >"$DESK_LEGACY_STATE_DIR/session-marker"
    printf 'secret\n' >"$DESK_LEGACY_STATE_DIR/selkies-password"
    chmod 600 "$DESK_LEGACY_STATE_DIR/selkies-password"

    desk_migrate_legacy_install >/dev/null

    assert_eq "keep-me" "$(cat "$DESK_STATE_DIR/session-marker")"
    assert_eq "secret" "$(cat "$DESK_STATE_DIR/selkies-password")"
    assert_file_mode "$DESK_STATE_DIR/selkies-password" 600
}

test_existing_files_win_and_rerun_is_safe() {
    local base="$TEST_TMP/import-existing"
    DESK_LEGACY_CONFIG_DIR="$base/cloudshell-desktop"
    DESK_CONFIG_DIR="$base/desk"
    mkdir -p "$DESK_LEGACY_CONFIG_DIR" "$DESK_CONFIG_DIR"
    printf 'PORT=6201\n' >"$DESK_LEGACY_CONFIG_DIR/cloudshell-desktop.conf"
    printf 'PORT=6200\n' >"$DESK_CONFIG_DIR/desk.conf"

    desk_migrate_legacy_install >/dev/null
    assert_eq "PORT=6200" "$(cat "$DESK_CONFIG_DIR/desk.conf")"

    printf 'PORT=6202\n' >"$DESK_LEGACY_CONFIG_DIR/cloudshell-desktop.conf"
    desk_migrate_legacy_install >/dev/null
    assert_eq "PORT=6200" "$(cat "$DESK_CONFIG_DIR/desk.conf")"
}

test_legacy_environment_aliases() {
    local out
    out="$(CSD_PREFIX=/tmp/example-prefix CSD_USER_HOME=/tmp/example-home \
        bash -c '
            set -euo pipefail
            unset DESK_PREFIX DESK_USER_HOME
            export DESK_ROOT="$1"
            # shellcheck disable=SC1091
            source "$DESK_ROOT/lib/compat-env.sh"
            desk_compat_env
            printf "%s %s\n" "$DESK_PREFIX" "$DESK_USER_HOME"
        ' _ "$DESK_ROOT")"
    assert_eq "/tmp/example-prefix /tmp/example-home" "$out"
}

test_desk_environment_takes_precedence() {
    local out
    out="$(DESK_PREFIX=/tmp/new-prefix CSD_PREFIX=/tmp/old-prefix \
        bash -c '
            set -euo pipefail
            export DESK_ROOT="$1"
            # shellcheck disable=SC1091
            source "$DESK_ROOT/lib/compat-env.sh"
            desk_compat_env
            printf "%s\n" "$DESK_PREFIX"
        ' _ "$DESK_ROOT")"
    assert_eq "/tmp/new-prefix" "$out"
}

test_migration_notice_does_not_pollute_stdout() {
    local base="$TEST_TMP/import-stderr"
    DESK_LEGACY_CONFIG_DIR="$base/cloudshell-desktop"
    DESK_CONFIG_DIR="$base/desk"
    mkdir -p "$DESK_LEGACY_CONFIG_DIR"
    printf 'PORT=6231\n' >"$DESK_LEGACY_CONFIG_DIR/cloudshell-desktop.conf"
    local out err="$base/stderr"
    out="$(desk_migrate_legacy_install 2>"$err")"
    assert_eq "" "$out"
    assert_contains "$(cat "$err")" "Imported 1 configuration file"
}

run_tests "$0"
