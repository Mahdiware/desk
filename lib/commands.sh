#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# commands.sh - top-level command implementations.

# shellcheck shell=bash
# shellcheck disable=SC2034

if [[ -n "${DESK_COMMANDS_LOADED:-}" ]]; then return 0; fi
DESK_COMMANDS_LOADED=1

: "${DESK_DO_START:=1}"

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
    (( DESK_DO_START )) && total=$(( total + 1 ))
    DESK_LOG_TOTAL="$total"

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

    if (( DESK_DO_START )); then
        run_step "Starting desktop session" session_start || return $?
    fi

    pkg_clean
    progress_clear
    printf '\nSetup completed. Detailed log: %s\n' "$DESK_LOG_FILE"
    # All selected ports and the resolution are saved in the config file, so a
    # plain `start` after an environment restart restores the same listeners.
    printf 'After an environment restart run: desk start\n'
    return "$EX_OK"
}

# Show or change the configured VNC display geometry. Applying a change to a
# live session requires recreating Xvfb, so the session is restarted; the
# configured value is persisted before the restart.
cmd_resolution() {
    local value="${1:-}" backend active=0
    if [[ -z "$value" ]]; then
        printf 'Configured resolution: %s\n' "$(cfg_get RESOLUTION)"
        backend="$(cfg_get REMOTE)"
        if { [[ "$backend" == vnc || "$backend" == novnc ]]; } \
            && vnc_common_session_active; then
            printf 'Active resolution:     %s\n' "$(vnc_common_active_resolution)"
        else
            printf 'Active resolution:     none (no active VNC session)\n'
        fi
        return 0
    fi
    (( $# == 1 )) || { log_error "usage: resolution [WxH]"; return "$EX_USAGE"; }
    if ! validate_resolution "$value"; then
        log_error "invalid resolution: $value (expected WxH; width 640-7680, height 360-4320)"
        return "$EX_CONFIG"
    fi

    backend="$(cfg_get REMOTE)"
    if { [[ "$backend" == vnc || "$backend" == novnc ]]; } \
        && vnc_common_session_active; then
        active=1
        log_info "restarting the active VNC session to apply resolution $value"
        session_stop || return $?
    fi
    cfg_set RESOLUTION "$value" || return "$EX_CONFIG"
    cfg_save || return "$EX_CONFIG"
    log_success "resolution set to $value (persisted in $DESK_CONFIG_FILE)"
    if (( active )); then
        session_start || return $?
    elif [[ "$backend" == selkies ]]; then
        log_info "Selkies uses this resolution only when SELKIES_FIXED_RESOLUTION=true (currently $(cfg_get SELKIES_FIXED_RESOLUTION))"
    fi
    return 0
}

cmd_logs() {
    printf '%s\n' "--- Setup log: $DESK_LOG_FILE ---"
    service_tail_log "$DESK_LOG_FILE" 60
    printf '\n%s\n' "--- Selkies session log: $DESK_STATE_DIR/selkies.log ---"
    service_tail_log "$DESK_STATE_DIR/selkies.log" 80
    printf '\n%s\n' "--- VNC session log: $DESK_STATE_DIR/vnc.log ---"
    service_tail_log "$DESK_STATE_DIR/vnc.log" 80
    printf '\n%s\n' "--- VNC clipboard helper log: $DESK_STATE_DIR/vnc-clipboard.log ---"
    service_tail_log "$DESK_STATE_DIR/vnc-clipboard.log" 40
}

cmd_version() {
    printf '%s %s\n' "$DESK_APP_NAME" "$DESK_VERSION"
    printf 'Author: %s\n' "$DESK_AUTHOR"
    printf 'License: MIT\n'
    printf 'Repository: %s\n' "$DESK_REPOSITORY_URL"
    printf 'Location: %s\n' "$DESK_ROOT"
}

cmd_update() {
    local script="$DESK_ROOT/install.sh"
    [[ -f "$script" ]] || {
        log_error "installer not found: $script"
        return "$EX_ERROR"
    }
    exec bash "$script" --update
}

cmd_uninstall() {
    local script="$DESK_ROOT/uninstall.sh"
    [[ -f "$script" ]] || {
        log_error "uninstaller not found: $script"
        return "$EX_ERROR"
    }
    exec bash "$script"
}
