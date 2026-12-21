#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# migration.sh - one-time import of settings from an earlier installation.
# The old directories are never deleted: they remain a usable backup.

# shellcheck shell=bash

if [[ -n "${DESK_MIGRATION_LOADED:-}" ]]; then return 0; fi
DESK_MIGRATION_LOADED=1

DESK_LEGACY_CONFIG_DIR="${XDG_CONFIG_HOME:-$DESK_USER_HOME/.config}/cloudshell-desktop"
DESK_LEGACY_STATE_DIR="${XDG_STATE_HOME:-$DESK_USER_HOME/.local/state}/cloudshell-desktop"

# Copy files whose destination does not yet exist; print the number copied.
desk_migrate_tree() {
    local source="$1" destination="$2" rel src dst count=0
    [[ -d "$source" && "$source" != "$destination" ]] || { printf '0'; return 0; }
    private_dir "$destination"
    while IFS= read -r -d '' src; do
        rel="${src#"$source"/}"
        [[ "$rel" == cloudshell-desktop.conf ]] && rel="desk.conf"
        dst="$destination/$rel"
        [[ -e "$dst" ]] && continue
        mkdir -p -- "${dst%/*}"
        cp -p -- "$src" "$dst" 2>/dev/null || continue
        count=$(( count + 1 ))
    done < <(find "$source" -type f -print0 2>/dev/null)
    printf '%s' "$count"
}

desk_migrate_legacy_install() {
    local config_count state_count
    config_count="$(desk_migrate_tree "$DESK_LEGACY_CONFIG_DIR" "$DESK_CONFIG_DIR")"
    state_count="$(desk_migrate_tree "$DESK_LEGACY_STATE_DIR" "$DESK_STATE_DIR")"
    if (( config_count > 0 || state_count > 0 )); then
        log_file INFO "Imported $config_count configuration file(s) and $state_count state file(s) from an earlier installation."
        printf 'Imported %s configuration file(s) and %s state file(s) from a previous installation.\n' \
            "$config_count" "$state_count" >&2
        printf 'The previous directories were left in place as a backup.\n' >&2
    fi
}
