#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# remote.sh - remote-access backend registry and `remote` subcommands.
#
# Each backend owns its own install, configuration and lifecycle logic:
#   remote_<id>_description, _check, _install, _configure,
#   remote_<id>_validate_config, _start, _stop, _status, _url

# shellcheck shell=bash

if [[ -n "${DESK_REMOTE_LOADED:-}" ]]; then return 0; fi
DESK_REMOTE_LOADED=1

declare -ga DESK_REMOTE_IDS=()

remotes_init() {
    local file id fn
    DESK_REMOTE_IDS=()
    shopt -s nullglob
    for file in "$DESK_ROOT"/modules/remote/*.sh; do
        id="$(basename "$file" .sh)"
        validate_identifier "$id" || {
            log_error "invalid remote provider filename: $(basename "$file")"
            return 1
        }
        # shellcheck disable=SC1090
        source "$file"
        for fn in description check install configure validate_config start stop status url; do
            if ! declare -F "remote_${id}_${fn}" >/dev/null; then
                log_error "remote backend $id is missing remote_${id}_${fn}()"
                return 1
            fi
        done
        DESK_REMOTE_IDS+=("$id")
    done
    shopt -u nullglob
    (( ${#DESK_REMOTE_IDS[@]} > 0 )) || {
        log_error "no remote backends found"
        return 1
    }
}

remote_is_supported() {
    local want="$1" id
    for id in "${DESK_REMOTE_IDS[@]}"; do
        [[ "$id" == "$want" ]] && return 0
    done
    return 1
}

remote_require() {
    local name="$1"
    remote_is_supported "$name" || {
        log_error "unknown remote backend: $name (available: ${DESK_REMOTE_IDS[*]})"
        return "$EX_USAGE"
    }
}

remote_list() {
    local id state
    printf '%-12s %-14s %s\n' "BACKEND" "STATE" "DESCRIPTION"
    for id in "${DESK_REMOTE_IDS[@]}"; do
        if "remote_${id}_check" >/dev/null 2>&1; then
            state="installed"
        else
            state="not installed"
        fi
        printf '%-12s %-14s %s\n' "$id" "$state" "$("remote_${id}_description")"
    done
}

remote_install() {
    local name="$1"
    remote_require "$name" || return $?
    "remote_${name}_install"
}

remote_validate() {
    local name="$1"
    remote_require "$name" || return $?
    "remote_${name}_validate_config"
}

remote_dispatch() {
    local action="$1" name
    name="$(cfg_get REMOTE)"
    remote_require "$name" || return $?
    "remote_${name}_${action}"
}

# Shared interactive prompt; each backend chooses its own relevant keys.
remote_configure_keys() {
    local name="$1" keys="$2" key current answer
    if (( DESK_NONINTERACTIVE )); then
        log_error "remote configure is interactive; use 'config set KEY VALUE' in automation"
        return "$EX_USAGE"
    fi
    printf 'Configuring remote backend: %s\n' "$name"
    for key in $keys; do
        current="$(cfg_get "$key")"
        printf '%s [%s]: ' "$key" "$current"
        answer=""
        IFS= read -r answer || true
        [[ -n "$answer" ]] && cfg_set "$key" "$answer"
    done
    cfg_save
    "remote_${name}_validate_config"
}

remote_configure_interactive() {
    local name
    name="$(cfg_get REMOTE)"
    remote_require "$name" || return $?
    "remote_${name}_configure"
}

cmd_remote() {
    local sub="${1:-list}"
    (( $# )) && shift
    case "$sub" in
        list) remote_list ;;
        install)
            (( $# == 1 )) || { log_error "usage: remote install <backend>"; return "$EX_USAGE"; }
            remote_install "${1,,}"
            ;;
        select)
            (( $# == 1 )) || { log_error "usage: remote select <backend>"; return "$EX_USAGE"; }
            local name="${1,,}" web="false"
            remote_require "$name" || return $?
            if [[ "$name" == novnc ]]; then
                web="true"
                if [[ "$(cfg_get VNC_PORT)" == "$(cfg_get PORT)" ]]; then
                    log_error "VNC_PORT and PORT are both $(cfg_get VNC_PORT)"
                    log_error "set distinct ports: config set VNC_PORT=5901 and config set PORT=6077"
                    return "$EX_CONFIG"
                fi
            fi
            # Stop any active session of the previous backend. Otherwise the
            # old listener would remain while config points at a new backend.
            desk_stop_active_session
            cfg_set REMOTE "$name" || return $?
            # Selecting the mode also fixes web behaviour: vnc never starts
            # noVNC, novnc always does.
            if [[ "$name" == vnc || "$name" == novnc ]]; then
                cfg_set VNC_WEB "$web" || return $?
            fi
            cfg_save || return $?
            log_success "default remote backend: $name"
            ;;
        configure)
            remote_configure_interactive
            ;;
        test) remote_test_one "${1:-}" ;;
        url)
            remote_dispatch url
            ;;
        validate)
            remote_validate "$(cfg_get REMOTE)"
            ;;
        *)
            log_error "unknown remote subcommand: $sub (use list|install|select|configure|url|validate|test)"
            return "$EX_USAGE"
            ;;
    esac
}
