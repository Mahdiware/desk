#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# core.sh - constants, shell options, error codes and module loading.
# This file must be the first library sourced by bin/cloudshell-desktop.

# shellcheck shell=bash
# shellcheck disable=SC2034

# shellcheck disable=SC2317
if [[ -n "${CSD_CORE_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
CSD_CORE_LOADED=1

set -Eeuo pipefail

readonly CSD_VERSION="1.0.0"
readonly CSD_APP_NAME="Cloud Shell Desktop"
readonly CSD_AUTHOR="Mohamed Abdifatah Jama (Mahdiware)"

# Exit codes. Commands use these consistently so automation can react to them.
readonly EX_OK=0
readonly EX_ERROR=1
readonly EX_USAGE=2
readonly EX_CONFIG=3
readonly EX_PLATFORM=4
readonly EX_PRIVILEGE=5
readonly EX_DOWNLOAD=6
readonly EX_PACKAGE=7
readonly EX_SERVICE=8
readonly EX_INTERRUPT=130

# CSD_ROOT is set by the entrypoint. CSD_USER_HOME is overridable by tests.
: "${CSD_ROOT:?CSD_ROOT must be set before loading core.sh}"
: "${CSD_USER_HOME:=$HOME}"
export CSD_USER_HOME

# XDG base directories with the defaults from the XDG Base Directory spec.
CSD_STATE_DIR="${XDG_STATE_HOME:-$CSD_USER_HOME/.local/state}/cloudshell-desktop"
CSD_CONFIG_DIR="${XDG_CONFIG_HOME:-$CSD_USER_HOME/.config}/cloudshell-desktop"
CSD_DATA_DIR="${XDG_DATA_HOME:-$CSD_USER_HOME/.local/share}/cloudshell-desktop"
CSD_BIN_DIR="$CSD_USER_HOME/.local/bin"

CSD_CONFIG_FILE="${CSD_CONFIG_FILE:-$CSD_CONFIG_DIR/cloudshell-desktop.conf}"
CSD_LOG_FILE="${CSD_LOG_FILE:-$CSD_STATE_DIR/setup.log}"
CSD_PACKAGES_DIR="$CSD_CONFIG_DIR/packages"
CSD_INSTALLED_LOG="$CSD_STATE_DIR/installed-packages.log"

# Authoritative upstream repository. All self-update, release-discovery and
# installation instructions use this owner/repository. Overrides are allowed
# for forks and offline tests, but the defaults are never placeholders.
: "${CSD_REPOSITORY_SLUG:=Mahdiware/cloudshell-desktop}"
: "${CSD_REPOSITORY_URL:=https://github.com/${CSD_REPOSITORY_SLUG}}"
: "${CSD_REPOSITORY:=${CSD_REPOSITORY_SLUG}}"
export CSD_REPOSITORY_SLUG CSD_REPOSITORY_URL CSD_REPOSITORY
: "${CSD_NONINTERACTIVE:=0}"

declare -ga CSD_CLEANUP_HOOKS=()

# Register a no-argument function to run on EXIT (used for temp dir cleanup).
csd_register_cleanup() {
    CSD_CLEANUP_HOOKS+=("$1")
}

csd_on_exit() {
    local rc=$?
    trap - EXIT INT TERM
    local hook
    if (( ${#CSD_CLEANUP_HOOKS[@]} )); then
        for hook in "${CSD_CLEANUP_HOOKS[@]}"; do
            "$hook" >/dev/null 2>&1 || true
        done
    fi
    exit "$rc"
}

trap csd_on_exit EXIT
trap 'exit "$EX_INTERRUPT"' INT TERM

# Print an error and exit with a meaningful status code.
# Usage: die CODE MESSAGE [MESSAGE...]
die() {
    local code="$1"
    shift
    printf 'error: %s\n' "$*" >&2
    exit "$code"
}

