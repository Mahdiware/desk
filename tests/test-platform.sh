#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
# shellcheck disable=SC2034,SC2153

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

write_os_release() {
    printf 'ID=%s\nVERSION_ID="%s"\nVERSION_CODENAME=%s\nPRETTY_NAME="Test %s"\n' \
        "$1" "$2" "$3" "$1" >"$TEST_TMP/os-release"
    DESK_OS_RELEASE="$TEST_TMP/os-release"
}

test_detect_os_variants() {
    write_os_release ubuntu 24.04 noble
    detect_os
    assert_eq "ubuntu" "$P_OS_ID"
    assert_eq "24.04" "$P_OS_VERSION"
    assert_eq "noble" "$P_OS_CODENAME"
    assert_true platform_is_debian_like

    write_os_release debian 12 bookworm
    detect_os
    assert_eq "debian" "$P_OS_ID"
    assert_true platform_is_debian_like

    write_os_release fedora 40 f40
    detect_os
    assert_eq "fedora" "$P_OS_ID"
    assert_false platform_is_debian_like
}

test_arch_detection() {
    DESK_ARCH_OVERRIDE=arm64
    detect_arch
    assert_eq "arm64" "$P_ARCH"
    DESK_ARCH_OVERRIDE=amd64
    detect_arch
    assert_eq "amd64" "$P_ARCH"
    unset DESK_ARCH_OVERRIDE
}

test_environment_detection() {
    CODESPACES=true
    detect_codespaces
    assert_eq "1" "$P_CODESPACES"
    unset CODESPACES
    detect_codespaces
    assert_eq "0" "$P_CODESPACES"

    CLOUD_SHELL=true
    detect_cloud_shell
    assert_eq "1" "$P_CLOUD_SHELL"
    unset CLOUD_SHELL GOOGLE_CLOUD_SHELL WEB_HOST
    detect_cloud_shell
    assert_eq "0" "$P_CLOUD_SHELL"

    DESK_SYSTEMD_OVERRIDE=0
    detect_systemd
    assert_eq "0" "$P_SYSTEMD"
    DESK_SYSTEMD_OVERRIDE=true
    detect_systemd
    assert_eq "1" "$P_SYSTEMD"
    unset DESK_SYSTEMD_OVERRIDE
}

test_resource_detection() {
    printf 'MemTotal:        2048000 kB\nMemFree:          1000000 kB\n' >"$TEST_TMP/meminfo"
    DESK_MEMINFO="$TEST_TMP/meminfo"
    detect_resources
    assert_eq "2048000" "$P_MEM_TOTAL_KB"
    assert_eq "2000 MB" "$(human_mb "$P_MEM_TOTAL_KB")"
    unset DESK_MEMINFO
}

test_platform_check_with_fake_os() {
    write_os_release ubuntu 24.04 noble
    DESK_ARCH_OVERRIDE=amd64
    P_PLATFORM_DETECTED=0
    if command -v apt-get >/dev/null 2>&1; then
        assert_true platform_check
    fi
}

run_tests "$0"
