#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# themes.sh - theme provider registry.

# shellcheck shell=bash

if [[ -n "${DESK_THEMES_LOADED:-}" ]]; then return 0; fi
DESK_THEMES_LOADED=1

declare -ga DESK_THEME_IDS=()

themes_init() {
    local file id fn
    DESK_THEME_IDS=()
    shopt -s nullglob
    for file in "$DESK_ROOT"/modules/themes/*.sh; do
        id="$(basename "$file" .sh)"
        validate_identifier "$id" || {
            log_error "invalid theme provider filename: $(basename "$file")"
            return 1
        }
        # shellcheck disable=SC1090
        source "$file"
        local fn_id="${id//-/_}"
        for fn in description apply; do
            if ! declare -F "theme_${fn_id}_${fn}" >/dev/null; then
                log_error "theme provider $id is missing theme_${fn_id}_${fn}()"
                return 1
            fi
        done
        DESK_THEME_IDS+=("$id")
    done
    shopt -u nullglob
}

theme_list() {
    local id fn_id
    printf '%-16s %s\n' "THEME" "DESCRIPTION"
    for id in "${DESK_THEME_IDS[@]}"; do
        fn_id="${id//-/_}"
        printf '%-16s %s\n' "$id" "$("theme_${fn_id}_description")"
    done
}

theme_apply() {
    local name="$1" id fn_id found=0
    [[ -n "$name" ]] || return 0
    for id in "${DESK_THEME_IDS[@]}"; do
        if [[ "$id" == "$name" ]]; then
            fn_id="${id//-/_}"
            "theme_${fn_id}_apply"
            found=1
            break
        fi
    done
    (( found )) || {
        log_warn "unknown or unavailable theme: $name (skipping)"
        return 1
    }
}

