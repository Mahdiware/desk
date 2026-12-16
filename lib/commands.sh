#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# commands.sh - top-level command implementations.

# shellcheck shell=bash
# shellcheck disable=SC2034

if [[ -n "${CSD_COMMANDS_LOADED:-}" ]]; then return 0; fi
CSD_COMMANDS_LOADED=1

: "${CSD_DO_START:=1}"

session_start() { remote_dispatch start; }
session_stop() { remote_dispatch stop; }
session_status() { remote_dispatch status; }

configure_user_environment() {
    local name
    local -a desktops=() apps=()
    csv_to_array "$(cfg_get DESKTOP)" desktops
    csv_to_array "$(cfg_get APPLICATIONS)" apps

    for name in "${desktops[@]}"; do
        desktop_configure "$name" || return 1
    done
    for name in "${apps[@]}"; do
        app_configure "$name" || return 1
    done
    cfg_save
}

cmd_install() {
    local name total=1
    platform_check || return "$EX_PLATFORM"
    require_privileges || return "$EX_PRIVILEGE"
    log_init
    require_commands curl python3 dpkg-deb sha256sum dpkg-query || return "$EX_PLATFORM"
    require_commands ss || return "$EX_PLATFORM"
    make_temp_dir >/dev/null

    local -a desktops=() remotes=() apps=()
    csv_to_array "$(cfg_get DESKTOP)" desktops
    csv_to_array "$(cfg_get REMOTE)" remotes
    csv_to_array "$(cfg_get APPLICATIONS)" apps
    desktop_validate_selection "$(cfg_get DESKTOP)" || return "$EX_USAGE"
    for name in "${remotes[@]}"; do
        remote_require "$name" || return "$EX_USAGE"
    done

    total=$(( 1 + ${#desktops[@]} + ${#remotes[@]} + ${#apps[@]} + 1 ))
    (( CSD_DO_START )) && total=$(( total + 1 ))
    CSD_LOG_TOTAL="$total"

    run_step "Refreshing package indexes" pkg_update || return $?
    for name in "${desktops[@]}"; do
        run_step "Installing desktop: $name" desktop_install "$name" || return $?
    done
    for name in "${remotes[@]}"; do
        run_step "Installing remote backend: $name" remote_install "$name" || return $?
    done
    for name in "${apps[@]}"; do
        run_step "Installing application: $name" app_install "$name" || return $?
    done
    run_step "Configuring desktops and launchers" configure_user_environment || return $?

    if (( CSD_DO_START )); then
        run_step "Starting desktop session" session_start || return $?
    fi

    pkg_clean
    progress_clear
    printf '\nSetup completed. Detailed log: %s\n' "$CSD_LOG_FILE"
    printf 'After an environment restart run: cloudshell-desktop start --port %s\n' "$(cfg_get PORT)"
    return "$EX_OK"
}

cmd_logs() {
    printf '%s\n' "--- Setup log: $CSD_LOG_FILE ---"
    service_tail_log "$CSD_LOG_FILE" 60
    printf '\n%s\n' "--- Selkies session log: $CSD_STATE_DIR/selkies.log ---"
    service_tail_log "$CSD_STATE_DIR/selkies.log" 80
    printf '\n%s\n' "--- VNC session log: $CSD_STATE_DIR/vnc.log ---"
    service_tail_log "$CSD_STATE_DIR/vnc.log" 80
}

cmd_version() {
    printf '%s %s\n' "$CSD_APP_NAME" "$CSD_VERSION"
    printf 'Author: %s\n' "$CSD_AUTHOR"
    printf 'License: MIT\n'
    printf 'Repository: %s\n' "$CSD_REPOSITORY_URL"
    printf 'Location: %s\n' "$CSD_ROOT"
}

cmd_update() {
    local script="$CSD_ROOT/install.sh"
    [[ -f "$script" ]] || {
        log_error "installer not found: $script"
        return "$EX_ERROR"
    }
    exec bash "$script" --update
}

cmd_uninstall() {
    local script="$CSD_ROOT/uninstall.sh"
    [[ -f "$script" ]] || {
        log_error "uninstaller not found: $script"
        return "$EX_ERROR"
    }
    exec bash "$script"
}
