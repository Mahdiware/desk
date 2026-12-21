#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
# shellcheck disable=SC2034

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

stub_dpkg_deb() {
    mkdir -p "$TEST_TMP/bin"
    cat >"$TEST_TMP/bin/dpkg-deb" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "-f" ]]; then
    printf 'amd64\n'
    exit 0
fi
exit 1
STUB
    chmod +x "$TEST_TMP/bin/dpkg-deb"
    PATH="$TEST_TMP/bin:$PATH"
}

test_arch_compatibility() {
    stub_dpkg_deb
    local fake="$TEST_TMP/fake.deb"
    printf 'not-a-real-deb' >"$fake"
    assert_eq "amd64" "$(deb_arch "$fake")"
    assert_true deb_validate_arch "$fake" amd64
    assert_true deb_validate_arch "$fake" all
    assert_true deb_validate_arch "$fake" arm64,amd64
    assert_false deb_validate_arch "$fake" arm64
}

test_privilege_modes() {
    DESK_PRIV_MODE=direct
    assert_eq "hello" "$(desk_sudo printf '%s' hello)"
    DESK_PRIV_MODE="sudo-n"
    # Stub sudo so no real privilege operation occurs.
    mkdir -p "$TEST_TMP/bin"
    printf '#!/usr/bin/env bash\nshift; exec "$@"\n' >"$TEST_TMP/bin/sudo"
    chmod +x "$TEST_TMP/bin/sudo"
    PATH="$TEST_TMP/bin:$PATH"
    assert_eq "hello" "$(desk_sudo printf '%s' hello)"
    DESK_PRIV_MODE=none
    assert_false require_privileges
}

test_query_and_record() {
    assert_eq "" "$(pkg_installed_version definitely-not-installed-desk-test)"
    pkg_record_install testpkg 1.0 https://example.com/test.deb
    assert_contains "$(cat "$DESK_INSTALLED_LOG")" "testpkg"
}

test_manifest_validation() {
    local path="$DESK_PACKAGES_DIR/example.conf"
    mkdir -p "$DESK_PACKAGES_DIR"
    printf 'ID=example\nSOURCE=url\nURL=https://example.com/example_amd64.deb\nSHA256=%064d\n' 0 >"$path"
    local -A m=()
    assert_true pkg_manifest_parse "$path" m
    assert_eq "url" "${m[SOURCE]}"
    printf "ID=example\nSOURCE=url\nURL=\$(touch /tmp/pwn)\n" >"$path"
    assert_false pkg_manifest_parse "$path" m
    printf 'ID=example\nSOURCE=github\nREPO=owner/repo\nVERSION=latest\n' >"$path"
    assert_true pkg_manifest_parse "$path" m
}

test_package_add_missing_value_is_usage_error() {
    local rc=0 out
    out="$(package_add --name 2>&1)" || rc=$?
    assert_eq "2" "$rc"
    assert_contains "$out" "--name requires a value"
}

run_tests "$0"
