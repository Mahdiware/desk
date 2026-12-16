#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
# shellcheck disable=SC2034

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

export TMPDIR="$TEST_TMP"

test_deb_dir_is_private_and_unique() {
    app_deb_tmp_dir >/dev/null
    local d="$CSD_DEB_TMP_DIR"
    assert_contains "$d" "/cloudshell-desktop-debs."
    assert_eq "700" "$(stat -c '%a' "$d")"
    assert_true test -d "$d"
    local other
    other="$(mktemp -d "${TMPDIR}/unrelated.XXXXXX")"
    app_deb_tmp_dir >/dev/null
    assert_ne "$d" "$CSD_DEB_TMP_DIR"
    assert_true test -d "$other"
    rm -rf -- "$other"
}

test_deb_tmp_file_requires_initialization() {
    local saved="$CSD_DEB_TMP_DIR"
    CSD_DEB_TMP_DIR=""
    assert_false app_deb_tmp_file sample.deb
    CSD_DEB_TMP_DIR="$saved"
    assert_eq "$CSD_DEB_TMP_DIR/sample.deb" "$(app_deb_tmp_file sample.deb)"
}

test_explicit_cleanup_removes_only_own_dirs() {
    local unrelated
    unrelated="$(mktemp -d "${TMPDIR}/unrelated.XXXXXX")"
    app_deb_tmp_dir >/dev/null
    local own="$CSD_DEB_TMP_DIR"
    printf 'payload' >"$own/app.deb"
    app_deb_cleanup
    assert_false test -d "$own"
    assert_true test -d "$unrelated"
    assert_eq "" "$CSD_DEB_TMP_DIR"
    # shellcheck disable=SC2153  # declared in lib/applications.sh
    assert_eq "0" "${#CSD_DEB_TMP_DIRS[@]}"
    rm -rf -- "$unrelated"
}

test_cleanup_after_simulated_failed_install() {
    # A failed install must not keep the downloaded DEB: the EXIT hook removes
    # every staging directory created by this process.
    local out
    out="$(HOME="$TEST_TMP" CSD_USER_HOME="$TEST_TMP" TMPDIR="$TEST_TMP" \
        XDG_CONFIG_HOME="$TEST_TMP/.config" XDG_STATE_HOME="$TEST_TMP/.local/state" \
        CSD_CONFIG_FILE="$TEST_TMP/.config/cloudshell-desktop/cloudshell-desktop.conf" \
        CSD_NONINTERACTIVE=1 CSD_NO_COLOR=1 bash -c '
        set -Eeuo pipefail
        cd "$1"
        source lib/core.sh
        for l in logging common validation config platform downloads packages applications; do
            source "lib/$l.sh"
        done
        app_deb_tmp_dir >/dev/null
        f="$(app_deb_tmp_file broken.deb)"
        printf not-a-deb >"$f"
        printf "%s\n" "$f"
        exit 7
    ' _ "$CSD_ROOT" 2>/dev/null)" || true
    [[ -n "$out" ]]
    assert_false test -e "$out"
    assert_eq "0" "$(find "$TEST_TMP" -maxdepth 1 -type d -name 'cloudshell-desktop-debs.*' | wc -l)"
}

test_cleanup_on_interrupt_uses_exit_hook() {
    # core.sh converts INT/TERM to a normal exit, which runs cleanup hooks.
    local out
    out="$(HOME="$TEST_TMP" CSD_USER_HOME="$TEST_TMP" TMPDIR="$TEST_TMP" \
        XDG_CONFIG_HOME="$TEST_TMP/.config" XDG_STATE_HOME="$TEST_TMP/.local/state" \
        CSD_CONFIG_FILE="$TEST_TMP/.config/cloudshell-desktop/cloudshell-desktop.conf" \
        CSD_NONINTERACTIVE=1 CSD_NO_COLOR=1 bash -c '
        set -Eeuo pipefail
        cd "$1"
        source lib/core.sh
        for l in logging common validation config platform downloads packages applications; do
            source "lib/$l.sh"
        done
        app_deb_tmp_dir >/dev/null
        printf "%s\n" "$(app_deb_tmp_file interrupted.deb)"
        kill -INT $$
    ' _ "$CSD_ROOT" 2>/dev/null)" || true
    [[ -n "$out" ]]
    assert_false test -e "$out"
}

test_deb_validation_and_arch_checks() {
    local good="$TEST_TMP/good.deb" bad="$TEST_TMP/bad.deb"
    printf 'not a deb' >"$bad"
    assert_false dpkg-deb --info "$bad" >/dev/null 2>&1
    # Architecture parsing is exercised with a minimal control archive.
    local stage="$TEST_TMP/deb-stage"
    mkdir -p "$stage/DEBIAN"
    printf 'Package: demo\nVersion: 1.0\nArchitecture: amd64\nMaintainer: T <t@example.com>\nDescription: demo\n' \
        >"$stage/DEBIAN/control"
    dpkg-deb --build "$stage" "$good" >/dev/null 2>&1 || {
        printf '  SKIP: dpkg-deb --build unavailable\n'
        return 0
    }
    assert_true dpkg-deb --info "$good" >/dev/null 2>&1
    assert_eq "amd64" "$(deb_arch "$good")"
    assert_true deb_validate_arch "$good" amd64
    assert_false deb_validate_arch "$good" arm64
    assert_true deb_validate_arch "$good" all
}

run_tests "$0"
