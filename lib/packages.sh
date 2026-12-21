#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# packages.sh - privilege handling, APT operations and DEB validation.
#
# Root is never assumed. When sudo needs a password, interactive runs may
# prompt; noninteractive runs fail fast with a clear diagnostic.

# shellcheck shell=bash

if [[ -n "${DESK_PACKAGES_LOADED:-}" ]]; then return 0; fi
DESK_PACKAGES_LOADED=1

DESK_PRIV_MODE=""

priv_init() {
    if (( EUID == 0 )); then
        DESK_PRIV_MODE="direct"
    elif command -v sudo >/dev/null 2>&1; then
        if sudo -n true >/dev/null 2>&1; then
            DESK_PRIV_MODE="sudo-n"
        elif (( DESK_NONINTERACTIVE )); then
            DESK_PRIV_MODE="none"
        else
            DESK_PRIV_MODE="sudo"
        fi
    else
        DESK_PRIV_MODE="none"
    fi
    printf '%s\n' "$DESK_PRIV_MODE"
}

priv_available() {
    [[ -n "$DESK_PRIV_MODE" ]] || priv_init >/dev/null
    [[ "$DESK_PRIV_MODE" != "none" ]]
}

# Human-readable privilege description for doctor/audit and tests.
priv_describe() {
    [[ -n "$DESK_PRIV_MODE" ]] || priv_init >/dev/null
    case "$DESK_PRIV_MODE" in
        direct)  printf 'root (direct)\n' ;;
        sudo-n)  printf 'sudo (passwordless)\n' ;;
        sudo)    printf 'sudo (may prompt)\n' ;;
        *)       printf 'unavailable\n' ;;
    esac
}

# Reuse the existing privilege abstraction: never auto-escalate ordinary work.
desk_privileged() {
    priv_available || return "$EX_PRIVILEGE"
}

require_privileges() {
    if priv_available; then
        return 0
    fi
    log_error "system package installation needs root or usable sudo"
    log_error "run interactively with sudo available, or re-run with an administrator"
    return "$EX_PRIVILEGE"
}

# Run a command with the least-privilege mode available.
desk_sudo() {
    [[ -n "$DESK_PRIV_MODE" ]] || priv_init >/dev/null
    case "$DESK_PRIV_MODE" in
        direct) "$@" ;;
        sudo-n) sudo -n "$@" ;;
        sudo)   sudo "$@" ;;
        *)      log_error "no privilege mode available"; return "$EX_PRIVILEGE" ;;
    esac
}

pkg_update() {
    require_privileges || return $?
    desk_sudo env DEBIAN_FRONTEND=noninteractive apt-get update -qq
}

pkg_install() {
    (( $# > 0 )) || return 0
    require_privileges || return $?
    log_info "installing packages: $*"
    desk_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends -- "$@"
}

# Validate and install a local .deb through APT so dependencies are resolved.
pkg_install_deb() {
    local deb="$1"
    shift
    [[ -f "$deb" ]] || { log_error "DEB not found: $deb"; return 1; }
    if ! dpkg-deb --info "$deb" >/dev/null 2>&1; then
        log_error "invalid DEB archive: $deb"
        return 1
    fi
    require_privileges || return $?
    desk_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" -- "$deb"
}

pkg_installed_version() {
    dpkg-query -W -f='${Version}' "$1" 2>/dev/null || true
}

# True when a package is registered but in a broken/half-configured state.
pkg_is_broken() {
    local state
    state="$(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null || true)"
    [[ "$state" =~ ^(iF|iU|rU|hi|hu) ]]
}

# Repair a broken dpkg configuration state. This only runs with the existing
# privilege abstraction and never changes user-owned files.
pkg_repair_dpkg() {
    require_privileges || return $?
    log_info "repairing interrupted dpkg configuration state (dpkg --configure -a)"
    desk_sudo env DEBIAN_FRONTEND=noninteractive dpkg --configure -a
}

pkg_clean() {
    priv_available || return 0
    desk_sudo apt-get clean >/dev/null 2>&1 || true
}

deb_field() {
    local deb="$1" field="$2" value
    value="$(dpkg-deb -f "$deb" "$field" 2>/dev/null || true)"
    printf '%s\n' "$value"
}

deb_package_name() { deb_field "$1" Package; }
deb_version() { deb_field "$1" Version; }
deb_arch() { deb_field "$1" Architecture; }

# Args: DEB ALLOWED_CSV (default: detected architecture).
# Architecture "all" is always compatible.
deb_validate_arch() {
    local deb="$1" allowed="${2:-${P_ARCH:-$(dpkg --print-architecture 2>/dev/null || uname -m)}}"
    local arch
    arch="$(deb_arch "$deb")"
    if [[ -z "$arch" ]]; then
        log_error "cannot read Architecture from DEB: $deb"
        return 1
    fi
    if [[ "$arch" == "all" ]]; then
        return 0
    fi
    if csv_contains "$allowed" "$arch" || csv_contains "$allowed" "all"; then
        return 0
    fi
    log_error "DEB architecture $arch is not compatible with: $allowed"
    return 1
}

pkg_record_install() {
    local name="$1" version="$2" source="$3"
    private_dir "$DESK_STATE_DIR"
    printf '%s\t%s\t%s\t%s\n' \
        "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$name" "$version" "$source" \
        >>"$DESK_INSTALLED_LOG"
}
