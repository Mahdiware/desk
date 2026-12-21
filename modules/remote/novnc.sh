#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# VNC + noVNC backend: the same Xvfb + desktop + x11vnc session as `vnc`, plus
# a websockify/noVNC frontend on its own explicitly configured web port.
# Both listeners are verified before either is reported as running.

# shellcheck shell=bash

remote_novnc_description() {
    printf 'X11 VNC server with noVNC browser frontend (separate web port)\n'
}

remote_novnc_check() {
    command -v Xvfb >/dev/null 2>&1 && command -v x11vnc >/dev/null 2>&1 \
        && command -v websockify >/dev/null 2>&1 \
        && [[ -d /usr/share/novnc ]]
}

remote_novnc_install() {
    local -a packages=(xvfb x11vnc xauth websockify novnc)
    pkg_install "${packages[@]}" || return $?
    if ! remote_novnc_check; then
        log_error "VNC/noVNC binaries or web files could not be verified after installation"
        return "$EX_PACKAGE"
    fi
    log_success "VNC + noVNC backend packages installed"
}

remote_novnc_configure() {
    remote_configure_keys novnc \
        "PORT VNC_PORT VNC_DISPLAY VNC_BIND VNC_AUTH RESOLUTION COLOR_DEPTH"
}

remote_novnc_validate_config() {
    vnc_common_validate_config true
}

remote_novnc_start() {
    vnc_common_start true "${1:-XFCE/Openbox desktop + VNC + noVNC}"
}

remote_novnc_stop() {
    vnc_common_stop
}

remote_novnc_status() {
    vnc_common_status true
}

remote_novnc_url() {
    vnc_common_url true
}

remote_novnc_test() {
    vnc_common_test true
}
