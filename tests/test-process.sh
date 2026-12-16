#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

test_pgid_file_validation() {
    local file="$TEST_TMP/test.pgid"
    printf '12345\n' >"$file"
    assert_eq "12345" "$(read_pgid "$file")"
    printf 'garbage\n' >"$file"
    assert_false read_pgid "$file"
    assert_eq "absent" "$([[ -e "$file" ]] && printf present || printf absent)"
    assert_false write_pgid "$file" 1
    assert_false write_pgid "$file" abc
    assert_true write_pgid "$file" 4242
    assert_eq "4242" "$(cat "$file")"
    clear_pgid "$file"
    assert_eq "absent" "$([[ -e "$file" ]] && printf present || printf absent)"
}

test_group_helpers() {
    local pgid
    pgid="$(pgid_of_pid $$)"
    if [[ "$pgid" =~ ^[0-9]+$ ]]; then
        TEST_PASS=$(( TEST_PASS + 1 ))
    else
        _fail "pgid_of_pid returned non-numeric: $pgid"
    fi
    assert_true pgroup_alive "$pgid"
    assert_false pgroup_alive 1
    assert_false pgroup_matches "$pgid" ""
}

test_non_destructive_port_check() {
    local port=65499
    assert_false port_in_use "$port"
    # No process is killed by these helpers; they only inspect.
    assert_eq "" "$(port_pids "$port")"
}

run_tests "$0"
