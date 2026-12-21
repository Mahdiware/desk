#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# config.sh - configuration store.
#
# Configuration is a strict KEY=VALUE file. It is parsed, never sourced as
# shell code. Every value is validated before it reaches the rest of the
# application. Defaults live in config/defaults.conf; user values override.

# shellcheck shell=bash

if [[ -n "${DESK_CONFIG_LOADED:-}" ]]; then return 0; fi
DESK_CONFIG_LOADED=1

declare -ga DESK_KNOWN_KEYS=()
declare -gA DESK_CFG=()

# Read the key catalog from defaults.conf so there is a single source of truth.
config_init_keys() {
    local file="$DESK_ROOT/config/defaults.conf" line key
    [[ -f "$file" ]] || die "$EX_CONFIG" "missing defaults.conf"
    DESK_KNOWN_KEYS=()
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        [[ -z "${line//[[:space:]]/}" ]] && continue
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        validate_config_key "$key" || die "$EX_CONFIG" "invalid key in defaults.conf: $key"
        DESK_KNOWN_KEYS+=("$key")
    done <"$file"
}

config_key_known() {
    local key="$1" k
    for k in "${DESK_KNOWN_KEYS[@]}"; do
        [[ "$k" == "$key" ]] && return 0
    done
    return 1
}

# Parse a KEY=VALUE file into a nameref associative array.
# Rejects shell-looking lines, duplicate keys, and unknown keys.
cfg_parse_file() {
    local file="$1"
    local -n dest="$2"
    local line key value lineno=0
    dest=()
    [[ -f "$file" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        lineno=$(( lineno + 1 ))
        line="${line%$'\r'}"
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        if [[ "$line" != *=* ]]; then
            log_error "config parse error at $file:$lineno (expected KEY=VALUE)"
            return 1
        fi
        key="${line%%=*}"
        value="${line#*=}"
        [[ "$key" =~ ^[A-Z][A-Z0-9_]*$ ]] || {
            log_error "config parse error at $file:$lineno (invalid key: $key)"
            return 1
        }
        config_key_known "$key" || {
            log_error "config parse error at $file:$lineno (unknown key: $key)"
            return 1
        }
        [[ -z "${dest[$key]+x}" ]] || {
            log_error "config parse error at $file:$lineno (duplicate key: $key)"
            return 1
        }
        validate_config_value "$key" "$value" || {
            log_error "config parse error at $file:$lineno (invalid value for $key: $value)"
            return 1
        }
        dest["$key"]="$value"
    done <"$file"
    return 0
}

# Apply a named preset to the in-memory config.
preset_apply() {
    local name="$1" file="$DESK_ROOT/config/presets.conf"
    local line section="" key value found=0
    validate_preset "$name" || {
        log_error "unknown preset: $name (expected low-bandwidth, balanced, high-quality)"
        return 1
    }
    [[ -f "$file" ]] || die "$EX_CONFIG" "missing presets.conf"
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        if [[ "$line" =~ ^\[([a-z-]+)\]$ ]]; then
            section="${BASH_REMATCH[1]}"
            continue
        fi
        [[ "$section" == "$name" ]] || continue
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        value="${line#*=}"
        config_key_known "$key" || continue
        validate_config_value "$key" "$value" || {
            log_error "invalid preset value: $name/$key=$value"
            return 1
        }
        DESK_CFG["$key"]="$value"
        found=1
    done <"$file"
    (( found )) || {
        log_error "preset not found in presets.conf: $name"
        return 1
    }
    return 0
}

cfg_load() {
    config_init_keys
    local -A defaults=() user=()
    cfg_parse_file "$DESK_ROOT/config/defaults.conf" defaults || return 1
    cfg_parse_file "$DESK_CONFIG_FILE" user || return 1

    DESK_CFG=()
    local key
    for key in "${DESK_KNOWN_KEYS[@]}"; do
        DESK_CFG["$key"]="${defaults[$key]:-}"
    done

    # Presets are a convenience layer; explicit user values always win.
    if [[ -n "${user[PRESET]:-}" ]]; then
        preset_apply "${user[PRESET]}" || return 1
    fi
    for key in "${!user[@]}"; do
        DESK_CFG["$key"]="${user[$key]}"
    done
    cfg_validate_all
}

cfg_validate_all() {
    local key rc=0
    for key in "${DESK_KNOWN_KEYS[@]}"; do
        if ! validate_config_value "$key" "${DESK_CFG[$key]:-}"; then
            log_error "invalid configuration: $key=${DESK_CFG[$key]:-}"
            rc=1
        fi
    done
    return "$rc"
}

cfg_get() {
    local key="$1"
    config_key_known "$key" || return 1
    printf '%s\n' "${DESK_CFG[$key]:-}"
}

# Set a value in memory only. Call cfg_save() to persist.
cfg_set() {
    local key="$1" value="$2"
    config_key_known "$key" || {
        log_error "unknown config key: $key"
        return 1
    }
    validate_config_value "$key" "$value" || {
        log_error "invalid value for $key: $value"
        return 1
    }
    DESK_CFG["$key"]="$value"
}

cfg_save() {
    local dir="${DESK_CONFIG_FILE%/*}" key tmp
    private_dir "$dir"
    cfg_validate_all || return 1
    tmp="$(mktemp "${dir}/.desk.conf.XXXXXX")"
    {
        printf '# Desk user configuration (KEY=VALUE; not shell code)\n'
        printf '# Managed by desk config. Edit with: config edit\n'
        for key in "${DESK_KNOWN_KEYS[@]}"; do
            printf '%s=%s\n' "$key" "${DESK_CFG[$key]:-}"
        done
    } >"$tmp"
    chmod 600 "$tmp"
    mv -f "$tmp" "$DESK_CONFIG_FILE"
    log_debug "wrote configuration to $DESK_CONFIG_FILE"
}

cfg_show() {
    local key
    printf '# config file: %s\n' "$DESK_CONFIG_FILE"
    for key in "${DESK_KNOWN_KEYS[@]}"; do
        printf '%s=%s\n' "$key" "${DESK_CFG[$key]:-}"
    done
}

cfg_reset() {
    local backup="" key
    if [[ -f "$DESK_CONFIG_FILE" ]]; then
        backup="${DESK_CONFIG_FILE}.bak.$(date +%Y%m%d%H%M%S)"
        cp -p "$DESK_CONFIG_FILE" "$backup"
        log_info "previous configuration saved to $backup"
    fi
    # Rebuild from defaults only. Calling cfg_load() here would re-read the
    # very file we are resetting and leave the old values in place.
    local -A defaults=()
    config_init_keys
    cfg_parse_file "$DESK_ROOT/config/defaults.conf" defaults || return 1
    DESK_CFG=()
    for key in "${DESK_KNOWN_KEYS[@]}"; do
        DESK_CFG["$key"]="${defaults[$key]:-}"
    done
    if [[ -n "${DESK_CFG[PRESET]:-}" ]]; then
        preset_apply "${DESK_CFG[PRESET]}" || return 1
    fi
    cfg_validate_all || return 1
    cfg_save
    log_success "configuration reset to defaults (previous copy: $backup)"
}

cfg_edit() {
    local editor="${EDITOR:-}" tmp rc=0
    if (( DESK_NONINTERACTIVE )); then
        log_error "config edit requires a terminal (use 'config set KEY VALUE' instead)"
        return "$EX_USAGE"
    fi
    if [[ -z "$editor" ]]; then
        for editor in nano vi; do
            command -v "$editor" >/dev/null 2>&1 && break
        done
    fi
    command -v "$editor" >/dev/null 2>&1 || {
        log_error "no editor found (set \$EDITOR)"
        return 1
    }
    private_dir "${DESK_CONFIG_FILE%/*}"
    tmp="$(mktemp "${DESK_CONFIG_FILE}.XXXXXX")"
    cp "$DESK_CONFIG_FILE" "$tmp" 2>/dev/null || cfg_show >"$tmp"
    if ! "$editor" "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    if ! cfg_parse_file "$tmp" DESK_CFG; then
        log_error "edited configuration is invalid; original left unchanged"
        rm -f "$tmp"
        return "$EX_CONFIG"
    fi
    if ! cfg_validate_all; then
        log_error "edited configuration failed validation; original left unchanged"
        rm -f "$tmp"
        return "$EX_CONFIG"
    fi
    mv -f "$tmp" "$DESK_CONFIG_FILE"
    chmod 600 "$DESK_CONFIG_FILE"
    log_success "configuration updated"
    return "$rc"
}

# Used by `config set`: parse KEY=VALUE or KEY VALUE, persist immediately.
cfg_cli_set() {
    local arg1="${1-}" arg2="${2-}" key value
    [[ -n "$arg1" ]] || {
        log_error "config set requires KEY=VALUE or KEY VALUE"
        return "$EX_USAGE"
    }
    if [[ "$arg1" == *=* ]]; then
        key="${arg1%%=*}"
        value="${arg1#*=}"
    else
        [[ -n "$arg2" ]] || {
            log_error "config set requires KEY=VALUE or KEY VALUE"
            return "$EX_USAGE"
        }
        key="$arg1"
        value="$arg2"
    fi
    cfg_set "$key" "$value" || return 1
    cfg_save
    log_success "$key=$value"
}
