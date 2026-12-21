#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# VNC-only backend: Xvfb + desktop session + x11vnc. noVNC/websockify is never
# installed or started in this mode; use the `novnc` backend for browser access.
# The shared lifecycle lives in lib/vnc-common.sh.

# shellcheck shell=bash

remote_vnc_description() {
    printf 'X11 VNC server (raw VNC only; no web frontend)\n'
}

remote_vnc_check() {
    command -v Xvfb >/dev/null 2>&1 && command -v x11vnc >/dev/null 2>&1
}

remote_vnc_install() {
    local -a packages=(xvfb x11vnc xauth)
    pkg_install "${packages[@]}" || return $?
    if ! remote_vnc_check; then
        log_error "VNC binaries could not be verified after installation"
        return "$EX_PACKAGE"
    fi
    log_success "VNC backend packages installed (no web frontend)"
}

remote_vnc_configure() {
    remote_configure_keys vnc \
        "PORT VNC_DISPLAY VNC_PORT VNC_BIND VNC_AUTH RESOLUTION COLOR_DEPTH"
}

remote_vnc_validate_config() {
    vnc_common_validate_config false
}

remote_vnc_start() {
    vnc_common_start false "${1:-XFCE/Openbox desktop + VNC}"
}

remote_vnc_stop() {
    vnc_common_stop
}

remote_vnc_status() {
    vnc_common_status false
}

remote_vnc_url() {
    vnc_common_url false
}

remote_vnc_test() {
    vnc_common_test false
}

# Backward-compatible helpers used by password rotation and unit tests.
vnc_ensure_password() { vnc_common_ensure_password; }
vnc_write_session_script() { vnc_common_write_session_script "$@"; }
