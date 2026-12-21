#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# diagnostics.sh - `doctor` command. Read-only inspection of the environment.

# shellcheck shell=bash

if [[ -n "${DESK_DIAGNOSTICS_LOADED:-}" ]]; then return 0; fi
DESK_DIAGNOSTICS_LOADED=1

doctor_check_command() {
    local label="$1" cmd="$2"
    printf '  %-24s %s\n' "$label" "$(command -v "$cmd" 2>/dev/null || printf 'missing')"
}

cmd_doctor() {
    local backend vnc_port web_port pgid="" active display
    printf '================ Desk Doctor ================\n'
    printf 'Version: %s\n\n' "$DESK_VERSION"
    platform_summary
    backend="$(cfg_get REMOTE)"
    vnc_port="$(cfg_get VNC_PORT)"
    web_port="$(cfg_get PORT)"
    display="$(cfg_get VNC_DISPLAY)"
    display="${display#:}"
    display="${display%%.*}"
    printf '\nConfiguration\n'
    printf '  File:              %s\n' "$DESK_CONFIG_FILE"
    printf '  Desktop:           %s\n' "$(cfg_get DESKTOP)"
    printf '  Remote backend:    %s\n' "$backend"
    printf '  Remote mode:       %s\n' "$backend"
    printf '  Port (primary):    %s\n' "$web_port"
    printf '  VNC port:          %s\n' "$vnc_port"
    printf '  Web port:          %s\n' \
        "$(if [[ "$backend" == novnc ]]; then printf '%s' "$web_port"; else printf 'unused (VNC-only mode)'; fi)"
    printf '  Resolution:        %s\n' "$(cfg_get RESOLUTION)"
    printf '  Color depth:       %s\n' "$(cfg_get COLOR_DEPTH)"
    printf '  VNC auth:          %s\n' "$(cfg_get VNC_AUTH)"
    printf '  Valid:             %s\n' "$(cfg_validate_all >/dev/null 2>&1 && printf yes || printf no)"

    printf '\nCommands\n'
    doctor_check_command "Selkies" selkies
    doctor_check_command "Xvfb" Xvfb
    doctor_check_command "x11vnc" x11vnc
    doctor_check_command "websockify" websockify
    doctor_check_command "XFCE session" xfce4-session
    doctor_check_command "Openbox session" openbox-session
    doctor_check_command "Thunar" thunar
    doctor_check_command "Chrome" google-chrome-stable
    doctor_check_command "curl" curl
    doctor_check_command "ss" ss
    doctor_check_command "python3" python3

    printf '\nSystem bus socket: %s\n' \
        "$([[ -S /run/dbus/system_bus_socket ]] && printf available || printf missing)"

    printf '\nProcesses and listeners (verified)\n'
    if [[ "$backend" == selkies ]]; then
        printf '  Selkies group:     %s\n' \
            "$(service_status "$SELKIES_PGID_FILE" selkies 2>/dev/null || true)"
        printf '  Port %s HTTP:       %s\n' "$web_port" "$(http_status "$web_port")"
        port_detail "$web_port"
    else
        if pgid="$(read_pgid "$VNC_PGID_FILE")" && pgroup_matches "$pgid" vnc; then
            printf '  VNC group:         running (PGID %s)\n' "$pgid"
        else
            printf '  VNC group:         stopped (no valid session group)\n'
            pgid=""
        fi
        printf '  VNC port %s:       %s\n' "$vnc_port" \
            "$([[ -n "$pgid" ]] && vnc_common_listener_owned "$vnc_port" "$pgid" \
                && printf 'verified listening by session' || printf 'not listening by this session')"
        port_detail "$vnc_port"
        if [[ "$backend" == novnc ]]; then
            printf '  Web port %s:       %s\n' "$web_port" \
                "$([[ -n "$pgid" ]] && vnc_common_listener_owned "$web_port" "$pgid" \
                    && printf 'verified listening by session' || printf 'not listening by this session')"
            port_detail "$web_port"
            printf '  Web HTTP status:   %s\n' "$(http_status "$web_port")"
        else
            printf '  Web listener:      disabled (VNC-only mode)\n'
        fi
        active="$(vnc_common_active_resolution)"
        printf '  Active display:    %s\n' \
            "${active:-unverified (configured $(cfg_get RESOLUTION))}"
        printf '  X socket:          %s\n' \
            "$([[ -S "/tmp/.X11-unix/X${display}" ]] && printf 'present' || printf 'missing')"
    fi

    printf '\nOpenCode Desktop\n'
    printf '  Status:            %s\n' "$(app_installed_label opencode)"
    printf '  dpkg version:      %s\n' \
        "$(opencode_installed_version 2>/dev/null || printf 'not installed')"
    printf '  Executable:        %s\n' \
        "$(opencode_find_binary 2>/dev/null || printf 'missing')"
    printf '  Desktop assets:    %s\n' \
        "$([[ -e /opt/OpenCode/ai.opencode ]] && printf present || printf missing)"
    printf '  Desktop launcher:  %s\n' \
        "$(opencode_desktop_entry_ok && printf ok || printf missing)"

    printf '\nLogs\n'
    printf '  Setup:   %s (%s lines)\n' "$DESK_LOG_FILE" \
        "$(wc -l <"$DESK_LOG_FILE" 2>/dev/null || printf 0)"
    printf '  Selkies: %s\n' "$DESK_STATE_DIR/selkies.log"
    printf '  VNC:     %s\n' "$DESK_STATE_DIR/vnc.log"

    printf '\nRecorded package installs\n'
    if [[ -s "$DESK_INSTALLED_LOG" ]]; then
        tail -n 10 "$DESK_INSTALLED_LOG"
    else
        printf '  (none yet)\n'
    fi

    printf '\nComponent catalog\n'
    local type id _desc file
    while IFS=: read -r type id _desc; do
        [[ "$type" =~ ^[[:space:]]*(#|$) ]] && continue
        case "$type" in
            desktop)  file="$DESK_ROOT/modules/desktops/$id.sh" ;;
            remote)   file="$DESK_ROOT/modules/remote/$id.sh" ;;
            application) file="$DESK_ROOT/modules/applications/$id.sh" ;;
            theme)    file="$DESK_ROOT/modules/themes/$id.sh" ;;
            *)        file="" ;;
        esac
        printf '  %-12s %-14s %s\n' "$type" "$id" \
            "$([[ -n "$file" && -f "$file" ]] && printf ok || printf 'module missing')"
    done <"$DESK_ROOT/config/components.conf"
    printf '============================================================\n'
}
