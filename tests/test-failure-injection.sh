#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Failure-injection tests. Every external command is stubbed in a temporary
# PATH; no package is installed, no service is started, no real config touched.

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

STUB_DIR="$TEST_TMP/stub-bin"

stub_command() {
    local name="$1" body="$2"
    mkdir -p "$STUB_DIR"
    printf '#!/usr/bin/env bash\n%s\n' "$body" >"$STUB_DIR/$name"
    chmod 700 "$STUB_DIR/$name"
    PATH="$STUB_DIR:$PATH"
    export PATH
}

unstub() {
    PATH="${PATH#"$STUB_DIR":}"
    export PATH
}

test_invalid_manifest_is_rejected() {
    cfg_load
    private_dir "$DESK_PACKAGES_DIR"
    local file="$DESK_PACKAGES_DIR/broken.conf"
    printf 'ID=demo\nSOURCE=url\nURL=https://example.com/a.deb\nBOGUS=1\n' >"$file"
    # shellcheck disable=SC2034
    local -A m=()
    assert_false pkg_manifest_parse "$file" m
    printf 'ID=demo\nID=again\nSOURCE=url\nURL=https://example.com/a.deb\n' >"$file"
    assert_false pkg_manifest_parse "$file" m
    printf 'ID=demo\nSOURCE=unknown\nURL=https://example.com/a.deb\n' >"$file"
    assert_false pkg_manifest_parse "$file" m
    rm -f "$file"
}

test_invalid_checksum_is_rejected() {
    local f="$TEST_TMP/payload"
    printf 'payload' >"$f"
    local good bad
    good="$(sha256sum "$f" | awk '{print $1}')"
    bad="$(printf x | sha256sum | awk '{print $1}')"
    assert_true verify_sha256 "$f" "$good"
    assert_false verify_sha256 "$f" "$bad"
    assert_false verify_sha256 "$f" "not-a-hash"
    assert_false verify_download "$f" "$bad" "" "$f" "injected"
}

test_interrupted_download_fails() {
    local dest="$TEST_TMP/partial-download"
    # shellcheck disable=SC2016  # the stub body is expanded inside the stub
    stub_command curl '
        while (( $# )); do
            if [[ "$1" == -o ]]; then printf partial >"$2"; break; fi
            shift
        done
        exit 22
    '
    assert_false http_get https://example.com/file.deb "$dest"
    [[ -f "$dest" ]]
    unstub
}

test_stale_pgid_is_cleared() {
    local f="$TEST_TMP/stale.pgid"
    printf '99999999\n' >"$f"
    assert_false read_pgid "$TEST_TMP/invalid.pgid"
    printf 'not-a-number\n' >"$f"
    assert_false read_pgid "$f"
    [[ ! -e "$f" ]]
    printf '99999999\n' >"$f"
    assert_false service_status "$f" selkies
    [[ ! -e "$f" ]]
}

test_port_conflict_is_reported_not_stolen() {
    stub_command ss '
        if [[ " $* " == *" -ltn "* ]]; then
            echo "LISTEN 0 128 0.0.0.0:6099 0.0.0.0:*"
        fi
        if [[ " $* " == *" -ltnp "* ]]; then
            echo "LISTEN 0 128 0.0.0.0:6099 0.0.0.0:* users:((\"python3\",pid=4242))"
        fi
    '
    assert_true port_in_use 6099
    local pgid="$TEST_TMP/unrelated.pgid"
    printf '99999999\n' >"$pgid"
    assert_false port_available_for_session 6099 "$pgid" selkies
    assert_contains "$DESK_PORT_CONFLICT_DETAIL" "unrelated process"
    assert_contains "$DESK_PORT_CONFLICT_DETAIL" "4242"
    unstub
}

test_config_migration_tolerates_missing_keys() {
    local file="$TEST_TMP/legacy.conf"
    printf 'PORT=6099\r\n' >"$file"
    DESK_CONFIG_FILE="$file" cfg_load
    assert_eq "6099" "$(cfg_get PORT)"
    assert_eq "30" "$(cfg_get FPS)"
    assert_eq "xfce" "$(cfg_get DESKTOP)"
    assert_true cfg_validate_all
}

test_installer_rejects_unsafe_prefix() {
    local rc=0
    DESK_PREFIX=/ bash "$DESK_ROOT/install.sh" --yes >/dev/null 2>&1 || rc=$?
    assert_ne "0" "$rc"
    rc=0
    DESK_PREFIX="$HOME" bash "$DESK_ROOT/install.sh" --yes >/dev/null 2>&1 || rc=$?
    assert_ne "0" "$rc"
}

test_installer_rollback_keeps_config() {
    local base="$TEST_TMP/installer" cfgdir prefix bindir
    mkdir -p "$base/config/desk" "$base/data" "$base/state"
    cfgdir="$base/config/desk"
    prefix="$base/prefix/desk"
    bindir="$base/bin"
    printf 'KEEP-ME\n' >"$cfgdir/desk.conf"
    stub_command tar 'exit 1'
    local rc=0
    env XDG_CONFIG_HOME="$base/config" XDG_DATA_HOME="$base/data" \
        XDG_STATE_HOME="$base/state" DESK_PREFIX="$prefix" DESK_BIN_DIR="$bindir" \
        bash "$DESK_ROOT/install.sh" --yes >/dev/null 2>&1 || rc=$?
    unstub
    assert_ne "0" "$rc"
    assert_eq "KEEP-ME" "$(cat "$cfgdir/desk.conf")"
}

test_installer_updates_from_installed_copy_by_downloading() {
    local base="$TEST_TMP/self-update" prefix out guard_hits rc=0
    mkdir -p "$base/bin"
    prefix="$base/prefix/desk"
    mkdir -p "$prefix"
    cp "$DESK_ROOT/install.sh" "$prefix/install.sh"
    stub_command curl 'exit 22'
    out="$(TMPDIR="$TEST_TMP" DESK_PREFIX="$prefix" DESK_BIN_DIR="$base/bin" \
        DESK_ARCHIVE_URL="https://example.com/source.tar.gz" \
        bash "$prefix/install.sh" --update --yes 2>&1)" || rc=$?
    unstub
    assert_ne "0" "$rc"
    assert_contains "$out" "Downloading source:"
    guard_hits="$(printf '%s\n' "$out" | grep 'refusing to update from the installation directory' || true)"
    assert_eq "" "$guard_hits"
}

run_tests "$0"
