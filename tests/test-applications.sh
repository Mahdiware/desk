#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
# shellcheck disable=SC2034

set -Eeuo pipefail
# shellcheck disable=SC1091
source "$(dirname "$0")/helpers.sh"

test_sandbox_policy() {
    DESK_CFG[APP_SANDBOX]="never"
    assert_eq "" "$(app_sandbox_flags)"
    DESK_CFG[APP_SANDBOX]="always"
    assert_eq "--no-sandbox" "$(app_sandbox_flags)"
    DESK_CFG[APP_SANDBOX]="auto"
    # With a working unshare, auto must not add the flag.
    if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
        assert_eq "" "$(app_sandbox_flags)"
    else
        printf '  SKIP: auto sandbox check (unprivileged user namespaces unavailable)\n'
    fi
    DESK_CFG[APP_SANDBOX]="auto"
}

test_sandbox_auto_adds_flag_when_blocked() {
    local bindir="$TEST_TMP/fakebin"
    mkdir -p "$bindir"
    printf '#!/usr/bin/env bash\nexit 1\n' >"$bindir/unshare"
    chmod 0755 "$bindir/unshare"
    local saved_path="$PATH"
    PATH="$bindir:$PATH"
    DESK_CFG[APP_SANDBOX]="auto"
    local flags
    flags="$(app_sandbox_flags)"
    PATH="$saved_path"
    assert_eq "--no-sandbox" "$flags"
}

test_wrapper_generation_and_session_env() {
    local wrapper="$DESK_USER_HOME/.local/bin/testapp"
    app_write_wrapper "testapp" "/usr/bin/example --flag" "--disable-dev-shm-usage"
    assert_true test -x "$wrapper"
    local text
    text="$(cat "$wrapper")"
    assert_contains "$text" "exec '/usr/bin/example --flag'"
    assert_contains "$text" "DISPLAY" 
    assert_contains "$text" "DBUS_SESSION_BUS_ADDRESS"
    assert_contains "$text" "disable-dev-shm-usage"
    # Never use --no-sandbox under auto on a host where unshare works.
    if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
        assert_false bash -c "tail -1 '$wrapper' | grep -q -- '--no-sandbox'"
    fi
    bash -n "$wrapper"
}

test_desktop_entries_rewrite_all_groups() {
    local src="$TEST_TMP/apps" dest="$DESK_USER_HOME/.local/share/applications" wrapper="$DESK_USER_HOME/.local/bin/testapp"
    mkdir -p "$src" "$dest"
    cat >"$src/test.desktop" <<EOF
[Desktop Entry]
Name=Test
Exec=/usr/bin/testapp %U
[Desktop Action new]
Name=New
Exec=/usr/bin/testapp --new
EOF
    DESK_APP_DESKTAPPS_DIR="$src"
    app_rewrite_desktop_entries 'test.desktop' "$wrapper" "$dest" 0
    local text
    text="$(cat "$dest/test.desktop")"
    assert_contains "$text" "Exec=$wrapper %U"
    assert_contains "$text" "Exec=$wrapper --new"
    # Rewriting twice must not duplicate entries or leave the old binary.
    app_rewrite_desktop_entries 'test.desktop' "$wrapper" "$dest" 0
    assert_eq "2" "$(grep -c '^Exec=' "$dest/test.desktop")"
    assert_false grep -q '/usr/bin/testapp' "$dest/test.desktop"
    assert_true app_remove_launchers testapp
    assert_false test -e "$dest/test.desktop"
    unset DESK_APP_DESKTAPPS_DIR
}

test_application_state_machine() {
    # This test exercises the state machine, not Chrome installation. Provide
    # a real executable fixture so it does not depend on Chrome being present.
    local bindir="$TEST_TMP/chrome-fixture" saved="$PATH" bin
    mkdir -p "$bindir"
    printf '#!/usr/bin/env bash\nexit 0\n' >"$bindir/google-chrome-stable"
    chmod 0755 "$bindir/google-chrome-stable"
    PATH="$bindir:$PATH"
    bin="$(command -v google-chrome-stable)"
    private_dir "$(app_state_dir)"
    app_write_state chrome installed 1.2.3 install
    assert_eq "installed" "$(app_read_state_field chrome STATE)"
    assert_eq "1.2.3" "$(app_read_state_field chrome VERSION)"
    assert_eq "600" "$(stat -c '%a' "$(app_state_file chrome)")"
    app_write_wrapper chrome "$bin" ""
    assert_eq "healthy" "$(app_health chrome)"
    rm -f "$DESK_USER_HOME/.local/bin/chrome"
    assert_eq "broken" "$(app_health chrome)"
    app_mark_inprogress chrome
    assert_eq "in-progress" "$(app_health chrome)"
    app_clear_inprogress chrome
    app_write_wrapper chrome "$bin" ""
    app_write_state chrome failed "" install
    assert_eq "failed" "$(app_health chrome)"
    app_remove_launchers chrome
    app_write_state chrome installed 1.2.3 install
    app_write_wrapper chrome "$bin" ""
    assert_eq "healthy" "$(app_health chrome)"
    PATH="$saved"
}

test_process_detection_excludes_self() {
    # A sleeping process is detected; this shell's own command line is not.
    sleep 20 &
    local pid=$!
    assert_true app_process_running "sleep 20"
    assert_false app_process_running "desk-no-such-process-marker-9f3a"
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}

# Fake provider used to exercise install/reinstall/repair without network/APT.
app_fake_description() { printf 'Fake application\n'; }
app_fake_check() { [[ -x "$DESK_USER_HOME/.local/bin/fake" ]]; }
app_fake_binary() {
    local p="$TEST_TMP/fake-app"
    [[ -x "$p" ]] && printf '%s\n' "$p"
}
app_fake_package() { printf 'fake-package\n'; }
app_fake_process_pattern() { printf 'fake-app-marker\n'; }
app_fake_install() {
    printf '#!/usr/bin/env bash\nexit 0\n' >"$TEST_TMP/fake-app"
    chmod 0755 "$TEST_TMP/fake-app"
    pkg_record_install fake-package 1.0 https://example.com/fake.deb
}
app_fake_configure() {
    app_write_wrapper fake "$TEST_TMP/fake-app" ""
    app_rewrite_desktop_entries 'fake.desktop' "$DESK_USER_HOME/.local/bin/fake" \
        "$DESK_USER_HOME/.local/share/applications" 0
}

test_reinstall_and_repair_flow() {
    DESK_APP_IDS+=(fake)
    local src="$TEST_TMP/apps2"
    mkdir -p "$src"
    printf '[Desktop Entry]\nName=Fake\nExec=/usr/bin/fake %%U\n' >"$src/fake.desktop"
    DESK_APP_DESKTAPPS_DIR="$src"
    assert_true apps_install_one fake
    assert_eq "healthy" "$(app_health fake)"
    assert_true test -x "$DESK_USER_HOME/.local/bin/fake"
    # Simulate a stale launcher and a broken state, then reinstall.
    printf 'stale' >"$DESK_USER_HOME/.local/share/applications/stale.desktop"
    printf 'Exec=%s %%U\n' "$DESK_USER_HOME/.local/bin/fake" \
        >>"$DESK_USER_HOME/.local/share/applications/stale.desktop"
    app_write_state fake failed "" install
    assert_true apps_reinstall_one fake
    assert_eq "healthy" "$(app_health fake)"
    assert_false test -e "$DESK_USER_HOME/.local/share/applications/stale.desktop"
    assert_eq "1" "$(grep -c '^Exec=' "$DESK_USER_HOME/.local/share/applications/fake.desktop")"
    # Repair keeps configuration/state and rewrites the launcher only.
    rm -f "$DESK_USER_HOME/.local/bin/fake"
    assert_eq "broken" "$(app_health fake)"
    assert_true apps_repair_one fake
    assert_eq "healthy" "$(app_health fake)"
    unset DESK_APP_DESKTAPPS_DIR
}

test_apps_command_dispatch() {
    DESK_APP_IDS+=(fake)
    assert_contains "$(cmd_apps list)" "fake"
    assert_contains "$(cmd_apps status)" "fake"
    assert_contains "$(cmd_apps logs fake)" "launch log"
    local rc=0
    cmd_apps bogus >/dev/null 2>&1 || rc=$?
    assert_eq "2" "$rc"
}

test_bashrc_block_replaces_legacy_marker() {
    local saved_home="$DESK_USER_HOME"
    DESK_USER_HOME="$TEST_TMP/bashrc-home"
    mkdir -p "$DESK_USER_HOME"
    cat >"$DESK_USER_HOME/.bashrc" <<'EOF'
export EDITOR=vi
# >>> cloudshell-desktop managed block >>>
case ":$PATH:" in *":/old/bin:"*) ;; *) export PATH="/old/bin:$PATH" ;; esac
# <<< cloudshell-desktop managed block <<<
EOF
    app_write_bashrc_block
    local content
    content="$(cat "$DESK_USER_HOME/.bashrc")"
    assert_contains "$content" "export EDITOR=vi"
    assert_contains "$content" "# >>> desk managed block >>>"
    assert_false grep -q 'cloudshell-desktop managed block' "$DESK_USER_HOME/.bashrc"
    DESK_USER_HOME="$saved_home"
}

run_tests "$0"
