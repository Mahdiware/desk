#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Shared test harness. Each test file sources this, defines test_* functions,
# then calls run_tests. All state is isolated in a temporary HOME.

# shellcheck disable=SC2034

TESTS_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DESK_ROOT="$(cd -P "$TESTS_DIR/.." && pwd)"
export DESK_ROOT

# Ignore legacy variables exported by an installed copy of the project.
for _legacy in ${!CSD_@}; do unset "$_legacy"; done

TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/desk-tests.XXXXXXXX")"
export DESK_USER_HOME="$TEST_TMP/home"
export XDG_CONFIG_HOME="$DESK_USER_HOME/.config"
export XDG_STATE_HOME="$DESK_USER_HOME/.local/state"
export XDG_DATA_HOME="$DESK_USER_HOME/.local/share"
export DESK_CONFIG_FILE="$XDG_CONFIG_HOME/desk/desk.conf"
export DESK_NONINTERACTIVE=1
export DESK_NO_COLOR=1
mkdir -p "$DESK_USER_HOME"

# shellcheck disable=SC1090
source "$DESK_ROOT/lib/core.sh"
for _lib in logging common validation config platform downloads packages \
    network process services desktops themes applications vnc-common remote \
    diagnostics commands migration management cli; do
    # shellcheck disable=SC1090
    source "$DESK_ROOT/lib/${_lib}.sh"
done
# shellcheck disable=SC1090
source "$DESK_ROOT/modules/packages/custom-debs.sh"
# Provider modules are sourced by bin/desk at startup; load them
# here too so module-level functions can be tested directly.
for _mod in "$DESK_ROOT"/modules/desktops/*.sh "$DESK_ROOT"/modules/remote/*.sh \
    "$DESK_ROOT"/modules/applications/*.sh "$DESK_ROOT"/modules/themes/*.sh; do
    # shellcheck disable=SC1090
    source "$_mod"
done

desk_register_cleanup _desk_test_cleanup
_desk_test_cleanup() { rm -rf -- "$TEST_TMP"; }

TEST_PASS=0
TEST_FAIL=0

_fail() {
    TEST_FAIL=$(( TEST_FAIL + 1 ))
    printf '  FAIL: %s\n' "$*" >&2
}

assert_eq() {
    local expected="$1" actual="$2" msg="${3:-}"
    if [[ "$expected" == "$actual" ]]; then
        TEST_PASS=$(( TEST_PASS + 1 ))
    else
        _fail "${msg:-assert_eq}: expected '$expected', got '$actual'"
    fi
}

assert_ne() {
    local a="$1" b="$2" msg="${3:-}"
    if [[ "$a" != "$b" ]]; then
        TEST_PASS=$(( TEST_PASS + 1 ))
    else
        _fail "${msg:-assert_ne}: '$a' == '$b'"
    fi
}

# Usage: assert_true COMMAND [ARGS...]
assert_true() {
    if "$@" >/dev/null 2>&1; then
        TEST_PASS=$(( TEST_PASS + 1 ))
    else
        _fail "expected success: $*"
    fi
}

# Usage: assert_false COMMAND [ARGS...]
assert_false() {
    if "$@" >/dev/null 2>&1; then
        _fail "expected failure: $*"
    else
        TEST_PASS=$(( TEST_PASS + 1 ))
    fi
}

assert_contains() {
    local hay="$1" needle="$2" msg="${3:-}"
    if [[ "$hay" == *"$needle"* ]]; then
        TEST_PASS=$(( TEST_PASS + 1 ))
    else
        _fail "${msg:-assert_contains}: '$hay' does not contain '$needle'"
    fi
}

assert_file_mode() {
    local file="$1" mode="$2" actual
    actual="$(stat -c '%a' "$file")"
    assert_eq "$mode" "$actual" "file mode for $file"
}

run_tests() {
    local name="$1" fn
    printf '\n[%s]\n' "$(basename "$name")"
    while IFS= read -r fn; do
        if "$fn"; then
            :
        else
            TEST_FAIL=$(( TEST_FAIL + 1 ))
            printf '  FAIL: %s returned non-zero\n' "$fn" >&2
        fi
    done < <(declare -F | awk '{print $3}' | grep '^test_' | sort)
    printf '  passed: %d, failed: %d\n' "$TEST_PASS" "$TEST_FAIL"
    (( TEST_FAIL == 0 ))
}
