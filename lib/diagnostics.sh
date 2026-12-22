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

# Read-only VNC clipboard diagnostics. Reports verified state plus actionable
# remediation instead of merely noting that the VNC port is listening.
doctor_vnc_clipboard() {
    local display pgid="" conflicts helper_pid mech supported=false
    display="$(cfg_get VNC_DISPLAY)"
    vnc_common_clipboard_supported && supported=true
    printf '\nVNC clipboard\n'
    printf '  Configuration:     %s\n' \
        "$(if is_true "$(cfg_get VNC_CLIPBOARD)"; then \
            printf 'enabled (CLIPBOARD only, native VNC cut text)'; \
        else printf 'disabled (VNC_CLIPBOARD=false; legacy x11vnc selections)'; fi)"
    printf '  x11vnc version:    %s\n' \
        "$(x11vnc -version 2>/dev/null || printf 'not installed')"
    printf '  Capabilities:      %s\n' \
        "$(if [[ "$supported" == true ]]; then \
            printf 'native ClientCutText/ServerCutText, -noprimary/-nosetprimary, X11VNC_AVOID_WINDOWS, CUT_BUFFER0 connect announcement'; \
        else printf 'incomplete (needs x11vnc 0.9.x, -noprimary/-nosetprimary, python3-xlib and %s)' "$VNC_CLIPBOARD_HELPER"; fi)"

    local -a available=()
    command -v xclip >/dev/null 2>&1 && available+=("xclip")
    command -v xsel >/dev/null 2>&1 && available+=("xsel")
    python3 -c 'import Xlib' >/dev/null 2>&1 && available+=("python3-xlib")
    command -v xprop >/dev/null 2>&1 && available+=("xprop")
    mech="X11 CLIPBOARD/PRIMARY, CUT_BUFFER0 (${available[*]:-no X11 clipboard utilities})"
    printf '  X11 mechanisms:    %s\n' "$mech"

    local x_ok=false
    if [[ -S "/tmp/.X11-unix/X${display#:}" ]]; then
        if command -v xrandr >/dev/null 2>&1; then
            DISPLAY="$display" xrandr >/dev/null 2>&1 && x_ok=true
        else
            x_ok=true  # socket exists; xrandr is not installed to verify further
        fi
    fi
    if [[ "$x_ok" == true ]]; then
        printf '  X display:         %s (accessible)\n' "$display"
    else
        printf '  X display:         %s (NOT accessible)\n' "$display"
        printf '  Action:            start Desk or check %s and /tmp/.X11-unix\n' "$VNC_LOG_FILE"
    fi

    conflicts="$(vnc_common_clipboard_conflicts)"
    if [[ -n "$conflicts" ]]; then
        printf '  Conflicts:         detected\n'
        while IFS= read -r conflict; do
            [[ -n "$conflict" ]] && printf '    - %s\n' "$conflict"
        done <<<"$conflicts"
        printf '  Action:            disable other clipboard managers; Desk/x11vnc must own CLIPBOARD\n'
    else
        printf '  Conflicts:         none\n'
    fi

    if ! is_true "$(cfg_get VNC_CLIPBOARD)"; then
        printf '  Integration:       disabled (set VNC_CLIPBOARD=true for bidirectional clipboard)\n'
        return 0
    fi
    if [[ "$supported" != true ]]; then
        printf '  Integration:       unsupported\n'
        printf '  Action:            install x11vnc 0.9.x and python3-xlib, or set VNC_CLIPBOARD=false\n'
        return 0
    fi
    if ! pgid="$(read_pgid "$VNC_PGID_FILE")" || ! pgroup_matches "$pgid" vnc; then
        printf '  Integration:       stopped (no active VNC session)\n'
        return 0
    fi
    if grep -q 'created selwin:' "$VNC_LOG_FILE" 2>/dev/null; then
        printf '  x11vnc selwin:     ready\n'
    else
        printf '  x11vnc selwin:     NOT ready\n'
        printf '  Action:            check %s (selwin creation is required for X11 selection ownership)\n' "$VNC_LOG_FILE"
    fi
    helper_pid="$(cat "$VNC_CLIPBOARD_PID_FILE" 2>/dev/null || true)"
    if vnc_common_clipboard_ready; then
        printf '  Announcer:         running (PID %s)\n' "$helper_pid"
        printf '  Announcer log:     %s\n' "$VNC_CLIPBOARD_LOG_FILE"
    else
        printf '  Announcer:         NOT running (expected PID %s in PGID %s)\n' \
            "${helper_pid:-none}" "$pgid"
        printf '  Action:            inspect %s, then restart with desk restart\n' \
            "$VNC_CLIPBOARD_LOG_FILE"
    fi
    if grep -qi 'announcement failed\|initialization failed' "$VNC_CLIPBOARD_LOG_FILE" 2>/dev/null; then
        printf '  Warning:           clipboard announcements failed; see %s\n' "$VNC_CLIPBOARD_LOG_FILE"
    fi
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
    printf '  VNC clipboard:     %s\n' "$(cfg_get VNC_CLIPBOARD)"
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
        doctor_vnc_clipboard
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
    printf '  Clipboard: %s\n' "$DESK_STATE_DIR/vnc-clipboard.log"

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
