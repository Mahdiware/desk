#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# desktops.sh - desktop provider registry and `desktop` subcommands.
#
# A provider is a file modules/desktops/<id>.sh defining:
#   desktop_<id>_description   print a one-line description
#   desktop_<id>_packages OUT  populate a nameref array of APT packages
#   desktop_<id>_session       print the session binary for remote backends
#   desktop_<id>_configure     apply provider-specific user configuration
# Optional: desktop_<id>_check (exit 0 when the desktop is installed).

# shellcheck shell=bash

if [[ -n "${DESK_DESKTOPS_LOADED:-}" ]]; then return 0; fi
DESK_DESKTOPS_LOADED=1

declare -ga DESK_DESKTOP_IDS=()

desktops_init() {
    local file id fn
    DESK_DESKTOP_IDS=()
    shopt -s nullglob
    for file in "$DESK_ROOT"/modules/desktops/*.sh; do
        id="$(basename "$file" .sh)"
        validate_identifier "$id" || {
            log_error "invalid desktop provider filename: $(basename "$file")"
            return 1
        }
        # shellcheck disable=SC1090
        source "$file"
        for fn in description packages session configure; do
            if ! declare -F "desktop_${id}_${fn}" >/dev/null; then
                log_error "desktop provider $id is missing desktop_${id}_${fn}()"
                return 1
            fi
        done
        DESK_DESKTOP_IDS+=("$id")
    done
    shopt -u nullglob
    (( ${#DESK_DESKTOP_IDS[@]} > 0 )) || {
        log_error "no desktop providers found"
        return 1
    }
}

desktop_is_supported() {
    local want="$1" id
    for id in "${DESK_DESKTOP_IDS[@]}"; do
        [[ "$id" == "$want" ]] && return 0
    done
    return 1
}

desktop_require() {
    local name="$1"
    desktop_is_supported "$name" || {
        log_error "unknown desktop: $name (available: ${DESK_DESKTOP_IDS[*]})"
        return "$EX_USAGE"
    }
}

desktop_check() {
    local name="$1" fn binary
    fn="desktop_${name}_check"
    desktop_require "$name" || return $?
    if declare -F "$fn" >/dev/null; then
        "$fn"
        return $?
    fi
    binary="$("desktop_${name}_session")"
    command -v "$binary" >/dev/null 2>&1
}

desktop_install() {
    local name="$1"
    local -a packages=()
    desktop_require "$name" || return $?
    "desktop_${name}_packages" packages
    (( ${#packages[@]} > 0 )) || {
        log_error "desktop provider $name returned no packages"
        return 1
    }
    log_info "installing desktop: $name"
    pkg_install "${packages[@]}"
}

desktop_configure() {
    local name="$1"
    desktop_require "$name" || return $?
    "desktop_${name}_configure"
}

desktop_session_binary() {
    local name="$1"
    desktop_require "$name" || return $?
    "desktop_${name}_session"
}

desktop_list() {
    local id state binary
    printf '%-12s %s\n' "DESKTOP" "DESCRIPTION"
    for id in "${DESK_DESKTOP_IDS[@]}"; do
        if desktop_check "$id" >/dev/null 2>&1; then
            state="installed"
        else
            state="not installed"
        fi
        binary="$("desktop_${id}_session")"
        printf '%-12s %s [%s; session: %s]\n' \
            "$id" "$("desktop_${id}_description")" "$state" "$binary"
    done
}

# Validate a comma-separated selection before any package operation.
desktop_validate_selection() {
    local names="$1" item rc=0
    local -a items=()
    csv_to_array "$names" items
    (( ${#items[@]} > 0 )) || {
        log_error "no desktop selected"
        return 1
    }
    for item in "${items[@]}"; do
        desktop_is_supported "$item" || {
            log_error "unknown desktop: $item"
            rc=1
        }
    done
    return "$rc"
}

cmd_desktop() {
    local sub="${1:-list}"
    (( $# )) && shift
    case "$sub" in
        list)
            desktop_list
            ;;
        install)
            local name
            (( $# > 0 )) || { log_error "usage: desktop install <name[,name...]>"; return "$EX_USAGE"; }
            for name in "${@,,}"; do
                desktop_install "$name" || return $?
            done
            ;;
        select)
            (( $# == 1 )) || { log_error "usage: desktop select <name>"; return "$EX_USAGE"; }
            local name="${1,,}"
            desktop_require "$name" || return $?
            # A running session uses the old desktop; stop it so the change
            # cannot leave a stale or conflicting session behind.
            desk_stop_active_session
            cfg_set DESKTOP "$name" && cfg_save
            log_success "default desktop: $name"
            ;;
        test) desktop_test_one "${1:-}" ;;
        *)
            log_error "unknown desktop subcommand: $sub (use list|install|select|test)"
            return "$EX_USAGE"
            ;;
    esac
}
