#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
# shellcheck disable=SC2034

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

# Create a fake sudo with controllable behaviour. $1: yes|no
make_fake_sudo() {
    local dir="$TEST_TMP/sudo-$1"
    mkdir -p "$dir"
    cat >"$dir/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$dir/calls"
if [[ "\$1" == "-n" && "\$2" == "true" ]]; then
    $([[ "$1" == yes ]] && printf 'exit 0' || printf 'exit 1')
fi
if [[ "\$1" == "-n" ]]; then shift; fi
exec "\$@"
EOF
    chmod 0755 "$dir/sudo"
    printf '%s\n' "$dir"
}

make_fake_apt() {
    local dir="$TEST_TMP/apt-$1"
    mkdir -p "$dir"
    cat >"$dir/apt-get" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$dir/calls"
exit 0
EOF
    chmod 0755 "$dir/apt-get"
    printf '%s\n' "$dir"
}

test_root_and_normal_user_detection() {
    DESK_PRIV_MODE=""
    if (( EUID == 0 )); then
        assert_eq "direct" "$(priv_init)"
        assert_contains "$(priv_describe)" "root"
    else
        printf '  SKIP: root execution path (test process is not root)\n'
        local dir
        dir="$(make_fake_sudo yes)"
        PATH="$dir:$PATH"
        assert_eq "sudo-n" "$(priv_init)"
        PATH="${PATH#"$dir":}"
        DESK_PRIV_MODE=""
    fi
}

test_passwordless_sudo() {
    local dir
    dir="$(make_fake_sudo yes)"
    PATH="$dir:$PATH"
    DESK_PRIV_MODE=""
    assert_eq "sudo-n" "$(priv_init)"
    assert_contains "$(priv_describe)" "passwordless"
    assert_true priv_available
    assert_eq "hello" "$(desk_sudo echo hello)"
    assert_contains "$(cat "$dir/calls")" "-n echo hello"
    PATH="${PATH#"$dir":}"
}

test_no_sudo_noninteractive() {
    local dir
    dir="$(make_fake_sudo no)"
    PATH="$dir:$PATH"
    DESK_NONINTERACTIVE=1
    DESK_PRIV_MODE=""
    assert_eq "none" "$(priv_init)"
    assert_false priv_available
    local rc=0
    require_privileges >/dev/null 2>&1 || rc=$?
    assert_eq "$EX_PRIVILEGE" "$rc"
    PATH="${PATH#"$dir":}"
    DESK_NONINTERACTIVE=1
}

test_interactive_sudo_fallback() {
    local dir
    dir="$(make_fake_sudo no)"
    PATH="$dir:$PATH"
    DESK_NONINTERACTIVE=0
    DESK_PRIV_MODE=""
    assert_eq "sudo" "$(priv_init)"
    assert_eq "ok" "$(desk_sudo echo ok)"
    PATH="${PATH#"$dir":}"
    DESK_NONINTERACTIVE=1
}

test_apt_uses_privilege_abstraction() {
    local sdir adir
    sdir="$(make_fake_sudo yes)"
    adir="$(make_fake_apt yes)"
    PATH="$sdir:$adir:$PATH"
    DESK_PRIV_MODE=""
    priv_init >/dev/null
    assert_true pkg_install demo-package
    assert_contains "$(cat "$adir/calls")" "install -y --no-install-recommends -- demo-package"
    assert_contains "$(cat "$sdir/calls")" "-n env DEBIAN_FRONTEND=noninteractive apt-get"
    PATH="${PATH#"$sdir:"}"
    PATH="${PATH#"$adir:"}"
}

test_ordinary_work_does_not_elevate() {
    local sdir
    sdir="$(make_fake_sudo yes)"
    PATH="$sdir:$PATH"
    DESK_PRIV_MODE=""
    priv_init >/dev/null
    : >"$sdir/calls"
    app_deb_tmp_dir >/dev/null
    printf x >"$(app_deb_tmp_file x.deb)"
    app_deb_cleanup
    assert_eq "" "$(cat "$sdir/calls" 2>/dev/null || true)"
    PATH="${PATH#"$sdir:"}"
}

run_tests "$0"
