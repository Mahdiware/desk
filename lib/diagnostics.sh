#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# diagnostics.sh - `doctor` command. Read-only inspection of the environment.

# shellcheck shell=bash

if [[ -n "${CSD_DIAGNOSTICS_LOADED:-}" ]]; then return 0; fi
CSD_DIAGNOSTICS_LOADED=1

doctor_check_command() {
    local label="$1" cmd="$2"
    printf '  %-24s %s\n' "$label" "$(command -v "$cmd" 2>/dev/null || printf 'missing')"
}

cmd_doctor() {
    printf '================ Cloud Shell Desktop Doctor ================\n'
    printf 'Version: %s\n\n' "$CSD_VERSION"
    platform_summary
    printf '\nConfiguration\n'
    printf '  File:              %s\n' "$CSD_CONFIG_FILE"
    printf '  Desktop:           %s\n' "$(cfg_get DESKTOP)"
    printf '  Remote backend:    %s\n' "$(cfg_get REMOTE)"
    printf '  Port:              %s\n' "$(cfg_get PORT)"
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

    printf '\nSessions\n'
    printf '  Selkies: %s\n' \
        "$(service_status "$CSD_STATE_DIR/selkies.pgid" selkies 2>/dev/null || true)"
    printf '  VNC:     %s\n' \
        "$(service_status "$CSD_STATE_DIR/vnc.pgid" vnc 2>/dev/null || true)"

    printf '\nListening on port %s\n' "$(cfg_get PORT)"
    port_detail "$(cfg_get PORT)"

    printf '\nLogs\n'
    printf '  Setup:   %s (%s lines)\n' "$CSD_LOG_FILE" \
        "$(wc -l <"$CSD_LOG_FILE" 2>/dev/null || printf 0)"
    printf '  Selkies: %s\n' "$CSD_STATE_DIR/selkies.log"
    printf '  VNC:     %s\n' "$CSD_STATE_DIR/vnc.log"

    printf '\nRecorded package installs\n'
    if [[ -s "$CSD_INSTALLED_LOG" ]]; then
        tail -n 10 "$CSD_INSTALLED_LOG"
    else
        printf '  (none yet)\n'
    fi

    printf '\nComponent catalog\n'
    local type id _desc file
    while IFS=: read -r type id _desc; do
        [[ "$type" =~ ^[[:space:]]*(#|$) ]] && continue
        case "$type" in
            desktop)  file="$CSD_ROOT/modules/desktops/$id.sh" ;;
            remote)   file="$CSD_ROOT/modules/remote/$id.sh" ;;
            application) file="$CSD_ROOT/modules/applications/$id.sh" ;;
            theme)    file="$CSD_ROOT/modules/themes/$id.sh" ;;
            *)        file="" ;;
        esac
        printf '  %-12s %-14s %s\n' "$type" "$id" \
            "$([[ -n "$file" && -f "$file" ]] && printf ok || printf 'module missing')"
    done <"$CSD_ROOT/config/components.conf"
    printf '============================================================\n'
}
