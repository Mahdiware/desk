#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# core.sh - constants, shell options, error codes and module loading.
# This file must be the first library sourced by bin/desk.

# shellcheck shell=bash
# shellcheck disable=SC2034

# shellcheck disable=SC2317
if [[ -n "${DESK_CORE_LOADED:-}" ]]; then
    return 0 2>/dev/null || exit 0
fi
DESK_CORE_LOADED=1

set -Eeuo pipefail

readonly DESK_VERSION="1.0.0"
readonly DESK_APP_NAME="Desk"
readonly DESK_AUTHOR="Mohamed Abdifatah Jama (Mahdiware)"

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

# DESK_ROOT is set by the entrypoint. DESK_USER_HOME is overridable by tests.
: "${DESK_ROOT:?DESK_ROOT must be set before loading core.sh}"

# shellcheck disable=SC1091
source "$DESK_ROOT/lib/compat-env.sh"
desk_compat_env

: "${DESK_USER_HOME:=$HOME}"
export DESK_USER_HOME

# XDG base directories with the defaults from the XDG Base Directory spec.
DESK_STATE_DIR="${XDG_STATE_HOME:-$DESK_USER_HOME/.local/state}/desk"
DESK_CONFIG_DIR="${XDG_CONFIG_HOME:-$DESK_USER_HOME/.config}/desk"
DESK_DATA_DIR="${XDG_DATA_HOME:-$DESK_USER_HOME/.local/share}/desk"
DESK_BIN_DIR="$DESK_USER_HOME/.local/bin"

DESK_CONFIG_FILE="${DESK_CONFIG_FILE:-$DESK_CONFIG_DIR/desk.conf}"
DESK_LOG_FILE="${DESK_LOG_FILE:-$DESK_STATE_DIR/setup.log}"
DESK_PACKAGES_DIR="$DESK_CONFIG_DIR/packages"
DESK_INSTALLED_LOG="$DESK_STATE_DIR/installed-packages.log"

# Upstream repository used by self-update, release discovery and the installer.
# Forks can override it; the default is the published Desk repository.
: "${DESK_REPOSITORY_SLUG:=Mahdiware/desk}"
: "${DESK_REPOSITORY_URL:=https://github.com/${DESK_REPOSITORY_SLUG}}"
: "${DESK_REPOSITORY:=${DESK_REPOSITORY_SLUG}}"
export DESK_REPOSITORY_SLUG DESK_REPOSITORY_URL DESK_REPOSITORY
: "${DESK_NONINTERACTIVE:=0}"

declare -ga DESK_CLEANUP_HOOKS=()

# Register a no-argument function to run on EXIT (used for temp dir cleanup).
desk_register_cleanup() {
    DESK_CLEANUP_HOOKS+=("$1")
}

desk_on_exit() {
    local rc=$?
    trap - EXIT INT TERM
    local hook
    if (( ${#DESK_CLEANUP_HOOKS[@]} )); then
        for hook in "${DESK_CLEANUP_HOOKS[@]}"; do
            "$hook" >/dev/null 2>&1 || true
        done
    fi
    exit "$rc"
}

trap desk_on_exit EXIT
trap 'exit "$EX_INTERRUPT"' INT TERM

# Print an error and exit with a meaningful status code.
# Usage: die CODE MESSAGE [MESSAGE...]
die() {
    local code="$1"
    shift
    printf 'error: %s\n' "$*" >&2
    exit "$code"
}

