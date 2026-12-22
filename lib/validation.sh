#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# validation.sh - pure input validators. No side effects, no logging.

# shellcheck shell=bash

if [[ -n "${DESK_VALIDATION_LOADED:-}" ]]; then return 0; fi
DESK_VALIDATION_LOADED=1

# All numeric checks use 10# to avoid bash interpreting leading zeros as octal.

validate_port() {
    [[ "$1" =~ ^[0-9]{2,5}$ ]] && (( 10#$1 >= 1024 && 10#$1 <= 65535 ))
}

validate_fps() {
    [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 8 && 10#$1 <= 60 ))
}

validate_bitrate() {
    [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 100 && 10#$1 <= 1000000 ))
}

# Common Xvfb/VNC screen sizes plus any in-range geometry. The upper bounds
# stay within what Xvfb can realistically allocate in a cloud container.
validate_resolution() {
    [[ "$1" =~ ^([0-9]{2,5})x([0-9]{2,5})$ ]] || return 1
    local width="${BASH_REMATCH[1]}" height="${BASH_REMATCH[2]}"
    (( 10#$width >= 640 && 10#$width <= 7680 \
       && 10#$height >= 360 && 10#$height <= 4320 ))
}

validate_display() {
    [[ "$1" =~ ^:[0-9]{1,3}(\.[0-9])?$ ]]
}

validate_color_depth() {
    case "$1" in
        8|15|16|24|32) return 0 ;;
        *) return 1 ;;
    esac
}

validate_identifier() {
    [[ "$1" =~ ^[A-Za-z][A-Za-z0-9_-]{0,63}$ ]]
}

validate_sha256() {
    [[ "$1" =~ ^[0-9a-fA-F]{64}$ ]]
}

validate_repo() {
    [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]
}

validate_url() {
    [[ "$1" =~ ^https://[^[:space:]]+$ || "$1" =~ ^http://[^[:space:]]+$ ]]
}

validate_encoding() {
    case "${1,,}" in
        auto|software|hw|hardware|none) return 0 ;;
        *) return 1 ;;
    esac
}

validate_csv_identifiers() {
    local item
    local -a items=()
    IFS=',' read -r -a items <<<"$1"
    (( ${#items[@]} > 0 )) || return 1
    for item in "${items[@]}"; do
        validate_identifier "$item" || return 1
    done
    return 0
}

validate_preset() {
    case "$1" in
        low-bandwidth|balanced|high-quality) return 0 ;;
        *) return 1 ;;
    esac
}

validate_checksum_policy() {
    case "$1" in
        auto|require) return 0 ;;
        *) return 1 ;;
    esac
}

validate_config_key() {
    [[ "$1" =~ ^[A-Z][A-Z0-9_]*$ ]]
}

# Validate one effective config key/value pair.
validate_config_value() {
    local key="$1" value="$2"
    case "$key" in
        DESKTOP|REMOTE|THEME|ENCODING)
            [[ -n "$value" || "$key" == THEME ]]
            ;;
        PORT)
            validate_port "$value"
            ;;
        FPS)
            validate_fps "$value"
            ;;
        BITRATE)
            validate_bitrate "$value"
            ;;
        RESOLUTION)
            validate_resolution "$value"
            ;;
        COLOR_DEPTH)
            validate_color_depth "$value"
            ;;
        VNC_DISPLAY)
            validate_display "$value"
            ;;
        VNC_PORT)
            validate_port "$value"
            ;;
        VNC_BIND)
            [[ "$value" == "127.0.0.1" || "$value" == "0.0.0.0" || "$value" == "::1" ]]
            ;;
        VNC_AUTH)
            case "$value" in password|none) return 0 ;; *) return 1 ;; esac
            ;;
        VNC_WEB|VNC_CLIPBOARD)
            case "$value" in true|false) return 0 ;; *) return 1 ;; esac
            ;;
        SCROLL_INTERVAL_MS)
            [[ "$value" =~ ^[0-9]+$ ]] && (( 10#$value <= 250 ))
            ;;
        SELKIES_AUTH)
            case "$value" in basic|none) return 0 ;; *) return 1 ;; esac
            ;;
        SELKIES_PUBLIC|SELKIES_FIXED_RESOLUTION)
            case "$value" in true|false) return 0 ;; *) return 1 ;; esac
            ;;
        PRESET)
            validate_preset "$value"
            ;;
        CHECKSUM_POLICY)
            validate_checksum_policy "$value"
            ;;
        APP_SANDBOX)
            case "$value" in auto|always|never) return 0 ;; *) return 1 ;; esac
            ;;
        ALLOW_POST_INSTALL_HOOKS)
            case "$value" in true|false) return 0 ;; *) return 1 ;; esac
            ;;
        OPENBOX_PANEL)
            case "$value" in true|false) return 0 ;; *) return 1 ;; esac
            ;;
        ORIGIN|EXTRA_PACKAGES|APPLICATIONS|TIMEZONE|OPENBOX_EXTRA_PACKAGES)
            # An empty app list is valid (e.g. --no-chrome --no-opencode).
            [[ -n "$value" || "$key" == ORIGIN || "$key" == EXTRA_PACKAGES \
               || "$key" == APPLICATIONS ]]
            ;;
        *)
            # Unknown keys are rejected at parse time, never here.
            return 1
            ;;
    esac
}
