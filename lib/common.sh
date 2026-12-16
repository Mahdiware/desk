#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# common.sh - small, dependency-light helpers shared across modules.

# shellcheck shell=bash

if [[ -n "${CSD_COMMON_LOADED:-}" ]]; then return 0; fi
CSD_COMMON_LOADED=1

# True for the common affirmative spellings used in config files and CLI flags.
is_true() {
    case "${1,,}" in
        1|true|yes|on|enabled) return 0 ;;
        *) return 1 ;;
    esac
}

# Split a comma-separated list into a nameref array, trimming whitespace.
csv_to_array() {
    local list="$1"
    local -n out="$2"
    out=()
    local item
    # Do NOT name this local `items`: a nameref resolves to the nearest
    # visible variable of that name, so a caller passing `items` as the output
    # array would otherwise write into this local instead (and see an empty
    # array). Use a deliberately private name.
    local -a __csd_csv_parts=()
    IFS=',' read -r -a __csd_csv_parts <<<"$list"
    for item in "${__csd_csv_parts[@]:-}"; do
        item="${item## }"
        item="${item%% }"
        [[ -n "$item" ]] && out+=("$item")
    done
    return 0
}

# Return success when $2 is present in the comma-separated list $1.
csv_contains() {
    local list="$1" needle="$2" item
    local -a items=()
    IFS=',' read -r -a items <<<"$list"
    for item in "${items[@]:-}"; do
        [[ "${item// /}" == "$needle" ]] && return 0
    done
    return 1
}

# Append unique comma-separated values, preserving first occurrence order.
csv_append_unique() {
    local base="$1" extra="$2" item
    local result="$base"
    local -a parts=()
    csv_to_array "$extra" parts
    for item in "${parts[@]:-}"; do
        csv_contains "$result" "$item" || result="${result:+$result,}$item"
    done
    printf '%s\n' "$result"
}

# Remove an item from a comma-separated list.
csv_remove() {
    local list="$1" remove="$2" item result=""
    local -a items=()
    csv_to_array "$list" items
    for item in "${items[@]:-}"; do
        [[ "$item" == "$remove" ]] && continue
        result="${result:+$result,}$item"
    done
    printf '%s\n' "$result"
}

# Check that every named command is available; report all missing ones.
require_commands() {
    local cmd missing=0
    for cmd in "$@"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            log_error "required command not found: $cmd"
            missing=1
        fi
    done
    return "$missing"
}

# Create a private temporary directory and register its cleanup on EXIT.
# Every directory ever created is tracked, so repeated calls cannot leave an
# earlier directory behind when the global is reassigned.
declare -ga CSD_TMP_DIRS=()
make_temp_dir() {
    local dir
    dir="$(mktemp -d "${TMPDIR:-/tmp}/cloudshell-desktop.XXXXXXXX")"
    chmod 700 "$dir"
    if (( ${#CSD_TMP_DIRS[@]} == 0 )); then
        csd_register_cleanup "_csd_remove_temp_dirs"
    fi
    CSD_TMP_DIRS+=("$dir")
    # shellcheck disable=SC2034  # consumed by app_tmp_file in applications.sh
    CSD_TMP_DIR="$dir"
    printf '%s\n' "$dir"
}

_csd_remove_temp_dirs() {
    local dir
    for dir in "${CSD_TMP_DIRS[@]:-}"; do
        # Only remove directories this process created with our own prefix.
        if [[ -n "$dir" && -d "$dir" && "$dir" == */cloudshell-desktop.* && "$dir" != "${TMPDIR:-/tmp}" ]]; then
            rm -rf -- "$dir" || true
        fi
    done
    return 0
}

# Ensure a directory exists with private permissions.
private_dir() {
    mkdir -p "$1"
    chmod 700 "$1"
}

# Print a human-readable byte size from /proc/meminfo-style kB value.
human_mb() {
    local kb="$1"
    printf '%s MB\n' "$(( kb / 1024 ))"
}
