#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# compat-env.sh - accept the previous CSD_* environment variables as aliases.
# This is a migration aid only: DESK_* variables always take precedence.

# shellcheck shell=bash

desk_env_alias() {
    local current="$1" legacy="$2"
    if [[ -n "${!legacy:-}" ]] && ! [[ -v "$current" ]]; then
        printf -v "$current" '%s' "${!legacy}"
    fi
}

desk_compat_env() {
    local pair current legacy
    while read -r pair; do
        [[ -n "$pair" ]] || continue
        current="${pair%%:*}"
        legacy="${pair#*:}"
        desk_env_alias "$current" "$legacy"
    done <<'EOF'
DESK_USER_HOME:CSD_USER_HOME
DESK_CONFIG_FILE:CSD_CONFIG_FILE
DESK_LOG_FILE:CSD_LOG_FILE
DESK_PREFIX:CSD_PREFIX
DESK_BIN_DIR:CSD_BIN_DIR
DESK_REF:CSD_REF
DESK_ARCHIVE_URL:CSD_ARCHIVE_URL
DESK_ARCHIVE_SHA256:CSD_ARCHIVE_SHA256
DESK_NONINTERACTIVE:CSD_NONINTERACTIVE
DESK_NO_COLOR:CSD_NO_COLOR
DESK_VERBOSE:CSD_VERBOSE
DESK_QUIET:CSD_QUIET
DESK_DO_START:CSD_DO_START
DESK_OS_RELEASE:CSD_OS_RELEASE
DESK_ARCH_OVERRIDE:CSD_ARCH_OVERRIDE
DESK_MEMINFO:CSD_MEMINFO
DESK_SYSTEMD_OVERRIDE:CSD_SYSTEMD_OVERRIDE
EOF
}
